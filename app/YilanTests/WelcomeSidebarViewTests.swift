import AppKit
import SwiftUI
import Testing
@testable import Yilan

@Suite("欢迎页侧栏 · 画板 1064–1066")
@MainActor
struct WelcomeSidebarViewTests {
    /// 测量真正的 SwiftUI 组头，目录树和设置行用剩余高度。无需弹出测试窗口。
    private func measure(_ model: BrowserModel, short: Bool = true) -> CGFloat {
        let header = SidebarLocationsHeader(model: model, explorer: model.sidebar.explorer, short: short)
        return NSHostingView(rootView: header.frame(width: short ? 188 : 212)).fittingSize.height
    }

    @Test("VA3-18、19：最小窗口只固定三行历史，完整历史、查找和空状态给目录留足空间")
    func historyHeight() throws {
        let suite = T5.suite()
        defer { suite.defaults.removePersistentDomain(forName: suite.name) }
        let recents = RecentFolders(defaults: suite.defaults)
        let model = BrowserModel(settings: T5.settings(), recents: recents)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let empty = measure(model)
        #expect(empty >= 31 && empty <= 40)
        var heights: [CGFloat] = []
        for number in 1...5 {
            let url = folder.appendingPathComponent("项目 \(number)").appendingPathComponent("同名的旅行影集与私人收藏")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            recents.record(folder: url, cover: nil, itemCount: 0)
            heights.append(measure(model))
        }
        #expect(heights[1] - heights[0] == 30)
        #expect(heights[2] - heights[1] == 30)
        #expect(heights[2] == heights[3] && heights[3] == heights[4])
        let treeHeight = 440 - 54 - heights[4] - 44 - 6
        #expect(treeHeight >= SidebarHeaderCell.firstHeight + 4 * SidebarOutlineView.rowPitch)
        #expect(measure(model, short: false) > heights[4])

        let explorer = model.sidebar.explorer
        explorer.query = "项目 2"
        #expect(measure(model) == empty)
        explorer.query = ""
        explorer.recent = true
        #expect(measure(model) == heights[0] - 30)
        #expect(explorer.escape())
        #expect(measure(model) == heights[4])
        recents.clear()
        #expect(measure(model) == empty)
    }

    @Test("VA3-19：菜单移除只改变历史，父目录区分同名项，不给卷根虚构父目录")
    func recentRow() throws {
        let suite = T5.suite()
        defer { suite.defaults.removePersistentDomain(forName: suite.name) }
        let recents = RecentFolders(defaults: suite.defaults)
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try T5.snapshot(folder)
        recents.record(folder: folder, cover: nil, itemCount: 1)
        let recent = try #require(recents.existing().first)
        let row = SidebarRecentRow(folder: recent, height: 30, onOpen: {}, onRemove: { recents.remove(recent) })
        row.onRemove()
        #expect(recents.folders.isEmpty)
        #expect(try T5.snapshot(folder) == before)
        var example = recent
        example.path = "/Volumes/SD Card/A/旅行"
        #expect(SidebarRecentRow.parentName(of: example) == "A")
        example.path = "/Volumes/SD Card/B/旅行"
        #expect(SidebarRecentRow.parentName(of: example) == "B")
        example.path = "/Volumes/SD Card"
        #expect(SidebarRecentRow.parentName(of: example) == nil)
    }
}
