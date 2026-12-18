import Foundation
import AppKit
import QuartzCore
import ImageIO

// MARK: - Animated GIF layer

/// Plays the frames of a GIF as a keyframe animation on `contents`, so the
/// truck can be paused on its first frame and mirrored with a plain layer
/// transform without AppKit fighting over the geometry.
final class GIFLayer: CALayer {
    private var frames: [CGImage] = []
    private var delays: [Double] = []
    private(set) var loadedURL: URL?

    func load(url: URL) {
        guard url != loadedURL else { return }
        loadedURL = url
        frames = []
        delays = []
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
        let count = CGImageSourceGetCount(source)
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            var delay = 0.1
            if let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
               let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
                let unclamped = gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double
                let clamped = gif[kCGImagePropertyGIFDelayTime] as? Double
                if let value = unclamped, value > 0.001 {
                    delay = value
                } else if let value = clamped, value > 0.001 {
                    delay = value
                }
            }
            frames.append(image)
            delays.append(max(0.02, delay))
        }
        let wasPlaying = animation(forKey: "frames") != nil
        removeAnimation(forKey: "frames")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contents = frames.first
        CATransaction.commit()
        if wasPlaying { play() }
    }

    var isPlaying: Bool { animation(forKey: "frames") != nil }

    func play() {
        guard frames.count > 1, !isPlaying else { return }
        let total = delays.reduce(0, +)
        var keyTimes: [NSNumber] = [0]
        var elapsed = 0.0
        for delay in delays {
            elapsed += delay
            keyTimes.append(NSNumber(value: elapsed / total))
        }
        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.values = frames
        animation.keyTimes = keyTimes
        animation.duration = total
        animation.calculationMode = .discrete
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        add(animation, forKey: "frames")
    }

    func stop() {
        removeAnimation(forKey: "frames")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contents = frames.first
        CATransaction.commit()
    }
}

// MARK: - Panel

final class PlowTruckPanel: NSPanel {
    override var canBecomeKey: Bool { false }

    init(level: NSWindow.Level) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        self.level = level
        self.isFloatingPanel = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        // Clicks on the truck start it; the transparent rest of the panel
        // lets the mouse through to whatever lies underneath.
        self.ignoresMouseEvents = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        self.isReleasedWhenClosed = false
    }
}

final class PlowTruckView: NSView {
    let truckLayer = GIFLayer()
    /// Snow kicked up by the blade, in the view's own coordinates.
    var spray: [PlowTruck.SprayChunk] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        truckLayer.contentsGravity = .resizeAspect
        truckLayer.minificationFilter = .trilinear
        layer?.addSublayer(truckLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard truckLayer.frame.contains(point) else {
            super.mouseDown(with: event)
            return
        }
        PlowTruck.shared.start()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !spray.isEmpty else { return }
        for chunk in spray {
            let rect = NSRect(x: chunk.x - chunk.size * 0.5, y: chunk.y - chunk.size * 0.5,
                              width: chunk.size, height: chunk.size * 0.85)
            NSColor(calibratedRed: 0.62, green: 0.72, blue: 0.88, alpha: 0.55).setFill()
            NSBezierPath(ovalIn: rect.offsetBy(dx: 0.6, dy: -0.6)).fill()
            NSColor.white.withAlphaComponent(0.96).setFill()
            NSBezierPath(ovalIn: rect).fill()
        }
    }
}

// MARK: - Plow truck

/// A little plow truck that waits in a bottom corner of the screen and, once
/// the bottom-of-screen drift has grown to full height, drives across to the
/// other corner clearing the snow in its path. It turns round there and waits
/// for the drift to fill up again. Clicking the truck sends it off early.
/// Waiting and manual runs use the green truck; an automatic full-pile run
/// switches to the orange alert truck and returns to green when it parks.
final class PlowTruck {
    static let shared = PlowTruck()

    struct SprayChunk {
        var x: CGFloat
        var y: CGFloat
        var vx: CGFloat
        var vy: CGFloat
        var size: CGFloat
    }

    /// Drawn height of the truck image; the width follows the GIF's aspect.
    private let height: CGFloat = 84
    private let aspect: CGFloat = 456.0 / 256.0
    /// Points per second while clearing.
    private let speed: CGFloat = 36
    /// Transparent padding inside the GIF, as fractions of its size: the body
    /// starts `backInset` in from the back, the blade tip ends `frontInset`
    /// short of the front edge, the wheels rest `bottomInset` above the bottom
    /// and the top of the blade sits `bladeTop` down from the top.
    private let backInset: CGFloat = 0.175
    // Slightly inside the visible blade edge so the drift touches and
    // tucks under the blade instead of leaving a hairline gap.
    private let frontInset: CGFloat = 0.15
    private let bottomInset: CGFloat = 0.11
    private let bladeTop: CGFloat = 0.41
    /// Gap kept between the parked truck and the screen edge.
    private let parkGap: CGFloat = 6
    /// Room around the image for the spray, which flies outside it.
    private let sideMargin: CGFloat = 90
    private let topMargin: CGFloat = 50

    private var panel: PlowTruckPanel?
    private var view: PlowTruckView?
    /// Left edge of the truck image in union top-left coordinates.
    private var x: CGFloat = 0
    private var facingRight = true
    private var placed = false
    private var running = false
    private var automaticRun = false
    private var fullCheck: TimeInterval = 0
    private var sprayPause: TimeInterval = 0
    private var spray: [SprayChunk] = []
    private var seed: UInt64 = 0x5EEDC0FFEE
    private var lastPanelFrame = NSRect.zero

    private init() {}

    private var width: CGFloat { height * aspect }

    private func random() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(seed >> 11) / CGFloat(UInt64.max >> 11)
    }

    // MARK: Geometry

    private var ledge: Ledge? {
        SnowWorld.shared.ledges.first { $0.kind == "bottom" }
    }

    /// Screen y of the ground the wheels stand on.
    private var groundLine: CGFloat {
        ScreenGeometry.bottomEdgeY(
            dockAbove: SnowController.shared.settings.bottomAnchor == .dockAbove)
    }
    private var groundY: CGFloat { groundLine - 2 }
    private var imageTop: CGFloat { groundY - height * (1 - bottomInset) }

    private func parkedX(on ledge: Ledge) -> CGFloat {
        facingRight
            ? ledge.rect.minX + parkGap - width * backInset
            : ledge.rect.maxX - parkGap - width * (1 - backInset)
    }

    private func arrived(on ledge: Ledge) -> Bool {
        facingRight
            ? x + width * backInset >= ledge.rect.maxX - parkGap
            : x + width * (1 - backInset) <= ledge.rect.minX + parkGap
    }

    /// Screen x of the blade tip.
    private var bladeX: CGFloat {
        facingRight ? x + width * (1 - frontInset) : x + width * frontInset
    }

    /// Ground covered by the body and blade together.
    private var footprint: ClosedRange<CGFloat> {
        facingRight
            ? (x + width * backInset)...(x + width * (1 - frontInset))
            : (x + width * frontInset)...(x + width * (1 - backInset))
    }

    // MARK: Lifecycle

    /// Called once per frame from the snow loop.
    func update(dt: TimeInterval, settings: SettingsStore) {
        guard let name = settings.plowTruck.imageName,
              Art.resourceURL(name) != nil,
              settings.settleBottom,
              let ledge = ledge else {
            hide()
            return
        }
        let (panel, view) = ensurePanel()
        updateImage(settings: settings, view: view)

        if !placed {
            facingRight = true
            placed = true
        }

        if running {
            x += (facingRight ? 1 : -1) * speed * CGFloat(dt)
            let span = footprint
            SnowWorld.shared.plowBottom(from: span.lowerBound, to: span.upperBound)
            advanceSpray(dt: dt)
            if arrived(on: ledge) {
                running = false
                automaticRun = false
                facingRight.toggle()
                x = parkedX(on: ledge)
                spray.removeAll()
                view.truckLayer.stop()
                updateImage(settings: settings, view: view)
            }
        } else {
            x = parkedX(on: ledge)
            fullCheck -= dt
            if fullCheck <= 0 {
                fullCheck = 0.5
                if SnowWorld.shared.bottomPileIsFull(settings: settings) { start(automatic: true) }
            }
        }

        layout(panel: panel, view: view)
        if !panel.isVisible { panel.orderFront(nil) }
    }

    /// Sends the truck across the screen. A click is always a green manual run;
    /// reaching the bottom pile's cap starts an orange automatic run.
    func start(automatic: Bool = false) {
        guard !running, placed, let ledge = ledge, let view = view else { return }
        running = true
        automaticRun = automatic
        spray.removeAll()
        sprayPause = 0
        updateImage(settings: SnowController.shared.settings, view: view)
        view.truckLayer.play()
        // The ground behind the parked truck, out to the screen edge, counts
        // as plowed too; otherwise it would call the truck straight back.
        if facingRight {
            SnowWorld.shared.plowBottom(from: ledge.rect.minX, to: bladeX)
        } else {
            SnowWorld.shared.plowBottom(from: bladeX, to: ledge.rect.maxX)
        }
    }

    private func hide() {
        guard let panel = panel else { return }
        if panel.isVisible { panel.orderOut(nil) }
        view?.truckLayer.stop()
        running = false
        automaticRun = false
        placed = false
        spray.removeAll()
    }

    private func updateImage(settings: SettingsStore, view: PlowTruckView) {
        let name = running && automaticRun
            ? PlowTruckStyle.alertImageName
            : settings.plowTruck.imageName
        guard let name = name, let url = Art.resourceURL(name) else { return }
        view.truckLayer.load(url: url)
    }

    private func ensurePanel() -> (PlowTruckPanel, PlowTruckView) {
        if let panel = panel, let view = view { return (panel, view) }
        let panel = PlowTruckPanel(level: SnowOverlay.shared.bottomPanel.level)
        let view = PlowTruckView(frame: panel.contentLayoutRect)
        panel.contentView = view
        self.panel = panel
        self.view = view
        return (panel, view)
    }

    // MARK: Spray

    private func advanceSpray(dt: TimeInterval) {
        let step = CGFloat(dt)
        let ground = groundY
        var airborne: [SprayChunk] = []
        airborne.reserveCapacity(spray.count)
        for chunk in spray {
            var c = chunk
            c.vy += 340 * step
            c.x += c.vx * step
            c.y += c.vy * step
            if c.y < ground - c.size * 0.5 { airborne.append(c) }
        }
        spray = airborne

        // One handful at a time: the next is thrown once the last has landed.
        guard spray.isEmpty else { return }
        sprayPause -= dt
        guard sprayPause <= 0 else { return }
        sprayPause = 0.08 + Double(random()) * 0.12
        let direction: CGFloat = facingRight ? 1 : -1
        let originX = bladeX - direction * 2
        let originY = imageTop + height * bladeTop
        for _ in 0..<(3 + Int(random() * 3)) {
            spray.append(SprayChunk(x: originX + (random() - 0.5) * 6,
                                    y: originY + (random() - 0.5) * 6,
                                    vx: direction * (18 + random() * 38),
                                    vy: -(68 + random() * 58),
                                    size: 1.8 + random() * 2.2))
        }
    }

    // MARK: Layout

    private func layout(panel: PlowTruckPanel, view: PlowTruckView) {
        let panelLeft = x - sideMargin
        let panelTop = imageTop - topMargin
        let panelBottom = groundLine
        let size = CGSize(width: width + sideMargin * 2, height: panelBottom - panelTop)
        let origin = ScreenGeometry.appKitOrigin(forTopLeft: CGPoint(x: panelLeft, y: panelTop), size: size)
        let frame = NSRect(origin: origin, size: size)
        if frame != lastPanelFrame {
            if frame.size != lastPanelFrame.size {
                panel.setFrame(frame, display: false)
            } else {
                panel.setFrameOrigin(frame.origin)
            }
            lastPanelFrame = frame
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.truckLayer.frame = CGRect(x: sideMargin,
                                       y: panelBottom - imageTop - height,
                                       width: width, height: height)
        view.truckLayer.transform = CATransform3DMakeScale(facingRight ? 1 : -1, 1, 1)
        CATransaction.commit()

        let hadSpray = !view.spray.isEmpty
        view.spray = spray.map { chunk in
            SprayChunk(x: chunk.x - panelLeft, y: panelBottom - chunk.y,
                       vx: chunk.vx, vy: chunk.vy, size: chunk.size)
        }
        if running || hadSpray || !view.spray.isEmpty { view.needsDisplay = true }
    }
}
