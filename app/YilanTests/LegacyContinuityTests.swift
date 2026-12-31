import AppKit
import Testing
@testable import Yilan

/// 用实际菜单、按键分发与样片副本串起 0.8.2 的入口。手动时钟下放映不会播放声音。
@Suite("旧版入口与选片、放映的衔接")
@MainActor
struct LegacyContinuityTests {
    private func browser(_ folder: URL) throws -> BrowserModel {
        let model = try GridFolderFixture.model(folder)
        let layout = try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
        model.keymapStore = KeymapStore(keymap: .standard, layout: layout)
        model.slideshowRuntime.clock.manual = 0
        model.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        model.choosePresentationOrder(.sequential)
        return model
    }

    @Test("GF-51、VA5-46 只有子目录时全选无效，快捷键和菜单都不能把浏览变成选片")
    func foldersDoNotStartPicking() throws {
        let root = try GridFolderFixture.make(subfolders: ["交付"], photos: [])
        defer { GridFolderFixture.cleanup(root) }
        let m = try browser(root)
        let original = m.grid
        try #require(m.isGrid && !m.isPicking && m.items.isEmpty)
        #expect(m.gridBlankMenuEntries().first?.enabled == false)
        #expect(m.handleKey(try T5.key(0, "a", .command)))
        #expect(!m.isPicking && m.grid == original)
        m.selectAllFromMenu()
        #expect(!m.isPicking && m.grid == original)
    }

    @Test("VA4-16、VA5-34、VA5-41 隐藏唯一选中的照片后，不能把同下标的未选视频当作操作目标")
    func hiddenPhotoDoesNotTargetVideo() throws {
        let root = try GridFolderFixture.make(subfolders: ["交付"], photos: ["aurora.jpg", "river.mp4"])
        defer { GridFolderFixture.cleanup(root) }
        let m = try browser(root)
        let photo = try #require(m.items.first)
        try #require(photo.kind == .image)
        let folder = try #require(m.subfolders.first?.url)
        m.beginPicking()
        m.gridClick(folder, command: true, shift: false)
        m.gridClick(photo.url, command: true, shift: false)
        try #require(m.current == photo)
        let picks = m.grid.selection
        #expect(m.handleKey(try T5.key(20, "3", .command)))
        #expect(m.filter == .videos && m.items.count == 1)
        #expect(m.grid.selection == [folder] && m.hiddenPicks == [photo.url])
        #expect(m.current == nil && !m.canDelete && !m.canStartPresentation)
        #expect(m.frameTargets.isEmpty && m.transferTargets.isEmpty)
        #expect(m.handleKey(try T5.key(0, "a", .command)))
        #expect(m.grid.selection == Set(m.itemURLs).union([folder]))
        #expect(m.current?.kind == .video && m.canStartPresentation)
        #expect(m.handleKey(try T5.key(0, "a", [.option, .command])))
        #expect(m.grid.selection == [folder] && m.hiddenPicks == [photo.url])
        #expect(m.handleKey(try T5.key(18, "1", .command)))
        #expect(m.grid.selection == picks && m.current == photo && m.hiddenPicks.isEmpty)
    }

    @Test("VA5-34、VA6-13 在画廊用 ⌘2 / ⌘3 切换同下标的照片和视频，播放器与当前文件同步")
    func typeKeysLoadTheNewStage() throws {
        let root = try GridFolderFixture.make(subfolders: [], photos: ["aurora.jpg", "river.mp4"])
        defer { GridFolderFixture.cleanup(root) }
        let m = try browser(root)
        defer { m.video.stop() }
        let photo = try #require(m.items.first { $0.kind == .image })
        let clip = try #require(m.items.first { $0.kind == .video })
        m.openFromGrid(photo.url)
        try #require(m.currentIndex == 0 && !m.isGrid)
        #expect(m.handleKey(try T5.key(20, "3", .command)))
        #expect(m.current == clip && m.video.item == clip)
        #expect(m.handleKey(try T5.key(19, "2", .command)))
        #expect(m.current == photo && m.video.item == nil)
    }

    @Test("VA5-50 从侧栏 ⇧⌘F 放映，Esc 后方向键和空格命中网格焦点并保留原勾选")
    func sidebarPlaybackReturn() throws {
        let root = try GridFolderFixture.make(subfolders: [], photos: ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        defer { GridFolderFixture.cleanup(root) }
        let m = try browser(root)
        defer { m.stopSlideshow() }
        m.sidebar.userWantsVisible = true
        m.sidebarLayoutChanged(windowWidth: 1280)
        let urls = m.itemURLs
        try #require(urls.count == 3)
        m.beginPicking()
        m.gridClick(urls[0], command: true, shift: false)
        m.gridClick(urls[2], command: true, shift: false)
        let original = m.grid
        #expect(m.handleKey(try T5.key(KeyCode.tab)))
        try #require(m.sidebarHasKeyboardFocus)
        #expect(m.handleKey(try T5.key(3, "F", [.shift, .command])))
        try #require(m.slideshow?.queue == [urls[0], urls[2]])
        // 对应 RootView 在侧栏隐藏时的布局回调。
        m.sidebarLayoutChanged(windowWidth: 1280)
        #expect(m.handleKey(try T5.key(KeyCode.escape)))
        #expect(m.isGrid && !m.sidebarHasKeyboardFocus && m.grid == original)
        #expect(m.handleKey(try T5.key(KeyCode.left)))
        #expect(m.grid.focus == urls[1] && m.grid.selection == original.selection)
        #expect(m.handleKey(try T5.key(KeyCode.space, " ")))
        #expect(!m.isGrid && m.current?.url == urls[1])
        #expect(m.presentationPlan().list.map(\.url) == [urls[0], urls[2]])
        #expect(m.handleKey(try T5.key(KeyCode.space, " ")))
        #expect(m.isGrid && m.grid.focus == urls[1] && m.grid.selection == original.selection)
    }

    @Test("VA5-42、45、51 升级前两个自定义键仍能从菜单和键盘控制放映，不会转给取帧")
    func previousPlaybackShortcuts() throws {
        let root = try GridFolderFixture.make(subfolders: [], photos: ["aurora.jpg", "IMG_2034.jpg"])
        defer { GridFolderFixture.cleanup(root) }
        let m = try browser(root)
        defer { m.stopSlideshow() }
        let suite = T5.emptySuite()
        defer { suite.defaults.removePersistentDomain(forName: suite.name) }
        let json = #"{"actions":{"slideshow":[{"char":"c","code":8,"mods":["shift","cmd"]}],"video.playPause":[{"char":"s","code":1,"mods":["shift","cmd"]}]},"version":1}"#
        suite.defaults.set(Data(json.utf8), forKey: AppSettings.Key.shortcutOverrides)
        m.keymapStore = KeymapStore(defaults: suite.defaults, layout: m.keymapStore.layout)
        let toggle = try T5.key(8, "C", [.shift, .command])
        let pause = try T5.key(1, "S", [.shift, .command])
        let label = MenuShortcut(key: "c", command: true, shift: true)
        #expect(m.menuShortcut(.videoSaveFrame) == nil && m.menuShortcut(.videoCopyFrame) == nil)
        #expect(m.viewMenuStageItems().first { $0.action == .toggleSlideshow }?.shortcut == label)
        let entry = try #require(m.gridBlankMenuEntries().first { $0.shortcut == label })
        try #require(entry.enabled)
        entry.run?()
        try #require(m.slideshow?.userPaused == false)
        #expect(m.fileMenu(.single).first { $0.action == .toggleSlideshow }?.shortcut == label)
        #expect(m.handleKey(pause))
        #expect(m.slideshow?.userPaused == true)
        _ = m.handleKey(try T5.key(KeyCode.space, " "))
        #expect(m.slideshow?.userPaused == true)
        #expect(m.handleKey(pause))
        #expect(m.slideshow?.userPaused == false)
        #expect(m.handleKey(toggle))
        #expect(m.isGrid && m.slideshow == nil && !m.frameSave.busy)
    }
}
