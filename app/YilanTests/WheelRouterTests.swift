import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 A10：滚轮分流（TW1、TW2、TW-26，技术方案第二部分 3.9）

@Suite("滚轮分流（A10）")
@MainActor
struct WheelRouterTests {
    private let size = CGSize(width: 1200, height: 800)

    private func target(_ x: CGFloat, fromBottom: CGFloat, mode: StageMode = .normal, panelOpen: Bool = false,
                        dockShown: Bool = true, stripVisible: Bool = true, barShown: Bool = true) -> WheelTarget {
        StageZones.wheelTarget(x: x, yFromTop: size.height - fromBottom,
                               layout: StageLayout(size: size, mode: mode, panelOpen: panelOpen),
                               dockShown: dockShown, stripVisible: stripVisible, barShown: barShown)
    }

    @Test("平时：缩略图那一行和信息行算缩略图栏（TW-01）；栏宽以外、栏上方算画面（TW-08）")
    func normalStrip() {
        #expect(target(600, fromBottom: 50) == .strip)        // 缩略图那一行
        #expect(target(600, fromBottom: 115) == .strip)       // 信息行
        #expect(target(600, fromBottom: 400) == .stage)
        #expect(target(40, fromBottom: 50) == .stage)         // 栏宽 900 以外
        #expect(target(600, fromBottom: 50, stripVisible: false, barShown: false) == .stage)   // T 收起后那块算画面（TW-11 作废后的规则）
    }

    @Test("控制条：整条都算（TW-14、TW-26）；淡出后原来的位置算画面（TW-23）")
    func floatingBar() {
        // 平时控制条底边 148（照片区下边 132 + 16，UI-89）、高 46、宽 640，按窗口居中
        #expect(target(600, fromBottom: 160) == .floatingBar)
        #expect(target(600 - 319, fromBottom: 149) == .floatingBar)   // 左端的按钮
        #expect(target(600 + 319, fromBottom: 193) == .floatingBar)   // 右端（音量、铺满）
        #expect(target(600 - 330, fromBottom: 160) == .stage)
        #expect(target(600, fromBottom: 200) == .stage)
        #expect(target(600, fromBottom: 160, barShown: false) == .stage)
        // T 收起：控制条落到 40（24 + 16）
        #expect(target(600, fromBottom: 50, stripVisible: false) == .floatingBar)
    }

    @Test("铺满、全屏：缩略图栏浮出来时同平时（TW-12），没浮出来时那块算画面；控制条跟着落到 16")
    func edgeless() {
        #expect(target(600, fromBottom: 50, mode: .fill, dockShown: true) == .strip)
        #expect(target(600, fromBottom: 160, mode: .fill, dockShown: true) == .floatingBar)
        #expect(target(600, fromBottom: 50, mode: .fill, dockShown: false, barShown: false) == .stage)
        #expect(target(600, fromBottom: 30, mode: .fill, dockShown: false) == .floatingBar)
        #expect(target(600, fromBottom: 50, mode: .fullScreen, dockShown: true) == .strip)
        // 铺满且让开信息面板：控制条在面板左边那块里居中
        let layout = StageLayout(size: size, mode: .fill, panelOpen: true)
        #expect(target(layout.floatingBarCenterX, fromBottom: 30, mode: .fill, panelOpen: true, dockShown: false) == .floatingBar)
        #expect(target(1150, fromBottom: 30, mode: .fill, panelOpen: true, dockShown: false) == .stage)
    }

    @Test("窗口外一律算画面")
    func outside() {
        #expect(target(-5, fromBottom: 50) == .stage)
        #expect(target(600, fromBottom: -5) == .stage)
    }

    @Test("哪些算鼠标滚轮（TW-04、TW-07）")
    func mouseWheel() {
        #expect(BrowserModel.isMouseWheel(precise: false, phaseEmpty: true, momentumEmpty: true))       // 一格一格
        #expect(BrowserModel.isMouseWheel(precise: true, phaseEmpty: true, momentumEmpty: true))        // 平滑滚动鼠标
        #expect(!BrowserModel.isMouseWheel(precise: true, phaseEmpty: false, momentumEmpty: true))      // 触控板
        #expect(!BrowserModel.isMouseWheel(precise: true, phaseEmpty: true, momentumEmpty: false))      // 触控板惯性
    }

    @Test("缩略图栏滚到哪里：一格两个缩略图、方向、夹在两端（TW-02、TW-03、TW-04、TW-10）")
    func stripTarget() {
        let step = BrowserModel.stripNotchStep
        #expect(step == 164)
        // delta < 0（大图上是下一个）往后滚
        #expect(BrowserModel.stripScrollTarget(from: 0, delta: -1, notched: true, maxX: 1000) == step)
        #expect(BrowserModel.stripScrollTarget(from: 500, delta: 1, notched: true, maxX: 1000) == 500 - step)
        // 连滚在上一次的目标上累加，到头停住
        #expect(BrowserModel.stripScrollTarget(from: 900, delta: -3, notched: true, maxX: 1000) == 1000)
        #expect(BrowserModel.stripScrollTarget(from: 100, delta: 2, notched: true, maxX: 1000) == 0)
        // 平滑滚动：滚多少移动多少
        #expect(BrowserModel.stripScrollTarget(from: 200, delta: -37, notched: false, maxX: 1000) == 237)
        #expect(BrowserModel.stripScrollTarget(from: 200, delta: 12.5, notched: false, maxX: 1000) == 187.5)
        // 一屏放得下：不动
        #expect(BrowserModel.stripScrollTarget(from: 0, delta: -1, notched: true, maxX: 0) == 0)
        #expect(BrowserModel.stripScrollTarget(from: 0, delta: -1, notched: true, maxX: -40) == 0)
    }

    @Test("控制条上滚轮：控制条不淡出，停止 0.8 秒后放开（VX-13）")
    func barHold() async throws {
        let dir = try MetaFixtures.copy(["river.mp4"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try T5.model(dir)
        defer { m.video.stop() }
        m.noteWheelOnFloatingBar()
        #expect(m.floatingBarHolds.contains(.wheel))
        try await Task.sleep(for: .milliseconds(400))
        m.noteWheelOnFloatingBar()   // 又滚了一下：重新计
        try await Task.sleep(for: .milliseconds(500))
        #expect(m.floatingBarHolds.contains(.wheel))
        #expect(await T5.waitFor { !m.floatingBarHolds.contains(.wheel) })
    }
}

// 缩略图栏滚动被拉回（macOS 15 上滚轮滚缩略图栏抽搐，TW-03、TW-06）：
// 模型不能绕过 SwiftUI 直接改 NSClipView 的位置，要交给缩略图条自己的 ScrollPosition 去滚
@Suite("缩略图栏滚轮交给 SwiftUI 滚（TW-03、TW-06）")
@MainActor
struct StripWheelScrollTests {
    /// 宽 300 的缩略图条，内容 2000 宽，停在 400
    private func strip() -> NSScrollView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 62))
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 2000, height: 62))
        scroll.contentView.setBoundsOrigin(NSPoint(x: 400, y: 0))
        return scroll
    }

    @Test("一格一格的滚轮：交给缩略图条带动画滚两个缩略图，不直接改滚动视图；连滚在上一格的目标上累加")
    func notched() throws {
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        let scroll = strip()
        m.stripScrollView = scroll
        var calls: [(CGFloat, Bool)] = []
        m.stripScroller = { calls.append(($0, $1)) }
        m.scrollStrip(deltaY: -1, notched: true)
        m.scrollStrip(deltaY: -1, notched: true)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let second: CGFloat = reduce ? 564 : 728
        #expect(calls.map(\.0) == [564, second])
        #expect(calls.allSatisfy { $0.1 == !reduce })
        #expect(scroll.contentView.bounds.origin.x == 400)
    }

    @Test("平滑滚动鼠标：滚多少移动多少，不带动画；一屏放得下时什么都不做")
    func smooth() throws {
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        let scroll = strip()
        m.stripScrollView = scroll
        var calls: [(CGFloat, Bool)] = []
        m.stripScroller = { calls.append(($0, $1)) }
        m.scrollStrip(deltaY: 25, notched: false)
        #expect(calls.count == 1)
        #expect(calls.first?.0 == 375)
        #expect(calls.first?.1 == false)
        #expect(scroll.contentView.bounds.origin.x == 400)
        scroll.documentView?.frame.size.width = 300
        m.scrollStrip(deltaY: -1, notched: true)
        #expect(calls.count == 1)
    }
}
