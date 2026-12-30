import SwiftUI

/// 底部缩略图栏（v0.8 第二轮界面 UI-53 至 UI-55，设计稿 material.css `.film`）：不带玻璃底、外框和阴影；
/// 上面一行居中的文件信息（高 40），下面横向缩略图（高 72）；整栏高 116。窗口矮于 550 时 34 / 66 / 102
struct ThumbnailDock: View {
    let items: [MediaItem]
    let current: MediaItem?
    let meta: DockMeta
    let width: CGFloat
    var metaInset: CGFloat = 0
    /// 窗口矮于 550（UI-53、UI-54、UI-55）
    var short = false
    var presentation = false
    /// 文件夹里刚出现的文件：高亮 2 秒
    var fresh: Set<URL> = []
    /// 星级（左上角角标，spec R3-01）
    var ratings: [URL: Int] = [:]
    let onSelect: (Int) -> Void
    /// 在第几张缩略图上点了右键（spec M2-01）
    var onContext: (Int) -> Void = { _ in }
    /// 这次运行里大图显示过相机预览图的文件（PV1 判断①）
    var previewSeen: Set<URL> = []
    /// 访达标签（缩略图右上角的色点）
    var tags: [URL: [FinderTag]] = [:]
    /// 受保护的文件（缩略图左上角的小锁）
    var protectedURLs: Set<URL> = []
    /// 合成的一项的角标（显示文件的地址 →「RAW + J」「实况」，v0.7 PR-49）
    var pairBadges: [URL: TypeBadge] = [:]
    /// 信息行的黄色「相机预览图」可以点，点了弹出气泡（PV2）
    var previewPopover: PreviewPopoverHook? = nil
    /// 「标签…」面板挂在文件名上（TG9-01）
    var tagsPanel: TagsPanelHook? = nil
    /// 缩略图条背后的滚动视图交给模型（滚轮横滚，v0.7 TW1）
    var onStripScrollView: (NSScrollView) -> Void = { _ in }
    /// 缩略图条交出「滚到某个横向位置」的办法（滚轮横滚走 SwiftUI 的滚动位置，不被拉回）
    var onStripScroller: (@escaping (CGFloat, Bool) -> Void) -> Void = { _ in }
    /// 点信息行的「RAW + JPEG」或「正在看 RAW ×」小标：临时查看 RAW / 回到 JPEG（v0.7 PR-225、PR-231）
    var onPeek: (() -> Void)? = nil
    /// 在第几张缩略图上拖动超过 4 点：把它拖出去（v0.8 DR-01，尽量做）；nil = 不能拖
    var onDragOut: ((Int) -> Void)? = nil

    var body: some View {
        let metrics = presentation ? StripMetrics.presentation : StripMetrics.make(short: short)
        VStack(spacing: 0) {
            // v0.8 SP11：信息行不再有能点的星（SP-28、SP-34）
            if !presentation {
                MetaLine(meta: meta, compact: short, previewPopover: previewPopover, tagsPanel: tagsPanel, onPeek: onPeek)
                    .padding(.horizontal, min(metaInset, max(0, (width - 115) / 2)))
            }
            ThumbnailStrip(items: items, current: current, metrics: metrics, fresh: fresh, ratings: ratings, previewSeen: previewSeen,
                           tags: tags, protectedURLs: protectedURLs, pairBadges: pairBadges, onSelect: onSelect, onContext: onContext,
                           onScrollView: onStripScrollView, onScroller: onStripScroller, onDragOut: onDragOut)
                .frame(height: metrics.railHeight)
        }
        .frame(width: width, height: metrics.dockHeight, alignment: .top)
    }
}

/// 缩略图条的尺寸（UI-55）：平时缩略图 78 × 52、当前那张 90 × 60（左右各多留 3）、间隔 11、条高 72；
/// 窗口矮于 550 时 66 × 44、78 × 52、间隔 9、条高 66。左右内边距 6，下面 4
struct StripMetrics: Equatable {
    var thumb: CGSize
    var selected: CGSize
    var selectedMargin: CGFloat = 3
    var spacing: CGFloat
    var railHeight: CGFloat
    var metaHeight: CGFloat
    var dockHeight: CGFloat
    var sidePadding: CGFloat = 6
    var bottomPadding: CGFloat = 4

    /// 放映底片等宽，不因翻片改变进度条上方的命中位置。
    static let presentation = StripMetrics(thumb: CGSize(width: 67, height: 45), selected: CGSize(width: 67, height: 45),
                                           selectedMargin: 0, spacing: 7, railHeight: 67, metaHeight: 0,
                                           dockHeight: 67, sidePadding: 11, bottomPadding: 0)
    static let regular = StripMetrics(thumb: CGSize(width: 78, height: 52), selected: CGSize(width: 90, height: 60),
                                      spacing: 11, railHeight: 72, metaHeight: 40, dockHeight: 116)
    static let short = StripMetrics(thumb: CGSize(width: 66, height: 44), selected: CGSize(width: 78, height: 52),
                                    spacing: 9, railHeight: 66, metaHeight: 34, dockHeight: 102)

    static func make(short: Bool) -> StripMetrics { short ? .short : .regular }

    /// 把选中格额外的宽度分摊到整行两端，前后邻格各让出一半。间距也放进格内，
    /// 让 LazyHStack 始终按相同的步长估算，筛选从一张恢复到上千张时也不会偏一格间距。
    private var halfExtra: CGFloat { (selectedSlot - thumb.width) / 2 }

    func stripPadding(selected: Int?) -> CGFloat {
        sidePadding - spacing / 2 + (selected == nil ? 0 : halfExtra)
    }

    func stripInsets(for index: Int, selected: Int?) -> EdgeInsets {
        let gap = spacing / 2
        let start = selected.map { index <= $0 ? -halfExtra : halfExtra } ?? 0
        let end = selected.map { index >= $0 ? -halfExtra : halfExtra } ?? 0
        return EdgeInsets(top: 0, leading: gap + start, bottom: 0, trailing: gap + end)
    }

    /// ScrollPosition 的 x 从逻辑起点算，系统负责镜像，无需按 ID 让 SwiftUI 遍历整条。
    func centeredOffset(index: Int, count: Int, width: CGFloat) -> CGFloat {
        let total = sidePadding * 2 + selectedSlot + CGFloat(count - 1) * (thumb.width + spacing)
        return min(max(0, centerX(of: index, selected: index) - width / 2), max(0, total - width))
    }

    /// 当前那一格在条里占的宽（含左右多留的 3）
    var selectedSlot: CGFloat { selected.width + 2 * selectedMargin }

    /// 第 index 格的中心离条内容左边多远：当前那格变宽以后，后面的格子都往后挪（技术方案第五部分 3.7）
    func centerX(of index: Int, selected current: Int?) -> CGFloat {
        var x = sidePadding + CGFloat(index) * (thumb.width + spacing)
        if let current, current < index { x += selectedSlot - thumb.width }
        return x + (index == current ? selectedSlot : thumb.width) / 2
    }

    /// 两端渐隐的宽：还能往那边滚多少（最多 40，设计稿 `--fade-l` / `--fade-r`）
    static func fade(_ remaining: CGFloat) -> CGFloat { min(max(remaining, 0), 40).rounded() }
}

/// 缩略图栏上方的一行：左边文件名 + 尺寸，右边 时长 · 大小 · 格式
struct DockMeta: Equatable {
    var name: String
    var dimensions: String?
    var trailing: String
    var failed: Bool
    /// 文件名后面的黄色小标签（「相机预览图」，spec C1-05）
    var tag: String? = nil
    /// 文件名后面的色点（最多 3 个，从左到右）和悬停时列出的全部标签名（spec TG1-07、TG1-08）
    var tagColors: [TagColor] = []
    var tagNames: String = ""
    /// 受保护：文件名后面的小锁（LK1-03）
    var locked = false
    /// 小锁的悬停提示：合成的一项写明哪个文件锁定（PR-209）；nil 用 0.6 的文字
    var lockHelp: String? = nil
    /// 实况照片的格式段（「实况 · HEIF」，PR-54）：接在 trailing 后面，前面画实况图标
    var liveFormat: String? = nil
    /// 合成的一项：窗口窄时尺寸先让位，「大小 · RAW + JPEG」留着（PR-56）
    var keepsTrailing = false
    /// RAW + JPEG 的一项（v0.7 PR12）：格式段可以点（临时查看 RAW），看着 RAW 时文件名后面有小标
    var peek: PeekMeta? = nil

    struct PeekMeta: Equatable {
        /// 可以点的格式段：「RAW + JPEG」「RAW + HEIF」
        var format: String
        /// 格式段的悬停提示：「临时查看 RAW」，看着 RAW 时「回到 JPEG / HEIF」（PR-227）
        var formatHelp: String
        /// 文件名后面的小标（PR-228、PR-229）；没在看 RAW 时 nil
        var chip: Chip?
        /// 小标的悬停提示：「回到 JPEG」「回到 HEIF」（PR-231）
        var chipHelp: String

        enum Chip: Equatable { case loading, viewing }
    }

    /// 右边一段：实况照片在格式段前面插一个图标、RAW + JPEG 的格式段可以点，所以分成格式段前、格式段两段
    var trailingHead: String { liveFormat == nil && peek == nil ? trailing : trailing + Look.metaSeparator }
    var trailingFormat: String { liveFormat ?? peek?.format ?? "" }

    /// 有「大小 · 格式」那一段（打不开的图片只写「无法读取」，没有这一段）
    var hasTrailing: Bool { !trailing.isEmpty || liveFormat != nil || peek != nil }

    /// 文件名后面跟着的东西（小锁、色点、黄标、「正在看 RAW」）：算文件名的一部分，始终完整显示（TG1-07）
    var hasMarks: Bool { tag != nil || !tagColors.isEmpty || locked || peek?.chip != nil }
}

/// 信息行文件名后面的「正在看 RAW ×」「正在载入 RAW…」小标（设计稿 456、457 .pr-now）：
/// 高 16、圆角 5、白字 10.5 半粗、白 22% 底，悬停 38%；载入中白 10% 底、灰字、没有叉。点了回到 JPEG（PR-231）
struct PeekChip: View {
    let state: DockMeta.PeekMeta.Chip
    var help = ""
    var action: (() -> Void)? = nil
    @State private var hovered = ShotHooks.peek == "chip"

    var body: some View {
        if state == .viewing, let action {
            Button(action: action) { label }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                // 玻璃提示「回到 JPEG」（设计稿 457 ⑤：小标下方 8、左缘对齐）
                .glassTip(GlassTipContent(title: help), shown: hovered, alignment: .leading)
        } else {
            label
        }
    }

    var label: some View {
        let loading = state == .loading
        return YilanTag(text: loading ? String(localized: "正在载入 RAW…", comment: "信息行文件名后的小标：临时查看 RAW、RAW 还没解出来（PR-228）")
                                      : String(localized: "正在看 RAW", comment: "信息行文件名后的小标：正在临时查看 RAW（PR-229）"),
                        fill: .white.opacity(loading ? 0.1 : hovered ? 0.38 : 0.22),
                        textColor: loading ? YilanColor.textSecondary : nil, closes: !loading)
    }
}

/// 信息行、信息条文件名后面的小锁（设计稿 316）：线条图标 12，白 72%；悬停提示「已保护（文件已锁定）」
struct InfoRowLock: View {
    static let width: CGFloat = 11
    /// 合成的一项写明哪个文件锁定（PR-209）
    var help: String? = nil

    var body: some View {
        Image(systemName: "lock")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Look.metaLockGlyph)
            .frame(width: Self.width)
            .help(help.map { Text(verbatim: $0) } ?? Text("已保护（文件已锁定）", comment: "信息面板、小锁悬停提示（TX-L02）"))
    }
}

/// 缩略图左上角的小锁（设计稿 314；v0.8 第二轮界面 VP-30）：16 × 16 的玻璃胶囊（参数表 badge），白色实心小锁
struct LockBadge: View {
    static let size: CGFloat = 16

    var body: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: Self.size, height: Self.size)
            .lookBadgeCapsule()
            .accessibilityLabel(Text("已保护（文件已锁定）", comment: "信息面板、小锁悬停提示（TX-L02）"))
    }
}

/// 信息行、信息条里文件名后面的色点（设计稿 316）：悬停列出全部标签名
struct InfoRowTagDots: View {
    let colors: [TagColor]
    let names: String

    var body: some View {
        TagDots(colors: colors, style: .infoRow).help(names)
    }
}

/// “相机预览图”小标签。可以点时（PV2，设计稿 341）悬停底加深到 28% 并加 1pt 黄描边，气泡打开时底 34%
struct PreviewTag: View {
    let text: String
    var fill: Double = 0.16
    var stroke = false

    var body: some View {
        YilanTag(text: text, tone: .warning, fill: Theme.yellow.opacity(fill), stroke: stroke ? Look.previewTagStroke : nil)
    }
}

/// 信息行让位规则（spec R2-06，2026-11-18 改定；v0.8 第二轮界面 UI-54 改成居中排）：
/// 左边一组是名称和它后面的标记，右边一组是「4032 × 3024　·　2.3 MB　·　JPEG」，中间一条竖线，整行居中。
/// 每组最多占整行宽的一半减去竖线那一段的一半。右边放不下时先隐藏「大小 · 格式」，再隐藏尺寸；
/// 名称放不下就中间截断（悬停显示全名）。两组互不影响
struct InfoRowLayout: Equatable {
    var showDims: Bool
    var showTrailing: Bool
    /// 每一组最多多宽
    var side: CGFloat
    /// 文件名后面的标签放得下（spec C1-07：标签在尺寸之后让位，文件名最后才截断）
    var showTag = false
    /// 标签显示时，文件名最多多宽
    var nameMax: CGFloat { showTag ? max(0, side - tagWidth - InfoRowLayout.spacing) : side }
    var tagWidth: CGFloat = 0

    /// 标签显示时文件名至少留多宽，不够就不显示标签
    static let minNameWithTag: CGFloat = 72

    /// 两组之间：竖线（1 像素）两边各隔 12（UI-54）
    static let gap: CGFloat = 2 * Look.metaGap + 1
    /// 文件名和它后面的标记之间
    static let spacing: CGFloat = 8
    /// 尺寸和「大小 · 格式」之间的「　·　」多占的宽度（12 号字约 26）
    static let separator: CGFloat = 26

    /// keepsTrailing：合成的一项（v0.7 PR-56、设计稿 443）：「大小 · RAW + JPEG」留着，尺寸先让位
    static func decide(width: CGFloat, dims: CGFloat?, trailing: CGFloat, tag: CGFloat = 0, name: CGFloat = 0,
                       keepsTrailing: Bool = false) -> InfoRowLayout {
        let side = max(0, width / 2 - gap / 2)
        var layout: InfoRowLayout
        if let d = dims {
            if d + separator + trailing <= side {
                layout = .init(showDims: true, showTrailing: true, side: side)
            } else if keepsTrailing, trailing <= side {
                layout = .init(showDims: false, showTrailing: true, side: side)
            } else {
                // ① 先隐藏「大小 · 格式」 ② 再隐藏尺寸
                layout = .init(showDims: d <= side, showTrailing: false, side: side)
            }
        } else {
            layout = .init(showDims: false, showTrailing: trailing <= side, side: side)
        }
        // ③ 文件名后面的色点、黄标：算文件名的一部分，始终完整显示，文件名从中间截断让出位置（spec TG1-07，取代 v0.5 C1-07）
        if tag > 0 {
            layout.showTag = true
            layout.tagWidth = min(tag, side)
        }
        return layout
    }
}

/// 缩略图栏上方一行（UI-54，设计稿 material.css `.film .details`）：居中排，文件名和标记、一条竖线、尺寸 · 大小 · 格式。
/// 文件名 13 号中等，尺寸那段 12 号；compact（窗口矮于 550）时行高 34、12 号、尺寸那段 11 号
struct MetaLine: View {
    let meta: DockMeta
    var compact = false
    /// 黄色标签可以点（PV2）
    var previewPopover: PreviewPopoverHook? = nil
    var tagsPanel: TagsPanelHook? = nil
    /// 临时查看 RAW / 回到 JPEG（v0.7 PR12）
    var onPeek: (() -> Void)? = nil

    /// 各段文字的实际宽度（隐藏测量），决定让位
    @State private var nameWidth: CGFloat = 0
    @State private var dimsWidth: CGFloat = 0
    @State private var trailingWidth: CGFloat = 0
    @State private var tagWidth: CGFloat = 0
    @State private var peekChipWidth: CGFloat = 0
    /// 鼠标停在可以点的格式段上（PR-227：这一段变亮）
    @State private var peekFormatHovered = ShotHooks.peek == "hover"
    @Environment(\.displayScale) private var displayScale

    static func height(compact: Bool) -> CGFloat { compact ? 34 : 40 }

    var body: some View {
        GeometryReader { geo in
            let hasDims = meta.failed || meta.dimensions != nil
            let layout = InfoRowLayout.decide(width: geo.size.width, dims: hasDims ? dimsWidth : nil, trailing: trailingWidth,
                                              tag: marksWidth, name: nameWidth, keepsTrailing: meta.keepsTrailing)
            let showsTrailing = layout.showTrailing && meta.hasTrailing
            let showsRight = layout.showDims || showsTrailing
            ZStack {
                HStack(spacing: Look.metaGap) {
                    HStack(spacing: InfoRowLayout.spacing) {
                        nameText
                            .truncationMode(.middle)
                            .frame(maxWidth: layout.nameMax, alignment: .leading)
                            .fixedSize(horizontal: nameWidth <= layout.nameMax, vertical: false)
                            .help(nameWidth > layout.nameMax ? meta.name : "")   // 截断时悬停显示全名
                            .modifier(TagsPanelAnchor(hook: tagsPanel))
                        if layout.showTag {
                            HStack(spacing: 6) {
                                // 「正在看 RAW」紧跟文件名（PR-229）；顺序：小锁 → 色点 → 黄标（TG1-07）
                                if let chip = meta.peek?.chip { PeekChip(state: chip, help: meta.peek?.chipHelp ?? "", action: onPeek) }
                                if meta.locked { InfoRowLock(help: meta.lockHelp) }
                                if !meta.tagColors.isEmpty { InfoRowTagDots(colors: meta.tagColors, names: meta.tagNames) }
                                if let tag = meta.tag {
                                    if let previewPopover { PreviewTagButton(text: tag, hook: previewPopover) } else { PreviewTag(text: tag) }
                                }
                            }
                            .fixedSize()
                        }
                    }
                    if showsRight {
                        YilanDivider(axis: .vertical)
                        HStack(spacing: 0) {
                            if layout.showDims { dimsView.fixedSize() }
                            if layout.showDims, showsTrailing { Text(verbatim: Look.metaSeparator).fixedSize() }
                            if showsTrailing { trailing.fixedSize() }
                        }
                        .font(detailFont)
                        .foregroundStyle(Look.metaDetail)
                    }
                }
                .frame(width: geo.size.width)
                // 测量用，不显示
                ZStack {
                    nameText.fixedSize().measure { nameWidth = $0 }
                    dimsView.font(detailFont).fixedSize().measure { dimsWidth = $0 }
                    trailing.font(detailFont).fixedSize().measure { trailingWidth = $0 }
                    if let tag = meta.tag { PreviewTag(text: tag).measure { tagWidth = $0 } }
                    if let chip = meta.peek?.chip { PeekChip(state: chip).measure { peekChipWidth = $0 } }
                }
                .opacity(0)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .glassTipsSuppressed()   // 测量用的那一份不出提示（否则悬停时多出一个提示）
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(.bottom, 2)
        .frame(height: Self.height(compact: compact))
    }

    private var detailFont: Font { .system(size: compact ? 11 : 12).monospacedDigit() }

    /// 色点、黄标一起的宽度（之间距 6）
    private var marksWidth: CGFloat {
        let parts = [meta.peek?.chip == nil ? 0 : peekChipWidth, meta.locked ? InfoRowLock.width : 0,
                     TagDotStyle.infoRow.width(meta.tagColors.count), meta.tag == nil ? 0 : tagWidth].filter { $0 > 0 }
        return parts.reduce(0, +) + CGFloat(max(0, parts.count - 1)) * 6
    }

    private var nameText: some View {
        Text(meta.name)
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .foregroundStyle(Look.metaName)
            .lineLimit(1)
    }

    /// 尺寸那一段；打不开的图片写「无法读取」（UI-T10）
    @ViewBuilder private var dimsView: some View {
        if meta.failed {
            Text("无法读取")
        } else if let d = meta.dimensions {
            Text(verbatim: d)
        }
    }

    private var trailing: some View {
        HStack(spacing: 0) {
            Text(meta.trailingHead)
            // 实况照片：格式段前面带实况图标（设计稿 .num .pr-lvi：12 × 12，右边距 3）
            if meta.liveFormat != nil {
                Image(systemName: "livephoto").font(.system(size: 10.5, weight: .medium)).padding(.trailing, 3)
            }
            if meta.liveFormat != nil { Text(meta.trailingFormat) }
            // RAW + JPEG 的一项：格式段可以点，悬停变亮、提示「临时查看 RAW」（PR-225、PR-227；设计稿 457 .pr-fx）
            if let peek = meta.peek {
                if let onPeek {
                    Button(action: onPeek) {
                        Text(peek.format)
                            .foregroundStyle(peekFormatHovered ? Color.white : Look.metaDetail)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(peekFormatHovered ? Look.fillPress : .clear))
                            .padding(.horizontal, -5).padding(.vertical, -2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { peekFormatHovered = $0 }
                    // 玻璃提示「临时查看 RAW」/「回到 JPEG」（设计稿 457 ②：这一段下方 8、右缘对齐）
                    .glassTip(GlassTipContent(title: peek.formatHelp), shown: peekFormatHovered, alignment: .trailing)
                } else {
                    Text(peek.format)
                }
            }
        }
        .lineLimit(1)
    }
}

/// 横向缩略图：LazyHStack 只渲染可见的格子，上千张也流畅；选中项自动滚到中间
struct ThumbnailStrip: View {
    let items: [MediaItem]
    let current: MediaItem?
    var metrics: StripMetrics = .regular
    let fresh: Set<URL>
    var ratings: [URL: Int] = [:]
    var previewSeen: Set<URL> = []
    var tags: [URL: [FinderTag]] = [:]
    var protectedURLs: Set<URL> = []
    var pairBadges: [URL: TypeBadge] = [:]
    let onSelect: (Int) -> Void
    var onContext: (Int) -> Void = { _ in }
    /// 背后的 NSScrollView（v0.7 TW1）
    var onScrollView: (NSScrollView) -> Void = { _ in }
    /// 交出「滚到横向位置 x（是否动画）」：滚轮横滚经由下面的 position，SwiftUI 知道滚到了哪里
    var onScroller: (@escaping (CGFloat, Bool) -> Void) -> Void = { _ in }
    /// 拖出缩略图（v0.8 DR-01）：拖动超过 4 点时每动一下都调，模型只在第一次开始拖（实验 X11：开始拖以后手势收不到结束）
    var onDragOut: ((Int) -> Void)? = nil

    /// 缩略图条的滚动位置（绑在 ScrollView 上，跟着居中、触控板滚动一起变）。滚轮横滚经由它，不在 SwiftUI 背后直接改 NSClipView：
    /// 否则 macOS 15 上缩略图条一刷新，就把位置拉回 SwiftUI 记着的地方（滚轮滚缩略图栏时来回抽搐，TW-06）
    @State private var position = ScrollPosition()
    @State private var stripViewport = StripViewport()
    /// 两端渐隐的宽（还能往那边滚多少，最多 40）
    @State private var fadeLeading: CGFloat = 0
    @State private var fadeTrailing: CGFloat = 0
    /// 鼠标位置记在引用里，不是界面状态：鼠标每动一下都改它，不能因此重画整条缩略图栏；只有 tipsHidden 变了才重画
    @State private var tipGate = StripTipGate.Box()
    @State private var tipsHidden = false
    /// 鼠标按着的那一格
    @State private var pressedIndex: Int?
    /// 排好版后再对准一次的那件事（v0.8.1）：换了一张、滚轮滚了就取消，不和它们抢
    @State private var settling: Task<Void, Never>?
    @ViewerReduceMotion private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let currentIndex = current.flatMap { items.firstIndex(of: $0) }
            let target = currentIndex.map { metrics.centeredOffset(index: $0, count: items.count, width: geo.size.width) }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        // 被两端渐隐区遮住的格子不画星级角标（spec R3-03）
                        ThumbnailCell(item: item, selected: item == current, metrics: metrics, fresh: fresh.contains(item.url),
                                      rating: ratings[item.url] ?? 0,
                                      badgeZone: fadeLeading...max(fadeLeading, geo.size.width - fadeTrailing),
                                      previewSeen: previewSeen.contains(item.url),
                                      tagColors: FinderTags.dotColors(tags[item.url] ?? []),
                                      locked: protectedURLs.contains(item.url), pairBadge: pairBadges[item.url],
                                      tipHidden: tipsHidden, pressed: pressedIndex == index)
                            .onTapGesture { onSelect(index) }
                            // 按下缩到 97%（UI-55）：和点按同一层、同时识别，不挡点按和拖出
                            .simultaneousGesture(DragGesture(minimumDistance: 0)
                                .onChanged { _ in if pressedIndex != index { pressedIndex = index } }
                                .onEnded { _ in pressedIndex = nil })
                            .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { _ in onDragOut?(index) },
                                                 including: onDragOut == nil ? .subviews : .all)
                            .onRightClick { onContext(index) }
                            .padding(metrics.stripInsets(for: index, selected: currentIndex))
                    }
                }
                .id(metrics.thumb.width)
                .padding(.horizontal, metrics.stripPadding(selected: currentIndex))
                .filmstripRow(metrics)
                // 数量少时整体居中
                .frame(minWidth: geo.size.width)
                .background(EnclosingScrollViewFinder(found: onScrollView))
            }
            .scrollIndicators(.never)
            .coordinateSpace(name: ThumbnailStrip.space)
            .onScrollGeometryChange(for: [CGFloat].self) { g in
                [g.contentOffset.x, g.contentSize.width, g.containerSize.width]
            } action: { _, edges in
                let offset = edges[0]
                fadeLeading = StripMetrics.fade(offset)
                fadeTrailing = StripMetrics.fade(edges[1] - edges[2] - offset)
                stripViewport.bounds = FilmstripBounds(offset: offset, width: edges[2], content: edges[1])
            }
            .scrollPosition($position)
            // 挂在不跟着滚的 ScrollView 上：鼠标不动时这里的位置不变，只有真的移动了才算
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let p): tipGate.gate.mouseMoved(to: p)
                case .ended: tipGate.gate.mouseMoved(to: nil)
                }
                if tipsHidden != tipGate.gate.hidden { tipsHidden = tipGate.gate.hidden }
            }
            .onAppear {
                recentre(target)
                onScroller { x, animated in scrollTo(x: x, animated: animated) }
            }
            .onChange(of: current) {
                tipGate.gate.stripRecentred()
                tipsHidden = true
                settling?.cancel()
                scroll(target, animated: true)
            }
            .onChange(of: items) {
                tipGate.gate.stripRecentred()
                tipsHidden = true
                recentre(target)
            }
            // 窗口变窄、开关边栏：当前这张不能留在看不见的地方（v0.8.1）
            .onChange(of: geo.size.width) { recentre(target) }
            .onChange(of: metrics) { recentre(target) }
            .mask(edgeMask)
            .onHover { stripViewport.hovering = $0 }
            .overlay(alignment: .bottom) {
                StripLocator(viewport: stripViewport, metrics: metrics, count: items.count,
                             currentIndex: currentIndex,
                             jump: { scrollTo(x: $0, animated: false) },
                             home: { recentre(target) })
            }
        }
    }

    nonisolated static let space = "thumbnailStrip"

    private func scroll(_ target: CGFloat?, animated: Bool) {
        guard let target else { return }
        if animated && !reduceMotion {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { position.scrollTo(x: target) }
        } else {
            position.scrollTo(x: target)
        }
    }

    /// 不带动画地把当前这张放到中间。格子是滚到才排的，列表一下子变长（清除筛选）时第一次只按估的位置滚，
    /// 会停在离得很远的地方；等附近的格子排好，再对准两次（v0.8.1）
    private func recentre(_ target: CGFloat?) {
        scroll(target, animated: false)
        settling?.cancel()
        settling = Task { @MainActor in
            for wait in [30, 120] {
                try? await Task.sleep(for: .milliseconds(wait))
                if Task.isCancelled { return }
                scroll(target, animated: false)
            }
        }
    }

    /// 滚轮横滚（TW-03、TW-04）：一格带 0.18 秒减速动画，平滑滚动鼠标直接到位
    private func scrollTo(x: CGFloat, animated: Bool) {
        settling?.cancel()
        if animated {
            withAnimation(.easeOut(duration: BrowserModel.stripNotchDuration)) { position.scrollTo(x: x) }
        } else {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { position.scrollTo(x: x) }
        }
    }

    /// 两端还有更多缩略图时渐隐，宽度是还能往那边滚多少、最多 40（设计稿 material.css `#rail` 的 mask：
    /// 从渐隐宽的 15% 处开始由透明变到不透明）
    private var edgeMask: some View {
        HStack(spacing: 0) {
            LinearGradient(stops: [.init(color: .clear, location: 0.15), .init(color: .black, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: fadeLeading)
            Color.black
            LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .clear, location: 0.85)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: fadeTrailing)
        }
    }
}

/// 缩略图栏上文件名悬停提示的开关（macOS 15 复查第 5 条）。系统的悬停提示只在鼠标移动时重新判断鼠标下是哪一格：
/// 点了一张、缩略图栏重新居中后鼠标没动，提示还写着原来那格的文件名，可鼠标下已经换成了别的一张。
/// 所以缩略图栏重新居中（当前项变了、列表变了）时先收起提示，鼠标真的移动了再恢复，那时系统按鼠标下的那一格重新给
struct StripTipGate: Equatable {
    /// 缩略图栏里拿着它的引用（改它不触发重画）
    final class Box { var gate = StripTipGate() }

    private(set) var hidden = false
    /// 最近一次知道的鼠标位置（缩略图栏自己的坐标，不跟着内容滚）；鼠标不在缩略图栏上时为 nil
    private var mouse: CGPoint?
    /// 收起提示那一刻鼠标在哪
    private var mouseAtHide: CGPoint?

    /// 缩略图栏重新居中了：先收起提示
    mutating func stripRecentred() {
        hidden = true
        mouseAtHide = mouse
    }

    /// 鼠标在缩略图栏上移动（nil：离开了缩略图栏）。位置变了才恢复：重新排版时系统也可能报一次原地的位置
    mutating func mouseMoved(to point: CGPoint?) {
        mouse = point
        guard hidden else { return }
        if point == nil || point != mouseAtHide { hidden = false }
    }
}

/// 一个缩略图格子（UI-55、VP-29）：78 × 52，圆角 6，内圈 1 像素白 14%，没选中的 83%；
/// 当前那张 90 × 60，外面先一圈 2 点深色、再一圈 2 点白（参数表 thumbSelected）；悬停上移 2，按下缩到 97%
struct ThumbnailCell: View {
    @ViewerReduceMotion private var reduceMotion
    let item: MediaItem
    let selected: Bool
    var metrics: StripMetrics = .regular
    var fresh = false
    var rating = 0
    /// 格子完整露出时才画星级角标：允许的横向范围（缩略图栏坐标）
    var badgeZone: ClosedRange<CGFloat> = -CGFloat.infinity...CGFloat.infinity
    /// 这次运行里大图显示过它的相机预览图（PV1 判断①）
    var previewSeen = false
    /// 右上角的色点（从左到右，最多 3 个，TG1-03）
    var tagColors: [TagColor] = []
    /// 受保护：左上角星标右边的小锁（LK1-02）
    var locked = false
    /// 合成的一项的角标（PR-49、PR-50）
    var pairBadge: TypeBadge? = nil
    /// 先不给悬停提示（缩略图栏刚重新居中、鼠标还没动，见 StripTipGate）
    var tipHidden = false
    /// 鼠标按在这一格上（缩略图条在点按手势旁边同时记下，格子里不另加手势，免得挡住点按）
    var pressed = false

    /// 星标的宽度（色点让位时算，spec TG1-04）
    static let ratingBadgeWidth: CGFloat = 30

    @State private var thumb: Thumbnail?
    /// thumb 是文件哪个版本的缩略图：文件在原地被改写（保存旋转等）后要换成新的（F2-02）
    @State private var thumbVersion: ThumbnailStore.Version?
    /// 没读出来时又试了几次（BF15）
    @State private var retry = 0

    private struct ThumbRequest: Hashable {
        let item: MediaItem
        let retry: Int
    }
    @State private var hovering = false
    @State private var fullyVisible = true
    @Environment(\.displayScale) private var displayScale

    init(item: MediaItem, selected: Bool, metrics: StripMetrics = .regular, fresh: Bool = false, rating: Int = 0,
         badgeZone: ClosedRange<CGFloat> = -CGFloat.infinity...CGFloat.infinity, previewSeen: Bool = false,
         tagColors: [TagColor] = [], locked: Bool = false, pairBadge: TypeBadge? = nil, tipHidden: Bool = false, pressed: Bool = false) {
        self.item = item
        self.selected = selected
        self.metrics = metrics
        self.fresh = fresh
        self.rating = rating
        self.badgeZone = badgeZone
        self.previewSeen = previewSeen
        self.tagColors = tagColors
        self.locked = locked
        self.pairBadge = pairBadge
        self.tipHidden = tipHidden
        self.pressed = pressed
        // 内存里有就同步拿到，避免闪一下占位格
        let hit = ThumbnailStore.shared.cached(item)
        _thumb = State(initialValue: hit)
        _thumbVersion = State(initialValue: hit == nil ? nil : ThumbnailStore.Version(item))
    }

    private var size: CGSize { selected ? metrics.selected : metrics.thumb }
    private var radius: CGFloat { Look.radiusThumb }

    var body: some View {
        let sel = Look.thumbSelected
        ZStack(alignment: .bottomTrailing) {
            content
            badge.padding(4)
            if fresh {
                // 设计稿 .th.new：左下角“● 新”角标
                Badge {
                    HStack(spacing: 3) {
                        Circle().fill(Look.accent).frame(width: 5, height: 5)
                        Text("新", comment: "缩略图角标：刚出现在文件夹里的文件")
                    }
                }
                .padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        // 所有缩略图的内圈（thumbEdge）
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(Look.thumbEdge, lineWidth: Look.hairline(displayScale)))
        .overlay {
            if selected {
                // 外面先一圈 2 点深色隔开，再一圈 2 点白：黑白照片挨着也分得清（UI-55）
                RoundedRectangle(cornerRadius: radius + sel.separationWidth, style: .continuous)
                    .strokeBorder(sel.separation, lineWidth: sel.separationWidth)
                    .padding(-sel.separationWidth)
                RoundedRectangle(cornerRadius: radius + sel.ringGap + sel.ringWidth, style: .continuous)
                    .strokeBorder(sel.ring, lineWidth: sel.ringWidth)
                    .padding(-(sel.ringGap + sel.ringWidth))
            } else if fresh {
                // 设计稿：1.5pt 白 75% 圈 + 18pt 白 28% 光晕
                RoundedRectangle(cornerRadius: radius + 1.5, style: .continuous)
                    .strokeBorder(Look.thumbFreshRing, lineWidth: 1.5)
                    .padding(-1.5)
                    .shadow(color: Look.thumbFreshGlow, radius: 9)
                    .transition(.opacity)
            }
        }
        .modifier(SelectedThumbShadow(on: selected))
        .opacity(selected || fresh || hovering ? 1 : Look.thumbDimmed)
        // 星级角标画在压暗之后：不跟着格子变暗（设计稿“缩略图角标”）
        // 小锁紧跟在星标右边（间距 3），没有星标时在最左上角；同样不压暗；缩略图没出来、读不出来时不显示（LK1-02）
        .overlay(alignment: .topLeading) {
            HStack(spacing: 3) {
                if rating > 0, fullyVisible, thumb?.failed != true { RatingBadge(rating: rating) }
                if locked, fullyVisible, thumb?.image != nil { LockBadge() }
            }
            .padding(4)
        }
        // 右上角的色点：不随没选中的缩略图压暗（TG1-05）；缩略图还没出来、读不出来时不画（TG1-06）；
        // 放不下时只有色点让位，和星标之间至少留 3（TG1-04）
        .overlay(alignment: .topTrailing) {
            if !tagColors.isEmpty, thumb?.image != nil {
                let left = 4 + (rating > 0 ? Self.ratingBadgeWidth + 3 : 0) + (locked ? LockBadge.size + 3 : 0)
                let n = TagDotStyle.thumbnail.fitting(tagColors.count, in: size.width - 4 - left)
                if n > 0 { TagDots(colors: Array(tagColors.prefix(n)), shadow: true).padding(.top, 4).padding(.trailing, 4) }
            }
        }
        // 黄色「预览」角标同样不随没选中的缩略图压暗，始终 100%（spec PV1-03）
        .overlay(alignment: .bottomTrailing) {
            if typeBadge == .cameraPreview { PreviewBadge().padding(4) }
        }
        // 悬停上移 2、按下缩到 97%（当前那张不动）
        .offset(y: !reduceMotion && hovering && !selected ? -Look.thumbHoverLift : 0)
        .scaleEffect(!reduceMotion && pressed ? Look.thumbPressScale : 1)
        .padding(.horizontal, selected ? metrics.selectedMargin : 0)
        .onGeometryChange(for: Bool.self) { proxy in
            let f = proxy.frame(in: .named(ThumbnailStrip.space))
            return f.minX >= badgeZone.lowerBound - 0.5 && f.maxX <= badgeZone.upperBound + 0.5
        } action: { fullyVisible = $0 }
        .zIndex(selected ? 1 : 0)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: selected)
        .animation(.easeOut(duration: 0.17), value: hovering)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: pressed)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        // 路径不变、内容变了（修改时间或大小变了）也重新取；取到之前先留着旧图，不闪占位格
        .onReceive(NotificationCenter.default.publisher(for: ThumbnailStore.retryNotification)) { _ in
            if thumb?.failed == true { retry += 1 }   // 上次没读出来：再取一次（v0.8.1 BF15）
        }
        .task(id: ThumbRequest(item: item, retry: retry)) {
            let version = ThumbnailStore.Version(item)
            if let hit = ThumbnailStore.shared.cached(item) {
                thumb = hit
                thumbVersion = version
                return
            }
            if thumbVersion == version, thumb?.image != nil { return }
            if let t = await ThumbnailStore.shared.thumbnail(for: item) {
                thumb = t
                thumbVersion = version
            }
        }
        .help(tipHidden ? "" : item.name)
        .accessibilityElement()
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var content: some View {
        if let thumb {
            if let image = thumb.image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .clipped()
            } else {
                // 无法读取（设计稿 .th.err）
                ZStack {
                    Look.thumbErrorFill
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.yellow)
                }
            }
        } else {
            // 生成中（设计稿 .th.load）
            LinearGradient(
                stops: [
                    .init(color: Look.thumbLoadingDark, location: 0.3),
                    .init(color: Look.thumbLoadingLight, location: 0.5),
                    .init(color: Look.thumbLoadingDark, location: 0.7),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        }
    }

    private var typeBadge: TypeBadge? { TypeBadge.make(for: item, thumbnail: thumb, previewSeen: previewSeen, pair: pairBadge) }

    /// 灰色的类型角标（跟着格子一起压暗）；黄色「预览」画在上面的 overlay 里
    @ViewBuilder private var badge: some View {
        switch typeBadge {
        case .duration(let d):
            Badge {
                HStack(spacing: 2) {
                    // 三角 7 点，比数字小（第三轮细节第 36 条）
                    Image(systemName: "play.fill").font(.system(size: 5.5))
                    Text(Formatting.duration(d))
                }
            }
        case .raw: Badge { Text(verbatim: "RAW") }
        case .gif: Badge { Text(verbatim: "GIF") }
        case .rawPlus(let heif): Badge { Text(verbatim: heif ? "RAW + H" : "RAW + J") }
        case .live: LiveBadge()
        case .cameraPreview, nil: EmptyView()
        }
    }
}

/// 黄色「预览」角标（v0.6 设计稿 339）：几何同灰色角标（高 15、圆角 5、左右 4）；
/// 底：黑 62% 上叠 #FFD60A 24%；1pt 内描边 #FFE27A 38%；字 #FFE27A（和信息行的黄标同一个黄）
struct PreviewBadge: View {
    var body: some View {
        Text("预览", comment: "缩略图角标：这张 RAW 显示的是相机预览图（TX-P01）")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(Theme.previewTag)
            .padding(.horizontal, 5)
            .frame(height: 15)
            .background(
                Capsule().fill(Look.previewBadgeBase)
                    .overlay(Capsule().fill(Look.previewBadgeTint))
            )
            .overlay(Capsule().strokeBorder(Look.previewBadgeStroke, lineWidth: 1))
            .fixedSize()
    }
}

/// 实况照片的角标（设计稿 .bdg.pr-lv）：实况图标 10 +「实况」，间距 3，左右内边距 3 / 5
struct LiveBadge: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "livephoto").font(.system(size: 9, weight: .semibold))
            Text(String(localized: "badge.live", defaultValue: "实况", comment: "缩略图、图标格子的角标：实况照片（英文 LIVE）"))
        }
        .font(Look.badge.font())
        .foregroundStyle(.white)
        .padding(.leading, 4)
        .padding(.trailing, 6)
        .frame(height: 15)
        .lookBadgeCapsule()
        .fixedSize()
    }
}

/// 缩略图角标（v0.8 第二轮界面 VP-30，参数表 badge）：玻璃胶囊，字 10 号半粗、等宽数字
struct Badge<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .font(Look.badge.font())
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(height: 15)
            .lookBadgeCapsule()
    }
}

/// 缩略图栏当前那一张的阴影（参数表 thumbSelected：`0 4 12 黑 45%`）
private struct SelectedThumbShadow: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        let shadow = Look.thumbSelected.shadow[0]
        content.shadow(color: on ? shadow.color : .clear, radius: shadow.radius, y: on ? shadow.y : 0)
    }
}

// MARK: - 接口 B（v0.8 第二轮界面，技术方案第五部分 8.5）：丙的图标视图底栏单选那一行用

/// 文件信息行的排法（UI-53、UI-54）：居中排，文件名和标记、竖线、「尺寸　·　大小　·　格式」。
/// 放不下时先省略什么照 InfoRowLayout（两组各占一半减去竖线那一段；右边先去「大小 · 格式」再去尺寸，文件名从中间省略）
struct MetaLineContent: Equatable {
    let meta: DockMeta
    let maxWidth: CGFloat
    /// 窗口矮于 550 时的小一号（行高 34、字 12 / 11）
    var compact = false

    init(meta: DockMeta, maxWidth: CGFloat, compact: Bool = false) {
        self.meta = meta
        self.maxWidth = maxWidth
        self.compact = compact
    }

    /// 给定各段量出来的宽度时，哪些段显示（纯计算，同 MetaLine 里用的）
    func layout(name: CGFloat, dims: CGFloat?, trailing: CGFloat, marks: CGFloat = 0) -> InfoRowLayout {
        InfoRowLayout.decide(width: maxWidth, dims: dims, trailing: trailing, tag: marks, name: name, keepsTrailing: meta.keepsTrailing)
    }
}

/// 按 MetaLineContent 画的信息行（和缩略图栏上面那一行同一个视图）
struct MetaLineView: View {
    let content: MetaLineContent
    var previewPopover: PreviewPopoverHook? = nil
    var tagsPanel: TagsPanelHook? = nil
    var onPeek: (() -> Void)? = nil

    var body: some View {
        MetaLine(meta: content.meta, compact: content.compact, previewPopover: previewPopover, tagsPanel: tagsPanel, onPeek: onPeek)
            .frame(width: content.maxWidth)
    }
}

// VA2-12～14：定位条只移动底片，不经过换图与文件拖出路径。
struct FilmstripBounds: Equatable {
    var offset: CGFloat = 0
    var width: CGFloat = 0
    var content: CGFloat = 0
    var canScroll: Bool { width > 0 && content > width + 1 }
    var maximum: CGFloat { max(0, content - width) }

    func location(_ fraction: CGFloat) -> CGFloat {
        min(max(0, content * fraction - width / 2), maximum)
    }

    func outside(_ center: CGFloat) -> Bool {
        canScroll && (center < offset || center > offset + width)
    }
}

private extension View {
    /// 底部留白不计入居中高度。缩略图与找回按钮共用同一条轴线，独立于定位刻度。
    func filmstripRow(_ metrics: StripMetrics) -> some View {
        frame(height: metrics.railHeight - metrics.bottomPadding)
            .padding(.bottom, metrics.bottomPadding)
    }
}

@Observable final class StripViewport {
    var bounds = FilmstripBounds()
    var hovering = false
}

struct StripLocator: View {
    let viewport: StripViewport
    let metrics: StripMetrics
    let count: Int
    let currentIndex: Int?
    let jump: (CGFloat) -> Void
    let home: () -> Void
    @FocusState private var focused: Bool
    @State private var pointed: CGFloat?

    @ViewBuilder var body: some View {
        let bounds = viewport.bounds
        if bounds.canScroll, count > 1, let index = currentIndex {
            let center = metrics.centerX(of: index, selected: index)
            GeometryReader { geo in
                let span = max(1, geo.size.width - 30)
                Canvas { context, size in
                    let ticks = min(count - 1, max(5, Int(span / 40) * 5))
                    for tick in 0...ticks {
                        let f = CGFloat(tick) / CGFloat(ticks)
                        let height: CGFloat = tick.isMultiple(of: 5) ? 5 : 3
                        let rect = CGRect(x: 15 + f * span, y: (size.height - height) / 2, width: 1, height: height)
                        context.fill(Path(rect), with: .color(.white.opacity(bounds.outside(f * bounds.content) ? 0.28 : 0.85)))
                    }
                    let current = 15 + span * CGFloat(index) / CGFloat(count - 1)
                    context.fill(Path(CGRect(x: current - 1, y: 3, width: 2, height: 7)),
                                 with: .color(Color(red: 1, green: 0.88, blue: 0.66)))
                    if let pointed {
                        let rect = CGRect(x: 14 + span * pointed, y: 2, width: 2, height: 9)
                        context.fill(Path(rect), with: .color(.white))
                    }
                }
                .opacity(focused || pointed != nil || viewport.hovering ? 1 : 0)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let fraction = max(0, min(1, (drag.location.x - 15) / span))
                    pointed = fraction
                    jump(bounds.location(fraction))
                }.onEnded { _ in pointed = nil })
                .onContinuousHover { phase in
                    if case .active(let point) = phase { pointed = max(0, min(1, (point.x - 15) / span)) }
                    else { pointed = nil }
                }
                .focusable()
                .focused($focused)
                .onKeyPress(.leftArrow) { jump(max(0, bounds.offset - metrics.thumb.width - metrics.spacing)); return .handled }
                .onKeyPress(.rightArrow) { jump(min(bounds.maximum, bounds.offset + metrics.thumb.width + metrics.spacing)); return .handled }
                .onKeyPress(.return) { home(); return .handled }
                .accessibilityLabel(Text("浏览底片"))
                .accessibilityValue(Text(verbatim: "\(Int((bounds.offset / bounds.maximum * 100).rounded()))%"))
                .accessibilityAdjustableAction { direction in
                    let delta = direction == .increment ? bounds.width : -bounds.width
                    jump(min(bounds.maximum, max(0, bounds.offset + delta)))
                }
                if let pointed {
                    ScrubTooltip(text: "\(1 + Int((pointed * CGFloat(count - 1)).rounded())) / \(count)")
                        .position(x: max(50, min(geo.size.width - 50, 15 + span * pointed)), y: -18)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 13)
            .offset(y: 5)
            .frame(height: metrics.railHeight, alignment: .bottom)
            .overlay(alignment: center < bounds.offset ? .leading : .trailing) {
                if pointed == nil && bounds.outside(center) {
                    Button(action: home) {
                        HStack(spacing: 4) {
                            if center < bounds.offset { Image(systemName: "chevron.left") }
                            Text("回到第 \(index + 1) 张")
                            if center > bounds.offset { Image(systemName: "chevron.right") }
                        }
                        .font(.system(size: YilanMetrics.smallLabelSize, weight: .medium))
                        .padding(.horizontal, 10).frame(height: 29)
                        .background(.black.opacity(0.82), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.24)))
                    }
                    .buttonStyle(.plain)
                    .filmstripRow(metrics)
                }
            }
        }
    }
}
