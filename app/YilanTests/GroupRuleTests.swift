import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Yilan

/// VA5-101 至 VA5-111：分组和排序分开
@Suite("分组：日期、按远近、标题")
struct GroupRuleTests {
    static let zone = TimeZone(secondsFromGMT: 8 * 3600)!
    /// 2026-12-31
    static let today = GroupRule.day(of: date("2026:12:31 12:00:00"), zone: zone)

    static func clock(_ text: String) -> Double { CaptureReader.wallClock(exif: text, subsec: nil)! }
    static func date(_ text: String) -> Date { Date(timeIntervalSince1970: clock(text) - 8 * 3600) }

    private func media(_ name: String, added: String? = nil, created: String? = nil, modified: String? = nil) -> MediaItem {
        let url = URL(fileURLWithPath: "/tmp/分组/" + name)
        return MediaItem(url: url, format: name.hasSuffix("mp4") ? .video : .standard, fileSize: 1,
                         modificationDate: modified.map(Self.date) ?? .distantPast,
                         creationDate: created.map(Self.date), addedDate: added.map(Self.date))
    }

    private func folder(_ name: String, added: String? = nil, created: String? = nil, modified: String? = nil) -> Subfolder {
        var f = Subfolder(url: URL(fileURLWithPath: "/tmp/分组/" + name), fileID: nil)
        f.addedDate = added.map(Self.date); f.creationDate = created.map(Self.date); f.modificationDate = modified.map(Self.date)
        return f
    }

    private func grid(_ folders: [Subfolder], _ items: [MediaItem] = [], _ rule: GroupRule, capture: [URL: CaptureRecord] = [:],
                      sort: ItemSortOrder = .nameAscending) -> GridEntries {
        let ranked = ItemSorter.sorted(items, by: sort, capture: capture, zone: Self.zone)
        return GridEntries(folders: folders, items: rule.arrange(ranked, capture: capture, zone: Self.zone), rule: rule,
                           capture: capture, sort: sort, zone: Self.zone)
    }

    private func names(_ grid: GridEntries) -> [[String]] {
        grid.groups.map { g in g.range.compactMap { grid.entry(at: $0)?.url.lastPathComponent } }
    }

    @Test("按远近：每天只进一组，边界正好，月份组只含更早的那些天，今天以后和缺日期的各一组")
    func recent() {
        let days = ["2027:03:01 08:00:00", "2027:01:01 00:00:00", "2026:12:31 23:59:59", "2026:12:31 00:00:00", "2026:12:30 23:59:59",
                    "2026:12:29 12:00:00", "2026:12:24 00:00:00", "2026:12:23 23:59:59", "2026:12:01 00:00:00",
                    "2026:11:30 23:59:59", "2026:10:02 01:00:00", "2025:12:30 01:00:00"]
        let folders = days.enumerated().map { folder(String(format: "%02d", $0.offset), added: $0.element) } + [folder("99")]
        let newest = grid(folders, [], .init(unit: .recent, today: Self.today))
        #expect(names(newest) == [["00", "01"], ["02", "03"], ["04"], ["05", "06"], ["07", "08"], ["09"], ["10"], ["11"], ["99"]])
        #expect(newest.groups.prefix(5).map(\.title) == [String(localized: "今天以后"), String(localized: "今天"), String(localized: "昨天"),
                                                         String(localized: "过去 7 天"), String(localized: "过去 30 天")])
        #expect(newest.groups.last?.title == String(localized: "日期未知"))
        let oldest = grid(folders, [], .init(unit: .recent, newestFirst: false, today: Self.today))
        #expect(names(oldest) == names(newest).dropLast().reversed() + [["99"]])
        // 空的组不出现
        #expect(grid([folder("a", added: days[4])], [], .init(unit: .recent, today: Self.today)).groups.count == 1)
        // 按日、月、年照写真实日期
        #expect(grid(folders, [], .init(unit: .year, today: Self.today)).groups.first?.title.contains("2027") == true)
    }

    @Test("今天换成 1 月 1 日、3 月 1 日，跨年、跨月照样按天数算")
    func boundaries() {
        for (now, previous) in [("2027:01:01 00:00:00", "2026:12:31 23:59:59"), ("2028:03:01 00:00:00", "2028:02:29 23:59:59")] {
            let rule = GroupRule(unit: .recent, today: GroupRule.day(of: Self.date(now), zone: Self.zone))
            let g = grid([folder("a", added: now), folder("b", added: previous)], [], rule)
            #expect(g.groups.map(\.title) == [String(localized: "今天"), String(localized: "昨天")])
        }
    }

    @Test("自动：照片视频按拍摄，文件夹按添加，缺了用创建。标题写出用到的日期")
    func automatic() {
        let day = "2026:12:30 10:00:00"
        let photo = media("p.jpg", added: "2026:01:01 00:00:00"), clip = media("v.mp4"), blank = media("x.jpg", added: day)
        let capture = [photo.url: CaptureRecord(wallClock: Self.clock(day)), clip.url: CaptureRecord(wallClock: Self.clock(day))]
        let a = folder("a", added: day, created: "2020:01:01 00:00:00"), b = folder("b", created: day), c = folder("c", modified: day)
        let rule = GroupRule(unit: .recent, today: Self.today)
        let comma = String(localized: "group.kind.separator", defaultValue: "、")
        let mixed = grid([a, b, c], [photo, clip, blank], rule, capture: capture)
        #expect(names(mixed) == [["a", "b", "p.jpg", "v.mp4"], ["c", "x.jpg"]])
        #expect(mixed.groups[0].detail == [GroupDateKind.taken, .added, .created].map(\.title).joined(separator: comma))
        #expect(mixed.groups[1].detail == [GroupDateKind.taken, .added].map(\.missing).joined(separator: comma))
        #expect(grid([a], [], rule).groups[0].detail == GroupDateKind.added.title)
        #expect(grid([b], [], rule).groups[0].detail == GroupDateKind.created.title)
        #expect(grid([], [photo], rule, capture: capture).groups[0].detail == GroupDateKind.taken.title)
        #expect(grid([], [blank], rule).groups[0] == MediaDateSection(title: String(localized: "日期未知"),
                                                                     detail: GroupDateKind.taken.missing, range: 0..<1))
    }

    @Test("选拍摄时间：文件夹单独一组，两种顺序都在最前，缺拍摄时间的在最后")
    func capturePinsFolders() {
        let photo = media("p.jpg"), blank = media("x.jpg", modified: "2026:12:30 10:00:00")
        let capture = [photo.url: CaptureRecord(wallClock: Self.clock("2026:12:30 10:00:00"))]
        for unit in DateGrouping.allCases where unit != .none {
            for newest in [true, false] {
                let g = grid([folder("b", added: "2026:12:30 10:00:00"), folder("a")], [photo, blank],
                             .init(unit: unit, date: .captureTime, newestFirst: newest, today: Self.today), capture: capture)
                #expect(names(g) == [["a", "b"], ["p.jpg"], ["x.jpg"]])
                #expect(g.groups[0].title == String(localized: "group.folders", defaultValue: "文件夹"))
                #expect(g.groups[0].detail == GroupDateKind.taken.missing)
            }
        }
    }

    @Test("五种日期、四种分组、六种排序都不漏不重，换排序时每组的成员不变")
    func completeAndStable() {
        let days = ["2026:12:31 01:00:00", "2026:12:30 01:00:00", "2026:12:20 01:00:00", "2026:05:01 01:00:00", "2027:02:01 01:00:00", nil]
        var folders: [Subfolder] = [], items: [MediaItem] = [], capture: [URL: CaptureRecord] = [:]
        for i in 0..<30 {
            let (a, c, m) = (days[i % 6], days[(i / 2) % 6], days[(i / 3) % 6])
            folders.append(folder(String(format: "f%02d", i), added: a, created: c, modified: m))
            let item = media(String(format: "m%02d.jpg", i), added: c, created: m, modified: a)
            items.append(item)
            if let taken = days[(i / 5) % 6] { capture[item.url] = CaptureRecord(wallClock: Self.clock(taken) + Double(i)) }
        }
        let all = Set(folders.map(\.url) + items.map(\.url))
        for unit in DateGrouping.allCases where unit != .none {
            for date in GroupDate.allCases {
                for newest in [true, false] {
                    let rule = GroupRule(unit: unit, date: date, newestFirst: newest, today: Self.today)
                    var members: [Set<String>]?
                    for key in SortKey.allCases {
                        for ascending in [true, false] {
                            let g = grid(folders, items, rule, capture: capture, sort: .init(key: key, ascending: ascending))
                            #expect(g.urls.count == 60 && Set(g.urls) == all)
                            #expect(g.groups.map(\.range.count).reduce(0, +) == 60)
                            #expect(Set(g.groups.map(\.title)).count == g.groups.count)
                            #expect(g.groups.allSatisfy { !$0.detail.isEmpty })
                            let now = names(g).map(Set.init)
                            if let members { #expect(now == members) } else { members = now }
                        }
                    }
                }
            }
        }
    }

    @Test("23 个文件夹，创建日期散在 18 天，添加日期是昨天和前几天：自动、按远近分成昨天 5 个、过去 7 天 18 个")
    func likeFinder() {
        let folders = (0..<23).map { i in
            folder(String(format: "素材 %02d", i + 1), added: i < 5 ? "2026:12:30 21:10:00" : "2026:12:\(24 + i % 6) 09:30:00",
                   created: "2026:11:\(String(format: "%02d", 1 + i % 18)) 08:00:00")
        }
        for key in SortKey.allCases {
            let g = grid(folders, [], .init(unit: .recent, today: Self.today), sort: .init(key: key, ascending: true))
            #expect(g.groups.map(\.title) == [String(localized: "昨天"), String(localized: "过去 7 天")])
            #expect(g.groups.map(\.range.count) == [5, 18] && g.groups.allSatisfy { $0.detail == GroupDateKind.added.title })
        }
        #expect(grid(folders, [], .init(unit: .day, date: .created, today: Self.today)).groups.count == 18)
    }

    // MARK: 升级

    @MainActor private func upgraded(_ values: [String: Any], sort: ItemSortOrder?) throws -> (AppSettings, UserDefaults, String) {
        let (defaults, domain) = T5.suite()
        for (k, v) in values { defaults.set(v, forKey: k) }
        if let sort { defaults.set(String(decoding: try JSONEncoder().encode(sort), as: UTF8.self), forKey: AppSettings.Key.sortOverride) }
        return (AppSettings(defaults: defaults), defaults, domain)
    }

    @Test("升级：按时间排序并分了组的沿用那种时间和先后，其他用自动，只做一次")
    @MainActor func upgrade() throws {
        for key in [SortKey.added, .created, .modified, .captureTime] {
            for ascending in [true, false] {
                let (s, defaults, domain) = try upgraded([AppSettings.Key.dateGrouping: "day", AppSettings.Key.groupsNewestFirst: ascending],
                                                         sort: .init(key: key, ascending: ascending))
                #expect(s.dateGrouping == .day && s.groupDate == GroupDate(sort: key) && s.groupsNewestFirst == !ascending)
                s.sortOverride = nil
                let again = AppSettings(defaults: defaults)
                #expect(again.groupDate == GroupDate(sort: key) && again.groupsNewestFirst == !ascending)
                defaults.removePersistentDomain(forName: domain)
            }
        }
        let (named, d1, n1) = try upgraded([AppSettings.Key.dateGrouping: "day", AppSettings.Key.groupsNewestFirst: false], sort: nil)
        #expect(named.dateGrouping == .day && named.groupDate == .automatic && !named.groupsNewestFirst)
        d1.removePersistentDomain(forName: n1)
        // 以前没分组：仍是不分组和自动。以后按添加时间排、再分组，重启不会被当成旧设置
        let (plain, d2, n2) = try upgraded([:], sort: .init(key: .added, ascending: true))
        #expect(plain.dateGrouping == .none && plain.groupDate == .automatic && plain.groupsNewestFirst)
        d2.set("坏值", forKey: AppSettings.Key.groupDate)
        #expect(AppSettings(defaults: d2).groupDate == .automatic)
        d2.removePersistentDomain(forName: n2)
    }

    @Test("分组日期重启保留。过了零点今天变昨天，选中和焦点不动，换排序不改变分组")
    @MainActor func modelFlow() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (defaults, domain) = T5.suite()
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = try T5.model(dir, settings: AppSettings(defaults: defaults))
        await T5.waitFor { model.captureComplete }
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        model.groupNow = { noon }
        model.setViewMode(.grid, remember: false)
        model.subfolders = ["1", "2", "3"].enumerated().map { i, n in
            var f = Subfolder(url: dir.appendingPathComponent(n), fileID: nil); f.addedDate = noon.addingTimeInterval(Double(-i) * 86_400); return f
        }
        model.applySort(.init(key: .added, ascending: true))
        model.applyDateGrouping(.recent)
        #expect(model.groupDate == .automatic && model.groupsNewestFirst)
        let first = model.subfolders[0].url
        model.setGridSelection(.single(first))
        #expect(Array(model.gridEntries.groups.prefix(3).map(\.title)) == [String(localized: "今天"), String(localized: "昨天"), String(localized: "过去 7 天")])
        model.groupDayDidChange()
        let version = model.itemsVersion
        model.groupDayDidChange()
        #expect(model.itemsVersion == version)
        model.groupNow = { noon.addingTimeInterval(86_400) }
        model.groupDayDidChange()
        #expect(Array(model.gridEntries.groups.prefix(2).map(\.title)) == [String(localized: "昨天"), String(localized: "过去 7 天")])
        #expect(model.grid.selection == [first] && model.grid.focus == first)
        #expect(model.gridKeepAnchor == model.itemsVersion)
        model.applyDateGrouping(.month, date: .created)
        let next = AppSettings(defaults: defaults)
        #expect(next.dateGrouping == .month && next.groupDate == .created && next.sortOverride?.key == .added)
    }

    @Test("读屏把组标题读成一句。面板宽 320，分组后在最小窗口里不用滚动")
    @MainActor func panel() async throws {
        let spoken = DateHeadingContent.spoken(title: "A", detail: "B", count: 8)
        #expect(spoken.hasPrefix("A") && spoken.contains("B") && spoken.contains("8"))
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try T5.model(dir)
        // 系统弹窗打开后不跟着内容改高度，所以每种分组、每种日期都要一样高
        var heights = Set<CGFloat>()
        for grouping in DateGrouping.allCases {
            model.dateGrouping = grouping
            for date in GroupDate.allCases {
                model.groupDate = date
                let size = NSHostingView(rootView: ArrangementMenu(model: model)).fittingSize
                #expect(size.width == 320 && size.height <= 372, "\(grouping) \(date) \(size)")
                heights.insert(size.height)
            }
        }
        #expect(heights.count == 1, "\(heights)")
        // 每一排分段按钮都在左右留边以内（0.9.1 B4：英文曾经宽出去，整块内容跟着偏）
        model.dateGrouping = .month
        let host = NSHostingView(rootView: ArrangementMenu(model: model))
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        var rows: [CGRect] = [], views: [NSView] = [host]
        while let view = views.popLast() {
            if view is NSSegmentedControl { rows.append(view.convert(view.bounds, to: host)) }
            views += view.subviews
        }
        #expect(rows.count == 3)
        #expect(rows.allSatisfy { $0.minX >= YilanPopover.padding.leading - 0.5 && $0.maxX <= YilanPopover.width - YilanPopover.padding.trailing + 0.5 }, "\(rows)")
    }
}
