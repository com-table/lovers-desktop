import Foundation
import AppKit
import SwiftUI

enum Pane: String, Identifiable, CaseIterable {
    case general
    case snowfall, piling
    case lights, snowmen, tree, decorations
    case music
    case myDecorations, wallpapers

    var id: String { rawValue }

    var section: String {
        switch self {
        case .general: return "通用"
        case .snowfall, .piling: return "雪"
        case .lights, .snowmen, .tree, .decorations: return "装饰"
        case .music: return "声音"
        case .myDecorations, .wallpapers: return "你的桌面"
        }
    }

    var title: String {
        switch self {
        case .general: return "通用设置"
        case .snowfall: return "降雪"
        case .piling: return "积雪"
        case .lights: return "圣诞彩灯"
        case .snowmen: return "雪人"
        case .tree: return "圣诞树"
        case .decorations: return "装饰物"
        case .music: return "音乐"
        case .myDecorations: return "我的装饰"
        case .wallpapers: return "壁纸"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "启动方式和底部积雪的位置。"
        case .snowfall: return "下多少、落在哪里、雪花形状和风力。"
        case .piling: return "如何堆积、落在何处，以及摇落积雪。"
        case .lights: return "沿窗口、绕窗口或任意位置挂彩灯。"
        case .snowmen: return "堆一个雪人，随意调整高矮并给它打扮。"
        case .tree: return "摆上圣诞树，随意挂装饰品。"
        case .decorations: return "礼物、灯笼、驯鹿、袜子等等。"
        case .music: return "下雪时播放圣诞音乐。"
        case .myDecorations: return "收起或恢复装饰，或保存当前造型。"
        case .wallpapers: return "与雪景相配的圣诞桌面壁纸。"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .snowfall: return "snow"
        case .piling: return "mountain.2"
        case .lights: return "lightbulb"
        case .snowmen: return "snowman"
        case .tree: return "tree.fill"
        case .decorations: return "gift.fill"
        case .music: return "music.note"
        case .myDecorations: return "folder"
        case .wallpapers: return "photo"
        }
    }

    /// Entries temporarily kept out of the sidebar.
    var isHidden: Bool {
        switch self {
        case .decorations: return true
        default: return false
        }
    }

    var tint: Color {
        switch self {
        case .general: return .gray
        case .snowfall: return .blue
        case .piling: return .blue
        case .lights: return .orange
        case .snowmen: return .blue
        case .tree: return .green
        case .decorations: return .pink
        case .music: return .pink
        case .myDecorations: return .purple
        case .wallpapers: return .blue
        }
    }
}

// MARK: - Design tokens

private enum Layout {
    static let cardRadius: CGFloat = 12
    static let rowInset: CGFloat = 14
    static let groupSpacing: CGFloat = 20
    static let contentWidth: CGFloat = 720
    static let divider = Color.primary.opacity(0.07)
}

// MARK: - Reusable pieces

struct RowDivider: View {
    var leading: CGFloat = Layout.rowInset
    var body: some View {
        Rectangle()
            .fill(Layout.divider)
            .frame(height: 1)
            .padding(.leading, leading)
    }
}

/// A titled group of settings drawn as one rounded card, with an optional
/// explanatory footer underneath.
struct SettingsCard<Content: View>: View {
    var title: String?
    var footer: String?
    let content: Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.leading, Layout.rowInset)
            }
            VStack(spacing: 0) { content }
                .background(
                    RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                        .fill(Color(NSColor.controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Layout.cardRadius, style: .continuous)
                        .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                )
            if let footer {
                Text(footer)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Layout.rowInset)
                    .padding(.top, 1)
            }
        }
    }
}

/// One row of a card: title on the left, control flush right.
struct SettingRow<Control: View>: View {
    let title: String
    var subtitle: String?
    var first: Bool
    var verticalPadding: CGFloat
    let control: Control

    init(_ title: String, subtitle: String? = nil, first: Bool = false,
         verticalPadding: CGFloat = 10, @ViewBuilder control: () -> Control) {
        self.title = title
        self.subtitle = subtitle
        self.first = first
        self.verticalPadding = verticalPadding
        self.control = control()
    }

    var body: some View {
        VStack(spacing: 0) {
            if !first { RowDivider() }
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13))
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                control
            }
            .padding(.horizontal, Layout.rowInset)
            .padding(.vertical, verticalPadding)
            .frame(minHeight: 44)
        }
    }
}

/// A free-form block inside a card, used for grids, previews and lists.
struct SettingBlock<Content: View>: View {
    var first: Bool
    let content: Content

    init(first: Bool = false, @ViewBuilder content: () -> Content) {
        self.first = first
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            if !first { RowDivider() }
            content
                .padding(.horizontal, Layout.rowInset)
                .padding(.vertical, 13)
        }
    }
}

struct ToggleRow: View {
    let title: String
    var subtitle: String?
    var first: Bool
    @Binding var isOn: Bool

    init(_ title: String, subtitle: String? = nil, first: Bool = false, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        self.first = first
        self._isOn = isOn
    }

    var body: some View {
        SettingRow(title, subtitle: subtitle, first: first) {
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}

struct SliderRow: View {
    let title: String
    let low: String
    let high: String
    @Binding var value: Double
    var first: Bool

    init(_ title: String, low: String, high: String, value: Binding<Double>, first: Bool = false) {
        self.title = title
        self.low = low
        self.high = high
        self._value = value
        self.first = first
    }

    var body: some View {
        SettingRow(title, first: first, verticalPadding: 11) {
            HStack(spacing: 10) {
                Text(low)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .frame(width: 44, alignment: .trailing)
                Slider(value: $value)
                    .frame(minWidth: 130, idealWidth: 190, maxWidth: 230)
                Text(high)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .frame(width: 44, alignment: .leading)
            }
        }
    }
}

/// A compact segmented control. Selected options pick up the accent tint
/// instead of a heavy solid fill, which keeps the cards calm.
struct Segmented<T: Hashable>: View {
    let options: [T]
    let label: (T) -> String
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button { selection = option } label: {
                    Text(label(option))
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundColor(selected ? .accentColor : .secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4)
                        .frame(minWidth: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}

struct ChoiceRow<T: Hashable>: View {
    let title: String
    let options: [T]
    let label: (T) -> String
    @Binding var selection: T
    var first: Bool

    init(_ title: String, options: [T], label: @escaping (T) -> String,
         selection: Binding<T>, first: Bool = false) {
        self.title = title
        self.options = options
        self.label = label
        self._selection = selection
        self.first = first
    }

    var body: some View {
        SettingRow(title, first: first, verticalPadding: 9) {
            Segmented(options: options, label: label, selection: $selection)
        }
    }
}

/// A preview tile with a caption, used to pick a placement, light mode etc.
struct ThumbButton<Thumb: View>: View {
    var title: String?
    var height: CGFloat
    let selected: Bool
    let action: () -> Void
    let thumb: Thumb

    init(title: String? = nil, height: CGFloat = 72, selected: Bool,
         action: @escaping () -> Void, @ViewBuilder thumb: () -> Thumb) {
        self.title = title
        self.height = height
        self.selected = selected
        self.action = action
        self.thumb = thumb()
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                thumb
                    .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(selected ? Color.accentColor : Color.primary.opacity(0.09),
                                    lineWidth: selected ? 2.5 : 1)
                    )
                if let title {
                    Text(title)
                        .font(.system(size: 10, weight: selected ? .medium : .regular))
                        .foregroundColor(selected ? .primary : .secondary)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct ArtGridButton: View {
    let imageName: String?
    let symbol: String?
    let title: String
    let selected: Bool
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                    if let name = imageName, let image = Art.image(name) {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).padding(7)
                    } else {
                        Image(systemName: symbol ?? "square").font(.title).foregroundColor(tint)
                    }
                }
                .frame(height: 62)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(selected ? Color.accentColor : Color.primary.opacity(0.07),
                                lineWidth: selected ? 2 : 1)
                )
                Text(title)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

/// The tree tile: click to make the tree follow the pointer, or drag it
/// straight out of the settings window and release to drop it.
struct TreeTile: View {
    @State private var dragging = false

    var body: some View {
        ArtGridButton(imageName: "tree", symbol: nil, title: "圣诞树",
                      selected: false, tint: .green) {
            SnowController.shared.startTreePlacement()
        }
        .frame(width: 100)
        .highPriorityGesture(
            DragGesture(minimumDistance: 5)
                .onChanged { _ in
                    guard !dragging else { return }
                    dragging = true
                    SnowController.shared.startTreePlacement()
                }
                .onEnded { _ in
                    guard dragging else { return }
                    dragging = false
                    SnowController.shared.dropHoverTree()
                }
        )
    }
}

/// An ornament tile: click to make it follow the pointer, or drag it straight
/// onto a tree.
struct OrnamentTile: View {
    let ornament: Ornament
    @State private var dragging = false

    var body: some View {
        ArtGridButton(imageName: ornament.imageName, symbol: nil, title: ornament.title,
                      selected: false, tint: .red) {
            SnowController.shared.startOrnamentPlacement(ornament)
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 5)
                .onChanged { _ in
                    if dragging {
                        SnowController.shared.updateOrnamentDrag()
                        return
                    }
                    dragging = true
                    SnowController.shared.beginOrnamentDrag(ornament)
                    SnowController.shared.updateOrnamentDrag()
                }
                .onEnded { _ in
                    guard dragging else { return }
                    dragging = false
                    SnowController.shared.endOrnamentDrag()
                }
        )
    }
}

/// A part tile that supports both ways of putting something on a snowman:
/// click to make it follow the pointer, or drag it straight onto a snowman.
struct PartTile: View {
    let part: SnowmanPart
    @State private var dragging = false

    var body: some View {
        ArtGridButton(imageName: part.imageName, symbol: nil, title: part.title,
                      selected: false, tint: .blue) {
            SnowController.shared.startPartPlacement(part)
        }
        .highPriorityGesture(
            DragGesture(minimumDistance: 5)
                .onChanged { _ in
                    if dragging {
                        SnowController.shared.updatePartDrag()
                        return
                    }
                    dragging = true
                    SnowController.shared.beginPartDrag(part)
                    SnowController.shared.updatePartDrag()
                }
                .onEnded { _ in
                    guard dragging else { return }
                    dragging = false
                    SnowController.shared.endPartDrag()
                }
        )
    }
}

struct InfoList: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(lines, id: \.self) { line in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.accentColor.opacity(0.75))
                        .padding(.top, 1)
                    Text(line)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - Main view

struct SettingsView: View {
    /// Marketing version from Info.plist, so the label follows each build.
    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    @State private var selection: Pane? = .general

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(["通用", "雪", "装饰", "声音", "你的桌面"], id: \.self) { section in
                        Section {
                            ForEach(Pane.allCases.filter { $0.section == section && !$0.isHidden }) { pane in
                                HStack(spacing: 9) {
                                    Image(systemName: pane.icon)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(.white)
                                        .frame(width: 24, height: 24)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(pane.tint)
                                        )
                                    Text(pane.title)
                                }
                                .padding(.vertical, 1)
                                .tag(pane)
                            }
                        } header: {
                            Text(section)
                        }
                    }
                }
                .listStyle(.sidebar)

                Divider()

                VStack(spacing: 8) {
                    Button("恢复默认配置") { SnowController.shared.resetSettings() }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .frame(maxWidth: .infinity)

                    Button("检查应用更新") { SnowController.shared.checkForUpdates() }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .frame(maxWidth: .infinity)

                    Text("v \(appVersion)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                }
                .padding(14)
            }
            .frame(minWidth: 210, idealWidth: 220, maxWidth: 240)

            DetailView(pane: selection ?? .general)
                .frame(minWidth: 620, idealWidth: 720, maxWidth: .infinity)
        }
        .frame(minWidth: 880, minHeight: 620)
    }
}

struct DetailView: View {
    let pane: Pane

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.groupSpacing) {
                    PaneHeader(pane: pane)
                    switch pane {
                    case .general: GeneralPane()
                    case .snowfall: SnowfallPane()
                    case .piling: PilingPane()
                    case .lights: LightsPane()
                    case .snowmen: SnowmenPane()
                    case .tree: TreePane()
                    case .decorations: DecorationsPane()
                    case .music: MusicPane()
                    case .myDecorations: MyDecorationsPane()
                    case .wallpapers: WallpapersPane()
                    }
                }
                .padding(24)
                .frame(maxWidth: Layout.contentWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            if pane == .general {
                Text("Copyright © 2025-2026 table.parrots.top All rights reserved.")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
                    .padding(.bottom, 14)
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
    }
}

struct PaneHeader: View {
    let pane: Pane

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: pane.icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 40, height: 40)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(pane.tint)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(pane.title)
                    .font(.system(size: 21, weight: .bold))
                Text(pane.subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.bottom, 2)
    }
}

// MARK: - General

struct GeneralPane: View {
    @StateObject private var settings = SnowController.shared.settings

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.groupSpacing) {
            SettingsCard("启动") {
                ToggleRow("开机自启", first: true, isOn: $settings.openAtLogin)
            }
            SettingsCard("底部积雪", footer: "选择“在 Dock 上面”后，屏幕底部的积雪和推雪车会停在 Dock 的上沿。") {
                ChoiceRow("位置", options: BottomAnchorMode.allCases, label: { $0.label },
                          selection: $settings.bottomAnchor, first: true)
            }
        }
    }
}

// MARK: - Snow panes

struct SnowfallPane: View {
    @StateObject private var settings = SnowController.shared.settings

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.groupSpacing) {
            SettingsCard("下雪量") {
                SliderRow("降雪量", low: "小雪", high: "暴风雪", value: $settings.amount, first: true)
                SliderRow("飘落速度", low: "缓缓飘落", high: "快速", value: $settings.speed)
            }
            SettingsCard("落雪位置", footer: "无论哪种方式，雪都会堆在窗口和小组件上；这里只设置飘落的雪是否绘制在它们前面。") {
                SettingBlock(first: true) {
                    HStack(spacing: 14) {
                        ForEach(SnowPlacement.allCases, id: \.self) { mode in
                            ThumbButton(title: mode.label, selected: settings.placement == mode,
                                        action: { settings.placement = mode }) {
                                PlacementThumb(mode: mode)
                            }
                            .frame(width: 148)
                        }
                    }
                }
            }
            SettingsCard("雪花", footer: "远处的雪花最小、近处的最大，中间是各种尺寸。近处的雪花在你和屏幕之间飘过，所以不会落地。") {
                SliderRow("最小雪花", low: "细小", high: "大", value: $settings.smallestFlake, first: true)
                SliderRow("最大雪花", low: "小", high: "巨大", value: $settings.largestFlake)
                ToggleRow("近处大朵柔化雪花", isOn: $settings.softFlakes)
                ToggleRow("雪花结晶", isOn: $settings.crystals)
            }
            SettingsCard("风") {
                SliderRow("强度", low: "无风", high: "大风", value: $settings.wind, first: true)
                ChoiceRow("风向", options: WindDirection.allCases, label: { $0.label },
                          selection: $settings.windDirection)
            }
            SettingsCard("背景雪", footer: "桌面上的小雪落在每个窗口后方，不会堆积。") {
                ChoiceRow("窗口后方的雪", options: BackgroundSnowMode.allCases, label: { $0.label },
                          selection: $settings.backgroundSnow, first: true)
                SliderRow("雪量", low: "几片", high: "稳定", value: $settings.backgroundAmount)
            }
        }
    }
}

struct PlacementThumb: View {
    let mode: SnowPlacement

    var body: some View {
        ZStack {
            Rectangle().fill(Color(NSColor.darkGray))
            RoundedRectangle(cornerRadius: 3).fill(Color(NSColor.windowBackgroundColor).opacity(0.55))
                .frame(width: 55, height: 30).offset(x: -30, y: 10)
            RoundedRectangle(cornerRadius: 3).fill(Color(NSColor.windowBackgroundColor).opacity(0.55))
                .frame(width: 60, height: 32).offset(x: 32, y: 12)
            ForEach(0..<14, id: \.self) { i in
                Circle().fill(Color.white.opacity(0.85))
                    .frame(width: mode == .front ? 4 : 3)
                    .offset(x: CGFloat((i * 31) % 130 - 65),
                            y: CGFloat((i * 17) % 60 - 30))
                    .zIndex(mode == .front || i % 3 == 0 && mode == .active ? 2 : 0)
            }
        }
    }
}

struct PilingPane: View {
    @StateObject private var settings = SnowController.shared.settings

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.groupSpacing) {
            SettingsCard(footer: "关闭“雪在物体上堆积”后，雪只会飘落，不会堆积。") {
                ToggleRow("雪在物体上堆积", first: true, isOn: $settings.pilingEnabled)
                SliderRow("堆积速度", low: "缓慢", high: "迅速", value: $settings.buildup)
                SliderRow("厚度", low: "薄薄一层", high: "厚厚积雪", value: $settings.depth)
            }
            SettingsCard("堆积位置") {
                ToggleRow("窗口", first: true, isOn: $settings.settleWindows)
                ToggleRow("小组件", isOn: $settings.settleWidgets)
                ToggleRow("屏幕底部", isOn: $settings.settleBottom)
                ToggleRow("推雪车", isOn: Binding(
                    get: { settings.plowTruck != .off },
                    set: { settings.plowTruck = $0 ? .green : .off }
                ))
            }
            SettingsCard("冰与融化") {
                ToggleRow("边缘雪块掉落", first: true, isOn: $settings.slabs)
                ToggleRow("冰柱", isOn: $settings.icicles)
                ToggleRow("滴水", isOn: $settings.dripping)
            }
            SettingsCard("摇落积雪与冰锥", footer: "来回拖动窗口即可抖落积雪。动作越轻掉得越少，快速大幅甩动可能全部掉光。") {
                ToggleRow("摇晃窗口抖落积雪和冰锥", first: true, isOn: $settings.shakeWindows)
                SliderRow("所需力度", low: "用力摇", high: "轻轻一晃", value: $settings.shakeThreshold)
            }
        }
    }
}

// MARK: - Decorate panes

struct LightsPane: View {
    @StateObject private var settings = SnowController.shared.settings

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.groupSpacing) {
            SettingsCard("挂起彩灯", footer: "然后点击窗口即可挂上彩灯。彩灯会跟随窗口移动，不会妨碍拖动。") {
                SettingBlock(first: true) {
                    HStack(spacing: 14) {
                        ForEach(LightMode.allCases, id: \.self) { mode in
                            ThumbButton(title: lightModeTitle(mode),
                                        selected: settings.lightMode == mode,
                                        action: { settings.lightMode = mode }) {
                                LightModeThumb(mode: mode)
                            }
                            .frame(width: 148)
                        }
                    }
                }
                SettingRow("挂彩灯") {
                    Button("开始挂灯") { SnowController.shared.placeLights() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
            SettingsCard("外观") {
                SettingBlock(first: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("灯泡")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                        HStack(spacing: 10) {
                            ForEach(BulbStyle.allCases, id: \.self) { style in
                                ThumbButton(title: style.label, height: 54,
                                            selected: settings.bulbStyle == style,
                                            action: { settings.bulbStyle = style }) {
                                    BulbStyleThumb(style: style)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                SettingBlock {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 6) {
                            Text("颜色")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.secondary)
                            Text(settings.colorScheme.label)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary.opacity(0.75))
                        }
                        HStack(spacing: 7) {
                            ForEach(ColorScheme.allCases, id: \.self) { scheme in
                                Button { settings.colorScheme = scheme } label: {
                                    Circle()
                                        .fill(AngularGradient(gradient: Gradient(colors: scheme.colors.map { Color($0) }), center: .center))
                                        .frame(width: 22, height: 22)
                                        .overlay(
                                            Circle().stroke(settings.colorScheme == scheme ? Color.accentColor : Color.primary.opacity(0.1),
                                                            lineWidth: settings.colorScheme == scheme ? 2 : 1)
                                        )
                                        .padding(1)
                                }
                                .buttonStyle(.plain)
                                .help(scheme.label)
                            }
                        }
                    }
                }
                SliderRow("大小", low: "小", high: "巨大", value: $settings.bulbSize)
                SliderRow("数量", low: "稀疏", high: "密集", value: $settings.bulbDensity)
            }
            SettingsCard("闪烁") {
                SettingBlock(first: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("点亮方式")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.secondary)
                        Segmented(options: TwinkleMode.allCases, label: { $0.label },
                                  selection: $settings.twinkleMode)
                    }
                }
                SliderRow("速度", low: "缓慢", high: "快速", value: $settings.twinkleSpeed)
            }
            SettingsCard("显示在前面", footer: "彩灯通常挂在哪个窗口或组件后面，就像真实的灯串一样。打开这两个开关可让它们始终显示在最上面。") {
                ToggleRow("显示在窗口前方", first: true, isOn: $settings.lightsInFront)
                ToggleRow("显示在小组件前方", isOn: $settings.lightsInFrontOfWidgets)
            }
        }
    }

    private func lightModeTitle(_ mode: LightMode) -> String {
        switch mode {
        case .top: return "沿窗口顶部"
        case .around: return "围绕窗口"
        case .free: return "任意位置"
        }
    }
}

struct BulbStyleThumb: View {
    let style: BulbStyle
    private let colors: [Color] = [.red, .yellow, .green, .blue, .orange, .purple]

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack {
                Rectangle().fill(Color(NSColor.darkGray))
                Path { path in
                    path.move(to: CGPoint(x: 4, y: 20))
                    for i in 0..<20 {
                        let x = 4 + CGFloat(i) * (width - 8) / 19
                        path.addLine(to: CGPoint(x: x, y: 20 + sin(CGFloat(i) / 19 * .pi) * 6))
                    }
                }
                .stroke(Color.green.opacity(0.8), lineWidth: 1)
                ForEach(0..<10, id: \.self) { i in
                    let x = 8 + CGFloat(i) * (width - 16) / 9
                    bulb(at: CGPoint(x: x, y: 20 + sin(CGFloat(i) / 9 * .pi) * 6), index: i)
                }
            }
        }
    }

    @ViewBuilder
    private func bulb(at point: CGPoint, index: Int) -> some View {
        let color = colors[index % colors.count]
        switch style {
        case .mini:
            Circle().fill(color).frame(width: 3, height: 3).position(x: point.x, y: point.y)
        case .fairy:
            Circle().fill(color).frame(width: 4, height: 4).position(x: point.x, y: point.y + 3)
        case .retro:
            VStack(spacing: 1) {
                Circle().fill(color).frame(width: 9, height: 11)
                Rectangle().fill(Color.gray.opacity(0.6)).frame(width: 5, height: 2)
            }
            .position(x: point.x, y: point.y + 4)
        case .icicle:
            VStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { j in
                    Rectangle().fill(color.opacity(0.85))
                        .frame(width: 2, height: CGFloat(6 + j * 3))
                }
            }
            .position(x: point.x, y: point.y + 8)
        case .classic:
            VStack(spacing: 1) {
                Circle().fill(color).frame(width: 6, height: 8)
                Rectangle().fill(Color.gray.opacity(0.6)).frame(width: 3, height: 2)
            }
            .position(x: point.x, y: point.y + 3)
        }
    }
}

struct LightModeThumb: View {
    let mode: LightMode
    private let palette: [Color] = [.red, .yellow, .green, .blue, .purple]

    private func yOffset(_ i: Int) -> CGFloat {
        switch mode {
        case .top: return -20
        case .free: return CGFloat((i % 3) - 1) * 8
        case .around: return i < 7 ? -22 : CGFloat((i - 6) * 14 - 20)
        }
    }

    var body: some View {
        ZStack {
            Rectangle().fill(Color(NSColor.darkGray))
            ForEach(0..<9, id: \.self) { i in
                let bulb = Circle().fill(palette[i % palette.count]).frame(width: 5, height: 5)
                bulb.offset(x: CGFloat(i - 4) * 14, y: yOffset(i))
            }
        }
    }
}

struct SnowmenPane: View {
    @StateObject private var settings = SnowController.shared.settings
    @StateObject private var decorations = SnowController.shared.decorations

    private let columns = Array(repeating: GridItem(.fixed(88)), count: 6)
    /// Only the parts with dedicated placement rules are offered for now.
    private let parts: [SnowmanPart] = [
        .topHat, .beanie, .santaHat, .bucket, .scarf,
        .mitten, .bowtie, .pinecone, .pipe
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.groupSpacing) {
            SettingsCard("自己动手堆") {
                SettingBlock(first: true) {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(parts) { part in
                            PartTile(part: part)
                        }
                    }
                }
                ToggleRow("帽子", isOn: $settings.hatsEnabled)
                ToggleRow("围巾和手套", isOn: $settings.scarvesEnabled)
            }
            SettingsCard {
                SettingRow("摆放现成雪人",
                           subtitle: "从礼帽到胡萝卜鼻子。点击选择位置，之后可以像自己堆的雪人一样更换任何部件。",
                           first: true) {
                    Button("摆放雪人") { SnowController.shared.startSnowmanPlacement() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(decorations.items.filter { $0.kind == "snowman" && $0.variant != "twoBall" }.count >= SnowController.maxSnowmen)
                }
            }
            SettingsCard("使用说明") {
                SettingBlock(first: true) {
                    InfoList(lines: [
                        "把雪球拖到桌面或窗口顶部，然后继续往上叠，想堆多高都行。",
                        "点击部件可连续放置：逐次点击或拖动排成一排。右键停止。",
                        "点击已摆放的雪人选中它，然后拖动即可移动。",
                        "拖动绿色箭头或在雪人上滚动，可调整大小。",
                        "拖动圆形手柄可旋转。",
                        "把帽子、树枝、煤块和胡萝卜拖到雪人身上，会自动调整到合适大小。"
                    ])
                }
            }
        }
    }
}

struct TreePane: View {
    @StateObject private var settings = SnowController.shared.settings
    private let columns = Array(repeating: GridItem(.fixed(88)), count: 6)

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.groupSpacing) {
            SettingsCard("圣诞树", footer: "点击后树会跟着鼠标，再点一下放下；也可以按住图标直接拖到桌面松开。松手后会落到窗口上沿或屏幕底部。") {
                SettingBlock(first: true) {
                    HStack(spacing: 12) {
                        TreeTile()
                    }
                }
            }
            SettingsCard("挂饰") {
                SettingBlock(first: true) {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(Ornament.allCases) { ornament in
                            OrnamentTile(ornament: ornament)
                        }
                    }
                }
                ToggleRow("彩球和蝴蝶结", isOn: $settings.baublesAndBows)
            }
            SettingsCard("使用说明") {
                SettingBlock(first: true) {
                    InfoList(lines: [
                        "把挂饰拖到树上的任意位置，数量不限。星星和天使会自动靠近树顶。",
                        "点击部件可连续放置：逐次点击或拖动排成一排。右键停止。",
                        "点击已摆放的树选中它，然后拖动即可移动。",
                        "拖动绿色箭头或在树上滚动，可调整大小。",
                        "拖动圆形手柄可旋转。",
                        "选中树本身可调整大小，上面的挂饰会跟着一起缩放。"
                    ])
                }
            }
        }
    }
}

struct DecorationsPane: View {
    private let columns = Array(repeating: GridItem(.fixed(88)), count: 6)

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.groupSpacing) {
            SettingsCard("摆放装饰") {
                SettingBlock(first: true) {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach([DecorationKind.present, .candyCane, .gingerbread, .lantern, .reindeer, .sled,
                                 .stocking, .mistletoe, .holly, .bells, .wreath]) { kind in
                            ArtGridButton(imageName: kind.imageName, symbol: nil, title: kind.title,
                                          selected: false, tint: .pink) {
                                SnowController.shared.place(kind: kind.rawValue)
                            }
                        }
                    }
                }
            }
            SettingsCard("使用说明") {
                SettingBlock(first: true) {
                    InfoList(lines: [
                        "拖出装饰。礼物、灯笼和驯鹿立在雪中；袜子、冬青和花环悬挂起来。",
                        "点击一个装饰可连续放置：逐次点击或拖动排成一排。右键停止。",
                        "点击已摆放的装饰选中它，然后拖动即可移动。",
                        "拖动绿色箭头或在装饰上滚动，可调整大小。",
                        "拖动圆形手柄可旋转。",
                        "右键点击任意装饰即可收起。"
                    ])
                }
            }
        }
    }
}

struct MusicPane: View {
    @StateObject private var settings = SnowController.shared.settings
    @ObservedObject private var music = MusicController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.groupSpacing) {
            SettingsCard(footer: "启动应用后自动播放。第一次播放会把音乐下载到本机的「应用支持」目录，之后即使离线也能播放。") {
                ToggleRow("启用背景音乐", first: true, isOn: $settings.musicEnabled)
            }
            SettingsCard("播放方式") {
                SettingBlock(first: true) {
                    VStack(alignment: .leading, spacing: 12) {
                        Segmented(options: MusicMode.allCases, label: { $0.label },
                                  selection: $settings.musicMode)
                        if settings.musicMode == .specific {
                            VStack(spacing: 0) {
                                ForEach(Array(MusicController.tracks.enumerated()), id: \.element.id) { index, track in
                                    if index > 0 { RowDivider(leading: 0) }
                                    Button {
                                        settings.musicTrackIndex = index
                                        MusicController.shared.applySettings()
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: settings.musicTrackIndex == index
                                                  ? "largecircle.fill.circle" : "circle")
                                                .font(.system(size: 13))
                                                .foregroundColor(settings.musicTrackIndex == index
                                                                 ? .accentColor : Color.secondary.opacity(0.6))
                                            Text(track.title).font(.system(size: 12))
                                            Spacer()
                                            if music.currentTrack?.id == track.id && music.isPlaying {
                                                Image(systemName: "speaker.wave.2.fill")
                                                    .font(.system(size: 11))
                                                    .foregroundColor(.accentColor)
                                            }
                                        }
                                        .padding(.vertical, 7)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        } else {
                            Text("每首播完会自动随机切换到下一首。")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            SettingsCard(footer: music.isDownloading ? "正在下载音乐…" : (music.status.isEmpty ? nil : music.status)) {
                SettingRow("播放控制",
                           subtitle: music.currentTrack?.title ?? "未在播放",
                           first: true) {
                    HStack(spacing: 8) {
                        Button(music.isPlaying ? "暂停" : "播放") { MusicController.shared.togglePlay() }
                            .controlSize(.small)
                        Button("下一首") { MusicController.shared.playNext() }
                            .controlSize(.small)
                    }
                }
            }
        }
        .onChange(of: settings.musicMode) { _ in
            MusicController.shared.applySettings()
        }
    }
}

struct MyDecorationsPane: View {
    @StateObject private var decorations = SnowController.shared.decorations
    @State private var showSave = false
    @State private var showClearConfirm = false
    @State private var lookName = "平安夜"

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.groupSpacing) {
            SettingsCard {
                SettingRow("当前桌面",
                           subtitle: decorations.items.isEmpty ? "暂无装饰。" : summary,
                           first: true) {
                    HStack(spacing: 8) {
                        Button("保存造型…") { showSave = true }
                            .controlSize(.small)
                        Button(decorations.putAwayItems.isEmpty ? "收起" : "恢复") {
                            if decorations.putAwayItems.isEmpty { decorations.putAwayAll() } else { decorations.bringBack() }
                            SnowOverlay.shared.refresh()
                        }
                        .controlSize(.small)
                        Button("清除") { showClearConfirm = true }
                            .controlSize(.small)
                            .foregroundColor(.red)
                    }
                }
            }
            SettingsCard("已保存的造型") {
                if decorations.looks.isEmpty {
                    SettingBlock(first: true) {
                        Text("保存造型后可随时恢复：例如一个用于平安夜，一个用于办公室。")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                } else {
                    SettingBlock(first: true) {
                        VStack(spacing: 0) {
                            ForEach(Array(decorations.looks.enumerated()), id: \.element.id) { index, look in
                                if index > 0 { RowDivider(leading: 0) }
                                HStack(spacing: 10) {
                                    Text(look.name).font(.system(size: 13))
                                    Spacer()
                                    Button("应用") { decorations.restore(look: look); SnowOverlay.shared.refresh() }
                                        .controlSize(.small)
                                    Button("删除") { decorations.looks.removeAll { $0.id == look.id } }
                                        .controlSize(.small)
                                        .foregroundColor(.red)
                                }
                                .padding(.vertical, 7)
                            }
                        }
                    }
                }
            }
            SettingsCard("所有已摆放装饰") {
                if decorations.items.isEmpty {
                    SettingBlock(first: true) {
                        Text("桌面上还没有装饰。")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                } else {
                    SettingBlock(first: true) {
                        VStack(spacing: 0) {
                            ForEach(Array(decorations.items.enumerated()), id: \.element.id) { index, item in
                                if index > 0 { RowDivider(leading: 0) }
                                HStack(spacing: 10) {
                                    Text(itemDescription(item))
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Button("取下") { decorations.remove(item.id); SnowOverlay.shared.refresh() }
                                        .controlSize(.small)
                                }
                                .padding(.vertical, 6)
                            }
                        }
                    }
                }
            }
        }
        .alert("保存造型", isPresented: $showSave) {
            TextField("名称", text: $lookName)
            Button("保存") { decorations.saveLook(name: lookName) }
            Button("取消", role: .cancel) {}
        }
        .alert("清除所有装饰？", isPresented: $showClearConfirm) {
            Button("清除", role: .destructive) { SnowController.shared.clearDecorations() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("桌面上和已收起的装饰都会被移除，已保存的造型不受影响。")
        }
    }

    private var summary: String {
        let counts = Dictionary(grouping: decorations.items, by: \.kind).mapValues(\.count)
        return counts.map { "\($0.value) \(Self.displayName(for: $0.key))" }.sorted().joined(separator: "、")
    }

    private func itemDescription(_ item: PlacedItem) -> String {
        let name = Self.displayName(for: item.kind)
        return "\(name) · \(Self.anchorName(item.anchor))"
    }

    private static func displayName(for kind: String) -> String {
        if kind == "lights" { return "圣诞彩灯" }
        return DecorationKind(rawValue: kind)?.title ?? kind
    }

    private static func anchorName(_ anchor: String) -> String {
        switch anchor {
        case "bottom": return "屏幕底部"
        case "menu": return "菜单栏"
        case "window": return "窗口上"
        default: return "桌面"
        }
    }
}

struct WallpapersPane: View {
    @StateObject private var settings = SnowController.shared.settings
    private let columns = Array(repeating: GridItem(.flexible()), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.groupSpacing) {
            SettingsCard(footer: settings.hasManualWallpaperChoice
                         ? "已手动选择壁纸，自动壁纸已关闭。开启自动壁纸可恢复每次启动随机选择雪景。"
                         : "开启后，每次打开应用会从雪景中随机选择一张壁纸。") {
                ToggleRow("开启自动壁纸", first: true, isOn: $settings.wallpaperEnabled)
            }
            SettingsCard("雪景") {
                SettingBlock(first: true) {
                    wallpaperGrid(Wallpaper.snowyScenes)
                }
            }
            SettingsCard("窗外风景") {
                SettingBlock(first: true) {
                    wallpaperGrid(Wallpaper.windowViews)
                }
            }
        }
    }

    @ViewBuilder
    private func wallpaperGrid(_ items: [Wallpaper]) -> some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(items) { wallpaper in
                let selected = settings.lastWallpaper == wallpaper.base
                Button { SnowController.shared.setWallpaper(wallpaper) } label: {
                    VStack(spacing: 6) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                            if let image = Art.thumbnail(for: wallpaper.base) {
                                Image(nsImage: image)
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                                    .frame(height: 100)
                                    .clipped()
                            }
                        }
                        .frame(height: 100)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(selected ? Color.accentColor : Color.primary.opacity(0.08),
                                        lineWidth: selected ? 2.5 : 1)
                        )
                        .overlay(alignment: .topTrailing) {
                            if settings.hasManualWallpaperChoice && selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 21, weight: .semibold))
                                    .foregroundColor(.white)
                                    .background(Circle().fill(Color.green).padding(2))
                                    .padding(6)
                            }
                        }
                        Text(wallpaper.title)
                            .font(.system(size: 10))
                            .foregroundColor(selected ? .primary : .secondary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}
