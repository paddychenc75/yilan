import SwiftUI

/// 速查表的分栏（KH-07、KH-08、KH-11；设计稿 465、467；v0.8 三栏每栏 318，画板 508）。纯函数，方便测试
enum CheatSheetLayout {
    /// 窗口宽度到这个数就排三栏
    static let threeColumnWidth: CGFloat = 1200
    static let columnSpacing: CGFloat = 30
    /// 平常的内边距（上 20、左右 26、下 14）合计的左右宽度
    static let horizontalPadding: CGFloat = 52
    /// 表四周离窗口边至少这么多（KH-09）
    static let windowMargin: CGFloat = 16
    /// 表放不下、下面还有内容时，中间那一块底边渐隐多高
    static let fadeHeight: CGFloat = 28

    /// 每一栏放哪几组（组的 id 是组名的中文，和 `ShortcutCatalog.Section.id` 相同；v0.8 KC-149，画板 508）。
    /// 2026-12-21 晚负责人嫌滚动条难看：原来中间一栏比两边高出约 150 点，1280 × 760 左右的窗口就要滚。
    /// “视频”挪到第一栏，三栏高度拉平（约 430 / 540 / 540）；两栏时前一栏到“文件夹”，后一栏“查看 文件 视频”
    static func columns(width: CGFloat) -> [[String]] {
        width >= threeColumnWidth
            ? [["评星", "标签", "选择", "视频"], ["浏览", "文件夹"], ["查看", "文件"]]
            : [["评星", "标签", "选择", "浏览", "文件夹"], ["查看", "文件", "视频"]]
    }

    static func columnWidth(width: CGFloat) -> CGFloat {
        width >= threeColumnWidth ? 318 : 268
    }

    /// 几栏合起来的宽度（不含内边距）
    static func contentWidth(width: CGFloat) -> CGFloat {
        let count = CGFloat(columns(width: width).count)
        return count * columnWidth(width: width) + (count - 1) * columnSpacing
    }

    /// 平常的内边距放不下（最窄的窗口）：改用设计稿 467 小窗口里的紧凑内边距（上 16、左右 20、下 12，间距 10）
    static func compact(width: CGFloat) -> Bool {
        contentWidth(width: width) + horizontalPadding + windowMargin * 2 > width
    }

    /// 卡片的宽度（含左右内边距：平常 26、紧凑 20）
    static func cardWidth(width: CGFloat) -> CGFloat {
        contentWidth(width: width) + (compact(width: width) ? 40 : horizontalPadding)
    }

    // 让开红绿灯（负责人 2026-12-15 定）：窗口窄时卡片左边伸到红绿灯下面；窗口再矮，居中的卡片顶边就压在三个按钮上。
    // 这时卡片整体往下挪，顶边不高于标题栏下沿（56，红绿灯在标题栏里垂直居中）；宽窗口卡片左边在红绿灯右边，位置不变（画板 508）

    /// 卡片左边比这里靠左就算伸到红绿灯下面：红绿灯右边再留 12（左 20 + 红绿灯 52 + 12）
    static let trafficLightsEdge: CGFloat = 84
    /// 卡片顶边让开红绿灯时至少在这里（标题栏高度）
    static let trafficLightsBottom: CGFloat = Theme.titleBarHeight

    /// 卡片左边伸不伸到红绿灯下面（居中摆）
    static func underTrafficLights(width: CGFloat) -> Bool {
        (width - cardWidth(width: width)) / 2 < trafficLightsEdge
    }

    /// 卡片最高多少：平常窗口高 − 32（KH-09）；要让开红绿灯时窗口高 − 56 − 16
    static func maxCardHeight(size: CGSize) -> CGFloat {
        underTrafficLights(width: size.width)
            ? size.height - trafficLightsBottom - windowMargin
            : size.height - windowMargin * 2
    }

    /// 卡片顶边离窗口顶多少：平常在窗口里居中；伸到红绿灯下面时不高于标题栏下沿（往下挪，最多挪到底边离窗口 16）
    static func cardTop(size: CGSize, cardHeight: CGFloat) -> CGFloat {
        let centered = (size.height - cardHeight) / 2
        guard underTrafficLights(width: size.width) else { return centered }
        return max(centered, min(trafficLightsBottom, size.height - windowMargin - cardHeight))
    }
}

/// 快捷键速查（KH1，设计稿 465、467；v0.8 画板 508、509）：盖在主窗口上，后面压暗 45%；点表以外的地方关掉（KH-12、KH-16）。
/// 内容是 `ShortcutCatalog.current`，从按键数据算出来，和“设置 › 快捷键”读同一份（KC-148）；改了键开着的速查表也马上变
struct CheatSheetLayer: View {
    let size: CGSize
    let onClose: () -> Void
    /// 中间那一块内容的实际高度：表比窗口高时只有它滚动，表头和最下面一行不动（KH-09）
    @State private var bodyHeight: CGFloat?
    /// 表头、最下面一行的实际高度（算中间最多能有多高）
    @State private var headerHeight: CGFloat = 22
    @State private var footerHeight: CGFloat = 28
    /// 卡片的实际高度（算让开红绿灯要往下挪多少）
    @State private var cardHeight: CGFloat?
    /// 中间那一块下面还有没滚出来的内容：底边渐隐，代替系统滚动条（2026-12-21 晚负责人说滚动条要优化）
    @State private var moreBelow = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
            card
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                // 居中摆；窗口窄又矮时往下挪，让开左上角的红绿灯（负责人 2026-12-15 定）
                .offset(y: cardHeight.map { CheatSheetLayout.cardTop(size: size, cardHeight: $0) - (size.height - $0) / 2 } ?? 0)
        }
        .frame(width: size.width, height: size.height)
    }

    private var card: some View {
        let compact = CheatSheetLayout.compact(width: size.width)
        let columnWidth = CheatSheetLayout.columnWidth(width: size.width)
        // 三栏时让常用窗口尽量一屏看完，矮窗和两栏保留紧凑行距。
        let roomy = size.width >= CheatSheetLayout.threeColumnWidth && CheatSheetLayout.maxCardHeight(size: size) >= 700
        let sections = Dictionary(ShortcutCatalog.current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let spacing: CGFloat = compact ? 10 : 14
        let top: CGFloat = compact ? 16 : 20, bottom: CGFloat = compact ? 12 : 14
        // 中间最多多高：卡片最高 = 窗口高 − 32（KH-09；要让开红绿灯时 − 72），减去内边距、表头、最下面一行和两道间距
        let maxBody = max(40, CheatSheetLayout.maxCardHeight(size: size) - top - bottom - headerHeight - footerHeight - spacing * 2)
        return VStack(alignment: .leading, spacing: spacing) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            YilanScrollView {
                HStack(alignment: .top, spacing: CheatSheetLayout.columnSpacing) {
                    ForEach(CheatSheetLayout.columns(width: size.width), id: \.self) { column in
                        VStack(alignment: .leading, spacing: roomy ? 20 : 16) {
                            ForEach(column.compactMap { sections[$0] }) { CheatSheetGroup(section: $0, roomy: roomy) }
                        }
                        .frame(width: columnWidth, alignment: .topLeading)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeight = $0 }
            }
            // 不出系统滚动条：鼠标用户（滚动条“始终显示”）看到的是一条贴着第三栏的粗槽，很占眼。
            // 放不下时底边 28 点渐隐，提示还能往下滚；滚到底渐隐消失
            .scrollIndicators(.never)
            .onScrollGeometryChange(for: Bool.self) { g in
                g.contentSize.height - g.contentOffset.y - g.containerSize.height > 1
            } action: { _, more in moreBelow = more }
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(moreBelow ? 0 : 1)], startPoint: .top, endPoint: .bottom)
                        .frame(height: CheatSheetLayout.fadeHeight)
                }
            }
            .frame(height: min(bodyHeight ?? maxBody, maxBody))
            footer
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
        }
        .frame(width: CheatSheetLayout.contentWidth(width: size.width))
        .padding(.top, top)
        .padding(.horizontal, compact ? 20 : 26)
        .padding(.bottom, bottom)
        .thickGlass(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture {}   // 点在表上不关（KH-12）
    }

    /// 表头：左边「快捷键」，右边「按 ? 或 Esc 关闭」，? 和 Esc 是键帽（KH-04）。
    /// ? 写“快捷键速查”现在排在前面的键；它没有键时写「按 Esc 关闭」（KC-162）
    private var header: some View {
        let store = KeymapStore.shared
        let key = store.keymap.primaryKey(for: .cheatSheet)
        return HStack(spacing: 12) {
            Text("快捷键")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(YilanColor.textPrimary)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Text(LocalizedStringResource("cheatSheet.press", defaultValue: "按", comment: "速查表表头右边「按 ? 或 Esc 关闭」的第一段，后面是 ? 的键帽（KH-T02）"))
                if let key {
                    KeyCap(text: key.label(in: store.layout), style: ShortcutAction.cheatSheet.defaults.keys.contains(key) ? .normal : .changed)
                    Text(LocalizedStringResource("cheatSheet.or", defaultValue: "或", comment: "速查表表头右边「按 ? 或 Esc 关闭」的中间一段，前后是 ? 和 Esc 的键帽（KH-T02）"))
                }
                KeyCap(key: .text("Esc"))
                Text(LocalizedStringResource("cheatSheet.toClose", defaultValue: "关闭", comment: "速查表表头右边「按 ? 或 Esc 关闭」的最后一段，前面是 Esc 的键帽（KH-T02）"))
            }
            .font(.system(size: YilanMetrics.smallLabelSize))
            .foregroundStyle(YilanColor.textSecondary)
            .fixedSize()
        }
    }

    /// 最下面一行（KC-163）：一个都没改过时也这样写
    private var footer: some View {
        HStack(spacing: 7) {
            Circle().fill(KeyCap.changedText).frame(width: 7, height: 7).accessibilityHidden(true)
            Text("玉青色表示自定义快捷键，可在“设置 › 快捷键”中修改。", comment: "速查表最下面一行（KC-T40）")
                .font(.system(size: YilanMetrics.smallLabelSize))
                .foregroundStyle(YilanColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
        .padding(.top, 10)
        .overlay(alignment: .top) { YilanDivider() }
    }
}

/// 一组：小标题 + 各行。行不能点、没有悬停效果（KH-10）
private struct CheatSheetGroup: View {
    let section: ShortcutCatalog.Section
    let roomy: Bool
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: section.title)
                .font(.system(size: YilanMetrics.smallLabelSize, weight: .semibold))
                .foregroundStyle(YilanColor.selectionLabel)
                .frame(minHeight: 17)
                .padding(.bottom, 4)
            ForEach(Array(section.rows.enumerated()), id: \.offset) { index, row in
                // 颜色顺序占整栏宽，英文也能读完。键帽只对齐动作首行。
                let lines = row.title.split(separator: "\n", maxSplits: 1)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: lines.first.map(String.init) ?? row.title)
                            .font(.system(size: YilanMetrics.labelSize))
                            .foregroundStyle(YilanColor.textPrimary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        CatalogKeyCaps(items: row.items)
                            .fixedSize()
                    }
                    if lines.count == 2 {
                        Text(verbatim: String(lines[1]))
                            .font(.system(size: YilanMetrics.captionSize))
                            .foregroundStyle(YilanColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, roomy ? 5 : 4)
                .overlay(alignment: .top) {
                    if index > 0 { YilanDivider() }
                }
            }
        }
    }
}

/// 速查表一行右边的键帽。单字母和方向键等宽，组合键按内容扩展。
struct CatalogKeyCaps: View {
    let items: [ShortcutCatalog.Item]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                switch item {
                case .dash:
                    Text(verbatim: "–").font(.system(size: YilanMetrics.smallLabelSize)).foregroundStyle(YilanColor.textSecondary)
                case .cap(let text, let style):
                    KeyCap(text: text, style: style == .changed ? .changed : style == .unset ? .unset : .normal, minWidth: 24)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: items.map { item in
            switch item {
            case .dash: "–"
            case .cap(let text, _): text
            }
        }.joined(separator: " ")))
    }
}
