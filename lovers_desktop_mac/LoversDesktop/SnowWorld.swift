import Foundation
import AppKit

struct Flake {
    var x: CGFloat
    var y: CGFloat
    var radius: CGFloat
    var speed: CGFloat
    var phase: CGFloat
    var depth: CGFloat
    /// Lateral swing amplitude (points per second) and the rate its phase
    /// advances. Every flake draws its own values, so the shower looks
    /// irregular instead of moving in lockstep.
    var sway: CGFloat
    var swayRate: CGFloat
    /// Offset for the second, slower sine that makes the path wander.
    var driftPhase: CGFloat
}

struct Ledge: Identifiable {
    let id: String
    let rect: CGRect
    let kind: String
    /// CGWindowNumber of the source window, used to place the snow panel
    /// immediately above that window in the system z-order.
    var windowNumber: UInt32? = nil
}

/// A single hanging icicle with its own growth state.
struct IcicleState {
    var u: CGFloat
    var width: CGFloat
    var length: CGFloat
    var maxLength: CGFloat
    var nextDrop: TimeInterval
    /// Random 3–12 second hold at full length before the icicle snaps.
    var collapseDelay: TimeInterval? = nil
    /// Per-icicle phase so the crooked outline differs from its neighbours.
    var phase: CGFloat = 0
    /// Growth multiplier. Icicles under both ends of the window grow faster
    /// than the few in the middle.
    var vigor: CGFloat = 1
}

/// A short slide down the source window's side before a lump enters free
/// fall. `side` is -1 for the left edge and +1 for the right edge.
struct EdgeSlide {
    var side: CGFloat
    var elapsed: CGFloat
    var duration: CGFloat
    var startX: CGFloat
    var startY: CGFloat
    var outward: CGFloat
    var drop: CGFloat
}

/// Loose snow in free fall: either a lump shed by a window whose top edge
/// shrank away, or the spray such a lump kicks up where it lands.
struct SnowClump {
    var x: CGFloat
    var y: CGFloat
    var vx: CGFloat
    var vy: CGFloat
    /// Amount of snow carried, in pile-depth × points. Whatever lands is added
    /// to the target ledge in the same unit, so nothing is gained or lost.
    var volume: CGFloat
    /// A fresh lump bursts into spray on impact; spray simply settles.
    var splashes: Bool
    /// Window the lump fell from, which can not catch it again.
    var source: UInt32?
    /// Window whose place in the stack the lump shares: it is drawn in front
    /// of that window and behind every window above it. Without one it is
    /// drawn above everything.
    var layer: UInt32?
    var shape: CGFloat
    /// Edge snow slides down the window first; ordinary lumps omit this.
    var slide: EdgeSlide? = nil
}

/// A piece of an icicle snapped off by its own weight or flung from a
/// shaking window. `y` is the top of the piece; its tip is `length` below it.
struct IceShard {
    var x: CGFloat
    var y: CGFloat
    var vx: CGFloat
    var vy: CGFloat
    var length: CGFloat
    var width: CGFloat
    var phase: CGFloat
    var source: UInt32?
    var layer: UInt32?
    var rotation: CGFloat
    var spin: CGFloat
}

/// Local detail on top of a ledge's uniform pile depth. A single depth value
/// is enough until the window is resized or loose snow lands on it. From then
/// on the drift is anchored in "profile space" — a horizontal axis fixed to
/// the snow instead of the window's left edge — so resizing cuts snow off or
/// uncovers bare ledge rather than stretching the drift.
struct SnowField {
    /// Spacing of the samples, in points.
    static let cell: CGFloat = 4

    /// Width the drift's silhouette was generated for.
    let refSpan: CGFloat
    /// Profile-space position of the window's left edge.
    var offset: CGFloat = 0
    /// Shed snow too small for a lump of its own, carried into the next one.
    var carry: CGFloat = 0
    /// Profile-space position of the first sample.
    private var start: CGFloat = 0
    /// Pile depth at which each column was last bare: a column uncovered by
    /// growing the window only carries what has fallen since then.
    private var floors: [CGFloat] = []
    /// Loose snow that landed on each column, in pile-depth units.
    private var loose: [CGFloat] = []
    /// Columns temporarily outside every physical display. Their snow is kept
    /// in place but does not grow, settle, melt or receive new deposits.
    private var hidden: [Bool] = []
    /// Regular drift depth captured when a column first became hidden.
    private var heldBase: [CGFloat] = []
    /// Total loose snow, in pile-depth × points.
    private(set) var looseVolume: CGFloat = 0
    /// Bumped on every visible change so panels know when to repaint.
    private(set) var version = 0
    private var settled: CGFloat = 0

    init(refSpan: CGFloat) {
        self.refSpan = max(1, refSpan)
    }

    private func sample(_ values: [CGFloat], at p: CGFloat) -> CGFloat {
        let position = (p - start) / Self.cell
        guard !values.isEmpty, position > -1, position < CGFloat(values.count) else { return 0 }
        let lower = Int(position.rounded(.down))
        let t = position - CGFloat(lower)
        let a = lower >= 0 ? values[lower] : 0
        let b = lower + 1 < values.count ? values[lower + 1] : 0
        return a + (b - a) * t
    }

    /// Depth of the regular drift at a column, given the ledge's pile depth.
    func baseDepth(_ depth: CGFloat, at p: CGFloat) -> CGFloat {
        if let column = column(at: p), hidden[column] {
            return max(0, heldBase[column])
        }
        return max(0, depth - sample(floors, at: p))
    }

    /// Depth of the loose snow that landed on a column.
    func looseDepth(at p: CGFloat) -> CGFloat {
        max(0, sample(loose, at: p))
    }

    /// The sample cell containing `p`. Visibility changes use whole cells so
    /// a boundary cannot expose a partially frozen column.
    private func column(at p: CGFloat) -> Int? {
        let position = (p - start) / Self.cell
        guard !loose.isEmpty, position >= 0, position < CGFloat(loose.count) else { return nil }
        return Int(position.rounded(.down))
    }

    /// Sample cells touched by a profile-space interval.
    private func coveredNodes(from a: CGFloat, to b: CGFloat) -> Range<Int> {
        let lower = max(0, Int(((a - start) / Self.cell).rounded(.down)))
        let upper = min(loose.count, Int(((b - start) / Self.cell).rounded(.up)))
        return lower < upper ? lower..<upper : 0..<0
    }

    /// Samples whose position lies in the half-open range `a..<b`.
    private func nodes(from a: CGFloat, to b: CGFloat) -> Range<Int> {
        let lower = max(0, Int(((a - start) / Self.cell).rounded(.up)))
        let upper = min(loose.count, Int(((b - start) / Self.cell).rounded(.up)))
        return lower < upper ? lower..<upper : 0..<0
    }

    /// Extends the sample arrays so they span a profile-space range.
    private mutating func cover(from a: CGFloat, to b: CGFloat) {
        if loose.isEmpty {
            start = (a / Self.cell).rounded(.down) * Self.cell
            floors = [0]
            loose = [0]
            hidden = [false]
            heldBase = [0]
        }
        if a < start {
            let add = min(8192, Int(((start - a) / Self.cell).rounded(.up)))
            floors.insert(contentsOf: repeatElement(CGFloat(0), count: add), at: 0)
            loose.insert(contentsOf: repeatElement(CGFloat(0), count: add), at: 0)
            hidden.insert(contentsOf: repeatElement(false, count: add), at: 0)
            heldBase.insert(contentsOf: repeatElement(CGFloat(0), count: add), at: 0)
            start -= CGFloat(add) * Self.cell
        }
        let end = start + CGFloat(loose.count - 1) * Self.cell
        if b > end {
            let add = min(8192, Int(((b - end) / Self.cell).rounded(.up)))
            floors.append(contentsOf: repeatElement(CGFloat(0), count: add))
            loose.append(contentsOf: repeatElement(CGFloat(0), count: add))
            hidden.append(contentsOf: repeatElement(false, count: add))
            heldBase.append(contentsOf: repeatElement(CGFloat(0), count: add))
        }
    }

    /// Freezes a stretch at the amounts returned by `target`, keeping the pile
    /// depth bookkeeping consistent so future growth starts from there. Used
    /// when a sheltered stretch is uncovered again, so the snow stays exactly
    /// where it was drawn.
    mutating func freezeAt(from a: CGFloat, to b: CGFloat, depth: CGFloat,
                           target: (CGFloat) -> CGFloat) {
        guard b > a else { return }
        cover(from: a, to: b)
        var changed = false
        for i in coveredNodes(from: a, to: b) where !hidden[i] {
            let p = start + CGFloat(i) * Self.cell
            let desired = max(0, target(p))
            let newFloor = depth - desired
            if abs(newFloor - floors[i]) > 0.005 || loose[i] != 0 {
                floors[i] = newFloor
                looseVolume -= max(0, loose[i]) * Self.cell
                loose[i] = 0
                changed = true
            }
        }
        looseVolume = max(0, looseVolume)
        if changed { version += 1 }
    }

    /// Freezes a stretch at its current depth without removing its snow.
    mutating func freeze(from a: CGFloat, to b: CGFloat, depth: CGFloat) {
        guard b > a else { return }
        cover(from: a, to: b)
        var changed = false
        for i in coveredNodes(from: a, to: b) where !hidden[i] {
            hidden[i] = true
            heldBase[i] = max(0, depth - floors[i])
            changed = true
        }
        if changed { version += 1 }
    }

    /// Restores a frozen stretch to the exact depth it had before it left the
    /// screen. A negative floor preserves that depth if the global pile melted
    /// while the stretch was hidden; normal melting then consumes the excess.
    mutating func reveal(from a: CGFloat, to b: CGFloat, depth: CGFloat) {
        guard b > a else { return }
        cover(from: a, to: b)
        var changed = false
        for i in coveredNodes(from: a, to: b) where hidden[i] {
            floors[i] = depth - heldBase[i]
            hidden[i] = false
            heldBase[i] = 0
            changed = true
        }
        if changed { version += 1 }
    }

    /// Marks a stretch of ledge as freshly uncovered: bare for now, filling
    /// up again only as the pile keeps growing. Hidden columns keep their snow.
    mutating func uncover(from a: CGFloat, to b: CGFloat, depth: CGFloat) {
        guard b > a else { return }
        cover(from: a, to: b)
        for i in nodes(from: a, to: b) where !hidden[i] {
            floors[i] = depth
            looseVolume -= loose[i] * Self.cell
            loose[i] = 0
        }
        looseVolume = max(0, looseVolume)
        version += 1
    }

    /// Removes the loose snow on a stretch of ledge and returns its volume.
    mutating func takeLoose(from a: CGFloat, to b: CGFloat) -> CGFloat {
        var volume: CGFloat = 0
        for i in nodes(from: a, to: b) where !hidden[i] && loose[i] > 0 {
            volume += loose[i] * Self.cell
            loose[i] = 0
        }
        looseVolume = max(0, looseVolume - volume)
        return volume
    }

    /// Adds loose snow as a small mound centred on `p`. The mound holds
    /// exactly `volume`, even where the ledge's ends `lo`/`hi` cut it short.
    mutating func deposit(_ volume: CGFloat, at p: CGFloat, spread: CGFloat,
                          from lo: CGFloat, to hi: CGFloat) {
        guard volume > 0, hi > lo else { return }
        cover(from: lo, to: hi)
        let hit = min(hi, max(lo, p))
        let edgeDistance = min(hit - lo, hi - hit)
        let edgeT = min(1, max(0, edgeDistance / 40))
        let edgeInfluence = 1 - edgeT * edgeT * (3 - 2 * edgeT)

        // A half-Gaussian cut off by a window corner reads as a sharp horn.
        // Move edge landings slightly inward, widen them, and fade their base
        // to zero at the side so frequent edge collapses leave rounded caps.
        let inset = min(8, (hi - lo) * 0.05)
        let centre = hit - lo < hi - hit
            ? min(hi - inset, hit + inset * edgeInfluence)
            : max(lo + inset, hit - inset * edgeInfluence)
        let edgeSpread = max(spread, min(30, 14 + sqrt(volume) * 0.55))
        let moundSpread = spread + (edgeSpread - spread) * edgeInfluence
        var range = nodes(from: max(lo, centre - moundSpread * 2.5),
                          to: min(hi, centre + moundSpread * 2.5) + 0.001)
        if range.isEmpty {
            let nearest = min(loose.count - 1, max(0, Int(((centre - start) / Self.cell).rounded())))
            range = nearest..<(nearest + 1)
        }
        var weights: [CGFloat] = []
        weights.reserveCapacity(range.count)
        var total: CGFloat = 0
        for i in range {
            let x = start + CGFloat(i) * Self.cell
            let d = (x - centre) / max(1, moundSpread)
            let fromEnd = min(x - lo, hi - x)
            let fadeT = min(1, max(0, fromEnd / (6 + 4 * edgeInfluence)))
            let edgeFade = fadeT * fadeT * (3 - 2 * fadeT)
            let weight = exp(-d * d) * edgeFade
            weights.append(weight)
            total += weight
        }
        guard total > 0 else { return }
        var deposited: CGFloat = 0
        for (k, i) in range.enumerated() where !hidden[i] {
            let added = volume * weights[k] / (total * Self.cell)
            loose[i] += added
            deposited += added * Self.cell
        }
        guard deposited > 0 else { return }
        looseVolume += deposited
        version += 1
    }

    /// Takes snow off the columns between `a` and `b`. `keep` is given a
    /// column's position and returns the share (0...1) of its snow that stays.
    /// The regular drift is lowered by raising the column's floor; the loose
    /// snow removed is returned as a volume. `lo`/`hi` are the ledge's ends.
    mutating func thin(from a: CGFloat, to b: CGFloat, depth: CGFloat,
                       ledgeFrom lo: CGFloat, to hi: CGFloat,
                       keep: (CGFloat) -> CGFloat) -> CGFloat {
        guard b > a, hi > lo else { return 0 }
        cover(from: lo, to: hi)
        var taken: CGFloat = 0
        for i in nodes(from: a, to: b) where !hidden[i] {
            let share = min(1, max(0, keep(start + CGFloat(i) * Self.cell)))
            guard share < 1 else { continue }
            floors[i] += max(0, depth - floors[i]) * (1 - share)
            let lost = loose[i] * (1 - share)
            loose[i] -= lost
            taken += lost * Self.cell
        }
        looseVolume = max(0, looseVolume - taken)
        version += 1
        return taken
    }

    /// Moves snow between neighbouring columns when their rendered height
    /// differs by more than `maxStep`. The transfer is conservative: snow
    /// removed from a high column is added to the low one in the same units the
    /// collapse code uses to measure falling volume.
    mutating func relaxSharpSteps(from a: CGFloat, to b: CGFloat, depth: CGFloat,
                                  maxStep: CGFloat, strength: CGFloat, passes: Int,
                                  mass: (CGFloat) -> CGFloat) {
        guard b > a, passes > 0, strength > 0 else { return }
        cover(from: a, to: b)
        let range = nodes(from: a, to: b)
        guard range.count > 1 else { return }
        var changed = false

        for pass in 0..<passes {
            let forward = pass % 2 == 0
            var pair = 0
            while pair < range.count - 1 {
                let left = forward ? range.lowerBound + pair : range.upperBound - 2 - pair
                let right = left + 1
                pair += 1
                guard !hidden[left], !hidden[right] else { continue }

                let lp = start + CGFloat(left) * Self.cell
                let rp = start + CGFloat(right) * Self.cell
                let lm = max(0, mass(lp))
                let rm = max(0, mass(rp))
                let lh = max(0, depth - floors[left]) * lm + loose[left]
                let rh = max(0, depth - floors[right]) * rm + loose[right]
                let excess = max(0, abs(rh - lh) - maxStep)
                guard excess > 0.001 else { continue }
                let amount = min(excess * strength, max(lh, rh))

                if rh > lh {
                    let moved = shiftHeight(right, by: -amount, depth: depth, mass: rm)
                    if moved > 0 {
                        _ = shiftHeight(left, by: moved, depth: depth, mass: lm)
                        changed = true
                    }
                } else {
                    let moved = shiftHeight(left, by: -amount, depth: depth, mass: lm)
                    if moved > 0 {
                        _ = shiftHeight(right, by: moved, depth: depth, mass: rm)
                        changed = true
                    }
                }
            }
        }
        if changed { version += 1 }
    }

    /// Applies a signed rendered-height change, consuming loose snow before
    /// lowering the regular drift. Returns the amount actually moved.
    private mutating func shiftHeight(_ i: Int, by delta: CGFloat,
                                      depth: CGFloat, mass: CGFloat) -> CGFloat {
        guard !hidden[i], abs(delta) > 0.0001 else { return 0 }
        if delta > 0 {
            loose[i] += delta
            looseVolume += delta * Self.cell
            return delta
        }

        var needed = -delta
        let fromLoose = min(loose[i], needed)
        loose[i] -= fromLoose
        needed -= fromLoose
        var moved = fromLoose
        if needed > 0, mass > 0 {
            let available = max(0, depth - floors[i]) * mass
            let fromBase = min(needed, available)
            floors[i] += fromBase / mass
            moved += fromBase
        }
        looseVolume = max(0, looseVolume - fromLoose * Self.cell)
        return moved
    }

    /// Thaws loose snow once the regular drift underneath it has gone.
    mutating func melt(_ amount: CGFloat, depth: CGFloat) {
        var remaining: CGFloat = 0
        var changed = false
        for i in loose.indices {
            guard !hidden[i] else {
                remaining += loose[i] * Self.cell
                continue
            }
            // Snow restored after the global pile melted starts above that
            // pile. Consume the extra floor first so the saved depth stays
            // intact, then let ordinary thawing lower the drift.
            if floors[i] < 0 {
                floors[i] = min(0, floors[i] + amount)
                changed = true
            }
            if loose[i] > 0 {
                if depth - floors[i] <= 0 { loose[i] = max(0, loose[i] - amount) }
                remaining += loose[i] * Self.cell
            }
        }
        if remaining != looseVolume { changed = true }
        if changed { version += 1 }
        looseVolume = remaining
    }

    /// Lets columns that started late catch up once the pile is at its cap.
    mutating func settle(_ amount: CGFloat) {
        var changed = false
        for i in floors.indices where !hidden[i] && floors[i] != 0 {
            floors[i] = floors[i] > 0
                ? max(0, floors[i] - amount)
                : min(0, floors[i] + amount)
            changed = true
        }
        guard changed else { return }
        // Repaint in coarse steps: this creeps along far too slowly to be
        // worth a redraw on every frame.
        settled += amount
        if settled >= 0.125 {
            settled = 0
            version += 1
        }
    }

    /// Keeps the local detail in proportion when the pile is shaken off.
    mutating func scale(by factor: CGFloat) {
        var remaining: CGFloat = 0
        for i in loose.indices {
            guard !hidden[i] else {
                remaining += loose[i] * Self.cell
                continue
            }
            floors[i] *= factor
            loose[i] *= factor
            remaining += loose[i] * Self.cell
        }
        looseVolume = remaining
        version += 1
    }

    /// Snow retained in hidden columns or above a melted global pile.
    var hasAnySnow: Bool { containsSnow(threshold: 0.01) }
    /// Enough retained snow to keep a window's pile panel alive.
    var hasSnow: Bool { containsSnow(threshold: 0.5) }
    /// Zero-depth hidden columns must survive so snow that grows off-screen
    /// does not suddenly appear when the window returns.
    var hasHiddenColumns: Bool { hidden.contains { $0 } }

    private func containsSnow(threshold: CGFloat) -> Bool {
        looseVolume > threshold
            || floors.contains { $0 < -threshold }
            || hidden.indices.contains { hidden[$0] && heldBase[$0] > threshold }
    }
}

/// A fallen water droplet from an icicle.
struct Droplet {
    var x: CGFloat
    var y: CGFloat
    var vy: CGFloat
    var size: CGFloat
}

final class SnowWorld {
    static let shared = SnowWorld()

    private(set) var flakes: [Flake] = []
    private(set) var clumps: [SnowClump] = []
    private(set) var droplets: [Droplet] = []
    private(set) var shards: [IceShard] = []
    private(set) var ledges: [Ledge] = []
    private(set) var piles: [String: CGFloat] = [:]
    private(set) var fields: [String: SnowField] = [:]
    private(set) var icicles: [String: [IcicleState]] = [:]
    private var seed: UInt64 = 42
    private var dynamicSeed: UInt64 = 0x123456789ABCDEF
    /// Frame each window ledge had when it was last seen, used to tell a
    /// resize from a move.
    private var lastRects: [String: CGRect] = [:]
    /// On-screen intervals in each window's local coordinates. Ordinary
    /// movement does not reset snow that stays on the physical displays.
    private var lastScreenSpans: [String: [Range<CGFloat>]] = [:]
    /// Ledges whose snow changed outside the regular per-frame sync.
    private var touched: Set<String> = []
    /// Countdown to the next check for drifts that have grown to full height.
    private var peakCheck: TimeInterval = 0

    /// True when a ledge carries regular or loose snow, including snow kept
    /// in columns that are temporarily hidden outside the physical displays.
    func hasSnow(on id: String) -> Bool {
        (piles[id] ?? 0) > 0.5 || (fields[id]?.hasSnow ?? false)
    }

    func takeTouchedLedges() -> Set<String> {
        defer { touched.removeAll() }
        return touched
    }

    /// Pile depth at which a drift stops growing. The screen-bottom drift has
    /// a fixed cap; window and widget ledges still follow the thickness setting.
    static func pileCap(settings: SettingsStore, bottom: Bool = false) -> CGFloat {
        if bottom { return 45 }
        return 56 * (0.3 + CGFloat(settings.depth)) * 2 / 3
    }

    /// True when some stretch of the bottom-of-screen drift has grown to the
    /// cap. Columns the plow has cleared start again from bare ground, so the
    /// check looks at the columns rather than the ledge's global depth.
    func bottomPileIsFull(settings: SettingsStore) -> Bool {
        guard let ledge = ledges.first(where: { $0.kind == "bottom" }) else { return false }
        let depth = piles[ledge.id] ?? 0
        let threshold = Self.pileCap(settings: settings, bottom: true) - 0.05
        guard let field = fields[ledge.id] else { return depth >= threshold }
        var dx: CGFloat = 0
        while dx <= ledge.rect.width {
            let p = field.offset + dx
            if field.baseDepth(depth, at: p) + field.looseDepth(at: p) >= threshold { return true }
            dx += 8
        }
        return false
    }

    /// Clears the bottom-of-screen drift between two screen x positions, as
    /// the plow blade passes over it. The cleared columns fill up again at the
    /// ordinary accumulation rate.
    func plowBottom(from a: CGFloat, to b: CGFloat) {
        guard let ledge = ledges.first(where: { $0.kind == "bottom" }) else { return }
        let lo = max(ledge.rect.minX, min(a, b))
        let hi = min(ledge.rect.maxX, max(a, b))
        guard hi > lo else { return }
        let depth = piles[ledge.id] ?? 0
        var field = fields[ledge.id] ?? SnowField(refSpan: ledge.rect.width)
        let start = field.offset
        _ = field.thin(from: start + (lo - ledge.rect.minX), to: start + (hi - ledge.rect.minX),
                       depth: depth, ledgeFrom: start, to: start + ledge.rect.width,
                       keep: { _ in 0 })
        fields[ledge.id] = field
    }

    /// While the user drags a window, the mouse-derived frame is authoritative.
    /// CGWindowList can lag during a live drag, so this override keeps the
    /// snow welded to the window until the drag ends.
    private var dragOverride: (number: UInt32, frame: CGRect)?
    var hasDragOverride: Bool { dragOverride != nil }

    func setDragOverride(windowNumber: UInt32, frame: CGRect) {
        dragOverride = (number: windowNumber, frame: frame)
        if let index = ledges.firstIndex(where: { $0.windowNumber == windowNumber }) {
            let ledge = Ledge(id: ledges[index].id, rect: frame,
                              kind: ledges[index].kind, windowNumber: windowNumber)
            ledges[index] = ledge
            trackResize(of: ledge)
        }
        // The dragged window can also cover or uncover windows behind it.
        for ledge in ledges { updateScreenVisibility(for: ledge) }
    }

    /// Compares a window ledge with the frame it had last time. A plain move
    /// changes nothing, because the snow rides along with the window. When an
    /// edge moves on its own the snow stays where it is: the stretch that lost
    /// its ledge falls off, and a stretch that gained one starts out bare.
    private func trackResize(of ledge: Ledge) {
        let previous = lastRects[ledge.id]
        lastRects[ledge.id] = ledge.rect
        guard ledge.windowNumber != nil, let old = previous else { return }
        let new = ledge.rect
        guard abs(new.width - old.width) >= 0.5 else { return }
        let depth = piles[ledge.id] ?? 0
        guard depth > 0.5 || fields[ledge.id] != nil else { return }

        var dLeft = new.minX - old.minX
        var dRight = new.maxX - old.maxX
        // Both edges travelling the same way means the window also moved;
        // only what is left over is a change in size.
        if dLeft * dRight > 0 {
            let moved = abs(dLeft) < abs(dRight) ? dLeft : dRight
            dLeft -= moved
            dRight -= moved
        }

        var field = fields[ledge.id] ?? SnowField(refSpan: old.width)
        let oldLeft = field.offset
        let oldRight = oldLeft + old.width
        let newLeft = oldLeft + dLeft
        let newRight = oldRight + dRight
        field.offset = newLeft
        if newLeft > oldLeft {
            shed(from: oldLeft, to: min(newLeft, oldRight), on: ledge, field: &field, depth: depth,
                 layer: ledge.windowNumber)
        } else if newLeft < oldLeft {
            field.uncover(from: newLeft - SnowField.cell, to: oldLeft, depth: depth)
        }
        if newRight < oldRight {
            shed(from: max(newRight, oldLeft), to: oldRight, on: ledge, field: &field, depth: depth,
                 layer: ledge.windowNumber)
        } else if newRight > oldRight {
            field.uncover(from: oldRight + 0.001, to: newRight + SnowField.cell, depth: depth)
        }
        fields[ledge.id] = field
        touched.insert(ledge.id)
    }

    /// Screen intervals converted to window-local coordinates. A plain move
    /// within one display leaves these unchanged, while crossing a display edge
    /// changes only the part that actually entered or left the screen.
    private func localScreenSpans(for ledge: Ledge, edgeY: CGFloat) -> [Range<CGFloat>] {
        ScreenGeometry.onScreenEdgeSpans(for: ledge.rect, edgeY: edgeY).compactMap { span in
            let lo = max(0, span.lowerBound - ledge.rect.minX)
            let hi = min(ledge.rect.width, span.upperBound - ledge.rect.minX)
            return hi > lo ? lo..<hi : nil
        }
    }

    /// Returns the portions of `ranges` not covered by `cutouts`.
    private func subtract(_ ranges: [Range<CGFloat>],
                          _ cutouts: [Range<CGFloat>]) -> [Range<CGFloat>] {
        var remaining = ranges
        for cut in cutouts {
            remaining = remaining.flatMap { range -> [Range<CGFloat>] in
                if cut.upperBound <= range.lowerBound || cut.lowerBound >= range.upperBound {
                    return [range]
                }
                var parts: [Range<CGFloat>] = []
                if range.lowerBound < cut.lowerBound {
                    parts.append(range.lowerBound..<cut.lowerBound)
                }
                if cut.upperBound < range.upperBound {
                    parts.append(cut.upperBound..<range.upperBound)
                }
                return parts
            }
        }
        return remaining
    }

    /// Snow only freezes on portions of the top edge that are outside every
    /// physical display. Coverage by other windows does not affect accumulation.
    private func updateScreenVisibility(for ledge: Ledge) {
        guard ledge.kind != "bottom", ledge.windowNumber != nil else { return }
        let key = ledge.id
        let current = localScreenSpans(for: ledge, edgeY: ledge.rect.minY)
        let previous = lastScreenSpans[key]
        let newlyHidden: [Range<CGFloat>]
        let newlyVisible: [Range<CGFloat>]
        if let previous {
            newlyHidden = subtract(previous, current)
            newlyVisible = subtract(current, previous)
        } else {
            // A window first seen partly off-screen has no old snow to keep,
            // but its hidden columns still need markers before snow starts.
            newlyHidden = subtract([0..<ledge.rect.width], current)
            newlyVisible = []
        }
        if !newlyHidden.isEmpty || !newlyVisible.isEmpty {
            let depth = piles[key] ?? 0
            let hadField = fields[key] != nil
            var field = fields[key] ?? SnowField(refSpan: ledge.rect.width)
            for span in newlyHidden {
                field.freeze(from: field.offset + max(0, span.lowerBound),
                             to: field.offset + min(ledge.rect.width, span.upperBound),
                             depth: depth)
            }
            for span in newlyVisible {
                let a = field.offset + max(0, span.lowerBound)
                let b = field.offset + min(ledge.rect.width, span.upperBound)
                if hadField {
                    field.reveal(from: a, to: b, depth: depth)
                } else {
                    // No field survived for this stretch. Start bare rather
                    // than revealing global growth accumulated while it was hidden.
                    field.uncover(from: a, to: b, depth: depth)
                }
            }
            fields[key] = field
            touched.insert(key)
        }
        lastScreenSpans[key] = current

        let bottomSpans = localScreenSpans(for: ledge, edgeY: ledge.rect.maxY)
        if var list = icicles[key] {
            var changedIce = false
            for i in list.indices where list[i].length > 0 {
                let u = list[i].u * ledge.rect.width
                if !bottomSpans.contains(where: { $0.contains(u) }) {
                    list[i].length = 0
                    list[i].collapseDelay = nil
                    changedIce = true
                }
            }
            if changedIce {
                icicles[key] = list
                touched.insert(key)
            }
        }
    }

    /// Drops the snow lying on a profile-space stretch of ledge that no longer
    /// exists. The stretch is cut into narrow strips and each strip becomes one
    /// falling lump carrying exactly the snow that was sitting on it.
    private func shed(from a: CGFloat, to b: CGFloat, on ledge: Ledge,
                      field: inout SnowField, depth: CGFloat, layer: UInt32?, maxStrips: Int = 48) {
        let width = b - a
        guard width > 0.01 else { return }
        let strips = min(maxStrips, max(1, Int((width / 7).rounded(.up))))
        let stripWidth = width / CGFloat(strips)
        for strip in 0..<strips {
            let p0 = a + CGFloat(strip) * stripWidth
            let steps = max(1, Int(stripWidth.rounded(.up)))
            let dp = stripWidth / CGFloat(steps)
            var volume = field.carry
            var tallest: CGFloat = 0
            for step in 0..<steps {
                let p = p0 + (CGFloat(step) + 0.5) * dp
                let local = field.baseDepth(depth, at: p)
                    * SnowPileRenderer.massFactor(ledge: ledge, refSpan: field.refSpan, at: p)
                volume += local * dp
                tallest = max(tallest, local + field.looseDepth(at: p))
            }
            volume += field.takeLoose(from: p0, to: p0 + stripWidth)
            guard volume > 0.4 else {
                field.carry = volume
                continue
            }
            field.carry = 0
            let x = ledge.rect.minX + (p0 + stripWidth / 2 - field.offset)
            guard ScreenGeometry.isOnScreen(CGPoint(x: x, y: ledge.rect.minY)) else { continue }
            clumps.append(SnowClump(x: x,
                                    y: ledge.rect.minY - 1 - min(10, tallest * 0.5),
                                    vx: (random(&dynamicSeed) - 0.5) * 26,
                                    vy: random(&dynamicSeed) * 40,
                                    volume: volume,
                                    splashes: true,
                                    source: ledge.windowNumber,
                                    layer: layer,
                                    shape: random(&dynamicSeed)))
        }
    }

    /// Drops everything lying on a ledge whose window is gone: with nothing
    /// left underneath, the whole drift falls the way a resized-away stretch
    /// does and adds to whatever it lands on.
    private func shedAll(from ledge: Ledge, layer: UInt32?) {
        guard hasSnow(on: ledge.id) else { return }
        var field = fields[ledge.id] ?? SnowField(refSpan: ledge.rect.width)
        shed(from: field.offset, to: field.offset + ledge.rect.width, on: ledge,
             field: &field, depth: piles[ledge.id] ?? 0, layer: layer, maxStrips: 160)
    }

    /// Relaxes the snow left beside a fresh collapse. Narrow windows use a
    /// smaller allowed step and more passes so a short host cannot keep a
    /// sharp shoulder after most of its peak has fallen away.
    private func relaxAfterCollapse(_ field: inout SnowField, around a: CGFloat, to b: CGFloat,
                                    radius: CGFloat, depth: CGFloat, ledge: Ledge) {
        let width = max(1, ledge.rect.width)
        let widthT = min(1, max(0, (720 - width) / 360))
        let narrowness = widthT * widthT * (3 - 2 * widthT)
        let maxStep = 0.34 - 0.20 * narrowness
        let strength = 0.24 + 0.26 * narrowness
        let passes = 2 + Int(narrowness * 3)
        let lo = field.offset
        let hi = lo + width
        let refSpan = field.refSpan
        field.relaxSharpSteps(from: max(lo, a - radius), to: min(hi, b + radius),
                              depth: depth, maxStep: maxStep, strength: strength, passes: passes) { p in
            SnowPileRenderer.massFactor(ledge: ledge, refSpan: refSpan, at: p)
        }
    }

    /// The tapered ends let go at half the height of the regular drift. Snow at
    /// either extreme edge curls slightly outwards, slides down the side of the
    /// window, then drops. The removed volume is carried by the falling lumps.
    private func collapseEdges(on ledge: Ledge, cap: CGFloat, scale: CGFloat) {
        guard let number = ledge.windowNumber else { return }
        let depth = piles[ledge.id] ?? 0
        let existing = fields[ledge.id]
        guard depth >= cap * 0.4 || (existing?.looseVolume ?? 0) > 1 else { return }
        let width = ledge.rect.width
        let edgeSpan = min(34, max(12, width * 0.2))
        guard width > edgeSpan * 2 else { return }

        var field = existing ?? SnowField(refSpan: width)
        let refSpan = field.refSpan
        let lo = field.offset
        let hi = lo + width
        let visibleSpans = ScreenGeometry.onScreenEdgeSpans(for: ledge.rect, edgeY: ledge.rect.minY)
        func isVisible(_ p: CGFloat) -> Bool {
            let x = ledge.rect.minX + p - lo
            return visibleSpans.contains { $0.contains(x) }
        }
        func height(_ source: SnowField, at p: CGFloat) -> CGFloat {
            guard isVisible(p) else { return 0 }
            return source.baseDepth(depth, at: p)
                * SnowPileRenderer.massFactor(ledge: ledge, refSpan: refSpan, at: p)
                + source.looseDepth(at: p)
        }

        var changed = false
        for side in [CGFloat(-1), CGFloat(1)] {
            let a = side < 0 ? lo : hi - edgeSpan
            let b = side < 0 ? lo + edgeSpan : hi
            var potential: CGFloat = 0
            var peak: CGFloat = 0
            var centre = a
            var p = a + 1.5
            while p < b {
                if isVisible(p) {
                    potential = max(potential, SnowPileRenderer.massFactor(ledge: ledge, refSpan: refSpan, at: p))
                }
                let h = height(field, at: p)
                if h > peak {
                    peak = h
                    centre = p
                }
                p += 2
            }
            // Half of collapsePeak's 0.96 threshold.
            guard peak > 0.5, peak >= cap * potential * 0.48 else { continue }

            let radius = min(14, max(7, edgeSpan * 0.35))
            let cutA = max(a, centre - radius)
            let cutB = min(b, centre + radius)
            let before = field
            let looseTaken = field.thin(from: cutA, to: cutB, depth: depth, ledgeFrom: lo, to: hi) { q in
                let h = height(before, at: q)
                guard h > 0.01 else { return 1 }
                let t = min(1, abs(q - centre) / radius)
                let shoulder = t * t * (3 - 2 * t)
                return min(1, peak * (0.42 + 0.58 * shoulder) / h)
            }

            let strips = max(1, Int(((cutB - cutA) / 6).rounded(.up)))
            let stripWidth = (cutB - cutA) / CGFloat(strips)
            var volumes: [CGFloat] = []
            var total: CGFloat = 0
            for strip in 0..<strips {
                let p0 = cutA + CGFloat(strip) * stripWidth
                let steps = max(1, Int(stripWidth.rounded(.up)))
                let dp = stripWidth / CGFloat(steps)
                var volume: CGFloat = 0
                for step in 0..<steps {
                    let q = p0 + (CGFloat(step) + 0.5) * dp
                    let lost = max(0, before.baseDepth(depth, at: q) - field.baseDepth(depth, at: q))
                    volume += lost * SnowPileRenderer.massFactor(ledge: ledge, refSpan: refSpan, at: q) * dp
                }
                volumes.append(volume)
                total += volume
            }

            for (strip, base) in volumes.enumerated() {
                let share = total > 0 ? base / total : 1 / CGFloat(strips)
                let volume = field.carry + base + looseTaken * share
                guard volume > 0.4 else {
                    field.carry = volume
                    continue
                }
                field.carry = 0
                let q = cutA + (CGFloat(strip) + 0.5) * stripWidth
                let snowX = ledge.rect.minX + q - field.offset
                guard ScreenGeometry.isOnScreen(CGPoint(x: snowX, y: ledge.rect.minY)) else { continue }
                // All edge lumps originate at the extreme side, even when the
                // cut reaches a little way into the tapered end.
                let startX = side < 0
                    ? max(ledge.rect.minX, min(snowX, ledge.rect.minX + 6))
                    : min(ledge.rect.maxX, max(snowX, ledge.rect.maxX - 6))
                let edgeX = side < 0 ? ledge.rect.minX - 3 : ledge.rect.maxX + 3
                let startY = ledge.rect.minY - 1 - random(&dynamicSeed) * min(8, peak * scale * 0.3)
                clumps.append(SnowClump(x: startX,
                                        y: startY,
                                        vx: 0,
                                        vy: 0,
                                        volume: volume,
                                        splashes: true,
                                        source: number,
                                        layer: number,
                                        shape: random(&dynamicSeed),
                                        slide: EdgeSlide(side: side,
                                                         elapsed: 0,
                                                         duration: 0.28 + random(&dynamicSeed) * 0.16,
                                                         startX: startX,
                                                         startY: startY,
                                                         outward: abs(edgeX - startX) + 1 + random(&dynamicSeed) * 2,
                                                         drop: 18 + random(&dynamicSeed) * 16)))
            }
            relaxAfterCollapse(&field, around: cutA, to: cutB, radius: radius,
                               depth: depth, ledge: ledge)
            changed = true
        }

        if changed {
            fields[ledge.id] = field
            touched.insert(ledge.id)
        }
    }

    /// Once the tallest part of a drift has grown to full height it gives
    /// way: the top of that mound breaks off and tumbles down in front of the
    /// window, leaving a lower hump that slowly builds up again. Whatever
    /// breaks off is exactly what is missing from the drift afterwards.
    private func collapsePeak(on ledge: Ledge, cap: CGFloat, scale: CGFloat) {
        guard let number = ledge.windowNumber else { return }
        let depth = piles[ledge.id] ?? 0
        let existing = fields[ledge.id]
        guard depth >= cap * 0.9 || (existing?.looseVolume ?? 0) > 1 else { return }
        let width = ledge.rect.width
        var field = existing ?? SnowField(refSpan: width)
        let refSpan = field.refSpan
        let lo = field.offset
        let hi = lo + width
        let visibleSpans = ScreenGeometry.onScreenEdgeSpans(for: ledge.rect, edgeY: ledge.rect.minY)
        func isVisible(_ p: CGFloat) -> Bool {
            let x = ledge.rect.minX + p - lo
            return visibleSpans.contains { $0.contains(x) }
        }
        func height(_ field: SnowField, at p: CGFloat) -> CGFloat {
            guard isVisible(p) else { return 0 }
            return field.baseDepth(depth, at: p) * SnowPileRenderer.massFactor(ledge: ledge, refSpan: refSpan, at: p)
                + field.looseDepth(at: p)
        }

        // `potential` is the tallest this stretch of the silhouette can get;
        // the dominant mass may have been cut off by a resize.
        var potential: CGFloat = 0
        var peak: CGFloat = 0
        var centre = lo
        var p = lo + 1.5
        while p < hi {
            if isVisible(p) {
                potential = max(potential, SnowPileRenderer.massFactor(ledge: ledge, refSpan: refSpan, at: p))
            }
            let h = height(field, at: p)
            if h > peak {
                peak = h
                centre = p
            }
            p += 3
        }
        guard peak > 4, peak >= cap * potential * 0.96 else { return }

        // The mound is cut down to a shallow bowl: lowest in the middle and
        // meeting the untouched drift at `radius`, so no notch is left behind.
        let radius = min(70, max(24, width * 0.06))
        let a = max(lo, centre - radius)
        let b = min(hi, centre + radius)
        let before = field
        let looseTaken = field.thin(from: a, to: b, depth: depth, ledgeFrom: lo, to: hi) { q in
            let h = height(before, at: q)
            guard h > 0.01 else { return 1 }
            let t = min(1, abs(q - centre) / radius)
            let shoulder = t * t * (3 - 2 * t)
            return min(1, peak * (0.42 + 0.58 * shoulder) / h)
        }

        let strips = max(1, Int(((b - a) / 7).rounded(.up)))
        let stripWidth = (b - a) / CGFloat(strips)
        var volumes: [CGFloat] = []
        var total: CGFloat = 0
        for strip in 0..<strips {
            let p0 = a + CGFloat(strip) * stripWidth
            let steps = max(1, Int(stripWidth.rounded(.up)))
            let dp = stripWidth / CGFloat(steps)
            var volume: CGFloat = 0
            for step in 0..<steps {
                let q = p0 + (CGFloat(step) + 0.5) * dp
                let lost = max(0, before.baseDepth(depth, at: q) - field.baseDepth(depth, at: q))
                volume += lost * SnowPileRenderer.massFactor(ledge: ledge, refSpan: refSpan, at: q) * dp
            }
            volumes.append(volume)
            total += volume
        }
        for (strip, base) in volumes.enumerated() {
            let share = total > 0 ? base / total : 1 / CGFloat(strips)
            let volume = field.carry + base + looseTaken * share
            guard volume > 0.4 else {
                field.carry = volume
                continue
            }
            field.carry = 0
            let q = a + (CGFloat(strip) + 0.5) * stripWidth
            let snowX = ledge.rect.minX + q - field.offset
            guard ScreenGeometry.isOnScreen(CGPoint(x: snowX, y: ledge.rect.minY)) else { continue }
            // The lumps hop outwards off the crumbling mound before they fall.
            let side: CGFloat = q < centre ? -1 : 1
            clumps.append(SnowClump(x: snowX,
                                    y: ledge.rect.minY - 2 - random(&dynamicSeed) * peak * scale * 0.5,
                                    vx: side * (10 + random(&dynamicSeed) * 60),
                                    vy: -(20 + random(&dynamicSeed) * 100),
                                    volume: volume,
                                    splashes: true,
                                    source: number,
                                    layer: number,
                                    shape: random(&dynamicSeed)))
        }
        relaxAfterCollapse(&field, around: a, to: b, radius: radius,
                           depth: depth, ledge: ledge)
        fields[ledge.id] = field
        touched.insert(ledge.id)
    }

    /// The ledge that catches something falling from `fromY` to `toY` at `x`:
    /// the highest one whose top edge it crosses. `layer` is the window the
    /// falling thing is drawn in front of. It can settle on any window in
    /// front of that one, but it passes in front of a top edge that is hidden
    /// by its own window or by one stacked in between.
    private func catchingLedge(x: CGFloat, fromY: CGFloat, toY: CGFloat,
                               source: UInt32?, layer: UInt32?) -> Ledge? {
        // `ledges` lists the windows front to back.
        let own = layer.flatMap { number in ledges.firstIndex { $0.windowNumber == number } } ?? -1
        var target: Ledge?
        for (index, ledge) in ledges.enumerated() {
            if let number = ledge.windowNumber, number == source { continue }
            guard x >= ledge.rect.minX, x <= ledge.rect.maxX,
                  fromY < ledge.rect.minY, toY >= ledge.rect.minY else { continue }
            if let best = target, best.rect.minY <= ledge.rect.minY { continue }
            if ledge.windowNumber != nil, index > own {
                let point = CGPoint(x: x, y: ledge.rect.minY)
                let hidden = ledges[max(0, own)..<index].contains {
                    $0.windowNumber != nil && $0.rect.contains(point)
                }
                if hidden { continue }
            }
            target = ledge
        }
        return target
    }

    /// Throws part of a landing lump back up as spray and returns the rest,
    /// which settles on the spot. Spray carries its share of the snow with it
    /// and adds it to the pile wherever it comes down again.
    private func burst(_ clump: SnowClump, atY y: CGFloat, layer: UInt32?,
                       into spray: inout [SnowClump]) -> CGFloat {
        guard clump.splashes, clump.volume > 0.8 else { return clump.volume }
        let force = min(1, 0.4 + clump.vy / 1300)
        let count = min(7, 2 + Int(clump.volume / 5))
        let thrown = clump.volume * 0.4
        for _ in 0..<count {
            let side: CGFloat = random(&dynamicSeed) < 0.5 ? -1 : 1
            spray.append(SnowClump(x: clump.x + side * random(&dynamicSeed) * 4,
                                   y: y - 1.5,
                                   vx: side * (25 + random(&dynamicSeed) * 150) * force,
                                   vy: -(70 + random(&dynamicSeed) * 210) * force,
                                   volume: thrown / CGFloat(count),
                                   splashes: false,
                                   source: nil,
                                   layer: layer,
                                   shape: random(&dynamicSeed)))
        }
        return clump.volume - thrown
    }

    /// Settles a falling lump on a ledge as a small mound where it hit.
    private func land(_ clump: SnowClump, on ledge: Ledge, into spray: inout [SnowClump]) {
        // Spray off a window joins that window's place in the stack; on the
        // ground it stays where the lump was.
        let settling = burst(clump, atY: ledge.rect.minY,
                             layer: ledge.windowNumber ?? clump.layer, into: &spray)
        var field = fields[ledge.id] ?? SnowField(refSpan: ledge.rect.width)
        let lo = field.offset
        field.deposit(settling,
                      at: lo + clump.x - ledge.rect.minX,
                      spread: clump.splashes ? min(22, 7 + sqrt(settling) * 1.2) : 5,
                      from: lo,
                      to: lo + ledge.rect.width)
        fields[ledge.id] = field
        touched.insert(ledge.id)
    }

    func clearDragOverride() { dragOverride = nil }

    private func random(_ update: inout UInt64) -> CGFloat {
        update = update &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat(update >> 11) / CGFloat(UInt64.max >> 11)
    }

    func screenSize() -> CGSize {
        ScreenGeometry.union.size
    }

    // MARK: - Arm shelters

    /// The stretch of a ledge kept clear of new snow by a standing snowman's
    /// arms. `depth0` is the pile depth when the shelter began, so only what
    /// has fallen since is held back and the snow already there stays put.
    struct ArmShelterState {
        let ledgeID: String
        var center: CGFloat
        var halfWidth: CGFloat
        var depth0: CGFloat
    }

    private(set) var armShelters: [UUID: ArmShelterState] = [:]

    func ledge(forWindow number: UInt32) -> Ledge? {
        ledges.first { $0.windowNumber == number }
    }

    func ledge(kind: String) -> Ledge? {
        ledges.first { $0.kind == kind }
    }

    /// Replaces the set of arm shelters, keeping the start depth of shelters
    /// that did not move. A shelter that disappears is baked into the drift so
    /// its hidden growth does not reappear in one jump.
    func setArmShelters(_ specs: [UUID: (ledgeID: String, center: CGFloat, halfWidth: CGFloat)]) {
        var next: [UUID: ArmShelterState] = [:]
        for (id, spec) in specs {
            if var old = armShelters[id], old.ledgeID == spec.ledgeID,
               abs(old.center - spec.center) < 0.5,
               abs(old.halfWidth - spec.halfWidth) < 0.5 {
                old.center = spec.center
                old.halfWidth = spec.halfWidth
                next[id] = old
            } else {
                next[id] = ArmShelterState(ledgeID: spec.ledgeID,
                                           center: spec.center,
                                           halfWidth: spec.halfWidth,
                                           depth0: piles[spec.ledgeID] ?? 0)
            }
        }
        for (id, old) in armShelters where next[id] == nil {
            freezeShelter(old)
        }
        armShelters = next
    }

    /// Snow a sheltered column may show, in pile-depth units. Nil when the
    /// column is not under any arm. Snow falls under the arms at a third of
    /// the normal rate; where the drift at the arms' ends has grown high, its
    /// slope slumps inwards as a ramp instead of forming a cliff.
    func shelterCap(ledgeID: String, localX: CGFloat, depth: CGFloat,
                    amount: CGFloat) -> CGFloat? {
        guard let state = armShelters.values.first(where: {
            $0.ledgeID == ledgeID && abs(localX - $0.center) <= $0.halfWidth
        }) else { return nil }
        return displayedAmount(state, field: fields[ledgeID], depth: depth,
                               localX: localX, amount: amount)
    }

    /// The sheltered level can never exceed the drift outside: the cap only
    /// trims snow away, so no spike forms where the sheltered stretch meets
    /// the open drift.
    private func displayedAmount(_ state: ArmShelterState, field: SnowField?,
                                 depth: CGFloat, localX: CGFloat,
                                 amount: CGFloat) -> CGFloat {
        let growth = max(0, depth - state.depth0)
        let sheltered = max(0, amount - growth * (2.0 / 3.0))
        guard let field = field else { return min(amount, sheltered) }
        let offset = field.offset
        let x0 = state.center - state.halfWidth
        let x1 = state.center + state.halfWidth
        func outside(_ x: CGFloat) -> CGFloat {
            let p = offset + x
            return field.baseDepth(depth, at: p) + field.looseDepth(at: p)
        }
        let slope: CGFloat = 0.9
        let rampLeft = outside(x0 - SnowField.cell) - max(0, localX - x0) * slope
        let rampRight = outside(x1 + SnowField.cell) - max(0, x1 - localX) * slope
        return min(amount, max(0, sheltered, rampLeft, rampRight))
    }

    private func freezeShelter(_ state: ArmShelterState) {
        guard var field = fields[state.ledgeID] else { return }
        let depth = piles[state.ledgeID] ?? 0
        let offset = field.offset
        let x0 = state.center - state.halfWidth
        let x1 = state.center + state.halfWidth
        let snapshot = field
        field.freezeAt(from: offset + x0, to: offset + x1, depth: depth) { p in
            let localX = p - offset
            let amount = snapshot.baseDepth(depth, at: p) + snapshot.looseDepth(at: p)
            return self.displayedAmount(state, field: snapshot, depth: depth,
                                        localX: localX, amount: amount)
        }
        fields[state.ledgeID] = field
    }

    /// Releases an icicle that grew under a snowman's arm. It tumbles through
    /// the ordinary shard physics and shatters on whatever it hits.
    func spawnArmShard(x: CGFloat, y: CGFloat, length: CGFloat,
                       width: CGFloat, phase: CGFloat) {
        shards.append(IceShard(x: x, y: y, vx: 0, vy: 0,
                               length: length, width: width, phase: phase,
                               source: nil, layer: nil, rotation: 0, spin: 0))
    }

    /// A droplet shed by an arm icicle.
    func spawnArmDroplet(x: CGFloat, y: CGFloat, size: CGFloat) {
        droplets.append(Droplet(x: x, y: y, vy: 40, size: size))
    }

    /// Creates persistent icicle states for a window's bottom edge the first
    /// time it is seen, so the icicles can keep growing across frames.
    private func ensureIcicles(for ledge: Ledge) {
        guard ledge.kind != "bottom", ledge.windowNumber != nil, ledge.rect.width > 60 else { return }
        guard icicles[ledge.id] == nil else { return }
        // Icicles form only where snow is actually sitting on the ledge. Once
        // the pile has melted away they are left to thaw instead of reappearing.
        guard (piles[ledge.id] ?? 0) > 0.5 else { return }
        var state = UInt64(bitPattern: Int64(ledge.id.hashValue)) &* 0x9E3779B97F4A7C15
        var list: [IcicleState] = []
        // Keep icicles on the straight part of the bottom edge: a spike under
        // a rounded corner would hang in the air instead of under the window.
        let cornerInset = min(0.12, 14 / max(1, ledge.rect.width))
        let maxU = 1 - cornerInset
        var u: CGFloat = cornerInset + random(&state) * 0.02
        while u < maxU - 0.02 {
            // Squaring the gap makes the row irregular: tight clusters of two
            // or three spikes separated by the occasional wider bare stretch.
            let gap = random(&state)
            u += 0.006 + gap * gap * 0.045
            guard u < maxU else { break }
            // 0 in the middle of the usable edge, 1 at either end. `side` only
            // rises over the outer quarter or so of each half.
            let edge = abs(u - 0.5) / max(0.01, 0.5 - cornerInset)
            var side = min(1, max(0, (edge - 0.40) / 0.45))
            side = side * side * (3 - 2 * side)
            // Icicles cluster under both ends of the window; the stretch in
            // between only gets the occasional small one.
            guard random(&state) < 0.08 + side * 0.92 else { continue }
            // Thin spikes that hang straight down. Those under the ends grow
            // long and stout, the few in the middle stay short stubs.
            let reach = Double(random(&state))
            let maxLength = (3 + CGFloat(pow(reach, Double(2.2 - side * 1.1))) * (5 + side * 40)) * 0.75
            list.append(IcicleState(u: u,
                                    width: 2.0 + random(&state) * (1.2 + side * 4.4),
                                    length: 0,
                                    maxLength: maxLength,
                                    nextDrop: 3 + random(&state) * 12,
                                    phase: random(&state) * .pi * 2,
                                    vigor: 1 + side * 1.4))
        }
        icicles[ledge.id] = list
    }

    func refreshLedges(settings: SettingsStore) {
        let windows = WindowTracker.shared.currentWindows()
        var result: [Ledge] = []
        if settings.settleWindows || settings.settleWidgets {
            for window in windows {
                let kind = window.owner.contains("Widget") ? "widget" : "window"
                guard (kind == "window" && settings.settleWindows) || (kind == "widget" && settings.settleWidgets) else { continue }
                result.append(Ledge(id: "w\(window.id)", rect: window.frame, kind: kind, windowNumber: window.id))
            }
        }
        // `currentWindows` only reports on-screen windows. Keep a live window
        // that was dragged completely off-screen so its frozen snow survives
        // until it returns; closed, hidden and minimised windows still fall away.
        for old in ledges {
            guard let number = old.windowNumber,
                  !result.contains(where: { $0.windowNumber == number }),
                  (old.kind == "widget" && settings.settleWidgets)
                    || (old.kind != "widget" && settings.settleWindows),
                  let window = WindowTracker.shared.movedOffscreenWindow(number: number) else { continue }
            result.append(Ledge(id: old.id, rect: window.frame, kind: old.kind, windowNumber: number))
        }
        if settings.settleBottom {
            // The drift rests on a ledge's top edge, so the bottom ledge's
            // top edge is the snow line itself; the strip below it is off
            // screen and only keeps the rect non-empty.
            let bottom = ScreenGeometry.bottomEdgeY(dockAbove: settings.bottomAnchor == .dockAbove)
            result.append(Ledge(id: "bottom", rect: CGRect(x: 0, y: bottom,
                                                            width: ScreenGeometry.union.width, height: 6), kind: "bottom"))
        }
        // The menu-bar ledge is intentionally not created: snow hanging upside
        // down from the top edge of the screen looked wrong, so the top of the
        // screen no longer accumulates snow.
        if let override = dragOverride {
            if let index = result.firstIndex(where: { $0.windowNumber == override.number }) {
                result[index] = Ledge(id: result[index].id, rect: override.frame,
                                      kind: result[index].kind, windowNumber: override.number)
            } else if !result.contains(where: { $0.windowNumber == override.number }) {
                // A window being dragged can briefly drop out of the window
                // list. Keep its ledge alive from the mouse-derived frame so the
                // pile and icicles do not blink out mid-drag.
                result.append(Ledge(id: "w\(override.number)", rect: override.frame,
                                    kind: "window", windowNumber: override.number))
            }
        }
        // A window that was closed, minimized or otherwise left the screen
        // takes its ledge with it, so the snow that was lying on it falls.
        let live = Set(result.map { $0.id })
        var gone: [UInt32: UInt32?] = [:]
        for (index, old) in ledges.enumerated() {
            guard let number = old.windowNumber, !live.contains(old.id) else { continue }
            // What it leaves in the air keeps its place in the stack: right in
            // front of the nearest window that was behind it.
            let behind = ledges[(index + 1)...].first { $0.windowNumber != nil && live.contains($0.id) }?.windowNumber
            shedAll(from: old, layer: behind)
            gone.updateValue(behind, forKey: number)
        }
        if !gone.isEmpty {
            for i in clumps.indices {
                if let layer = clumps[i].layer, let next = gone[layer] { clumps[i].layer = next }
            }
            for i in shards.indices {
                if let layer = shards[i].layer, let next = gone[layer] { shards[i].layer = next }
            }
        }
        ledges = result
        // Forget the snow of windows that are gone, so an old pile cannot
        // reappear on a reused window number.
        piles = piles.filter { live.contains($0.key) }
        icicles = icicles.filter { live.contains($0.key) }
        fields = fields.filter { live.contains($0.key) }
        lastRects = lastRects.filter { live.contains($0.key) }
        lastScreenSpans = lastScreenSpans.filter { live.contains($0.key) }
        for ledge in result where piles[ledge.id] == nil { piles[ledge.id] = 0 }
        for ledge in result { trackResize(of: ledge) }
        for ledge in result { ensureIcicles(for: ledge) }
        for ledge in result { updateScreenVisibility(for: ledge) }
    }

    func resetFlakes(settings: SettingsStore) {
        let size = screenSize()
        let count = Int(60 + settings.amount * 460)
        var localSeed: UInt64 = UInt64(Date().timeIntervalSince1970) ^ 0x9E3779B97F4A7C15
        flakes = (0..<count).map { _ in
            makeFlake(x: random(&localSeed) * size.width,
                      y: random(&localSeed) * size.height,
                      settings: settings,
                      state: &localSeed)
        }
    }

    /// Builds a flake with its own size, fall speed and sway rhythm. Sizes stay
    /// in a narrow, small range (roughly 0.5–3 pt radius) so the snowfall reads
    /// as distant snow rather than large blobs.
    private func makeFlake(x: CGFloat, y: CGFloat, settings: SettingsStore,
                           state: inout UInt64) -> Flake {
        let depth = random(&state)
        let small = 0.5 + CGFloat(settings.smallestFlake) * 1.2
        let large = 1.2 + CGFloat(settings.largestFlake) * 3.0
        let radius = small + (large - small) * (0.3 + depth * 0.7) * (0.75 + random(&state) * 0.25)
        return Flake(x: x, y: y,
                     radius: radius,
                     speed: 9 + depth * 24 + CGFloat(settings.speed) * 58,
                     phase: random(&state) * .pi * 2,
                     depth: depth,
                     sway: 7 + random(&state) * 13,
                     swayRate: 0.45 + random(&state) * 1.15,
                     driftPhase: random(&state) * .pi * 2)
    }

    /// Advances every flake by `dt`. When `spawning` is true (snow is on) the
    /// population is topped up to the target count, flakes that leave the
    /// bottom wrap around to the top, and snow accumulates on ledges. When
    /// false (snow was stopped) nothing new is created: flakes already in the
    /// air simply keep falling and are removed once they pass the bottom.
    func tick(dt: TimeInterval, settings: SettingsStore, spawning: Bool) {
        let size = screenSize()
        let step = CGFloat(dt)

        if spawning {
            let target = Int(60 + settings.amount * 460)
            if flakes.count < target {
                var localSeed: UInt64 = UInt64(Date().timeIntervalSince1970) ^ UInt64(flakes.count &* 2654435761)
                for _ in 0..<min(12, target - flakes.count) {
                    flakes.append(makeFlake(x: random(&localSeed) * size.width,
                                            y: -10,
                                            settings: settings,
                                            state: &localSeed))
                }
            } else if flakes.count > target {
                flakes.removeLast(min(12, flakes.count - target))
            }
        }

        var windAmount = CGFloat(settings.wind) * 34
        switch settings.windDirection {
        case .left: windAmount = -windAmount
        case .right: break
        case .shifting:
            // Slowly swing between left and right.
            windAmount *= sin(CGFloat(Date().timeIntervalSince1970) * 0.18)
        }
        var surviving: [Flake] = []
        surviving.reserveCapacity(flakes.count)
        for index in flakes.indices {
            var flake = flakes[index]
            flake.phase += step * flake.swayRate
            flake.y += flake.speed * step
            // Two out-of-phase sines per flake: a slow wander plus a faster
            // swing, so each one drifts left and right on its own instead of
            // tracing the same rigid arc.
            let wander = sin(flake.phase) + sin(flake.phase * 0.43 + flake.driftPhase) * 0.55
            flake.x += (wander * flake.sway * (0.6 + flake.depth * 0.7)
                        + windAmount * (0.35 + flake.depth * 0.65)) * step
            if flake.x < -20 { flake.x = size.width + 10 }
            if flake.x > size.width + 20 { flake.x = -10 }
            if flake.y > size.height + 20 {
                if spawning {
                    // Recycle so the shower can continue indefinitely.
                    flake.y = -20 - CGFloat(index % 17) * 8
                    flake.x = CGFloat((index * 73) % Int(max(1, size.width)))
                    surviving.append(flake)
                }
                // Otherwise the flake has fallen away: drop it.
            } else {
                surviving.append(flake)
            }
        }
        flakes = surviving

        if spawning && settings.pilingEnabled {
            peakCheck -= dt
            let checkPeaks = peakCheck <= 0
            if checkPeaks { peakCheck = 1.2 }
            let scale = 0.62 + CGFloat(settings.depth) * 1.55
            for ledge in ledges {
                let current = piles[ledge.id, default: 0]
                // A thin dusting builds up first, then the drift thickens very
                // slowly (~0.08 pt/s) so the desktop changes gradually instead
                // of piling up in a few seconds.
                let rate: CGFloat = current < 4 ? 0.15 : 0.037
                // The bottom drift fills a little faster so the plow truck gets
                // to work sooner. Window and widget ledges keep their old pace.
                let bottomSpeed: CGFloat = ledge.kind == "bottom" ? 2.8 : 1
                let growth = step * (0.6 + CGFloat(settings.buildup) * 3.4) * rate * bottomSpeed
                let cap = Self.pileCap(settings: settings, bottom: ledge.kind == "bottom")
                if current + growth >= cap { fields[ledge.id]?.settle(growth) }
                piles[ledge.id] = min(cap, current + growth)
                if checkPeaks {
                    collapseEdges(on: ledge, cap: cap, scale: scale)
                    collapsePeak(on: ledge, cap: cap, scale: scale)
                }
            }
        }

        // Loose snow shed by a window falls straight down. The highest ledge
        // whose top edge it crosses catches it; there it bursts into a little
        // spray, and both the lump and the spray end up as extra snow where
        // they come to rest.
        if !clumps.isEmpty {
            let hasGround = ledges.contains { $0.kind == "bottom" }
            var airborne: [SnowClump] = []
            airborne.reserveCapacity(clumps.count)
            for clump in clumps {
                var c = clump
                let previousY = c.y
                if var slide = c.slide {
                    slide.elapsed += step
                    let t = min(1, slide.elapsed / slide.duration)
                    // A shallow outward parabola that becomes vertical at the
                    // edge, paired with a gently accelerating downward slide.
                    c.x = slide.startX + slide.side * slide.outward * (2 * t - t * t)
                    c.y = slide.startY + slide.drop * (0.55 * t + 0.45 * t * t)
                    if t < 1 {
                        c.slide = slide
                        airborne.append(c)
                        continue
                    }
                    c.slide = nil
                    c.vx = slide.side * (6 + random(&dynamicSeed) * 8)
                    c.vy = 20 + random(&dynamicSeed) * 30
                }
                c.vy += 1100 * step
                c.x += c.vx * step
                c.y += c.vy * step

                if let ledge = catchingLedge(x: c.x, fromY: previousY, toY: c.y,
                                             source: c.source, layer: c.layer) {
                    land(c, on: ledge, into: &airborne)
                } else if !hasGround, c.splashes, c.y >= size.height - 2 {
                    // No pile at the bottom of the screen to join: the lump
                    // bursts on the ground and its spray falls out of view.
                    _ = burst(c, atY: size.height - 2, layer: c.layer, into: &airborne)
                } else if c.y <= size.height + 20 {
                    airborne.append(c)
                }
            }
            clumps = airborne
        }

    }

    /// Melts accumulated snow. Falling flakes are handled by `tick`, which is
    /// still called while snow is off so they finish their fall naturally.
    /// Stopping the snow only stops new accumulation and thaws the settled
    /// snow slowly; it never clears it in one step.
    func melt(dt: TimeInterval, spawning: Bool) {
        // While it is snowing the pile must only grow: thawing it at the same
        // time used to cancel out the deliberately slow accumulation, which
        // left the ledges looking bare no matter how long the app ran.
        guard !spawning else { return }
        for key in piles.keys {
            piles[key, default: 0] = max(0, piles[key, default: 0] - CGFloat(dt) * 1.5)
        }
        for key in Array(fields.keys) {
            let depth = piles[key] ?? 0
            fields[key]?.melt(CGFloat(dt) * 1.5, depth: depth)
            // With nothing left on the ledge the next snowfall starts afresh.
            // Keep hidden markers even at zero depth so off-screen growth stays
            // frozen when the window comes back.
            if depth <= 0,
               !(fields[key]?.hasAnySnow ?? false),
               !(fields[key]?.hasHiddenColumns ?? false) {
                fields.removeValue(forKey: key)
                touched.insert(key)
            }
        }
    }

    /// Icicles grow only while fresh snow is still feeding them from the
    /// ledge above. Once the shower stops — or the pile on top has melted
    /// away — growth stops and the icicles slowly thaw, a little faster than
    /// they grew. An icicle that sheds a droplet also becomes shorter.
    func updateIcicles(dt: TimeInterval, settings: SettingsStore, spawning: Bool) {
        let step = CGFloat(dt)
        for (key, var list) in icicles {
            let ledge = ledges.first { $0.id == key }
            let hasSnowAbove = (piles[key] ?? 0) > 0.5
            let growing = spawning && settings.icicles && settings.pilingEnabled && hasSnowAbove
            // Growth and the small thaw while snowing share the same 1/3
            // scale, so the net extension speed is exactly one third.
            let growth = growing ? step * (0.18 + CGFloat(settings.buildup) * 0.36) / 3 : 0
            let thaw = step * (spawning ? 0.12 / 3 : 0.9)
            let melting = !growing
            let bottomSpans = ledge.map { localScreenSpans(for: $0, edgeY: $0.rect.maxY) } ?? []
            for i in list.indices {
                if let ledge = ledge {
                    let u = list[i].u * ledge.rect.width
                    if !bottomSpans.contains(where: { $0.contains(u) }) {
                        list[i].length = 0
                        list[i].collapseDelay = nil
                        continue
                    }
                }
                var readyToSnap = false
                if var wait = list[i].collapseDelay {
                    wait -= dt
                    if wait > 0 {
                        // Hold the full-length icicle steady: dripping or
                        // melting must not shorten it during its random delay.
                        list[i].collapseDelay = wait
                        continue
                    }
                    list[i].collapseDelay = nil
                    readyToSnap = true
                }

                if !readyToSnap {
                    list[i].length = max(0, min(list[i].maxLength,
                                                list[i].length + growth * list[i].vigor - thaw))

                    // Reaching full length starts an independent random hold.
                    // Short stubs in the middle of the edge never collapse.
                    if ledge != nil, list[i].maxLength >= 9,
                       list[i].length >= list[i].maxLength - 0.01 {
                        list[i].collapseDelay = 3 + random(&dynamicSeed) * 9
                        continue
                    }
                }

                // After the hold, the lower two thirds fall away and the stub
                // starts over as a fresh, differently shaped spike.
                if readyToSnap, let ledge = ledge, list[i].maxLength >= 9 {
                    let kept = list[i].length / 3
                    shards.append(IceShard(x: ledge.rect.minX + list[i].u * ledge.rect.width,
                                           y: ledge.rect.maxY + kept,
                                           vx: 0,
                                           vy: 0,
                                           length: list[i].length - kept,
                                           width: list[i].width * 0.62,
                                           phase: list[i].phase,
                                           source: ledge.windowNumber,
                                           layer: ledge.windowNumber,
                                           rotation: 0,
                                           spin: 0))
                    list[i].length = kept
                    list[i].phase = random(&dynamicSeed) * .pi * 2
                    list[i].nextDrop = 4 + random(&dynamicSeed) * 10
                    continue
                }

                guard (growing || melting), settings.dripping, let ledge = ledge,
                      list[i].length > 1.5 else { continue }
                list[i].nextDrop -= dt
                if list[i].nextDrop <= 0 {
                    // While melting the icicles shed small drops much more
                    // often, so thawing visibly drips instead of just shrinking.
                    list[i].nextDrop = growing
                        ? 5 + random(&dynamicSeed) * 18
                        : 1.2 + random(&dynamicSeed) * 3.6
                    if random(&dynamicSeed) < (growing ? 0.7 : 0.55) {
                        let shrink = growing
                            ? 2 + random(&dynamicSeed) * 5
                            : 0.7 + random(&dynamicSeed) * 1.6
                        list[i].length = max(0, list[i].length - shrink)
                        let x = ledge.rect.minX + list[i].u * ledge.rect.width
                        let y = ledge.rect.maxY + list[i].length
                        droplets.append(Droplet(x: x, y: y,
                                                vy: 30 + random(&dynamicSeed) * 50,
                                                size: growing
                                                    ? 2.2 + random(&dynamicSeed) * 1.6
                                                    : 1.1 + random(&dynamicSeed) * 1.1))
                    }
                }
            }
            // Zero-length stubs must survive while the snow above is still
            // feeding them, otherwise they are pruned before they can grow.
            // They are only cleaned up once growth has stopped.
            let remaining = growing ? list : list.filter { $0.length > 0.4 }
            if remaining.isEmpty { icicles.removeValue(forKey: key) } else { icicles[key] = remaining }
        }

        if !droplets.isEmpty {
            let height = screenSize().height
            droplets = droplets.compactMap { drop in
                var d = drop
                d.vy += 1100 * step
                d.y += d.vy * step
                return d.y < height + 20 ? d : nil
            }
        }

        // Snapped-off icicles drop tip first and shatter into a puff of ice
        // dust on the first ledge, or the ground, that they hit.
        if !shards.isEmpty {
            let ground = screenSize().height - 2
            var falling: [IceShard] = []
            falling.reserveCapacity(shards.count)
            for shard in shards {
                var s = shard
                let previousTip = s.y + s.length
                s.vy += 1100 * step
                s.x += s.vx * step
                s.y += s.vy * step
                s.rotation += s.spin * step
                let tip = s.y + s.length
                let ledge = catchingLedge(x: s.x, fromY: previousTip, toY: tip,
                                          source: s.source, layer: s.layer)
                guard ledge != nil || tip >= ground else {
                    falling.append(s)
                    continue
                }
                let impactY = ledge?.rect.minY ?? ground
                for _ in 0..<3 {
                    let side: CGFloat = random(&dynamicSeed) < 0.5 ? -1 : 1
                    clumps.append(SnowClump(x: s.x,
                                            y: impactY - 1.5,
                                            vx: side * (20 + random(&dynamicSeed) * 70),
                                            vy: -(60 + random(&dynamicSeed) * 100),
                                            volume: 0.1,
                                            splashes: false,
                                            source: nil,
                                            layer: ledge?.windowNumber ?? s.layer,
                                            shape: random(&dynamicSeed)))
                }
            }
            shards = falling
        }
    }

    /// Shakes a share of a window's settled snow loose as the same soft lumps
    /// used by automatic peak collapse. Any visible amount can shed: a light
    /// gesture releases a little, while a fast or wide flick can clear it all.
    /// The drag direction biases the initial arc; drawing, z-order, landing
    /// spray and deposited volume all use the shared clump path. Icicles use
    /// the same gesture but their own release speed: faster drags detach more,
    /// and thicker ice resists longer.
    func shake(windowNumber: UInt32?, direction: CGFloat, speed: CGFloat,
               force: CGFloat, iciclesEnabled: Bool) {
        guard let number = windowNumber, number > 0 else { return }
        let key = "w\(number)"
        let depth = piles[key] ?? 0
        guard let ledge = ledges.first(where: { $0.id == key }) else { return }
        var field = fields[key] ?? SnowField(refSpan: ledge.rect.width)

        // Ice can outlive the snow above it, and loose snow can remain after
        // the regular drift is gone, so neither case should block a shake.
        guard depth > 0 || field.looseVolume > 0 else {
            if iciclesEnabled { shakeIcicles(on: ledge, direction: direction, speed: speed) }
            return
        }

        let strength = min(1, max(0, force))
        let shedFraction = 0.12 + 0.88 * pow(strength, 1.25)
        let keepFraction = 1 - shedFraction
        let remaining = depth * keepFraction
        let before = field
        field.scale(by: keepFraction)
        piles[key] = remaining
        fields[key] = field
        touched.insert(key)

        let lo = field.offset
        let centre = lo + ledge.rect.width / 2
        let visibleSpans = ScreenGeometry.onScreenEdgeSpans(for: ledge.rect, edgeY: ledge.rect.minY)
        let strips = min(160, max(1, Int((ledge.rect.width / 7).rounded(.up))))
        let stripWidth = ledge.rect.width / CGFloat(strips)
        for strip in 0..<strips {
            let p0 = lo + CGFloat(strip) * stripWidth
            let steps = max(1, Int(stripWidth.rounded(.up)))
            let dp = stripWidth / CGFloat(steps)
            var volume: CGFloat = 0
            var tallest: CGFloat = 0
            for step in 0..<steps {
                let p = p0 + (CGFloat(step) + 0.5) * dp
                let mass = SnowPileRenderer.massFactor(ledge: ledge, refSpan: field.refSpan, at: p)
                let oldHeight = before.baseDepth(depth, at: p) * mass + before.looseDepth(at: p)
                let newHeight = field.baseDepth(remaining, at: p) * mass + field.looseDepth(at: p)
                let lost = max(0, oldHeight - newHeight)
                volume += lost * dp
                tallest = max(tallest, lost)
            }
            guard volume > 0.01 else { continue }

            let q = p0 + stripWidth / 2
            let snowX = ledge.rect.minX + q - field.offset
            guard visibleSpans.contains(where: { $0.contains(snowX) }) else { continue }
            let side: CGFloat = q < centre ? -1 : 1
            clumps.append(SnowClump(x: snowX,
                                    y: ledge.rect.minY - 1 - random(&dynamicSeed) * min(10, tallest * 0.5),
                                    vx: direction * (25 + random(&dynamicSeed) * 75)
                                        + side * (10 + random(&dynamicSeed) * 35),
                                    vy: -(25 + random(&dynamicSeed) * 95),
                                    volume: volume,
                                    splashes: true,
                                    source: number,
                                    layer: number,
                                    shape: random(&dynamicSeed)))
        }
        if iciclesEnabled { shakeIcicles(on: ledge, direction: direction, speed: speed) }
    }

    /// Lifts the snow off a stretch of ledge and returns its volume without
    /// throwing any of it into the air. A growing snowball swallows what it
    /// rolls over this way.
    @discardableResult
    func takeSnow(ledgeID: String, from a: CGFloat, to b: CGFloat) -> CGFloat {
        guard let ledge = ledges.first(where: { $0.id == ledgeID }) else { return 0 }
        let width = ledge.rect.maxX - ledge.rect.minX
        let low = max(0, min(a, b))
        let high = min(width, max(a, b))
        guard high - low > 0.5 else { return 0 }
        let depth = piles[ledgeID] ?? 0
        guard depth > 0.05 else { return 0 }
        var field = fields[ledgeID] ?? SnowField(refSpan: max(1, width))
        let p0 = field.offset + low
        let p1 = field.offset + high
        let baseAmount = max(0, field.baseDepth(depth, at: (p0 + p1) / 2))
        let loose = field.takeLoose(from: p0, to: p1)
        let volume = loose + baseAmount * (high - low)
        field.uncover(from: p0, to: p1, depth: depth)
        fields[ledgeID] = field
        return volume
    }

    /// Shoves the drift off a window where a snowman slides along its edge.
    /// The swept stretch is left bare and the snow spills past the window.
    func plowSnow(ledgeID: String, from a: CGFloat, to b: CGFloat,
                  windowNumber: UInt32, direction: CGFloat) {
        guard let ledge = ledges.first(where: { $0.id == ledgeID }) else { return }
        let width = ledge.rect.maxX - ledge.rect.minX
        let low = max(0, min(a, b))
        let high = min(width, max(a, b))
        guard high - low > 0.5 else { return }
        let depth = piles[ledgeID] ?? 0
        guard depth > 0.05 else { return }
        var field = fields[ledgeID] ?? SnowField(refSpan: max(1, width))
        let p0 = field.offset + low
        let p1 = field.offset + high
        let baseAmount = max(0, field.baseDepth(depth, at: (p0 + p1) / 2))
        let loose = field.takeLoose(from: p0, to: p1)
        let volume = loose + baseAmount * (high - low)
        field.uncover(from: p0, to: p1, depth: depth)
        fields[ledgeID] = field
        guard volume > 0.6 else { return }
        let count = min(20, max(3, Int(volume / 40)))
        let each = volume / CGFloat(count)
        let originX = ledge.rect.minX + ScreenGeometry.unionTopLeft.minX
        let edgeY = ledge.rect.minY + ScreenGeometry.unionTopLeft.minY
        for i in 0..<count {
            let u = (CGFloat(i) + 0.5) / CGFloat(count)
            clumps.append(SnowClump(
                x: originX + low + (high - low) * u,
                y: edgeY - 1,
                vx: direction * (20 + random(&dynamicSeed) * 70)
                    + (random(&dynamicSeed) - 0.5) * 26,
                vy: -(30 + random(&dynamicSeed) * 70),
                volume: each,
                splashes: false,
                source: windowNumber,
                layer: nil,
                shape: random(&dynamicSeed)))
        }
    }

    /// Kicks up snow where a snowman lands: a burst of small lumps thrown out
    /// to both sides. On a window the spray is not caught by that same window,
    /// so it cascades on down the screen; on the ground it settles back into
    /// the pile.
    func splashAtLanding(x: CGFloat, y: CGFloat, windowNumber: UInt32?) {
        let count = 10
        for index in 0..<count {
            let side: CGFloat = index % 2 == 0 ? -1 : 1
            clumps.append(SnowClump(x: x + side * random(&dynamicSeed) * 5,
                                    y: y - 1.5,
                                    vx: side * (35 + random(&dynamicSeed) * 120),
                                    vy: -(80 + random(&dynamicSeed) * 170),
                                    volume: 8 + random(&dynamicSeed) * 12,
                                    splashes: false,
                                    source: windowNumber,
                                    layer: nil,
                                    shape: random(&dynamicSeed)))
        }
    }

    /// Throws a small amount of snow into the air from an arbitrary point (the
    /// snow resting on a snowman's arm). It follows the ordinary clump physics:
    /// it is drawn above everything, bursts where it lands and adds its volume
    /// to that ledge.
    func flingSnow(x: CGFloat, y: CGFloat, volume: CGFloat,
                   direction: CGFloat, side: CGFloat) {
        guard volume > 0.4 else { return }
        clumps.append(SnowClump(x: x,
                                y: y,
                                vx: direction * (30 + random(&dynamicSeed) * 70)
                                    + side * (10 + random(&dynamicSeed) * 25),
                                vy: -(30 + random(&dynamicSeed) * 80),
                                volume: volume,
                                splashes: true,
                                source: nil,
                                layer: nil,
                                shape: random(&dynamicSeed)))
    }

    /// Where a rolled snowball bursts against the bottom of the screen. The
    /// snow is added to the drift straight away so the new mound is plainly
    /// visible, while a spray of clumps carries part of the same volume back
    /// up for the burst. The volume is not split in two: what the spray brings
    /// down is counted out of the mound's share, so the drift gains exactly the
    /// amount asked for.
    func burstSnowball(x: CGFloat, volume: CGFloat, diameter: CGFloat) {
        guard volume > 0.5,
              let ledge = ledges.first(where: { $0.kind == "bottom" }) else { return }
        let sprayShare = min(volume * 0.35, 30 + diameter * 2.2)
        let resting = max(0, volume - sprayShare)
        var field = fields[ledge.id] ?? SnowField(refSpan: ledge.rect.width)
        let lo = field.offset
        field.deposit(resting,
                      at: lo + x - ledge.rect.minX,
                      spread: 9 + diameter * 0.3,
                      from: lo,
                      to: lo + ledge.rect.width)
        fields[ledge.id] = field
        touched.insert(ledge.id)

        let count = 8
        for index in 0..<count {
            let side: CGFloat = index % 2 == 0 ? -1 : 1
            clumps.append(SnowClump(x: x + (random(&dynamicSeed) - 0.5) * 6,
                                    y: ledge.rect.minY - 2,
                                    vx: side * (35 + random(&dynamicSeed) * 110),
                                    vy: -(120 + random(&dynamicSeed) * 150),
                                    volume: sprayShare / CGFloat(count),
                                    splashes: false,
                                    source: nil,
                                    layer: nil,
                                    shape: random(&dynamicSeed)))
        }
    }

    /// Releases whole icicles into the existing shard path. Resistance grows
    /// with the visible base width and a little with length; above each threshold
    /// the chance rises with pointer speed until release is certain. Detached
    /// states reset to zero so they can regrow while snow is still falling.
    private func shakeIcicles(on ledge: Ledge, direction: CGFloat, speed: CGFloat) {
        guard speed > 0, var list = icicles[ledge.id], !list.isEmpty else { return }
        var remaining: [IcicleState] = []
        remaining.reserveCapacity(list.count)
        for var icicle in list {
            guard icicle.length > 1.5 else {
                remaining.append(icicle)
                continue
            }

            let grown = min(1, icicle.length / max(1, icicle.maxLength))
            let visibleWidth = icicle.width * (0.5 + 0.5 * grown)
            let resistance = (650 + visibleWidth * 650 + icicle.length * 4)
                * (0.85 + random(&dynamicSeed) * 0.3)
            let chance = min(1, max(0, (speed - resistance) / 2400))
            guard chance > 0, random(&dynamicSeed) < chance else {
                remaining.append(icicle)
                continue
            }

            let side: CGFloat = icicle.u < 0.5 ? -1 : 1
            let launch = min(440, 80 + speed * 0.06)
            shards.append(IceShard(x: ledge.rect.minX + icicle.u * ledge.rect.width,
                                   y: ledge.rect.maxY,
                                   vx: direction * launch * (0.7 + random(&dynamicSeed) * 0.3)
                                       + side * (15 + random(&dynamicSeed) * 35),
                                   vy: -(45 + random(&dynamicSeed) * 110),
                                   length: icicle.length,
                                   width: visibleWidth,
                                   phase: icicle.phase,
                                   source: ledge.windowNumber,
                                   layer: ledge.windowNumber,
                                   rotation: direction * (8 + random(&dynamicSeed) * 14),
                                   spin: direction * (110 + random(&dynamicSeed) * 180) + side * 30))
            icicle.length = 0
            icicle.phase = random(&dynamicSeed) * .pi * 2
            icicle.nextDrop = 4 + random(&dynamicSeed) * 10
            icicle.collapseDelay = nil
            remaining.append(icicle)
        }
        icicles[ledge.id] = remaining
    }

    func clear() {
        flakes = []
        clumps = []
        droplets = []
        shards = []
        piles = [:]
        fields = [:]
        icicles = [:]
        lastRects = [:]
        lastScreenSpans = [:]
        touched = []
        dragOverride = nil
    }
}
