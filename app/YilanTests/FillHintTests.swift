import AppKit
import Foundation
import Testing
@testable import Yilan

/// 铺满窗口的两种提示、铺满时打星和标签的闪现（v0.7 VX-36 至 VX-41、VX-72 至 VX-79、VX-98；技术方案第二部分 3.6）
@Suite("铺满窗口：提示、星级闪现的位置和时长")
@MainActor
struct FillHintTests {
    private let files = ["aurora.jpg", "IMG_2034.jpg", "river.mp4"]

    private func model(settings: AppSettings? = nil) throws -> BrowserModel {
        try T5.model(try MetaFixtures.copy(files), settings: settings)
    }

    @Test("VX-36、VX-37：第一次打开铺满出提示（5 秒），记下来；之后再打开不出")
    func firstHintOnce() throws {
        let settings = T5.settings()
        let m = try model(settings: settings)
        #expect(!settings.didShowFillHint)
        m.toggleFillWindow()
        #expect(m.fillHint == .first)
        #expect(settings.didShowFillHint)
        #expect(FillHint.first.duration == .seconds(5))
        // 退出铺满：提示一起消失
        m.toggleFillWindow()
        #expect(m.fillHint == nil)
        m.toggleFillWindow()
        #expect(m.fillHint == nil)
        // 记在设置里：新建一份读回来还是出现过
        let fresh = try model(settings: settings)
        fresh.fillWindow = false
        fresh.toggleFillWindow()
        #expect(fresh.fillHint == nil)
    }

    @Test("VX-39：幻灯片带来的铺满不出提示，也不算出现过")
    func slideshowDoesNotCount() throws {
        let settings = T5.settings()
        let m = try model(settings: settings)
        m.slideshow = SlideshowSession()
        #expect(m.stageMode == .fill)
        m.showFillHint(.first)
        #expect(m.fillHint == nil)
        m.fillWindowOpened()
        #expect(m.fillHint == nil)
        #expect(!settings.didShowFillHint)
    }

    @Test("VX-38：按任意键、点一下立刻消失（这次按键照常起作用由监听保证不吃掉事件）")
    func dismiss() throws {
        let m = try model()
        m.toggleFillWindow()
        #expect(m.fillHint == .first)
        m.dismissFillHint()
        #expect(m.fillHint == nil)
        #expect(m.stageMode == .fill)
    }

    @Test("VX-40：打开窗口时开关已经是开的，出 2 秒短提示，每次打开窗口一次；开关关着不出")
    func restoredHint() throws {
        let settings = T5.settings()
        settings.fillWindow = true
        let m = try model(settings: settings)
        m.fillWindowOpened()
        #expect(m.fillHint == .restored)
        #expect(FillHint.restored.duration == .seconds(2))
        m.dismissFillHint()
        // 同一次打开里不再出
        m.checkRestoredFillHint()
        #expect(m.fillHint == nil)
        // 再打开一次窗口：又出
        m.fillWindowOpened()
        #expect(m.fillHint == .restored)
        // 开关关着：不出
        let off = try model()
        off.fillWindowOpened()
        #expect(off.fillHint == nil)
    }

    @Test("VX-40：窗口打开时还没有当前文件，等显示出当前文件时再判断")
    func restoredWaitsForCurrent() throws {
        let settings = T5.settings()
        settings.fillWindow = true
        let m = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
        m.fillWindowOpened()
        #expect(m.fillHint == nil)
        let folder = try MetaFixtures.copy(files)
        let items = try FolderScanner.scan(folder: folder)
        m.apply(FolderScanner.Result(folder: folder, items: items, initialIndex: 0,
                                     sidecars: SidecarIndex.scan(folder: folder, media: items)))
        m.checkRestoredFillHint()
        #expect(m.fillHint == .restored)
    }

    @Test("VX-98：全屏里不出两种提示；打开窗口时是全屏的，之后也不补")
    func fullScreenNoHint() throws {
        let settings = T5.settings()
        settings.fillWindow = true
        let m = try model(settings: settings)
        m.isFullScreen = true
        m.fillWindowOpened()
        #expect(m.fillHint == nil)
        m.isFullScreen = false
        m.checkRestoredFillHint()
        #expect(m.fillHint == nil)
        m.isFullScreen = true
        m.showFillHint(.first)
        #expect(m.fillHint == nil)
    }

    @Test("VX-75：星级闪现顶掉铺满的提示，不再回来")
    func flashReplacesHint() throws {
        let m = try model()
        m.toggleFillWindow()
        #expect(m.fillHint == .first)
        m.flash(4)
        #expect(m.ratingFlash?.value == 4)
        #expect(m.fillHint == nil)
    }

    @Test("两条提示不叠在一起：铺满的提示还在时出顶部提示条（⇧F 后马上 ⌥⌘F「已清除筛选 · 恢复」），新的替换旧的；反过来也一样；底部的提示条不影响")
    func toastReplacesHint() throws {
        let m = try model()
        m.toggleFillWindow()
        #expect(m.fillHint == .first)
        var f = BrowseFilter()
        f.format.selected = [.jpeg]
        m.setBrowseFilter(f)
        m.clearFilterWithToast()
        #expect(m.toast?.action == .restoreFilter)
        #expect(m.fillHint == nil)
        // 顶部提示条还在时出铺满的提示：提示条收起
        m.showFillHint(.restored)
        #expect(m.fillHint == .restored && m.toast == nil)
        // 底部的提示条（编辑保存后）和铺满的提示位置不同，两个都留着
        m.showToast(symbol: "", text: "bottom", bottom: true)
        #expect(m.fillHint == .restored && m.toast?.bottom == true)
        m.showFillHint(.restored)
        #expect(m.toast?.bottom == true)
    }

    @Test("VX-76：铺满时关掉「评星时在画面上闪现星级」仍然闪；平时、全屏照设置不闪")
    func fillIgnoresSetting() throws {
        let settings = T5.settings()
        settings.flashRatingOnStage = false
        let m = try model(settings: settings)
        m.flash(3)
        #expect(m.ratingFlash == nil)
        m.toggleFillWindow()
        m.flash(3)
        #expect(m.ratingFlash?.value == 3)
        m.ratingFlash = nil
        m.isFullScreen = true
        m.flash(2)
        #expect(m.ratingFlash == nil)
    }

    @Test("VX-72、VX-79：铺满、全屏的大图视图里闪现在上方 0.8 秒；平时、图标视图约 1 秒")
    func flashDuration() throws {
        let m = try model()
        #expect(!m.flashesAtTop)
        m.toggleFillWindow()
        #expect(m.flashesAtTop)
        m.fillWindow = false
        m.isFullScreen = true
        #expect(m.flashesAtTop)
        m.viewMode = .grid
        #expect(!m.flashesAtTop)
        #expect(StarBar.flashDuration(atTop: true) == .milliseconds(800))
        #expect(StarBar.flashDuration(atTop: false) == .seconds(1))
    }

    @Test("flashPlacement：平时照片 140 / 32，平时视频在控制条上方 12（206 / 98，控制条位置按 UI-89），铺满和全屏顶部 28（VX-72、VX-78、VX-79）")
    func placementTable() {
        #expect(StarBar.flashPlacement(mode: .normal, isVideo: false, stripVisible: true) == .bottom(140))
        #expect(StarBar.flashPlacement(mode: .normal, isVideo: false, stripVisible: false) == .bottom(32))
        #expect(StarBar.flashPlacement(mode: .normal, isVideo: true, stripVisible: true) == .bottom(206))
        #expect(StarBar.flashPlacement(mode: .normal, isVideo: true, stripVisible: false) == .bottom(98))
        for mode in [StageMode.fill, .fullScreen] {
            for video in [false, true] {
                #expect(StarBar.flashPlacement(mode: mode, isVideo: video, stripVisible: true) == .top(28))
            }
        }
    }

    @Test("文案：两种提示的中英文，「·」和键帽拆得出来")
    func texts() {
        let title = String(localized: "已铺满窗口 · 按 [Esc] 退出")
        #expect(KeycapText.segments(title).contains(.key("Esc")))
        #expect(KeycapText.segments(String(localized: "铺满窗口 · 按 [Esc] 退出")).contains(.key("Esc")))
    }
}
