import SwiftUI

/// 速查表的分栏（KH-07、KH-08、KH-11；设计稿 465、467）。纯函数，方便测试
enum CheatSheetLayout {
    /// 窗口宽度到这个数就排三栏
    static let threeColumnWidth: CGFloat = 1200
    static let columnSpacing: CGFloat = 30
    /// 平常的内边距（上 20、左右 26、下 14）合计的左右宽度
    static let horizontalPadding: CGFloat = 52
    /// 表四周离窗口边至少这么多（KH-09）
    static let windowMargin: CGFloat = 16

    /// 每一栏放哪几组（组的 id 就是组名的中文键，和 `ShortcutCatalog.Section.id` 相同）
    static func columns(width: CGFloat) -> [[String]] {
        width >= threeColumnWidth
            ? [["评星", "标签", "浏览"], ["查看", "选择"], ["文件", "视频"]]
            : [["评星", "标签", "浏览", "查看"], ["选择", "文件", "视频"]]
    }

    static func columnWidth(width: CGFloat) -> CGFloat {
        width >= threeColumnWidth ? 336 : 268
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
}

/// 快捷键速查（KH1，设计稿 465、467）：盖在主窗口上，后面压暗 45%；点表以外的地方关掉（KH-12、KH-16）。
/// 内容只画 `ShortcutCatalog.sections`，和「设置 › 快捷键」是同一份（KH-06、KH-32）；组下面的小字（notes）这里不画
struct CheatSheetLayer: View {
    let size: CGSize
    let onClose: () -> Void
    /// 中间那一块内容的实际高度：表比窗口高时只有它滚动，表头和最下面一行不动（KH-09）
    @State private var bodyHeight: CGFloat?
    /// 表头、最下面一行的实际高度（算中间最多能有多高）
    @State private var headerHeight: CGFloat = 22
    @State private var footerHeight: CGFloat = 25

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .contentShape(Rectangle())
                .onTapGesture(perform: onClose)
            card
        }
        .frame(width: size.width, height: size.height)
    }

    private var card: some View {
        let compact = CheatSheetLayout.compact(width: size.width)
        let columnWidth = CheatSheetLayout.columnWidth(width: size.width)
        let sections = Dictionary(ShortcutCatalog.sections.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let spacing: CGFloat = compact ? 10 : 14
        let top: CGFloat = compact ? 16 : 20, bottom: CGFloat = compact ? 12 : 14
        // 中间最多多高：卡片最高 = 窗口高 − 32（KH-09），减去内边距、表头、最下面一行和两道间距
        let maxBody = max(40, size.height - CheatSheetLayout.windowMargin * 2 - top - bottom - headerHeight - footerHeight - spacing * 2)
        return VStack(alignment: .leading, spacing: spacing) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            ScrollView(.vertical) {
                HStack(alignment: .top, spacing: CheatSheetLayout.columnSpacing) {
                    ForEach(CheatSheetLayout.columns(width: size.width), id: \.self) { column in
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(column.compactMap { sections[$0] }) { CheatSheetGroup(section: $0) }
                        }
                        .frame(width: columnWidth, alignment: .topLeading)
                    }
                }
                .padding(.trailing, 10)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bodyHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(bodyHeight ?? maxBody, maxBody))
            .padding(.trailing, -10)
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

    /// 表头：左边「快捷键」，右边「按 ? 或 Esc 关闭」，? 和 Esc 是键帽（KH-04）
    private var header: some View {
        HStack(spacing: 12) {
            Text("快捷键")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Text(LocalizedStringResource("cheatSheet.press", defaultValue: "按", comment: "速查表表头右边「按 ? 或 Esc 关闭」的第一段，后面是 ? 的键帽（KH-T02）"))
                KeyCap(key: .text("?"))
                Text(LocalizedStringResource("cheatSheet.or", defaultValue: "或", comment: "速查表表头右边「按 ? 或 Esc 关闭」的中间一段，前后是 ? 和 Esc 的键帽（KH-T02）"))
                KeyCap(key: .text("Esc"))
                Text(LocalizedStringResource("cheatSheet.toClose", defaultValue: "关闭", comment: "速查表表头右边「按 ? 或 Esc 关闭」的最后一段，前面是 Esc 的键帽（KH-T02）"))
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.text3)
            .fixedSize()
        }
    }

    /// 最下面一行（KH-05）
    private var footer: some View {
        Text("这些按键是固定的。同一张表也在「设置 › 快捷键」里。")
            .font(.system(size: 11))
            .foregroundStyle(Theme.text3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10)
            .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1) }
    }
}

/// 一组：小标题 + 各行。行不能点、没有悬停效果（KH-10）
private struct CheatSheetGroup: View {
    let section: ShortcutCatalog.Section

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(section.title)
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Theme.text3)
                .padding(.bottom, 3)
            ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, row in
                HStack(spacing: 12) {
                    // 说明太长时折成两行，键帽不折（KH-10）
                    Text(row.action)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    KeyCaps(keys: row.keys, separator: row.separator)
                        .fixedSize()
                }
                .padding(.vertical, 3)
                .frame(minHeight: 28)
                .overlay(alignment: .top) {
                    if index > 0 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
                }
            }
        }
    }
}
