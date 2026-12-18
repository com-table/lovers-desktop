import Foundation
import AppKit
import Combine

// MARK: - Persisted values

enum Defaults {
    private static let legacyBundleIdentifier = "com.lovers.wallpaper"
    private static let migrationKey = "defaults.migrated.from.\(legacyBundleIdentifier)"
    private static let migrateLegacyDefaults: Void = {
        guard UserDefaults.standard.object(forKey: migrationKey) == nil,
              let legacy = UserDefaults(suiteName: legacyBundleIdentifier),
              let values = legacy.persistentDomain(forName: legacyBundleIdentifier) else { return }
        for (key, value) in values where UserDefaults.standard.object(forKey: key) == nil {
            UserDefaults.standard.set(value, forKey: key)
        }
        UserDefaults.standard.set(true, forKey: migrationKey)
    }()

    static func value<T: Codable>(_ key: String, _ fallback: T) -> T {
        _ = migrateLegacyDefaults
        guard let data = UserDefaults.standard.data(forKey: key) else { return fallback }
        return (try? JSONDecoder().decode(T.self, from: data)) ?? fallback
    }

    static func set<T: Codable>(_ value: T, _ key: String) {
        _ = migrateLegacyDefaults
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

// MARK: - Option sets

enum SnowPlacement: String, Codable, CaseIterable {
    case behind
    case active
    case front

    var label: String {
        switch self {
        case .behind: return "窗口和小组件后方"
        case .active: return "当前窗口后方"
        case .front: return "所有窗口前方"
        }
    }
}

/// Where the bottom drift and the plow truck sit.
enum BottomAnchorMode: String, Codable, CaseIterable {
    case screenBottom
    case dockAbove

    var label: String {
        switch self {
        case .screenBottom: return "屏幕最底部"
        case .dockAbove: return "在 Dock 上面"
        }
    }
}

enum LightMode: String, Codable, CaseIterable {
    case top, around, free
}

/// Which way the wind blows the falling flakes.
enum WindDirection: String, Codable, CaseIterable {
    case left, shifting, right

    var label: String {
        switch self {
        case .left: return "向左"
        case .shifting: return "变化"
        case .right: return "向右"
        }
    }
}

/// The plow truck that clears the bottom-of-screen drift once it is full.
enum PlowTruckStyle: String, Codable, CaseIterable {
    case off, green

    /// Orange is an automatic alert state, not a manually selectable style.
    static let alertImageName = "plow_truck_orange.gif"

    var label: String {
        switch self {
        case .off: return "关闭"
        case .green: return "绿色"
        }
    }

    /// Animated GIF in the Resources folder, nil when the truck is off.
    var imageName: String? {
        switch self {
        case .off: return nil
        case .green: return "plow_truck_green.gif"
        }
    }
}

/// Background snow shown behind the windows while snow is on.
enum BackgroundSnowMode: String, Codable, CaseIterable {
    case off, allDay, onlyBehind

    var label: String {
        switch self {
        case .off: return "关闭"
        case .allDay: return "全天也显示"
        case .onlyBehind: return "仅在窗口后方"
        }
    }
}

/// How the Christmas lights change over time.
enum TwinkleMode: String, Codable, CaseIterable {
    case twinkle, steady, slowFade, chase, wave, alternate, blink, sparkle

    var label: String {
        switch self {
        case .twinkle: return "闪烁"
        case .steady: return "常亮"
        case .slowFade: return "缓慢渐隐"
        case .chase: return "追逐"
        case .wave: return "波浪"
        case .alternate: return "交替"
        case .blink: return "眨眼"
        case .sparkle: return "闪耀"
        }
    }
}

enum BulbStyle: String, Codable, CaseIterable {
    case classic, mini, fairy, retro, icicle

    var label: String {
        switch self {
        case .classic: return "经典"
        case .mini: return "迷你"
        case .fairy: return "童话"
        case .retro: return "复古大灯"
        case .icicle: return "冰柱"
        }
    }
}

/// How the background soundtrack is chosen.
enum MusicMode: String, Codable, CaseIterable {
    case specific, shuffle

    var label: String {
        switch self {
        case .specific: return "指定曲目"
        case .shuffle: return "随机播放"
        }
    }
}

enum ColorScheme: String, Codable, CaseIterable {
    case multicolor, redGreen, redWhite, blueWhite, warm, cool
    case red, green, blue, yellow, purple, pink, rainbow

    var label: String {
        switch self {
        case .multicolor: return "彩色"
        case .redGreen: return "红绿"
        case .redWhite: return "红白"
        case .blueWhite: return "蓝白"
        case .warm: return "暖色"
        case .cool: return "冷色"
        case .red: return "红色"
        case .green: return "绿色"
        case .blue: return "蓝色"
        case .yellow: return "黄色"
        case .purple: return "紫色"
        case .pink: return "粉色"
        case .rainbow: return "彩虹"
        }
    }

    var colors: [NSColor] {
        switch self {
        case .multicolor, .rainbow:
            return [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple, .systemPink]
        case .redGreen: return [.systemRed, .systemGreen]
        case .redWhite: return [.systemRed, .white]
        case .blueWhite: return [.systemBlue, .white]
        case .warm: return [.systemRed, .systemOrange, .systemYellow]
        case .cool: return [.systemBlue, .systemCyan, .systemPurple]
        case .red: return [.systemRed]
        case .green: return [.systemGreen]
        case .blue: return [.systemBlue]
        case .yellow: return [.systemYellow]
        case .purple: return [.systemPurple]
        case .pink: return [.systemPink]
        }
    }
}

// MARK: - Settings

final class SettingsStore: ObservableObject {
    @Published var snowing: Bool = Defaults.value("snowing", true) {
        didSet { Defaults.set(snowing, "snowing") }
    }
    @Published var openAtLogin: Bool = Defaults.value("openAtLogin", true) {
        didSet { Defaults.set(openAtLogin, "openAtLogin") }
    }
    @Published var bottomAnchor: BottomAnchorMode = Defaults.value("bottomAnchor", .screenBottom) {
        didSet {
            Defaults.set(bottomAnchor, "bottomAnchor")
            SnowWorld.shared.refreshLedges(settings: self)
        }
    }

    @Published var amount: Double = Defaults.value("amount", 0.42) {
        didSet { Defaults.set(amount, "amount") }
    }
    @Published var speed: Double = Defaults.value("speed", 0.45) {
        didSet { Defaults.set(speed, "speed") }
    }
    @Published var placement: SnowPlacement = Defaults.value("placement", .front) {
        didSet { Defaults.set(placement, "placement") }
    }
    @Published var smallestFlake: Double = Defaults.value("smallestFlake", 0.25) {
        didSet { Defaults.set(smallestFlake, "smallestFlake") }
    }
    @Published var largestFlake: Double = Defaults.value("largestFlake", 0.55) {
        didSet { Defaults.set(largestFlake, "largestFlake") }
    }
    @Published var softFlakes: Bool = Defaults.value("softFlakes", true) {
        didSet { Defaults.set(softFlakes, "softFlakes") }
    }
    @Published var crystals: Bool = Defaults.value("crystals", false) {
        didSet { Defaults.set(crystals, "crystals") }
    }
    @Published var wind: Double = Defaults.value("wind", 0.35) {
        didSet { Defaults.set(wind, "wind") }
    }
    @Published var windDirection: WindDirection = Defaults.value("windDirection", .shifting) {
        didSet { Defaults.set(windDirection, "windDirection") }
    }
    @Published var backgroundSnow: BackgroundSnowMode = Defaults.value("backgroundSnow", .off) {
        didSet { Defaults.set(backgroundSnow, "backgroundSnow") }
    }
    @Published var backgroundAmount: Double = Defaults.value("backgroundAmount", 0.35) {
        didSet { Defaults.set(backgroundAmount, "backgroundAmount") }
    }

    @Published var pilingEnabled: Bool = Defaults.value("pilingEnabled", true) {
        didSet { Defaults.set(pilingEnabled, "pilingEnabled") }
    }
    @Published var buildup: Double = Defaults.value("buildup", 0.55) {
        didSet { Defaults.set(buildup, "buildup") }
    }
    @Published var depth: Double = Defaults.value("depth", 0.45) {
        didSet { Defaults.set(depth, "depth") }
    }
    @Published var settleWindows: Bool = Defaults.value("settleWindows", true) {
        didSet { Defaults.set(settleWindows, "settleWindows") }
    }
    @Published var settleWidgets: Bool = Defaults.value("settleWidgets", true) {
        didSet { Defaults.set(settleWidgets, "settleWidgets") }
    }
    @Published var settleBottom: Bool = Defaults.value("settleBottom", true) {
        didSet { Defaults.set(settleBottom, "settleBottom") }
    }
    @Published var plowTruck: PlowTruckStyle = Defaults.value("plowTruck", .green) {
        didSet { Defaults.set(plowTruck, "plowTruck") }
    }
    @Published var slabs: Bool = Defaults.value("slabs", true) {
        didSet { Defaults.set(slabs, "slabs") }
    }
    @Published var icicles: Bool = Defaults.value("icicles", true) {
        didSet { Defaults.set(icicles, "icicles") }
    }
    @Published var dripping: Bool = Defaults.value("dripping", true) {
        didSet { Defaults.set(dripping, "dripping") }
    }
    @Published var shakeWindows: Bool = Defaults.value("shakeWindows", true) {
        didSet { Defaults.set(shakeWindows, "shakeWindows") }
    }
    /// How hard a window must be shaken to knock the snow off (0 = wiggle,
    /// 1 = a hard shake).
    @Published var shakeThreshold: Double = Defaults.value("shakeThreshold", 0.5) {
        didSet { Defaults.set(shakeThreshold, "shakeThreshold") }
    }

    @Published var lightMode: LightMode = Defaults.value("lightMode", .top) {
        didSet { Defaults.set(lightMode, "lightMode") }
    }
    @Published var bulbStyle: BulbStyle = Defaults.value("bulbStyle", .classic) {
        didSet { Defaults.set(bulbStyle, "bulbStyle") }
    }
    @Published var colorScheme: ColorScheme = Defaults.value("colorScheme", .multicolor) {
        didSet { Defaults.set(colorScheme, "colorScheme") }
    }
    @Published var bulbSize: Double = Defaults.value("bulbSize", 0.42) {
        didSet { Defaults.set(bulbSize, "bulbSize") }
    }
    @Published var bulbDensity: Double = Defaults.value("bulbDensity", 0.55) {
        didSet { Defaults.set(bulbDensity, "bulbDensity") }
    }
    @Published var lightsInFront: Bool = Defaults.value("lightsInFront", true) {
        didSet { Defaults.set(lightsInFront, "lightsInFront") }
    }
    @Published var lightsInFrontOfWidgets: Bool = Defaults.value("lightsInFrontOfWidgets", false) {
        didSet { Defaults.set(lightsInFrontOfWidgets, "lightsInFrontOfWidgets") }
    }
    @Published var twinkleMode: TwinkleMode = Defaults.value("twinkleMode", .slowFade) {
        didSet { Defaults.set(twinkleMode, "twinkleMode") }
    }
    @Published var twinkleSpeed: Double = Defaults.value("twinkleSpeed", 0.5) {
        didSet { Defaults.set(twinkleSpeed, "twinkleSpeed") }
    }
    @Published var baublesAndBows: Bool = Defaults.value("baublesAndBows", true) {
        didSet { Defaults.set(baublesAndBows, "baublesAndBows") }
    }

    @Published var hatsEnabled: Bool = Defaults.value("hatsEnabled", true) {
        didSet { Defaults.set(hatsEnabled, "hatsEnabled") }
    }

    // MARK: Music

    @Published var musicEnabled: Bool = Defaults.value("musicEnabled", true) {
        didSet { Defaults.set(musicEnabled, "musicEnabled") }
    }
    @Published var musicMode: MusicMode = Defaults.value("musicMode", .shuffle) {
        didSet { Defaults.set(musicMode, "musicMode") }
    }
    @Published var musicTrackIndex: Int = Defaults.value("musicTrackIndex", 0) {
        didSet { Defaults.set(musicTrackIndex, "musicTrackIndex") }
    }
    @Published var scarvesEnabled: Bool = Defaults.value("scarvesEnabled", true) {
        didSet { Defaults.set(scarvesEnabled, "scarvesEnabled") }
    }
    @Published var wallpaperEnabled: Bool = Defaults.value("wallpaperEnabled", true) {
        didSet {
            Defaults.set(wallpaperEnabled, "wallpaperEnabled")
            if wallpaperEnabled && !oldValue { hasManualWallpaperChoice = false }
        }
    }
    @Published var hasManualWallpaperChoice: Bool = Defaults.value("hasManualWallpaperChoice", !Defaults.value("lastWallpaper", "").isEmpty) {
        didSet { Defaults.set(hasManualWallpaperChoice, "hasManualWallpaperChoice") }
    }
    @Published var lastWallpaper: String = Defaults.value("lastWallpaper", "") {
        didSet { Defaults.set(lastWallpaper, "lastWallpaper") }
    }

    init() {
        if hasManualWallpaperChoice {
            wallpaperEnabled = false
            Defaults.set(wallpaperEnabled, "wallpaperEnabled")
            Defaults.set(hasManualWallpaperChoice, "hasManualWallpaperChoice")
        }
    }

    /// Restores every configuration value to what a fresh install starts with.
    /// Snowfall is a live switch rather than a configuration value, so it keeps
    /// its current state; decorations and settled snow are untouched.
    func resetToDefaults() {
        openAtLogin = true
        bottomAnchor = .screenBottom

        amount = 0.42
        speed = 0.45
        placement = .front
        smallestFlake = 0.25
        largestFlake = 0.55
        softFlakes = true
        crystals = false
        wind = 0.35
        windDirection = .shifting
        backgroundSnow = .off
        backgroundAmount = 0.35

        pilingEnabled = true
        buildup = 0.55
        depth = 0.45
        settleWindows = true
        settleWidgets = true
        settleBottom = true
        plowTruck = .green
        slabs = true
        icicles = true
        dripping = true
        shakeWindows = true
        shakeThreshold = 0.5

        lightMode = .top
        bulbStyle = .classic
        colorScheme = .multicolor
        bulbSize = 0.42
        bulbDensity = 0.55
        lightsInFront = true
        lightsInFrontOfWidgets = false
        twinkleMode = .slowFade
        twinkleSpeed = 0.5
        baublesAndBows = true
        hatsEnabled = true

        musicEnabled = true
        musicMode = .shuffle
        musicTrackIndex = 0
        scarvesEnabled = true

        wallpaperEnabled = true
        hasManualWallpaperChoice = false
        lastWallpaper = ""
    }
}

// MARK: - Placed decorations

/// An ornament hung at a chosen spot on a tree. Offsets are fractions of the
/// tree's width/height from its centre, so they follow a resize.
struct DetailSpot: Codable, Hashable {
    var image: String
    var dx: Double
    var dy: Double
    /// Height as a fraction of the tree's height.
    var size: Double
}

struct PlacedItem: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var kind: String
    var x: Double
    var y: Double
    var scale: Double = 1
    var rotation: Double = 0
    var screenIndex: Int = 0
    var anchor: String = "desktop"
    /// Set for decorations pinned to a live window (currently Christmas
    /// lights). Their snow panel follows the window and is redrawn with it.
    var windowNumber: UInt32? = nil
    var windowTitle: String?
    /// Horizontal distance from the left edge of the window a resting snowman
    /// stands on. The live window frame decides where the snowman is drawn, so
    /// it rides along with the window without being written back every frame.
    var restOffsetX: Double? = nil
    var details: [String] = []
    /// Ornaments hung at specific spots, used by placed Christmas trees.
    var spots: [DetailSpot]? = nil
    /// Chosen side ("left"/"right") for parts that hang on one arm or stick out
    /// of one side of the mouth, keyed by image name.
    var partSides: [String: String]? = nil
    var createdAt: Date = Date()
    /// Alternate builds of a decoration. Snowmen use "twoBall" for the figure
    /// stacked from two rolled snowballs; nil is the ordinary three-ball one.
    var variant: String? = nil
}

struct Look: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var items: [PlacedItem]
    var createdAt: Date = Date()
}

final class DecorationStore: ObservableObject {
    @Published var items: [PlacedItem] {
        didSet { Defaults.set(items, "decoration.items") }
    }
    @Published var putAwayItems: [PlacedItem] {
        didSet { Defaults.set(putAwayItems, "decoration.away") }
    }
    @Published var looks: [Look] {
        didSet { Defaults.set(looks, "decoration.looks") }
    }
    @Published var pendingKind: String?
    @Published var pendingAnchor: String = "desktop"

    init() {
        items = Defaults.value("decoration.items", [])
        putAwayItems = Defaults.value("decoration.away", [])
        looks = Defaults.value("decoration.looks", [])
    }

    func add(_ item: PlacedItem) {
        items.append(item)
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    func remove(at index: Int) {
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
    }

    func removeLast(kind: String) {
        if let index = items.lastIndex(where: { $0.kind == kind }) {
            items.remove(at: index)
        }
    }

    func update(_ item: PlacedItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
    }

    func putAwayAll() {
        putAwayItems = items
        items = []
    }

    func bringBack() {
        items = putAwayItems
        putAwayItems = []
    }

    func saveLook(name: String) {
        looks.append(Look(name: name, items: items))
    }

    func restore(look: Look) {
        items = look.items
    }

    func clearAll() {
        items = []
        putAwayItems = []
    }
}
