import Foundation
import Testing
@testable import Yilan

// v0.7 B6：筛选面板「拍摄信息」一组显示什么（技术方案第三部分 3.2.6）

@Suite("筛选面板：拍摄信息一组（B6）")
struct CapturePanelTests {
    /// 某年某月某日对应的 day 值（GMT）
    private func day(_ y: Int, _ m: Int, _ d: Int) -> Int32 {
        Int32(DayText.calendar.date(from: DateComponents(year: y, month: m, day: d))!.timeIntervalSince1970 / 86_400)
    }

    private func table(_ rows: [(String, CaptureRecord?)]) -> FactsTable {
        let items = rows.map { cfItem($0.0) }
        var capture: [URL: CaptureRecord] = [:]
        for (item, row) in zip(items, rows) { capture[item.url] = row.1 }
        return FactsTable.make(items: items, ratings: [:], tags: [:], protected: [], capture: capture)
    }

    @Test("FL-37、FL-40、FL-122：种类（含无记录）不到两种的分区不出现；有生效的选择时保留")
    func partitions() {
        let t = table([("a.jpg", cfRecord(camera: "A", focal: 50, day: 10, w: 30, h: 20)),
                       ("b.jpg", cfRecord(camera: "A", focal: 300, day: 10, w: 20, h: 30))])
        let values = t.available[.all]!
        #expect(CapturePanel.partitions(values, effective: BrowseFilter()) == [.focal, .orientation])
        var f = BrowseFilter()
        f.camera.names = ["a"]
        #expect(CapturePanel.partitions(values, effective: f) == [.camera, .focal, .orientation])
    }

    @Test("FL-46、FL-50 至 FL-52：按数量从多到少列前 8 个，前 8 个之外选中的补在后面，「还有 N 项」不算它")
    func longList() {
        let names = (0..<11).map { "Cam \($0)" }
        var counts: [Int16: Int] = [:]
        for i in 0..<11 { counts[Int16(i)] = i == 3 ? 100 : 20 - i }
        let order = CapturePanel.order(counts, names: names)
        #expect(order.first == 3 && order.count == 11)
        let (rows, more) = CapturePanel.rows(order: order, selected: [10], expanded: false)
        #expect(rows.count == 9 && rows.last == 10 && more == 2)
        #expect(CapturePanel.rows(order: order, selected: [], expanded: true) == (order, 0))
        #expect(CapturePanel.rows(order: Array(order.prefix(8)), selected: [], expanded: false).more == 0)
        // 数量相同按名字（自然顺序：Cam 2 在 Cam 10 前面）
        #expect(CapturePanel.order([0: 1, 1: 1], names: ["Cam 10", "Cam 2"]) == [1, 0])
    }

    @Test("FL-58 至 FL-62：按月分组、月份三态勾选、跨年")
    func months() {
        let days = [day(2025, 9, 30), day(2025, 10, 1), day(2025, 10, 12), day(2026, 1, 3)]
        let months = CapturePanel.months(days.reversed())
        #expect(months.map(\.days.count) == [1, 2, 1])
        #expect(months[1].id == day(2025, 10, 1))
        #expect(CapturePanel.check(months[1], selected: []) == .none)
        #expect(CapturePanel.check(months[1], selected: [day(2025, 10, 12)]) == .partial)
        #expect(CapturePanel.check(months[1], selected: Set(months[1].days)) == .all)
        #expect(CapturePanel.spansYears(days) && !CapturePanel.spansYears(Array(days.prefix(3))))
    }

    @Test("FL-56、FL-62：日期按 GMT 排，不随本机时区错一天；跨年时带年份")
    func dayText() {
        let d = day(2025, 10, 12)
        let short = DayText.short(d), full = DayText.full(d, withYear: true)
        #expect(short.contains("12") && !short.contains("11") && !short.contains("13"))
        #expect(full.contains("2025") && !DayText.full(d, withYear: false).contains("2025"))
    }

    @Test("FL-28、FL-66、FL-68：收起的行和按钮摘要的值")
    func values() {
        let t = table([("a.jpg", cfRecord(camera: "Sony α7 IV", make: "Sony", day: 10)), ("b.jpg", cfRecord(camera: "X100V", make: "Fujifilm"))])
        var f = BrowseFilter()
        #expect(CapturePanel.value(.camera, f, table: t) == nil)
        f.camera.names = ["sony α7 iv"]
        #expect(CapturePanel.value(.camera, f, table: t) == "Sony α7 IV")
        #expect(CapturePanel.value(.camera, f, table: t, forButton: true) == "α7 IV")
        f.camera.names.insert("x100v")
        #expect(CapturePanel.value(.camera, f, table: t) == String(localized: "\(2) 台相机"))
        f.focal.bands = [.superTele]
        #expect(CapturePanel.value(.focal, f, table: t) == FocalBand.superTele.shortTitle)
        f.captureDay.none = true
        #expect(CapturePanel.value(.day, f, table: t) == String(localized: "无记录"))
        #expect(CapturePanel.value(.day, f, table: t, forButton: true) == String(localized: "无拍摄日期"))
        f.orientation.selected = [.portrait]
        #expect(CapturePanel.value(.orientation, f, table: t) == Orientation.portrait.title)
    }
}
