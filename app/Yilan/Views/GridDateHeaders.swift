import AppKit
import SwiftUI

/// 仍是一个连续的 collection section，跨组的索引、拖选和底片顺序不变。
/// 目录和媒体按同一组区间排格，组标题只占额外高度。
struct GridDateLayout {
    let groups: [MediaDateSection]
    let cells: [CGRect]
    let headings: [CGRect]
    let height: CGFloat
    private let rowStarts: [Int]

    init(metrics: GridMetrics, groups: [MediaDateSection]) {
        self.groups = groups
        var cells: [CGRect] = []
        var headers: [CGRect] = []
        var starts: [Int] = []
        var offset: CGFloat = 0
        let headerHeight: CGFloat = 40
        func appendSection(count: Int) {
            headers.append(CGRect(x: metrics.sideMargin, y: GridMetrics.topInset + offset,
                                  width: max(0, metrics.width - 2 * metrics.sideMargin), height: headerHeight))
            offset += headerHeight
            for i in 0..<count {
                if i.isMultiple(of: metrics.columns) { starts.append(cells.count) }
                cells.append(metrics.cellFrame(at: i).offsetBy(dx: 0, dy: offset))
            }
            offset += CGFloat((count + metrics.columns - 1) / metrics.columns) * metrics.rowStride
        }
        for group in groups { appendSection(count: group.range.count) }
        self.cells = cells
        self.rowStarts = starts
        self.headings = headers
        self.height = GridMetrics.topInset + offset + GridMetrics.bottomInset - (cells.isEmpty ? 0 : GridMetrics.rowGap)
    }

    /// 每个日期组从新行起排。按实际行移动，短行落在末格，标题不占位置。
    func verticalTarget(from index: Int, rows: Int) -> Int? {
        guard cells.indices.contains(index) else { return nil }
        var lo = 0, hi = rowStarts.count
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if rowStarts[mid] <= index { lo = mid } else { hi = mid }
        }
        let target = min(max(lo + rows, 0), rowStarts.count - 1)
        let end = target + 1 < rowStarts.count ? rowStarts[target + 1] : cells.count
        return min(rowStarts[target] + (index - rowStarts[lo]), end - 1)
    }

    func heading(at index: Int) -> MediaDateSection? {
        groups.indices.contains(index) ? groups[index] : nil
    }

    /// 每次滚动只查可见行，不遍历媒体库。
    static func visible(_ frames: [CGRect], in rect: CGRect) -> Range<Int> {
        var lo = 0, hi = frames.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if frames[mid].maxY <= rect.minY { lo = mid + 1 } else { hi = mid }
        }
        var end = lo
        while end < frames.count && frames[end].minY < rect.maxY { end += 1 }
        return lo..<end
    }
}

final class GridDateHeading: NSView, NSCollectionViewElement {
    static let kind = "GridDateHeading"
    static let identifier = NSUserInterfaceItemIdentifier("GridDateHeading")
    private var host: NSHostingView<DateHeadingContent>?

    func configure(model: BrowserModel, heading: MediaDateSection, entries: GridEntries) {
        guard heading.range.upperBound <= entries.count else { return }
        let targets = Set(heading.range.compactMap { entries.entry(at: $0)?.url })
        let content = DateHeadingContent(model: model, title: heading.title, detail: heading.detail, count: targets.count, targets: targets)
        if let host { host.rootView = content; return }
        let host = NSHostingView(rootView: content)
        host.autoresizingMask = [.width, .height]
        host.frame = bounds
        addSubview(host)
        self.host = host
    }
}

struct DateHeadingContent: View {
    let model: BrowserModel
    let title: String
    let detail: String
    let count: Int
    let targets: Set<URL>

    static func spoken(title: String, detail: String, count: Int) -> String {
        String(localized: "group.heading.spoken", defaultValue: "\(title)，\(detail)，\(count) 项", comment: "读屏读日期组标题：组名、日期种类、数量")
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Text(verbatim: title).font(.system(size: 15, weight: .semibold)).layoutPriority(1)
                Text(verbatim: detail.isEmpty ? "·  \(count)" : "·  \(detail)  ·  \(count)")
                    .font(.system(size: YilanMetrics.labelSize).monospacedDigit()).foregroundStyle(YilanColor.textSecondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: Self.spoken(title: title, detail: detail, count: count)))
            .accessibilityAddTraits(.isHeader)
            Spacer()
            let allSelected = targets.isSubset(of: model.grid.selection)
            Button {
                model.changeVisiblePicks(targets)
            } label: {
                Text(verbatim: allSelected ? String(localized: "取消本组全选") : String(localized: "全选本组"))
                    .padding(.horizontal, 8)
                    .frame(minWidth: 72, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(YilanItemStyle(inset: 0, radius: 8))
            .accessibilityValue(Text(verbatim: title))
            .disabled(model.batchRunning)
        }
        .lineLimit(1)
        .padding(.leading, GridMetrics.boxInset)
        .environment(\.colorScheme, .dark)
    }
}
