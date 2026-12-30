import SwiftUI

/// 确认框、提示框、进度框共用的尺寸（VA5-79）
enum YilanDialogMetrics {
    static let width: CGFloat = 400
    /// 窗口不够宽时离左右边的距离
    static let margin: CGFloat = 16
    static let padding: CGFloat = 18
    static let gap: CGFloat = 14
    static let titleSize: CGFloat = 14
    static let photo = CGSize(width: 84, height: 56)
    static let icon: CGFloat = 40
    static let row: CGFloat = 30
    /// 清单最多露几行，再多在框里滚动
    static let visibleRows = 5
    static let dimOpacity: Double = 0.38
}

/// 框后面压暗的一层，挡住下面的点按
struct YilanDim: View {
    var body: some View {
        Color.black.opacity(YilanDialogMetrics.dimOpacity)
            .contentShape(Rectangle())
            .onTapGesture {}
    }
}

/// 框本身的外壳：内距、宽度、底色同筛选面板、读屏标成模态。
/// 压暗层要另外排位置的（设置窗口、更新说明、相框流程）直接用它，其余用 `YilanDialog`。
struct YilanDialogCard: ViewModifier {
    var width = YilanDialogMetrics.width
    var padding = YilanDialogMetrics.padding

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: width)
            .modifier(YilanPopoverSurface())
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .padding(.horizontal, YilanDialogMetrics.margin)
    }
}

/// 压暗底 + 居中的框。`escape` 给只有“好”的提示框用：Esc 也等于“好”。
/// 有“取消”键的框由取消键自己接 Esc，按键另有地方处理的框（新建文件夹、快捷键）不给。
struct YilanDialog<Content: View>: View {
    var escape: (() -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        ZStack {
            YilanDim()
            VStack(alignment: .leading, spacing: 0) { content() }
                .background {
                    if let escape {
                        Button("", action: escape).keyboardShortcut(.cancelAction)
                            .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
                    }
                }
                .modifier(YilanDialogCard())
        }
    }
}

/// 框左边的图：一张照片、叠片加数量，或 40 × 40 的图标。只作装饰，读屏不读
struct YilanDialogLead: View {
    enum Kind {
        case item(MediaItem)
        case image(CGImage)
        case stack([MediaItem], count: Int, tint: ConfirmTint)
        case icon(String)
        case warning
        case busy
    }

    let kind: Kind

    /// 没有正文时，图标和标题上下居中
    var isIcon: Bool {
        switch kind {
        case .icon, .warning, .busy: true
        default: false
        }
    }

    var body: some View {
        Group {
            switch kind {
            case .item(let item): StackThumbnail(item: item, size: YilanDialogMetrics.photo, framed: false).padding(.top, 2)
            case .image(let image):
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .modifier(YilanPhotoFrame(size: YilanDialogMetrics.photo, framed: false)).padding(.top, 2)
            case .stack(let items, let count, let tint): ConfirmStack(preview: items, count: count, tint: tint).padding(.top, 2)
            case .icon(let symbol): block { glyph(symbol).foregroundStyle(YilanColor.link) }
            case .warning: block { glyph("exclamationmark.triangle").foregroundStyle(Theme.yellow) }
            case .busy: block { YilanProgress().controlSize(.small).tint(.white) }
            }
        }
        .accessibilityHidden(true)
    }

    private func glyph(_ symbol: String) -> some View {
        Image(systemName: symbol).resizable().scaledToFit().frame(width: 20, height: 20)
    }

    private func block(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(width: YilanDialogMetrics.icon, height: YilanDialogMetrics.icon)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(YilanColor.choiceTrack))
    }
}

/// 框的上半部分：左边的图，右边标题和正文。标题用 `yilanDialogTitle()`，正文用 `yilanDialogMessage()`
struct YilanDialogHead<Content: View>: View {
    let lead: YilanDialogLead
    /// 只有标题、没有正文
    var titleOnly = false
    @ViewBuilder let content: () -> Content

    init(_ kind: YilanDialogLead.Kind, titleOnly: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        lead = YilanDialogLead(kind: kind)
        self.titleOnly = titleOnly
        self.content = content
    }

    var body: some View {
        HStack(alignment: titleOnly && lead.isIcon ? .center : .top, spacing: YilanDialogMetrics.gap) {
            lead
            VStack(alignment: .leading, spacing: 4) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 资料框：文件名、受保护的说明、清单。离上面 14，紧跟着另一个资料框时传 `follows`，离 8
struct YilanDialogBox<Content: View>: View {
    var follows = false
    /// 清单的每一行自己有高度，框上下不再加内距
    var list = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, list ? 0 : 9)
            .background(shape.fill(YilanColor.boxFill))
            .overlay(shape.strokeBorder(YilanColor.boxStroke).allowsHitTesting(false))
            .padding(.top, follows ? 8 : YilanDialogMetrics.gap)
    }
}

/// 资料框里的清单：行间一条细线，超过 5 行时在框里滚动。`more` 是没列出来的个数，写在最后一行
struct YilanDialogList<Item, Row: View>: View {
    let items: [Item]
    var more = 0
    var follows = false
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        YilanDialogBox(follows: follows, list: true) {
            if items.count > YilanDialogMetrics.visibleRows {
                YilanScrollView(edge: 0) { rows }
                    .frame(height: YilanDialogMetrics.row * CGFloat(YilanDialogMetrics.visibleRows))
            } else { rows }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                if index > 0 { line }
                row(item).frame(maxWidth: .infinity, minHeight: YilanDialogMetrics.row, alignment: .leading)
            }
            if more > 0 {
                line
                Text("还有 \(more) 个", comment: "提示框里没列出来的文件数；%lld 是数量")
                    .font(.system(size: YilanMetrics.captionSize))
                    .foregroundStyle(YilanColor.textTertiary)
                    .frame(height: YilanDialogMetrics.row)
            }
        }
    }

    private var line: some View {
        YilanDivider()
    }
}

/// 清单里的一行：文件名和原因。名字放不下时省略中间，悬停显示全名
struct YilanDialogFile: View {
    let name: String
    var detail: String?
    var symbol: String?
    var tint: Color?
    var dimmed = false
    /// 没成功的整行用提醒色
    var warns = false

    var body: some View {
        HStack(spacing: 8) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(tint ?? YilanColor.textSecondary)
                    .frame(width: 13).accessibilityHidden(true)
            }
            Text(verbatim: name)
                .font(.system(size: YilanMetrics.smallLabelSize))
                .foregroundStyle(warns ? Color.orange : dimmed ? YilanColor.textSecondary : YilanColor.textPrimary)
                .lineLimit(1).truncationMode(.middle)
                .help(Text(verbatim: name))
                .frame(maxWidth: .infinity, alignment: .leading)
            if let detail {
                Text(verbatim: detail)
                    .font(.system(size: YilanMetrics.captionSize))
                    .foregroundStyle(warns ? Color.orange : YilanColor.textSecondary)
                    .lineLimit(1).truncationMode(.tail)
                    .help(Text(verbatim: detail))
                    .frame(maxWidth: 210, alignment: .trailing)
                    .fixedSize(horizontal: detail.count < 16, vertical: false)
                    .layoutPriority(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 资料框里的说明：小图标加一段字（受保护的、拆开的、磁盘空间不足）
struct YilanDialogHint: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .medium))
                .frame(width: 13, height: 18).accessibilityHidden(true)
            Text(verbatim: text).yilanDialogMessage()
        }
        .foregroundStyle(YilanColor.textPrimary)
    }
}

/// 框里的一排按钮：靠右，按文字定宽。左下角只放这次决定以外的事
struct YilanDialogActions<Leading: View, Content: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 8) {
            leading()
            Spacer(minLength: 0)
            content()
        }
        .padding(.top, YilanDialogMetrics.padding)
    }
}

extension YilanDialogActions where Leading == EmptyView {
    init(@ViewBuilder content: @escaping () -> Content) {
        self.init(leading: { EmptyView() }, content: content)
    }
}

/// 要等它做完才能继续的进度框（VA5-83、FR1-13）。不知道要多久时只转圈；
/// 知道进度时左边是正在处理的照片，右上写完成数，只有一项时不写。
struct YilanWorkDialog: View {
    let title: String
    var detail: String?
    var progress: (done: Int, total: Int)?
    var photo: CGImage?
    var file: String?
    let stop: String
    var stopping = false
    let onStop: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            YilanDialogHead(photo.map { .image($0) } ?? .busy, titleOnly: detail == nil && progress == nil) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: title).yilanDialogTitle()
                    Spacer(minLength: 0)
                    if let progress, progress.total > 1 {
                        Text(verbatim: "\(progress.done) / \(progress.total)").monospacedDigit().yilanDialogMessage()
                    }
                }
                if let progress {
                    YilanProgressBar(value: Double(progress.done), total: Double(progress.total)).padding(.vertical, 4)
                }
                VStack(alignment: .leading, spacing: 0) {
                    if let file {
                        Text(verbatim: file).font(.system(size: YilanMetrics.smallLabelSize, weight: .medium))
                            .foregroundStyle(YilanColor.textPrimary)
                            .lineLimit(1).truncationMode(.middle).help(Text(verbatim: file))
                            .frame(height: 18)
                    }
                    if let detail { Text(verbatim: detail).yilanDialogMessage() }
                }
            }
            YilanDialogActions {
                Button(action: onStop) { Text(verbatim: stop) }
                    .buttonStyle(YilanActionStyle.confirmation(.secondary))
                    .disabled(stopping)
            }
        }
        .modifier(YilanDialogCard())
    }
}

private struct DialogText: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let color: Color
    private var contrast = ViewerContrast()

    init(size: CGFloat, weight: Font.Weight, color: Color) {
        self.size = size
        self.weight = weight
        self.color = color
    }

    func body(content: Content) -> some View {
        content
            .font(.system(size: size, weight: weight))
            .lineSpacing(3)
            .padding(.vertical, 1.5)
            .foregroundStyle(contrast.increased ? YilanColor.textPrimary : color)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// 框的标题：14 号半粗，行高 20，最多 3 行
    func yilanDialogTitle() -> some View {
        lineLimit(3)
            .modifier(DialogText(size: YilanDialogMetrics.titleSize, weight: .semibold, color: YilanColor.textPrimary))
            .accessibilityAddTraits(.isHeader)
    }

    /// 框的正文：12 号次要文字，行高 18
    func yilanDialogMessage() -> some View {
        modifier(DialogText(size: YilanMetrics.smallLabelSize, weight: .regular, color: YilanColor.textSecondary))
    }
}

extension String {
    /// 原来为居中排版手动断开的两行，接成一段。中文直接接上，英文补一个空格
    var yilanJoined: String {
        split(separator: "\n").reduce("") { text, line in
            text + (text.last.map { $0.isASCII && !$0.isWhitespace } == true ? " " : "") + line
        }
    }
}
