import Foundation
import AppKit

// MARK: - Screen geometry (global top-left coordinates)

enum ScreenGeometry {
    static var union: CGRect {
        NSScreen.screens.reduce(CGRect.zero) { $0.union($1.frame) }
    }

    /// CGWindowList returns bounds in the global display space whose origin is
    /// the top-left of the primary display. Every point stored by this app
    /// (flakes, ledges, decorations) is relative to the top-left of the screen
    /// union instead. Use this to convert between the two.
    static var unionTopLeft: CGRect {
        let total = union
        let primaryHeight = NSScreen.screens.first?.frame.height ?? total.height
        return CGRect(x: total.minX,
                      y: primaryHeight - total.maxY,
                      width: total.width,
                      height: total.height)
    }

    static func topLeftFrame(of screen: NSScreen) -> CGRect {
        let total = union
        let f = screen.frame
        return CGRect(x: f.minX - total.minX,
                      y: total.maxY - f.maxY,
                      width: f.width,
                      height: f.height)
    }

    /// Horizontal intervals of `rect` whose edge at `edgeY` lies on a physical
    /// display. Unlike `union`, this excludes gaps between arranged displays.
    static func onScreenEdgeSpans(for rect: CGRect, edgeY: CGFloat) -> [Range<CGFloat>] {
        var spans: [Range<CGFloat>] = []
        for screen in NSScreen.screens {
            let frame = topLeftFrame(of: screen)
            guard edgeY >= frame.minY, edgeY <= frame.maxY else { continue }
            let lo = max(rect.minX, frame.minX)
            let hi = min(rect.maxX, frame.maxX)
            if hi > lo { spans.append(lo..<hi) }
        }
        return spans.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// Y of the bottom snow line in union top-left space, where the drift's
    /// base rests. With `dockAbove` the line sits on top of a bottom-docked
    /// Dock instead of the screen edge; an auto-hidden or side-docked Dock
    /// leaves the line at the edge.
    static func bottomEdgeY(dockAbove: Bool) -> CGFloat {
        guard dockAbove else { return union.height }
        for screen in NSScreen.screens {
            let dockHeight = screen.visibleFrame.minY - screen.frame.minY
            if dockHeight > 1 { return union.maxY - screen.visibleFrame.minY }
        }
        return union.height
    }

    /// True when a union-top-left point lies on an actual display, not merely
    /// inside the bounding rectangle that encloses all displays.
    static func isOnScreen(_ point: CGPoint) -> Bool {
        let appKit = appKitPoint(forTopLeft: point)
        return NSScreen.screens.contains { $0.frame.contains(appKit) }
    }

    /// True when any part of a union-top-left rectangle overlaps a physical
    /// display, rather than merely the bounding rectangle around all displays.
    static func intersectsPhysicalScreens(_ rect: CGRect) -> Bool {
        NSScreen.screens.contains { topLeftFrame(of: $0).intersects(rect) }
    }

    static func screenIndex(forScreenContaining point: CGPoint) -> Int {
        for (index, screen) in NSScreen.screens.enumerated() {
            if screen.frame.contains(point) { return index }
        }
        return 0
    }

    static func localPoint(_ globalTopLeft: CGPoint, in screen: NSScreen) -> CGPoint {
        let frame = topLeftFrame(of: screen)
        return CGPoint(x: globalTopLeft.x - frame.minX, y: globalTopLeft.y - frame.minY)
    }

    /// Converts a point in our union-top-left space to the bottom-left
    /// AppKit/Cocoa screen coordinates used by NSWindow.setFrameOrigin.
    static func appKitOrigin(forTopLeft point: CGPoint, size: CGSize) -> CGPoint {
        let origin = unionTopLeft.origin
        let primaryHeight = NSScreen.screens.first?.frame.height ?? union.height
        return CGPoint(x: point.x + origin.x,
                       y: primaryHeight - point.y - origin.y - size.height)
    }

    /// Inverse of `appKitOrigin(forTopLeft:size:)`: converts an AppKit screen
    /// frame back into the top-left union space.
    static func topLeftOrigin(ofAppKitFrame frame: CGRect) -> CGPoint {
        let origin = unionTopLeft.origin
        let primaryHeight = NSScreen.screens.first?.frame.height ?? union.height
        return CGPoint(x: frame.minX - origin.x,
                       y: primaryHeight - frame.maxY - origin.y)
    }

    static func appKitPoint(forTopLeft point: CGPoint) -> CGPoint {
        let origin = unionTopLeft.origin
        let primaryHeight = NSScreen.screens.first?.frame.height ?? union.height
        return CGPoint(x: point.x + origin.x,
                       y: primaryHeight - point.y - origin.y)
    }

    /// Y of the usable top edge (just below the menu bar) for the screen that
    /// contains a point, expressed in our union-top-left space. Snow drawn
    /// above this line would be hidden behind the menu bar.
    static func usableTopY(forTopLeft point: CGPoint) -> CGFloat {
        let appKit = appKitPoint(forTopLeft: point)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(appKit) }) ?? NSScreen.main else {
            return 0
        }
        let frame = topLeftFrame(of: screen)
        let inset = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        return frame.minY + inset
    }
}

// MARK: - Snowman metrics

/// The canonical proportions of a snowman: the single source of truth for
/// rendering, hit-testing and the snow that settles on the arms. Every value is
/// a multiple of the snowman's base height `h`, measured from the item's anchor
/// point with y growing downwards.
enum SnowmanMetrics {
    static let baseHeight: CGFloat = 120

    static func height(scale: Double) -> CGFloat {
        baseHeight * CGFloat(scale)
    }

    struct Part {
        var x: CGFloat
        var y: CGFloat
        var height: CGFloat
        var widthScale: CGFloat = 1
        var rotation: CGFloat = 0
        var flipped: Bool = false
    }

    struct Arm {
        var x: CGFloat
        var y: CGFloat
        var height: CGFloat
        var rotation: CGFloat
        var flipped: Bool
    }

    /// Arms sit behind the snowballs: the cut ends tuck into the middle ball
    /// and both forked tips are tilted upwards.
    static let arms: [Arm] = [
        Arm(x: -0.295, y: -0.06, height: 0.34, rotation: -22, flipped: true),
        Arm(x: 0.295, y: -0.06, height: 0.34, rotation: -22, flipped: false)
    ]

    /// Snow on an arm, in units of the arm image's own height: a soft band
    /// hugging the upper side of the stick.
    enum ArmSnow {
        static let startX: CGFloat = -0.30
        /// Reaches the forked, upward tip of the stick.
        static let endX: CGFloat = 0.46
        /// Sits inside the top edge of the stick, so even a thin dusting stays
        /// in contact instead of floating above it.
        static let baseY: CGFloat = -0.04
        static let minThickness: CGFloat = 0.03
        static let maxThickness: CGFloat = 0.16
    }

    static let bottomBall = Part(x: 0, y: 0.30, height: 0.522, widthScale: 1 / 0.9)
    static let middleBall = Part(x: 0, y: -0.025, height: 0.43)
    static let headBall = Part(x: 0, y: -0.255, height: 0.32)

    static let topHat = Part(x: 0.015, y: -0.473, height: 0.355)
    static let alternateHats: [(name: String, part: Part)] = [
        ("snowman-santa-hat", Part(x: 0.015, y: -0.440, height: 0.238)),
        ("snowman-beanie", Part(x: 0.015, y: -0.465, height: 0.280)),
        ("snowman-bucket", Part(x: 0.015, y: -0.459, height: 0.260)),
        ("snowman-earmuffs", Part(x: 0.015, y: -0.450, height: 0.240))
    ]

    static let eyeHeight: CGFloat = 0.026
    static let eyeOffsets: [CGPoint] = [
        CGPoint(x: -0.060, y: -0.300),
        CGPoint(x: 0.060, y: -0.300)
    ]
    static let mouthHeight: CGFloat = 0.009
    /// A smile: the middle of the mouth sits lower than its corners.
    static let mouthOffsets: [CGPoint] = [
        CGPoint(x: -0.040, y: -0.222),
        CGPoint(x: -0.020, y: -0.213),
        CGPoint(x: 0, y: -0.209),
        CGPoint(x: 0.020, y: -0.213),
        CGPoint(x: 0.040, y: -0.222)
    ]
    static let buttonHeight: CGFloat = 0.030
    static let buttonOffsets: [CGPoint] = [
        CGPoint(x: 0, y: -0.015),
        CGPoint(x: 0, y: 0.040)
    ]

    static let carrotNose = Part(x: 0.005, y: -0.268, height: 0.075)
    static let carrot = Part(x: 0.015, y: -0.268, height: 0.09)
    static let scarf = Part(x: 0.005, y: -0.075, height: 0.22, widthScale: 1.38)
    static let bowtie = Part(x: 0, y: -0.10, height: 0.26)
    static let mittenHeight: CGFloat = 0.12
    static let mittenOffsets: [CGPoint] = [
        CGPoint(x: -0.465, y: -0.135),
        CGPoint(x: 0.465, y: -0.14)
    ]
    /// Gloves lean outwards along the branches, one mirrored on each side.
    static let mittenAngles: [CGFloat] = [68, -68]

    static let extraPartHeight: CGFloat = 0.12
    static let extraColumns = 4
    static let extraGridStepX: CGFloat = 0.18
    static let extraGridStartY: CGFloat = -0.12
    static let extraGridStepY: CGFloat = 0.16

    /// Distance from the anchor point down to the visible bottom of the bottom
    /// snowball (its alpha ends at ~92% of the drawn square).
    static let feetOffset: CGFloat = 0.519
    /// Distance from the anchor point up to the visible top of the figure,
    /// including the tallest hat. Used to keep a standing snowman on screen.
    static let topOffset: CGFloat = 0.60

    /// A two-snowball snowman is the standard figure with its bottom ball
    /// left off: every part above keeps the standard anchors, only the feet
    /// move up to the underside of the middle ball.
    enum TwoBall {
        /// Visible bottom of the middle ball, in units of h.
        static let feetOffset: CGFloat = middleBall.y + middleBall.height * 0.92 / 2
        /// Part scale for a lower ball of `diameter` points.
        static func scale(ballDiameter: CGFloat) -> Double {
            Double(ballDiameter / (middleBall.height * 0.92 * baseHeight))
        }
    }

    /// Feet offset in units of h for a snowman build.
    static func footOffset(_ variant: String?) -> CGFloat {
        variant == "twoBall" ? TwoBall.feetOffset : feetOffset
    }

    /// Which appearance a snowman wears: the santa hat reads as the female
    /// build and the red-banded top hat as the male one.
    static func appearance(isMale: Bool) -> [String] {
        [isMale ? "snowman-tophat" : "snowman-santa-hat",
         "snowman-scarf", "snowman-carrot-nose", "snowman-coal"]
    }

    /// The top hat keeps the artwork's size; soft hats are drawn a size up.
    static let topHatScale: CGFloat = 1
    static let softHatScale: CGFloat = 1.15

    /// Offset from the snowman's anchor point to the underside of one arm at
    /// `u` along the snow-covered stretch. The point is mirrored and rotated
    /// exactly like the arm image, so icicles hang from the stick itself.
    static func armIcicleAnchor(arm index: Int, u: CGFloat, height h: CGFloat) -> CGPoint {
        let arm = arms[min(max(index, 0), arms.count - 1)]
        let s = arm.height * h
        let units = ArmSnow.startX + u * (ArmSnow.endX - ArmSnow.startX)
        let localX = units * s
        // Sit on the wood itself: a fixed offset left the spikes floating
        // below the tapering stick, worst under the thin forked ends.
        let localY = (armLowerEdge(units) + 0.004) * s
        let mirror: CGFloat = arm.flipped ? -1 : 1
        let angle = arm.rotation * .pi / 180
        // The arm image is rotated first and only then mirrored horizontally,
        // which is how the drawing transform composes. Mirroring before the
        // rotation would send the left arm's icicles downhill outwards.
        let rx = localX * cos(angle) - localY * sin(angle)
        let ry = localX * sin(angle) + localY * cos(angle)
        return CGPoint(x: arm.x * h + rx * mirror, y: arm.y * h + ry)
    }

    /// Visible lower edge of the stick inside the arm image, in units of the
    /// arm image's own height, sampled from the artwork's alpha along the
    /// snow-covered stretch. Icicles hang from this contour.
    static func armLowerEdge(_ x: CGFloat) -> CGFloat {
        let xs: [CGFloat] = [-0.32, -0.28, -0.25, -0.21, -0.17, -0.13, -0.09,
                             -0.05, -0.01, 0.03, 0.07, 0.10, 0.14, 0.18, 0.22,
                             0.26, 0.30, 0.34, 0.38, 0.42, 0.46]
        let ys: [CGFloat] = [0.027, 0.041, 0.059, 0.047, 0.045, 0.041, 0.039,
                             0.041, 0.029, 0.027, 0.027, 0.018, 0.023, 0.029,
                             0.033, 0.025, 0.023, 0.043, 0.066, 0.080, 0.082]
        if x <= xs[0] { return ys[0] }
        for i in 1..<xs.count where x <= xs[i] {
            let t = (x - xs[i - 1]) / (xs[i] - xs[i - 1])
            return ys[i - 1] + (ys[i] - ys[i - 1]) * t
        }
        return ys[ys.count - 1]
    }

    /// Bounds of the whole figure, including hat and arms, for mouse input.
    static func hitRect(center: CGPoint, height h: CGFloat) -> CGRect {
        CGRect(x: center.x - 0.60 * h,
               y: center.y - 0.60 * h,
               width: 1.20 * h,
               height: 1.26 * h)
    }
}

// MARK: - Art lookup

enum Art {
    static func image(_ name: String) -> NSImage? {
        let hasExtension = name.hasSuffix(".png") || name.hasSuffix(".jpg")
        let candidates = hasExtension ? [name] : [name + ".png", name + ".jpg"]
        // Xcode copies the Resources folder reference as a subdirectory inside
        // Contents/Resources, so search both locations.
        var directories: [URL] = []
        if let root = Bundle.main.resourceURL {
            directories.append(root)
            directories.append(root.appendingPathComponent("Resources", isDirectory: true))
        }
        for candidate in candidates {
            let base = (candidate as NSString).deletingPathExtension
            let ext = (candidate as NSString).pathExtension
            for directory in directories {
                let url = directory.appendingPathComponent(base).appendingPathExtension(ext)
                if let image = NSImage(contentsOf: url) { return image }
            }
            if let path = Bundle.main.path(forResource: base, ofType: ext),
               let image = NSImage(contentsOfFile: path) {
                return image
            }
        }
        return NSImage(named: name)
    }

    /// Locates a resource file in either the bundle root or the nested
    /// `Resources` directory created by the folder reference in Xcode.
    static func resourceURL(_ name: String) -> URL? {
        let hasExtension = name.hasSuffix(".png") || name.hasSuffix(".jpg") || name.hasSuffix(".gif")
        let candidates = hasExtension ? [name] : [name + ".jpg", name + ".png"]
        var directories: [URL] = []
        if let root = Bundle.main.resourceURL {
            directories.append(root)
            directories.append(root.appendingPathComponent("Resources", isDirectory: true))
        }
        for candidate in candidates {
            let base = (candidate as NSString).deletingPathExtension
            let ext = (candidate as NSString).pathExtension
            for directory in directories {
                let url = directory.appendingPathComponent(base).appendingPathExtension(ext)
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
            if let path = Bundle.main.path(forResource: base, ofType: ext) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    static func thumbnail(for base: String) -> NSImage? {
        image("wallpaper-thumb-" + base)
    }

    static func fullWallpaper(for base: String) -> NSImage? {
        image("wallpaper-" + base + ".jpg")
    }

    static func mask(for base: String) -> NSImage? {
        image("wallpaper-mask-" + base + ".png")
    }
}

// MARK: - Named wallpapers

struct Wallpaper: Identifiable, Hashable {
    var id: String { base }
    let base: String
    let title: String

    static let all: [Wallpaper] = [
        Wallpaper(base: "01-village", title: "圣诞小镇"),
        Wallpaper(base: "02-cabin", title: "森林小屋"),
        Wallpaper(base: "03-tree-clearing", title: "林间空地的树"),
        Wallpaper(base: "04-skating-pond", title: "溜冰池"),
        Wallpaper(base: "05-mountain-dusk", title: "山间黄昏"),
        Wallpaper(base: "06-window", title: "窗"),
        Wallpaper(base: "07-lamplit-street", title: "灯火街道"),
        Wallpaper(base: "08-sleigh-moon", title: "月下雪橇"),
        Wallpaper(base: "11-window-view", title: "透过窗户"),
        Wallpaper(base: "16-stone-library", title: "石头图书馆"),
        Wallpaper(base: "17-city-loft", title: "城市阁楼"),
        Wallpaper(base: "18-sleeper-train", title: "卧铺列车"),
        Wallpaper(base: "19-snow-garden", title: "雪中花园"),
        Wallpaper(base: "24-paris-apartment", title: "巴黎公寓"),
        Wallpaper(base: "25-red-square", title: "红场"),
        Wallpaper(base: "26-new-york", title: "纽约"),
        Wallpaper(base: "27-zermatt", title: "采尔马特"),
        Wallpaper(base: "28-prague", title: "布拉格"),
        Wallpaper(base: "29-quebec", title: "魁北克"),
        Wallpaper(base: "30-edinburgh", title: "爱丁堡"),
        Wallpaper(base: "31-london", title: "伦敦"),
        Wallpaper(base: "32-vienna", title: "维也纳"),
        Wallpaper(base: "33-copenhagen", title: "哥本哈根"),
        Wallpaper(base: "34-kyoto", title: "京都"),
        Wallpaper(base: "35-banff", title: "班夫"),
        Wallpaper(base: "36-lapland", title: "拉普兰"),
        Wallpaper(base: "37-neuschwanstein", title: "新天鹅堡"),
        Wallpaper(base: "38-venice", title: "威尼斯"),
        Wallpaper(base: "39-budapest", title: "布达佩斯"),
        Wallpaper(base: "40-strasbourg", title: "斯特拉斯堡"),
        Wallpaper(base: "41-stockholm", title: "斯德哥尔摩"),
    ]

    /// Snowy outdoor scenes (bases 01–08).
    static let snowyScenes: [Wallpaper] = all.filter {
        guard let n = Int($0.base.prefix(2)) else { return false }
        return n >= 1 && n <= 8
    }

    /// Views looking out through a window (all other bases).
    static let windowViews: [Wallpaper] = all.filter {
        guard let n = Int($0.base.prefix(2)) else { return true }
        return n > 8
    }
}

// MARK: - Decoration catalogue

enum DecorationKind: String, CaseIterable, Identifiable {
    case present, candyCane, gingerbread, lantern, reindeer, sled
    case stocking, mistletoe, holly, bells, wreath
    case tree, decoratedTree, snowman, snowball

    var id: String { rawValue }

    var title: String {
        switch self {
        case .present: return "礼物"
        case .candyCane: return "拐杖糖"
        case .gingerbread: return "姜饼人"
        case .lantern: return "灯笼"
        case .reindeer: return "驯鹿"
        case .sled: return "雪橇"
        case .stocking: return "圣诞袜"
        case .mistletoe: return "槲寄生"
        case .holly: return "冬青"
        case .bells: return "铃铛"
        case .wreath: return "花环"
        case .tree: return "圣诞树"
        case .decoratedTree: return "装饰好的树"
        case .snowman: return "雪人"
        case .snowball: return "雪球"
        }
    }

    var imageName: String {
        switch self {
        case .present: return "ornament-present"
        case .candyCane: return "ornament-candycane"
        case .gingerbread: return "ornament-gingerbread"
        case .lantern: return "ornament-lantern"
        case .reindeer: return "ornament-reindeer"
        case .sled: return "ornament-sled"
        case .stocking: return "ornament-stocking"
        case .mistletoe: return "ornament-mistletoe"
        case .holly: return "ornament-holly"
        case .bells: return "ornament-bells"
        case .wreath: return "wreath"
        case .tree, .decoratedTree: return "tree"
        case .snowman: return "snowman-ball-1"
        case .snowball: return "snowman-ball-3"
        }
    }
}

enum Ornament: String, CaseIterable, Identifiable {
    case bauble, star, angel, candyCane, bell, bow, snowflake
    case icicle, gingerbread, present, pinecone

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bauble: return "彩球"
        case .star: return "星星"
        case .angel: return "天使"
        case .candyCane: return "拐杖糖"
        case .bell: return "铃铛"
        case .bow: return "蝴蝶结"
        case .snowflake: return "雪花"
        case .icicle: return "冰柱"
        case .gingerbread: return "姜饼人"
        case .present: return "礼物"
        case .pinecone: return "松果"
        }
    }

    var imageName: String {
        switch self {
        case .bauble: return "ornament-bauble"
        case .star: return "ornament-star"
        case .angel: return "ornament-angel"
        case .candyCane: return "ornament-candycane"
        case .bell: return "ornament-bell"
        case .bow: return "ornament-bow"
        case .snowflake: return "ornament-snowflake"
        case .icicle: return "ornament-icicle"
        case .gingerbread: return "ornament-gingerbread"
        case .present: return "ornament-present"
        case .pinecone: return "snowman-pinecone"
        }
    }
}

enum SnowmanPart: String, CaseIterable, Identifiable {
    case snowball, topHat, beanie, santaHat, earmuffs, bucket, scarf
    case mitten, bowtie, coal, rock, carrot, stick, pinecone, pipe, broom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .snowball: return "雪球"
        case .topHat: return "礼帽"
        case .beanie: return "针织帽"
        case .santaHat: return "圣诞帽"
        case .earmuffs: return "耳罩"
        case .bucket: return "水桶"
        case .scarf: return "围巾"
        case .mitten: return "手套"
        case .bowtie: return "领结"
        case .coal: return "煤块"
        case .rock: return "石头"
        case .carrot: return "胡萝卜"
        case .stick: return "树枝"
        case .pinecone: return "松果"
        case .pipe: return "烟斗"
        case .broom: return "扫帚"
        }
    }

    var imageName: String {
        switch self {
        case .snowball: return "snowman-ball-1"
        case .topHat: return "snowman-tophat"
        case .beanie: return "snowman-beanie"
        case .santaHat: return "snowman-santa-hat"
        case .earmuffs: return "snowman-earmuffs"
        case .bucket: return "snowman-bucket"
        case .scarf: return "snowman-scarf"
        case .mitten: return "snowman-mitten"
        case .bowtie: return "snowman-bowtie"
        case .coal: return "snowman-coal"
        case .rock: return "snowman-rock"
        case .carrot: return "snowman-carrot"
        case .stick: return "snowman-stick-arm"
        case .pinecone: return "snowman-pinecone"
        case .pipe: return "snowman-pipe"
        case .broom: return "snowman-broom"
        }
    }

    /// Size of the image that follows the pointer while this part is waiting
    /// to be put on a snowman.
    var previewHeight: CGFloat {
        switch self {
        case .topHat, .beanie, .santaHat, .bucket, .earmuffs: return 52
        case .scarf: return 58
        case .mitten: return 40
        case .bowtie: return 34
        case .snowball: return 46
        case .coal, .rock: return 26
        case .carrot: return 40
        case .stick: return 60
        case .pinecone: return 34
        case .pipe: return 30
        case .broom: return 76
        }
    }
}

enum Banner: String {
    case general
    case snowfall, piling, lights, snowmen, tree
    case decorations, music, myDecorations, wallpapers

    var fileName: String {
        switch self {
        case .general: return "banner-background"
        case .snowfall: return "banner-snowfall"
        case .piling: return "banner-piling"
        case .lights: return "banner-lights"
        case .snowmen: return "banner-snowmen"
        case .tree: return "banner-decorations"
        case .decorations: return "banner-play"
        case .music: return "banner-background"
        case .myDecorations: return "banner-background"
        case .wallpapers: return "banner-background"
        }
    }
}
