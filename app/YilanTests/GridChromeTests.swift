import Foundation
import Testing
@testable import Yilan

@Suite("图标视图：信息条、顶部栏、升级提示")
struct GridChromeTests {
    @Test("信息条变窄时让位顺序：尺寸 → 大小和格式；没有星，滑块始终在（v0.8 SP-33）")
    func barGivesWay() {
        func plan(_ width: CGFloat) -> GridBarLayout {
            GridBarLayout.decide(width: width, left: 120, dims: 80, trailing: 90)
        }
        let wide = plan(860)
        #expect(wide.showDims && wide.showTrailing)
        var seen: [String] = []
        for width in stride(from: CGFloat(860), through: 100, by: -10) {
            let p = plan(width)
            let state = "\(p.showDims)\(p.showTrailing)"
            if seen.last != state { seen.append(state) }
            // 尺寸在的时候「大小 · 格式」一定在
            if p.showDims { #expect(p.showTrailing) }
        }
        #expect(seen == ["truetrue", "falsetrue", "falsefalse"])
    }

    @Test("文件名至少留 90（名字比 90 短时按名字本身的宽度），右边放不下才让位（SP-33）")
    func barKeepsName() {
        // 右边一组全显示时宽 fixedRight + 80 + 90 + 16 + 14
        let full = GridBarLayout.fixedRight + 80 + 90 + 16 + GridBarLayout.gap
        #expect(GridBarLayout.decide(width: 90 + GridBarLayout.gap + full, left: 300, dims: 80, trailing: 90).showDims)
        #expect(!GridBarLayout.decide(width: 89 + GridBarLayout.gap + full, left: 300, dims: 80, trailing: 90).showDims)
    }

    @Test("视频、多选（没有尺寸）时只看「大小 · 格式」")
    func barWithoutDims() {
        let p = GridBarLayout.decide(width: 420, left: 120, dims: nil, trailing: 90)
        #expect(p.showTrailing && !p.showDims)
    }

    @Test("顶部栏：有视图切换时中间一组靠左的位置往右让（spec TB-03）")
    func leftEdge() {
        var w = TopBarWidths()
        #expect(TopBarTier.leftEdge(w) == TopBarTier.leftEdge)
        w.viewSwitch = 72
        let edge: CGFloat = TopBarTier.leftEdge(w)
        // v0.8 通栏：红绿灯后面多了边栏按钮（32 + 14），视图切换在 132，跟在它后面 12：132 + 72 + 12 = 216（SB-195）
        #expect(edge == 216, "\(edge)")
    }

    @Test("计数很长放不下时多一档：只显示数量部分（spec TB-04）")
    func counterShort() {
        var w = TopBarWidths(segFull: 263, segSlim: 152, filterFull: 199, filterCount: 116, filterIcon: 63,
                             zoomFull: 132, zoomPercent: 68, counter: 270, tools: 70)
        w.viewSwitch = 40
        w.counterShort = 64
        let narrow = TopBarTier.choose(width: 640, widths: w, hasZoom: false)
        #expect(narrow.counterShort && narrow.leftAligned)
        #expect(narrow.fits(width: 640, widths: w, hasZoom: false))
        let wide = TopBarTier.choose(width: 1280, widths: w, hasZoom: false)
        #expect(!wide.counterShort)
    }

    @Test("「0.5 的新变化」只在从低于 0.5 的版本升级后出现一次；全新安装不出现（spec T5-01）")
    @MainActor
    func whatsNew() {
        #expect(AppSettings.showsWhatsNew05(previous: "0.3.2", current: "0.5.0", upgradedFromV02: false))
        #expect(AppSettings.showsWhatsNew05(previous: "0.4.9", current: "0.5.1", upgradedFromV02: false))
        #expect(!AppSettings.showsWhatsNew05(previous: "0.5.0", current: "0.5.1", upgradedFromV02: false))
        #expect(!AppSettings.showsWhatsNew05(previous: nil, current: "0.5.0", upgradedFromV02: false))     // 全新安装
        #expect(AppSettings.showsWhatsNew05(previous: nil, current: "0.5.0", upgradedFromV02: true))       // 从 0.2 来
        #expect(!AppSettings.showsWhatsNew05(previous: "0.3.2", current: "0.3.2", upgradedFromV02: false)) // 还没到 0.5
        #expect(AppSettings.showsWhatsNew05(previous: "0.3.2", current: "0.10.0", upgradedFromV02: false))
    }

    @Test("汇总文字：只有一种类型时只写那一种（spec V1-11）")
    func summary() {
        func item(_ name: String, _ format: MediaFormat, _ size: Int64) -> MediaItem {
            MediaItem(url: URL(fileURLWithPath: "/tmp/\(name)"), format: format, fileSize: size, modificationDate: .now)
        }
        let photos = GridSummary([item("a.jpg", .standard, 1000), item("b.arw", .raw, 2000)])
        #expect(photos.count == 2 && photos.images == 2 && photos.videos == 0 && photos.bytes == 3000)
        #expect(!photos.composition.contains("·"))
        let mixed = GridSummary([item("a.jpg", .standard, 1), item("c.mov", .video, 1)])
        #expect(mixed.composition.contains("·"))
    }

    @Test("多选时底栏右边写「合计 X」（UI-T14），不再是「共 X」")
    func totalText() {
        let item = MediaItem(url: URL(fileURLWithPath: "/tmp/a.jpg"), format: .standard, fileSize: 1000, modificationDate: .now)
        let s = GridSummary([item, item])
        #expect(s.totalText == String(localized: "合计 \(s.sizeText)"))
        #expect(s.totalText.hasPrefix("合计") || !Locale.current.identifier.hasPrefix("zh"))
    }

    @Test("空文件夹卡片：边栏没显示并且有子文件夹时才有“显示文件夹边栏”（UI-84）")
    @MainActor
    func emptyFolderButtons() {
        func card(_ visible: Bool, _ sub: Bool) -> EmptyFolderCard {
            EmptyFolderCard(sidebarVisible: visible, folderName: "婚礼", hasSubfolders: sub, onShowSidebar: {}, onOpen: {})
        }
        #expect(card(false, true).showsSidebarButton)
        #expect(!card(true, true).showsSidebarButton)
        #expect(!card(false, false).showsSidebarButton)
        #expect(!card(true, false).showsSidebarButton)
    }

    @Test("有没有子文件夹：边栏读过按边栏的结论，没读过返回 nil 交给第一层查看（UI-84）")
    func subfolderGuess() {
        #expect(BrowserModel.knownSubfolders(.unread) == nil)
        #expect(BrowserModel.knownSubfolders(.loading(token: 1, noteVisible: false, previous: nil)) == nil)
        #expect(BrowserModel.knownSubfolders(.pathOnly("02 仪式")) == true)
        #expect(BrowserModel.knownSubfolders(.loaded(["02 仪式", "03 晚宴"])) == true)
        #expect(BrowserModel.knownSubfolders(.loaded([])) == false)
        #expect(BrowserModel.knownSubfolders(.loading(token: 1, noteVisible: false, previous: [])) == false)
        #expect(BrowserModel.knownSubfolders(.denied) == false)
        #expect(BrowserModel.knownSubfolders(.unreachable) == false)
        #expect(BrowserModel.knownSubfolders(.missing) == false)
    }

    @Test("第一层查看：有子文件夹算有；只有文件、隐藏文件夹、.app 包都不算（UI-84）")
    func subfolderProbe() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".hidden"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Tool.app"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent("notes.txt"))
        #expect(!SubfolderProbe.probe(root))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("02 仪式"), withIntermediateDirectories: true)
        #expect(SubfolderProbe.probe(root))
    }

    @Test("选中的格子只有一圈外框，文件名变亮、中等粗细；格子本身没有底色（UI-70、UI-74）")
    @MainActor
    func selectedTileLook() {
        let cell = GridCellView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        let metrics = GridMetrics(size: .default, width: 1280)
        let item = MediaItem(url: URL(fileURLWithPath: "/tmp/g/a.jpg"), format: .standard, fileSize: 1, modificationDate: .now)
        cell.configure(item: item, metrics: metrics, selected: false, rating: 0, dimmed: false)
        #expect(!cell.showsSelectionRing)
        cell.configure(item: item, metrics: metrics, selected: true, rating: 3, dimmed: false)
        #expect(cell.showsSelectionRing)
        #expect(cell.tileBackgroundIsClear)
        #expect(GridCellView.nameFont(selected: true).pointSize == 12)
        #expect(GridCellView.nameFont(selected: false).pointSize == 12)
        #expect(GridCellView.nameFont(selected: true) != GridCellView.nameFont(selected: false))
    }
}
