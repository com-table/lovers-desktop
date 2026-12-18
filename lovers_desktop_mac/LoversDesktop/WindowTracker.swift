import Foundation
import AppKit
import ApplicationServices
import CoreGraphics

struct TrackedWindow: Identifiable {
    let id: UInt32
    let title: String
    let owner: String
    let frame: CGRect
}

final class WindowTracker {
    static let shared = WindowTracker()

    func currentWindows() -> [TrackedWindow] {
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let origin = ScreenGeometry.unionTopLeft.origin
        let ownPID = Int32(ProcessInfo.processInfo.processIdentifier)
        return raw.compactMap { info in
            // Ignore windows owned by this app (our overlay panels, settings
            // window) — otherwise snow panels would be tracked recursively.
            if let pid = info[kCGWindowOwnerPID as String] as? Int32, pid == ownPID { return nil }
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let x = bounds["X"] as? CGFloat,
                  let y = bounds["Y"] as? CGFloat,
                  let width = bounds["Width"] as? CGFloat,
                  let height = bounds["Height"] as? CGFloat,
                  width > 140, height > 90 else { return nil }
            let number = info[kCGWindowNumber as String] as? UInt32 ?? 0
            let title = info[kCGWindowName as String] as? String ?? ""
            let owner = info[kCGWindowOwnerName as String] as? String ?? ""
            // Keep the frame in the same top-left, union-relative space the
            // renderer uses. CGWindowList's Y grows downward from the primary
            // display's top edge, so it converts directly (no height flip).
            let frame = CGRect(x: x - origin.x,
                               y: y - origin.y,
                               width: width,
                               height: height)
            return TrackedWindow(id: number, title: title, owner: owner, frame: frame)
        }
    }

    /// Windows ordered from back (bottom) to front (top). CGWindowListCopyWindowInfo
    /// yields front-to-back, so reverse it. This order is what decides the
    /// stacking of the per-window snow panels.
    func windowsBackToFront() -> [TrackedWindow] {
        currentWindows().reversed()
    }

    var activeWindow: TrackedWindow? {
        let front = NSWorkspace.shared.frontmostApplication?.localizedName
        return currentWindows().first { $0.owner == front }
    }

    /// Topmost tracked window containing a point in the union top-left space.
    /// Used as a fallback when an event does not carry a usable window number.
    func window(at topLeftPoint: CGPoint) -> TrackedWindow? {
        currentWindows().first { $0.frame.contains(topLeftPoint) }
    }

    /// Fresh frame of a single window. Far cheaper than enumerating every
    /// window, so it can be called on every mouse-drag event to keep the snow
    /// locked to the real window position instead of a guessed one.
    func window(number: UInt32) -> TrackedWindow? {
        guard let info = windowInfo(number: number) else { return nil }
        if let pid = info[kCGWindowOwnerPID as String] as? Int32,
           pid == Int32(ProcessInfo.processInfo.processIdentifier) { return nil }
        guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
              let x = bounds["X"] as? CGFloat,
              let y = bounds["Y"] as? CGFloat,
              let width = bounds["Width"] as? CGFloat,
              let height = bounds["Height"] as? CGFloat,
              width > 40, height > 40 else { return nil }
        let origin = ScreenGeometry.unionTopLeft.origin
        return TrackedWindow(id: number,
                             title: info[kCGWindowName as String] as? String ?? "",
                             owner: info[kCGWindowOwnerName as String] as? String ?? "",
                             frame: CGRect(x: x - origin.x,
                                           y: y - origin.y,
                                           width: width,
                                           height: height))
    }

    /// Information about one window, scanned from the full window list. The
    /// dedicated single-window lookup returns nothing on recent macOS
    /// releases, so it is not used.
    private func windowInfo(number: UInt32) -> [String: Any]? {
        guard let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        return list.first { ($0[kCGWindowNumber as String] as? UInt32) == number }
    }

    /// A live window dragged completely beyond every physical display. Hidden
    /// or minimised windows have zero alpha and must still shed their snow.
    func movedOffscreenWindow(number: UInt32) -> TrackedWindow? {
        guard let info = windowInfo(number: number) else { return nil }
        if let pid = info[kCGWindowOwnerPID as String] as? Int32,
           pid == Int32(ProcessInfo.processInfo.processIdentifier) { return nil }
        let onscreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? true
        let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0
        guard !onscreen, alpha > 0.99,
              let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
              let bounds = info[kCGWindowBounds as String] as? [String: Any],
              let x = bounds["X"] as? CGFloat,
              let y = bounds["Y"] as? CGFloat,
              let width = bounds["Width"] as? CGFloat,
              let height = bounds["Height"] as? CGFloat,
              width > 140, height > 90 else { return nil }
        let origin = ScreenGeometry.unionTopLeft.origin
        let frame = CGRect(x: x - origin.x, y: y - origin.y, width: width, height: height)
        guard !ScreenGeometry.intersectsPhysicalScreens(frame) else { return nil }
        return TrackedWindow(id: number,
                             title: info[kCGWindowName as String] as? String ?? "",
                             owner: info[kCGWindowOwnerName as String] as? String ?? "",
                             frame: frame)
    }

    func window(named title: String) -> TrackedWindow? {
        currentWindows().first { $0.title == title || $0.owner == title }
    }

    // MARK: Raising

    /// Brings a window to the front: its application is activated, and with
    /// the accessibility permission the exact window is raised as well, which
    /// matters for applications that own several windows. Without the
    /// permission the front window of that application comes forward.
    func raise(windowNumber: UInt32) {
        guard let info = windowInfo(number: windowNumber),
              let pid = info[kCGWindowOwnerPID as String] as? Int32,
              let bounds = info[kCGWindowBounds as String] as? [String: Any],
              let x = bounds["X"] as? CGFloat,
              let y = bounds["Y"] as? CGFloat,
              let width = bounds["Width"] as? CGFloat,
              let height = bounds["Height"] as? CGFloat else { return }

        if let app = NSRunningApplication(processIdentifier: pid) {
            app.activate(options: [.activateIgnoringOtherApps])
        }

        guard AXIsProcessTrusted() else { return }

        let application = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return }
        // Accessibility rectangles use the same top-left screen origin as the
        // window server bounds, so they compare directly.
        for window in windows {
            guard let frame = axFrame(of: window) else { continue }
            if abs(frame.minX - x) < 6, abs(frame.minY - y) < 6,
               abs(frame.width - width) < 8, abs(frame.height - height) < 8 {
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                break
            }
        }
    }

    private func axFrame(of element: AXUIElement) -> CGRect? {
        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionRef, let sizeRef,
              CFGetTypeID(positionRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(positionRef as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }
}
