import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Yilan

// v0.7 B7：顶部筛选按钮的摘要、条件列表（FL-65 至 FL-78，技术方案第三部分 3.2.7）

@Suite("筛选按钮摘要和条件列表（B7）")
@MainActor
struct FilterSummaryTests {
    private func day(_ y: Int, _ m: Int, _ d: Int) -> Int32 {
        Int32(DayText.calendar.date(from: DateComponents(year: y, month: m, day: d))!.timeIntervalSince1970 / 86_400)
    }

    private let table: FactsTable = {
        let rows: [(String, CaptureRecord)] = [
            ("a.jpg", cfRecord(camera: "Sony α7 IV", make: "Sony", lens: "FE 70-200mm F2.8 GM OSS II", focal: 300)),
            ("b.jpg", cfRecord(camera: "Sony α7 IV", make: "Sony", lens: "FE 85mm F1.4 GM", focal: 85)),
            ("c.jpg", cfRecord(camera: "iPhone 16 Pro", make: "Apple", lens: "FE 35mm", focal: 24)),
            ("d.jpg", cfRecord(camera: "X100V", make: "Fujifilm", lens: "Short", focal: 23)),
        ]
        let items = rows.map { cfItem($0.0) }
        var capture: [URL: CaptureRecord] = [:]
        for (item, row) in zip(items, rows) { capture[item.url] = row.1 }
        return FactsTable.make(items: items, ratings: [:], tags: [:], protected: [], capture: capture)
    }()

    @Test("FL-65、FL-66、FL-69：一个值写短名，按面板顺序；不超过 3 种用「 · 」连")
    func parts() {
        var f = BrowseFilter()
        #expect(FilterSummary.make(f, table: table).buttonText == nil)
        f.rating.mode = .stars(4)
        f.focal.bands = [.superTele]
        f.camera.names = ["sony α7 iv"]
        let s = FilterSummary.make(f, table: table)
        #expect(s.parts == [f.summaryParts[0], "α7 IV", FocalBand.superTele.shortTitle])
        #expect(s.buttonText == s.parts.joined(separator: " · "))
        #expect(s.kinds == 3 && s.writtenInFull)
    }

    @Test("FL-66：镜头名超过 16 个字符从中间省略，省略了就不算写全")
    func lensEllipsis() {
        #expect(FilterSummary.middleEllipsis("FE 70-200mm F2.8 GM OSS II") == "FE 70-2… OSS II")
        #expect(FilterSummary.middleEllipsis("FE 85mm F1.4 GM") == "FE 85mm F1.4 GM")
        var f = BrowseFilter()
        f.lens.names = ["fe 70-200mm f2.8 gm oss ii"]
        let s = FilterSummary.make(f, table: table)
        #expect(s.parts == ["FE 70-2… OSS II"] && !s.writtenInFull)
        #expect(s.lines == [.init(title: CapturePartition.lens.title, values: ["FE 70-200mm F2.8 GM OSS II"], total: 1)])
        f.lens.names = ["short"]
        #expect(FilterSummary.make(f, table: table).writtenInFull)
    }

    @Test("FL-67、FL-68：只选「无记录」写「无相机记录」这类；多个值写个数，不算写全")
    func noInfoAndCounts() {
        var f = BrowseFilter()
        f.camera.none = true
        #expect(FilterSummary.make(f, table: table).parts == [String(localized: "无相机记录")])
        f.camera.names = ["x100v"]
        let s = FilterSummary.make(f, table: table)
        #expect(s.parts == [String(localized: "\(2) 台相机")] && !s.writtenInFull)
        #expect(s.lines[0].values == ["X100V", String(localized: "无记录")])
    }

    @Test("FL-69：超过 3 种写「N 项条件」，不算写全")
    func manyKinds() {
        var f = BrowseFilter()
        f.rating.mode = .unrated
        f.focal.bands = [.wide]
        f.orientation.selected = [.portrait]
        f.captureDay.days = [day(2025, 10, 12)]
        let s = FilterSummary.make(f, table: table)
        #expect(s.kinds == 4 && s.buttonText == String(localized: "\(4) 项条件") && !s.writtenInFull)
    }

    @Test("FL-75 至 FL-77：条件列表按面板顺序写全名；超过 3 个只写前 3 个；同月的几天第二天起只写日")
    func conditionLines() {
        var f = BrowseFilter()
        f.camera.names = ["sony α7 iv", "iphone 16 pro", "x100v", "gone"]
        f.camera.display["gone"] = "Gone Cam"
        f.focal.bands = [.superTele, .ultraWide]
        f.captureDay.days = [day(2025, 10, 14), day(2025, 10, 12), day(2025, 11, 1)]
        let s = FilterSummary.make(f, table: table)
        #expect(s.lines.map(\.title) == [CapturePartition.day.title, CapturePartition.camera.title, CapturePartition.focal.title])
        // 相机按文件数从多到少（Sony 两个文件），一样多按名字，删光了的排最后；只给前 3 个，total 是 4
        #expect(s.lines[1].values == ["Sony α7 IV", "iPhone 16 Pro", "X100V"])
        #expect(s.lines[1].total == 4)
        #expect(s.lines[2].values == [FocalBand.ultraWide.chipTitle, FocalBand.superTele.chipTitle])
        let days = s.lines[0].values
        #expect(days[0] == DayText.short(day(2025, 10, 12)) && days[1] == DayText.dayOnly(day(2025, 10, 14))
                && days[2] == DayText.short(day(2025, 11, 1)))
        let sep = String(localized: "、")
        let n = FilterSummary.isChinese ? 4 : 1
        #expect(s.lines[1].text == s.lines[1].values.joined(separator: sep) + String(localized: " 等 \(n) 个"))
        #expect(s.lines[2].text == s.lines[2].values.joined(separator: sep))
    }

    @Test("FL-71、FL-70：有筛选时小箭头换成小叉，三档宽度都不比原来多出太多（按钮不把别的挤出去）")
    func buttonWidths() {
        func width(_ s: FilterSummary, _ mode: FilterButtonMode) -> CGFloat {
            NSHostingView(rootView: FilterButton(summary: s, mode: mode, open: false) {}).fittingSize.width
        }
        var f = BrowseFilter()
        f.rating.mode = .stars(4)
        let on = FilterSummary.make(f, table: table), off = FilterSummary.make(BrowseFilter(), table: table)
        // 数字档：原来是「筛选 · 1 ⌄」，现在「筛选 · 1 ⓧ」；小叉比小箭头宽十几点
        let countOn = width(on, .count), countOff = width(off, .count)
        #expect(countOn > countOff && countOn - countOff < 40)
        // 漏斗档：漏斗 + 数字 + 小叉
        let iconOn = width(on, .icon), iconOff = width(off, .icon)
        #expect(iconOn > iconOff + 18 && iconOn < 100)
    }
}
