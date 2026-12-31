import AppKit
import CoreGraphics
import SwiftUI
import Testing
@testable import Yilan

@Suite("VA5、MO2 面板开关与信息归属")
@MainActor
struct PanelInteractionTests {
    @Test("VA5-17 多选时右键未勾选的照片，信息卡和快捷键只操作该张")
    func inspectOutsideSelection() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try T5.model(dir)
        m.setViewMode(.grid)
        m.settings.ratingStorage = .sidecar
        m.settings.autoAdvanceAfterRating = true
        m.beginPicking()
        let target = try #require(m.items.first { $0.name == "IMG_2034.jpg" })
        let others = m.items.filter { $0 != target }
        m.changeVisiblePicks(Set(others.map(\.url)))
        let original = m.grid
        let fake = FakeFileHandOff()
        m.handOff = fake
        try #require(await T5.waitFor { m.ratingsLoaded && m.tagsLoaded })
        let before = others.map { m.displayRating(for: $0) }
        m.performGridContextAction(.toggleInfo, target: target, selection: original.selection)
        await m.infoTask?.value
        #expect(m.current == nil && m.infoItem == target && m.info?.title == target.name)
        #expect(m.grid == original && m.gridMeta == nil)
        m.rateInfoItem(target, value: 3)
        #expect(m.displayRating(for: target) == 3)
        #expect(m.handleKey(try T5.key(T5.digitKeyCodes[4]!, "4")))
        await m.ratingWriter.waitUntilIdle()
        try #require(await T5.waitFor { m.pendingRatingWrites == 0 })
        #expect(m.displayRating(for: target) == 4)
        #expect(others.map { m.displayRating(for: $0) } == before)
        #expect(m.grid == original && m.current == nil)
        #expect(m.handleKey(try T5.key(T5.digitKeyCodes[1]!, "1", .control)))
        try #require(await T5.waitFor { !m.tagWriteBusy })
        #expect(m.displayedTags(for: target).map(\.key) == [.color(.red)])
        #expect(others.allSatisfy { m.displayedTags(for: $0).isEmpty } && m.grid == original)
        let text = try #require(m.copyInfoText())
        #expect(text.contains(target.name) && text.contains(m.colorTagName(.red)))
        m.removeTag(.color(.red), from: target)
        try #require(await T5.waitFor { !m.tagWriteBusy })
        #expect(m.displayedTags(for: target).isEmpty)
        m.revealInfoItem(target)
        #expect(fake.revealed == [[target.url]])
        m.frameInfoItem(target)
        #expect(m.frameRequest?.items == [target])
        m.frameBack()
        m.performGridContextAction(.toggleInfo, target: target, selection: original.selection)
        #expect(!m.infoVisible && m.infoItem == nil && m.grid == original)
    }

    @Test("VA5-17 连续查看未选中项后切回原选区，过期动作失效，底栏仍使用选中项的尺寸")
    func switchInspectTarget() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "river.mp4"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try GridFolderFixture.model(dir)
        let fake = FakeFileHandOff()
        m.handOff = fake
        let selected = try #require(m.items.first { $0.name == "aurora.jpg" })
        let photo = try #require(m.items.first { $0.name == "IMG_2034.jpg" })
        let movie = try #require(m.items.first { $0.kind == .video })
        m.setGridSelection(.single(selected.url))
        await m.infoTask?.value
        for item in [photo, movie] {
            m.performGridContextAction(.toggleInfo, target: item, selection: [selected.url])
            #expect(m.infoItem == item && m.info?.title == item.name && m.current == selected)
        }
        await m.infoTask?.value
        #expect(m.info?.title == movie.name && m.gridMeta?.url == selected.url)
        #expect(m.infoFrameTitle == String(localized: "选帧加框"))
        m.performGridContextAction(.toggleInfo, target: selected, selection: [selected.url])
        #expect(m.infoVisible && m.info?.title == selected.name && m.gridInfoTarget == nil)
        m.frameInfoItem(movie)
        m.revealInfoItem(movie)
        #expect(m.frameRequest == nil && fake.revealed.isEmpty)
        m.showGridInfo(for: movie)
        m.setGridSelection(.single(photo.url))
        await m.infoTask?.value
        #expect(m.infoItem == photo && m.info?.title == photo.name && m.gridMeta?.url == photo.url)
        m.showGridInfo(for: selected)
        m.items.removeAll { $0 == selected }
        await m.infoTask?.value
        #expect(m.gridInfoTarget == nil && m.infoItem == photo && m.info?.title == photo.name)
        m.revealInfoItem(selected)
        #expect(fake.revealed.isEmpty)
    }

    @Test("MO2-03：侧栏、筛选、信息连续开关，以最后一次请求为准", arguments: [640, 1440])
    func reopen(_ width: Int) async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try T5.model(dir)
        m.sidebarLayoutChanged(windowWidth: CGFloat(width))
        m.sidebar.userWantsVisible = false
        for expected in [true, false, true] {
            m.toggleSidebar()
            m.toggleInfo()
            m.toggleFilterPanel()
            #expect(m.sidebarShown == expected)
            #expect(m.filterPanelOpen == expected)
            #expect(m.infoPanelShown == expected)
        }
        await m.infoTask?.value
        #expect(m.info?.title == m.current?.name)
        #expect(m.info?.isComplete == true)
        #expect(m.sidebarShown && m.filterPanelOpen && m.infoPanelShown)
        #expect(m.sidebar.userWantsVisible == (width == 1440))
    }

    @Test("VA5：窄窗浮出边栏与速查叠放时，Esc 每次只关闭最上层", arguments: [false, true])
    func overlayOrder(_ grid: Bool) throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try T5.model(dir)
        if grid { m.setViewMode(.grid) }
        m.sidebarLayoutChanged(windowWidth: 640)
        m.toggleSidebar()
        m.toggleCheatSheet()
        try #require(m.sidebarPresentation.overlay && m.cheatSheetOpen)
        #expect(m.handleKey(try T5.key(KeyCode.escape, "\u{1B}")))
        #expect(m.sidebarPresentation.overlay && !m.cheatSheetOpen)
        #expect(m.handleKey(try T5.key(KeyCode.escape, "\u{1B}")))
        #expect(!m.sidebarPresentation.overlay)
    }

    @Test("VA5：全屏未触顶或控件已隐藏，筛选面板仍能用快捷键叫出和收回")
    func filterVisibility() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try T5.model(dir)
        m.settings.autoHideControls = true
        m.settings.hideDelay = 0.05
        m.noteMouseActivity()
        try #require(await T5.waitFor { !m.chromeVisible })
        for full in [false, true] {
            m.isFullScreen = full
            #expect(!m.topToolbarVisible)
            #expect(m.handleKey(try T5.key(3, "f", .command)))
            try #require(m.topToolbarVisible && m.filterPanelOpen)
            #expect(!m.edgeTopRevealed)
            #expect(m.showsTopBar)
            #expect(m.handleKey(try T5.key(KeyCode.escape, "\u{1B}")))
            #expect(!m.topToolbarVisible)
        }
    }

    @Test("VA5-17：换项后立即拷贝不会混入上一张的文件名或定位，快速关开后仍显示最后一项")
    func infoBelongsToCurrentItem() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try T5.model(dir)
        m.setInfoVisible(true)
        await m.infoTask?.value
        let first = try #require(m.current)
        m.info?.coordinates = "stale"
        let target = try #require(m.items.firstIndex { $0 != first })
        m.select(target)
        let name = m.items[target].name
        #expect(m.info?.title == name)
        #expect(m.info?.coordinates == nil)
        let text = try #require(m.copyInfoText())
        #expect(text.contains(name) && !text.contains(first.name))
        m.toggleInfo()
        m.toggleInfo()
        await m.infoTask?.value
        #expect(m.info?.title == name && m.info?.isComplete == true)
    }

    @Test("VA5：网格关闭信息面板，底栏仍能读完当前照片的尺寸")
    func gridKeepsReading() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try GridFolderFixture.model(dir)
        let file = try #require(m.items.first)
        m.setInfoVisible(true)
        m.setGridSelection(.single(file.url))
        m.setInfoVisible(false)
        await m.infoTask?.value
        #expect(!m.infoVisible)
        #expect(m.gridMeta?.url == file.url)
        #expect((m.gridMeta?.pixelWidth ?? 0) > 0)
    }
}

/// 信息行让位规则（spec R2-05，2026-11-18 改定；v0.8 SP-29：中间不再给星留位置；
/// v0.8 第二轮界面 UI-54：居中排，中间一条竖线，两边各隔 12）
@Suite("信息行让位")
struct InfoRowLayoutTests {
    // 宽 1000：每边 1000 / 2 − 12.5 = 487.5
    @Test("尺寸永远在右边：放得下时「尺寸　·　大小　·　格式」都显示")
    func allRight() {
        #expect(InfoRowLayout.decide(width: 1000, dims: 80, trailing: 150) == .init(showDims: true, showTrailing: true, side: 487.5))
    }

    @Test("右边放不下：先隐藏「大小 · 格式」，再隐藏尺寸")
    func giveWay() {
        #expect(InfoRowLayout.decide(width: 1000, dims: 80, trailing: 450) == .init(showDims: true, showTrailing: false, side: 487.5))
        #expect(InfoRowLayout.decide(width: 160, dims: 80, trailing: 150).showDims == false)
        #expect(InfoRowLayout.decide(width: 120, dims: 80, trailing: 150) == .init(showDims: false, showTrailing: false, side: 47.5))
    }

    @Test("名称长短不影响右边（左右两半互不影响）；最窄 640 时每边 307.5（SP-44）")
    func nameIndependent() {
        #expect(InfoRowLayout.decide(width: 640, dims: 80, trailing: 120) == .init(showDims: true, showTrailing: true, side: 307.5))
        #expect(InfoRowLayout.decide(width: 640, dims: 80, trailing: 120, name: 900).side == 307.5)
    }

    @Test("合成的一项：尺寸先让位，「大小 · RAW + JPEG」留着（0.7 PR-56 不变）")
    func keepsTrailing() {
        let l = InfoRowLayout.decide(width: 400, dims: 80, trailing: 150, keepsTrailing: true)
        #expect(l.side == 187.5 && !l.showDims && l.showTrailing)
    }

    @Test("没有尺寸（视频读不到时）只看「大小 · 格式」")
    func noDims() {
        #expect(InfoRowLayout.decide(width: 1000, dims: nil, trailing: 150).showTrailing)
    }

    @Test("左右两半之间是竖线那一段：12 + 1 + 12（UI-54）")
    func gapBetweenHalves() {
        for width in stride(from: CGFloat(200), through: 1600, by: 37) {
            let l = InfoRowLayout.decide(width: width, dims: nil, trailing: 0)
            #expect(width - 2 * l.side == InfoRowLayout.gap)
        }
        #expect(InfoRowLayout.gap == 25)
    }

    @Test("段和段之间是全角空格加中点；打不开的图片只写「无法读取」，没有「大小 · 格式」那一段（UI-54、画板 553）")
    func separatorAndFailed() {
        #expect(Look.metaSeparator == "\u{3000}·\u{3000}")
        let failed = DockMeta(name: "a.jpg", dimensions: nil, trailing: "", failed: true)
        #expect(!failed.hasTrailing)
        #expect(DockMeta(name: "a.jpg", dimensions: "10 × 10", trailing: "2 MB", failed: false).hasTrailing)
    }

    @Test("缩略图条：平时 78 × 52、当前 90 × 60、间隔 11、条高 72、栏高 116；矮窗 66 × 44、78 × 52、9、66、102（UI-55）")
    func stripMetrics() {
        let r = StripMetrics.make(short: false), s = StripMetrics.make(short: true)
        #expect(r.thumb == CGSize(width: 78, height: 52) && r.selected == CGSize(width: 90, height: 60))
        #expect(r.spacing == 11 && r.railHeight == 72 && r.metaHeight == 40 && r.dockHeight == 116)
        #expect(r.metaHeight + r.railHeight + 4 == r.dockHeight)
        #expect(s.thumb == CGSize(width: 66, height: 44) && s.selected == CGSize(width: 78, height: 52))
        #expect(s.spacing == 9 && s.railHeight == 66 && s.metaHeight == 34 && s.dockHeight == 102)
        #expect(s.metaHeight + s.railHeight + 2 == s.dockHeight)
        // 当前那格左右各多 3：第 2 格（当前）中心 = 6 + 78 + 11 + 96 / 2；后面的格子跟着往后挪
        let second: CGFloat = 143, thirdAfterSelected: CGFloat = 241, thirdPlain: CGFloat = 223
        #expect(r.centerX(of: 1, selected: 1) == second)               // 6 + 78 + 11 + 48
        #expect(r.centerX(of: 2, selected: 1) == thirdAfterSelected)   // 6 + 78 + 11 + 96 + 11 + 39
        #expect(r.centerX(of: 2, selected: nil) == thirdPlain)         // 6 + 2 × 89 + 39
        // 两端渐隐：还能滚多少，最多 40
        #expect(StripMetrics.fade(-3) == 0 && StripMetrics.fade(17) == 17 && StripMetrics.fade(300) == 40)
    }

    @Test("信息行、图标视图底栏不再有能点的星，提示「再点一次 = 清除星级」一起去掉（SP-28、SP-31、SP-33）")
    func noStarsInRows() throws {
        // 源码和字符串目录都读 scripts/run-tests.sh 镜像到 /tmp 的那一份（读「桌面」要等系统授权）
        for file in try T5.sources() where file.path.hasPrefix("Views/") {
            let text = file.lines.joined(separator: "\n")
            #expect(!text.contains("InfoRowStars"), "\(file.path)")
            #expect(!text.contains("再点一次 = 清除星级"), "\(file.path)")
        }
        let resources = ProcessInfo.processInfo.environment["YILAN_RESOURCES_DIR"].map(URL.init(fileURLWithPath:))
            ?? T5.sourceRoot.appendingPathComponent("Resources")
        let strings = try String(contentsOf: resources.appendingPathComponent("Localizable.xcstrings"), encoding: .utf8)
        #expect(!strings.contains("再点一次 = 清除星级"))
        #expect(!strings.contains("关掉后只在缩略图栏的信息行里显示"))
        #expect(strings.contains("按 0–5 评星后，画面上闪现约 1 秒星级。关掉后只在缩略图角上的星级小标里显示；铺满窗口时照样闪现。"))
    }
}

/// F1-07「信息面板 5 星只画 4 颗」：五颗星是固定 5 个、固定尺寸，宽度够用，不会被挤掉
@Suite("信息面板的五颗星")
@MainActor
struct InfoPanelStarsTests {
    @Test("五颗星一共 92 宽（16 × 5 + 3 × 4），任何星级、能不能评都一样")
    func fiveStarsFit() {
        for rating in 0...5 {
            for enabled in [true, false] {
                let view = NSHostingView(rootView: StarRow(rating: rating, size: 16, spacing: 3, enabled: enabled) { _ in })
                #expect(view.fittingSize.width == 92)
            }
        }
    }

    @Test("信息面板中间分组区的高度：放得下取内容高度（不滚动），放不下取到面板上限为止（F1-07）")
    func scrollDecision() {
        #expect(!InfoPanel.scrolls(naturalHeight: 500, maxHeight: 600))
        #expect(InfoPanel.scrolls(naturalHeight: 640, maxHeight: 600))
        // 顶部 44、底部 28（内边距都算在里面，v0.8 第二轮界面没有另加的间距）：上限 600 时分组区最多 528
        #expect(InfoPanel.chromeSpacing == 0)
        #expect(InfoPanel.sectionsHeight(content: 300, header: 44, footer: 28, maxHeight: 600) == 300)
        #expect(InfoPanel.sectionsHeight(content: 800, header: 44, footer: 28, maxHeight: 600) == 528)
        #expect(InfoPanel.sectionsHeight(content: 800, header: 44, footer: 28, maxHeight: 60) == 0)
    }
}

@Suite("VA2 长底片定位与当前项找回")
struct StripLocatorTests {
    @MainActor
    @Test("VA2-13：左右找回键与缩略图同轴，定位刻度不影响按钮高度")
    func homeAlignment() throws {
        for metrics in [StripMetrics.regular, .short, .presentation] {
            for width: CGFloat in [320, 915] {
                let viewport = StripViewport()
                let center = metrics.centerX(of: 61, selected: 61)
                let locator = StripLocator(viewport: viewport, metrics: metrics, count: 240,
                                           currentIndex: 61, jump: { _ in }, home: {})
                for leading in [true, false] {
                    viewport.bounds = FilmstripBounds(offset: leading ? center + 200 : 0,
                                                      width: width, content: center * 3)
                    let renderer = ImageRenderer(content: locator.frame(width: width))
                    renderer.scale = 2
                    let image = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
                    #expect(image.pixelsHigh == Int(2 * metrics.railHeight))
                    let x = leading ? 40 : image.pixelsWide - 40
                    let ys = (0..<image.pixelsHigh).filter { (image.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.1 }
                    let top = try #require(ys.first)
                    let bottom = try #require(ys.last)
                    let axis = CGFloat(top + bottom + 1) / 4
                    #expect(ys.count == 58)
                    #expect(axis == (metrics.railHeight - metrics.bottomPadding) / 2)
                    #expect((image.colorAt(x: image.pixelsWide - x, y: Int(axis * 2))?.alphaComponent ?? 0) == 0)
                }
            }
        }
    }

    @Test("等宽步长保留当前项放大、邻格间距和两端边距")
    func fixedPitch() {
        for layout in [StripMetrics.regular, .short, .presentation] {
            for selected: Int? in [nil, 0, 2, 4] {
                var x = layout.stripPadding(selected: selected)
                for index in 0..<5 {
                    let insets = layout.stripInsets(for: index, selected: selected)
                    let slot = index == selected ? layout.selectedSlot : layout.thumb.width
                    #expect(insets.leading + slot + insets.trailing == layout.thumb.width + layout.spacing)
                    #expect(x + insets.leading + slot / 2 == layout.centerX(of: index, selected: selected))
                    x += insets.leading + slot + insets.trailing
                }
            }
        }
    }

    @Test("千张长底片首尾不越界，中段居中，单项筛选恢复后能直达")
    func centeredPosition() {
        let layout = StripMetrics.regular
        #expect(layout.centeredOffset(index: 0, count: 1, width: 780) == 0)
        #expect(layout.centeredOffset(index: 0, count: 1200, width: 780) == 0)
        #expect(layout.centeredOffset(index: 930, count: 1200, width: 780) == 82_434)
        #expect(layout.centeredOffset(index: 1199, count: 1200, width: 780) == 106_039)
    }

    @Test("240 项首中尾直达，超出可拖动范围时钳制，窗口全部放得下则隐藏")
    func travel() {
        let layout = StripMetrics.regular
        let center = layout.centerX(of: 119, selected: 119)
        let total = layout.centerX(of: 239, selected: 119) + layout.thumb.width / 2 + layout.sidePadding
        var view = FilmstripBounds(width: 720, content: total)
        #expect(view.canScroll && view.outside(center))
        #expect(view.location(-0.4) == 0 && view.location(0) == 0)
        view.offset = view.location(0.5)
        #expect(!view.outside(center) && view.offset == view.maximum / 2)
        view.offset = view.location(1)
        #expect(view.offset == total - 720 && view.outside(center))
        #expect(view.location(1.2) == view.maximum)
        view.width = total
        #expect(!view.canScroll && !view.outside(center))
    }
}
