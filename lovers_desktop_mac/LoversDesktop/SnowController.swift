import Foundation
import AppKit
import Combine
import ServiceManagement
import SwiftUI

// MARK: - Snowman motion and arm snow

/// Owns everything about a snowman that is not part of its saved decoration
/// record: the live drag/fall motion, the snow settled on the arms, and the
/// resolved on-screen centre. Resting snowmen are positioned from their host
/// window every frame instead of writing to the decoration store (which would
/// persist to disk on every frame).
final class SnowmanState {
    static let shared = SnowmanState()

    private struct Motion {
        var x: CGFloat
        var y: CGFloat
        var vy: CGFloat
        var dragging: Bool
        var height: CGFloat
        /// Build of the figure: "twoBall" for the stacked pair, else the
        /// standard three-ball snowman. Decides the feet offset.
        var variant: String? = nil
        /// Horizontal speed, used while the snowman glides along a window edge
        /// and through the arc after it runs off the side.
        var vx: CGFloat = 0
        /// Window whose top edge the snowman is still sliding along.
        var sliding: UInt32? = nil
    }

    private struct Surface {
        let window: TrackedWindow?
        let edgeY: CGFloat
    }

    /// A landing wobble: the figure pivots about its feet, first 15° to one
    /// side, then 7° the other way, then upright and still.
    private struct Wobble {
        var elapsed: TimeInterval
        var direction: CGFloat
    }

    private static let wobbleDuration: TimeInterval = 1.2

    private var motions: [UUID: Motion] = [:]
    private var grabs: [UUID: CGPoint] = [:]
    private var centers: [UUID: CGPoint] = [:]
    private var armSnow: [UUID: [CGFloat]] = [:]
    private var wobbles: [UUID: Wobble] = [:]

    private init() {}

    /// Window and ledge rectangles use the union's top-left as their origin,
    /// while decoration positions use the global origin the scene panels map
    /// from. This converts a trackable rectangle into that space.
    private func globalRect(_ rect: CGRect) -> CGRect {
        let origin = ScreenGeometry.unionTopLeft.origin
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// Mouse positions are measured from the union's top-left; snowman centres
    /// use the global origin, like every other placed decoration.
    private func globalPoint(_ point: CGPoint) -> CGPoint {
        let origin = ScreenGeometry.unionTopLeft.origin
        return CGPoint(x: point.x + origin.x, y: point.y + origin.y)
    }

    // MARK: Queries

    func center(for item: PlacedItem) -> CGPoint {
        centers[item.id] ?? CGPoint(x: item.x, y: item.y)
    }

    /// True while the snowman is being dragged or falling. Airborne snowmen are
    /// painted above every window; resting ones share their host window's
    /// place in the stack.
    func isMoving(_ id: UUID) -> Bool {
        motions[id] != nil
    }

    func isDragging(_ id: UUID) -> Bool {
        motions[id]?.dragging == true
    }

    /// Abandons a drag without dropping the snowman (used when a placement is
    /// cancelled).
    func cancelDrag(_ id: UUID) {
        motions.removeValue(forKey: id)
        grabs.removeValue(forKey: id)
        centers.removeValue(forKey: id)
        locks.removeValue(forKey: id)
        leans.removeValue(forKey: id)
        leanTargets.removeValue(forKey: id)
        lastDragTimes.removeValue(forKey: id)
        dragVX.removeValue(forKey: id)
        wobbles.removeValue(forKey: id)
    }

    func armLevels(for id: UUID) -> [CGFloat] {
        armSnow[id] ?? [0, 0]
    }

    /// Read-only view of the icicles hanging under one snowman's arms.
    struct ArmIcicleView {
        let arm: Int
        let u: CGFloat
        let length: CGFloat
        let maxLength: CGFloat
        let width: CGFloat
        let phase: CGFloat
    }

    private struct ArmIcicle {
        var arm: Int
        var u: CGFloat
        var length: CGFloat
        var maxLength: CGFloat
        var width: CGFloat
        var phase: CGFloat
        var nextDrop: TimeInterval
        var collapseDelay: TimeInterval?
        var vigor: CGFloat
    }

    private var armIce: [UUID: [ArmIcicle]] = [:]

    func armIcicles(for id: UUID) -> [ArmIcicleView] {
        (armIce[id] ?? []).map {
            ArmIcicleView(arm: $0.arm, u: $0.u, length: $0.length,
                          maxLength: $0.maxLength, width: $0.width, phase: $0.phase)
        }
    }

    /// How far the figure is tilted right now: a sustained lean while it is
    /// being slid along a window, otherwise the landing wobble.
    func tiltAngle(for id: UUID) -> CGFloat {
        leans[id] ?? wobbleAngle(for: id)
    }

    /// Current tilt of the figure in degrees, pivoting around its feet. Zero
    /// once a landing wobble has finished.
    func wobbleAngle(for id: UUID) -> CGFloat {
        guard let wobble = wobbles[id] else { return 0 }
        let t = wobble.elapsed
        let impact: TimeInterval = 0.26
        let rebound: TimeInterval = 0.72
        let settle: TimeInterval = Self.wobbleDuration
        func ease(_ u: CGFloat) -> CGFloat { u * u * (3 - 2 * u) }
        let peak: CGFloat = 15
        let counter: CGFloat = 7
        if t < impact {
            return wobble.direction * peak * ease(CGFloat(t / impact))
        }
        if t < rebound {
            let u = CGFloat((t - impact) / (rebound - impact))
            return wobble.direction * (peak - (peak + counter) * ease(u))
        }
        if t < settle {
            let u = CGFloat((t - rebound) / (settle - rebound))
            return wobble.direction * (-counter * (1 - ease(u)))
        }
        return 0
    }

    func item(withID id: UUID) -> PlacedItem? {
        SnowController.shared.decorations.items.first { $0.id == id && $0.kind == "snowman" }
    }

    // MARK: Placement

    /// Sets a freshly placed snowman down on the window that was clicked, or on
    /// the bottom of the screen when the click landed on the desktop.
    func attach(item: inout PlacedItem, near point: CGPoint) {
        let h = SnowmanMetrics.height(scale: item.scale)
        let union = ScreenGeometry.unionTopLeft
        let origin = union.origin
        let query = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        if let window = WindowTracker.shared.window(at: query) {
            let frame = globalRect(window.frame)
            let x = restingX(point.x, in: frame, height: h)
            item.x = Double(x)
            item.y = Double(frame.minY - SnowmanMetrics.footOffset(item.variant) * h)
            if frame.minY < minimumEdgeY(height: h) {
                // Standing here would push the head off the top of the screen:
                // drop from this edge and let the fall find a lower one, or
                // the bottom of the screen.
                item.anchor = "screenBottom"
                item.windowNumber = nil
                item.restOffsetX = nil
                motions[item.id] = Motion(x: x, y: CGFloat(item.y), vy: 0,
                                          dragging: false, height: h,
                                          variant: item.variant)
            } else {
                item.anchor = "windowTop"
                item.windowNumber = window.id
                item.restOffsetX = Double(x - frame.minX)
            }
        } else {
            let x = clampX(point.x, height: h, union: union)
            item.anchor = "screenBottom"
            item.windowNumber = nil
            item.restOffsetX = nil
            item.x = Double(x)
            item.y = Double(union.maxY - SnowmanMetrics.footOffset(item.variant) * h)
        }
        armSnow[item.id] = [0, 0]
        centers[item.id] = CGPoint(x: item.x, y: item.y)
    }

    /// A window-hosted drag: the snowman sticks to the window's top edge
    /// until the pointer moves vertically by more than a third of its height.
    private struct DragLock {
        var startMouse: CGPoint
        var startCenter: CGPoint
        var hostWindow: UInt32
        var ledgeID: String
        var ledgeMinX: CGFloat
        var lastX: CGFloat
        var plowing: Bool
    }

    private var locks: [UUID: DragLock] = [:]
    private var leans: [UUID: CGFloat] = [:]
    private var leanTargets: [UUID: CGFloat] = [:]
    private var lastDragTimes: [UUID: TimeInterval] = [:]
    private var dragVX: [UUID: CGFloat] = [:]

    // MARK: Dragging

    func beginDrag(_ item: PlacedItem, at point: CGPoint) {
        let current = center(for: item)
        let target = globalPoint(point)
        wobbles.removeValue(forKey: item.id)
        grabs[item.id] = CGPoint(x: current.x - target.x, y: current.y - target.y)
        motions[item.id] = Motion(x: current.x, y: current.y, vy: 0, dragging: true,
                                  height: SnowmanMetrics.height(scale: item.scale),
                                  variant: item.variant)
        centers[item.id] = current
        leans[item.id] = 0
        leanTargets[item.id] = 0
        dragVX[item.id] = 0
        locks.removeValue(forKey: item.id)

        // Snowmen standing on a window get a sticky horizontal slide.
        if item.anchor == "windowTop", let number = item.windowNumber,
           let ledge = SnowWorld.shared.ledge(forWindow: number) {
            locks[item.id] = DragLock(startMouse: target,
                                      startCenter: current,
                                      hostWindow: number,
                                      ledgeID: ledge.id,
                                      ledgeMinX: ledge.rect.minX + ScreenGeometry.unionTopLeft.minX,
                                      lastX: current.x,
                                      plowing: true)
        }
    }

    func drag(_ id: UUID, to point: CGPoint) {
        guard var motion = motions[id], motion.dragging, let grab = grabs[id] else { return }
        let target = globalPoint(point)
        let union = ScreenGeometry.unionTopLeft
        let margin = 0.55 * motion.height
        let previousX = motion.x
        motion.x = min(max(target.x + grab.x, union.minX + margin), union.maxX - margin)

        if var lock = locks[id] {
            // Vertical dead zone: a small up/down wobble of the pointer must
            // not lift the snowman off its window.
            let dy = target.y - lock.startMouse.y
            let threshold = motion.height / 3
            lock.plowing = abs(dy) <= threshold
            if lock.plowing {
                motion.y = lock.startCenter.y
            } else {
                motion.y = lock.startCenter.y + dy - (dy > 0 ? threshold : -threshold)
            }

            // The body shoves the drift off the ledge as it slides along.
            if lock.plowing, abs(motion.x - lock.lastX) > 0.4 {
                let half = 0.28 * motion.height
                let a = lock.lastX - lock.ledgeMinX
                let b = motion.x - lock.ledgeMinX
                SnowWorld.shared.plowSnow(ledgeID: lock.ledgeID,
                                          from: a - half, to: b + half,
                                          windowNumber: lock.hostWindow,
                                          direction: b >= a ? 1 : -1)
                lock.lastX = motion.x
            }
            locks[id] = lock

            let dx = motion.x - previousX
            if abs(dx) > 0.25 {
                leanTargets[id] = dx < 0 ? -15 : 15
            }
            let now = Date.timeIntervalSinceReferenceDate
            if let last = lastDragTimes[id] {
                let dt = max(1.0 / 240.0, now - last)
                let instant = max(-1400, min(1400, dx / CGFloat(dt)))
                dragVX[id] = (dragVX[id] ?? 0) * 0.45 + instant * 0.55
            }
            lastDragTimes[id] = now
        } else {
            motion.y = min(max(target.y + grab.y, union.minY + 0.5 * motion.height),
                           union.maxY - SnowmanMetrics.footOffset(motion.variant) * motion.height)
        }
        motions[id] = motion
        centers[id] = CGPoint(x: motion.x, y: motion.y)
    }

    /// Coasts along the window's top edge after a flick. Friction drains the
    /// speed; running off either end turns the slide into a ballistic arc.
    private func slideStep(_ motion: inout Motion, item: PlacedItem,
                           height h: CGFloat, step: CGFloat) {
        guard let number = motion.sliding else { return }
        guard let rect = hostRect(for: number) else {
            launchFromEdge(&motion, item: item)
            return
        }
        let frame = globalRect(rect)
        let previousX = motion.x
        motion.x += motion.vx * step
        motion.x = clampX(motion.x, height: h, union: ScreenGeometry.unionTopLeft)
        let decel: CGFloat = 1300
        if motion.vx > 0 {
            motion.vx = max(0, motion.vx - decel * step)
        } else {
            motion.vx = min(0, motion.vx + decel * step)
        }
        motion.y = frame.minY - SnowmanMetrics.footOffset(item.variant) * h

        // The coasting body keeps shovelling the drift off the ledge.
        if abs(motion.x - previousX) > 0.4,
           let ledge = SnowWorld.shared.ledge(forWindow: number) {
            let ledgeMinX = globalRect(ledge.rect).minX
            let half = 0.28 * h
            SnowWorld.shared.plowSnow(ledgeID: ledge.id,
                                      from: previousX - ledgeMinX - half,
                                      to: motion.x - ledgeMinX + half,
                                      windowNumber: number,
                                      direction: motion.vx >= 0 ? 1 : -1)
        }
        leans[item.id] = leans[item.id] ?? 0
        leanTargets[item.id] = motion.vx >= 0 ? 15 : -15
        lastDragTimes[item.id] = Date.timeIntervalSinceReferenceDate

        if motion.x < frame.minX || motion.x > frame.maxX {
            motion.x = motion.x < frame.minX ? frame.minX - 2 : frame.maxX + 2
            launchFromEdge(&motion, item: item)
            return
        }
        if abs(motion.vx) < 30 {
            motion.vx = 0
            if let lean = leans[item.id], abs(lean) > 3 {
                wobbles[item.id] = Wobble(elapsed: 0.26, direction: lean > 0 ? 1 : -1)
            }
            leans.removeValue(forKey: item.id)
            leanTargets.removeValue(forKey: item.id)
            lastDragTimes.removeValue(forKey: item.id)
            motions.removeValue(forKey: item.id)
            settleOnWindow(item: item, x: motion.x, number: number, height: h)
            return
        }
        motions[item.id] = motion
        centers[item.id] = CGPoint(x: motion.x, y: motion.y)
    }

    /// Leaves the window edge with the remaining horizontal speed, starting
    /// the parabola.
    private func launchFromEdge(_ motion: inout Motion, item: PlacedItem) {
        motion.sliding = nil
        motion.vy = 0
        if let lean = leans[item.id], abs(lean) > 3 {
            wobbles[item.id] = Wobble(elapsed: 0.26, direction: lean > 0 ? 1 : -1)
        }
        leans.removeValue(forKey: item.id)
        leanTargets.removeValue(forKey: item.id)
        lastDragTimes.removeValue(forKey: item.id)
        motions[item.id] = motion
        centers[item.id] = CGPoint(x: motion.x, y: motion.y)
    }

    /// Anchors a coasting snowman back onto its window. The window's ledge is
    /// the source of truth, so a window missing from the tracker's snapshot
    /// can not make the figure drop to the bottom of the screen.
    private func settleOnWindow(item: PlacedItem, x: CGFloat, number: UInt32,
                                height h: CGFloat) {
        guard let rect = hostRect(for: number) else {
            settle(item: item, x: x,
                   on: Surface(window: nil, edgeY: ScreenGeometry.unionTopLeft.maxY),
                   height: h)
            return
        }
        let frame = globalRect(rect)
        let base = item.anchor == "screenBottom" ? item.scale / 1.5 : item.scale
        let scaleHeight = SnowmanMetrics.height(scale: base)
        let resting = restingX(x, in: frame, height: scaleHeight)
        let centerY = frame.minY - SnowmanMetrics.footOffset(item.variant) * scaleHeight
        var updated = item
        updated.scale = base
        updated.x = Double(resting)
        updated.y = Double(centerY)
        updated.anchor = "windowTop"
        updated.windowNumber = number
        updated.restOffsetX = Double(resting - frame.minX)
        centers[item.id] = CGPoint(x: resting, y: centerY)
        SnowWorld.shared.splashAtLanding(x: resting, y: frame.minY, windowNumber: number)
        if wobbles[item.id] == nil {
            wobbles[item.id] = Wobble(elapsed: 0, direction: Bool.random() ? 1 : -1)
        }
        SnowController.shared.decorations.update(updated)
    }

    /// Lets go of the snowman: it keeps its position and coasts along its
    /// window for a while, or starts falling.
    func endDrag(_ id: UUID) {
        let lean = leans[id] ?? 0
        let lock = locks[id]
        let now = Date.timeIntervalSinceReferenceDate
        // A pause before letting go means the figure was released at rest.
        let vx = (lastDragTimes[id].map { now - $0 > 0.09 } ?? true) ? 0 : (dragVX[id] ?? 0)
        locks.removeValue(forKey: id)
        lastDragTimes.removeValue(forKey: id)
        dragVX.removeValue(forKey: id)
        grabs.removeValue(forKey: id)

        if let lock, abs(vx) > 50, var motion = motions[id] {
            // Coast along the window's top edge; it may run off the side.
            motion.dragging = false
            motion.vy = 0
            motion.vx = vx
            motion.sliding = lock.hostWindow
            motions[id] = motion
            leanTargets[id] = vx > 0 ? 15 : -15
            lastDragTimes[id] = now
            return
        }

        // Releasing while leaning swings the figure back through the opposite
        // side instead of starting a fresh impact wobble.
        if abs(lean) > 3 {
            wobbles[id] = Wobble(elapsed: 0.26, direction: lean > 0 ? 1 : -1)
        }
        leans.removeValue(forKey: id)
        leanTargets.removeValue(forKey: id)
        guard var motion = motions[id] else { return }
        motion.dragging = false
        motion.vy = 0
        motion.vx = 0
        motions[id] = motion
    }

    // MARK: Shaking

    /// Flings the snow resting on the arms in the same way a shaken window
    /// sheds its drift.
    func shake(_ id: UUID, direction: CGFloat, force: CGFloat) {
        guard let item = item(withID: id),
              var levels = armSnow[id],
              levels.contains(where: { $0 > 0.02 }) else { return }
        let center = center(for: item)
        let h = SnowmanMetrics.height(scale: item.scale)
        let strength = min(1, max(0, force))
        let kept = 1 - (0.15 + 0.85 * pow(strength, 1.25))
        for (index, arm) in SnowmanMetrics.arms.enumerated() {
            let level = levels[index]
            guard level > 0.02 else { continue }
            let volume = level * 30
            if volume > 0.8 {
                SnowWorld.shared.flingSnow(x: center.x + arm.x * h,
                                           y: center.y + arm.y * h - 0.10 * h,
                                           volume: volume,
                                           direction: direction,
                                           side: arm.x < 0 ? -1 : 1)
            }
            levels[index] = level * kept
        }
        armSnow[id] = levels
    }

    // MARK: Per-frame update

    func update(dt: TimeInterval, settings: SettingsStore, spawning: Bool) {
        let store = SnowController.shared.decorations
        let union = ScreenGeometry.unionTopLeft
        let snowmen = store.items.filter { $0.kind == "snowman" }
        let live = Set(snowmen.map(\.id))
        let windows = motions.isEmpty ? [] : WindowTracker.shared.currentWindows()
        let step = CGFloat(dt)

        for item in snowmen {
            let h = SnowmanMetrics.height(scale: item.scale)
            if var motion = motions[item.id] {
                if motion.dragging {
                    centers[item.id] = CGPoint(x: motion.x, y: motion.y)
                    continue
                }
                if motion.sliding != nil {
                    slideStep(&motion, item: item, height: h, step: step)
                    continue
                }
                // Free fall: the nearest top edge below the feet catches it,
                // otherwise it comes to rest on the bottom of the screen.
                let previousBottom = motion.y + SnowmanMetrics.footOffset(motion.variant) * h
                motion.x += motion.vx * step
                motion.vx *= max(0, 1 - 0.9 * step)
                motion.vy += 1500 * step
                motion.y += motion.vy * step
                let x = clampX(motion.x, height: h, union: union)
                motion.x = x
                let bottom = motion.y + SnowmanMetrics.footOffset(motion.variant) * h
                let surface = landingSurface(x: x, below: previousBottom,
                                             windows: windows, height: h)
                if bottom >= surface.edgeY - 0.01 {
                    settle(item: item, x: x, on: surface, height: h)
                    motions.removeValue(forKey: item.id)
                } else {
                    motions[item.id] = motion
                    centers[item.id] = CGPoint(x: motion.x, y: motion.y)
                }
            } else {
                centers[item.id] = restingCenter(item: item, height: h, union: union)
            }
        }

        motions = motions.filter { live.contains($0.key) }
        grabs = grabs.filter { live.contains($0.key) }
        centers = centers.filter { live.contains($0.key) }
        locks = locks.filter { live.contains($0.key) }
        leans = leans.filter { live.contains($0.key) }
        leanTargets = leanTargets.filter { live.contains($0.key) }
        lastDragTimes = lastDragTimes.filter { live.contains($0.key) }
        dragVX = dragVX.filter { live.contains($0.key) }
        // Ease the drag lean in and out; it settles upright when the pointer
        // stops moving sideways.
        let now = Date.timeIntervalSinceReferenceDate
        for id in Array(leans.keys) {
            guard motions[id]?.dragging == true || motions[id]?.sliding != nil else {
                leans.removeValue(forKey: id)
                leanTargets.removeValue(forKey: id)
                continue
            }
            if let last = lastDragTimes[id], now - last > 0.15 {
                leanTargets[id] = 0
            }
            var lean = leans[id] ?? 0
            let target = leanTargets[id] ?? 0
            lean += (target - lean) * min(1, step * 18)
            leans[id] = lean
        }
        if !wobbles.isEmpty {
            for id in Array(wobbles.keys) {
                guard var wobble = wobbles[id] else { continue }
                wobble.elapsed += dt
                if wobble.elapsed >= Self.wobbleDuration || !live.contains(id) {
                    wobbles.removeValue(forKey: id)
                } else {
                    wobbles[id] = wobble
                }
            }
        }
        updateArmSnow(step: step, settings: settings, spawning: spawning, live: live)
        updateArmIcicles(step: step, dt: dt, settings: settings,
                         spawning: spawning, items: snowmen)
        updateArmShelters(items: snowmen)
    }

    /// Each resting snowman shelters the ledge directly beneath its arms from
    /// new snow. Only the snowman's supporting ledge is affected.
    private func updateArmShelters(items: [PlacedItem]) {
        var specs: [UUID: (ledgeID: String, center: CGFloat, halfWidth: CGFloat)] = [:]
        for item in items {
            guard motions[item.id] == nil, let center = centers[item.id] else { continue }
            let ledge: Ledge?
            if item.anchor == "windowTop", let number = item.windowNumber {
                ledge = SnowWorld.shared.ledge(forWindow: number)
            } else if item.anchor == "screenBottom" {
                ledge = SnowWorld.shared.ledge(kind: "bottom")
            } else {
                ledge = nil
            }
            guard let ledge = ledge else { continue }
            let local = center.x - (ledge.rect.minX + ScreenGeometry.unionTopLeft.minX)
            let h = SnowmanMetrics.height(scale: item.scale)
            specs[item.id] = (ledge.id, local, 0.47 * h)
        }
        SnowWorld.shared.setArmShelters(specs)
    }

    /// 2–4 icicles under each arm. They grow while the arms carry snow, drip,
    /// and eventually snap off and fall like a window's icicles.
    private func updateArmIcicles(step: CGFloat, dt: TimeInterval, settings: SettingsStore,
                                  spawning: Bool, items: [PlacedItem]) {
        for item in items where armIce[item.id] == nil {
            armIce[item.id] = Self.makeArmIcicles()
        }
        let live = Set(items.map(\.id))
        armIce = armIce.filter { live.contains($0.key) }
        let canGrow = spawning && settings.icicles && settings.pilingEnabled
        for item in items {
            guard var list = armIce[item.id], !list.isEmpty else { continue }
            let levels = armSnow[item.id] ?? [0, 0]
            let center = centers[item.id] ?? center(for: item)
            let h = SnowmanMetrics.height(scale: item.scale)
            for i in list.indices {
                let level = levels[min(1, list[i].arm)]
                let feeding = canGrow && level > 0.10
                let growth = feeding ? step * (0.30 + CGFloat(settings.buildup) * 0.45) : 0
                let thaw = step * (feeding ? 0.04 : 0.35)
                if var wait = list[i].collapseDelay {
                    wait -= dt
                    if wait > 0 {
                        list[i].collapseDelay = wait
                        continue
                    }
                    list[i].collapseDelay = nil
                    let kept = list[i].length / 3
                    let offset = SnowmanMetrics.armIcicleAnchor(
                        arm: list[i].arm, u: list[i].u, height: h)
                    SnowWorld.shared.spawnArmShard(x: center.x + offset.x,
                                                   y: center.y + offset.y + kept,
                                                   length: list[i].length - kept,
                                                   width: list[i].width * 0.6,
                                                   phase: list[i].phase)
                    list[i].length = kept
                    list[i].phase = CGFloat.random(in: 0...(2 * .pi))
                    list[i].nextDrop = 4 + TimeInterval.random(in: 0...10)
                    continue
                }
                list[i].length = max(0, min(list[i].maxLength,
                                            list[i].length + growth * list[i].vigor - thaw))
                if list[i].maxLength >= 8, list[i].length >= list[i].maxLength - 0.01 {
                    list[i].collapseDelay = 3 + TimeInterval.random(in: 0...7)
                    continue
                }
                guard settings.dripping, list[i].length > 1.5 else { continue }
                list[i].nextDrop -= dt
                if list[i].nextDrop <= 0 {
                    list[i].nextDrop = feeding ? 5 + TimeInterval.random(in: 0...12)
                                               : 1.5 + TimeInterval.random(in: 0...3)
                    if CGFloat.random(in: 0...1) < (feeding ? 0.6 : 0.45) {
                        let shrink = feeding ? 1.2 + CGFloat.random(in: 0...2.5)
                                             : 0.5 + CGFloat.random(in: 0...1.2)
                        list[i].length = max(0, list[i].length - shrink)
                        let offset = SnowmanMetrics.armIcicleAnchor(
                            arm: list[i].arm, u: list[i].u, height: h)
                        SnowWorld.shared.spawnArmDroplet(x: center.x + offset.x,
                                                         y: center.y + offset.y + list[i].length,
                                                         size: 1.2 + CGFloat.random(in: 0...1.2))
                    }
                }
            }
            armIce[item.id] = list
        }
    }

    private static func makeArmIcicles() -> [ArmIcicle] {
        var list: [ArmIcicle] = []
        for arm in 0..<2 {
            let count = Int.random(in: 2...4)
            for _ in 0..<count {
                let maxLength = 6 + CGFloat.random(in: 0...1) * 8
                list.append(ArmIcicle(
                    arm: arm,
                    u: 0.10 + CGFloat.random(in: 0...1) * 0.82,
                    length: maxLength * CGFloat.random(in: 0.25...0.6),
                    maxLength: maxLength,
                    width: 1.1 + CGFloat.random(in: 0...1) * 1.3,
                    phase: CGFloat.random(in: 0...(2 * .pi)),
                    nextDrop: 4 + TimeInterval.random(in: 0...10),
                    collapseDelay: nil,
                    vigor: 0.8 + CGFloat.random(in: 0...1) * 0.5))
            }
        }
        return list
    }

    /// Where a snowman that is not moving belongs right now. Window-hosted
    /// snowmen read the live window frame (including a window being dragged),
    /// so they ride along instead of needing to be saved every frame.
    private func restingCenter(item: PlacedItem, height h: CGFloat, union: CGRect) -> CGPoint {
        if item.anchor == "windowTop", let number = item.windowNumber {
            if let rect = hostRect(for: number) {
                let frame = globalRect(rect)
                let offset = CGFloat(item.restOffsetX ?? (item.x - Double(frame.minX)))
                let x = restingX(frame.minX + offset, in: frame, height: h)
                let center = CGPoint(x: x, y: frame.minY - SnowmanMetrics.footOffset(item.variant) * h)
                if frame.minY < minimumEdgeY(height: h) {
                    // The host window moved (or shrank) too close to the top:
                    // the snowman no longer fits and slides off.
                    startFalling(item: item, height: h, from: center)
                }
                return center
            }
            // The host window is gone: drop the snowman to whatever is below.
            startFalling(item: item, height: h)
            return CGPoint(x: item.x, y: item.y)
        }
        if item.anchor == "screenBottom" {
            let x = clampX(CGFloat(item.x), height: h, union: union)
            return CGPoint(x: x, y: union.maxY - SnowmanMetrics.footOffset(item.variant) * h)
        }
        // Snowmen saved before the resting rule existed fall into place once.
        startFalling(item: item, height: h)
        return CGPoint(x: item.x, y: item.y)
    }

    /// The freshest rectangle for a host window: the snow ledge already follows
    /// a window being dragged, so it leads the window server by a frame.
    private func hostRect(for number: UInt32) -> CGRect? {
        if let ledge = SnowWorld.shared.ledges.first(where: { $0.windowNumber == number }) {
            return ledge.rect
        }
        return WindowTracker.shared.window(number: number)?.frame
    }

    private func startFalling(item: PlacedItem, height h: CGFloat,
                              from center: CGPoint? = nil) {
        let x = center?.x ?? CGFloat(item.x)
        let y = center?.y ?? CGFloat(item.y)
        wobbles.removeValue(forKey: item.id)
        motions[item.id] = Motion(x: x, y: y, vy: 0, dragging: false, height: h,
                                  variant: item.variant)
        centers[item.id] = CGPoint(x: x, y: y)
    }

    /// The top edge of the lowest part of the screen is not allowed to be
    /// higher than this: the whole figure has to stay on screen.
    private func minimumEdgeY(height h: CGFloat) -> CGFloat {
        ScreenGeometry.unionTopLeft.minY + SnowmanMetrics.topOffset * h
    }

    /// Nearest window top edge that lies below the given y at this x and has
    /// room for the snowman, or the bottom of the screen when there is none.
    private func landingSurface(x: CGFloat, below bottom: CGFloat,
                                windows: [TrackedWindow], height h: CGFloat) -> Surface {
        let lowestEdge = minimumEdgeY(height: h)
        var best: TrackedWindow?
        for window in windows {
            let frame = globalRect(window.frame)
            guard x >= frame.minX, x <= frame.maxX, frame.minY >= bottom - 1 else { continue }
            guard frame.minY >= lowestEdge else { continue }
            if let current = best, frame.minY >= globalRect(current.frame).minY - 0.5 { continue }
            best = window
        }
        if let window = best {
            return Surface(window: window, edgeY: globalRect(window.frame).minY)
        }
        return Surface(window: nil, edgeY: ScreenGeometry.unionTopLeft.maxY)
    }

    private func settle(item: PlacedItem, x: CGFloat, on surface: Surface, height h: CGFloat) {
        var updated = item
        // The snowman's own size is its base scale; standing at the very
        // bottom of the screen makes it half again as large.
        let base = item.anchor == "screenBottom" ? item.scale / 1.5 : item.scale
        updated.scale = surface.window == nil ? base * 1.5 : base
        let scaleHeight = SnowmanMetrics.height(scale: updated.scale)
        let centerY = surface.edgeY - SnowmanMetrics.footOffset(item.variant) * scaleHeight
        if let window = surface.window {
            let frame = globalRect(window.frame)
            let resting = restingX(x, in: frame, height: scaleHeight)
            updated.x = Double(resting)
            updated.y = Double(centerY)
            updated.anchor = "windowTop"
            updated.windowNumber = window.id
            updated.restOffsetX = Double(resting - frame.minX)
            centers[item.id] = CGPoint(x: resting, y: centerY)
        } else {
            updated.x = Double(x)
            updated.y = Double(centerY)
            updated.anchor = "screenBottom"
            updated.windowNumber = nil
            updated.restOffsetX = nil
            centers[item.id] = CGPoint(x: x, y: centerY)
        }
        // Landing: kick up the snow at the feet and start the wobble. Spray
        // that lands on a window is excluded from that window's edge, so it
        // keeps falling down the screen.
        SnowWorld.shared.splashAtLanding(x: CGFloat(updated.x), y: surface.edgeY,
                                         windowNumber: surface.window?.id)
        // A release swing that is already running plays out instead of being
        // replaced by a fresh impact wobble.
        if wobbles[item.id] == nil {
            wobbles[item.id] = Wobble(elapsed: 0, direction: Bool.random() ? 1 : -1)
        }
        SnowController.shared.decorations.update(updated)
    }

    private func updateArmSnow(step: CGFloat, settings: SettingsStore, spawning: Bool,
                               live: Set<UUID>) {
        let growing = spawning && settings.pilingEnabled
        for id in live {
            var levels = armSnow[id] ?? [0, 0]
            if growing {
                let rate = step * (0.25 + CGFloat(settings.buildup) * 0.55) * 0.02
                for index in levels.indices { levels[index] = min(1, levels[index] + rate) }
            } else if levels.contains(where: { $0 > 0 }) {
                for index in levels.indices { levels[index] = max(0, levels[index] - step * 0.08) }
            }
            armSnow[id] = levels
        }
        armSnow = armSnow.filter { live.contains($0.key) }
    }

    private func clampX(_ x: CGFloat, height h: CGFloat, union: CGRect) -> CGFloat {
        let margin = 0.55 * h
        return min(max(x, union.minX + margin), max(union.minX + margin, union.maxX - margin))
    }

    /// Keeps the figure from hanging off the end of its window.
    private func restingX(_ x: CGFloat, in frame: CGRect, height h: CGFloat) -> CGFloat {
        let inset = min(0.35 * h, frame.width / 2)
        return min(max(x, frame.minX + inset), max(frame.minX + inset, frame.maxX - inset))
    }
}

// MARK: - Christmas tree motion

/// Live placement state for Christmas trees. A tree rests on a window's top
/// edge or on the bottom snow line, exactly like a snowman, but it is dragged
/// freely and never wobbles.
final class TreeState {
    static let shared = TreeState()

    private struct Motion {
        var x: CGFloat
        var y: CGFloat
        var dragging: Bool
        var vy: CGFloat = 0
    }

    private var motions: [UUID: Motion] = [:]
    private var grabs: [UUID: CGPoint] = [:]
    private var centers: [UUID: CGPoint] = [:]
    /// Tree whose grow handle is showing (the pointer is over its hit panel).
    private var hoveredID: UUID?
    private var scaleGrab: (id: UUID, startDistance: CGFloat,
                            startScale: Double, foot: CGPoint)?
    /// Size being dragged on the grow arrow. Only written back to the store
    /// when the drag ends, so resizing does not persist on every mouse event.
    private var liveScale: [UUID: Double] = [:]

    /// The tree artwork is 180pt tall at scale 1 and almost fills its square.
    static func height(scale: Double) -> CGFloat { 180 * CGFloat(scale) }
    static func width(scale: Double) -> CGFloat { height(scale: scale) * 0.853 }

    /// A coarse alpha mask of the tree artwork, so ornaments can only be hung
    /// on the visible branches and not on the transparent space around them.
    private static let mask: (width: Int, height: Int, cells: [Bool])? = {
        guard let image = Art.image("tree") else { return nil }
        let dim = 96
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: dim, pixelsHigh: dim,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: dim, height: dim))
        NSGraphicsContext.restoreGraphicsState()
        var cells = [Bool](repeating: false, count: dim * dim)
        for y in 0..<dim {
            for x in 0..<dim {
                if let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.06 {
                    cells[y * dim + x] = true
                }
            }
        }
        return (dim, dim, cells)
    }()

    /// True when a point falls on the visible part of a tree centred at
    /// `center` with the given height.
    static func containsVisible(_ point: CGPoint, center: CGPoint, height h: CGFloat) -> Bool {
        let w = h * 0.853
        let u = (point.x - (center.x - w / 2)) / w
        let v = (point.y - (center.y - h / 2)) / h
        guard u >= 0, u < 1, v >= 0, v < 1 else { return false }
        guard let mask else { return true }
        let x = min(mask.width - 1, Int(u * CGFloat(mask.width)))
        let y = min(mask.height - 1, Int(v * CGFloat(mask.height)))
        return mask.cells[y * mask.width + x]
    }

    private init() {}

    private func globalRect(_ rect: CGRect) -> CGRect {
        let origin = ScreenGeometry.unionTopLeft.origin
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func globalPoint(_ point: CGPoint) -> CGPoint {
        let origin = ScreenGeometry.unionTopLeft.origin
        return CGPoint(x: point.x + origin.x, y: point.y + origin.y)
    }

    func center(for item: PlacedItem) -> CGPoint {
        centers[item.id] ?? CGPoint(x: item.x, y: item.y)
    }

    /// The tree's current size, including a resize that is still being dragged.
    func scale(for item: PlacedItem) -> Double {
        liveScale[item.id] ?? item.scale
    }

    func isMoving(_ id: UUID) -> Bool { motions[id] != nil }

    func isDragging(_ id: UUID) -> Bool { motions[id]?.dragging == true }

    func cancelDrag(_ id: UUID) {
        motions.removeValue(forKey: id)
        grabs.removeValue(forKey: id)
        centers.removeValue(forKey: id)
        if hoveredID == id { hoveredID = nil }
        if scaleGrab?.id == id { scaleGrab = nil }
        liveScale.removeValue(forKey: id)
    }

    // MARK: Grow handle

    /// The green corner arrow is shown while the pointer is over the tree, or
    /// while its size is being dragged.
    func showsHandle(_ id: UUID) -> Bool {
        (hoveredID == id || scaleGrab?.id == id) && !isMoving(id)
    }

    func setHovered(_ id: UUID?) {
        guard hoveredID != id else { return }
        hoveredID = id
        SnowOverlay.shared.markHitPanelDirty(id)
    }

    /// A point at the base of the tree, which stays put while it is resized.
    private func footPoint(for item: PlacedItem) -> CGPoint {
        let center = center(for: item)
        return CGPoint(x: center.x, y: center.y + Self.height(scale: scale(for: item)) / 2)
    }

    func beginScale(_ id: UUID, at point: CGPoint) {
        guard let item = SnowController.shared.decoration(withID: id) else { return }
        let foot = footPoint(for: item)
        let target = globalPoint(point)
        let distance = max(8, hypot(target.x - foot.x, target.y - foot.y))
        scaleGrab = (id, distance, item.scale, foot)
        hoveredID = id
        SnowOverlay.shared.markHitPanelDirty(id)
    }

    func dragScale(_ id: UUID, to point: CGPoint) {
        guard let grab = scaleGrab, grab.id == id,
              SnowController.shared.decoration(withID: id) != nil else { return }
        let target = globalPoint(point)
        let distance = hypot(target.x - grab.foot.x, target.y - grab.foot.y)
        let wanted = grab.startScale * Double(max(8, distance) / grab.startDistance)

        // The base stays fixed: the tree may not grow off the top or the
        // sides of the screen.
        let union = ScreenGeometry.unionTopLeft
        let maxByTop = grab.foot.y - union.minY - 4
        let maxBySide = 2 * min(grab.foot.x - union.minX,
                                union.maxX - grab.foot.x) / 0.853
        let maxHeight = max(60, min(maxByTop, maxBySide))
        let height = min(max(180 * CGFloat(wanted), 60), maxHeight)
        let scale = Double(height / 180)

        liveScale[id] = scale
        centers[id] = CGPoint(x: grab.foot.x, y: grab.foot.y - height / 2)
        SnowOverlay.shared.markHitPanelDirty(id)
    }

    func endScale(_ id: UUID) {
        scaleGrab = nil
        if let scale = liveScale.removeValue(forKey: id),
           let item = SnowController.shared.decoration(withID: id) {
            var updated = item
            updated.scale = scale
            // Keep the feet on the surface: the centre moves up by half the
            // height difference.
            updated.y = Double(CGFloat(item.y) + Self.height(scale: item.scale) / 2
                               - Self.height(scale: scale) / 2)
            SnowController.shared.decorations.update(updated)
        }
        SnowOverlay.shared.markHitPanelDirty(id)
    }

    // MARK: Dragging

    func beginDrag(_ item: PlacedItem, at point: CGPoint) {
        let current = center(for: item)
        let target = globalPoint(point)
        grabs[item.id] = CGPoint(x: current.x - target.x, y: current.y - target.y)
        motions[item.id] = Motion(x: current.x, y: current.y, dragging: true)
        centers[item.id] = current
    }

    func drag(_ id: UUID, to point: CGPoint) {
        guard var motion = motions[id], motion.dragging, let grab = grabs[id],
              let item = SnowController.shared.decoration(withID: id) else { return }
        let target = globalPoint(point)
        let union = ScreenGeometry.unionTopLeft
        let halfWidth = Self.width(scale: item.scale) / 2
        let halfHeight = Self.height(scale: item.scale) / 2
        motion.x = min(max(target.x + grab.x, union.minX + halfWidth),
                       max(union.minX + halfWidth, union.maxX - halfWidth))
        motion.y = min(max(target.y + grab.y, union.minY + halfHeight),
                       max(union.minY + halfHeight, union.maxY - halfHeight))
        motions[id] = motion
        centers[id] = CGPoint(x: motion.x, y: motion.y)
    }

    /// Lets go of the tree. It falls with the same gravity as a snowman until
    /// a window's top edge (below its feet) or the bottom snow line catches it.
    func endDrag(_ id: UUID) {
        guard SnowController.shared.decoration(withID: id) != nil else {
            cancelDrag(id)
            return
        }
        grabs.removeValue(forKey: id)

        guard var motion = motions[id] else { return }
        motion.dragging = false
        motion.vy = 0
        motions[id] = motion
        centers[id] = CGPoint(x: motion.x, y: motion.y)
    }

    // MARK: Per-frame update

    func update(dt: TimeInterval) {
        let store = SnowController.shared.decorations
        let items = store.items.filter { $0.kind == "tree" }
        let live = Set(items.map(\.id))
        let union = ScreenGeometry.unionTopLeft
        let step = CGFloat(dt)
        let fallingWindows = motions.values.contains { !$0.dragging }
            ? WindowTracker.shared.currentWindows() : []
        let bottomEdge = ScreenGeometry.bottomEdgeY(
            dockAbove: SnowController.shared.settings.bottomAnchor == .dockAbove)

        for item in items {
            let liveSize = scale(for: item)
            let h = Self.height(scale: liveSize)
            let w = Self.width(scale: liveSize)
            if var motion = motions[item.id] {
                if motion.dragging {
                    centers[item.id] = CGPoint(x: motion.x, y: motion.y)
                    continue
                }
                let previousBottom = motion.y + h / 2
                motion.vy += 1500 * step
                motion.y += motion.vy * step
                let x = clampX(motion.x, width: w, union: union)
                motion.x = x
                let bottom = motion.y + h / 2
                let surface = landingSurface(x: x, below: previousBottom,
                                             windows: fallingWindows, height: h,
                                             bottomEdge: bottomEdge)
                if bottom >= surface.edgeY - 0.01 {
                    settle(item: item, x: x, edgeY: surface.edgeY,
                           window: surface.window, height: h)
                    motions.removeValue(forKey: item.id)
                } else {
                    motions[item.id] = motion
                    centers[item.id] = CGPoint(x: x, y: motion.y)
                }
            } else {
                centers[item.id] = restingCenter(for: item, height: h, union: union,
                                                 bottomEdge: bottomEdge)
            }
        }
        motions = motions.filter { live.contains($0.key) }
        grabs = grabs.filter { live.contains($0.key) }
        centers = centers.filter { live.contains($0.key) }
    }

    private struct Surface {
        let window: TrackedWindow?
        let edgeY: CGFloat
    }

    /// Nearest window top edge below the tree's feet, else the bottom line.
    private func landingSurface(x: CGFloat, below bottom: CGFloat,
                                windows: [TrackedWindow], height h: CGFloat,
                                bottomEdge: CGFloat) -> Surface {
        var best: TrackedWindow?
        for window in windows {
            let frame = globalRect(window.frame)
            guard x >= frame.minX, x <= frame.maxX, frame.minY >= bottom - 1 else { continue }
            guard frame.minY >= ScreenGeometry.unionTopLeft.minY + h else { continue }
            if let current = best, frame.minY >= globalRect(current.frame).minY - 0.5 { continue }
            best = window
        }
        if let window = best {
            return Surface(window: window, edgeY: globalRect(window.frame).minY)
        }
        return Surface(window: nil, edgeY: bottomEdge)
    }

    private func settle(item: PlacedItem, x: CGFloat, edgeY: CGFloat,
                        window: TrackedWindow?, height h: CGFloat) {
        var updated = item
        let w = h * 0.853
        if let window {
            let frame = globalRect(window.frame)
            let resting = windowX(x, in: frame, width: w)
            updated.x = Double(resting)
            updated.y = Double(edgeY - h / 2)
            updated.anchor = "windowTop"
            updated.windowNumber = window.id
            updated.restOffsetX = Double(resting - frame.minX)
            centers[item.id] = CGPoint(x: resting, y: edgeY - h / 2)
        } else {
            let resting = clampX(x, width: w,
                                 union: ScreenGeometry.unionTopLeft)
            updated.x = Double(resting)
            updated.y = Double(edgeY - h / 2)
            updated.anchor = "screenBottom"
            updated.windowNumber = nil
            updated.restOffsetX = nil
            centers[item.id] = CGPoint(x: resting, y: edgeY - h / 2)
        }
        SnowController.shared.decorations.update(updated)
    }

    private func restingCenter(for item: PlacedItem, height h: CGFloat,
                               union: CGRect, bottomEdge: CGFloat) -> CGPoint {
        let w = h * 0.853
        if item.anchor == "windowTop", let number = item.windowNumber,
           let rect = hostRect(for: number) {
            let frame = globalRect(rect)
            if frame.minY >= union.minY + h - 0.5 {
                let offset = CGFloat(item.restOffsetX ?? (item.x - Double(frame.minX)))
                let x = windowX(frame.minX + offset, in: frame, width: w)
                return CGPoint(x: x, y: frame.minY - h / 2)
            }
        }
        // A tree saved before placement was introduced sits wherever it was
        // clicked; put it on the window below that point instead.
        if item.anchor == "desktop" {
            let query = CGPoint(x: item.x - union.minX, y: item.y - union.minY)
            if let window = WindowTracker.shared.window(at: query) {
                let frame = globalRect(window.frame)
                if frame.minY >= union.minY + h - 0.5 {
                    let x = windowX(CGFloat(item.x), in: frame, width: w)
                    return CGPoint(x: x, y: frame.minY - h / 2)
                }
            }
        }
        let x = clampX(CGFloat(item.x), width: w, union: union)
        return CGPoint(x: x, y: bottomEdge - h / 2)
    }

    private func hostRect(for number: UInt32) -> CGRect? {
        if let ledge = SnowWorld.shared.ledges.first(where: { $0.windowNumber == number }) {
            return ledge.rect
        }
        return WindowTracker.shared.window(number: number)?.frame
    }

    private func clampX(_ x: CGFloat, width w: CGFloat, union: CGRect) -> CGFloat {
        let margin = w / 2
        return min(max(x, union.minX + margin), max(union.minX + margin, union.maxX - margin))
    }

    /// Keeps the whole tree inside the window it stands on.
    private func windowX(_ x: CGFloat, in frame: CGRect, width w: CGFloat) -> CGFloat {
        let inset = min(w / 2, frame.width / 2)
        return min(max(x, frame.minX + inset), max(frame.minX + inset, frame.maxX - inset))
    }
}

final class SnowController: ObservableObject {
    static let shared = SnowController()

    /// Most snowmen the desktop can hold at once.
    static let maxSnowmen = 5

    /// A snowball rolled along a window's snow. Its diameter grows up to the
    /// size of the standard snowman's head ball.
    static let initialBallDiameter: CGFloat = 14
    /// The head ball of a standard snowman, half again as wide: a rolled
    /// snowball reads too small at the head's exact size.
    static let maxBallDiameter: CGFloat =
        SnowmanMetrics.headBall.height * SnowmanMetrics.baseHeight * 0.92 * 1.5
    /// Snow volume needed to square the diameter by one point. Growth and the
    /// amount a ball is made of both use it.
    static let ballGrowth: CGFloat = 4.5

    struct Snowball {
        let id: UUID
        /// Host ledge while the ball rests on or rolls along a window. Nil
        /// while it is being carried or falling through the air.
        var ledgeID: String?
        /// Distance from the ledge's left edge to the ball's centre.
        var offsetX: CGFloat
        /// Absolute centre in the global top-left space when airborne.
        var x: CGFloat
        var y: CGFloat
        var diameter: CGFloat
        var vx: CGFloat = 0
        var vy: CGFloat = 0
        var airborne = false
        /// Pile snow swallowed while the ball grew. What it leaves behind at
        /// the bottom of the screen is three times this amount, so a bigger
        /// ball dumps more snow only because it actually ate more on its way.
        var eaten: CGFloat = 0
        /// How far along the ledge a single hit may carry this ball. Set the
        /// first time a bigger ball shoves it, cleared once the ball is picked
        /// up or leaves the ledge.
        var pushLimit: CGFloat? = nil
    }

    private var snowballs: [UUID: Snowball] = [:]
    private var rollingBallID: UUID?
    /// True from the press that grabbed or created a ball until it is let go,
    /// so a gesture keeps swallowing events even after the ball is merged into
    /// another one or stacked into a snowman.
    private var rollingActive = false
    /// Horizontal speed of snowballs that were let go and keep rolling.
    private var ballVelocities: [UUID: CGFloat] = [:]
    private var rollVelocity: CGFloat = 0
    private var rollLastTime: TimeInterval = 0
    private var dragPinned = true
    private var dragPressY: CGFloat = 0
    private var dragGrab = CGPoint.zero
    private var rollLastX: CGFloat?
    private var rollMoved = false
    private var rollWasNew = false
    private var snowCursorShown = false
    private var snowballCursorCache: NSCursor?

    let settings = SettingsStore()
    let decorations = DecorationStore()
    @Published var isSnowing = false

    private var frameTimer: Timer?
    private var monitors: [Any] = []
    private var lastFrame = Date()
    private var lastDragSyncTime: TimeInterval = 0
    private var shakeFlips = 0
    private var lastDragDX: CGFloat = 0
    private var lastDragTime: TimeInterval = 0

    // Fast path for window dragging: the panel is moved synchronously from the
    // drag event itself. The pointer delta gives a lag-free position (the window
    // moves with the pointer), while the window server frame is still sampled to
    // confirm the drag and to recover from snapping or resizing.
    private var dragWindowNumber: UInt32?
    private var dragStartFrame: CGRect?
    private var dragStartMouse: CGPoint?
    private var dragConfirmed = false
    /// Timestamp of the last drag event on which the window's size changed.
    private var lastResizeTime: TimeInterval = -10
    private var lastDragActivity = Date()
    /// True when the current press landed on a window's title bar, which is the
    /// only place a window can be dragged from. Used to tell a real window
    /// shake apart from a fast pointer sweep inside a stationary window.
    private var pressInTitleBar = false
    private var activityToken: NSObjectProtocol?
    /// Snowman currently being dragged by the mouse. Set from the snowman's
    /// own hit panel, so the press never reaches the window underneath.
    private var snowmanDragID: UUID?
    /// Snowman that is being placed: it follows the pointer without a button
    /// held until the next click drops it.
    private var hoverPlaceID: UUID?
    private var hoverMonitor: Any?
    /// Part currently being dragged from the settings pane onto a snowman.
    private var draggingPart: SnowmanPart?
    /// Ornament currently being dragged from the settings pane onto a tree.
    private var draggingOrnament: (image: String, title: String)?
    /// Tree that is being placed: it follows the pointer until clicked.
    private var hoverTreeID: UUID?
    private var treeHoverMonitor: Any?
    private var treeDragID: UUID?

    // MARK: Snow rolling

    /// The snowballs resting on a window's snow, for drawing in that window's
    /// pile panel.
    func snowballs(on ledgeID: String) -> [(offsetX: CGFloat, diameter: CGFloat)] {
        snowballs.values
            .filter { $0.ledgeID == ledgeID && !$0.airborne }
            .map { ($0.offsetX, $0.diameter) }
    }

    /// Balls in mid-air, drawn on the front panel above every window.
    func airborneSnowballs() -> [(x: CGFloat, y: CGFloat, diameter: CGFloat)] {
        snowballs.values.filter { $0.airborne }
            .map { ($0.x, $0.y, $0.diameter) }
    }

    private func ledge(id: String) -> Ledge? {
        SnowWorld.shared.ledges.first(where: { $0.id == id })
    }

    /// Centre of a ball in the global top-left space.
    private func ballCenter(_ ball: Snowball) -> CGPoint {
        if let id = ball.ledgeID, let ledge = ledge(id: id) {
            let origin = ScreenGeometry.unionTopLeft.origin
            return CGPoint(x: ledge.rect.minX + origin.x + ball.offsetX,
                           y: ledge.rect.minY + origin.y - ball.diameter / 2)
        }
        return CGPoint(x: ball.x, y: ball.y)
    }

    /// Keeps a ball wholly inside the displays' bounding box. A ball carried
    /// past an edge stops against it instead of being drawn half off-screen.
    private func clampToScreen(_ ball: inout Snowball) {
        let union = ScreenGeometry.unionTopLeft
        let radius = ball.diameter / 2
        let lo = union.minX + radius
        let hi = union.maxX - radius
        let top = union.minY + radius
        if ball.x < lo {
            ball.x = lo
            ball.vx = max(0, ball.vx)
        } else if ball.x > hi {
            ball.x = hi
            ball.vx = min(0, ball.vx)
        }
        if ball.y < top {
            ball.y = top
            ball.vy = max(0, ball.vy)
        }
    }

    /// Ledge offsets are measured from the window's left edge in the same
    /// space as `ballCenter`, so the origin shifts cancel out here.
    private func screenOffsetRange(for ledge: Ledge, radius: CGFloat) -> ClosedRange<CGFloat> {
        let low = radius - ledge.rect.minX
        let high = ScreenGeometry.unionTopLeft.width - radius - ledge.rect.minX
        return low...max(low, high)
    }

    /// Restricts a ball's offset to both the window's width and the displays'
    /// width, so a ball on a window hanging past a screen edge stays visible.
    private func clampOffset(_ offsetX: CGFloat, on ledge: Ledge, radius: CGFloat) -> CGFloat {
        let screen = screenOffsetRange(for: ledge, radius: radius)
        let low = max(radius, screen.lowerBound)
        let high = min(ledge.rect.width - radius, screen.upperBound)
        return min(max(offsetX, low), max(low, high))
    }

    /// The snowball under a point (union top-left space), if any. A grown ball
    /// reaches above the snow band, so it is hit-tested on its own circle.
    private func ball(at point: CGPoint) -> Snowball? {
        let origin = ScreenGeometry.unionTopLeft.origin
        let gp = CGPoint(x: point.x + origin.x, y: point.y + origin.y)
        for ball in snowballs.values {
            let center = ballCenter(ball)
            let radius = ball.diameter / 2 + 4
            let dx = gp.x - center.x
            let dy = gp.y - center.y
            if dx * dx + dy * dy <= radius * radius { return ball }
        }
        return nil
    }

    private struct SnowHover {
        let ledge: Ledge
        let localX: CGFloat
    }

    /// The frontmost window whose snow covers `point` (union top-left space).
    private func snowEdge(at point: CGPoint) -> SnowHover? {
        for window in WindowTracker.shared.windowsBackToFront() {
            guard let ledge = SnowWorld.shared.ledges.first(where: { $0.windowNumber == window.id }) else { continue }
            let rect = ledge.rect
            guard point.x >= rect.minX, point.x <= rect.maxX else { continue }
            let depth = SnowWorld.shared.piles[ledge.id] ?? 0
            guard depth > 2.5 else { continue }
            let top = rect.minY - min(depth, 24) - 2
            if point.y >= top, point.y <= rect.minY + 1 {
                return SnowHover(ledge: ledge, localX: point.x - rect.minX)
            }
        }
        return nil
    }

    private func isOverSnowman(_ point: CGPoint) -> Bool {
        let origin = ScreenGeometry.unionTopLeft.origin
        let p = CGPoint(x: point.x + origin.x, y: point.y + origin.y)
        for item in decorations.items where item.kind == "snowman" {
            let h = SnowmanMetrics.height(scale: item.scale)
            if SnowmanMetrics.hitRect(center: SnowmanState.shared.center(for: item),
                                      height: h).contains(p) {
                return true
            }
        }
        return false
    }

    /// Handles a mouse event on window snow. Returns true when the event was
    /// part of rolling a snowball and must not also drag the window.
    private func handleSnowballEvent(_ event: NSEvent) -> Bool {
        let point = Self.mouseTopLeft()
        let origin = ScreenGeometry.unionTopLeft.origin
        let gp = CGPoint(x: point.x + origin.x, y: point.y + origin.y)
        switch event.type {
        case .leftMouseDown:
            guard !Self.pointIsOverOwnWindow(point) else { return false }
            if var grabbed = ball(at: point) {
                rollingBallID = grabbed.id
                rollWasNew = false
                ballVelocities.removeValue(forKey: grabbed.id)
                // Taking hold of a shoved ball lets it travel where the
                // pointer goes again.
                grabbed.pushLimit = nil
                let center = ballCenter(grabbed)
                dragGrab = CGPoint(x: center.x - gp.x, y: center.y - gp.y)
                if grabbed.airborne {
                    // Catching a falling ball lets it be carried again.
                    dragPinned = false
                    grabbed.airborne = false
                    grabbed.ledgeID = nil
                    grabbed.x = center.x
                    grabbed.y = center.y
                } else {
                    dragPinned = true
                    if let ledge = ledge(id: grabbed.ledgeID ?? "") {
                        grabbed.offsetX = clampOffset(grabbed.offsetX, on: ledge,
                                                      radius: grabbed.diameter / 2)
                    }
                }
                snowballs[grabbed.id] = grabbed
            } else if isOverSnowman(point) {
                // A snowman takes the click only when no ball is under the
                // pointer, so a ball resting beneath its arms stays pickable.
                return false
            } else if let hit = snowEdge(at: point) {
                let ball = Snowball(id: UUID(), ledgeID: hit.ledge.id,
                                    offsetX: clampOffset(hit.localX, on: hit.ledge,
                                                         radius: Self.initialBallDiameter / 2),
                                    x: 0, y: 0,
                                    diameter: Self.initialBallDiameter,
                                    // The ball itself is packed from the same
                                    // snow, so it starts with that much snow.
                                    eaten: Self.initialBallDiameter * Self.initialBallDiameter
                                        / Self.ballGrowth)
                snowballs[ball.id] = ball
                rollingBallID = ball.id
                rollWasNew = true
                dragPinned = true
                dragGrab = .zero
                SnowOverlay.shared.repaintPiles([hit.ledge.id])
            } else {
                return false
            }
            dragPressY = gp.y
            rollLastX = point.x
            rollLastTime = event.timestamp
            rollVelocity = 0
            rollMoved = false
            rollingActive = true
            showSnowCursor(true)
            return true

        case .leftMouseDragged:
            guard rollingActive else { return false }
            guard let id = rollingBallID, var ball = snowballs[id] else { return true }
            let dx = point.x - (rollLastX ?? point.x)
            rollLastX = point.x
            let elapsed = max(0.001, event.timestamp - rollLastTime)
            rollLastTime = event.timestamp
            var instant: CGFloat = 0
            if abs(dx) > 0.01 {
                rollMoved = true
                instant = dx / CGFloat(elapsed)
                rollVelocity = min(1500, max(-1500, rollVelocity * 0.55 + instant * 0.45))
            }
            if dragPinned, abs(gp.y - dragPressY) > Self.initialBallDiameter {
                // Left the grip of the edge: the ball now follows the pointer.
                dragPinned = false
                let center = ballCenter(ball)
                ball.airborne = true
                ball.ledgeID = nil
                ball.pushLimit = nil
                ball.x = center.x
                ball.y = center.y
                dragGrab = CGPoint(x: center.x - gp.x, y: center.y - gp.y)
            }
            if dragPinned {
                if abs(dx) > 0.01, let ledgeID = advanceSnowball(&ball, dx: dx) {
                    snowballs[id] = ball
                    SnowOverlay.shared.repaintPiles([ledgeID])
                    switch resolveContacts(of: id, pushSpeed: instant) {
                    case .none:
                        break
                    case .consumed:
                        rollingBallID = nil
                    case .merged(let survivor):
                        rollingBallID = survivor
                        if let merged = snowballs[survivor] {
                            let center = ballCenter(merged)
                            dragGrab = CGPoint(x: center.x - gp.x, y: center.y - gp.y)
                        }
                    }
                }
            } else {
                ball.x = gp.x + dragGrab.x
                ball.y = gp.y + dragGrab.y
                ball.airborne = true
                ball.vx = 0
                ball.vy = 0
                pushOutOfSnowmen(&ball)
                clampToScreen(&ball)
                snowballs[id] = ball
            }
            return true

        case .leftMouseUp:
            guard rollingActive else { return false }
            rollingActive = false
            guard let id = rollingBallID, var ball = snowballs[id] else {
                // The ball was merged or stacked away during the drag.
                rollingBallID = nil
                rollWasNew = false
                dragPinned = true
                return true
            }
            if rollWasNew, !rollMoved {
                // A plain click on the snow leaves no snowball behind.
                snowballs.removeValue(forKey: id)
                ballVelocities.removeValue(forKey: id)
                if let ledgeID = ball.ledgeID {
                    SnowOverlay.shared.repaintPiles([ledgeID])
                }
            } else if !dragPinned {
                // Dropped in mid-air: it falls, carrying the throw's speed.
                let center = ballCenter(ball)
                ball.airborne = true
                ball.ledgeID = nil
                ball.x = center.x
                ball.y = center.y
                ball.vx = min(1200, max(-1200, rollVelocity))
                ball.vy = 0
                snowballs[id] = ball
            } else if event.timestamp - rollLastTime < 0.12, abs(rollVelocity) > 40 {
                ballVelocities[id] = rollVelocity * 0.7
            }
            rollingBallID = nil
            rollLastX = nil
            rollMoved = false
            rollVelocity = 0
            dragPinned = true
            return true
        default:
            return false
        }
    }

    /// Rolls a ball by `dx` along its window, absorbing snow or shoving it
    /// aside. Returns the ledge id that should be repainted.
    private func advanceSnowball(_ ball: inout Snowball, dx: CGFloat) -> String? {
        guard let ledgeID = ball.ledgeID,
              let ledge = ledge(id: ledgeID) else { return nil }
        let width = ledge.rect.maxX - ledge.rect.minX
        let radius = ball.diameter / 2
        let oldX = ball.offsetX
        let lowLimit = clampOffset(radius, on: ledge, radius: radius)
        let highLimit = clampOffset(width - radius, on: ledge, radius: radius)
        let newX = min(max(oldX + dx, lowLimit), max(lowLimit, highLimit))
        guard abs(newX - oldX) > 0.0001 else { return ledgeID }
        ball.offsetX = newX
        let low = min(oldX, newX) - radius
        let high = max(oldX, newX) + radius
        if ball.diameter < Self.maxBallDiameter - 0.01 {
            // Still growing: the snow it rolls over is swallowed silently.
            let volume = SnowWorld.shared.takeSnow(ledgeID: ledgeID, from: low, to: high)
            ball.eaten += volume
            ball.diameter = min(Self.maxBallDiameter,
                                sqrt(ball.diameter * ball.diameter
                                     + volume * Self.ballGrowth))
        } else {
            // Full size: it can only shove the snow aside.
            SnowWorld.shared.plowSnow(ledgeID: ledgeID, from: low, to: high,
                                      windowNumber: ledge.windowNumber ?? 0,
                                      direction: dx >= 0 ? 1 : -1)
        }
        return ledgeID
    }

    /// Advances released snowballs: friction along a window, gravity in the
    /// air, and a burst into snow where one reaches the bottom of the screen.
    private func updateSnowballs(dt: CGFloat) {
        let friction: CGFloat = 1250
        for (id, stored) in ballVelocities {
            if id == rollingBallID {
                ballVelocities.removeValue(forKey: id)
                continue
            }
            guard var ball = snowballs[id], !ball.airborne,
                  let ledgeID = ball.ledgeID,
                  let ledge = ledge(id: ledgeID) else {
                ballVelocities.removeValue(forKey: id)
                continue
            }
            let width = ledge.rect.maxX - ledge.rect.minX
            let radius = ball.diameter / 2
            var speed = stored
            let target = ball.offsetX + speed * dt
            if (speed > 0 && target >= width - radius - 0.01)
                || (speed < 0 && target <= radius + 0.01) {
                // Rolling off the window: carry the speed into a fall.
                ball.offsetX = clampOffset(speed > 0 ? width - radius : radius,
                                           on: ledge, radius: radius)
                let center = ballCenter(ball)
                ball.airborne = true
                ball.ledgeID = nil
                ball.pushLimit = nil
                ball.x = center.x
                ball.y = center.y
                ball.vx = speed
                ball.vy = 0
                snowballs[id] = ball
                ballVelocities.removeValue(forKey: id)
                SnowOverlay.shared.repaintPiles([ledgeID])
                continue
            }
            if speed != 0, let touched = advanceSnowball(&ball, dx: speed * dt) {
                // A shoved ball only travels a short distance per hit.
                if let limit = ball.pushLimit,
                   (speed > 0 && ball.offsetX >= limit) || (speed < 0 && ball.offsetX <= limit) {
                    ball.offsetX = limit
                    ballVelocities.removeValue(forKey: id)
                }
                snowballs[id] = ball
                SnowOverlay.shared.repaintPiles([touched])
                switch resolveContacts(of: id, pushSpeed: speed) {
                case .none:
                    // A blocked ball had its speed cleared: stop coasting.
                    if ballVelocities[id] == nil { continue }
                case .consumed, .merged:
                    ballVelocities.removeValue(forKey: id)
                    continue
                }
            }
            speed -= (speed > 0 ? friction : -friction) * dt
            if abs(speed) <= 30 {
                ballVelocities.removeValue(forKey: id)
            } else {
                ballVelocities[id] = speed
            }
        }

        for snapshot in Array(snowballs.values) where snapshot.airborne {
            // A ball held by the pointer follows the mouse instead of falling.
            if snapshot.id == rollingBallID, !dragPinned { continue }
            var ball = snapshot
            let radius = ball.diameter / 2
            ball.vy += 1500 * dt
            let previousBottom = ball.y + radius
            ball.x += ball.vx * dt
            ball.y += ball.vy * dt
            ball.vx *= max(0, 1 - 0.5 * dt)
            clampToScreen(&ball)
            let bottom = ball.y + radius
            if let hit = landingLedge(x: ball.x, from: previousBottom, to: bottom) {
                let origin = ScreenGeometry.unionTopLeft.origin
                ball.airborne = false
                ball.ledgeID = hit.id
                ball.offsetX = clampOffset(ball.x - (hit.rect.minX + origin.x),
                                           on: hit, radius: radius)
                ball.x = 0
                ball.y = 0
                ball.vx = 0
                ball.vy = 0
                snowballs[ball.id] = ball
                SnowOverlay.shared.repaintPiles([hit.id])
                if case .consumed = resolveContacts(of: ball.id) {
                    snowballs.removeValue(forKey: ball.id)
                }
            } else if bottom >= ScreenGeometry.unionTopLeft.maxY {
                explode(ball)
                snowballs.removeValue(forKey: ball.id)
            } else {
                snowballs[ball.id] = ball
            }
        }
    }

    /// The nearest window edge a falling ball crosses on this step.
    private func landingLedge(x: CGFloat, from: CGFloat, to: CGFloat) -> Ledge? {        let origin = ScreenGeometry.unionTopLeft.origin
        var best: Ledge?
        var bestY: CGFloat = .greatestFiniteMagnitude
        for window in WindowTracker.shared.windowsBackToFront() {
            guard let ledge = SnowWorld.shared.ledges.first(where: { $0.windowNumber == window.id }) else { continue }
            let edge = ledge.rect.minY + origin.y
            guard x >= ledge.rect.minX + origin.x,
                  x <= ledge.rect.maxX + origin.x,
                  edge >= from - 1, edge <= to + 0.5 else { continue }
            if edge < bestY {
                bestY = edge
                best = ledge
            }
        }
        return best
    }

    /// Bursts a ball into snow where it hits the bottom of the screen. It
    /// leaves 1.35 times the pile snow it swallowed while rolling, tuned down
    /// from three times so the mound reads at a believable size. How big it
    /// gets still follows how much the ball actually ate, not its final
    /// diameter.
    private func explode(_ ball: Snowball) {
        // The bottom drift lives in the union's own space; ball positions are
        // offset by the union's top-left corner.
        let impactX = ball.x - ScreenGeometry.unionTopLeft.minX
        SnowWorld.shared.burstSnowball(x: impactX, volume: ball.eaten * 1.35,
                                       diameter: ball.diameter)
    }

    // MARK: Snowball collisions

    private enum ContactResult {
        case none
        /// The ball was swallowed, either by a merge or by completing a
        /// two-ball snowman.
        case consumed
        /// The ball merged into another ball that survives.
        case merged(into: UUID)
    }

    /// Most snow a full-size ball can carry; a merge can not exceed it.
    private static let maxBallSnow: CGFloat =
        maxBallDiameter * maxBallDiameter / ballGrowth

    private func isFullBall(_ diameter: CGFloat) -> Bool {
        diameter >= Self.maxBallDiameter - 0.5
    }

    /// Whether two balls count as "the same size" for merging and stacking.
    private func isSameSize(_ a: CGFloat, _ b: CGFloat) -> Bool {
        abs(a - b) <= max(0.8, 0.02 * max(a, b))
    }

    /// Resolves everything a ball touches on its ledge. `pushSpeed` is the
    /// signed speed it is moving at and is handed to anything it shoves along.
    @discardableResult
    private func resolveContacts(of id: UUID, pushSpeed: CGFloat = 0) -> ContactResult {
        guard var ball = snowballs[id], !ball.airborne,
              let ledgeID = ball.ledgeID,
              let ledge = ledge(id: ledgeID) else { return .none }
        let origin = ScreenGeometry.unionTopLeft.origin
        let radius = ball.diameter / 2

        // Standing snowmen: the ball stops against the lower snowball. This is
        // checked purely geometrically, so it works on any window or on the
        // bottom of the screen without matching ledge identifiers.
        let ballCenterPoint = ballCenter(ball)
        for item in decorations.items
        where item.kind == "snowman" && !SnowmanState.shared.isMoving(item.id) {
            let h = SnowmanMetrics.height(scale: item.scale)
            let twoBall = item.variant == "twoBall"
            // A two-ball figure stands on its middle ball, so that is the
            // ball a snowball runs into; the taller build has a bottom ball.
            let bodyOffset = twoBall ? SnowmanMetrics.middleBall.y
                                     : SnowmanMetrics.bottomBall.y
            let snowRadius = twoBall
                ? SnowmanMetrics.middleBall.height * 0.92 * h / 2
                : 0.26 * h
            let snowCenter = SnowmanState.shared.center(for: item)
            let bodyCenter = CGPoint(x: snowCenter.x, y: snowCenter.y + bodyOffset * h)
            let dx = ballCenterPoint.x - bodyCenter.x
            let dy = ballCenterPoint.y - bodyCenter.y
            let reach = radius + snowRadius
            guard dx * dx + dy * dy < reach * reach else { continue }
            if twoBall, isFullBall(ball.diameter) {
                // The third full ball turns the pair into a standard snowman.
                upgradeTwoBallSnowman(item)
                snowballs.removeValue(forKey: id)
                ballVelocities.removeValue(forKey: id)
                SnowOverlay.shared.repaintPiles([ledgeID])
                return .consumed
            }
            let side: CGFloat = dx >= 0 ? 1 : -1
            let limit = bodyCenter.x + side * reach - (ledge.rect.minX + origin.x)
            ball.offsetX = clampOffset(limit, on: ledge, radius: radius)
            ballVelocities.removeValue(forKey: id)
            snowballs[id] = ball
            return .none
        }

        // Other balls on the same ledge.
        for other in Array(snowballs.values) where other.id != id
            && !other.airborne && other.ledgeID == ledgeID {
            let otherRadius = other.diameter / 2
            let separation = radius + otherRadius
            let gap = abs(other.offsetX - ball.offsetX)
            guard gap < separation else { continue }
            let side: CGFloat = other.offsetX >= ball.offsetX ? 1 : -1

            if ball.diameter > other.diameter + max(0.8, 0.02 * other.diameter) {
                // Bigger ball: it shoves the smaller one along in front of it,
                // but a single hit only carries it about three full balls.
                var moved = other
                if let limit = moved.pushLimit,
                   (side > 0 && limit < moved.offsetX) || (side < 0 && limit > moved.offsetX) {
                    moved.pushLimit = nil
                }
                if moved.pushLimit == nil {
                    moved.pushLimit = clampOffset(
                        moved.offsetX + side * 3 * Self.maxBallDiameter,
                        on: ledge, radius: otherRadius)
                }
                var target = moved.offsetX + side * (separation - gap)
                if let limit = moved.pushLimit {
                    target = side > 0 ? min(target, limit) : max(target, limit)
                }
                moved.offsetX = clampOffset(target, on: ledge, radius: otherRadius)
                snowballs[other.id] = moved
                ball.offsetX = clampOffset(moved.offsetX - side * separation, on: ledge,
                                           radius: radius)
                if abs(moved.offsetX - other.offsetX) < 0.01 {
                    // The smaller ball has nowhere left to go: both stop.
                    ballVelocities.removeValue(forKey: id)
                } else {
                    ballVelocities[other.id] = max(-700, min(700, pushSpeed))
                }
                snowballs[id] = ball
                SnowOverlay.shared.repaintPiles([ledgeID])
                return .none
            }

            if ball.diameter < other.diameter - max(0.8, 0.02 * other.diameter) {
                // Smaller ball: it can not move the bigger one.
                ball.offsetX = clampOffset(other.offsetX - side * separation,
                                           on: ledge, radius: radius)
                ballVelocities.removeValue(forKey: id)
                snowballs[id] = ball
                return .none
            }

            // Same size.
            if isFullBall(ball.diameter), isFullBall(other.diameter) {
                makeTwoBallSnowman(bottom: other)
                snowballs.removeValue(forKey: id)
                snowballs.removeValue(forKey: other.id)
                ballVelocities.removeValue(forKey: id)
                ballVelocities.removeValue(forKey: other.id)
                return .consumed
            }
            var merged = other
            merged.diameter = min(Self.maxBallDiameter,
                                  sqrt(other.diameter * other.diameter
                                       + ball.diameter * ball.diameter))
            merged.eaten = min(Self.maxBallSnow, other.eaten + ball.eaten)
            merged.offsetX = clampOffset(merged.offsetX, on: ledge, radius: merged.diameter / 2)
            snowballs[other.id] = merged
            snowballs.removeValue(forKey: id)
            ballVelocities.removeValue(forKey: id)
            ballVelocities.removeValue(forKey: other.id)
            SnowOverlay.shared.repaintPiles([ledgeID])
            return .merged(into: other.id)
        }
        return .none
    }

    /// Keeps a ball carried by the pointer outside every standing snowman's
    /// snowballs, so it can not be dragged straight through a figure.
    private func pushOutOfSnowmen(_ ball: inout Snowball) {
        for item in decorations.items
        where item.kind == "snowman" && !SnowmanState.shared.isMoving(item.id) {
            let h = SnowmanMetrics.height(scale: item.scale)
            let center = SnowmanState.shared.center(for: item)
            var circles: [(center: CGPoint, radius: CGFloat)] = []
            if item.variant == "twoBall" {
                for part in [SnowmanMetrics.middleBall, SnowmanMetrics.headBall] {
                    circles.append((CGPoint(x: center.x + part.x * h,
                                            y: center.y + part.y * h),
                                    part.height * 0.92 * part.widthScale * h / 2))
                }
            } else {
                for part in [SnowmanMetrics.bottomBall, SnowmanMetrics.middleBall,
                             SnowmanMetrics.headBall] {
                    circles.append((CGPoint(x: center.x + part.x * h,
                                            y: center.y + part.y * h),
                                    part.height * 0.92 * part.widthScale * h / 2))
                }
            }
            let ballRadius = ball.diameter / 2
            for circle in circles {
                let dx = ball.x - circle.center.x
                let dy = ball.y - circle.center.y
                let minDistance = ballRadius + circle.radius
                let distance = hypot(dx, dy)
                guard distance < minDistance else { continue }
                if distance < 0.001 {
                    ball.y = circle.center.y - minDistance
                } else {
                    ball.x = circle.center.x + dx / distance * minDistance
                    ball.y = circle.center.y + dy / distance * minDistance
                }
            }
        }
    }

    /// Stacks a second full ball onto `bottom`, building the two-ball snowman.
    private func makeTwoBallSnowman(bottom: Snowball) {
        guard let ledgeID = bottom.ledgeID, let ledge = ledge(id: ledgeID) else { return }
        let origin = ScreenGeometry.unionTopLeft.origin
        let scale = SnowmanMetrics.TwoBall.scale(ballDiameter: bottom.diameter)
        let h = SnowmanMetrics.height(scale: scale)
        let centerX = ledge.rect.minX + origin.x + bottom.offsetX
        var item = PlacedItem(kind: "snowman", x: Double(centerX), y: 0, scale: scale)
        item.variant = "twoBall"
        item.details = SnowmanMetrics.appearance(isMale: Bool.random())
        if ledge.kind == "bottom" {
            item.anchor = "screenBottom"
            item.y = Double(ScreenGeometry.unionTopLeft.maxY
                            - SnowmanMetrics.TwoBall.feetOffset * h)
        } else {
            item.anchor = "windowTop"
            item.windowNumber = ledge.windowNumber
            item.restOffsetX = Double(bottom.offsetX)
            item.y = Double(ledge.rect.minY + origin.y
                            - SnowmanMetrics.TwoBall.feetOffset * h)
        }
        decorations.add(item)
        SnowWorld.shared.splashAtLanding(x: centerX,
                                         y: ledge.rect.minY + origin.y,
                                         windowNumber: ledge.windowNumber)
        SnowOverlay.shared.repaintPiles([ledgeID])
    }

    /// Completes a two-ball snowman into a standard snowman at a random
    /// standard scale, keeping the parts it was assembled with.
    private func upgradeTwoBallSnowman(_ item: PlacedItem) {
        var updated = item
        updated.variant = nil
        updated.scale = Double.random(in: 0.75...1.25)
        let h = SnowmanMetrics.height(scale: updated.scale)
        let center = SnowmanState.shared.center(for: item)
        let feet = center.y + SnowmanMetrics.TwoBall.feetOffset
            * SnowmanMetrics.height(scale: item.scale)
        updated.y = Double(feet - SnowmanMetrics.feetOffset * h)
        if let number = updated.windowNumber, let ledge = SnowWorld.shared.ledge(forWindow: number) {
            SnowWorld.shared.splashAtLanding(x: center.x,
                                             y: ledge.rect.minY + ScreenGeometry.unionTopLeft.minY,
                                             windowNumber: number)
        }
        decorations.update(updated)
    }

    /// Turns the pointer into a little snowball while it is over window snow or
    /// an existing snowball.
    private func updateSnowballHover() {
        if rollingBallID != nil {
            showSnowCursor(true)
            return
        }
        let mouse = Self.mouseTopLeft()
        let overMenuBar = mouse.y < ScreenGeometry.usableTopY(forTopLeft: mouse)
        let hovering = !overMenuBar
            && !Self.pointIsOverOwnWindow(mouse)
            && !isOverSnowman(mouse)
            && (ball(at: mouse) != nil || snowEdge(at: mouse) != nil)
        showSnowCursor(hovering)
    }

    private func showSnowCursor(_ on: Bool) {
        if on {
            // Re-assert every time: the window under the pointer keeps resetting
            // its own cursor on mouse movement.
            snowballCursor().set()
            snowCursorShown = true
        } else if snowCursorShown {
            snowCursorShown = false
            NSCursor.arrow.set()
        }
    }

    private func snowballCursor() -> NSCursor {
        if let cursor = snowballCursorCache { return cursor }
        let size: CGFloat = 22
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            Art.image("snowman-ball-1")?.draw(in: rect)
            return true
        }
        let cursor = NSCursor(image: image, hotSpot: NSPoint(x: size / 2, y: size / 2))
        snowballCursorCache = cursor
        return cursor
    }

    static func mouseTopLeft() -> CGPoint {
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: mouse.x - ScreenGeometry.union.minX,
                       y: ScreenGeometry.union.maxY - mouse.y)
    }

    /// True when the point falls on one of our own visible windows (settings,
    /// placement overlay…). Overlay panels are excluded because they cover the
    /// whole screen or a tracked window.
    private static func pointIsOverOwnWindow(_ topLeft: CGPoint) -> Bool {
        let appKit = ScreenGeometry.appKitPoint(forTopLeft: topLeft)
        return NSApp.windows.contains { window in
            guard window.isVisible,
                  !(window is ScenePanel),
                  !(window is WindowPilePanel),
                  !(window is SnowmanHitPanel),
                  !(window is PlacementPanel) else { return false }
            return window.frame.contains(appKit)
        }
    }

    private init() {}

    // MARK: Lifecycle

    func install() {
        SnowOverlay.shared.install()
        SnowOverlay.shared.updateLevels()
        startFrameTimer()
        installEventMonitors()
        // Snow starts on every launch; the menu toggle still turns it off for
        // the current session.
        setSnowing(true, persist: false)
    }

    private func startFrameTimer() {
        guard frameTimer == nil else { return }
        frameTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.frame()
        }
        if let timer = frameTimer { RunLoop.main.add(timer, forMode: .common) }
    }

    private func installEventMonitors() {
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard let self = self else { return }

            // Rolling a snowball along window snow takes precedence over
            // dragging the window behind it.
            if self.handleSnowballEvent(event) { return }

            // Follow the window that was pressed, using its real frame. A drag
            // override is applied only after the window itself has moved, so
            // clicking on snow, on our own windows or on the menu bar can never
            // drag a pile away from its window.
            switch event.type {
            case .leftMouseDown:
                let point = Self.mouseTopLeft()
                self.dragWindowNumber = nil
                self.dragStartFrame = nil
                self.dragStartMouse = nil
                self.dragConfirmed = false
                self.lastResizeTime = -10
                self.shakeFlips = 0
                self.lastDragDX = 0
                self.pressInTitleBar = false
                let overMenuBar = point.y < ScreenGeometry.usableTopY(forTopLeft: point)
                if !overMenuBar, !Self.pointIsOverOwnWindow(point),
                   let window = WindowTracker.shared.window(at: point) {
                    self.dragWindowNumber = window.id
                    self.dragStartFrame = window.frame
                    self.dragStartMouse = point
                    // A press near the window's top edge grabs its title bar /
                    // drag handle, which is the only place a window can be
                    // dragged from. Presses deeper inside select text or pan a
                    // canvas, and must never shed snow.
                    self.pressInTitleBar = point.y - window.frame.minY <= 64
                }
                // Clicking raises the window above its snow/lights panel, which
                // would make the snow/window seam blink for a frame.
                SnowOverlay.shared.noteWindowInteraction(clicked: self.dragWindowNumber)
                self.lastDragActivity = Date()
            case .leftMouseDragged:
                self.lastDragActivity = Date()
                guard let number = self.dragWindowNumber,
                      let startFrame = self.dragStartFrame,
                      let startMouse = self.dragStartMouse else { break }
                guard let live = WindowTracker.shared.window(number: number) else { break }
                let mouse = Self.mouseTopLeft()
                let dx = mouse.x - startMouse.x
                let dy = mouse.y - startMouse.y
                if !self.dragConfirmed {
                    let moved = abs(live.frame.minX - startFrame.minX) > 1.5
                        || abs(live.frame.minY - startFrame.minY) > 1.5
                    // Wait until the window itself really moves, so dragging
                    // inside a window (text selection…) never moves the snow.
                    guard moved, abs(dx) + abs(dy) > 1.5 else { break }
                    self.dragConfirmed = true
                }
                // The pointer prediction is applied immediately, without
                // waiting for the window server's next frame. If the server
                // frame has moved much further (window snapping) or the window
                // was resized, re-anchor to the real frame instead of drifting.
                var frame = CGRect(x: startFrame.minX + dx,
                                   y: startFrame.minY + dy,
                                   width: startFrame.width,
                                   height: startFrame.height)
                let errorX = live.frame.minX - frame.minX
                let errorY = live.frame.minY - frame.minY
                // While a window is being resized its size changes on almost
                // every event. The pointer prediction assumes a plain move and
                // would shift the far edge along with the pointer in between,
                // so the real frame is used until the size has settled.
                if live.frame.size != startFrame.size { self.lastResizeTime = event.timestamp }
                let resizing = event.timestamp - self.lastResizeTime < 0.3
                if resizing || abs(errorX) > 24 || abs(errorY) > 24 {
                    self.dragStartFrame = live.frame
                    self.dragStartMouse = mouse
                    frame = live.frame
                }
                SnowWorld.shared.setDragOverride(windowNumber: number, frame: frame)
                SnowOverlay.shared.movePanelForWindow(number)
            case .leftMouseUp:
                self.dragWindowNumber = nil
                self.dragStartFrame = nil
                self.dragStartMouse = nil
                self.dragConfirmed = false
                self.pressInTitleBar = false
                SnowOverlay.shared.noteWindowInteraction()
                SnowWorld.shared.clearDragOverride()
                // One authoritative resync after the drag settles.
                SnowWorld.shared.refreshLedges(settings: self.settings)
                SnowOverlay.shared.syncWindowPiles()
                self.lastDragActivity = Date()
            default:
                break
            }

            // Shaking is judged from the pointer's own speed, which is always
            // available. It is only armed when the press grabbed a window's
            // title bar, so dragging inside a window never sheds snow.
            guard self.settings.shakeWindows,
                  event.type == .leftMouseDragged,
                  self.pressInTitleBar,
                  let windowNumber = self.dragWindowNumber else { return }

            let dx = event.deltaX
            let now = event.timestamp
            let dt = max(0.001, now - self.lastDragTime)
            self.lastDragTime = now

            // A pause separates gestures: do not carry earlier flips over.
            if dt > 0.5 {
                self.shakeFlips = 0
                self.lastDragDX = 0
            }

            // The "required force" slider scales how hard the user must shake.
            let ease = CGFloat(self.settings.shakeThreshold)
            let minStep: CGFloat = 14 - ease * 8
            let fastStep: CGFloat = 90 - ease * 45
            let fastSpeed: CGFloat = 5200 - ease * 2800
            let flipsNeeded = ease > 0.7 ? 2 : (ease > 0.3 ? 3 : 4)
            let speed = abs(dx) / dt

            // One fast flick is enough on its own; a gentle drag never sheds
            // snow no matter how far it travels.
            if abs(dx) >= fastStep || speed >= fastSpeed {
                self.triggerShake(windowNumber: windowNumber, dx: dx, speed: speed)
                return
            }
            guard abs(dx) >= minStep else { return }

            if self.lastDragDX != 0, (dx > 0) != (self.lastDragDX > 0) {
                self.shakeFlips += 1
            }
            self.lastDragDX = dx

            if self.shakeFlips >= flipsNeeded {
                self.triggerShake(windowNumber: windowNumber, dx: dx, speed: speed)
            }
        }
        if let globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseDown, .leftMouseUp], handler: handler) {
            monitors.append(globalMonitor)
        }
        if let localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseDown, .leftMouseUp], handler: { [weak self] event in
            // A press that grabs a snowball belongs to the ball alone: swallow
            // it so the snowman's hit panel underneath does not start dragging
            // the figure at the same time.
            if let self = self, self.handleSnowballEvent(event) { return nil }
            handler(event)
            return event
        }) {
            monitors.append(localMonitor)
        }

        // Re-assert the snowball cursor on pointer movement: whichever window
        // sits under the pointer keeps setting its own cursor as well.
        let cursorHandler: (NSEvent) -> Void = { [weak self] _ in
            self?.updateSnowballHover()
        }
        if let moved = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged],
                                                         handler: cursorHandler) {
            monitors.append(moved)
        }
        if let localMoved = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged],
                                                             handler: { event in
            cursorHandler(event)
            return event
        }) {
            monitors.append(localMoved)
        }
    }

    /// Flings snow and icicles off the dragged window. The window number comes
    /// from the drag that was confirmed to move the window, so only the window
    /// the user is actually moving can shed anything.
    private func triggerShake(windowNumber: UInt32, dx: CGFloat, speed: CGFloat) {
        shakeFlips = 0
        lastDragDX = 0
        let force = min(1, max(abs(dx) / 140, speed / 6500))
        SnowWorld.shared.shake(windowNumber: windowNumber,
                               direction: dx >= 0 ? 1 : -1,
                               speed: speed,
                               force: force,
                               iciclesEnabled: settings.icicles)
        // Panels are not re-synced while a drag is in progress, so refresh the
        // dragged window's panel right away to show the snow leaving it.
        SnowOverlay.shared.refreshPanel(windowNumber)
    }

    // MARK: Snowman interaction

    /// Called by the snowman's hit panel when the mouse goes down on it.
    func beginSnowmanDrag(_ item: PlacedItem, at point: CGPoint) {
        snowmanDragID = item.id
        // Clicking a snowman brings the window it stands on to the front.
        if item.anchor == "windowTop", let number = item.windowNumber {
            WindowTracker.shared.raise(windowNumber: number)
        }
        SnowmanState.shared.beginDrag(item, at: point)
        shakeFlips = 0
        lastDragDX = 0
        lastDragTime = 0
        lastDragActivity = Date()
    }

    /// Moves the held snowman and turns a good shake into snow thrown off its
    /// arms. Uses the same gesture thresholds as shaking a window.
    func dragSnowman(_ id: UUID, to point: CGPoint, event: NSEvent) {
        guard snowmanDragID == id else { return }
        lastDragActivity = Date()
        SnowmanState.shared.drag(id, to: point)

        let dx = event.deltaX
        let now = event.timestamp
        let dt = max(0.001, now - lastDragTime)
        lastDragTime = now

        if dt > 0.5 {
            shakeFlips = 0
            lastDragDX = 0
        }

        let ease = CGFloat(settings.shakeThreshold)
        let minStep: CGFloat = 14 - ease * 8
        let fastStep: CGFloat = 90 - ease * 45
        let fastSpeed: CGFloat = 5200 - ease * 2800
        let flipsNeeded = ease > 0.7 ? 2 : (ease > 0.3 ? 3 : 4)
        let speed = abs(dx) / dt
        let force = min(1, max(abs(dx) / 140, speed / 6500))

        if abs(dx) >= fastStep || speed >= fastSpeed {
            shakeFlips = 0
            lastDragDX = 0
            SnowmanState.shared.shake(id, direction: dx >= 0 ? 1 : -1, force: force)
            return
        }
        guard abs(dx) >= minStep else { return }

        if lastDragDX != 0, (dx > 0) != (lastDragDX > 0) {
            shakeFlips += 1
        }
        lastDragDX = dx
        if shakeFlips >= flipsNeeded {
            shakeFlips = 0
            lastDragDX = 0
            SnowmanState.shared.shake(id, direction: dx >= 0 ? 1 : -1, force: force)
        }
    }

    /// Releases a held snowman; it then falls onto the nearest window edge
    /// below it, or the bottom of the screen.
    func endSnowmanDrag(_ id: UUID) {
        guard snowmanDragID == id else { return }
        snowmanDragID = nil
        placeLog("drop \(id.uuidString.prefix(8)) hover=\(id == hoverPlaceID)")
        SnowmanState.shared.endDrag(id)
        lastDragActivity = Date()
        if id == hoverPlaceID {
            // The click that places a hovering snowman also ends its hover.
            hoverPlaceID = nil
            removeHoverMonitor()
        }
    }

    // MARK: Hover placement

    /// Drops a new snowman at the pointer that follows the mouse without any
    /// button held. A click lets go of it exactly like releasing a drag.
    func startSnowmanPlacement() {
        NSApp.activate(ignoringOtherApps: true)
        let point = Self.mouseTopLeft()
        // A snowman that is still waiting to be dropped is simply re-attached
        // instead of spawning another one.
        if let id = hoverPlaceID {
            if let item = decorations.items.first(where: { $0.id == id }),
               SnowmanState.shared.isDragging(id) {
                placeLog("reuse \(id.uuidString.prefix(8)) scale=\(item.scale)")
                SnowmanState.shared.beginDrag(item, at: point)
                return
            }
            // This snowman was already put down; forget the stale handle
            // instead of deleting the placed snowman.
            placeLog("forget stale hover \(id.uuidString.prefix(8))")
            forgetHover()
        }
        let snowmanCount = decorations.items
            .filter { $0.kind == "snowman" && $0.variant != "twoBall" }.count
        guard snowmanCount < Self.maxSnowmen else {
            placeLog("limit reached \(snowmanCount)")
            NSSound.beep()
            return
        }
        let total = ScreenGeometry.union
        let appKitPoint = CGPoint(x: point.x, y: total.maxY - point.y)
        let index = ScreenGeometry.screenIndex(forScreenContaining: appKitPoint)
        var snowman = PlacedItem(kind: "snowman", x: point.x, y: point.y,
                                 screenIndex: index)
        // Every placement gets its own size within a quarter either side of
        // the standard snowman.
        snowman.scale = Double.random(in: 0.75...1.25)
        snowman.details = SnowmanMetrics.appearance(isMale: Bool.random())
        decorations.add(snowman)
        placeLog("create \(snowman.id.uuidString.prefix(8)) scale=\(snowman.scale) total=\(decorations.items.filter { $0.kind == "snowman" }.count)")
        SnowmanState.shared.beginDrag(snowman, at: point)
        hoverPlaceID = snowman.id
        hoverMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.cancelHoverPlacement()
            return nil
        }
    }

    // MARK: Tree placement and dragging

    func decoration(withID id: UUID) -> PlacedItem? {
        decorations.items.first { $0.id == id }
    }

    /// A tree follows the pointer until the next click sets it down on the
    /// window underneath, or on the bottom snow line.
    func startTreePlacement() {
        NSApp.activate(ignoringOtherApps: true)
        let point = Self.mouseTopLeft()
        if let id = hoverTreeID {
            if let item = decorations.items.first(where: { $0.id == id }),
               TreeState.shared.isDragging(id) {
                TreeState.shared.beginDrag(item, at: point)
                return
            }
            forgetTreeHover()
        }
        let total = ScreenGeometry.union
        let appKitPoint = CGPoint(x: point.x, y: total.maxY - point.y)
        let index = ScreenGeometry.screenIndex(forScreenContaining: appKitPoint)
        let tree = PlacedItem(kind: "tree", x: point.x, y: point.y, screenIndex: index)
        decorations.add(tree)
        TreeState.shared.beginDrag(tree, at: point)
        hoverTreeID = tree.id
        treeHoverMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            self?.cancelTreeHover()
            return nil
        }
    }

    private func cancelTreeHover() {
        guard let id = hoverTreeID else { return }
        let dragging = TreeState.shared.isDragging(id)
        forgetTreeHover()
        guard dragging else { return }
        TreeState.shared.cancelDrag(id)
        decorations.remove(id)
        SnowOverlay.shared.refresh()
    }

    private func forgetTreeHover() {
        hoverTreeID = nil
        if let monitor = treeHoverMonitor {
            NSEvent.removeMonitor(monitor)
            treeHoverMonitor = nil
        }
    }

    func beginTreeDrag(_ item: PlacedItem, at point: CGPoint) {
        treeDragID = item.id
        TreeState.shared.beginDrag(item, at: point)
    }

    func dragTree(_ id: UUID, to point: CGPoint) {
        guard treeDragID == id else { return }
        TreeState.shared.drag(id, to: point)
    }

    func endTreeDrag(_ id: UUID) {
        guard treeDragID == id else { return }
        treeDragID = nil
        TreeState.shared.endDrag(id)
        if hoverTreeID == id {
            forgetTreeHover()
        }
        SnowOverlay.shared.refresh()
    }

    /// Drops the tree that was dragged straight out of the settings tile.
    /// The press never reached the tree's own hit panel, so the release is
    /// finished here instead.
    func dropHoverTree() {
        guard let id = hoverTreeID else { return }
        treeDragID = id
        endTreeDrag(id)
    }

    private func cancelHoverPlacement() {
        guard let id = hoverPlaceID else { return }
        let dragging = SnowmanState.shared.isDragging(id)
        placeLog("cancel \(id.uuidString.prefix(8)) dragging=\(dragging)")
        forgetHover()
        guard dragging else { return }
        SnowmanState.shared.cancelDrag(id)
        decorations.remove(id)
        SnowOverlay.shared.refresh()
    }

    private func forgetHover() {
        hoverPlaceID = nil
        removeHoverMonitor()
    }

    private func placeLog(_ text: String) {
        let line = "\(Date().timeIntervalSince1970) \(text)\n"
        let path = "/tmp/lovers_place.log"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(line.data(using: .utf8) ?? Data())
            handle.closeFile()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    private func removeHoverMonitor() {
        if let monitor = hoverMonitor {
            NSEvent.removeMonitor(monitor)
            hoverMonitor = nil
        }
    }

    private func frame() {
        let now = Date()
        let dt = min(0.1, max(0, now.timeIntervalSince(lastFrame)))
        lastFrame = now

        // Safety net: if a drag ended without a mouseUp being observed, drop
        // the override so the panels fall back to CGWindowList.
        if SnowWorld.shared.hasDragOverride,
           (NSEvent.pressedMouseButtons & 1) == 0 || now.timeIntervalSince(lastDragActivity) > 5 {
            SnowWorld.shared.clearDragOverride()
        }
        // Safety net for a snowman drag whose mouseUp never arrived.
        if let id = snowmanDragID,
           (NSEvent.pressedMouseButtons & 1) == 0 || now.timeIntervalSince(lastDragActivity) > 5 {
            // Go through the normal release path so a pending placement is
            // finalized instead of being left behind as a stale hover id.
            endSnowmanDrag(id)
        }
        // Safety net for a tree drag whose mouseUp never arrived.
        if let id = treeDragID, (NSEvent.pressedMouseButtons & 1) == 0 {
            endTreeDrag(id)
        }

        // Sample window frames every frame so piles and icicles stay glued to
        // their windows. While a window is being dragged this is skipped: the
        // drag event already moves that panel directly, and enumerating the
        // whole window list here would block the main thread and make the
        // snow lag behind the cursor.
        if !SnowWorld.shared.hasDragOverride {
            SnowWorld.shared.refreshLedges(settings: settings)
            SnowOverlay.shared.syncWindowPiles()
        }

        // `spawning: false` lets flakes and falling snow already in the air
        // finish their fall without creating any new ones. Accumulated snow
        // is left in place and only thaws gradually.
        SnowWorld.shared.tick(dt: dt, settings: settings, spawning: isSnowing)
        SnowWorld.shared.melt(dt: dt, spawning: isSnowing)
        SnowWorld.shared.updateIcicles(dt: dt, settings: settings, spawning: isSnowing)
        // Snowmen rest on window top edges: resolve their live position and
        // advance any falling or arm-snow state. A hovering snowman keeps
        // following the pointer until a click drops it.
        if let id = hoverPlaceID, SnowmanState.shared.isDragging(id) {
            SnowmanState.shared.drag(id, to: Self.mouseTopLeft())
        }
        SnowmanState.shared.update(dt: dt, settings: settings, spawning: isSnowing)
        if let id = hoverTreeID, TreeState.shared.isDragging(id) {
            TreeState.shared.drag(id, to: Self.mouseTopLeft())
        }
        TreeState.shared.update(dt: dt)
        updateSnowballHover()
        updateSnowballs(dt: dt)
        // The plow truck clears the bottom drift once it has grown to full height.
        PlowTruck.shared.update(dt: dt, settings: settings)
        // Snow shed by a resize or landing from above changes piles outside
        // the per-frame sync, which is paused for the whole length of a drag.
        let touched = SnowWorld.shared.takeTouchedLedges()
        if !touched.isEmpty { SnowOverlay.shared.repaintPiles(touched) }
        SnowOverlay.shared.syncFallLayers()
        SnowOverlay.shared.refresh()
    }

    // MARK: Snow state

    func setSnowing(_ value: Bool, persist: Bool = true) {
        isSnowing = value
        if persist { settings.snowing = value }
        if value {
            beginActivity()
            SnowWorld.shared.resetFlakes(settings: settings)
            frameTimer?.invalidate()
            frameTimer = nil
            startFrameTimer()
        } else {
            endActivity()
        }
    }

    /// App Nap throttles background timers when nobody is interacting with this
    /// app, which is exactly what happens while another window is dragged. The
    /// activity keeps the 30 fps loop and drag tracking running at full speed so
    /// the window snow and icicles stay welded to the window.
    private func beginActivity() {
        guard activityToken == nil else { return }
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: .userInitiated,
            reason: "Keep window snow tracking smooth")
    }

    private func endActivity() {
        if let token = activityToken {
            ProcessInfo.processInfo.endActivity(token)
            activityToken = nil
        }
    }

    func toggleSnow() { setSnowing(!isSnowing) }

    func clearSnow() {
        SnowWorld.shared.clear()
        SnowOverlay.shared.refresh()
    }

    /// Permanently removes every placed decoration (including ones currently
    /// put away). Saved looks are kept so they can still be reapplied.
    func clearDecorations() {
        decorations.clearAll()
        SnowOverlay.shared.refresh()
    }

    /// Asks for confirmation, then restores every setting to its default.
    func resetSettings() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "恢复默认配置？"
        alert.informativeText = "所有设置项将恢复为默认值。已摆放的装饰和积雪不会被清除。"
        alert.addButton(withTitle: "恢复")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        settings.resetToDefaults()
        SnowOverlay.shared.refresh()
    }

    /// Base URL of the release API. Point this at the production host when the
    /// official site ships.
    static let updateAPIBase = "https://table.parrots.top"

    private var updatePanel: NSPanel?
    private var updatePanelDelegate: UpdatePromptWindowDelegate?
    private var updateClosedByDownload = false

    /// Result of `/api/v1/version/check`, decoded from the API's snake_case.
    private struct UpdateCheck: Decodable {
        let currentVersion: String
        let latestVersion: String
        let hasUpdate: Bool
        let forceUpdate: Bool
        let updateTitle: String
        let updateContent: String
        let downloadWebURL: String
        let downloadAppURL: String
        let appStoreURL: String

        enum CodingKeys: String, CodingKey {
            case currentVersion = "current_version"
            case latestVersion = "latest_version"
            case hasUpdate = "has_update"
            case forceUpdate = "force_update"
            case updateTitle = "update_title"
            case updateContent = "update_content"
            case downloadWebURL = "download_web_url"
            case downloadAppURL = "download_app_url"
            case appStoreURL = "app_store_url"
        }
    }

    /// Asks the local release service whether a newer build exists. A silent
    /// check (the one run at launch) stays quiet unless an update is found.
    func checkForUpdates(silent: Bool = false) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let base = Self.updateAPIBase
        let query = "/api/v1/version/check?platform=mac&current_version=\(version)"
        guard let url = URL(string: base + query) else { return }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8

        URLSession.shared.dataTask(with: request) { data, _, error in
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if let data = data,
                   let check = try? JSONDecoder().decode(UpdateCheck.self, from: data) {
                    self.presentUpdate(check, silent: silent)
                } else if !silent {
                    NSApp.activate(ignoringOtherApps: true)
                    let alert = NSAlert()
                    alert.messageText = "无法检查更新"
                    alert.informativeText = error == nil
                        ? "更新服务返回了无法识别的数据，请稍后再试。"
                        : "请确认更新服务已启动（\(base)），或稍后再试。"
                    alert.addButton(withTitle: "好")
                    alert.runModal()
                }
            }
        }.resume()
    }

    private func presentUpdate(_ check: UpdateCheck, silent: Bool) {
        guard check.hasUpdate || !silent else { return }
        if silent && isSuppressedForSilentCheck(check) { return }

        guard check.hasUpdate else {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "已是最新版本"
            alert.informativeText = "当前版本 \(check.currentVersion)。"
            alert.addButton(withTitle: "好")
            alert.runModal()
            return
        }
        showUpdatePrompt(check)
    }

    /// A skipped version or "don't remind me today" silences the launch check,
    /// but never a forced update.
    private func isSuppressedForSilentCheck(_ check: UpdateCheck) -> Bool {
        guard !check.forceUpdate else { return false }
        if Defaults.value("update.skippedVersion", "") == check.latestVersion { return true }
        return Defaults.value("update.mutedDate", "") == Self.dayString()
    }

    private static func dayString(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private func showUpdatePrompt(_ check: UpdateCheck) {
        updatePanel?.close()
        updateClosedByDownload = false

        let downloadString = [check.downloadAppURL, check.downloadWebURL, check.appStoreURL]
            .first { !$0.isEmpty }
        let downloadURL = downloadString.flatMap(URL.init(string:))
        let lines = check.updateContent
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let model = UpdatePromptModel(
            title: check.updateTitle.isEmpty ? "发现新版本" : check.updateTitle,
            currentVersion: check.currentVersion,
            latestVersion: check.latestVersion,
            lines: lines,
            force: check.forceUpdate
        )

        let view = UpdatePromptView(
            model: model,
            download: { [weak self] in
                guard let self = self else { return }
                if let url = downloadURL { NSWorkspace.shared.open(url) }
                if check.forceUpdate {
                    // Forced updates cannot be skipped: leave the app once the
                    // download has been handed to the browser.
                    self.updateClosedByDownload = true
                    NSApp.terminate(nil)
                } else {
                    self.updatePanel?.close()
                }
            },
            skip: { [weak self] in
                Defaults.set(check.latestVersion, "update.skippedVersion")
                self?.updatePanel?.close()
            },
            mute: { [weak self] in
                Defaults.set(Self.dayString(), "update.mutedDate")
                self?.updatePanel?.close()
            },
            cancelAndQuit: {
                NSApp.terminate(nil)
            }
        )

        let hosting = NSHostingView(rootView: view)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.titled, .closable],
                            backing: .buffered, defer: false)
        panel.title = "应用更新"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = NSColor.windowBackgroundColor
        panel.contentView = hosting
        panel.level = .floating
        panel.center()

        let delegate = UpdatePromptWindowDelegate()
        delegate.onClose = { [weak self] in
            guard let self = self else { return }
            self.updatePanel = nil
            if check.forceUpdate && !self.updateClosedByDownload {
                NSApp.terminate(nil)
            }
        }
        panel.delegate = delegate
        updatePanelDelegate = delegate
        updatePanel = panel

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    // MARK: Placement

    func place(kind: String, anchor: String = "desktop") {
        let total = ScreenGeometry.union
        SnowOverlay.shared.placementPanel.show(hint: placementHint(kind: kind, anchor: anchor)) { [weak self] topLeft in
            guard let self = self else { return }
            let appKitPoint = CGPoint(x: topLeft.x, y: total.maxY - topLeft.y)
            let index = ScreenGeometry.screenIndex(forScreenContaining: appKitPoint)
            // A snowman always stands on a window's top edge, or on the very
            // bottom of the screen when the click lands on the desktop.
            if kind == "snowman" {
                var snowman = PlacedItem(kind: "snowman", x: topLeft.x, y: topLeft.y,
                                         screenIndex: index)
                snowman.scale = Double.random(in: 0.75...1.25)
                snowman.details = SnowmanMetrics.appearance(isMale: Bool.random())
                SnowmanState.shared.attach(item: &snowman, near: topLeft)
                self.decorations.add(snowman)
                self.decorations.pendingKind = nil
                SnowOverlay.shared.refresh()
                return
            }
            var resolvedAnchor = anchor
            var point = topLeft
            var windowNumber: UInt32?
            // Lights in window modes are pinned to the clicked window so they
            // ride along with it as it is moved. Clicking empty desktop falls
            // back to a free-floating string at that spot.
            if kind == "lights", anchor != "free" {
                if let window = WindowTracker.shared.window(at: topLeft) {
                    windowNumber = window.id
                    point = CGPoint(x: window.frame.minX, y: window.frame.minY)
                } else {
                    resolvedAnchor = "free"
                }
            }
            var item = PlacedItem(kind: kind, x: point.x, y: point.y, screenIndex: index, anchor: resolvedAnchor)
            item.windowNumber = windowNumber
            if kind == "decoratedTree" {
                item.kind = "tree"
                item.details = (0..<8).compactMap { Ornament(rawValue: Ornament.allCases[$0 % Ornament.allCases.count].rawValue)?.imageName }
            }
            self.decorations.add(item)
            self.decorations.pendingKind = nil
            SnowOverlay.shared.refresh()
        }
    }

    /// Instruction shown while the user is choosing where to place something.
    private func placementHint(kind: String, anchor: String) -> String {
        if kind == "snowman" {
            return "点击窗口，雪人站在窗口上边框；点击桌面则站在屏幕最底部。按 Esc 取消。"
        }
        guard kind == "lights" else { return "点击屏幕任意位置放置，右键或 Esc 取消。" }
        switch anchor {
        case "around": return "点击任意窗口，彩灯会环绕整个窗口。右键或 Esc 取消。"
        case "free": return "点击屏幕任意位置挂起彩灯。右键或 Esc 取消。"
        default: return "点击任意窗口，彩灯会沿窗口顶部挂起。右键或 Esc 取消。"
        }
    }

    func placeLights() {
        place(kind: "lights", anchor: settings.lightMode.rawValue)
    }

    func addDetail(_ imageName: String, toKind kind: String) {
        guard let index = decorations.items.lastIndex(where: { $0.kind == kind }) else {
            place(kind: kind == "tree" ? "tree" : "snowman")
            return
        }
        decorations.items[index].details.append(imageName)
        SnowOverlay.shared.refresh()
    }

    // MARK: Snowman parts

    /// Details replacement rules: hats share one slot, scarf and bow tie share
    /// the neck slot, and the arm-side accessories are unique per snowman.
    private static let hatDetails: Set<String> = [
        "snowman-tophat", "snowman-santa-hat", "snowman-beanie",
        "snowman-bucket", "snowman-earmuffs"
    ]
    private static let neckDetails: Set<String> = ["snowman-scarf", "snowman-bowtie"]
    private static let singleDetails: Set<String> = ["snowman-mitten", "snowman-pipe"]

    /// Starts the "click a snowman to put this on" mode. The part image follows
    /// the pointer until it is dropped on a snowman or Esc cancels.
    func startPartPlacement(_ part: SnowmanPart) {
        NSApp.activate(ignoringOtherApps: true)
        SnowOverlay.shared.partPanel.show(
            image: Art.image(part.imageName),
            previewHeight: part.previewHeight,
            hint: "点击雪人应用「\(part.title)」，右键或 Esc 取消。"
        ) { [weak self] point in
            self?.applyPart(part, at: point) ?? false
        }
    }

    /// A drag started on a part tile: the image follows the pointer and is
    /// applied when the mouse is released over a snowman.
    func beginPartDrag(_ part: SnowmanPart) {
        draggingPart = part
        let hint = "松开鼠标把「\(part.title)」放到雪人身上。"
        SnowOverlay.shared.partPanel.show(
            image: Art.image(part.imageName),
            previewHeight: part.previewHeight,
            hint: hint,
            key: false
        ) { _ in false }
        SnowOverlay.shared.partPanel.updateGhost(Self.mouseTopLeft())
    }

    func updatePartDrag() {
        guard draggingPart != nil else { return }
        SnowOverlay.shared.partPanel.updateGhost(Self.mouseTopLeft())
    }

    func endPartDrag() {
        guard let part = draggingPart else { return }
        draggingPart = nil
        let point = Self.mouseTopLeft()
        SnowOverlay.shared.partPanel.finish()
        _ = applyPart(part, at: point)
    }

    /// Applies a part to the snowman under `point`. Returns false when nothing
    /// was hit, so the overlay can stay open for another try.
    @discardableResult
    func applyPart(_ part: SnowmanPart, at point: CGPoint) -> Bool {
        let origin = ScreenGeometry.unionTopLeft.origin
        let click = CGPoint(x: point.x + origin.x, y: point.y + origin.y)
        guard let index = decorations.items.lastIndex(where: { item in
            guard item.kind == "snowman" else { return false }
            let h = SnowmanMetrics.height(scale: item.scale)
            return SnowmanMetrics.hitRect(center: SnowmanState.shared.center(for: item),
                                          height: h).contains(click)
        }) else { return false }

        var item = decorations.items[index]
        let name = part.imageName
        let centerX = SnowmanState.shared.center(for: item).x
        let side = click.x < centerX ? "left" : "right"

        if Self.hatDetails.contains(name) {
            item.details.removeAll { Self.hatDetails.contains($0) }
        } else if Self.neckDetails.contains(name) {
            item.details.removeAll { Self.neckDetails.contains($0) }
        } else if Self.singleDetails.contains(name) {
            item.details.removeAll { $0 == name }
        } else if name == "snowman-pinecone" || name == "snowman-broom" {
            item.details.removeAll { $0 == name }
            item.partSides = (item.partSides ?? [:]).merging([name: side]) { _, new in new }
        }

        if !item.details.contains(name) {
            item.details.append(name)
        }
        decorations.items[index] = item
        placeLog("part \(name) side=\(side) on \(item.id.uuidString.prefix(8))")
        SnowOverlay.shared.refresh()
        return true
    }

    // MARK: Tree ornaments

    /// Starts the "click a tree to hang this" mode. The ornament follows the
    /// pointer and is only accepted on the visible part of a tree.
    func startOrnamentPlacement(_ ornament: Ornament) {
        NSApp.activate(ignoringOtherApps: true)
        SnowOverlay.shared.partPanel.show(
            image: Art.image(ornament.imageName),
            previewHeight: 32,
            hint: "点击圣诞树挂上「\(ornament.title)」，只能挂在树身上。右键或 Esc 取消。"
        ) { [weak self] point in
            self?.applyOrnament(ornament.imageName, at: point) ?? false
        }
    }

    func beginOrnamentDrag(_ ornament: Ornament) {
        draggingOrnament = (ornament.imageName, ornament.title)
        SnowOverlay.shared.partPanel.show(
            image: Art.image(ornament.imageName),
            previewHeight: 32,
            hint: "松开鼠标把「\(ornament.title)」挂到圣诞树上。",
            key: false
        ) { _ in false }
        SnowOverlay.shared.partPanel.updateGhost(Self.mouseTopLeft())
    }

    func updateOrnamentDrag() {
        guard draggingOrnament != nil else { return }
        SnowOverlay.shared.partPanel.updateGhost(Self.mouseTopLeft())
    }

    func endOrnamentDrag() {
        guard let ornament = draggingOrnament else { return }
        draggingOrnament = nil
        let point = Self.mouseTopLeft()
        SnowOverlay.shared.partPanel.finish()
        _ = applyOrnament(ornament.image, at: point)
    }

    /// Hangs an ornament at a point on a tree. Returns false when the point is
    /// not on any tree's visible artwork.
    @discardableResult
    func applyOrnament(_ imageName: String, at point: CGPoint) -> Bool {
        let origin = ScreenGeometry.unionTopLeft.origin
        let click = CGPoint(x: point.x + origin.x, y: point.y + origin.y)
        for index in decorations.items.indices.reversed() {
            let item = decorations.items[index]
            guard item.kind == "tree" else { continue }
            guard !TreeState.shared.isMoving(item.id) else { continue }
            let scale = TreeState.shared.scale(for: item)
            let h = TreeState.height(scale: scale)
            let w = TreeState.width(scale: scale)
            let center = TreeState.shared.center(for: item)
            guard TreeState.containsVisible(click, center: center, height: h) else { continue }
            var updated = item
            var spots = updated.spots ?? []
            spots.append(DetailSpot(image: imageName,
                                    dx: Double((click.x - center.x) / w),
                                    dy: Double((click.y - center.y) / h),
                                    size: 20.0 / 180.0))
            updated.spots = spots
            decorations.items[index] = updated
            placeLog("ornament \(imageName) on \(item.id.uuidString.prefix(8))")
            SnowOverlay.shared.refresh()
            return true
        }
        return false
    }

    func takeDown(_ id: UUID) { decorations.remove(id) }

    // MARK: Wallpaper and login

    func setWallpaper(_ wallpaper: Wallpaper) {
        settings.wallpaperEnabled = false
        settings.hasManualWallpaperChoice = true
        applyWallpaper(wallpaper)
    }

    func applyWallpaperOnLaunchIfNeeded() {
        guard settings.wallpaperEnabled, !settings.hasManualWallpaperChoice,
              let wallpaper = Wallpaper.snowyScenes.randomElement() else { return }
        applyWallpaper(wallpaper)
    }

    private func applyWallpaper(_ wallpaper: Wallpaper) {
        // Record the choice first so the tile shows its selected state even if
        // macOS refuses to change the desktop image (e.g. no permission).
        settings.lastWallpaper = wallpaper.base
        guard let url = Art.resourceURL("wallpaper-" + wallpaper.base + ".jpg") else {
            print("找不到壁纸文件：wallpaper-\(wallpaper.base).jpg")
            return
        }
        for screen in NSScreen.screens {
            do {
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
            } catch {
                print("无法设置桌面壁纸：\(error.localizedDescription)")
            }
        }
    }

    func setLoginItem(_ enabled: Bool) {
        guard #available(macOS 13.0, *) else { return }
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            print("Login item error: \(error.localizedDescription)")
        }
    }

    // MARK: Menu

    func buildMenu() -> NSMenu {
        let menu = NSMenu()

        let snowItem = NSMenuItem(title: isSnowing ? "停止下雪" : "开始下雪",
                                  action: #selector(AppDelegate.toggleSnow), keyEquivalent: "s")
        snowItem.keyEquivalentModifierMask = .command
        snowItem.target = AppDelegate.shared
        menu.addItem(snowItem)

        let clear = NSMenuItem(title: "清除积雪", action: #selector(AppDelegate.clearSnow), keyEquivalent: "")
        clear.target = AppDelegate.shared
        menu.addItem(clear)

        menu.addItem(NSMenuItem.separator())

        let putAway = NSMenuItem(title: decorations.putAwayItems.isEmpty ? "收起装饰" : "恢复装饰",
                                 action: #selector(AppDelegate.togglePutAway), keyEquivalent: "")
        putAway.target = AppDelegate.shared
        menu.addItem(putAway)

        let clearDecorations = NSMenuItem(title: "清除装饰", action: #selector(AppDelegate.clearDecorations), keyEquivalent: "")
        clearDecorations.target = AppDelegate.shared
        menu.addItem(clearDecorations)

        menu.addItem(NSMenuItem.separator())

        let placeSnowman = NSMenuItem(title: "摆放雪人",
                                      action: #selector(AppDelegate.placeSnowman),
                                      keyEquivalent: "")
        placeSnowman.target = AppDelegate.shared
        menu.addItem(placeSnowman)

        let placeLights = NSMenuItem(title: "圣诞彩灯",
                                     action: #selector(AppDelegate.placeLights),
                                     keyEquivalent: "")
        placeLights.target = AppDelegate.shared
        menu.addItem(placeLights)

        let placeTree = NSMenuItem(title: "圣诞树",
                                   action: #selector(AppDelegate.placeTree),
                                   keyEquivalent: "")
        placeTree.target = AppDelegate.shared
        menu.addItem(placeTree)

        menu.addItem(NSMenuItem.separator())

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(AppDelegate.openSettings), keyEquivalent: ",")
        settingsItem.keyEquivalentModifierMask = .command
        settingsItem.target = AppDelegate.shared
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem.separator())

        let quit = NSMenuItem(title: "退出「圣诞桌面」", action: #selector(AppDelegate.quit), keyEquivalent: "q")
        quit.keyEquivalentModifierMask = .command
        quit.target = AppDelegate.shared
        menu.addItem(quit)
        return menu
    }
}

// MARK: - Update prompt

private struct UpdatePromptModel {
    let title: String
    let currentVersion: String
    let latestVersion: String
    let lines: [String]
    let force: Bool
}

/// A compact update card: version transition on top, release notes in the
/// middle, and a single prominent action with quiet secondary choices below.
private struct UpdatePromptView: View {
    let model: UpdatePromptModel
    let download: () -> Void
    let skip: () -> Void
    let mute: () -> Void
    let cancelAndQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "snowflake")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 46, height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.14, green: 0.29, blue: 0.43),
                                        Color(red: 0.05, green: 0.14, blue: 0.23)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )

                VStack(alignment: .leading, spacing: 5) {
                    Text(model.title)
                        .font(.system(size: 15, weight: .semibold))
                    HStack(spacing: 5) {
                        Text("v\(model.currentVersion)")
                        Text("→")
                        Text("v\(model.latestVersion)")
                            .fontWeight(.semibold)
                            .foregroundColor(.primary)
                    }
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 18)

            if !model.lines.isEmpty {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(Array(model.lines.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .top, spacing: 9) {
                                Circle()
                                    .fill(Color.secondary.opacity(0.35))
                                    .frame(width: 4, height: 4)
                                    .padding(.top, 6)
                                Text(line)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(.primary.opacity(0.85))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 14)
                }
                .frame(maxHeight: 180)
            }

            Divider()

            if model.force {
                Text("此版本为强制更新，需更新后才能继续使用。")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                    .padding(.top, 14)

                HStack {
                    Button("取消并退出", action: cancelAndQuit)
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Spacer()
                    downloadButton
                }
                .padding(.top, 12)
            } else {
                HStack(spacing: 16) {
                    Button("跳过本版本", action: skip)
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                    Button("今日不再提醒", action: mute)
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                    Spacer(minLength: 12)
                    downloadButton
                }
                .padding(.top, 16)
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 22)
        .padding(.bottom, 22)
        .frame(width: 470)
        .background(Color(NSColor.windowBackgroundColor))
    }

    private var downloadButton: some View {
        Button(action: download) {
            Text("下载更新")
                .font(.system(size: 13, weight: .medium))
                .frame(minWidth: 92)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }
}

private final class UpdatePromptWindowDelegate: NSObject, NSWindowDelegate {
    var onClose: (() -> Void)?

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
