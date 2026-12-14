import SwiftUI

/// 信息面板（设计稿 08 · 信息面板 .ip）：宽 300，圆角 22，内边距 16 / 16 / 14，厚玻璃。
/// 高度随内容，最多到距窗口底边 16；放不下时中间部分滚动。
/// 任何窗口宽度下都浮在图片上，不挤占图片区（布局规则见 StageLayout）
struct InfoPanel: View {
    nonisolated static let width: CGFloat = 300
    /// 距窗口右边、顶边
    nonisolated static let trailing: CGFloat = 16
    nonisolated static let top: CGFloat = 64

    let item: MediaItem?
    let content: InfoContent?
    let maxHeight: CGFloat
    let onClose: () -> Void
    let onReveal: () -> Void
    let onCopy: () -> Void
    let onCopyCoordinates: () -> Void
    /// 评星组（spec R3-06、R3-07）：星级（还没读出来时 nil）、保存位置、能不能评
    var rating: Int? = nil
    /// 视频没有评星组
    var showsRating = true
    var ratingLocation = ""
    var canRate = true
    var onRate: (Int) -> Void = { _ in }
    /// 相机预览图状态（spec C1-11）：预览图的像素尺寸、是不是比原片小
    var cameraPreview: CameraPreviewNote? = nil
    /// 访达标签（spec TG1-10）：没有时这一组不显示
    var tags: [FinderTag] = []
    /// 受保护：「文件」一组最后一行「保护 · 已保护（文件已锁定）」（LK1-04）
    var protected = false
    /// 「保护」一行的文字：合成的一项写明哪个文件锁定（PR-208）；nil 用 0.6 的文字
    var protectionText: String? = nil
    /// 合成的一项：「这一项的两个文件」一组、标题下的小字（PR-74 至 PR-78）
    var pair: PairSummary? = nil
    /// 两个文件星级不一样时评星组下面的小字（PR-149）
    var ratingNote: String? = nil
    /// 能去掉标签时：点胶囊上的 × 去掉（TG9-07）；不能改时为 nil
    var onRemoveTag: ((FinderTag) -> Void)? = nil
    /// 「拍摄」一组的小漏斗（FL11、FL16）：有的才画；点漏斗只看同类 / 取消
    var funnels: [CaptureFacet: Funnel] = [:]
    var onFunnel: (CaptureFacet) -> Void = { _ in }

    /// 滚动区下面还有没显示的内容
    @State private var hasMoreBelow = false
    /// 各分组全部展开时的高度、顶部和底部按钮区的高度（量出来）
    @State private var contentHeight: CGFloat = 0
    @State private var headerHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0

    /// 面板上下内边距 16 + 14，三段之间的间距 14 + 14
    nonisolated static let chromeSpacing: CGFloat = 16 + 14 + 14 + 14

    /// 中间的分组永远放在 ScrollView 里：放得下时 ScrollView 的高度就是内容的高度，不能滚、看起来和不滚动一样；
    /// 放不下时高度到面板上限为止，可以滚，底部渐隐。
    /// 为什么不按放不放得下换两种写法（以前用 ViewThatFits）：macOS 15 上不滚动的那种写法里，个别视图不绘制
    /// （v0.3.1 F1-07：第 5 颗星、「创建时间」的文字，视图在、位置对，就是没画出来；放进 ScrollView 后正常）。
    /// 在 macOS 15.7 上排除过：毛玻璃材质、量高度的隐藏副本 / ViewThatFits、悬停提示 .help 都不是原因；
    /// 把「没有拍摄信息」卡换成一行字后，丢的变成第 3 颗星和「格式」标签——不是哪个元素有问题，
    /// 而是系统在这种布局下按某种序号丢掉个别绘制项，丢哪个随内容多少变化。系统绘制问题，放进 ScrollView 规避
    var body: some View {
        let natural = contentHeight + headerHeight + footerHeight + Self.chromeSpacing
        let scrolls = Self.scrolls(naturalHeight: natural, maxHeight: maxHeight)
        let scrollHeight = Self.sectionsHeight(content: contentHeight, header: headerHeight, footer: footerHeight,
                                               maxHeight: maxHeight)
        VStack(alignment: .leading, spacing: 14) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            ScrollView(.vertical) {
                sections
                    .padding(.trailing, scrolls ? 2 : 0)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            // 不显示滚动条：接了鼠标的电脑上系统会画一条又宽又亮的常驻滚动条，和深色玻璃面板不搭
            .scrollIndicators(.never)
            .scrollDisabled(!scrolls)
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.y + geo.containerSize.height < geo.contentSize.height - 1
            } action: { _, more in
                hasMoreBelow = more
            }
            // 内容放不下时：底部渐隐，告诉人下面还有内容（设计稿 .ipb 的做法）
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, scrolls && hasMoreBelow ? .clear : .black],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 28)
                }
            }
            .frame(height: scrollHeight)
            footer
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
        }
        .padding(EdgeInsets(top: 16, leading: 16, bottom: 14, trailing: 16))
        .frame(width: Self.width)
        .thickGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 内容全部展开时放不放得下
    nonisolated static func scrolls(naturalHeight: CGFloat, maxHeight: CGFloat) -> Bool {
        naturalHeight > maxHeight + 0.5
    }

    /// 中间分组区（ScrollView）的高度：放得下就是内容高度，放不下就是面板上限减去顶部、底部和间距
    nonisolated static func sectionsHeight(content: CGFloat, header: CGFloat, footer: CGFloat, maxHeight: CGFloat) -> CGFloat {
        let room = max(0, maxHeight - header - footer - chromeSpacing)
        return min(content, room)
    }

    // MARK: - 顶部：缩略图、文件名、类型，关闭按钮

    private var header: some View {
        HStack(spacing: 10) {
            InfoThumbnail(item: item)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: content?.title ?? item?.name ?? "")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(height: 17)
                Text(verbatim: pair?.subtitle ?? content?.subtitle ?? "")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.text2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Theme.text2)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.white.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: Shortcuts.help(String(localized: "关闭信息面板", comment: "信息面板关闭按钮的悬停提示（KC-166）"), .info)))
            .accessibilityLabel(Text("关闭"))
        }
    }

    // MARK: - 分组

    @ViewBuilder
    private var sections: some View {
        if let content {
            VStack(alignment: .leading, spacing: 14) {
                if showsRating {
                    InfoSectionView(title: "评星") { ratingRows }
                    Divider14()
                }
                // 「评星」和「文件」之间（spec TG1-10）：每个标签一个胶囊，顺序和文件里一致，放不下换行
                if !tags.isEmpty {
                    InfoSectionView(title: "标签") {
                        FlowLayout(spacing: 6) {
                            ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                                TagCapsule(tag: tag, onRemove: onRemoveTag.map { remove in { remove(tag) } })
                            }
                        }
                    }
                    Divider14()
                }
                // 「文件」上面：这一项的两个文件（PR-75）
                if let pair {
                    InfoSectionView(title: "这一项的两个文件", accessory: {
                        Text(verbatim: pair.totalText).font(.system(size: 10.5)).foregroundStyle(Theme.text3)
                    }) { PairFilesView(pair: pair) }
                    Divider14()
                }
                InfoSectionView(title: "文件") {
                    InfoRows(rows: fileRows(content))
                    if let cameraPreview { CameraPreviewNoteView(note: cameraPreview) }
                }
                if let video = content.video {
                    Divider14()
                    InfoSectionView(title: "视频") { InfoRows(rows: video) }
                }
                if content.hasCapture {
                    Divider14()
                    InfoSectionView(title: "拍摄") {
                        if !content.captureTop.isEmpty { InfoRows(rows: content.captureTop, funnels: funnels, onFunnel: onFunnel) }
                        if !content.tiles.isEmpty {
                            ExposureTiles(tiles: content.tiles, funnels: funnels, onFunnel: onFunnel).padding(.vertical, 2)
                        }
                        if !content.captureBottom.isEmpty { InfoRows(rows: content.captureBottom) }
                    }
                } else if content.isComplete && content.video == nil {
                    // 视频没有拍摄信息时不显示这一组；图片显示一行说明
                    Divider14()
                    InfoSectionView(title: "拍摄") { NoCaptureNote() }
                }
                if let location = content.location {
                    Divider14()
                    InfoSectionView(title: "位置", accessory: {
                        Button(action: onCopyCoordinates) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.text2)
                                .frame(width: 22, height: 22)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.08)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(Text("拷贝坐标"))
                    }) { InfoRows(rows: location) }
                }
            }
        }
    }

    /// 「文件」一组的行。相机预览图状态下：读不到原片尺寸（系统给的就是预览图的尺寸或没有）时不写「像素尺寸」，
    /// 并在大小后面加一行「当前显示」（spec C1-11）
    private func fileRows(_ content: InfoContent) -> [InfoRow] {
        var rows = cameraPreviewRows(content)
        if protected {
            rows.append(InfoRow(label: BrowserModel.protectionTitle,
                                value: protectionText ?? String(localized: "已保护（文件已锁定）", comment: "信息面板、小锁悬停提示（TX-L02）")))
        }
        return rows
    }

    private func cameraPreviewRows(_ content: InfoContent) -> [InfoRow] {
        guard let cameraPreview else { return content.file }
        let sizeLabel = String(localized: "像素尺寸")
        var rows = content.file
        if !cameraPreview.hasOriginalSize { rows.removeAll { $0.label == sizeLabel } }
        let shown = InfoRow(label: String(localized: "当前显示"),
                            value: String(localized: "预览图 · \(cameraPreview.sizeText)", comment: "信息面板：当前显示的是相机预览图；%@ 是宽 × 高"), mono: true)
        let at = rows.firstIndex { $0.label == sizeLabel }.map { $0 + 1 } ?? min(2, rows.count)
        rows.insert(shown, at: at)
        return rows
    }

    /// 评星组里从上到下的几行
    enum RatingPart: Hashable { case stars, note, location }

    /// 评星组的顺序：五颗星；两个文件星级不一样时的说明紧贴星星下面；最后是 0.6 的「保存位置」
    /// （v0.7 设计稿对照，负责人 2026-12-07 定：说明原来在「保存位置」下面）
    static func ratingParts(hasNote: Bool) -> [RatingPart] {
        hasNote ? [.stars, .note, .location] : [.stars, .location]
    }

    /// 评星组：可以点的五颗星 + “N 星 / 未评星”，（星级不一样时的说明，）下面一行保存位置
    private var ratingRows: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Self.ratingParts(hasNote: ratingNote != nil), id: \.self) { part in
                switch part {
                case .stars: starsLine
                case .note: PairNote(text: ratingNote ?? "")
                case .location: locationLine
                }
            }
        }
    }

    private var starsLine: some View {
        HStack(spacing: 10) {
            StarRow(rating: rating ?? 0, size: 16, spacing: 3, enabled: canRate, onRate: onRate)
                .opacity(canRate ? 1 : 0.4)
            Spacer(minLength: 0)
            Group {
                if let rating {
                    rating > 0 ? Text("\(rating) 星", comment: "星级值") : Text("未评星")
                } else {
                    Text("正在读取…", comment: "信息面板：星级还没读出来")
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
        }
        .frame(minHeight: 17)
    }

    private var locationLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("保存位置").font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize()
            Spacer(minLength: 0)
            Text(verbatim: ratingLocation)
                .font(Theme.mono(11.5))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(minHeight: 17)
    }

    // MARK: - 底部按钮

    private var footer: some View {
        HStack(spacing: 8) {
            Button(action: onReveal) {
                Label("在访达中显示", systemImage: "arrow.up.forward.square")
            }
            Button(action: onCopy) {
                Label("拷贝信息", systemImage: "doc.on.doc")
            }
            .disabled(content == nil)
        }
        .buttonStyle(PanelButtonStyle())
    }
}

/// 分组标题（设计稿 .ip h5：10.5pt 粗体，字距 0.06em，白 44%）+ 内容，间距 8
private struct InfoSectionView<Accessory: View, Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let accessory: Accessory
    @ViewBuilder let content: Content

    init(title: LocalizedStringKey, @ViewBuilder accessory: () -> Accessory = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                // 英文全大写显示，和筛选面板的分区小标题一样（负责人 2026-12-07 定照设计稿统一英文）
                Text(title)
                    .textCase(.uppercase)
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.63)
                    .foregroundStyle(Theme.text3)
                Spacer(minLength: 0)
                accessory
            }
            .frame(minHeight: 13)
            content
        }
    }
}

/// 一组“名称 — 数值”（设计稿 .kv：行距 7，名称白 68%，数值 500 字重，数字用 SF Mono 11.5）
private struct InfoRows: View {
    let rows: [InfoRow]
    var funnels: [CaptureFacet: Funnel] = [:]
    var onFunnel: (CaptureFacet) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(rows) { row in
                if let facet = row.facet, let funnel = funnels[facet] {
                    FunnelInfoRow(row: row, funnel: funnel) { onFunnel(facet) }
                } else {
                    InfoRowLine(row: row)
                }
            }
        }
    }
}

/// 一行「名称 — 数值」
private struct InfoRowLine<Accessory: View>: View {
    let row: InfoRow
    var spacing: CGFloat = 10
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: spacing) {
            Text(verbatim: row.label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.text2)
                .fixedSize()
            Spacer(minLength: 0)
            Text(verbatim: row.value)
                .font(row.mono ? Theme.mono(11.5) : .system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(Text(verbatim: row.value))
            accessory
        }
        .frame(minHeight: 17)   // 设计稿行高 1.4（12pt → 17）
    }
}

extension InfoRowLine where Accessory == EmptyView {
    init(row: InfoRow) { self.init(row: row) { EmptyView() } }
}

/// 带小漏斗的一行（设计稿 422 .kv div.hv）：鼠标移上去整行浅色底（白 9%，圆角 7，向外扩 7 / 4），右端出现小漏斗；
/// 正在按它筛选时漏斗常亮（强调色），不用悬停（FL-92、FL-96）。点的是漏斗，不是整行（FL-94）
private struct FunnelInfoRow: View {
    let row: InfoRow
    let funnel: Funnel
    let action: () -> Void
    @State private var hovering = false

    init(row: InfoRow, funnel: Funnel, action: @escaping () -> Void) {
        self.row = row
        self.funnel = funnel
        self.action = action
        _hovering = State(initialValue: ShotHooks.funnel == row.facet.map { "\($0)" })
    }

    var body: some View {
        let active = funnel.state == .active
        InfoRowLine(row: row, spacing: 8) {
            if hovering || active {
                FunnelButton(active: active, size: 20, funnel: funnel, shotHover: ShotHooks.funnel == row.facet.map { "\($0)" }, action: action)
                    .frame(width: 20, height: 17)
                    .padding(.trailing, -2)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.white.opacity(hovering ? 0.09 : 0))
                .padding(.horizontal, -7)
                .padding(.vertical, -4)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// 小漏斗（设计稿 .ip .fb）：圆，白 14% 底；常亮时强调色底。图形 11。
/// 悬停提示是玻璃提示（设计稿 421、422：右缘对齐漏斗，数量灰色）
private struct FunnelButton: View {
    let active: Bool
    let size: CGFloat
    let funnel: Funnel
    let action: () -> Void
    @State private var hovering: Bool

    init(active: Bool, size: CGFloat, funnel: Funnel, shotHover: Bool = false, action: @escaping () -> Void) {
        self.active = active
        self.size = size
        self.funnel = funnel
        self.action = action
        _hovering = State(initialValue: shotHover)
    }

    var body: some View {
        Button(action: action) {
            FunnelIcon(size: size * 0.55)
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(active ? AnyShapeStyle(Theme.accent)
                                          : AnyShapeStyle(Color.white.opacity(hovering ? 0.22 : 0.14))))
                .contentShape(Circle())
                .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(funnel.help)
        .glassTip(funnel.tip, shown: hovering, alignment: .trailing, accessibilityHint: false)
    }
}

/// 光圈 / 快门 / ISO / 焦距四个小方块（设计稿 .exif：间距 6，圆角 9，白 8% 底）
private struct ExposureTiles: View {
    let tiles: [InfoTile]
    var funnels: [CaptureFacet: Funnel] = [:]
    var onFunnel: (CaptureFacet) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tiles) { tile in
                ExposureTile(tile: tile, funnel: tile.facet.flatMap { funnels[$0] }) {
                    if let facet = tile.facet { onFunnel(facet) }
                }
            }
        }
    }
}

/// 一个参数格。焦距格有小漏斗时（设计稿 422 .exif div.hv / .fon）：悬停变亮（白 17%）、右上角出现 18 的小漏斗；
/// 正在按这个焦段筛选时一圈 1.5 的强调色描边，漏斗常亮（FL-93、FL-96）
private struct ExposureTile: View {
    let tile: InfoTile
    let funnel: Funnel?
    let action: () -> Void
    @State private var hovering = ShotHooks.funnel == "focal"

    var body: some View {
        let active = funnel?.state == .active
        let lit = funnel != nil && hovering
        VStack(spacing: 2) {
            Text(verbatim: tile.value)
                .font(Theme.mono(11.5))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(verbatim: tile.label)
                .font(.system(size: 9.5))
                .foregroundStyle(Theme.text3)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(lit ? 0.17 : 0.08)))
        .overlay {
            if active {
                RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.accent, lineWidth: 1.5)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let funnel, lit || active {
                FunnelButton(active: active, size: 18, funnel: funnel, shotHover: ShotHooks.funnel == "focal", action: action)
                    .offset(x: 5, y: -7)
            }
        }
        .onHover { if funnel != nil { hovering = $0 } }
    }
}

/// 没有 EXIF 时“拍摄”组里的一行说明（设计稿 .ip .empty）
private struct NoCaptureNote: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "photo")
                .font(.system(size: 13))
                .foregroundStyle(Theme.text3)
                .opacity(0.8)
            VStack(alignment: .leading, spacing: 1) {
                Text("没有拍摄信息")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.text2)
                Text("截图和导出的图片通常不带相机数据")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
    }
}

private struct Divider14: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
    }
}

/// 面板顶部 44 × 44 的缩略图（圆角 9）
private struct InfoThumbnail: View {
    let item: MediaItem?
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.white.opacity(0.06)
            if let image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        // 按整个条目：文件在原地被改写（保存旋转等）后也换新的缩略图
        .task(id: item) {
            guard let item else { image = nil; return }
            image = ThumbnailStore.shared.cached(item)?.image
            if image == nil { image = await ThumbnailStore.shared.thumbnail(for: item)?.image }
        }
    }
}

/// 面板底部的小玻璃按钮（设计稿 .ip .foot .btn：高 28，12pt，平分宽度）
struct PanelButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(PanelButtonLabelStyle())
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.08 : 0.12)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
            .opacity(isEnabled ? 1 : 0.35)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .contentShape(Capsule())
    }
}

private struct PanelButtonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 11, weight: .medium))
            configuration.title
        }
    }
}

/// 信息面板里相机预览图的说明（spec C1-11）
struct CameraPreviewNote: Equatable {
    /// 预览图的像素尺寸
    var size: CGSize
    /// 系统读到了原片尺寸
    var hasOriginalSize: Bool
    /// 预览图明显比原片小（不到原片的 90%）
    var isSmall: Bool

    var sizeText: String { "\(Int(size.width)) × \(Int(size.height))" }

    static func make(_ image: DecodedImage) -> CameraPreviewNote {
        let original = image.originalPixelSize
        let small = original.map { image.pixelSize.width * image.pixelSize.height < $0.width * $0.height * 0.9 } ?? false
        return CameraPreviewNote(size: image.pixelSize, hasOriginalSize: original != nil, isSmall: small)
    }
}

/// 黄色说明块：眼睛图标、标题、一两句话（设计稿 74）
struct CameraPreviewNoteView: View {
    let note: CameraPreviewNote

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "eye")
                .font(.system(size: 12, weight: .medium))
                .frame(width: 15)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("正在显示相机预览图").font(.system(size: 11.5, weight: .medium))
                (note.isSmall
                    ? Text("macOS 暂时无法完整解码这张 RAW。预览图比原片小，放大后可能不够清晰。")
                    : Text("这是相机存在文件里的 JPEG，不是 RAW 解码的结果。macOS 支持这台相机后会自动换成完整解码。"))
                    .font(.system(size: 11.5))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(Theme.previewTag)
        .padding(EdgeInsets(top: 9, leading: 10, bottom: 9, trailing: 10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.yellow.opacity(0.10)))
        .padding(.top, 2)
    }
}
