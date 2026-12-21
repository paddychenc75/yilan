import SwiftUI

// MARK: - 分段控件的滑动胶囊（第三轮细节稿第十三节，Look.segmentSpring 等）

/// 分段里一段的文字颜色（不加底）：未选中 74%，悬停 95%，按下 60%，选中 100%
struct SegmentLabelStyle: ButtonStyle {
    let selected: Bool
    let hovering: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let color: Color = selected ? Look.segmentTextOn
            : configuration.isPressed ? Look.segmentTextPress
            : hovering ? Look.segmentTextHover : Look.segmentTextIdle
        configuration.label
            .foregroundStyle(color)
            .animation(reduceMotion ? Look.segmentReduced : Look.segmentText, value: color)
    }
}

/// 选中那一段背后的胶囊：同一组里只有一块，选别的段时滑过去、宽度一起变（matchedGeometryEffect）；
/// 减少动态效果时不滑，旧的淡出、新的淡入（0.15 秒）
struct SegmentThumb<Thumb: View>: ViewModifier {
    let selected: Bool
    let id: String
    let namespace: Namespace.ID
    @ViewBuilder let thumb: () -> Thumb
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background {
            if selected {
                if reduceMotion {
                    thumb().transition(.opacity)
                } else {
                    thumb().matchedGeometryEffect(id: id, in: namespace)
                }
            }
        }
    }
}

extension View {
    func segmentThumb<Thumb: View>(selected: Bool, id: String, in namespace: Namespace.ID,
                                   @ViewBuilder _ thumb: @escaping () -> Thumb) -> some View {
        modifier(SegmentThumb(selected: selected, id: id, namespace: namespace, thumb: thumb))
    }

    /// 整组切换时用的动画：弹簧滑动，减少动态效果时淡入淡出
    func segmentAnimation<V: Equatable>(_ value: V, reduceMotion: Bool) -> some View {
        animation(reduceMotion ? Look.segmentReduced : Look.segmentSpring, value: value)
    }
}

/// 类型分段的选中胶囊（polish.css `.modes .seg-thumb`）
struct TypeSegmentThumb: View {
    var body: some View {
        Capsule(style: .continuous)
            .fill(Look.segmentThumbType)
            .overlay(Capsule(style: .continuous).strokeBorder(Look.segmentThumbTypeRing, lineWidth: 0.5))
            .overlay(alignment: .top) {
                Capsule(style: .continuous).strokeBorder(Look.segmentThumbTypeSheen, lineWidth: 0.5)
                    .mask(alignment: .top) { Rectangle().frame(height: 1.5) }
            }
            .lookShadow([Look.segmentThumbTypeShadow], in: Capsule(style: .continuous))
    }
}

/// 类型分段、类型菜单按钮的底板（VP-08，material.css `.modes`）：高 33，圆角 18，白 7% → 4.7%，1 点白 7% 描边
struct TypeTrack: ViewModifier {
    var height: CGFloat = FilterControl.height
    func body(content: Content) -> some View {
        content
            .frame(height: height)
            .background(RoundedRectangle(cornerRadius: FilterControl.radius, style: .continuous).fill(Look.typeTrack))
            .overlay(RoundedRectangle(cornerRadius: FilterControl.radius, style: .continuous).strokeBorder(Look.typeTrackStroke, lineWidth: 1))
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: FilterControl.radius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0x05 / 255), lineWidth: 1).padding(1)
                    .mask(alignment: .top) { Rectangle().frame(height: 3) }
                    .allowsHitTesting(false)
            }
    }
}

/// 顶部中间的类型分段（v0.8 UI-29，设计稿 .modes）：高 33、圆角 18、有底板；里面每段 27 高，左右 14，字 13 号，个数 11.5 号。
/// 选中的胶囊滑过去（第三轮细节稿第十三节）
struct FilterControl: View {
    let selection: MediaFilter
    let counts: [MediaFilter: Int]
    /// 合成一个菜单按钮（UI-30）
    let compact: Bool
    /// 640 宽那一档：菜单按钮矮一点（material.css `.micro .compact-type` 高 28）
    var micro = false
    let onSelect: (MediaFilter) -> Void

    static let height: CGFloat = 33
    static let radius: CGFloat = 18
    static let segmentHeight: CGFloat = 27

    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if compact {
            MediaTypeMenuButton(selection: selection, counts: counts, micro: micro, onSelect: onSelect)
        } else {
            HStack(spacing: 0) {
                ForEach(MediaFilter.allCases) { filter in
                    TypeSegment(filter: filter, count: counts[filter] ?? 0, selected: filter == selection,
                                highlight: highlight) { onSelect(filter) }
                }
            }
            .padding(2)
            .modifier(TypeTrack())
            .segmentAnimation(selection, reduceMotion: reduceMotion)
        }
    }
}

private struct TypeSegment: View {
    let filter: MediaFilter
    let count: Int
    let selected: Bool
    let highlight: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(filter.title)
                    .font(.system(size: 13, weight: selected ? .medium : .regular))
                Text(verbatim: Formatting.count(count))
                    .font(Look.numbers(.system(size: 11.5, weight: .regular)))
                    .tracking(0.05)
                    .opacity(selected ? 0.9 : 0.71)
            }
            .padding(.horizontal, 14)
            .frame(height: FilterControl.segmentHeight)
            .contentShape(Capsule())
            .segmentThumb(selected: selected, id: "type", in: highlight) { TypeSegmentThumb() }
        }
        .buttonStyle(SegmentLabelStyle(selected: selected, hovering: hovering && count > 0))
        .onHover { hovering = $0 }
        .disabled(count == 0)
        .opacity(count == 0 ? 0.32 : 1)
        .help(Text(verbatim: filter.help))
        .accessibilityLabel(filter.accessibilityLabel(count: count))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 类型合成的菜单按钮（UI-30，设计稿 .compact-type）：当前类型的图标加一个向下箭头；
/// 菜单里“全部 ⌘1、图片 ⌘2、视频 ⌘3”，当前那项打勾（UI-T04，键从“设置 › 快捷键”读）
struct MediaTypeMenuButton: View {
    let selection: MediaFilter
    let counts: [MediaFilter: Int]
    var micro = false
    let onSelect: (MediaFilter) -> Void
    @State private var hovering = false
    @State private var open = false
    @State private var anchor = MenuAnchor.Box()

    var body: some View {
        Button(action: popUp) {
            HStack(spacing: 5) {
                Image(systemName: selection.symbol)
                    .font(.system(size: 15, weight: .regular))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(FolderTitleButton.chevronColor)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, micro ? 6 : 8)
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: FilterControl.radius, style: .continuous)
                .fill(open ? Look.fillOn : hovering ? Look.fillHover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: FilterControl.radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .modifier(TypeTrack(height: micro ? 28 : FilterControl.height))
        .onHover { hovering = $0 }
        .background(MenuAnchor(box: anchor))
        .help(Text(verbatim: selection.help))
        .accessibilityLabel(selection.accessibilityLabel(count: counts[selection] ?? 0))
    }

    private func popUp() {
        guard let view = anchor.view else { return }
        let keymap = KeymapStore.shared.keymap
        let entries = MediaFilter.allCases.map { f in
            ContextMenuPresenter.Entry(title: String(localized: f.title), shortcut: keymap.menuKey(for: f.action)?.menuShortcut,
                                       checked: f == selection, enabled: (counts[f] ?? 0) > 0 || f == selection,
                                       run: { onSelect(f) }, image: f.symbol)
        }
        open = true
        DispatchQueue.main.async {
            ContextMenuPresenter.popUp(ContextMenuPresenter.makeMenu(entries: entries), below: view.bounds, in: view)
            open = false
            hovering = false
        }
    }
}

extension MediaFilter {
    /// 对应的快捷键动作（类型菜单里写的键，UI-T04）
    var action: ShortcutAction {
        switch self {
        case .all: .typeAll
        case .images: .typeImages
        case .videos: .typeVideos
        }
    }
}

/// 计数（v0.8 UI-33，VP-10）：画廊视图“7 / 22”，纯文字，不带胶囊；排序不是默认时前面加滑杆图标、强调色，整个可以点
struct CounterPill: View {
    let index: Int
    let total: Int
    /// 0.7 的“· ★4”：v0.8 星级挪到标题的文件名一行（UI-26），这里不再显示；参数留着不用
    var rating: Int? = nil
    /// 缩略图栏隐藏或全屏时，「相机预览图」标签跟在计数后面（spec C1-08）
    var tag: String? = nil
    /// 放不下时只显示第几个（spec TB-04），悬停显示完整文字
    var short = false
    /// 当前文件夹的排序和默认不一样：数字前面多一个小标记，整个可以点（v0.7 ST-38 至 ST-42）
    var sortMark: SortMark? = nil
    var onSortMark: () -> Void = {}

    var body: some View {
        SortMarkButton(mark: sortMark, action: onSortMark) { pill }
    }

    private var pill: some View {
        HStack(spacing: 0) {
            if sortMark != nil { SortMarkIcon() }
            if short {
                Text(verbatim: Formatting.count(index + 1))
            } else {
                Text(verbatim: Formatting.count(index + 1))
                // 斜杠淡一点（style.css `.counter em` 白 39%）
                Text(verbatim: " / ").foregroundStyle(Color.white.opacity(0x63 / 255))
                Text(verbatim: Formatting.count(total))
            }
            if let tag, !short { PreviewTag(text: tag).padding(.leading, 8) }
        }
        .help(sortMark != nil ? "" : short ? "\(Formatting.count(index + 1)) / \(Formatting.count(total))" : "")
        .modifier(CounterText(sorted: sortMark != nil))
        // 合成一个元素再给名字：不然里面的几段字各带一遍，读屏连读三遍
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(index + 1) 个，共 \(total) 个")
    }
}

/// 计数的字（material.css `.counter`、polish.css `.counter.sorted`）：12.5 号常规、等宽数字、#BBBDC0；
/// 排序改过时强调色、中等。左右各 8、高 32，和工具按钮一排
struct CounterText: ViewModifier {
    let sorted: Bool
    func body(content: Content) -> some View {
        content
            .font(Look.numbers(.system(size: 12.5, weight: sorted ? .medium : .regular)))
            .foregroundStyle(sorted ? Look.accentTint : Look.counterText)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 32)
    }
}

/// 右上角工具组（v0.8 UI-32、UI-34）：一条竖线（左右各 9）、旋转、编辑、信息、⋯，按钮之间隔 4，不带胶囊底。
/// 窗口不到 900 宽（compact）：旋转、编辑和缩放收进 ⋯ 菜单最上面一组，标题栏上只留竖线、信息、⋯
struct ToolGroup: View {
    /// 旋转能不能点：看视频、打不开时灰（UI-110、UI-112）
    let rotateEnabled: Bool
    /// 信息能不能点：打不开时灰（UI-110）
    let infoEnabled: Bool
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
    /// 缩放能不能用：看视频、打不开时灰，收进 ⋯ 菜单时菜单里也是灰的（UI-110、UI-112）
    var zoomEnabled = true
    var onZoom: (ZoomCommand.Action) -> Void = { _ in }
    /// 有新版本：⋯ 按钮上的小点和菜单第一项（spec U2-04）
    var updateVersion: String? = nil
    var onUpdate: () -> Void = {}
    /// 窗口不到 900 宽：旋转、编辑收进 ⋯（UI-34）
    var compact = false
    /// 前面的竖线（左边有计数或缩放时才画）
    var divider = true

    var body: some View {
        HStack(spacing: TopBarTier.rightSpacing) {
            // 竖线左右各留 9，再加组里的间隔 4：离两边的按钮各 13（material.css `.tools{gap:4px}` `.tools .sep{margin:0 9px}`，UI-32）
            if divider { ToolbarDivider().padding(.horizontal, 9) }
            if !compact {
                // 按钮图标是逆时针箭头，点按向左转；R 向右转、⇧R 向左转（菜单“文件 › 向右旋转”）
                if showsRotate {
                    // 灰的时候不用 disabled，好让悬停提示照常出现（UI-114）
                    ToolButton(symbol: "arrow.counterclockwise", help: Shortcuts.help(String(localized: "向左旋转"), .rotateLeft), selected: rotateSelected,
                               unavailable: !rotateEnabled, action: onRotate)
                    // 读屏读名字，不读图形名（macOS 15 上读成“arrow.counterclockwise”）
                    .accessibilityLabel(Text("向左旋转"))
                }
                // 编辑（spec ED-01、ED-02）：不支持时不用 disabled，好让悬停提示照常出现
                if showsEdit {
                    EditEntryButton(unsupported: editUnsupported, previewOnly: editBlockedByPreview, rawOnly: editBlockedByRaw, action: onEdit)
                }
            }
            ToolButton(symbol: "info.circle", help: Shortcuts.help(String(localized: "信息", comment: "顶部栏 ⓘ 的悬停提示（KC-166）"), .info), selected: infoSelected,
                       unavailable: !infoEnabled, action: onInfo)
                .accessibilityLabel(Text("信息", comment: "顶部栏 ⓘ 的悬停提示（KC-166）"))
            Menu {
                if let updateVersion {
                    Button(String(localized: "有新版本 v\(updateVersion)…", comment: "菜单：有新版本；%@ 是版本号"), action: onUpdate)
                    Divider()
                }
                if zoomInMenu {
                    // 打不开时没有比例可写，组名只写“缩放”（UI-110）
                    Section(zoomState.map { String(localized: "缩放 · \(ZoomPercentLabel.text($0.percent))", comment: "⋯ 菜单里缩放组的标题；%@ 是当前比例") }
                            ?? String(localized: "缩放")) {
                        ZoomMenuItems(state: zoomState, includeSteps: true, stepsFirst: true, enabled: zoomEnabled, onZoom: onZoom)
                    }
                    Divider()
                }
                // 窗口窄时旋转、编辑收在最上面一组（UI-34，规格 7.15 第 3 项）
                if compact && (showsRotate || showsEdit) {
                    if showsRotate {
                        Button(String(localized: "向左旋转"), action: onRotate).disabled(!rotateEnabled)
                    }
                    if showsEdit {
                        Button(String(localized: "编辑"), action: onEdit).disabled(editUnsupported)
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
        .frame(height: 32)
    }
}

/// 工具栏的竖线（参数表 toolbarDivider：1 × 16，白 14%）
struct ToolbarDivider: View {
    var body: some View {
        Rectangle().fill(Look.toolbarDivider)
            .frame(width: Look.toolbarDividerSize.width, height: Look.toolbarDividerSize.height)
            .accessibilityHidden(true)
    }
}

struct ToolButton: View {
    let symbol: String
    /// 悬停提示（已经翻译好；带键的用 `Shortcuts.help` 拼，KC-165）
    let help: String
    /// 打开状态（信息面板显示时 ⓘ 用 fillOn 底）
    var selected = false
    /// 图形的光学校正（只挪图形，不挪按钮）
    var opticalOffset: CGSize = .zero
    /// 灰的但不用 disabled（悬停提示照常出现，ED-02、UI-114）：点了不做事，没有悬停和按下的底
    var unavailable = false
    /// 按钮宽：平时 34；返回上一级的“‹”窄一点，30（画板 564）
    var width: CGFloat = ToolButtonLabel.width
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    /// 灰掉的按钮整个透明到这么多（参数表 toolDisabled，VP-53）
    nonisolated static let disabledOpacity: Double = 0.32

    var body: some View {
        let dimmed = unavailable || !isEnabled
        Button { if !dimmed { action() } } label: {
            ToolButtonLabel(symbol: symbol, selected: selected && !dimmed, opticalOffset: opticalOffset, dimmed: dimmed, width: width)
        }
            .buttonStyle(ToolPressStyle(dimmed: dimmed))
            .opacity(dimmed ? Self.disabledOpacity : 1)
            .help(Text(verbatim: help))
    }
}

/// 按下时的底（VP-02 fillPress）；灰的按钮没有（VP-53）
struct ToolPressStyle: ButtonStyle {
    var dimmed = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: ToolButtonLabel.radius, style: .continuous)
                .fill(configuration.isPressed && !dimmed ? Look.fillPress : .clear))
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
                   opticalOffset: Self.opticalOffset, unavailable: unsupported, action: action)
        .accessibilityLabel(Text("编辑"))
    }

    /// 光学居中（实测 14.5pt、30 × 30 格子）：这个图形整体墨迹中心比格子中心低 0.6 点、方框本体低 1.2 点，
    /// 旁边的圆形图标只差 0.05 点，所以并排时显得往下坠；水平方向方框本体只差 0.05 点，不用挪。
    /// 往上挪 0.75 点：墨迹中心和圆形图标对齐，方框本体只低 0.45 点
    nonisolated static let opticalOffset = CGSize(width: 0, height: -0.75)
}

/// 标题栏的图标按钮（material.css `.titlebar .ib`）：最小 34 × 32，圆角 9，图标 19；悬停 fillHover，打开 fillOn
struct ToolButtonLabel: View {
    let symbol: String
    var selected = false
    var opticalOffset: CGSize = .zero
    /// 灰的：没有悬停的底（VP-53）
    var dimmed = false
    /// 按钮宽（默认 34；“‹”是 30，画板 564）
    var width: CGFloat = Self.width
    @State private var hovering = false

    static let width: CGFloat = 34
    static let height: CGFloat = 32
    static let radius: CGFloat = 9
    /// SF Symbols 的字号：图形约 19 点高（设计稿图标 19 × 19）
    static let symbolSize: CGFloat = 16

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: Self.symbolSize, weight: .regular))
            .foregroundStyle(.white)
            .offset(opticalOffset)
            .frame(width: width, height: Self.height)
            .background(RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .fill(selected ? Look.fillOn : hovering && !dimmed ? Look.fillHover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .onHover { hovering = $0 }
    }
}

// MARK: - 计数旁的排序标记（v0.7 ST-38 至 ST-47；v0.8 UI-33 改样子）

/// 数字前面 14 的滑杆图标，颜色跟着计数（强调色，VP-10）
struct SortMarkIcon: View {
    var body: some View {
        Image(systemName: "slider.horizontal.3")
            .font(.system(size: 12, weight: .medium))
            .frame(width: 14, height: 14)
            .padding(.trailing, 5)
            .accessibilityHidden(true)
    }
}

/// 有标记时计数变成按钮：悬停 fillHover、按下 fillPress，提示 UI-T08（ST-40、UI-33），点一下改回默认（ST-42）。
/// 没有标记时原样，不能点（ST-39）
struct SortMarkButton<Pill: View>: View {
    let mark: SortMark?
    let action: () -> Void
    @ViewBuilder let pill: Pill
    @State private var hovering = false

    var body: some View {
        if let mark {
            Button(action: action) {
                pill
                    .background(RoundedRectangle(cornerRadius: ToolButtonLabel.radius, style: .continuous)
                        .fill(hovering ? Look.fillHover : .clear))
                    .contentShape(RoundedRectangle(cornerRadius: ToolButtonLabel.radius, style: .continuous))
            }
            .buttonStyle(ToolPressStyle())
            .onHover { hovering = $0 }
            .help(String(localized: "恢复默认排序", comment: "排序改过时，计数按钮的悬停提示（UI-T08）"))
            .accessibilityHint(Text(verbatim: mark.help))
        } else {
            pill
        }
    }
}

// MARK: - 返回上一级的“‹”（v0.8 FT33，画板 564，spec GO-93 至 GO-101；2026-12-21 改，spec 8.34 GO-107 至 GO-110）

/// 标题栏文件夹名按钮左边的“‹”：和边栏按钮、视图切换同一种（ToolButton），宽 30。
/// 图标视图里点了就是 ⌘↑（goEnclosingFolder），画廊视图里点了切到图标视图（BrowserModel.pressEnclosingButton）。
/// 不能点时用 unavailable 变灰（不用 disabled，悬停提示照常出现，GO-96）
struct EnclosingFolderButton: View {
    /// 能不能点（BrowserModel.enclosingButtonEnabled）
    let enabled: Bool
    /// 画廊视图里：点了切到图标视图，悬停提示和读屏都是“图标视图”（spec 8.34 GO-110）
    var iconView = false
    let action: () -> Void

    /// 按钮宽（比工具按钮的 34 窄 4：“‹”图形窄，34 宽时离文件夹图标太远）
    static let width: CGFloat = 30
    /// 和后面文件夹名按钮之间空 2
    static let spacing: CGFloat = 2
    /// 在标题里占的宽：30 + 2（TopBarTier.enclosingSlot）
    static let slot: CGFloat = width + spacing

    var body: some View {
        ToolButton(symbol: "chevron.left", help: Self.help(iconView: iconView), unavailable: !enabled, width: Self.width, action: action)
            .accessibilityLabel(Text(verbatim: Self.title(iconView: iconView)))
    }

    /// 名字（KA-28，和“前往”菜单那一项同一个字符串）
    static var title: String { String(localized: "上一级文件夹", comment: "“前往”菜单（GO-T01）") }

    /// 画廊视图里的名字：复用视图切换那一段的“图标视图”（spec 8.34 GO-110，不加新字符串）
    static var iconViewTitle: String { String(localized: "图标视图") }

    /// 读屏读的名字
    static func title(iconView: Bool) -> String { iconView ? iconViewTitle : title }

    /// 悬停提示：图标视图里“上一级文件夹（⌘↑）”（GO-97）；画廊视图里和视图切换的图标视图那一段一样，
    /// “图标视图（G）”（spec 8.34 GO-110）。键跟着“设置 › 快捷键”变，删掉键时只写名字（KC-165）
    static func help(iconView: Bool = false) -> String {
        iconView ? Shortcuts.help(iconViewTitle, .viewToggleMode) : Shortcuts.help(title, .folderEnclosing)
    }

    /// 同上，给定按键数据和布局（测试用）
    static func help(iconView: Bool = false, keymap: Keymap, layout: KeyLayout) -> String {
        iconView ? Shortcuts.help(iconViewTitle, .viewToggleMode, keymap: keymap, layout: layout)
            : Shortcuts.help(title, .folderEnclosing, keymap: keymap, layout: layout)
    }
}

// MARK: - 边栏按钮（v0.8 UI-21，设计稿 .sidebar-btn）

/// 标题栏左上角红绿灯后面的边栏按钮：34 × 32、圆角 9，图标 21。停靠或浮出时换成“开着”的图标（左栏实心），没有底；
/// 悬停时 fillHover 底。欢迎页上、窗口宽超过 800 时图标后面写“边栏”（UI-T01）。
/// 铺满、全屏里叫出的顶部栏上灰 45%、点了没反应，悬停提示照常（SB-33）
struct SidebarToggleButton: View {
    /// 边栏看得见（停靠或临时浮出）：开着的图标，提示“隐藏边栏”
    let shown: Bool
    let enabled: Bool
    /// 欢迎页、窗口宽超过 800：图标后面带文字（UI-21）
    var showsTitle = false
    let action: () -> Void
    @State private var hovering = false

    static let size: CGFloat = TopBarTier.sidebarButtonWidth
    static let height: CGFloat = 32

    var body: some View {
        Button { if enabled { action() } } label: {
            HStack(spacing: 6) {
                Image(systemName: shown ? "rectangle.leftthird.inset.filled" : "sidebar.left")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(shown ? Color(red: 0xF5 / 255, green: 0xF6 / 255, blue: 0xF7 / 255) : .white)
                    .frame(width: 22)
                if showsTitle {
                    Text("边栏", comment: "“显示”菜单：边栏的开关（SB-T01）")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .fixedSize()
                }
            }
            .padding(.horizontal, showsTitle ? 8 : 0)
            .frame(minWidth: Self.size, minHeight: Self.height, maxHeight: Self.height)
            .background(RoundedRectangle(cornerRadius: ToolButtonLabel.radius, style: .continuous)
                .fill(hovering && enabled ? Look.fillHover : .clear))
            .contentShape(RoundedRectangle(cornerRadius: ToolButtonLabel.radius, style: .continuous))
        }
        .buttonStyle(ToolPressStyle())
        .opacity(enabled ? 1 : 0.45)
        .onHover { hovering = $0 }
        .help(Shortcuts.help(Self.title(shown: shown), .sidebarToggle))
        .accessibilityLabel(Text(verbatim: Self.spoken(shown: shown)))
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

/// 图标视图右上角的计数（spec V1-14，v0.8 UI-33）：选中一张「10 / 46」；没有选中「46 项」；多选「已选 5 项」。纯文字
struct GridCounterPill: View {
    enum Content: Equatable {
        case position(index: Int, total: Int)
        case total(Int)
        case selected(Int)
        /// 有子文件夹、没有选中照片（v0.8 GF-21、GF-22、GF-24）：「3 个文件夹 · 23 项」；items 为 nil（文件夹里根本没有照片）时「3 个文件夹」
        case folders(Int, items: Int?)
        /// 选了不止一格、里面有文件夹（GF-25）：「已选 2 个文件夹 · 3 项」；items 为 0 时「已选 2 个文件夹」
        case selectedFolders(folders: Int, items: Int)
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
            .modifier(CounterText(sorted: sortMark != nil))
            .help(sortMark != nil ? "" : short ? text : "")
            .accessibilityLabel(Text(verbatim: text))
    }

    var text: String {
        switch content {
        case .position(let index, let total): "\(Formatting.count(index + 1)) / \(Formatting.count(total))"
        case .total(let n): String(localized: "\(n) 项", comment: "图标视图没有选中时右上角的计数；%lld 是数量")
        case .selected(let n): String(localized: "已选 \(n) 项", comment: "多选时的计数；%lld 是数量")
        case .folders(let f, let items?): BrowserModel.foldersAndItemsText(folders: f, items: items)
        case .folders(let f, nil): String(localized: "\(f) 个文件夹", comment: "GF-T02：只有子文件夹时的计数；%lld 是文件夹数")
        case .selectedFolders(let f, 0): String(localized: "已选 \(f) 个文件夹", comment: "GF-T04：多选，只有文件夹；%lld 是文件夹数")
        case .selectedFolders(let f, let n):
            String(localized: "已选 \(f) 个文件夹 · \(n) 项", comment: "GF-T03：多选，有文件夹也有照片；第一个 %lld 是文件夹数，第二个是照片数")
        }
    }

    private var shortText: String {
        switch content {
        case .position(let index, _): Formatting.count(index + 1)
        case .total(let n), .selected(let n): Formatting.count(n)
        case .folders(let f, let items): Formatting.count(items ?? f)
        case .selectedFolders(let f, let n): Formatting.count(n > 0 ? n : f)
        }
    }
}
