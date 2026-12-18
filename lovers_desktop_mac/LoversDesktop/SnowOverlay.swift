import Foundation
import AppKit
import CoreImage
import QuartzCore

// MARK: - Transparent panels

final class ScenePanel: NSPanel {
    override var canBecomeKey: Bool { false }

    init(level: NSWindow.Level) {
        super.init(contentRect: ScreenGeometry.union,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        self.level = level
        // Keep the panel at its own level instead of floating over every other
        // window, so the "middle" flake layer can be slotted just below the
        // frontmost window.
        self.isFloatingPanel = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.isReleasedWhenClosed = false
    }
}

final class PlacementPanel: NSPanel {
    var onPlace: ((CGPoint) -> Void)?

    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: ScreenGeometry.union,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 2)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isReleasedWhenClosed = false
        let view = PlacementView(frame: contentLayoutRect)
        view.panel = self
        contentView = view
    }

    func show(hint: String, _ callback: @escaping (CGPoint) -> Void) {
        onPlace = callback
        if let view = contentView as? PlacementView {
            view.hint = hint
            view.needsDisplay = true
        }
        setFrame(ScreenGeometry.union, display: true)
        orderFront(nil)
        makeKey()
        contentView?.window?.makeFirstResponder(contentView)
    }

    func finish() {
        onPlace = nil
        orderOut(nil)
    }
}

/// The floating instruction bar shared by every click-to-place overlay.
enum PlacementHintBar {
    static func draw(_ hint: String, in bounds: NSRect,
                     hintRect: inout NSRect, cancelRect: inout NSRect) {
        guard !hint.isEmpty, bounds.width > 400 else { return }

        let titleFont = NSFont.systemFont(ofSize: 17, weight: .semibold)
        let buttonFont = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let textAttrs: [NSAttributedString.Key: Any] = [
            .font: titleFont,
            .foregroundColor: NSColor.white
        ]
        let buttonAttrs: [NSAttributedString.Key: Any] = [
            .font: buttonFont,
            .foregroundColor: NSColor.white
        ]
        let textSize = (hint as NSString).size(withAttributes: textAttrs)
        let buttonTitle = "取消" as NSString
        let buttonSize = buttonTitle.size(withAttributes: buttonAttrs)
        let padding: CGFloat = 20
        let buttonWidth = buttonSize.width + 34
        let buttonHeight: CGFloat = 34
        let barHeight: CGFloat = 62
        let barWidth = min(bounds.width - 100, textSize.width + buttonWidth + padding * 3)
        let bar = NSRect(x: (bounds.width - barWidth) / 2,
                         y: bounds.height - barHeight - 44,
                         width: barWidth,
                         height: barHeight)
        hintRect = bar

        NSColor(white: 0.09, alpha: 0.94).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 14, yRadius: 14).fill()

        let textRect = NSRect(x: bar.minX + padding,
                              y: bar.midY - textSize.height / 2,
                              width: bar.width - buttonWidth - padding * 2.4,
                              height: textSize.height)
        (hint as NSString).draw(in: textRect, withAttributes: textAttrs)

        cancelRect = NSRect(x: bar.maxX - padding - buttonWidth,
                            y: bar.midY - buttonHeight / 2,
                            width: buttonWidth,
                            height: buttonHeight)
        NSColor(calibratedRed: 0.0, green: 0.48, blue: 1.0, alpha: 1).setFill()
        NSBezierPath(roundedRect: cancelRect, xRadius: 8, yRadius: 8).fill()
        buttonTitle.draw(at: NSPoint(x: cancelRect.midX - buttonSize.width / 2,
                                     y: cancelRect.midY - buttonSize.height / 2),
                         withAttributes: buttonAttrs)
    }
}

final class PlacementView: NSView {
    weak var panel: PlacementPanel?
    var hint: String = ""

    /// Screen-space rects of the hint bar and its cancel button. Clicks on the
    /// bar itself are ignored so the prompt cannot accidentally place a prop.
    private var hintRect: NSRect = .zero
    private var cancelRect: NSRect = .zero

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { panel?.finish() }
    }

    override func rightMouseDown(with event: NSEvent) {
        panel?.finish()
    }

    override func mouseDown(with event: NSEvent) {
        let windowPoint = convert(event.locationInWindow, from: nil)
        if cancelRect.contains(windowPoint) {
            panel?.finish()
            return
        }
        if hintRect.contains(windowPoint) { return }
        let total = ScreenGeometry.union
        let global = CGPoint(x: windowPoint.x + total.minX, y: total.maxY - windowPoint.y)
        panel?.onPlace?(global)
        panel?.finish()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()
        PlacementHintBar.draw(hint, in: bounds, hintRect: &hintRect, cancelRect: &cancelRect)
    }
}

/// Overlay for picking a snowman part: the chosen image rides the pointer and
/// a click applies it to the snowman underneath.
final class PartPlacementPanel: NSPanel {
    var onPlace: ((CGPoint) -> Bool)?

    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: ScreenGeometry.union,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 2)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        self.isReleasedWhenClosed = false
        self.acceptsMouseMovedEvents = true
        let view = PartPlacementView(frame: contentLayoutRect)
        view.panel = self
        contentView = view
    }

    /// `key` is false while a part is dragged from the settings pane: the
    /// window that started the drag must keep receiving the drag events.
    func show(image: NSImage?, previewHeight: CGFloat, hint: String,
              key: Bool = true, _ callback: @escaping (CGPoint) -> Bool) {
        onPlace = callback
        if let view = contentView as? PartPlacementView {
            view.ghost = image
            view.previewHeight = previewHeight
            view.hint = hint
            view.needsDisplay = true
        }
        setFrame(ScreenGeometry.union, display: true)
        orderFront(nil)
        if key {
            makeKey()
            contentView?.window?.makeFirstResponder(contentView)
        }
    }

    func finish() {
        onPlace = nil
        orderOut(nil)
    }

    /// Moves the ghost image while a part is dragged from the settings pane.
    func updateGhost(_ topLeft: CGPoint) {
        (contentView as? PartPlacementView)?.updateGhost(topLeft)
    }
}

final class PartPlacementView: NSView {
    weak var panel: PartPlacementPanel?
    var ghost: NSImage?
    var previewHeight: CGFloat = 52
    var hint: String = ""

    private var cursor: CGPoint = .zero
    private var tracking: NSTrackingArea?
    private var hintRect: NSRect = .zero
    private var cancelRect: NSRect = .zero

    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        cursor = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        cursor = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    /// Positions the ghost from a union-top-left point (used while dragging
    /// from the settings pane, when no mouse-moved events reach this view).
    func updateGhost(_ topLeft: CGPoint) {
        let total = ScreenGeometry.union
        cursor = CGPoint(x: topLeft.x + total.minX, y: total.maxY - topLeft.y)
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        mouseMoved(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { panel?.finish() }
    }

    override func rightMouseDown(with event: NSEvent) {
        panel?.finish()
    }

    override func mouseDown(with event: NSEvent) {
        let windowPoint = convert(event.locationInWindow, from: nil)
        if cancelRect.contains(windowPoint) {
            panel?.finish()
            return
        }
        if hintRect.contains(windowPoint) { return }
        let total = ScreenGeometry.union
        let global = CGPoint(x: windowPoint.x + total.minX, y: total.maxY - windowPoint.y)
        if panel?.onPlace?(global) == true {
            panel?.finish()
        } else {
            NSSound.beep()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()

        if let ghost {
            let ratio = ghost.size.height > 0 ? ghost.size.width / ghost.size.height : 1
            let width = previewHeight * ratio
            let rect = NSRect(x: cursor.x - width / 2, y: cursor.y - previewHeight / 2,
                              width: width, height: previewHeight)
            ghost.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.9)
        }

        PlacementHintBar.draw(hint, in: bounds, hintRect: &hintRect, cancelRect: &cancelRect)
    }
}

// MARK: - Shared pile renderer

enum SnowPileRenderer {
    /// Stable pseudo-random value in [0,1) derived from a string seed and an
    /// integer index. Time-independent on purpose: each window keeps its own
    /// fixed silhouette instead of a wave that slides along the edge.
    static func stableNoise(_ seed: String, _ index: Int) -> CGFloat {
        var h: UInt64 = 14695981039346656037 // FNV-1a offset basis
        for byte in seed.utf8 { h = (h ^ UInt64(byte)) &* 1099511628211 }
        h = (h ^ (UInt64(bitPattern: Int64(index)) &* 0x9E3779B97F4A7C15)) &* 1099511628211
        h ^= h >> 33
        h = h &* 0xff51afd7ed558ccd
        h ^= h >> 33
        return CGFloat(h >> 11) / CGFloat(UInt64.max >> 11)
    }

    /// One puffy lump of snow. Gaussian lobes add up to a cloud-like
    /// silhouette instead of a single smooth wave.
    private struct Lobe {
        var center: CGFloat   // 0...1 across the ledge
        var width: CGFloat    // standard deviation, relative to the span
        var height: CGFloat   // relative to the total snow height
    }

    /// Silhouette of one window's snow. A handful of Gaussian masses give the
    /// drift its large shape; point-spaced noise lattices add mid-size swells
    /// and the many small mounds that ride along the crest.
    private struct PileProfile {
        var lobes: [Lobe]
        var base: CGFloat
        var scale: CGFloat
        var span: CGFloat
        var broadNoise: [CGFloat]
        var midNoise: [CGFloat]
        var bumpNoiseA: [CGFloat]
        var bumpNoiseB: [CGFloat]
        var jagNoise: [CGFloat]
        /// 0 for wide windows, 1 for narrow ones. Wide silhouettes stay exact.
        var narrowness: CGFloat
    }

    private static var profileCache: [String: PileProfile] = [:]

    private static func sampleNoise(_ values: [CGFloat], _ u: CGFloat) -> CGFloat {
        guard values.count > 1 else { return values.first ?? 0.5 }
        let scaled = min(max(u, 0), 1) * CGFloat(values.count - 1)
        let index = Int(floor(scaled))
        let next = min(index + 1, values.count - 1)
        var t = scaled - CGFloat(index)
        t = t * t * (3 - 2 * t)
        return values[index] + (values[next] - values[index]) * t
    }

    /// Samples a wrapping noise lattice at a position measured in lattice
    /// cells. Smooth sampling gives rounded mounds, linear sampling keeps
    /// corners for the tiny crusty peaks.
    private static func sampleLattice(_ values: [CGFloat], _ position: CGFloat, smooth: Bool) -> CGFloat {
        guard values.count > 1 else { return values.first ?? 0.5 }
        // Positions left of the origin wrap as well: a window grown towards
        // the left samples the lattice at negative offsets.
        let cell = floor(position)
        var index = Int(cell) % values.count
        if index < 0 { index += values.count }
        let next = (index + 1) % values.count
        var t = position - cell
        if smooth { t = t * t * (3 - 2 * t) }
        return values[index] + (values[next] - values[index]) * t
    }

    /// The large-scale body of the drift, without any of the small mounds.
    private static func massProfile(_ data: PileProfile, _ u: CGFloat) -> CGFloat {
        var value = data.base
        for lobe in data.lobes {
            let d = (u - lobe.center) / lobe.width
            value += lobe.height * exp(-d * d)
        }
        let broadAmplitude = 0.20 - 0.12 * data.narrowness
        let midAmplitude = 0.20 - 0.10 * data.narrowness
        value += (sampleNoise(data.broadNoise, u) - 0.5) * broadAmplitude
        value += (sampleLattice(data.midNoise, u * data.span / 26, smooth: true) - 0.5) * midAmplitude
        return max(0.02, value)
    }

    private static func profileValue(_ data: PileProfile, _ u: CGFloat,
                                   uniformity: CGFloat = 0) -> CGFloat {
        let value = min(1, max(0.04, massProfile(data, u) * data.scale))
        return value * (1 - uniformity) + uniformity
    }

    /// Small mounds riding on the mass, in -1...1, at `x` points from the left
    /// edge. Spacing is in points rather than relative to the span, so the
    /// mounds stay the same size on narrow and wide windows and a wide window
    /// simply carries more of them.
    private static func bumpProfile(_ data: PileProfile, _ x: CGFloat) -> CGFloat {
        let a = sampleLattice(data.bumpNoiseA, x / 7, smooth: true)
        let b = sampleLattice(data.bumpNoiseB, x / 11 + 0.37, smooth: true)
        let sharpJag = sampleLattice(data.jagNoise, x / 3.5, smooth: false)
        let softJag = sampleLattice(data.jagNoise, x / 3.5, smooth: true)
        let jag = sharpJag + (softJag - sharpJag) * data.narrowness
        let detail = (a - 0.5) * 1.1 + (b - 0.5) * 0.6 + (jag - 0.5) * 0.3
        return detail * (1 - 0.55 * data.narrowness)
    }

    /// `span` is the width the silhouette is laid out over. It normally is the
    /// ledge's own width, but once a window has been resized the drift keeps
    /// the width it was generated for, so it does not reshuffle itself.
    private static func profileData(for ledge: Ledge, span refSpan: CGFloat) -> PileProfile {
        let span = max(1, refSpan)
        if let cached = profileCache[ledge.id], abs(cached.span - span) < 1 { return cached }
        if profileCache.count > 240 { profileCache.removeAll(keepingCapacity: true) }

        // Fully adapt at 360pt and leave windows 720pt and wider untouched.
        let widthT = min(1, max(0, (720 - span) / 360))
        let narrowness = widthT * widthT * (3 - 2 * widthT)

        // Five to nine narrow masses, one of them dominant, on top of a
        // continuous blanket: thick and thin stretches without giant humps.
        let count = 5 + Int(stableNoise(ledge.id, 910) * 5) // 5...9 masses
        let dominant = Int(stableNoise(ledge.id, 911) * CGFloat(count))
        var lobes: [Lobe] = []
        for i in 0..<count {
            let slot = (CGFloat(i) + 0.5) / CGFloat(count)
            let jitter = (stableNoise(ledge.id, 920 + i) - 0.5) * 0.7 / CGFloat(count)
            let widthNoise = stableNoise(ledge.id, 930 + i)
            // A percentage width becomes only a few points on a narrow window.
            // Keep a point-sized minimum there so neighbouring masses overlap
            // instead of taking turns making sharp peaks and deep valleys.
            let width = max(0.03 + widthNoise * 0.04, (14 + widthNoise * 10) / span)
            let heightNoise = stableNoise(ledge.id, 940 + i)
            let wideHeight = i == dominant
                ? 0.70 + heightNoise * 0.20
                : 0.15 + heightNoise * 0.40
            let narrowHeight = i == dominant
                ? 0.46 + heightNoise * 0.14
                : 0.12 + heightNoise * 0.26
            let height = wideHeight + (narrowHeight - wideHeight) * narrowness
            lobes.append(Lobe(center: min(0.92, max(0.08, slot + jitter)),
                              width: width,
                              height: height))
        }
        let baseNoise = stableNoise(ledge.id, 960)
        let baseLevel = (0.22 + baseNoise * 0.10)
            + ((0.30 + baseNoise * 0.08) - (0.22 + baseNoise * 0.10)) * narrowness

        var data = PileProfile(lobes: lobes,
                               base: baseLevel,
                               scale: 1,
                               span: span,
                               broadNoise: (0..<7).map { stableNoise(ledge.id, 980 + $0) },
                               midNoise: (0..<97).map { stableNoise(ledge.id, 1000 + $0) },
                               bumpNoiseA: (0..<211).map { stableNoise(ledge.id, 1200 + $0) },
                               bumpNoiseB: (0..<137).map { stableNoise(ledge.id, 1500 + $0) },
                               jagNoise: (0..<251).map { stableNoise(ledge.id, 1700 + $0) },
                               narrowness: narrowness)

        // Normalise so the tallest point of the mass is the full height.
        var peak: CGFloat = 0.0001
        let steps = max(80, Int(span / 4))
        for step in 0...steps {
            peak = max(peak, massProfile(data, CGFloat(step) / CGFloat(steps)))
        }
        data.scale = 1 / peak
        profileCache[ledge.id] = data
        return data
    }

    /// Share of the pile depth (0...1) that the drift's silhouette puts at a
    /// profile-space position. Lets the world measure how much snow sits on a
    /// stretch of ledge exactly the way it is drawn.
    static func massFactor(ledge: Ledge, refSpan: CGFloat, at p: CGFloat) -> CGFloat {
        let span = max(1, refSpan)
        return profileValue(profileData(for: ledge, span: span), p / span)
    }

    /// Vertical drop of a rounded window corner at a distance `dx` from the
    /// left edge. Returns 0 along the straight part of the edge and follows
    /// the corner arc near both ends, so snow rests on the real silhouette.
    private static func cornerDrop(dx: CGFloat, span: CGFloat, radius: CGFloat) -> CGFloat {
        guard radius > 0, span > radius * 2 else { return 0 }
        let fromEdge = min(dx, span - dx)
        guard fromEdge < radius else { return 0 }
        let inner = radius - fromEdge
        return radius - sqrt(max(0, radius * radius - inner * inner))
    }

    /// Appends a Catmull-Rom-smoothed run through `points`, starting from the
    /// path's current point. Used for both the snow crest and the icicles.
    private static func appendSmooth(_ path: NSBezierPath, through points: [CGPoint]) {
        guard points.count > 1 else { return }
        for i in 0..<(points.count - 1) {
            let p0 = points[max(0, i - 1)]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = points[min(points.count - 1, i + 2)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.curve(to: p2, controlPoint1: c1, controlPoint2: c2)
        }
    }

    /// NSBezierPath on this SDK has no cgPath convenience property.
    private static func cgPath(from path: NSBezierPath) -> CGPath {
        let result = CGMutablePath()
        var points = [NSPoint](repeating: .zero, count: 3)
        for i in 0..<path.elementCount {
            switch path.element(at: i, associatedPoints: &points) {
            case .moveTo: result.move(to: points[0])
            case .lineTo: result.addLine(to: points[0])
            case .curveTo: result.addCurve(to: points[2], control1: points[0], control2: points[1])
            case .closePath: result.closeSubpath()
            default: break
            }
        }
        return result
    }

    /// Snow is brightest at its upper surface and fades to a cool pale grey
    /// where it meets the window, matching the soft shading in the reference.
    /// Soft radial blob, used to shade individual snow lumps.
    private static func drawSoftEllipse(center: CGPoint, width: CGFloat, height: CGFloat,
                                        inner: NSColor, outer: NSColor) {
        guard width > 0, height > 0, let gradient = NSGradient(starting: inner, ending: outer) else { return }
        let rect = NSRect(x: center.x - width / 2, y: center.y - height / 2,
                          width: width, height: height)
        gradient.draw(in: NSBezierPath(ovalIn: rect), relativeCenterPosition: .zero)
    }

    private static func fillGradient(_ path: NSBezierPath, from startY: CGFloat, to endY: CGFloat,
                                     top: NSColor = NSColor(calibratedRed: 0.99, green: 0.99, blue: 1.0, alpha: 0.97),
                                     bottom: NSColor = NSColor(calibratedRed: 0.72, green: 0.76, blue: 0.81, alpha: 0.96)) {
        guard let context = NSGraphicsContext.current?.cgContext,
              let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: [top.cgColor, bottom.cgColor] as CFArray,
                                        locations: [0, 1]) else {
            top.setFill()
            path.fill()
            return
        }
        // A zero-length gradient renders nothing; keep a tiny slope.
        let end = abs(endY - startY) < 0.5 ? startY + 1 : endY
        context.saveGState()
        context.addPath(cgPath(from: path))
        context.clip()
        context.drawLinearGradient(gradient,
                                   start: CGPoint(x: 0, y: startY),
                                   end: CGPoint(x: 0, y: end),
                                   options: [])
        context.restoreGState()
    }

    /// A soft three-stop ramp gives the snow a lit crown, a white body and a
    /// cooler base without hard tonal boundaries. A thin dusting keeps its
    /// light look; the deeper the drift, the longer its upper part stays
    /// bright and the further its base sinks into blue-grey.
    private static func fillPileGradient(_ path: NSBezierPath, from startY: CGFloat, to endY: CGFloat,
                                         height: CGFloat) {
        let deep = min(1, max(0, (height - 14) / 26))
        let colors = [NSColor(calibratedRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.99),
                      NSColor(calibratedRed: 0.95 + 0.03 * deep, green: 0.97 + 0.02 * deep, blue: 1.0, alpha: 0.98),
                      NSColor(calibratedRed: 0.76 - 0.11 * deep, green: 0.81 - 0.06 * deep,
                              blue: 0.90 - 0.06 * deep, alpha: 0.98)]
        guard let context = NSGraphicsContext.current?.cgContext,
              let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors.map(\.cgColor) as CFArray,
                                        locations: [0, 0.55, 1]) else {
            colors[0].setFill()
            path.fill()
            return
        }
        let end = abs(endY - startY) < 0.5 ? startY + 1 : endY
        context.saveGState()
        context.addPath(cgPath(from: path))
        context.clip()
        context.drawLinearGradient(gradient,
                                   start: CGPoint(x: 0, y: startY),
                                   end: CGPoint(x: 0, y: end),
                                   options: [])
        context.restoreGState()
    }

    /// Icicles are drawn independently of the pile above them so they stay
    /// visible and keep thawing after the top snow has already melted away.
    static func drawIcicles(ledge: Ledge, settings: SettingsStore,
                            origin: CGPoint = ScreenGeometry.unionTopLeft.origin) {
        guard settings.icicles, ledge.kind != "bottom", ledge.windowNumber != nil else { return }
        guard let states = SnowWorld.shared.icicles[ledge.id], !states.isEmpty else { return }
        let span = ledge.rect.width
        guard span > 60 else { return }
        let left = ledge.rect.minX - origin.x
        drawBottomIcicles(ledge: ledge, left: left, span: span, origin: origin)
    }

    private static let frost = NSColor(calibratedRed: 0.96, green: 0.98, blue: 1.0, alpha: 0.94)
    private static let icicleTip = NSColor(calibratedRed: 0.84, green: 0.91, blue: 1.0, alpha: 0.58)

    /// Icicles hang from the window's BOTTOM edge. Each one is a thin, mostly
    /// opaque spike with its own proportions: the taper, a frozen-drip bulge,
    /// the roughness of each side and a slight lean of the tip all differ from
    /// one icicle to the next, so the row never looks stamped out.
    private static func drawBottomIcicles(ledge: Ledge, left: CGFloat, span: CGFloat, origin: CGPoint) {
        guard let states = SnowWorld.shared.icicles[ledge.id] else { return }
        let baseY = ledge.rect.maxY - origin.y
        let visibleSpans = ScreenGeometry.onScreenEdgeSpans(for: ledge.rect, edgeY: ledge.rect.maxY)
        for state in states where state.length > 0.6 {
            let worldX = ledge.rect.minX + state.u * span
            guard visibleSpans.contains(where: { $0.contains(worldX) }) else { continue }
            // An icicle thickens as it grows, so a young one — or the stub
            // left behind when a long one snaps — is a slender spike as well.
            let grown = min(1, state.length / max(1, state.maxLength))
            drawIcicleAt(x: left + state.u * span,
                         baseY: baseY,
                         length: state.length,
                         halfWidth: max(0.6, state.width / 2 * (0.5 + 0.5 * grown)),
                         phase: state.phase)
        }
    }

    /// An icicle piece on its way down. Pieces flung by a shaking window
    /// tumble around their centre; automatically snapped pieces stay upright.
    static func drawShard(_ shard: IceShard, origin: CGPoint) {
        let x = shard.x - origin.x
        let baseY = shard.y - origin.y
        let centreY = baseY + shard.length / 2
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: x, yBy: centreY)
        transform.rotate(byDegrees: shard.rotation)
        transform.translateX(by: -x, yBy: -centreY)
        transform.concat()
        drawIcicleAt(x: x,
                     baseY: baseY,
                     length: shard.length,
                     halfWidth: max(0.6, shard.width / 2),
                     phase: shard.phase)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Loose snow in free fall, or the spray it kicks up where it lands: a
    /// soft white lump with a cooler underside. `scale` converts pile depth to
    /// points, so a lump is as big as the snow it carries.
    static func drawClump(_ clump: SnowClump, scale: CGFloat, origin: CGPoint) {
        let p = CGPoint(x: clump.x - origin.x, y: clump.y - origin.y)
        let radius = min(9, max(1.0, sqrt(clump.volume * scale / .pi)))
        let body = NSRect(x: p.x - radius, y: p.y - radius * 0.82,
                          width: radius * 2, height: radius * 1.64)
        if radius > 2 {
            NSColor(calibratedRed: 0.78, green: 0.85, blue: 0.95, alpha: 0.92).setFill()
            NSBezierPath(ovalIn: body.offsetBy(dx: radius * 0.10, dy: radius * 0.20)).fill()
            // A second, smaller lobe keeps bigger lumps from reading as discs.
            let angle = clump.shape * .pi * 2
            let lobe = radius * 0.62
            NSColor.white.withAlphaComponent(0.96).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x + cos(angle) * radius * 0.6 - lobe,
                                        y: p.y + sin(angle) * radius * 0.35 - lobe * 0.8,
                                        width: lobe * 2, height: lobe * 1.6)).fill()
        }
        NSColor.white.withAlphaComponent(0.96).setFill()
        NSBezierPath(ovalIn: body).fill()
    }

    /// A single icicle, tapering downwards from `baseY`. Shared by window
    /// icicles, snapped-off shards and the icicles under a snowman's arms.
    static func drawIcicleAt(x: CGFloat, baseY: CGFloat, length: CGFloat,
                             halfWidth: CGFloat, phase: CGFloat) {
        // Stable per-icicle variation derived from its phase.
        func vary(_ k: CGFloat) -> CGFloat {
            let v = sin(phase * k + k * 1.7) * 43758.5453
            return v - floor(v)
        }
        let lean = (vary(1.3) - 0.5) * halfWidth * 1.1
        let power = 0.75 + vary(2.1) * 0.7        // plump cone ... slender needle
        let bulgeAt = 0.22 + vary(3.7) * 0.40
        let bulge = 0.10 + vary(5.3) * 0.20
        let steps = 10
        var leftEdge: [CGPoint] = []
        var rightEdge: [CGPoint] = []
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let y = baseY + length * t
            let centre = x + lean * t * t
            let d = (t - bulgeAt) / 0.13
            let body = halfWidth * pow(1 - t, power) * (1 + bulge * exp(-d * d))
            // Each side gets its own roughness so the outline is not a
            // mirrored, perfectly regular cone.
            let wl = body * (1 + 0.14 * sin(t * 9.0 + phase) * t)
            let wr = body * (1 + 0.14 * sin(t * 7.3 + phase * 1.7 + 2) * t)
            leftEdge.append(CGPoint(x: centre - max(0.12, wl), y: y))
            rightEdge.append(CGPoint(x: centre + max(0.12, wr), y: y))
        }
        let path = NSBezierPath()
        path.move(to: leftEdge[0])
        appendSmooth(path, through: leftEdge)
        path.line(to: rightEdge[steps])
        appendSmooth(path, through: Array(rightEdge.reversed()))
        path.close()
        fillGradient(path, from: baseY, to: baseY + length, top: frost, bottom: icicleTip)
        shadeIcicle(path: path, centerX: x, halfWidth: halfWidth)
    }

    /// Gives an icicle volume without thinning it out: a bright sheen on the
    /// side facing the upper-left light and a cool tint on the far side. The
    /// body itself stays solid, only the antialiased outline is soft.
    private static func shadeIcicle(path: NSBezierPath, centerX: CGFloat, halfWidth: CGFloat) {
        guard halfWidth > 0.8, let context = NSGraphicsContext.current?.cgContext else { return }
        let colors = [NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 0.45).cgColor,
                      NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 0).cgColor,
                      NSColor(calibratedRed: 0.52, green: 0.68, blue: 0.92, alpha: 0.34).cgColor]
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors as CFArray,
                                        locations: [0, 0.45, 1]) else { return }
        context.saveGState()
        context.addPath(cgPath(from: path))
        context.clip()
        context.drawLinearGradient(gradient,
                                   start: CGPoint(x: centerX - halfWidth, y: 0),
                                   end: CGPoint(x: centerX + halfWidth, y: 0),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    /// Shades the snow just below `ridge` from the slope of that ridge. The
    /// face of every mound that looks towards the upper-left light turns
    /// bright and the far side falls into cool shadow. The shading is a soft
    /// band of roughly `band` points that hugs the ridge and melts away below
    /// it, so on a deep drift it never runs down as long vertical bars.
    /// Drawn inside the current clip.
    private static func drawRidgeShading(ridge: [CGPoint], band: CGFloat, strength: CGFloat,
                                          in context: CGContext) {
        guard ridge.count > 4, band > 0.5,
              let first = ridge.first, let last = ridge.last, last.x > first.x else { return }
        let count = ridge.count
        var colors: [CGColor] = []
        var locations: [CGFloat] = []
        colors.reserveCapacity(count)
        locations.reserveCapacity(count)

        for i in 0..<count {
            let a = ridge[max(0, i - 1)], b = ridge[min(count - 1, i + 1)]
            let a2 = ridge[max(0, i - 2)], b2 = ridge[min(count - 1, i + 2)]
            // y grows downwards: a positive rise means the snow climbs to the
            // right, so this face is turned towards the light.
            let rise = (a.y - b.y) / max(0.5, b.x - a.x) * 0.75
                     + (a2.y - b2.y) / max(0.5, b2.x - a2.x) * 0.25
            let t = max(-1, min(1, rise * 1.1))
            let color = t >= 0
                ? NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 0.55 * t * strength)
                : NSColor(calibratedRed: 0.38, green: 0.50, blue: 0.75, alpha: 0.60 * -t * strength)
            colors.append(color.cgColor)
            locations.append((ridge[i].x - first.x) / (last.x - first.x))
        }

        guard let streaks = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                       colors: colors as CFArray, locations: locations) else { return }
        // The mask is a strip below the ridge with a blurred lower edge. A
        // wider band only gets a longer fade, not a longer solid part.
        let solid = min(8, band * 0.55)
        let strip = CGMutablePath()
        strip.addLines(between: ridge)
        for point in ridge.reversed() { strip.addLine(to: CGPoint(x: point.x, y: point.y + solid)) }
        strip.closeSubpath()
        let black = CGColor(red: 0, green: 0, blue: 0, alpha: 1)

        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.saveGState()
        context.setShadow(offset: .zero, blur: band - solid, color: black)
        context.setFillColor(black)
        context.addPath(strip)
        context.fillPath()
        context.restoreGState()
        context.setBlendMode(.sourceIn)
        context.drawLinearGradient(streaks,
                                   start: CGPoint(x: first.x, y: 0),
                                   end: CGPoint(x: last.x, y: 0),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.endTransparencyLayer()
        context.restoreGState()
    }

    static func draw(ledge: Ledge, depth: CGFloat, settings: SettingsStore,
                     origin: CGPoint = ScreenGeometry.unionTopLeft.origin) {
        let scale = 0.62 + CGFloat(settings.depth) * 1.55
        // Only present once the window was resized or loose snow landed on
        // it; until then the drift is the plain silhouette at one depth.
        let field = SnowWorld.shared.fields[ledge.id]
        let left = ledge.rect.minX - origin.x
        let span = ledge.rect.width
        let edge = ledge.rect.minY - origin.y
        let visibleSpans: [Range<CGFloat>] = ledge.kind == "bottom"
            ? [ledge.rect.minX..<ledge.rect.maxX]
            : ScreenGeometry.onScreenEdgeSpans(for: ledge.rect, edgeY: ledge.rect.minY)
        guard span > 0, !visibleSpans.isEmpty,
              depth * scale > 0.4 || (field?.hasSnow ?? false) else { return }

        // Clear space between the window's top edge and the menu bar. The
        // drift is compressed into whatever room is available.
        let usableTop = ScreenGeometry.usableTopY(forTopLeft: CGPoint(x: ledge.rect.midX, y: ledge.rect.minY))
        let localUsableTop = usableTop - origin.y

        // The lower contour follows the upper half of the rounded title-bar
        // corner and the drift thins out towards both ends. The ends close
        // along the window sides instead of projecting outwards as horns.
        let offset = field?.offset ?? 0
        let refSpan = field?.refSpan ?? max(1, span)
        let data = profileData(for: ledge, span: refSpan)
        let radius = min(16, span * 0.10)
        let taperLength = min(34, span * 0.2)
        // Sample finely enough that each small mound gets several vertices.
        let samples = max(64, Int(span / 2))
        var crest: [CGPoint] = []
        var contour: [CGPoint] = []
        crest.reserveCapacity(samples + 1)
        contour.reserveCapacity(samples + 1)
        var tallest: CGFloat = 0

        for i in 0...samples {
            let dx = span * CGFloat(i) / CGFloat(samples)
            var taper = min(1, min(dx, span - dx) / max(1, taperLength))
            taper = taper * taper * (3 - 2 * taper)
            // The silhouette is sampled in profile space, which stays put when
            // the window is resized. Columns uncovered by a resize start bare
            // and snow that fell from a window above sits on top of the drift.
            let p = offset + dx
            var drift = depth * scale
            var fallen: CGFloat = 0
            var presence: CGFloat = 1
            if let field = field {
                drift = field.baseDepth(depth, at: p) * scale
                fallen = field.looseDepth(at: p) * scale
                presence = min(1, (drift + fallen) / 1.2)
            }
            let worldX = ledge.rect.minX + dx
            if !visibleSpans.contains(where: { $0.contains(worldX) }) {
                drift = 0
                fallen = 0
                presence = 0
            } else if let capped = SnowWorld.shared.shelterCap(ledgeID: ledge.id, localX: dx,
                                                               depth: depth,
                                                               amount: (drift + fallen) / scale) {
                // Under the arms snow gathers at a third of the normal rate.
                // The cap only trims the drift, never adds to it, so the
                // sheltered stretch blends into the open snow without spikes.
                let target = capped * scale
                let current = drift + fallen
                if target < current {
                    let ratio = target / max(0.001, current)
                    drift *= ratio
                    fallen *= ratio
                    presence = min(1, (drift + fallen) / 1.2)
                }
            }
            // Small mounds have a roughly constant size in points: a thin
            // dusting is already lumpy and a deep drift does not turn spiky.
            let bumpAmp = min(3.6, max(0.9, (drift + fallen) * 0.24)) * presence
            let mass = profileValue(data, p / refSpan,
                                    uniformity: ledge.kind == "bottom" ? 0.30 : 0)
            let body = drift * mass + fallen + bumpAmp * bumpProfile(data, p)
            let thickness = presence < 0.02
                ? 0
                : min(200.0 / 3, max(1.2 * presence, body * (0.28 + 0.72 * taper)))
            let baseY = edge + min(cornerDrop(dx: dx, span: span, radius: radius), radius * 0.55)
            let available = max(0, baseY - localUsableTop)
            let topY = baseY - min(thickness, available)
            crest.append(CGPoint(x: left + dx, y: topY))
            contour.append(CGPoint(x: left + dx, y: baseY))
            tallest = max(tallest, baseY - topY)
        }
        if field != nil, tallest < 0.3 { return }
        let height = field == nil ? depth * scale : tallest
        let bottomY = edge + radius * 0.55
        let topMost = crest.map(\.y).min() ?? (edge - height)

        /// Polyline through `points`, broken wherever the ledge is bare, so
        /// outlines and shadows are only drawn where snow actually lies.
        func coveredRuns(_ points: [CGPoint]) -> NSBezierPath {
            let result = NSBezierPath()
            var open = false
            for i in points.indices {
                guard contour[i].y - crest[i].y > 0.05 else {
                    open = false
                    continue
                }
                if open {
                    result.line(to: points[i])
                } else {
                    result.move(to: points[i])
                    open = true
                }
            }
            return result
        }

        NSGraphicsContext.saveGraphicsState()
        let path = NSBezierPath()
        path.lineJoinStyle = .round
        path.move(to: contour[0])
        for point in contour.dropFirst() { path.line(to: point) }

        // Close the ends on the window's own side lines. Any control point
        // beyond these lines creates the outward flick the rounded crest
        // otherwise hides.
        path.line(to: crest[samples])
        // Straight segments between samples keep the small peaks crisp; a
        // Catmull-Rom pass here would melt the crest back into a smooth wave.
        for point in crest.reversed().dropFirst() { path.line(to: point) }

        path.line(to: contour[0])
        path.close()

        fillPileGradient(path, from: topMost, to: bottomY, height: tallest)
        if let context = NSGraphicsContext.current?.cgContext {
            // The light and shadow faces sit in a band under the crest. On a
            // deep drift the band is a little longer and fainter, and the body
            // below it is left to the plain bright-to-blue-grey ramp.
            let deep = min(1, max(0, (tallest - 16) / 24))
            context.saveGState()
            context.addPath(cgPath(from: path))
            context.clip()
            drawRidgeShading(ridge: crest, band: min(22, max(4, tallest)),
                             strength: 1 - 0.3 * deep, in: context)
            context.restoreGState()
        }

        if height > 3 {
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            let shadow = NSColor(calibratedRed: 0.36, green: 0.48, blue: 0.68, alpha: 1)

            let crestPath = NSBezierPath()
            crestPath.move(to: crest[0])
            for point in crest.dropFirst() { crestPath.line(to: point) }

            // A feathered white band hugs the crest, so the top of every small
            // mound stays pure white above its own light and shadow streaks.
            if let context = NSGraphicsContext.current?.cgContext {
                let band = min(7, max(2.5, height * 0.22))
                context.saveGState()
                context.setShadow(offset: .zero,
                                  blur: band * 0.8,
                                  color: NSColor(calibratedRed: 1, green: 1, blue: 1, alpha: 0.60).cgColor)
                NSColor.white.withAlphaComponent(0.90).setStroke()
                crestPath.lineWidth = band
                crestPath.lineJoinStyle = .round
                crestPath.stroke()
                context.restoreGState()
            }

            // Cool contact shading where the drift meets the title bar.
            if let context = NSGraphicsContext.current?.cgContext,
               let contact = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: [shadow.withAlphaComponent(0).cgColor,
                                                 shadow.withAlphaComponent(0.16).cgColor] as CFArray,
                                        locations: [0, 1]) {
                context.drawLinearGradient(contact,
                                           start: CGPoint(x: 0, y: edge - min(8, height * 0.4)),
                                           end: CGPoint(x: 0, y: bottomY),
                                           options: [])
            }
            NSGraphicsContext.restoreGraphicsState()
        }

        // A soft cast shadow under the lower contour makes the snow sit on the
        // window rather than look like a flat band pasted above it.
        let contactPath = coveredRuns(contour)
        if let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: 2),
                              blur: 4,
                              color: NSColor(calibratedRed: 0.16, green: 0.25, blue: 0.42, alpha: 0.30).cgColor)
            NSColor(calibratedRed: 0.34, green: 0.45, blue: 0.64, alpha: 0.20).setStroke()
            contactPath.lineWidth = 1.2
            contactPath.stroke()
            context.restoreGState()
        }

        // A faint crest highlight reads as fresh, powdery snow on top.
        if settings.slabs && height > 6 {
            let crestPath = coveredRuns(crest)
            crestPath.lineWidth = 1.0
            NSColor.white.withAlphaComponent(0.22).setStroke()
            crestPath.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: - Per-window snow panel

/// A transparent window living at the normal window level, ordered directly
/// above its source window. This is what lets snow sit on top of window A but
/// still be covered by windows B/C/D that are stacked above A.
final class WindowPilePanel: NSPanel {
    let sourceNumber: UInt32
    var ledge: Ledge?
    /// Origin of this panel in the union-top-left space. The renderer subtracts
    /// it from the source window's frame so snow is drawn in panel-local
    /// coordinates: moving the window then only moves this panel, with no
    /// redraw required.
    var panelOrigin: CGPoint = .zero
    /// Content signature used to skip redraws when only the window moved.
    var lastSignature: String?

    /// Extra space above the window for the snow drift and below it for the
    /// icicles. Chosen to cover the maximum possible depths.
    static let topPad: CGFloat = 112
    static let bottomPad: CGFloat = 64

    override var canBecomeKey: Bool { false }

    init(source: UInt32) {
        self.sourceNumber = source
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        // A panel defaults to isFloatingPanel = true which pins it above all
        // normal windows; disable it so the panel can be interleaved by window
        // number with the very windows it is meant to sit among.
        self.isFloatingPanel = false
        self.level = .normal
        self.animationBehavior = .none
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.isReleasedWhenClosed = false
        let view = WindowPileView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.autoresizingMask = [.width, .height]
        view.panel = self
        self.contentView = view
    }
}

final class WindowPileView: NSView {
    weak var panel: WindowPilePanel?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let panel = panel, let ledge = panel.ledge else { return }
        let settings = SnowController.shared.settings
        // Draw relative to the panel's own origin. Because the panel tracks
        // its window, this content is constant while the window moves and the
        // panel can be repositioned without any repaint.
        let origin = panel.panelOrigin
        let depth = SnowWorld.shared.piles[ledge.id] ?? 0
        if SnowWorld.shared.hasSnow(on: ledge.id) {
            SnowPileRenderer.draw(ledge: ledge, depth: depth, settings: settings, origin: origin)
        }
        // Keep the icicles on screen while they thaw, even if the snow on top
        // has already melted completely.
        SnowPileRenderer.drawIcicles(ledge: ledge, settings: settings, origin: origin)

        // Snowballs rolled along this window's edge.
        if let image = Art.image("snowman-ball-1") {
            for ball in SnowController.shared.snowballs(on: ledge.id) {
                let cx = ledge.rect.minX + ball.offsetX - origin.x
                let cy = ledge.rect.minY - origin.y - ball.diameter / 2
                let side = ball.diameter / 0.92
                image.draw(in: NSRect(x: cx - side / 2, y: cy - side / 2,
                                      width: side, height: side))
            }
        }

        // Christmas lights pinned to this window ride along with it.
        for item in SnowController.shared.decorations.items
        where item.kind == "lights" && item.windowNumber == panel.sourceNumber {
            LightStringRenderer.drawWindow(item: item, rect: ledge.rect,
                                           origin: origin, settings: settings)
        }

        // Trees are painted first so a snowman on the same window edge stands
        // in front of them.
        for item in SnowController.shared.decorations.items
        where item.kind == "tree" && item.anchor == "windowTop"
            && item.windowNumber == panel.sourceNumber
            && !TreeState.shared.isMoving(item.id) {
            let center = TreeState.shared.center(for: item)
            ScenePanelView.sharedRenderer.drawTreeFigure(
                item, at: CGPoint(x: center.x - origin.x, y: center.y - origin.y))
        }

        // Snowmen standing on this window share its place in the stack, so a
        // window in front of it covers them. Painted in panel-local space.
        for item in SnowController.shared.decorations.items
        where item.kind == "snowman" && item.anchor == "windowTop"
            && item.windowNumber == panel.sourceNumber
            && !SnowmanState.shared.isMoving(item.id) {
            let center = SnowmanState.shared.center(for: item)
            ScenePanelView.sharedRenderer.drawSnowmanFigure(
                item, at: CGPoint(x: center.x - origin.x, y: center.y - origin.y))
        }
    }
}

// MARK: - Falling snow layer

/// Draws the snow lumps and broken icicles falling at one window's place in
/// the stack. Its panel sits directly above that window, so what falls off
/// window B passes in front of B and behind any window stacked above it.
final class FallingSnowView: NSView {
    let layerNumber: UInt32

    init(layer: UInt32) {
        self.layerNumber = layer
        super.init(frame: ScreenGeometry.union)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let world = SnowWorld.shared
        let origin = ScreenGeometry.unionTopLeft.origin
        let scale = 0.62 + CGFloat(SnowController.shared.settings.depth) * 1.55
        for clump in world.clumps where clump.layer == layerNumber {
            SnowPileRenderer.drawClump(clump, scale: scale, origin: origin)
        }
        for shard in world.shards where shard.layer == layerNumber {
            SnowPileRenderer.drawShard(shard, origin: origin)
        }
    }
}

// MARK: - Snowman hit area

/// A transparent panel sitting over one snowman. It swallows the mouse so a
/// press on the snowman never reaches (and drags or selects inside) the window
/// underneath, and it supplies the pointing-hand cursor. The figure itself is
/// still painted by the front scene panel.
final class SnowmanHitPanel: NSPanel {
    let itemID: UUID
    /// Window whose place in the stack this hit area follows while the snowman
    /// rests on it. Nil while the snowman is airborne.
    var hostWindow: UInt32?
    var lastOrderTime = Date.distantPast

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(itemID: UUID) {
        self.itemID = itemID
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        self.isFloatingPanel = false
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 1)
        self.animationBehavior = .none
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.isReleasedWhenClosed = false
        let view = SnowmanHitView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        view.autoresizingMask = [.width, .height]
        view.panel = self
        self.contentView = view
    }
}

final class SnowmanHitView: NSView {
    weak var panel: SnowmanHitPanel?
    private var dragging = false
    private var scaling = false

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    /// The first click must grab the snowman even while another app is active.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: dragging || scaling ? .closedHand : .openHand)
    }

    /// A tracking area makes the hand cursor reliable even while another app is
    /// active, which is the normal case for a menu-bar app.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.activeAlways, .cursorUpdate,
                                                 .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    private func treeItem() -> PlacedItem? {
        guard let id = panel?.itemID,
              let item = SnowController.shared.decoration(withID: id),
              item.kind == "tree" else { return nil }
        return item
    }

    /// The grow arrow, in this flipped view's coordinates.
    private func handleRect(for item: PlacedItem) -> NSRect? {
        guard let window = window else { return nil }
        let liveScale = TreeState.shared.scale(for: item)
        let h = TreeState.height(scale: liveScale)
        let w = TreeState.width(scale: liveScale)
        let center = TreeState.shared.center(for: item)
        // Three quarters up from the bottom, a fifth of the width in from
        // the right edge.
        let anchor = CGPoint(x: center.x + w / 2 - w / 5, y: center.y - h / 4)
        let topLeft = ScreenGeometry.topLeftOrigin(ofAppKitFrame: window.frame)
        let local = CGPoint(x: anchor.x - topLeft.x, y: anchor.y - topLeft.y)
        return NSRect(x: local.x - 10, y: local.y - 10, width: 20, height: 20)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let item = treeItem(), TreeState.shared.showsHandle(item.id),
              let rect = handleRect(for: item) else { return }
        NSColor(calibratedRed: 0.16, green: 0.58, blue: 0.32, alpha: 0.95).setFill()
        NSBezierPath(ovalIn: rect).fill()
        NSColor(calibratedWhite: 1, alpha: 0.9).setStroke()
        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
        ring.lineWidth = 1
        ring.stroke()

        // Arrow pointing up and to the right.
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let arrow = NSBezierPath()
        arrow.lineWidth = 1.6
        arrow.lineCapStyle = .round
        arrow.move(to: CGPoint(x: c.x - 3.5, y: c.y + 3.5))
        arrow.line(to: CGPoint(x: c.x + 3.5, y: c.y - 3.5))
        arrow.move(to: CGPoint(x: c.x - 0.5, y: c.y - 3.5))
        arrow.line(to: CGPoint(x: c.x + 3.5, y: c.y - 3.5))
        arrow.line(to: CGPoint(x: c.x + 3.5, y: c.y + 0.5))
        arrow.stroke()
    }

    override func cursorUpdate(with event: NSEvent) {
        (dragging || scaling ? NSCursor.closedHand : NSCursor.openHand).set()
    }

    override func mouseEntered(with event: NSEvent) {
        (dragging || scaling ? NSCursor.closedHand : NSCursor.openHand).set()
        if let item = treeItem(), !TreeState.shared.isMoving(item.id) {
            TreeState.shared.setHovered(item.id)
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if !dragging && !scaling {
            NSCursor.arrow.set()
            if treeItem() != nil {
                TreeState.shared.setHovered(nil)
                needsDisplay = true
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let id = panel?.itemID,
              let item = SnowController.shared.decoration(withID: id) else { return }
        if item.kind == "tree",
           let handle = handleRect(for: item),
           handle.contains(convert(event.locationInWindow, from: nil)) {
            scaling = true
            NSCursor.closedHand.set()
            TreeState.shared.beginScale(id, at: SnowController.mouseTopLeft())
            needsDisplay = true
            return
        }
        dragging = true
        window?.invalidateCursorRects(for: self)
        NSCursor.closedHand.set()
        if item.kind == "tree" {
            SnowController.shared.beginTreeDrag(item, at: SnowController.mouseTopLeft())
        } else {
            SnowController.shared.beginSnowmanDrag(item, at: SnowController.mouseTopLeft())
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let id = panel?.itemID,
              let item = SnowController.shared.decoration(withID: id) else { return }
        NSCursor.closedHand.set()
        if scaling {
            TreeState.shared.dragScale(id, to: SnowController.mouseTopLeft())
            needsDisplay = true
        } else if item.kind == "tree" {
            SnowController.shared.dragTree(id, to: SnowController.mouseTopLeft())
        } else {
            SnowController.shared.dragSnowman(id, to: SnowController.mouseTopLeft(), event: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let id = panel?.itemID,
              let item = SnowController.shared.decoration(withID: id) else { return }
        if scaling {
            scaling = false
            NSCursor.openHand.set()
            TreeState.shared.endScale(id)
            needsDisplay = true
            return
        }
        dragging = false
        window?.invalidateCursorRects(for: self)
        NSCursor.openHand.set()
        if item.kind == "tree" {
            SnowController.shared.endTreeDrag(id)
            // The tree falls away from the pointer; do not leave the grow
            // arrow showing where it used to be.
            TreeState.shared.setHovered(nil)
        } else {
            SnowController.shared.endSnowmanDrag(id)
        }
    }
}

// MARK: - Scene rendering

final class ScenePanelView: NSView {
    enum Mode { case back, middle, front, bottom }

    let mode: Mode
    init(mode: Mode) {
        self.mode = mode
        super.init(frame: ScreenGeometry.union)
    }

    /// Drawing-only view used by the per-window panels to paint a snowman in
    /// that window's own coordinate space.
    static let sharedRenderer = ScenePanelView(mode: .front)

    override var isFlipped: Bool { true }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func local(_ point: CGPoint) -> CGPoint {
        let origin = ScreenGeometry.unionTopLeft.origin
        return CGPoint(x: point.x - origin.x, y: point.y - origin.y)
    }

    override var isOpaque: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let settings = SnowController.shared.settings
        let world = SnowWorld.shared

        // The bottom-of-screen pile lives on its own panel placed below the
        // Dock, so the Dock and its icons cover the snow instead of sitting on
        // top of it.
        if mode == .bottom {
            for ledge in world.ledges where ledge.kind == "bottom" {
                let depth = world.piles[ledge.id] ?? 0
                guard world.hasSnow(on: ledge.id) else { continue }
                SnowPileRenderer.draw(ledge: ledge, depth: depth, settings: settings)
            }
            return
        }

        // Each flake is drawn on exactly one layer: behind every window, in a
        // dedicated layer that sits just below the frontmost window, or above
        // everything.
        let flakeLayer = settings.placement
        let drawsFlakes: Bool
        switch mode {
        case .back: drawsFlakes = flakeLayer == .behind
        case .middle: drawsFlakes = flakeLayer == .active
        case .front: drawsFlakes = flakeLayer == .front
        case .bottom: drawsFlakes = false
        }

        for flake in world.flakes where drawsFlakes {
            let point = local(CGPoint(x: flake.x, y: flake.y))
            let radius = flake.radius
            let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)

            // Bigger flakes read as closer to the viewer: they get a soft halo
            // and a dimmer core. The smallest flakes stay crisp points.
            let sizeT = min(1, max(0, (radius - 0.7) / 2.2))
            if settings.softFlakes && sizeT > 0.25 {
                NSColor.white.withAlphaComponent(0.05 + sizeT * 0.06).setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: -radius * (0.9 + sizeT),
                                                 dy: -radius * (0.9 + sizeT))).fill()
                NSColor.white.withAlphaComponent(0.08 + sizeT * 0.07).setFill()
                NSBezierPath(ovalIn: rect.insetBy(dx: -radius * 0.55,
                                                 dy: -radius * 0.55)).fill()
            }
            let coreAlpha = (0.92 - sizeT * 0.34) * (0.45 + flake.depth * 0.55)
            NSColor.white.withAlphaComponent(coreAlpha).setFill()
            NSBezierPath(ovalIn: rect).fill()

            if settings.crystals && radius > 1.5 {
                let spokes = NSBezierPath()
                spokes.lineWidth = 0.7
                for i in 0..<6 {
                    let angle = CGFloat(i) * .pi / 3
                    spokes.move(to: NSPoint(x: point.x, y: point.y))
                    spokes.line(to: NSPoint(x: point.x + cos(angle) * radius * 1.9,
                                            y: point.y + sin(angle) * radius * 1.9))
                }
                NSColor.white.withAlphaComponent(0.55).setStroke()
                spokes.stroke()
            }
        }

        // Automatic collapse, resize and shake all use the same soft clumps.
        // Falling snow and broken icicles normally follow a window's place in
        // the stack and are drawn by its fall panel; only those with no window
        // left to follow end up here.
        if mode == .front {
            let origin = ScreenGeometry.unionTopLeft.origin
            let clumpScale = 0.62 + CGFloat(settings.depth) * 1.55
            for clump in world.clumps where clump.layer == nil {
                SnowPileRenderer.drawClump(clump, scale: clumpScale, origin: origin)
            }
            for shard in world.shards where shard.layer == nil {
                SnowPileRenderer.drawShard(shard, origin: origin)
            }
            for drop in world.droplets {
                let p = local(CGPoint(x: drop.x, y: drop.y))
                let size = max(1, drop.size)
                // A small, slightly elongated water bead with a highlight.
                let body = NSRect(x: p.x - size / 2, y: p.y - size,
                                  width: size, height: size * 1.6)
                NSColor(calibratedRed: 0.80, green: 0.88, blue: 0.96, alpha: 0.88).setFill()
                NSBezierPath(ovalIn: body).fill()
                NSColor.white.withAlphaComponent(0.6).setFill()
                NSBezierPath(ovalIn: NSRect(x: body.minX + size * 0.2,
                                            y: body.minY + size * 0.6,
                                            width: size * 0.32,
                                            height: size * 0.5)).fill()
            }
        }

        // Window/widget piles are drawn by their own per-window panels so each
        // sits between its window and the one above it. The screen-bottom pile
        // has its own panel below the Dock; nothing is drawn here.

        if mode == .front {
            let store = SnowController.shared.decorations
            // Trees go behind every other decoration, most importantly the
            // snowmen that share their window edge or the bottom snow line.
            let isTree: (PlacedItem) -> Bool = { $0.kind == "tree" || $0.kind == "decoratedTree" }
            for item in store.items where isTree(item) { draw(item: item) }
            for item in store.items where !isTree(item) { draw(item: item) }
            for item in store.putAwayItems where item.anchor == "menu" { draw(item: item) }
            // Snowballs carried off a window or thrown past its edge hang in
            // the air above everything until they land again.
            if let image = Art.image("snowman-ball-1") {
                for ball in SnowController.shared.airborneSnowballs() {
                    let p = local(CGPoint(x: ball.x, y: ball.y))
                    let side = ball.diameter / 0.92
                    image.draw(in: NSRect(x: p.x - side / 2, y: p.y - side / 2,
                                          width: side, height: side))
                }
            }
        }
    }

    // MARK: Decorations

    /// Paints one snowman at a point in this view's coordinate space. Landing
    /// wobbles pivot the whole figure about the centre of its feet.
    func drawSnowmanFigure(_ item: PlacedItem, at point: CGPoint) {
        let angle = SnowmanState.shared.tiltAngle(for: item.id)
        guard angle != 0 else {
            drawSnowman(item, at: point)
            return
        }
        let h = SnowmanMetrics.height(scale: item.scale)
        let feet = CGPoint(x: point.x, y: point.y + SnowmanMetrics.footOffset(item.variant) * h)
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: feet.x, yBy: feet.y)
        transform.rotate(byDegrees: angle)
        transform.translateX(by: -feet.x, yBy: -feet.y)
        transform.concat()
        drawSnowman(item, at: point)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Paints one Christmas tree (and its ornaments) centred on a point.
    func drawTreeFigure(_ item: PlacedItem, at point: CGPoint) {
        let scale = CGFloat(TreeState.shared.scale(for: item))
        let h = 180 * scale
        if let image = Art.image("tree") {
            drawCentered(image, at: point, height: h)
        }
        // Ornaments hung at a chosen spot, stored relative to the tree. They
        // are drawn at twice their base size.
        let ornamentBoost: CGFloat = 2
        let w = h * 0.853
        for spot in item.spots ?? [] {
            guard let image = Art.image(spot.image) else { continue }
            let x = point.x + CGFloat(spot.dx) * w
            let y = point.y + CGFloat(spot.dy) * h
            drawCentered(image, at: CGPoint(x: x, y: y),
                         height: h * CGFloat(spot.size) * ornamentBoost)
        }
        for (index, ornament) in item.details.enumerated() {
            guard let image = Art.image(ornament) else { continue }
            let column = index % 4
            let row = index / 4
            let x = point.x + (CGFloat(column) - 1.5) * 30 * scale
            let y = point.y + (CGFloat(row) - 1) * 34 * scale
            drawCentered(image, at: CGPoint(x: x, y: y), height: 40 * scale)
        }
    }

    private func drawCentered(_ image: NSImage, at point: CGPoint, height: CGFloat,
                              rotation: CGFloat = 0, flipped: Bool = false,
                              widthScale: CGFloat = 1) {
        let ratio = image.size.height > 0 ? image.size.width / image.size.height : 1
        let width = height * ratio * widthScale
        let rect = NSRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
        if rotation == 0 && !flipped {
            image.draw(in: rect)
            return
        }
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: point.x, yBy: point.y)
        if flipped { transform.scaleX(by: -1, yBy: 1) }
        transform.rotate(byDegrees: rotation)
        transform.translateX(by: -point.x, yBy: -point.y)
        transform.concat()
        image.draw(in: rect)
        NSGraphicsContext.restoreGraphicsState()
    }

    private static let snowmanImageContext = CIContext(options: nil)
    private static var cachedRedHat: NSImage?
    private static var cachedRedScarf: NSImage?

    /// The top hat with its white band painted solid Christmas red. The band
    /// is the only wide, mostly bright horizontal stripe in the artwork, so
    /// it is found by scanning rows; recolouring just those rows keeps the
    /// crown and brim black, and a luminance ramp keeps the band's own
    /// shading instead of flattening it into one flat colour.
    private func redSnowmanHat() -> NSImage? {
        if let image = Self.cachedRedHat { return image }
        guard let source = Art.image("snowman-tophat") else { return nil }
        guard let cgImage = source.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return source }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return source }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return source }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(width),
                                         height: CGFloat(height)))
        let rowBytes = width * 4
        // Premultiplied pixel -> (unpremultiplied luminance, alpha).
        func sample(_ index: Int) -> (CGFloat, CGFloat) {
            let alpha = CGFloat(pixels[index + 3]) / 255
            guard alpha > 0.02 else { return (0, alpha) }
            let r = CGFloat(pixels[index]) / 255 / alpha
            let g = CGFloat(pixels[index + 1]) / 255 / alpha
            let b = CGFloat(pixels[index + 2]) / 255 / alpha
            return ((r + g + b) / 3, alpha)
        }
        var bandRows = [Bool](repeating: false, count: height)
        for y in 0..<height {
            var opaque = 0
            var bright = 0
            for x in 0..<width {
                let (luminance, alpha) = sample(y * rowBytes + x * 4)
                guard alpha > 0.5 else { continue }
                opaque += 1
                if luminance > 0.4 { bright += 1 }
            }
            bandRows[y] = opaque > width / 5 && CGFloat(bright) > CGFloat(opaque) * 0.5
        }
        let red = (r: CGFloat(0.78), g: CGFloat(0.03), b: CGFloat(0.05))
        for y in 0..<height where bandRows[y] {
            for x in 0..<width {
                let index = y * rowBytes + x * 4
                let (luminance, alpha) = sample(index)
                guard alpha > 0.02 else { continue }
                let mix = min(1, max(0, (luminance - 0.10) / 0.25))
                guard mix > 0 else { continue }
                let r = CGFloat(pixels[index]) / 255 / alpha
                let g = CGFloat(pixels[index + 1]) / 255 / alpha
                let b = CGFloat(pixels[index + 2]) / 255 / alpha
                let nr = red.r * mix + r * (1 - mix)
                let ng = red.g * mix + g * (1 - mix)
                let nb = red.b * mix + b * (1 - mix)
                pixels[index] = UInt8(max(0, min(255, nr * alpha * 255)))
                pixels[index + 1] = UInt8(max(0, min(255, ng * alpha * 255)))
                pixels[index + 2] = UInt8(max(0, min(255, nb * alpha * 255)))
            }
        }
        guard let output = context.makeImage() else { return source }
        let image = NSImage(cgImage: output, size: source.size)
        Self.cachedRedHat = image
        return image
    }

    private func redSnowmanScarf() -> NSImage? {
        if let image = Self.cachedRedScarf { return image }
        let source = Art.image("snowman-scarf")
        guard let cgImage = source?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let tint = CIFilter(name: "CIColorMatrix") else {
            return source
        }
        let input = CIImage(cgImage: cgImage)
        tint.setValue(input, forKey: kCIInputImageKey)
        tint.setValue(CIVector(x: 0, y: 0, z: 0, w: 0.82), forKey: "inputRVector")
        tint.setValue(CIVector(x: 0.07, y: 0.07, z: 0.07, w: 0), forKey: "inputGVector")
        tint.setValue(CIVector(x: 0.06, y: 0.06, z: 0.06, w: 0), forKey: "inputBVector")
        tint.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
        tint.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBiasVector")
        guard let output = tint.outputImage,
              let result = Self.snowmanImageContext.createCGImage(output, from: output.extent) else {
            return source
        }
        let image = NSImage(cgImage: result, size: source!.size)
        Self.cachedRedScarf = image
        return image
    }

    private func drawSnowman(_ item: PlacedItem, at point: CGPoint) {
        let h = SnowmanMetrics.height(scale: item.scale)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: point.x + x * h, y: point.y + y * h)
        }
        let parts = Set(item.details)
        let armSnow = SnowmanState.shared.armLevels(for: item.id)

        // Arms sit behind the three snowballs, with the cut ends tucked into
        // the middle ball and the forked tips pointing outwards. Any snow on
        // an arm is drawn with it, so the snowballs cover the inner ends.
        for (index, arm) in SnowmanMetrics.arms.enumerated() {
            drawArm(arm, at: at(arm.x, arm.y),
                    height: h * arm.height,
                    snow: armSnow.indices.contains(index) ? armSnow[index] : 0,
                    seed: item.id.hashValue &+ index &* 977)
        }

        // The two-ball build is the standard figure with its bottom ball left
        // off; everything above it keeps the standard anchors.
        let twoBall = item.variant == "twoBall"

        if !twoBall, let ball = Art.image("snowman-ball-3") {
            let part = SnowmanMetrics.bottomBall
            drawCentered(ball, at: at(part.x, part.y), height: h * part.height,
                         widthScale: part.widthScale)
        }
        if let ball = Art.image("snowman-ball-2") {
            let part = SnowmanMetrics.middleBall
            drawCentered(ball, at: at(part.x, part.y), height: h * part.height)
        }
        if let ball = Art.image("snowman-ball-1") {
            let part = SnowmanMetrics.headBall
            drawCentered(ball, at: at(part.x, part.y), height: h * part.height)
        }

        if parts.contains("snowman-tophat"), let hat = redSnowmanHat() {
            let part = SnowmanMetrics.topHat
            // The top hat artwork has empty space under the brim, so it needs
            // pulling down to sit flush on the head.
            drawCentered(hat, at: at(part.x, part.y),
                         height: h * part.height,
                         widthScale: part.widthScale)
        } else {
            let scale = SnowmanMetrics.softHatScale
            for hat in SnowmanMetrics.alternateHats where parts.contains(hat.name) {
                if let image = Art.image(hat.name) {
                    // The soft hats have padding under the brim in their
                    // artwork, so pinning the image's bottom leaves them
                    // hovering; drop most of the growth instead.
                    let lift = max(0, (scale - 1) * hat.part.height / 2) * 0.25
                    drawCentered(image, at: at(hat.part.x, hat.part.y - lift),
                                 height: h * hat.part.height * scale)
                }
                break
            }
        }

        if parts.contains("snowman-coal"), let coal = Art.image("snowman-coal") {
            for eye in SnowmanMetrics.eyeOffsets {
                drawCentered(coal, at: at(eye.x, eye.y),
                             height: h * SnowmanMetrics.eyeHeight)
            }
            for dot in SnowmanMetrics.mouthOffsets {
                drawCentered(coal, at: at(dot.x, dot.y),
                             height: h * SnowmanMetrics.mouthHeight)
            }
            for button in SnowmanMetrics.buttonOffsets {
                drawCentered(coal, at: at(button.x, button.y),
                             height: h * SnowmanMetrics.buttonHeight)
            }
        }

        if parts.contains("snowman-carrot-nose"),
           let carrot = Art.image("snowman-carrot-nose") {
            let part = SnowmanMetrics.carrotNose
            drawCentered(carrot, at: at(part.x, part.y),
                         height: h * part.height)
        } else if parts.contains("snowman-carrot"), let carrot = Art.image("snowman-carrot") {
            let part = SnowmanMetrics.carrot
            drawCentered(carrot, at: at(part.x, part.y),
                         height: h * part.height)
        }

        if parts.contains("snowman-scarf"), let scarf = redSnowmanScarf() {
            let part = SnowmanMetrics.scarf
            drawCentered(scarf, at: at(part.x, part.y), height: h * part.height,
                         widthScale: part.widthScale)
        }
        if parts.contains("snowman-bowtie"), let bow = Art.image("snowman-bowtie") {
            let part = SnowmanMetrics.bowtie
            drawCentered(bow, at: at(part.x, part.y), height: h * part.height)
        }
        if parts.contains("snowman-mitten"), let mitten = Art.image("snowman-mitten") {
            for (index, glove) in SnowmanMetrics.mittenOffsets.enumerated() {
                drawCentered(mitten, at: at(glove.x, glove.y),
                             height: h * SnowmanMetrics.mittenHeight,
                             rotation: SnowmanMetrics.mittenAngles[index],
                             flipped: true)
            }
        }

        // Parts that hang from one arm or poke out of one side of the mouth
        // remember which side they were put on.
        let sides = item.partSides ?? [:]

        if parts.contains("snowman-pinecone"), let cone = Art.image("snowman-pinecone") {
            let left = sides["snowman-pinecone"] == "left"
            drawCentered(cone, at: at(left ? -0.455 : 0.455, -0.145),
                         height: h * 0.14, flipped: left)
        }
        if parts.contains("snowman-broom"), let broom = Art.image("snowman-broom") {
            // The broom pivots about its middle, which sits exactly on the arm
            // tip, and makes a 120° angle with the branch. The left broom is
            // swung 120° clockwise around the middle of its brush head, so its
            // centre moves to keep that head in place.
            let left = sides["snowman-broom"] == "left"
            drawCentered(broom, at: at(left ? -0.504 : 0.453, left ? -0.133 : -0.124),
                         height: h * 0.34,
                         rotation: left ? 72 : -42, flipped: left)
        }
        if parts.contains("snowman-pipe"), let pipe = Art.image("snowman-pipe") {
            // The stem points right, towards the left corner of the mouth.
            drawCentered(pipe, at: at(-0.13, -0.21), height: h * 0.17)
        }

        // Keep additional manually added parts usable without disturbing the
        // ready-made face and clothing anchors above.
        let handled: Set<String> = [
            "snowman-tophat", "snowman-santa-hat", "snowman-beanie", "snowman-bucket",
            "snowman-earmuffs", "snowman-scarf", "snowman-bowtie", "snowman-mitten",
            "snowman-coal", "snowman-carrot", "snowman-carrot-nose", "snowman-stick-arm",
            "snowman-pinecone", "snowman-broom", "snowman-pipe"
        ]
        var extraIndex = 0
        for part in item.details where !handled.contains(part) {
            guard let image = Art.image(part) else { continue }
            let column = extraIndex % SnowmanMetrics.extraColumns
            let row = extraIndex / SnowmanMetrics.extraColumns
            let x = (CGFloat(column) - 1.5) * SnowmanMetrics.extraGridStepX
            let y = SnowmanMetrics.extraGridStartY + CGFloat(row) * SnowmanMetrics.extraGridStepY
            drawCentered(image, at: at(x, y), height: h * SnowmanMetrics.extraPartHeight)
            extraIndex += 1
        }

        drawArmIcicles(item, at: point, height: h)
    }

    /// Icicles hanging under the arms. They live in the snowman's own space so
    /// they swing with a landing wobble, while each spike hangs straight down.
    private func drawArmIcicles(_ item: PlacedItem, at point: CGPoint, height h: CGFloat) {
        guard SnowController.shared.settings.icicles else { return }
        let states = SnowmanState.shared.armIcicles(for: item.id)
        for state in states where state.length > 0.6 {
            let offset = SnowmanMetrics.armIcicleAnchor(
                arm: state.arm, u: state.u, height: h)
            let grown = min(1, state.length / max(1, state.maxLength))
            let base = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
            // A small collar of ice welds the spike to the wood, so even the
            // thinnest tip reads as attached rather than floating.
            NSColor(calibratedRed: 0.93, green: 0.97, blue: 1.0, alpha: 0.95).setFill()
            NSBezierPath(ovalIn: NSRect(x: base.x - 1.2, y: base.y - 1.7,
                                        width: 2.4, height: 2.6)).fill()
            SnowPileRenderer.drawIcicleAt(
                x: base.x,
                baseY: base.y,
                length: state.length,
                halfWidth: max(0.5, state.width / 2 * (0.5 + 0.5 * grown)),
                phase: state.phase)
        }
    }

    /// Draws one stick arm together with the snow lying on it. The snow shares
    /// the arm's transform so it stays glued to the stick while it tilts.
    private func drawArm(_ arm: SnowmanMetrics.Arm, at point: CGPoint,
                         height: CGFloat, thickness: CGFloat = 1,
                         snow: CGFloat, seed: Int) {
        guard let image = Art.image("snowman-stick-arm") else { return }
        // The stick runs across the square artwork, so stretching only the
        // rect's height thickens it without making it longer.
        let rect = NSRect(x: point.x - height / 2, y: point.y - height * thickness / 2,
                          width: height, height: height * thickness)
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: point.x, yBy: point.y)
        if arm.flipped { transform.scaleX(by: -1, yBy: 1) }
        transform.rotate(byDegrees: arm.rotation)
        transform.translateX(by: -point.x, yBy: -point.y)
        transform.concat()
        image.draw(in: rect)
        drawArmSnow(level: snow, center: point, height: height,
                    thickness: thickness, seed: seed)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A band of snow on the upper side of an arm. Its silhouette is built
    /// from the same stable noise the window drifts use — uneven lumps at
    /// unrelated positions and sizes — so the crest never reads as a regular
    /// scalloped stripe, yet stays identical every frame.
    private func drawArmSnow(level: CGFloat, center: CGPoint, height s: CGFloat,
                             thickness: CGFloat = 1, seed: Int) {
        let t = min(1, max(0, level))
        guard t > 0.02 else { return }
        let startX = center.x + SnowmanMetrics.ArmSnow.startX * s
        let endX = center.x + SnowmanMetrics.ArmSnow.endX * s
        let baseY = center.y + SnowmanMetrics.ArmSnow.baseY * thickness * s
        let minThickness = SnowmanMetrics.ArmSnow.minThickness * s
        let maxThickness = SnowmanMetrics.ArmSnow.maxThickness * s
        let thickness = minThickness + (maxThickness - minThickness) * t
        let length = endX - startX
        let key = "arm\(seed)"

        // Large masses: a handful of gaussian lumps with independent centres,
        // widths and heights.
        let lumpCount = 3 + Int(SnowPileRenderer.stableNoise(key, 0) * 3)
        var lumps: [(center: CGFloat, spread: CGFloat, height: CGFloat)] = []
        for i in 0..<lumpCount {
            let c = 0.04 + SnowPileRenderer.stableNoise(key + "c", i * 3) * 0.90
            let w = 0.035 + SnowPileRenderer.stableNoise(key + "w", i * 3 + 1) * 0.10
            let hgt = 0.35 + SnowPileRenderer.stableNoise(key + "h", i * 3 + 2) * 0.60
            lumps.append((c, w, hgt))
        }
        // Mid-size undulations from a smooth noise lattice.
        let lattice = (0..<9).map { SnowPileRenderer.stableNoise(key + "n", $0) }
        func ripple(_ u: CGFloat) -> CGFloat {
            let pos = u * CGFloat(lattice.count - 1)
            let i = min(lattice.count - 2, Int(pos))
            var f = pos - CGFloat(i)
            f = f * f * (3 - 2 * f)
            return lattice[i] + (lattice[i + 1] - lattice[i]) * f - 0.5
        }

        func crest(_ u: CGFloat) -> CGFloat {
            var value: CGFloat = 0.30
            for lump in lumps {
                let d = (u - lump.center) / lump.spread
                value += lump.height * exp(-d * d) * 0.52
            }
            value += ripple(u) * 0.20
            // The forked tip carries less snow and thins out.
            value *= min(1, u / 0.07) * (1 - 0.42 * u * u)
            return max(0.12, min(1.05, value))
        }

        NSColor.white.withAlphaComponent(0.96).setFill()
        let steps = 40
        let band = NSBezierPath()
        band.move(to: CGPoint(x: startX, y: baseY + thickness * 0.30))
        for i in 0...steps {
            let u = CGFloat(i) / CGFloat(steps)
            band.line(to: CGPoint(x: startX + length * u,
                                  y: baseY - thickness * (0.06 + 0.54 * crest(u))))
        }
        band.line(to: CGPoint(x: endX, y: baseY + thickness * 0.30))
        band.close()
        band.fill()

        // Tiny clumps riding the crest at irregular spots.
        let clumps = 3 + Int(SnowPileRenderer.stableNoise(key + "k", 0) * 3)
        for i in 0..<clumps {
            let u = 0.08 + SnowPileRenderer.stableNoise(key + "p", i * 2) * 0.78
            let radius = thickness * (0.08 + SnowPileRenderer.stableNoise(key + "r", i * 2 + 1) * 0.09)
            let cx = startX + length * u
            let cy = baseY - thickness * (0.06 + 0.54 * crest(u)) + radius * 0.35
            NSBezierPath(ovalIn: NSRect(x: cx - radius, y: cy - radius * 0.75,
                                        width: radius * 2, height: radius * 1.5)).fill()
        }
        // A cool underside gives the snow a little volume.
        NSColor(calibratedRed: 0.80, green: 0.87, blue: 0.96, alpha: 0.55).setFill()
        let shade = NSRect(x: startX + length * 0.04,
                           y: baseY - thickness * 0.10,
                           width: length * 0.92,
                           height: thickness * 0.10)
        NSBezierPath(roundedRect: shade, xRadius: thickness * 0.05,
                     yRadius: thickness * 0.05).fill()
    }

    private func draw(item: PlacedItem) {
        let point = local(CGPoint(x: item.x, y: item.y))
        if item.kind == "lights" {
            // Window-pinned strings are drawn by that window's own panel so
            // they follow it and stay occluded by whatever covers the window.
            if item.windowNumber == nil {
                LightStringRenderer.drawFree(item: item, at: point,
                                             settings: SnowController.shared.settings)
            }
            return
        }
        if item.kind == "snowman" {
            // A resting snowman hosted by a window is painted by that window's
            // own panel, so it shares the window's place in the stack and is
            // covered by windows in front of it. Airborne snowmen and those on
            // the screen bottom stay above every window.
            if !SnowmanState.shared.isMoving(item.id),
               item.anchor == "windowTop", item.windowNumber != nil {
                return
            }
            drawSnowmanFigure(item, at: local(SnowmanState.shared.center(for: item)))
            return
        }
        if item.kind == "tree" || item.kind == "decoratedTree" {
            if item.kind == "tree" {
                // Like a snowman: a resting tree hosted by a window is painted
                // by that window's own panel.
                if !TreeState.shared.isMoving(item.id),
                   item.anchor == "windowTop", item.windowNumber != nil {
                    return
                }
                drawTreeFigure(item, at: local(TreeState.shared.center(for: item)))
                return
            }
            drawTreeFigure(item, at: point)
            return
        }
        guard let kind = DecorationKind(rawValue: item.kind), let image = Art.image(kind.imageName) else { return }
        let height: CGFloat = (kind == .wreath || kind == .tree) ? 110 : 72
        drawCentered(image, at: point, height: height * CGFloat(item.scale), rotation: item.rotation)
    }

    /// Returns the on/off (or brightness) state of one bulb for a twinkle mode.
    static func bulbIsLit(mode: TwinkleMode, index: Int, count: Int, time: TimeInterval, rate: Double) -> Bool {
        let t = time * rate
        let i = Double(index)
        switch mode {
        case .steady: return true
        case .twinkle: return sin(t * 2.4 + i * 1.7) > -0.55
        case .slowFade: return sin(t * 0.6 + i * 0.3) > -0.2
        case .chase:
            let head = t * 4.0
            let distance = (i - head).truncatingRemainder(dividingBy: Double(count))
            return distance >= 0 && distance < 3
        case .wave: return sin(t * 1.5 - i * 0.6) > 0
        case .alternate: return (index + Int(t)) % 2 == 0
        case .blink: return Int(t * 2) % 2 == 0
        case .sparkle: return sin(t * 3.1 + i * 2.3) * sin(t * 1.7 + i) > 0.1
        }
    }

    private func drawLights(item: PlacedItem, at point: CGPoint) {
        LightStringRenderer.drawFree(item: item, at: point,
                                     settings: SnowController.shared.settings)
    }
}

// MARK: - Christmas lights

/// Draws the sagging wire plus the glowing bulbs, for both desktop strings and
/// strings pinned along a window's top edge or around its whole frame.
enum LightStringRenderer {
    static func drawFree(item: PlacedItem, at point: CGPoint, settings: SettingsStore) {
        let scale = CGFloat(item.scale)
        drawStrand(from: CGPoint(x: point.x - 110 * scale, y: point.y),
                   to: CGPoint(x: point.x + 110 * scale, y: point.y),
                   sag: 34 * scale,
                   inward: CGPoint(x: 0, y: 1),
                   settings: settings,
                   scale: scale,
                   seed: item.id.hashValue & Int.max,
                   time: Date().timeIntervalSince1970)
    }

    static func drawWindow(item: PlacedItem, rect: CGRect, origin: CGPoint,
                           settings: SettingsStore) {
        let scale = CGFloat(item.scale)
        let x0 = rect.minX - origin.x
        let x1 = rect.maxX - origin.x
        let y0 = rect.minY - origin.y
        let y1 = rect.maxY - origin.y
        let inset: CGFloat = 5
        let time = Date().timeIntervalSince1970
        let seed = item.id.hashValue & Int.max

        if item.anchor == "around" {
            let sag = min(16 * scale, rect.width * 0.03)
            drawStrand(from: CGPoint(x: x0 + inset, y: y0 + inset),
                       to: CGPoint(x: x1 - inset, y: y0 + inset),
                       sag: sag, inward: CGPoint(x: 0, y: 1),
                       settings: settings, scale: scale, seed: seed, time: time)
            drawStrand(from: CGPoint(x: x1 - inset, y: y0 + inset),
                       to: CGPoint(x: x1 - inset, y: y1 - inset),
                       sag: sag, inward: CGPoint(x: -1, y: 0),
                       settings: settings, scale: scale, seed: seed + 3, time: time)
            drawStrand(from: CGPoint(x: x1 - inset, y: y1 - inset),
                       to: CGPoint(x: x0 + inset, y: y1 - inset),
                       sag: sag, inward: CGPoint(x: 0, y: -1),
                       settings: settings, scale: scale, seed: seed + 7, time: time)
            drawStrand(from: CGPoint(x: x0 + inset, y: y1 - inset),
                       to: CGPoint(x: x0 + inset, y: y0 + inset),
                       sag: sag, inward: CGPoint(x: 1, y: 0),
                       settings: settings, scale: scale, seed: seed + 11, time: time)
        } else {
            // A slack string that dips into the title bar, as in the reference.
            let sag = min(26 * scale, rect.width * 0.035)
            drawStrand(from: CGPoint(x: x0 + 10, y: y0 + 3),
                       to: CGPoint(x: x1 - 10, y: y0 + 3),
                       sag: sag, inward: CGPoint(x: 0, y: 1),
                       settings: settings, scale: scale, seed: seed, time: time)
        }
    }

    private static func drawStrand(from start: CGPoint, to end: CGPoint,
                                   sag: CGFloat, inward: CGPoint,
                                   settings: SettingsStore, scale: CGFloat,
                                   seed: Int, time: TimeInterval) {
        let length = hypot(end.x - start.x, end.y - start.y)
        guard length > 24 else { return }
        let spacing = max(16, (34 - CGFloat(settings.bulbDensity) * 16) * scale)
        let count = max(3, Int(length / spacing))

        let wire = NSBezierPath()
        var points: [CGPoint] = []
        points.reserveCapacity(count + 1)
        for i in 0...count {
            let t = CGFloat(i) / CGFloat(count)
            let bell = sin(t * .pi)
            let point = CGPoint(x: start.x + (end.x - start.x) * t + inward.x * sag * bell,
                                y: start.y + (end.y - start.y) * t + inward.y * sag * bell)
            points.append(point)
            if i == 0 { wire.move(to: point) } else { wire.line(to: point) }
        }
        NSColor(calibratedRed: 0.12, green: 0.24, blue: 0.14, alpha: 0.9).setStroke()
        wire.lineWidth = 1.6 * scale
        wire.stroke()

        let palette = settings.colorScheme.colors
        let rate = 0.8 + settings.twinkleSpeed * 5
        let radius = (3 + CGFloat(settings.bulbSize) * 5) * scale
        let paletteCount = max(1, palette.count)
        for (i, point) in points.enumerated() {
            let color = palette[(i + seed % paletteCount) % paletteCount]
            let lit = ScenePanelView.bulbIsLit(mode: settings.twinkleMode,
                                               index: i + seed % 7,
                                               count: count,
                                               time: time,
                                               rate: rate)
            // Bulbs hang a little off the wire, towards the inside.
            let center = CGPoint(x: point.x + inward.x * radius * 0.7,
                                 y: point.y + inward.y * radius * 0.7)
            if lit {
                color.withAlphaComponent(0.12).setFill()
                NSBezierPath(ovalIn: NSRect(x: center.x - radius * 2.1,
                                            y: center.y - radius * 2.1,
                                            width: radius * 4.2, height: radius * 4.2)).fill()
                color.withAlphaComponent(0.26).setFill()
                NSBezierPath(ovalIn: NSRect(x: center.x - radius * 1.4,
                                            y: center.y - radius * 1.4,
                                            width: radius * 2.8, height: radius * 2.8)).fill()
            }
            color.withAlphaComponent(lit ? 0.98 : 0.32).setFill()
            NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius,
                                        width: radius * 2, height: radius * 2)).fill()
            NSColor.white.withAlphaComponent(lit ? 0.42 : 0.12).setFill()
            NSBezierPath(ovalIn: NSRect(x: center.x - radius * 0.4,
                                        y: center.y - radius * 0.45,
                                        width: radius * 0.5, height: radius * 0.5)).fill()
        }
    }
}

// MARK: - Overlay manager

final class SnowOverlay {
    static let shared = SnowOverlay()

    let backPanel = ScenePanel(level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1))
    // Sits above the desktop but below the Dock, so the bottom-of-screen snow
    // is covered by the Dock instead of drawing over it.
    let bottomPanel = ScenePanel(level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1))
    let frontPanel = ScenePanel(level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow))))
    /// Flakes for the "behind the current window" mode. It lives at the normal
    /// window level and is ordered just below whatever window is frontmost, so
    /// it covers every other window but stays behind the one in use.
    let middlePanel = ScenePanel(level: .normal)
    let placementPanel = PlacementPanel()
    let partPanel = PartPlacementPanel()

    private var pilePanels: [UInt32: WindowPilePanel] = [:]
    /// One invisible hit panel per snowman, so the mouse never falls through to
    /// the window the snowman is standing on.
    private var snowmanPanels: [UUID: SnowmanHitPanel] = [:]
    /// One full-screen layer per window that currently has snow or ice falling
    /// at its place in the stack. They only exist while something is in the air.
    private var fallPanels: [UInt32: ScenePanel] = [:]
    private var lastFallOrder = Date.distantPast
    /// Last stacking order pushed to the window server, used to skip redundant
    /// per-frame re-ordering of the snow panels.
    private var lastPanelOrder: [UInt32] = []
    private var lastOrderRefresh = Date.distantPast
    /// Frontmost window the middle flake layer was last slotted under.
    private var flakeLayerWindow: UInt32?
    private var flakeLayerPlacement: SnowPlacement?

    private init() {
        backPanel.contentView = ScenePanelView(mode: .back)
        middlePanel.contentView = ScenePanelView(mode: .middle)
        bottomPanel.contentView = ScenePanelView(mode: .bottom)
        frontPanel.contentView = ScenePanelView(mode: .front)
    }

    func install() {
        backPanel.orderFront(nil)
        bottomPanel.orderFront(nil)
        frontPanel.orderFront(nil)
        // The middle layer only appears in the "behind the current window"
        // mode; syncWindowPiles decides when it is needed.
    }

    /// Rebuilds the per-window snow panels and, crucially, re-orders them so
    /// each panel sits directly above its own window. Walking the windows from
    /// bottom to top yields the interleaved stack: a, snow-a, b, snow-b, c,
    /// snow-c, d, snow-d — so snow on A is covered by B/C/D above it.
    func syncWindowPiles() {
        let world = SnowWorld.shared
        let stacked = WindowTracker.shared.windowsBackToFront()
        let litWindows = Set(SnowController.shared.decorations.items.compactMap {
            $0.kind == "lights" ? $0.windowNumber : nil
        })
        let snowmanWindows = Set(SnowController.shared.decorations.items.compactMap {
            $0.kind == "snowman" && $0.anchor == "windowTop" ? $0.windowNumber : nil
        })
        let treeWindows = Set(SnowController.shared.decorations.items.compactMap {
            $0.kind == "tree" && $0.anchor == "windowTop" ? $0.windowNumber : nil
        })

        var desired: [UInt32: Ledge] = [:]
        for ledge in world.ledges {
            guard let number = ledge.windowNumber else { continue }
            let hasPile = world.hasSnow(on: ledge.id)
            let hasIcicles = (world.icicles[ledge.id] ?? []).contains { $0.length > 0.4 }
            guard hasPile || hasIcicles || litWindows.contains(number)
                    || snowmanWindows.contains(number)
                    || treeWindows.contains(number) else { continue }
            desired[number] = ledge
        }

        // Windows that only carry lights, a standing snowman or a tree still
        // need a panel, even when snow settling is disabled for that window.
        for window in stacked where (litWindows.contains(window.id)
                                     || snowmanWindows.contains(window.id)
                                     || treeWindows.contains(window.id))
            && desired[window.id] == nil {
            desired[window.id] = Ledge(id: "w\(window.id)", rect: window.frame,
                                       kind: "window", windowNumber: window.id)
        }

        // Panels whose window closed or whose pile melted away.
        for (number, panel) in pilePanels where desired[number] == nil {
            panel.orderOut(nil)
            pilePanels.removeValue(forKey: number)
            lastPanelOrder = []
        }

        // Order bottom-to-top so every panel lands immediately above its source.
        var order: [UInt32] = []
        for window in stacked {
            guard let ledge = desired[window.id] else { continue }
            let hasLights = litWindows.contains(window.id)
            let panel: WindowPilePanel
            if let existing = pilePanels[window.id] {
                panel = existing
            } else {
                panel = WindowPilePanel(source: window.id)
                pilePanels[window.id] = panel
            }

            // The panel is just big enough for the window plus its snow/icicle
            // margins. Its origin is tied to the window, so a moving window is
            // handled by setFrameOrigin — a window-server move with no repaint.
            layoutPanel(panel, for: ledge)

            // Repaint only when the snow content itself changed (pile depth,
            // icicle lengths, or the room above the window). Pure window
            // movement needs no repaint at all.
            let depth = world.piles[ledge.id] ?? 0
            let icicleSum = (world.icicles[ledge.id] ?? []).reduce(CGFloat(0)) { $0 + $1.length }
            let room = max(0, ledge.rect.minY
                           - ScreenGeometry.usableTopY(forTopLeft: CGPoint(x: ledge.rect.midX,
                                                                          y: ledge.rect.minY)))
            let roomKey = Int(min(90, room) / 4)
            let fieldVersion = world.fields[ledge.id]?.version ?? 0
            let signature = "\(Int(depth * 8))_\(Int(icicleSum * 4))_\(world.icicles[ledge.id]?.count ?? 0)_\(roomKey)_\(fieldVersion)"
            if panel.lastSignature != signature {
                panel.lastSignature = signature
                panel.contentView?.needsDisplay = true
            }
            // Twinkling bulbs animate, so lit windows repaint every frame.
            // A standing snowman animates too (wobble, arm snow, icicles).
            if hasLights || snowmanWindows.contains(window.id) || treeWindows.contains(window.id) {
                panel.contentView?.needsDisplay = true
            }
            order.append(window.id)
        }

        // Re-ordering is a window-server round trip per panel, so it normally
        // runs only when the stacking changes. Clicking or dragging a window
        // makes the system raise that window above its own snow panel without
        // changing the relative order we see, so a forced re-order is also
        // needed shortly after any click and as a periodic safety net.
        let forceOrder = Date().timeIntervalSince(lastOrderRefresh) > 0.5
        if forceOrder || order != lastPanelOrder {
            lastOrderRefresh = Date()
            lastPanelOrder = order
            for number in order {
                guard let pile = pilePanels[number] else { continue }
                pile.order(.above, relativeTo: Int(number))
                // The snowman's hit area must stay above its window's drift,
                // otherwise clicks land on the drift panel or the window.
                for hit in snowmanPanels.values
                where hit.hostWindow == number && hit.isVisible {
                    hit.order(.above, relativeTo: pile.windowNumber)
                }
            }
        }

        updateFlakeLayer(stacked: stacked, force: forceOrder)
    }

    /// Keeps a fall layer directly above every window that has something
    /// falling at its place in the stack, and repaints those layers. Called on
    /// every frame, also during a drag.
    func syncFallLayers() {
        let world = SnowWorld.shared
        var layers = Set(world.clumps.compactMap(\.layer))
        for shard in world.shards {
            if let layer = shard.layer { layers.insert(layer) }
        }
        for (number, panel) in fallPanels where !layers.contains(number) {
            panel.orderOut(nil)
            fallPanels.removeValue(forKey: number)
        }
        guard !layers.isEmpty else { return }

        // Like the snow panels, the slot has to be re-asserted now and then:
        // clicking or dragging the window raises it above its own layers.
        let reorder = Date().timeIntervalSince(lastFallOrder) > 0.25
        if reorder { lastFallOrder = Date() }
        for number in layers {
            if let panel = fallPanels[number] {
                if reorder { placeFallPanel(panel, above: number) }
                panel.contentView?.needsDisplay = true
            } else {
                let panel = ScenePanel(level: .normal)
                panel.animationBehavior = .none
                panel.contentView = FallingSnowView(layer: number)
                fallPanels[number] = panel
                placeFallPanel(panel, above: number)
            }
        }
    }

    /// Falling snow goes in front of the window's own drift, which in turn
    /// sits directly above the window.
    private func placeFallPanel(_ panel: ScenePanel, above number: UInt32) {
        if let pile = pilePanels[number], pile.isVisible, pile.windowNumber > 0 {
            panel.order(.above, relativeTo: pile.windowNumber)
        } else {
            panel.order(.above, relativeTo: Int(number))
        }
    }

    /// Places the middle flake layer directly below the frontmost window (or
    /// hides it when another placement mode is selected). `stacked` is ordered
    /// back to front, so its last element is the window on top right now.
    ///
    /// The slot is re-asserted on the same periodic cadence as the snow panels:
    /// the window server re-stacks same-level windows whenever another app is
    /// activated, which silently moves this panel out of its slot, so ordering
    /// only when the frontmost window changes was not enough.
    private func updateFlakeLayer(stacked: [TrackedWindow], force: Bool) {
        let placement = SnowController.shared.settings.placement
        guard placement == .active else {
            if flakeLayerPlacement != placement {
                middlePanel.orderOut(nil)
                flakeLayerPlacement = placement
                flakeLayerWindow = nil
            }
            return
        }
        let frontmost = stacked.last?.id
        guard force || flakeLayerPlacement != placement || flakeLayerWindow != frontmost else { return }
        flakeLayerPlacement = placement
        flakeLayerWindow = frontmost
        middlePanel.orderFrontRegardless()
        if let frontmost = frontmost {
            middlePanel.order(.below, relativeTo: Int(frontmost))
        } else if stacked.count >= 2 {
            // No topmost window to sit under: stay above everything below it.
            middlePanel.order(.above, relativeTo: Int(stacked[stacked.count - 2].id))
        }
    }

    /// Places a panel over its window, trimmed so it never spills past the
    /// screen. Without the trim, a window near the top of the screen produced a
    /// panel whose top was off-screen; macOS then nudged the whole panel down,
    /// which shifted the snow and any pinned lights into the middle of the
    /// window. The panel origin is read back from the real frame so drawing
    /// stays aligned even if the window server adjusts it.
    private func layoutPanel(_ panel: WindowPilePanel, for ledge: Ledge) {
        let union = ScreenGeometry.unionTopLeft
        // A snowman standing on this window must fit inside the panel: it is
        // taller than the drift and its arms reach out past the window edge.
        let tallest = SnowController.shared.decorations.items
            .filter { $0.kind == "snowman" && $0.anchor == "windowTop"
                && $0.windowNumber == ledge.windowNumber }
            .map { SnowmanMetrics.height(scale: $0.scale) }
            .max() ?? 0
        // Trees are taller and wider than snowmen, so they set the panel size
        // on windows that carry one.
        let treeHeight = SnowController.shared.decorations.items
            .filter { $0.kind == "tree" && $0.anchor == "windowTop"
                && $0.windowNumber == ledge.windowNumber }
            .map { TreeState.height(scale: TreeState.shared.scale(for: $0)) }
            .max() ?? 0
        let horizontalPad = max(12, 0.64 * tallest, treeHeight * 0.853 / 2 + 8)
        let topPad = max(WindowPilePanel.topPad,
                         tallest * (SnowmanMetrics.topOffset + SnowmanMetrics.feetOffset) + 12,
                         treeHeight + 12)
        let left = max(union.minX, ledge.rect.minX - horizontalPad)
        let right = min(union.maxX, ledge.rect.maxX + horizontalPad)
        let top = max(union.minY, ledge.rect.minY - topPad)
        let bottom = min(union.maxY, ledge.rect.maxY + WindowPilePanel.bottomPad)
        let size = CGSize(width: max(1, right - left), height: max(1, bottom - top))
        let panelTopLeft = CGPoint(x: left, y: top)
        let appKitOrigin = ScreenGeometry.appKitOrigin(forTopLeft: panelTopLeft, size: size)

        if panel.frame.size != size {
            panel.setFrame(NSRect(origin: appKitOrigin, size: size), display: false)
            panel.lastSignature = nil
        } else {
            panel.setFrameOrigin(appKitOrigin)
        }
        panel.panelOrigin = ScreenGeometry.topLeftOrigin(ofAppKitFrame: panel.frame)
        panel.ledge = ledge
    }

    /// Moves one window's panel to follow a live drag. No window-list query
    /// and no repaint — the snow is drawn in panel-local coordinates, so a
    /// pure translation is all that is needed and it happens synchronously.
    func movePanelForWindow(_ number: UInt32) {
        guard let panel = pilePanels[number] else { return }
        guard let ledge = SnowWorld.shared.ledges.first(where: { $0.windowNumber == number }) else { return }
        layoutPanel(panel, for: ledge)
        // Dragging raises the source window above its own panel; put the snow
        // and lights back on top of it right away.
        panel.order(.above, relativeTo: Int(number))
        if let falling = fallPanels[number] { placeFallPanel(falling, above: number) }
        lastPanelOrder = []
        lastOrderRefresh = Date()
    }

    /// Called on every click: the system raises the clicked window above our
    /// panels, which makes the snow/window seam blink until the next sync.
    /// Re-raise the clicked window's own panel right away and twice more over
    /// the next few milliseconds, since the other app may re-order its window
    /// slightly after this callback runs.
    func noteWindowInteraction(clicked number: UInt32? = nil) {
        if let number, pilePanels[number] != nil {
            raisePanel(number)
            for delay in [0.016, 0.05] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.raisePanel(number)
                }
            }
        }
        lastPanelOrder = []
        lastOrderRefresh = Date.distantPast
        lastFallOrder = Date.distantPast
    }

    private func raisePanel(_ number: UInt32) {
        pilePanels[number]?.order(.above, relativeTo: Int(number))
    }

    /// Repaints one window's panel immediately, used when its snow is flung
    /// off mid-drag (the regular sync is skipped while dragging).
    func refreshPanel(_ number: UInt32) {
        guard let panel = pilePanels[number] else { return }
        panel.lastSignature = ""
        panel.contentView?.needsDisplay = true
    }

    /// Repaints the panels of windows whose snow changed outside the regular
    /// sync: snow landing on them, or being shed, while a drag keeps the sync
    /// paused.
    func repaintPiles(_ ids: Set<String>) {
        var missing = false
        for ledge in SnowWorld.shared.ledges where ids.contains(ledge.id) {
            guard let number = ledge.windowNumber else { continue }
            if let panel = pilePanels[number] {
                panel.contentView?.needsDisplay = true
            } else if SnowWorld.shared.hasSnow(on: ledge.id) {
                missing = true
            }
        }
        // A bare window that just caught its first snow has no panel yet, and
        // during a drag nothing else would create one.
        if missing && SnowWorld.shared.hasDragOverride { syncWindowPiles() }
    }

    /// Repaints one figure's hit panel, used when its grow handle appears or
    /// disappears.
    func markHitPanelDirty(_ id: UUID?) {
        guard let id, let panel = snowmanPanels[id] else { return }
        panel.contentView?.needsDisplay = true
    }

    /// Keeps one invisible hit panel over every snowman and tree so the cursor
    /// turns into a hand and a press never falls through to the window
    /// underneath. The figures themselves are painted by the scene panels.
    func syncSnowmanPanels() {
        let items = SnowController.shared.decorations.items.filter {
            $0.kind == "snowman" || $0.kind == "tree"
        }
        let live = Set(items.map(\.id))
        for (id, panel) in snowmanPanels where !live.contains(id) {
            panel.orderOut(nil)
            snowmanPanels.removeValue(forKey: id)
        }
        let unionOrigin = ScreenGeometry.unionTopLeft.origin
        let panelSpace = CGRect(origin: .zero, size: ScreenGeometry.unionTopLeft.size)
        for item in items {
            // Figure centres are in the global top-left space the scene panel
            // draws from; the hit panel lives in union-local panel space.
            var bounds: CGRect
            if item.kind == "tree" {
                let liveScale = TreeState.shared.scale(for: item)
                let h = TreeState.height(scale: liveScale)
                let w = TreeState.width(scale: liveScale)
                let center = TreeState.shared.center(for: item)
                bounds = CGRect(x: center.x - w / 2, y: center.y - h / 2,
                                width: w, height: h)
            } else {
                let h = SnowmanMetrics.height(scale: item.scale)
                bounds = SnowmanMetrics.hitRect(center: SnowmanState.shared.center(for: item),
                                                height: h)
            }
            let rect = bounds.insetBy(dx: -3, dy: -3)
                .offsetBy(dx: -unionOrigin.x, dy: -unionOrigin.y)
            let visible = rect.intersection(panelSpace)
            guard !visible.isEmpty else {
                snowmanPanels[item.id]?.orderOut(nil)
                continue
            }
            let panel: SnowmanHitPanel
            if let existing = snowmanPanels[item.id] {
                panel = existing
                if !panel.isVisible { panel.orderFrontRegardless() }
            } else {
                panel = SnowmanHitPanel(itemID: item.id)
                snowmanPanels[item.id] = panel
                panel.orderFrontRegardless()
            }
            let origin = ScreenGeometry.appKitOrigin(forTopLeft: visible.origin, size: visible.size)
            let frame = NSRect(origin: origin, size: visible.size)
            if panel.frame != frame { panel.setFrame(frame, display: false) }

            // A figure standing on a window follows that window's place in the
            // stack, so a window in front of it covers both the figure and its
            // hit area. Airborne figures are on top of everything.
            let hosted: Bool
            if item.kind == "tree" {
                hosted = !TreeState.shared.isMoving(item.id)
                    && item.anchor == "windowTop" && item.windowNumber != nil
            } else {
                hosted = !SnowmanState.shared.isMoving(item.id)
                    && item.anchor == "windowTop" && item.windowNumber != nil
            }
            if hosted, let host = item.windowNumber {
                panel.level = .normal
                if panel.hostWindow != host
                    || Date().timeIntervalSince(panel.lastOrderTime) > 0.5 {
                    panel.hostWindow = host
                    panel.lastOrderTime = Date()
                    if let pile = pilePanels[host], pile.isVisible, pile.windowNumber > 0 {
                        panel.order(.above, relativeTo: pile.windowNumber)
                    } else {
                        panel.order(.above, relativeTo: Int(host))
                    }
                }
            } else if panel.hostWindow != nil {
                panel.hostWindow = nil
                panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 1)
                panel.orderFrontRegardless()
            }
        }
    }

    func refresh() {
        backPanel.contentView?.needsDisplay = true
        middlePanel.contentView?.needsDisplay = true
        bottomPanel.contentView?.needsDisplay = true
        frontPanel.contentView?.needsDisplay = true
        syncSnowmanPanels()
        // Per-window pile panels decide for themselves whether their snow
        // content changed. Forcing needsDisplay here on every frame made even
        // a stationary window repaint, and caused visible lag while dragging.
    }

    func updateLevels() {
        let settings = SnowController.shared.settings
        frontPanel.level = settings.lightsInFront
            ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)))
    }
}
