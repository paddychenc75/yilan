import SwiftUI

/// 底部缩略图栏（设计稿 .dock）：上面一行文件信息，下面横向缩略图
struct ThumbnailDock: View {
    /// 信息行中间的五颗星（spec R2）：当前文件的星级（没读出来时 nil）、能不能评、点击
    var rating: Int? = nil
    var canRate = false
    var onRate: ((Int) -> Void)? = nil
    /// 信息行给五颗星留位置
    var reservesStars = true
    let items: [MediaItem]
    let current: MediaItem?
    let meta: DockMeta
    let width: CGFloat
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
    @State private var hovered = ShotHooks.stripHover

    var body: some View {
        VStack(spacing: 6) {
            MetaLine(meta: meta, rating: rating, canRate: canRate, onRate: onRate, stripHovered: hovered, reservesStars: reservesStars,
                     previewPopover: previewPopover, tagsPanel: tagsPanel, onPeek: onPeek)
            ThumbnailStrip(items: items, current: current, fresh: fresh, ratings: ratings, previewSeen: previewSeen,
                           tags: tags, protectedURLs: protectedURLs, pairBadges: pairBadges, onSelect: onSelect, onContext: onContext,
                           onScrollView: onStripScrollView, onScroller: onStripScroller)
                .frame(height: 62)
        }
        .padding(EdgeInsets(top: 9, leading: 12, bottom: 10, trailing: 12))
        .frame(width: width)
        .regularGlass(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onHover { inside in if !ShotHooks.stripHover { hovered = inside } }
    }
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
    var trailingHead: String { liveFormat == nil && peek == nil ? trailing : trailing + " · " }
    var trailingFormat: String { liveFormat ?? peek?.format ?? "" }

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
        HStack(spacing: 5) {
            Text(state == .loading ? String(localized: "正在载入 RAW…", comment: "信息行文件名后的小标：临时查看 RAW、RAW 还没解出来（PR-228）")
                                   : String(localized: "正在看 RAW", comment: "信息行文件名后的小标：正在临时查看 RAW（PR-229）"))
            if state == .viewing {
                Image(systemName: "xmark").font(.system(size: 7, weight: .bold)).opacity(0.8)
            }
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(state == .loading ? Theme.text2 : .white)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(height: 16)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(.white.opacity(state == .loading ? 0.1 : hovered ? 0.38 : 0.22)))
        .contentShape(Rectangle())
        .fixedSize()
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
            .foregroundStyle(.white.opacity(0.72))
            .frame(width: Self.width)
            .help(help.map { Text(verbatim: $0) } ?? Text("已保护（文件已锁定）", comment: "信息面板、小锁悬停提示（TX-L02）"))
    }
}

/// 缩略图左上角的小锁（设计稿 314）：和星标同一种深色小角标，16 × 16，圆角 5，底 #000 78%，白色实心小锁
struct LockBadge: View {
    static let size: CGFloat = 16

    var body: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: Self.size, height: Self.size)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.black.opacity(0.78)))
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

/// 「相机预览图」小标签（设计稿第 07 章）：高 16、圆角 5、黄字、黄 16% 底。
/// 可以点时（PV2，设计稿 341）：悬停底加深到 28% 并加 1pt 黄描边，气泡打开时底 34%
struct PreviewTag: View {
    let text: String
    var fill: Double = 0.16
    var stroke = false

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Theme.previewTag)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: 16)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.yellow.opacity(fill)))
            .overlay {
                if stroke { RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.previewTag.opacity(0.6), lineWidth: 1) }
            }
            .fixedSize()
    }
}

/// 信息行让位规则（spec R2-06，2026-11-18 改定）：左边只放名称，尺寸永远在右边一组
/// 「4032 × 3024 · 2.3 MB · JPEG」。右边放不下时先隐藏「大小 · 格式」，再隐藏尺寸；
/// 名称放不下就中间截断（悬停显示全名），和星之间至少 16。左右两半互不影响；视频中间留空，两边位置不变
struct InfoRowLayout: Equatable {
    var showDims: Bool
    var showTrailing: Bool
    /// 每一半最多多宽
    var side: CGFloat
    /// 文件名后面的标签放得下（spec C1-07：标签在尺寸之后让位，文件名最后才截断）
    var showTag = false
    /// 标签显示时，文件名最多多宽
    var nameMax: CGFloat { showTag ? max(0, side - tagWidth - InfoRowLayout.spacing) : side }
    var tagWidth: CGFloat = 0

    /// 标签显示时文件名至少留多宽，不够就不显示标签
    static let minNameWithTag: CGFloat = 72

    static let starsWidth: CGFloat = 110       // 5 颗 × 22
    static let gap: CGFloat = 16
    static let spacing: CGFloat = 8
    /// 尺寸和「大小 · 格式」之间的「·」多占的宽度
    static let separator: CGFloat = 14

    /// stars：中间要不要给五颗星留位置。不留时两半各多出一些宽度
    /// keepsTrailing：合成的一项（v0.7 PR-56、设计稿 443）：「大小 · RAW + JPEG」留着，尺寸先让位
    static func decide(width: CGFloat, dims: CGFloat?, trailing: CGFloat, tag: CGFloat = 0, name: CGFloat = 0,
                       stars: Bool = true, keepsTrailing: Bool = false) -> InfoRowLayout {
        let side = max(0, (width - (stars ? starsWidth : 0)) / 2 - (stars ? gap : gap / 2))
        var layout: InfoRowLayout
        if let d = dims {
            if d + separator + spacing + trailing <= side {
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

/// 缩略图栏上方一行：左（名称 + 尺寸）、中（星，永远居中）、右（尺寸 · 时长 · 大小 · 格式）
struct MetaLine: View {
    let meta: DockMeta
    var rating: Int? = nil
    var canRate = false
    var onRate: ((Int) -> Void)? = nil
    /// 鼠标在缩略图栏里（没评的星描边变亮）
    var stripHovered = false
    /// 中间给星留位置
    var reservesStars = true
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

    var body: some View {
        GeometryReader { geo in
            let hasDims = meta.failed || meta.dimensions != nil
            let layout = InfoRowLayout.decide(width: geo.size.width, dims: hasDims ? dimsWidth : nil, trailing: trailingWidth,
                                              tag: marksWidth, name: nameWidth, stars: reservesStars, keepsTrailing: meta.keepsTrailing)
            ZStack {
                HStack(spacing: 0) {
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
                    .frame(maxWidth: layout.side, alignment: .leading)
                    Spacer(minLength: 0)
                    HStack(spacing: InfoRowLayout.spacing) {
                        if layout.showDims { dimsView.fixedSize() }
                        if layout.showDims, layout.showTrailing {
                            Text(verbatim: "·").font(Theme.mono(11, .regular)).foregroundStyle(Theme.text2)
                        }
                        if layout.showTrailing { trailing.fixedSize() }
                    }
                }
                if let onRate {
                    InfoRowStars(rating: rating ?? 0, enabled: canRate, stripHovered: stripHovered,
                                 tipRoomRight: layout.side - (layout.showTrailing ? trailingWidth : 0)
                                     - (layout.showDims ? dimsWidth + InfoRowLayout.spacing + InfoRowLayout.separator : 0),
                                 onRate: onRate)
                }
                // 测量用，不显示
                ZStack {
                    nameText.fixedSize().measure { nameWidth = $0 }
                    dimsView.fixedSize().measure { dimsWidth = $0 }
                    trailing.fixedSize().measure { trailingWidth = $0 }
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
        .padding(.horizontal, 4)
        .frame(height: 16)
    }

    /// 色点、黄标一起的宽度（之间距 6）
    private var marksWidth: CGFloat {
        let parts = [meta.peek?.chip == nil ? 0 : peekChipWidth, meta.locked ? InfoRowLock.width : 0,
                     TagDotStyle.infoRow.width(meta.tagColors.count), meta.tag == nil ? 0 : tagWidth].filter { $0 > 0 }
        return parts.reduce(0, +) + CGFloat(max(0, parts.count - 1)) * 6
    }

    private var nameText: some View {
        Text(meta.name)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
    }

    @ViewBuilder private var dimsView: some View {
        if meta.failed {
            Text("无法读取").font(.system(size: 11.5)).foregroundStyle(Theme.text2)
        } else if let d = meta.dimensions {
            Text(d).font(Theme.mono(11, .regular)).foregroundStyle(Theme.text2)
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
                            .foregroundStyle(peekFormatHovered ? Color.white : Theme.text2)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(.white.opacity(peekFormatHovered ? 0.22 : 0)))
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
        .font(Theme.mono(11, .regular))
        .foregroundStyle(Theme.text2)
        .lineLimit(1)
    }
}

/// 横向缩略图：LazyHStack 只渲染可见的格子，上千张也流畅；选中项自动滚到中间
struct ThumbnailStrip: View {
    let items: [MediaItem]
    let current: MediaItem?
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

    /// 缩略图条的滚动位置（绑在 ScrollView 上，跟着居中、触控板滚动一起变）。滚轮横滚经由它，不在 SwiftUI 背后直接改 NSClipView：
    /// 否则 macOS 15 上缩略图条一刷新，就把位置拉回 SwiftUI 记着的地方（滚轮滚缩略图栏时来回抽搐，TW-06）
    @State private var position = ScrollPosition()
    @State private var fadeLeading = false
    @State private var fadeTrailing = false
    /// 鼠标位置记在引用里，不是界面状态：鼠标每动一下都改它，不能因此重画整条缩略图栏；只有 tipsHidden 变了才重画
    @State private var tipGate = StripTipGate.Box()
    @State private var tipsHidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 6) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            // 被两端 28pt 渐隐区遮住的格子不画星级角标（spec R3-03）
                            ThumbnailCell(item: item, selected: item == current, fresh: fresh.contains(item.url),
                                          rating: ratings[item.url] ?? 0,
                                          badgeZone: (fadeLeading ? 28 : 0)...(geo.size.width - (fadeTrailing ? 28 : 0)),
                                          previewSeen: previewSeen.contains(item.url),
                                          tagColors: FinderTags.dotColors(tags[item.url] ?? []),
                                          locked: protectedURLs.contains(item.url), pairBadge: pairBadges[item.url],
                                          tipHidden: tipsHidden)
                                .id(item.id)
                                .onTapGesture { onSelect(index) }
                                .onRightClick { onContext(index) }
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 62)
                    // 数量少时整体居中
                    .frame(minWidth: geo.size.width)
                    .background(EnclosingScrollViewFinder(found: onScrollView))
                }
                .scrollIndicators(.never)
                .coordinateSpace(name: ThumbnailStrip.space)
                .onScrollGeometryChange(for: [Bool].self) { g in
                    [g.contentOffset.x > 1, g.contentOffset.x + g.containerSize.width < g.contentSize.width - 1]
                } action: { _, edges in
                    fadeLeading = edges[0]
                    fadeTrailing = edges[1]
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
                    scroll(proxy, animated: false)
                    onScroller { x, animated in scrollTo(x: x, animated: animated) }
                }
                .onChange(of: current) {
                    tipGate.gate.stripRecentred()
                    tipsHidden = true
                    scroll(proxy, animated: true)
                }
                .onChange(of: items) {
                    tipGate.gate.stripRecentred()
                    tipsHidden = true
                    scroll(proxy, animated: false)
                }
            }
            .mask(edgeMask)
        }
    }

    static let space = "thumbnailStrip"

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let id = current?.id else { return }
        if animated && !reduceMotion {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { proxy.scrollTo(id, anchor: .center) }
        } else {
            proxy.scrollTo(id, anchor: .center)
        }
    }

    /// 滚轮横滚（TW-03、TW-04）：一格带 0.18 秒减速动画，平滑滚动鼠标直接到位
    private func scrollTo(x: CGFloat, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: BrowserModel.stripNotchDuration)) { position.scrollTo(x: x) }
        } else {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { position.scrollTo(x: x) }
        }
    }

    /// 两端还有更多缩略图时渐隐 28pt（设计稿 .strip.fl / .fr）
    private var edgeMask: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [fadeLeading ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 28)
            Color.black
            LinearGradient(colors: [.black, fadeTrailing ? .clear : .black], startPoint: .leading, endPoint: .trailing)
                .frame(width: 28)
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

/// 一个缩略图格子（设计稿 .th）：76 × 52，圆角 10；选中放大 1.12 + 2pt 白圈
struct ThumbnailCell: View {
    let item: MediaItem
    let selected: Bool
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

    /// 星标的宽度（色点让位时算，spec TG1-04）
    static let ratingBadgeWidth: CGFloat = 30

    @State private var thumb: Thumbnail?
    /// thumb 是文件哪个版本的缩略图：文件在原地被改写（保存旋转等）后要换成新的（F2-02）
    @State private var thumbVersion: ThumbnailStore.Version?
    @State private var hovering = false
    @State private var fullyVisible = true

    init(item: MediaItem, selected: Bool, fresh: Bool = false, rating: Int = 0,
         badgeZone: ClosedRange<CGFloat> = -CGFloat.infinity...CGFloat.infinity, previewSeen: Bool = false,
         tagColors: [TagColor] = [], locked: Bool = false, pairBadge: TypeBadge? = nil, tipHidden: Bool = false) {
        self.item = item
        self.selected = selected
        self.fresh = fresh
        self.rating = rating
        self.badgeZone = badgeZone
        self.previewSeen = previewSeen
        self.tagColors = tagColors
        self.locked = locked
        self.pairBadge = pairBadge
        self.tipHidden = tipHidden
        // 内存里有就同步拿到，避免闪一下占位格
        let hit = ThumbnailStore.shared.cached(item)
        _thumb = State(initialValue: hit)
        _thumbVersion = State(initialValue: hit == nil ? nil : ThumbnailStore.Version(item))
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            content
            badge.padding(4)
            if fresh {
                // 设计稿 .th.new：左下角“● 新”角标
                Badge {
                    HStack(spacing: 3) {
                        Circle().fill(Theme.accent).frame(width: 5, height: 5)
                        Text("新", comment: "缩略图角标：刚出现在文件夹里的文件")
                    }
                }
                .padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .transition(.opacity)
            }
        }
        .frame(width: 76, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white, lineWidth: 2)
                    .padding(-2)
            } else if fresh {
                // 设计稿：1.5pt 白 75% 圈 + 18pt 白 28% 光晕
                RoundedRectangle(cornerRadius: 11.5, style: .continuous)
                    .strokeBorder(.white.opacity(0.75), lineWidth: 1.5)
                    .padding(-1.5)
                    .shadow(color: .white.opacity(0.28), radius: 9)
                    .transition(.opacity)
            }
        }
        .shadow(color: .black.opacity(selected ? 0.5 : 0), radius: 8, y: 6)
        .opacity(selected || fresh ? 1 : (hovering ? 0.95 : 0.66))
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
                let n = TagDotStyle.thumbnail.fitting(tagColors.count, in: 76 - 4 - left)
                if n > 0 { TagDots(colors: Array(tagColors.prefix(n)), shadow: true).padding(.top, 4).padding(.trailing, 4) }
            }
        }
        // 黄色「预览」角标同样不随没选中的缩略图压暗，始终 100%（spec PV1-03）
        .overlay(alignment: .bottomTrailing) {
            if typeBadge == .cameraPreview { PreviewBadge().padding(4) }
        }
        .scaleEffect(selected ? 1.12 : 1)
        .onGeometryChange(for: Bool.self) { proxy in
            let f = proxy.frame(in: .named(ThumbnailStrip.space))
            return f.minX >= badgeZone.lowerBound - 0.5 && f.maxX <= badgeZone.upperBound + 0.5
        } action: { fullyVisible = $0 }
        .zIndex(selected ? 1 : 0)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: selected)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        // 路径不变、内容变了（修改时间或大小变了）也重新取；取到之前先留着旧图，不闪占位格
        .task(id: item) {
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
                    .frame(width: 76, height: 52)
                    .clipped()
            } else {
                // 无法读取（设计稿 .th.err）
                ZStack {
                    Color(red: 42 / 255, green: 43 / 255, blue: 48 / 255)
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.yellow)
                }
            }
        } else {
            // 生成中（设计稿 .th.load）
            LinearGradient(
                stops: [
                    .init(color: Color(red: 37 / 255, green: 38 / 255, blue: 43 / 255), location: 0.3),
                    .init(color: Color(red: 52 / 255, green: 53 / 255, blue: 59 / 255), location: 0.5),
                    .init(color: Color(red: 37 / 255, green: 38 / 255, blue: 43 / 255), location: 0.7),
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
                    Image(systemName: "play.fill").font(.system(size: 6.5))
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
            .padding(.horizontal, 4)
            .frame(height: 15)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.black.opacity(0.62))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Theme.yellow.opacity(0.24)))
            )
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.previewTag.opacity(0.38), lineWidth: 1))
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
        .font(.system(size: 9.5, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.leading, 3)
        .padding(.trailing, 5)
        .frame(height: 15)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.black.opacity(0.58)))
        .fixedSize()
    }
}

/// 缩略图角标（设计稿 .bdg）
struct Badge<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(height: 15)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.black.opacity(0.58)))
    }
}
