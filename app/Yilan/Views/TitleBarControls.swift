import SwiftUI

/// 顶部中间的类型切换（设计稿 .seg）：高 36，内边距 3，选中项高亮像液体一样滑动
struct FilterControl: View {
    let selection: MediaFilter
    let counts: [MediaFilter: Int]
    let compact: Bool
    let onSelect: (MediaFilter) -> Void

    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MediaFilter.allCases) { filter in
                segment(filter)
            }
        }
        .padding(3)
        .frame(height: 36)
        .regularGlass(Capsule())
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.4, dampingFraction: 0.8), value: selection)
    }

    private func segment(_ filter: MediaFilter) -> some View {
        let count = counts[filter] ?? 0
        let selected = filter == selection
        return Button {
            onSelect(filter)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: filter.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .opacity(0.85)
                if !compact {
                    Text(filter.title)
                        .font(.system(size: 12.5, weight: .medium))
                }
                Text(verbatim: Formatting.count(count))
                    .font(Theme.mono(11))
                    .foregroundStyle(selected ? Color.white.opacity(0.75) : Theme.text3)
            }
            .foregroundStyle(selected ? Color.white : Color.white.opacity(0.82))
            .padding(.horizontal, compact ? 10 : 13)
            .frame(height: 28)
            .background {
                if selected {
                    Capsule()
                        .fill(Theme.selectedFill)
                        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                        .matchedGeometryEffect(id: "selection", in: highlight)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(count == 0)
        .opacity(count == 0 ? 0.32 : 1)
        .help(Text(verbatim: filter.help))
        .accessibilityLabel(filter.accessibilityLabel(count: count))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 序号胶囊：“9 / 20”
struct CounterPill: View {
    let index: Int
    let total: Int
    /// 缩略图栏隐藏或全屏时序号后面带星级“· ★4”（spec R3-05）；nil 或 0 不显示
    var rating: Int? = nil
    /// 缩略图栏隐藏或全屏时，「相机预览图」标签跟在计数后面（spec C1-08）
    var tag: String? = nil
    /// 放不下时只显示第几个（spec TB-04），悬停显示完整文字
    var short = false
    /// 当前文件夹的排序和默认不一样：数字前面多一个小标记，整颗胶囊可以点（v0.7 ST-38 至 ST-42）
    var sortMark: SortMark? = nil
    var onSortMark: () -> Void = {}

    var body: some View {
        SortMarkButton(mark: sortMark, action: onSortMark) { pill }
    }

    private var pill: some View {
        HStack(spacing: 0) {
            if sortMark != nil { SortMarkIcon() }
            Text(verbatim: short ? Formatting.count(index + 1) : "\(Formatting.count(index + 1)) / \(Formatting.count(total))")
            if let rating, rating > 0, !short {
                Text(verbatim: " · ").foregroundStyle(Theme.text3)
                StarShape().fill(Theme.Brand.sun).frame(width: 11, height: 11).padding(.trailing, 3)
                Text(verbatim: "\(rating)")
            }
            if let tag, !short { PreviewTag(text: tag).padding(.leading, 8) }
        }
            .help(sortMark != nil ? "" : short ? "\(Formatting.count(index + 1)) / \(Formatting.count(total))" : "")
            .font(Theme.mono(12))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 36)   // 和分段控件、工具组同高（36），顶部一排对齐
            .regularGlass(Capsule())
            .accessibilityLabel("第 \(index + 1) 个，共 \(total) 个")
    }
}

/// 右上角工具组（设计稿 .tools / .ib）：旋转、信息、更多
struct ToolGroup: View {
    let enabled: Bool
    let infoSelected: Bool
    /// 浏览时转过（「保存旋转」胶囊出现时旋转按钮高亮，设计稿 edit 09）
    var rotateSelected = false
    /// 视频、GIF、SVG、出错：编辑按钮置灰但仍能悬停看提示（spec ED-02）
    var editUnsupported = true
    /// 置灰的原因是相机预览图（spec C2-01）：提示换一句
    var editBlockedByPreview = false
    /// 置灰的原因是 RAW（spec C6-01）：提示先导出为 JPEG
    var editBlockedByRaw = false
    /// 显示编辑按钮（图标视图里没有）
    var showsEdit = true
    /// 图标视图里没有旋转（spec V4a-01）
    var showsRotate = true
    var onEdit: () -> Void = {}
    let onRotate: () -> Void
    let onInfo: () -> Void
    /// 「⋯」菜单里针对文件的项目（和右键菜单同一份清单，spec M4）
    var moreItems: [FileMenuItem] = []
    var onAction: (FileAction) -> Void = { _ in }
    /// 窗口很窄时缩放控件收进这里（spec E1-10 ⑤）
    var zoomState: ZoomState? = nil
    var zoomInMenu = false
    var onZoom: (ZoomCommand.Action) -> Void = { _ in }
    /// 有新版本：⋯ 按钮上的小点和菜单第一项（spec U2-04）
    var updateVersion: String? = nil
    var onUpdate: () -> Void = {}

    var body: some View {
        HStack(spacing: 2) {
            // 按钮图标是逆时针箭头，点按向左转；R 向右转、⇧R 向左转（菜单“文件 › 向右旋转”）
            if showsRotate {
                ToolButton(symbol: "arrow.counterclockwise", help: Shortcuts.help(String(localized: "向左旋转"), .rotateLeft), selected: rotateSelected, action: onRotate)
                    .disabled(!enabled)
            }
            // 编辑（spec ED-01、ED-02）：不支持时不用 disabled，好让悬停提示照常出现
            if showsEdit {
                EditEntryButton(unsupported: editUnsupported, previewOnly: editBlockedByPreview, rawOnly: editBlockedByRaw, action: onEdit)
            }
            ToolButton(symbol: "info.circle", help: Shortcuts.help(String(localized: "信息", comment: "顶部栏 ⓘ 的悬停提示（KC-166）"), .info), selected: infoSelected, action: onInfo)
                .disabled(!enabled)
            Menu {
                if let updateVersion {
                    Button(String(localized: "有新版本 v\(updateVersion)…", comment: "菜单：有新版本；%@ 是版本号"), action: onUpdate)
                    Divider()
                }
                if zoomInMenu, let zoomState {
                    Section(String(localized: "缩放 · \(ZoomPercentLabel.text(zoomState.percent))", comment: "⋯ 菜单里缩放组的标题；%@ 是当前比例")) {
                        ZoomMenuItems(state: zoomState, includeSteps: true, stepsFirst: true, onZoom: onZoom)
                    }
                    Divider()
                }
                // 不加快捷键：菜单栏已经注册了 ⌫ 等快捷键，这里再注册会按一次执行两次
                ForEach(Array(moreItems.enumerated()), id: \.offset) { _, entry in
                    if let action = entry.action {
                        Button(entry.title) { onAction(action) }.disabled(!entry.enabled)
                    } else {
                        Divider()
                    }
                }
            } label: {
                ToolButtonLabel(symbol: "ellipsis")
                    .overlay(alignment: .topTrailing) {
                        if updateVersion != nil {
                            // 直径 9，系统强调色，1pt 深色描边，距按钮上、右 3
                            Circle().fill(Theme.accent).frame(width: 9, height: 9)
                                .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
                                .padding(3)
                        }
                    }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            .help("更多")
        }
        .padding(.horizontal, 3)
        .frame(height: 36)
        .regularGlass(Capsule())
    }
}

struct ToolButton: View {
    let symbol: String
    /// 悬停提示（已经翻译好；带键的用 `Shortcuts.help` 拼，KC-165）
    let help: String
    /// 打开状态（信息面板显示时 ⓘ 高亮，白 24% 底）
    var selected = false
    /// 图形的光学校正（只挪图形，不挪按钮）
    var opticalOffset: CGSize = .zero
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) { ToolButtonLabel(symbol: symbol, selected: selected, opticalOffset: opticalOffset) }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.3)
            .help(Text(verbatim: help))
    }
}

/// 顶部工具组里的「编辑」入口：方框加铅笔。带圆圈的铅笔在非视网膜屏（1 倍）上会糊成“⊘”禁止符号，所以不用。
/// 不用裁切图标：编辑模式里不只有裁切，裁切图标看不出是“进入编辑”。
/// 不支持编辑的文件上不用 disabled，好让悬停提示照常出现
struct EditEntryButton: View {
    let unsupported: Bool
    var previewOnly = false
    /// RAW（spec C6-01）：相机预览图状态的提示优先
    var rawOnly = false
    let action: () -> Void

    var body: some View {
        ToolButton(symbol: "square.and.pencil",
                   help: previewOnly ? String(localized: "这张 RAW 显示的是相机预览图，不能直接编辑。先“导出为 JPEG”，再编辑导出的那一张。")
                       : rawOnly ? String(localized: "RAW 不能直接编辑。先“导出为 JPEG”，再编辑导出的那一张。")
                       : unsupported ? String(localized: "此类文件不支持编辑") : Shortcuts.help(String(localized: "编辑"), .edit),
                   opticalOffset: Self.opticalOffset) {
            if !unsupported { action() }
        }
        .opacity(unsupported ? 0.3 : 1)
        .accessibilityLabel(Text("编辑"))
    }

    /// 光学居中（实测 14.5pt、30 × 30 格子）：这个图形整体墨迹中心比格子中心低 0.6 点、方框本体低 1.2 点，
    /// 旁边的圆形图标只差 0.05 点，所以并排时显得往下坠；水平方向方框本体只差 0.05 点，不用挪。
    /// 往上挪 0.75 点：墨迹中心和圆形图标对齐，方框本体只低 0.45 点
    nonisolated static let opticalOffset = CGSize(width: 0, height: -0.75)
}

struct ToolButtonLabel: View {
    let symbol: String
    var selected = false
    var opticalOffset: CGSize = .zero
    @State private var hovering = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14.5, weight: .medium))
            .foregroundStyle(.white)
            .offset(opticalOffset)
            .frame(width: 30, height: 30)
            .background(Circle().fill(selected ? Theme.selectedFill : Color.white.opacity(hovering ? 0.12 : 0)))
            .contentShape(Circle())
            .onHover { hovering = $0 }
    }
}

// MARK: - 计数旁的排序标记（v0.7 ST-38 至 ST-47，设计稿 424）

/// 数字前面的小上下箭头：和文字同色，不用强调色（ST-38）
struct SortMarkIcon: View {
    var body: some View {
        Image(systemName: "arrow.up.arrow.down")
            .font(.system(size: 10, weight: .semibold))
            .padding(.trailing, 6)
            .accessibilityHidden(true)
    }
}

/// 有标记时整颗计数胶囊变成按钮：悬停变亮、提示写当前排序和怎么改回（ST-40、ST-41），点一下改回默认（ST-42）。
/// 没有标记时原样，和 0.6 一样不能点（ST-39）
struct SortMarkButton<Pill: View>: View {
    let mark: SortMark?
    let action: () -> Void
    @ViewBuilder let pill: Pill
    @State private var hovering = false

    var body: some View {
        if let mark {
            Button(action: action) {
                pill
                    .overlay(Capsule().fill(Color.white.opacity(hovering ? 0.1 : 0)).allowsHitTesting(false))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(mark.help)
            .accessibilityHint(Text(verbatim: mark.help))
        } else {
            pill
        }
    }
}

// MARK: - 边栏按钮（v0.8 SB-24 至 SB-26、SB-33，设计稿 .sbtog）

/// 标题栏左上角红绿灯后面的边栏按钮（v0.8 通栏 SB-24，设计稿 .tg9）：32 × 32 圆形，不带胶囊，图标白 82%。
/// 边栏停靠或临时浮出时是按下的样子（白 16% 底、图标白）；收起时没有底；悬停白 22% 底、图标白。
/// 铺满、全屏里叫出的顶部栏上灰 45%、点了没反应，悬停提示照常（SB-33）
struct SidebarToggleButton: View {
    /// 边栏看得见（停靠或临时浮出）：按下的样子，提示“隐藏边栏”
    let shown: Bool
    let enabled: Bool
    let action: () -> Void
    @State private var hovering = false

    static let size: CGFloat = TopBarTier.sidebarButtonWidth

    var body: some View {
        let lit = (hovering && enabled) || shown
        Image(systemName: "sidebar.left")
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(Color.white.opacity(lit ? 1 : 0.82))
            .frame(width: Self.size, height: Self.size)
            .background(background)
            .contentShape(Circle())
            .opacity(enabled ? 1 : 0.45)
            .onHover { hovering = $0 }
            .onTapGesture { if enabled { action() } }
            .help(Shortcuts.help(Self.title(shown: shown), .sidebarToggle))
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text(verbatim: Self.spoken(shown: shown)))
            .accessibilityAction { if enabled { action() } }
    }

    @ViewBuilder
    private var background: some View {
        if hovering && enabled {
            Circle().fill(Color.white.opacity(0.22))
        } else if shown {
            Circle().fill(Color.white.opacity(0.16))
        } else {
            Color.clear
        }
    }

    /// 悬停提示的名字（SB-T03、SB-T04；键由 Shortcuts.help 照“设置 › 快捷键”拼，没有键只写文字，SB-25）
    static func title(shown: Bool) -> String {
        shown ? String(localized: "隐藏边栏", comment: "边栏按钮悬停提示，边栏开着时（SB-T03）")
            : String(localized: "显示边栏", comment: "边栏按钮悬停提示，边栏收起时（SB-T04）")
    }

    /// 读屏（SB-T05、SB-T06）
    static func spoken(shown: Bool) -> String { title(shown: shown) }
}

// MARK: - 图标视图的计数（v0.8 第二轮界面准备提交从 GridChrome.swift 挪过来）

/// 图标视图右上角的计数（spec V1-14）：选中一张「10 / 46」；没有选中「46 项」；多选是强调色底的「已选 5 项」
struct GridCounterPill: View {
    enum Content: Equatable {
        case position(index: Int, total: Int)
        case total(Int)
        case selected(Int)
    }

    let content: Content
    /// 放不下时只显示数量部分（spec TB-04）
    var short = false
    /// 排序和默认不一样时的标记（v0.7 ST-38）
    var sortMark: SortMark? = nil
    var onSortMark: () -> Void = {}

    var body: some View {
        SortMarkButton(mark: sortMark, action: onSortMark) { pill }
    }

    private var pill: some View {
        HStack(spacing: 0) {
            if sortMark != nil { SortMarkIcon() }
            Text(verbatim: short ? shortText : text)
        }
            .font(isSelection ? .system(size: 12, weight: .semibold) : Theme.mono(12))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background { if isSelection { Capsule().fill(Theme.accent) } }
            .modifier(GlassUnless(plain: isSelection))
            .help(sortMark != nil ? "" : short ? text : "")
            .accessibilityLabel(Text(verbatim: text))
    }

    private var isSelection: Bool {
        if case .selected = content { return true }
        return false
    }

    var text: String {
        switch content {
        case .position(let index, let total): "\(Formatting.count(index + 1)) / \(Formatting.count(total))"
        case .total(let n): String(localized: "\(n) 项", comment: "图标视图没有选中时右上角的计数；%lld 是数量")
        case .selected(let n): String(localized: "已选 \(n) 项", comment: "多选时的计数；%lld 是数量")
        }
    }

    private var shortText: String {
        switch content {
        case .position(let index, _): Formatting.count(index + 1)
        case .total(let n), .selected(let n): Formatting.count(n)
        }
    }
}

private struct GlassUnless: ViewModifier {
    let plain: Bool
    func body(content: Content) -> some View {
        if plain { content.clipShape(Capsule()) } else { content.regularGlass(Capsule()) }
    }
}
