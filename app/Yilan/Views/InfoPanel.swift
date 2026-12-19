import SwiftUI

/// 信息面板（v0.8 第二轮界面 UI-63 至 UI-65，画板 544）：宽 300，上边离窗口顶 64（矮窗 56），右边离窗口右边 16，圆角 18；
/// 玻璃外框（VP-32：glassStroke、glassSheen、shadowPanel）。顶上是标题“照片信息”和 ×；往下依次是拍摄、星级和标签、文件，
/// 再接现有的其他组（两个文件、视频、位置）；底部“在访达中显示”“拷贝信息”排成一行。
/// 高度随内容，最多到底部控件上沿再留 12；放不下时中间部分滚动。
/// 它浮在照片上，开关时照片不动、不缩放（SB-21；2026-12-19 负责人定，取消 UI-60 的让位）
struct InfoPanel: View {
    nonisolated static let width: CGFloat = 300
    /// 距窗口右边、顶边（矮窗 56，UI-63）
    nonisolated static let trailing: CGFloat = 16
    nonisolated static let top: CGFloat = 64
    nonisolated static let topShort: CGFloat = 56

    let item: MediaItem?
    let content: InfoContent?
    /// 窗口矮于 550：标题和底部按钮上下收紧（设计稿 material.css `.short .info`）
    var short = false
    /// 当前项打不开（标题写“文件信息”）
    var failed = false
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
    /// 访达标签（spec TG1-10）：没有时这一行不显示
    var tags: [FinderTag] = []
    /// 受保护：「文件」一组最后一行「保护 · 已保护（文件已锁定）」（LK1-04）
    var protected = false
    /// 「保护」一行的文字：合成的一项写明哪个文件锁定（PR-208）；nil 用 0.6 的文字
    var protectionText: String? = nil
    /// 合成的一项：「这一项的两个文件」一组（PR-74 至 PR-78）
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
    @Environment(\.displayScale) private var displayScale

    /// 标题、分组区、底部按钮之间没有另加的间距（内边距都在各自里面）
    nonisolated static let chromeSpacing: CGFloat = 0

    /// 中间的分组永远放在 ScrollView 里：放得下时 ScrollView 的高度就是内容的高度，不能滚、看起来和不滚动一样；
    /// 放不下时高度到面板上限为止，可以滚，底部渐隐。
    /// 为什么不按放不放得下换两种写法（以前用 ViewThatFits）：macOS 15 上不滚动的那种写法里，个别视图不绘制
    /// （v0.3.1 F1-07）。系统绘制问题，放进 ScrollView 规避
    var body: some View {
        let natural = contentHeight + headerHeight + footerHeight + Self.chromeSpacing
        let scrolls = Self.scrolls(naturalHeight: natural, maxHeight: maxHeight)
        let scrollHeight = Self.sectionsHeight(content: contentHeight, header: headerHeight, footer: footerHeight,
                                               maxHeight: maxHeight)
        let shape = RoundedRectangle(cornerRadius: Look.panelRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            ScrollView(.vertical) {
                sections
                    .padding(.horizontal, 19)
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
            // 内容放不下时：底部渐隐，告诉人下面还有内容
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
        .frame(width: Self.width)
        .background(shape.fill(Look.panelFill))
        .background(shape.fill(.ultraThinMaterial))
        .clipShape(shape)
        .lookGlassRim(shape)
        .lookShadow(Look.shadowPanel, in: shape)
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

    // MARK: - 标题行（UI-64、UI-T11、UI-T12）

    /// 标题按类型：照片信息 / 视频信息 / 文件信息（打不开的、不是图片的）
    static func title(kind: MediaKind?, failed: Bool) -> String {
        if kind == .video { return String(localized: "视频信息", comment: "信息面板标题：视频（UI-T11）") }
        if kind == .image, !failed { return String(localized: "照片信息", comment: "信息面板标题：照片（UI-T11）") }
        return String(localized: "文件信息", comment: "信息面板标题：其他文件（UI-T11）")
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(verbatim: Self.title(kind: item?.kind, failed: failed))
                .font(.system(size: 16, weight: .semibold))
                .tracking(-0.2)
                .foregroundStyle(Look.panelTitle)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            PanelCloseButton(action: onClose)
        }
        .padding(EdgeInsets(top: short ? 9 : 17, leading: 19, bottom: short ? 9 : 14, trailing: 17))
    }

    // MARK: - 分组

    @ViewBuilder
    private var sections: some View {
        if let content {
            VStack(alignment: .leading, spacing: 0) {
                // ① 拍摄：相机、镜头、四个参数格、拍摄时间（没有拍摄信息的文件不显示这一组，UI-64）
                if content.hasCapture {
                    CaptureBlock(content: content, funnels: funnels, onFunnel: onFunnel)
                }
                // ② 整理：星级、标签，上下各一条线
                if showsRating || !tags.isEmpty {
                    organize
                        .padding(.top, content.hasCapture ? 13 : 0)
                }
                // ③ 文件
                PanelHeading(title: "文件")
                InfoRows(rows: fileRows(content))
                if let cameraPreview { CameraPreviewNoteView(note: cameraPreview).padding(.top, 6) }
                // ④ 现有的其他组，照现在的顺序：这一项的两个文件、视频、位置
                if let pair {
                    PanelHeading(title: "这一项的两个文件") {
                        Text(verbatim: pair.totalText).font(.system(size: 10.5)).foregroundStyle(Look.labelSecondary)
                    }
                    PairFilesView(pair: pair)
                }
                if let video = content.video {
                    PanelHeading(title: "视频")
                    InfoRows(rows: video)
                }
                if let location = content.location {
                    PanelHeading(title: "位置") {
                        Button(action: onCopyCoordinates) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Look.panelCloseGlyph)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(Look.panelCloseFill))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(Text("拷贝坐标"))
                    }
                    InfoRows(rows: location)
                }
            }
            .padding(.bottom, 2)
        }
    }

    /// 星级、标签两行（画板 544 `.organize`）：上下各一条 1 像素的线。星级“清除”和七个色点的标签选择器这一版不做（UI-65），
    /// 星级右边写现在的星级，下面照 0.6 写保存位置；标签照旧是带 × 的胶囊，没有标签时不显示这一行
    private var organize: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsRating {
                ForEach(Self.ratingParts(hasNote: ratingNote != nil), id: \.self) { part in
                    switch part {
                    case .stars: starsLine
                    case .note: PairNote(text: ratingNote ?? "")
                    case .location: locationLine
                    }
                }
            }
            if !tags.isEmpty {
                HStack(alignment: .top, spacing: 0) {
                    Text("标签")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Look.labelSecondary)
                        .frame(width: 46, height: 22, alignment: .leading)
                    FlowLayout(spacing: 6) {
                        ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                            TagCapsule(tag: tag, onRemove: onRemoveTag.map { remove in { remove(tag) } })
                        }
                    }
                }
                .frame(minHeight: 35)
            }
        }
        .padding(.vertical, 11)
        .overlay(alignment: .top) { PanelSeparator() }
        .overlay(alignment: .bottom) { PanelSeparator() }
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

    /// 星级一行（画板 544）：左边“星级”，五颗 19 的星、间隔 7；右边写“N 星 / 未评星”
    private var starsLine: some View {
        HStack(spacing: 0) {
            Text("星级")
                .font(.system(size: 12.5))
                .foregroundStyle(Look.labelSecondary)
                .frame(width: 46, alignment: .leading)
            StarRow(rating: rating ?? 0, size: 19, spacing: 7, enabled: canRate, onRate: onRate)
                .opacity(canRate ? 1 : Look.pagerDisabledOpacity)
            Spacer(minLength: 8)
            Group {
                if let rating {
                    rating > 0 ? Text("\(rating) 星", comment: "星级值") : Text("未评星")
                } else {
                    Text("正在读取…", comment: "信息面板：星级还没读出来")
                }
            }
            .font(.system(size: 11.5).monospacedDigit())
            .foregroundStyle(Look.labelSecondary)
        }
        .frame(height: 33)
    }

    private var locationLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("保存位置").font(.system(size: 12.5)).foregroundStyle(Look.labelSecondary).fixedSize()
            Spacer(minLength: 0)
            Text(verbatim: ratingLocation)
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Look.panelValue)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(minHeight: 27)
    }

    // MARK: - 底部按钮（7.15 第 4 项：两个都留，排成一行，样子照设计稿的次按钮）

    private var footer: some View {
        HStack(spacing: 8) {
            Button(action: onReveal) {
                Label("在访达中显示", systemImage: "folder")
            }
            Button(action: onCopy) {
                Label("拷贝信息", systemImage: "doc.on.doc")
            }
            .disabled(content == nil)
        }
        .buttonStyle(InfoFooterButtonStyle(short: short))
        .padding(EdgeInsets(top: short ? 8 : 16, leading: 18, bottom: short ? 8 : 17, trailing: 18))
    }
}

/// 面板标题行右边的 ×（22 的圆，白 5% 底，悬停白 15%；悬停提示和读屏“关闭”，UI-T12）
private struct PanelCloseButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Look.panelCloseGlyph)
                .frame(width: 22, height: 22)
                .background(Circle().fill(hovering ? Look.panelCloseHover : Look.panelCloseFill))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(Text("关闭"))
        .accessibilityLabel(Text("关闭"))
    }
}

/// 面板里的分隔线：1 像素白 12%（参数表 separator）
private struct PanelSeparator: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle().fill(Look.separator).frame(height: Look.hairline(displayScale))
    }
}

/// 分组标题（画板 544 `.info h5`）：13 号半粗 #EBEBEC，上 14、下 6；右边可以放一个小按钮
private struct PanelHeading<Accessory: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let accessory: Accessory

    init(title: LocalizedStringKey, @ViewBuilder accessory: () -> Accessory = { EmptyView() }) {
        self.title = title
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Look.panelHeading)
            Spacer(minLength: 0)
            accessory
        }
        .frame(minHeight: 18)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }
}

/// 拍摄一组（画板 544 `.camera`、`.exif`）：上面一条线；19 的相机图标加机型（14.5 号半粗）；下一行镜头，左边空 27；
/// 四个参数格；拍摄时间和其他几行。机型、镜头、拍摄时间、焦距照旧带小漏斗（FL11、FL16）
private struct CaptureBlock: View {
    let content: InfoContent
    let funnels: [CaptureFacet: Funnel]
    let onFunnel: (CaptureFacet) -> Void

    var body: some View {
        let camera = content.captureTop.first { $0.facet == .camera }
        let lens = content.captureTop.first { $0.facet == .lens }
        let rest = content.captureTop.filter { $0.facet != .camera && $0.facet != .lens }
        VStack(alignment: .leading, spacing: 0) {
            if camera != nil || lens != nil {
                VStack(alignment: .leading, spacing: 5) {
                    if let camera {
                        CaptureLine(row: camera, funnel: camera.facet.flatMap { funnels[$0] }, onFunnel: onFunnel) {
                            HStack(spacing: 8) {
                                Image(systemName: "camera")
                                    .font(.system(size: 15, weight: .regular))
                                    .foregroundStyle(Look.panelCameraIcon)
                                    .frame(width: 19)
                                Text(verbatim: camera.value)
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    if let lens {
                        CaptureLine(row: lens, funnel: lens.facet.flatMap { funnels[$0] }, onFunnel: onFunnel) {
                            Text(verbatim: lens.value)
                                .font(.system(size: 12))
                                .foregroundStyle(Look.panelLens)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .padding(.leading, 27)
                        }
                    }
                }
                .padding(.top, 14)
            }
            if !content.tiles.isEmpty {
                ExposureTiles(tiles: content.tiles, funnels: funnels, onFunnel: onFunnel)
                    .padding(.top, camera != nil || lens != nil ? 16 : 14)
                    .padding(.bottom, 9)
            }
            if !rest.isEmpty { InfoRows(rows: rest, funnels: funnels, onFunnel: onFunnel) }
            if !content.captureBottom.isEmpty { InfoRows(rows: content.captureBottom) }
        }
        .overlay(alignment: .top) { PanelSeparator() }
    }
}

/// 机型、镜头一行：鼠标移上去右端出现小漏斗，正在按它筛选时常亮（FL-92、FL-96）
private struct CaptureLine<Label: View>: View {
    let row: InfoRow
    let funnel: Funnel?
    let onFunnel: (CaptureFacet) -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false

    var body: some View {
        let active = funnel?.state == .active
        HStack(spacing: 8) {
            label
            Spacer(minLength: 0)
            if let funnel, let facet = row.facet, hovering || active {
                FunnelButton(active: active, size: 20, funnel: funnel) { onFunnel(facet) }
            }
        }
        .frame(minHeight: 20)
        .help(Text(verbatim: row.value))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// 底部的次按钮（参数表 fillButton、buttonSheen，画板 544 `.infoend button`）：胶囊，白 10% 底，上沿 0.5 点白 12% 高光，
/// 下方一层小阴影；悬停白 14%，按下白 18%；字 12.5 号中等
private struct InfoFooterButtonStyle: ButtonStyle {
    var short = false

    func makeBody(configuration: Configuration) -> some View {
        InfoFooterButton(configuration: configuration, short: short)
    }
}

private struct InfoFooterButton: View {
    let configuration: ButtonStyleConfiguration
    let short: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        configuration.label
            .labelStyle(PanelButtonLabelStyle())
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Look.secondaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: short ? 28 : 34)
            .background(Capsule().fill(configuration.isPressed ? Look.secondaryPress : hovering ? Look.secondaryHover : Look.fillButton))
            .overlay(Capsule().inset(by: 0.25).strokeBorder(
                LinearGradient(stops: [.init(color: Look.buttonSheen, location: 0), .init(color: .clear, location: 0.2)],
                               startPoint: .top, endPoint: .bottom), lineWidth: Look.buttonSheenWidth))
            .lookShadow(Look.secondaryShadow, in: Capsule())
            .opacity(isEnabled ? 1 : Look.pagerDisabledOpacity)
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}

/// 一组“名称 — 数值”（画板 544 `.datum`）：12.5 号，每行至少 27 高；名称 #A9ABAF（labelSecondary），数值中等、等宽数字
private struct InfoRows: View {
    let rows: [InfoRow]
    var funnels: [CaptureFacet: Funnel] = [:]
    var onFunnel: (CaptureFacet) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                .font(.system(size: 12.5))
                .foregroundStyle(Look.labelSecondary)
                .fixedSize()
            Spacer(minLength: 0)
            Text(verbatim: row.value)
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .foregroundStyle(Look.panelValue)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(Text(verbatim: row.value))
            accessory
        }
        .frame(minHeight: 27)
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
                .fill(hovering ? Look.fillHover : .clear)
                .padding(.horizontal, -7)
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

/// 光圈 / 快门 / ISO / 焦距四个参数格（画板 544 `.exif`）：一整块圆角 10、白 5.5% 底、1 像素白 6% 内圈，上下 11；
/// 格子之间一条 1 像素的分隔线；数值 13 号半粗等宽数字，下面的小字 11 号 #A9ABAF
private struct ExposureTiles: View {
    let tiles: [InfoTile]
    var funnels: [CaptureFacet: Funnel] = [:]
    var onFunnel: (CaptureFacet) -> Void = { _ in }
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 0) {
            ForEach(Array(tiles.enumerated()), id: \.element.id) { index, tile in
                if index > 0 {
                    Rectangle().fill(Look.separator).frame(width: Look.hairline(displayScale))
                }
                ExposureTile(tile: tile, funnel: tile.facet.flatMap { funnels[$0] }) {
                    if let facet = tile.facet { onFunnel(facet) }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 11)
        .background(shape.fill(Look.exifFill))
        .overlay(shape.strokeBorder(Look.exifRing, lineWidth: Look.hairline(displayScale)))
    }
}

/// 一个参数格。焦距格有小漏斗时：悬停变亮、右上角出现 18 的小漏斗；
/// 正在按这个焦段筛选时一圈 1.5 的强调色描边，漏斗常亮（FL-93、FL-96）
private struct ExposureTile: View {
    let tile: InfoTile
    let funnel: Funnel?
    let action: () -> Void
    @State private var hovering = ShotHooks.funnel == "focal"

    var body: some View {
        let active = funnel?.state == .active
        let lit = funnel != nil && hovering
        VStack(spacing: 5) {
            Text(verbatim: tile.value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(verbatim: tile.label)
                .font(.system(size: Look.labelSecondarySize))
                .foregroundStyle(Look.labelSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(lit ? Look.fillHover : .clear).padding(.vertical, -8))
        .overlay {
            if active {
                RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Look.accent, lineWidth: 1.5).padding(.vertical, -8)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let funnel, lit || active {
                FunnelButton(active: active, size: 18, funnel: funnel, shotHover: ShotHooks.funnel == "focal", action: action)
                    .offset(x: 2, y: -14)
            }
        }
        .onHover { if funnel != nil { hovering = $0 } }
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
            .background(Capsule().fill(configuration.isPressed ? Look.panelButtonPress : Look.panelButtonFill))
            .overlay(Capsule().strokeBorder(Look.panelButtonStroke, lineWidth: 1))
            .shadow(color: Look.panelButtonShadow, radius: 6, y: 3)
            .opacity(isEnabled ? 1 : Look.panelButtonDisabledOpacity)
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
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Look.cameraNoteFill))
        .padding(.top, 2)
    }
}
