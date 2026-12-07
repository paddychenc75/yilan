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
        // 平时控制条底边 144、高 46、宽 640，按窗口居中
        #expect(target(600, fromBottom: 160) == .floatingBar)
        #expect(target(600 - 319, fromBottom: 145) == .floatingBar)   // 左端的按钮
        #expect(target(600 + 319, fromBottom: 189) == .floatingBar)   // 右端（音量、铺满）
        #expect(target(600 - 330, fromBottom: 160) == .stage)
        #expect(target(600, fromBottom: 200) == .stage)
        #expect(target(600, fromBottom: 160, barShown: false) == .stage)
        // T 收起：控制条落到 36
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
