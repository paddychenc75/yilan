import AppKit
import SwiftUI
import Foundation
import Testing
@testable import Yilan

// v0.8.1 FB：类型放进筛选面板、算一个条件；SD、KE 的几条

@Suite("类型算筛选条件（v0.8.1 FB1 至 FB9）", .serialized)
@MainActor
struct TypeFilterTests {
    private let mixed = ["IMG_2034.jpg", "aurora.jpg", "harbor_night.png", "river.mp4"]

    private func model(_ names: [String]? = nil, settings: AppSettings? = nil) throws -> BrowserModel {
        try T5.model(try MetaFixtures.copy(names ?? mixed), settings: settings)
    }

    @Test("VA5、FB3：无条件和只选类型的顶栏不建事实表，暂时不起作用的条件保留并恢复")
    func toolbarSummary() throws {
        let m = try model()
        for type in [MediaFilter.all, .images, .videos] {
            m.setFilter(type)
            m.factsCache = nil
            m.facetsCache = nil
            let summary = ToolbarFilterSummary(m)
            #expect(m.factsCache == nil && m.facetsCache == nil)
            #expect(summary.details.isActive == (type != .all))
            #expect(summary.counts == (type == .all ? "" : type == .images ? "3/4" : "1/4"))
            if type != .all {
                #expect(summary.matching == m.filterFacets.resultCount && summary.total == m.filterFacets.total)
            }
        }
        let videos = ToolbarFilterSummary(m)
        m.setFilter(.all)
        m.toggleFormat(.jpeg)
        let photos = ToolbarFilterSummary(m)
        #expect(photos.counts == "2/4")
        m.setFilter(.videos)
        #expect(m.hasChosenFilter && !m.browseFilter.isActive && m.canClearFilter)
        #expect(ToolbarFilterSummary(m).criteria == videos.criteria)
        m.setFilter(.all)
        #expect(ToolbarFilterSummary(m).criteria == photos.criteria)
    }

    @Test("FB3：只有类型时按钮直接写“视频”；再加一个条件写个数；只有星级写“≥3 星”；太长的写个数")
    func buttonText() throws {
        let m = try model()
        #expect(!m.filterSummary.isActive)
        m.setFilter(.videos)
        #expect(m.filterSummary.kinds == 1)
        #expect(FilterButton.condition(m.filterSummary) == String(localized: "视频"))
        m.setRatingCriterion(.unrated)
        #expect(m.filterSummary.kinds == 2 && FilterButton.condition(m.filterSummary) == nil)
        m.setFilter(.all)
        #expect(FilterButton.condition(m.filterSummary) == String(localized: "未评星"))
        m.setRatingCriterion(.stars(3))
        #expect(FilterButton.condition(m.filterSummary) == String(localized: "≥\(3) 星"))
        var f = BrowseFilter()
        let name = "这是一个特别特别长的标签名字放不进标题栏里的那种"
        f.tags.selected = [.name(name)]
        f.tags.names = [.name(name): name]
        let long = FilterSummary.make(f, table: .empty)
        #expect(long.kinds == 1 && FilterButton.condition(long) == nil)
    }

    @Test("FB9：条件列表第一行是“类型：视频”，“共 N 个”是整个文件夹")
    func conditionLines() throws {
        let m = try model()
        m.setFilter(.videos)
        m.setRatingCriterion(.unrated)
        let first = try #require(m.filterSummary.lines.first)
        #expect(first.title == String(localized: "类型") && first.text == String(localized: "视频"))
        #expect(m.filterFacets.total == 4 && m.filterFacets.resultCount == 1)
    }

    @Test("FB5：只选了类型也能清除，回到“全部”、存下来；一条提示，“恢复”连类型一起换回来")
    func clearAndRestore() throws {
        let settings = T5.settings()
        let m = try model(settings: settings)
        #expect(!m.canClearFilter)
        m.setFilter(.videos)
        #expect(m.canClearFilter && m.items.count == 1)
        m.clearFilterWithToast()
        #expect(m.filter == .all && m.items.count == 4 && settings.initialFilter() == .all)
        #expect(m.toast?.action == .restoreFilter)
        m.restoreClearedFilter()
        #expect(m.filter == .videos && m.items.count == 1 && settings.initialFilter() == .videos)
        // 类型加星级一起清、一起恢复
        m.setRatingCriterion(.unrated)
        m.clearFilterWithToast()
        #expect(m.filter == .all && !m.chosenFilter.isActive)
        m.restoreClearedFilter()
        #expect(m.filter == .videos && m.chosenFilter.rating.mode == .unrated)
    }

    @Test("FB5：别的条件把结果筛空了，“全部”也能切过去；去掉条件后回到原来那一张")
    func allAlwaysAvailable() throws {
        let m = try model()
        m.select(m.items.firstIndex { $0.name == "river.mp4" })
        m.setFilter(.videos)
        m.setRatingCriterion(.stars(5))
        #expect(m.items.isEmpty && m.filteredCounts[.all] == 0)
        #expect(TypeSegments.enabled(.all, count: 0, selected: false) && !TypeSegments.enabled(.images, count: 0, selected: false))
        m.setFilter(.all)
        #expect(m.filter == .all && m.items.isEmpty)
        m.setRatingCriterion(.any)
        #expect(m.items.count == 4 && m.current?.name == "river.mp4")
    }

    @Test("FB7：按 ⌘3 没有视频时不切，说明原因；分清是文件夹里没有还是被筛选挡住了")
    func unavailable() throws {
        let photos = try model(["IMG_2034.jpg", "aurora.jpg"])
        #expect(photos.handleKey(try T5.key(20, "3", .command)))
        #expect(photos.filter == .all && photos.toast?.text == String(localized: "这个文件夹里没有视频"))
        let m = try model()
        m.toggleFormat(.jpeg)
        m.setFilter(.videos)
        // 视频类型下 JPEG 这个条件不起作用（FL-121），切得过去
        #expect(m.filter == .videos)
        m.setFilter(.all)
        m.clearFilterWithToast()
        m.setRatingCriterion(.stars(4))
        m.setFilter(.videos)
        #expect(m.filter == .all && m.toast?.text == String(localized: "没有符合当前筛选的视频"))
        m.setFilter(.images)
        #expect(m.filter == .all && m.toast?.text == String(localized: "没有符合当前筛选的图片"))
    }

    @Test("FB6：换文件夹类型留着、别的条件清掉；有东西没显示时提示；都显示了不提示；没有这一类时回到“全部”")
    func keptAcrossFolders() throws {
        let m = try model()
        m.setFilter(.videos)
        m.setRatingCriterion(.unrated)
        m.hideToast()
        func open(_ names: [String]) throws {
            let dir = try MetaFixtures.copy(names)
            let items = try FolderScanner.scan(folder: dir)
            m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: nil, sidecars: SidecarIndex.scan(folder: dir, media: items)))
        }
        try open(["aurora.jpg", "IMG_2034.jpg", "river.mp4"])
        #expect(m.filter == .videos && !m.chosenFilter.isActive && m.items.count == 1)
        #expect(m.toast?.text == String(localized: "只看视频 · \(1) 个，共 \(3) 个"))
        m.hideToast()
        try open(["river.mp4"])
        #expect(m.filter == .videos && m.toast == nil)
        try open(["aurora.jpg"])
        #expect(m.filter == .all && m.items.count == 1 && m.toast == nil)
    }

    @Test("FB8：面板开着时按钮上没有小叉，位置留着：总宽不变")
    func widthWhileOpen() throws {
        let m = try model()
        m.setFilter(.videos)
        for mode in [FilterButtonMode.full, .count, .icon] {
            let widths = [false, true].map { open in
                NSHostingView(rootView: FilterButton(summary: m.filterSummary, mode: mode, open: open, canClear: true) {}).fittingSize.width
            }
            #expect(abs(widths[0] - widths[1]) < 0.5, "\(widths)")
        }
    }

    @Test("KE2：⋯ 菜单最下面一直有“快捷键”，点了打开速查表；看视频、图标视图里也有")
    func shortcutsInMoreMenu() throws {
        let m = try model()
        m.select(m.items.firstIndex { $0.kind == .video })
        #expect(m.fileMenu(.more).last?.action == .cheatSheet && m.fileMenu(.more).last?.enabled == true)
        m.setViewMode(.grid)
        #expect(m.fileMenu(.more).last?.action == .cheatSheet)
        m.perform(.cheatSheet)
        #expect(m.cheatSheetOpen)
    }
}
