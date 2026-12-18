import Foundation
import AppKit
import SwiftUI
import Combine

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    static var shared: AppDelegate!

    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        NSApp.setActivationPolicy(.accessory)

        // Only the menu bar icon appears at launch; the settings window opens
        // on demand from the menu (Settings…).
        updateStatusItem()
        installContextMenu()

        let controller = SnowController.shared
        controller.install()
        controller.applyWallpaperOnLaunchIfNeeded()
        MusicController.shared.start()

        controller.settings.$openAtLogin
            .receive(on: RunLoop.main)
            .sink { value in SnowController.shared.setLoginItem(value) }
            .store(in: &cancellables)

        // Look for a new build shortly after launch; only a found update (or a
        // forced one) interrupts the user.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            controller.checkForUpdates(silent: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Greys out "摆放雪人" once the desktop already holds the maximum number
    /// of snowmen.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(placeSnowman) {
            let count = SnowController.shared.decorations.items
                .filter { $0.kind == "snowman" && $0.variant != "twoBall" }.count
            return count < SnowController.maxSnowmen
        }
        return true
    }

    /// The snowflake is always present: it is the only way back into the app.
    private func updateStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Snow")
        let menu = SnowController.shared.buildMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        for item in SnowController.shared.buildMenu().items {
            menu.addItem(item)
        }
    }

    private func installContextMenu() {
        NSEvent.addGlobalMonitorForEvents(matching: [.rightMouseDown]) { event in
            let total = ScreenGeometry.union
            let loc = event.locationInWindow
            let topLeft = CGPoint(x: loc.x, y: total.maxY - loc.y)
            let controller = SnowController.shared
            var best: (index: Int, distance: CGFloat)?
            for (index, item) in controller.decorations.items.enumerated() {
                let distance = CGFloat(hypot(item.x - topLeft.x, item.y - topLeft.y))
                if distance < 70 && (best == nil || distance < best!.distance) { best = (index, distance) }
            }
            if let found = best {
                controller.decorations.remove(at: found.index)
                SnowOverlay.shared.refresh()
            }
        }
    }

    // MARK: Settings window

    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 700),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "圣诞桌面"
            window.minSize = NSSize(width: 900, height: 520)
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: SettingsView())
            // Setting the hosting controller can resize the window, so centre
            // it afterwards.
            window.setContentSize(NSSize(width: 1120, height: 700))
            window.center()
            settingsWindow = window
        }
        // Every time the window is opened again, put it back in the middle.
        if settingsWindow?.isVisible == false {
            settingsWindow?.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
    }

    // MARK: Menu actions

    @objc func toggleSnow() { SnowController.shared.toggleSnow() }

    @objc func clearSnow() { SnowController.shared.clearSnow() }

    @objc func clearDecorations() { SnowController.shared.clearDecorations() }

    @objc func placeSnowman() {
        SnowController.shared.startSnowmanPlacement()
    }

    @objc func placeLights() {
        SnowController.shared.placeLights()
    }

    @objc func placeTree() {
        SnowController.shared.startTreePlacement()
    }

    @objc func togglePutAway() {
        let store = SnowController.shared.decorations
        if store.putAwayItems.isEmpty { store.putAwayAll() } else { store.bringBack() }
        SnowOverlay.shared.refresh()
    }

    @objc func toggleSnowBehind() {
        let settings = SnowController.shared.settings
        settings.placement = settings.placement == .behind ? .front : .behind
    }

    @objc func openSettings() { showSettings() }

    @objc func quit() { NSApp.terminate(nil) }
}
