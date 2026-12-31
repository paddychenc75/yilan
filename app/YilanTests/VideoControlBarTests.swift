import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Yilan

/// 视频控制条本身（v0.7 VX-04 至 VX-06、VX-42 至 VX-45、VT-01、VT-05、VT-06；技术方案第二部分 3.2、3.6）
@Suite("视频控制条：倍速按钮、铺满按钮、窄窗口收音量")
@MainActor
struct VideoControlBarTests {
    private func bar(_ fill: FillButtonState = .off) -> VideoControlBar {
        let settings = AppSettings(defaults: T5.suite().defaults)   // 合成开关显式关（技术方案第四部分 3.20）
        let video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        return VideoControlBar(video: video, settings: settings, fill: fill)
    }

    /// 一整排按钮最少要多宽（进度条按最短算），再加控制条左右的留白（带音量 7 + 10，不带 7 + 7）
    private func needed(showsVolume: Bool) -> CGFloat {
        NSHostingView(rootView: bar().row(showsVolume: showsVolume)).fittingSize.width + (showsVolume ? 17 : 14)
    }

    @Test("UI-89：控制条 524 以上一排带音量滑杆（64），不到 524 收起滑杆只留喇叭，不到 378 折成两排、高 70；各档都放得下")
    func arrangements() {
        #expect(VideoControlBar.arrangement(width: 640) == .full)
        #expect(VideoControlBar.arrangement(width: 524) == .full)
        #expect(VideoControlBar.arrangement(width: 523) == .noVolume)
        #expect(VideoControlBar.arrangement(width: 378) == .noVolume)
        #expect(VideoControlBar.arrangement(width: 377) == .twoRows)
        #expect(VideoControlBar.height(width: 600) == 46 && VideoControlBar.height(width: 300) == 70)
        #expect(VolumeSlider.width == 64)
        // 到了换排法的宽度，这一档的按钮仍然放得下（进度条不短于最短值）
        #expect(needed(showsVolume: true) <= Look.videoBarHidesVolumeBelow)
        #expect(needed(showsVolume: false) <= Look.videoBarTwoRowsBelow)
        #expect(VideoControlBar.minTrackWidth == 120)
        // 窗口宽 480 时控制条 440（UI-89：看图区 − 40），已经收起音量（设计稿 433）
        let narrow = StageLayout(size: CGSize(width: 480, height: 600), mode: .normal, panelOpen: false).floatingBarWidth
        #expect(VideoControlBar.arrangement(width: narrow) == .noVolume)
    }

    @Test("进度条：槽、缓冲、已播放都是 4 高，圆点 12；上下 28 高都能点和拖", arguments: [true, false])
    func scrubTrack(_ buffer: Bool) async throws {
        let video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        video.prepare(try MetaFixtures.item(MetaFixtures.sample.appendingPathComponent("river.mp4")))
        defer { video.stop() }
        try #require(await T5.waitFor { video.duration > 0 })
        if buffer {
            // 缓冲到哪儿只在播放时更新
            video.setMuted(true)
            video.play()
            try #require(await T5.waitFor { video.bufferedTime > video.duration * 0.9 })
            video.pause()
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 28), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: ScrubTrack(video: video, showsBuffer: buffer).frame(width: 200).background(.black))
        window.contentView = host
        window.orderBack(nil)
        func click(_ x: CGFloat, _ y: CGFloat, dragTo end: CGFloat? = nil) async throws {
            for (type, at) in [(NSEvent.EventType.leftMouseDown, x), (.leftMouseDragged, end ?? x), (.leftMouseUp, end ?? x)] {
                window.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: at, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            try await Task.sleep(for: .milliseconds(120))
        }
        for y: CGFloat in [1.5, 14, 26.5] {
            try await click(40, y)
            #expect(await T5.waitFor { abs(video.currentTime / video.duration - 0.2) < 0.02 }, "点 \(y)")
            try await click(40, y, dragTo: 100)
            #expect(await T5.waitFor { abs(video.currentTime / video.duration - 0.5) < 0.02 }, "拖 \(y)")
        }
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let k = CGFloat(bitmap.pixelsWide) / 200
        func height(_ x: CGFloat) -> CGFloat {
            CGFloat((0..<bitmap.pixelsHigh).count { (bitmap.colorAt(x: Int(x * k), y: $0)?.usingColorSpace(.sRGB)?.greenComponent ?? 0) > 0.15 }) / k
        }
        #expect(height(40) == 4 && height(150) == 4, "\(height(40))、\(height(150))")
        #expect(abs(height(100) - 12) <= 1, "\(height(100))")
    }

    @Test("VX-42 至 VX-44：铺满按钮三种状态的提示和辅助功能名称")
    func fillButtonTexts() {
        #expect(FillButtonState.off.help == String(localized: "铺满窗口（⇧F）"))
        #expect(FillButtonState.on.help == String(localized: "退出铺满窗口（⇧F）"))
        #expect(FillButtonState.disabled.help == String(localized: "全屏时画面已经占满"))
        #expect(FillButtonState.off.accessibilityLabel == String(localized: "铺满窗口"))
        #expect(FillButtonState.on.accessibilityLabel == String(localized: "退出铺满窗口"))
        #expect(FillButtonState.disabled.accessibilityLabel == String(localized: "铺满窗口"))
    }

    @Test("VX-44：全屏时点铺满按钮没有反应；没铺满、铺满中点了才开关")
    func disabledDoesNothing() {
        var calls = 0
        for state in [FillButtonState.off, .on, .disabled] {
            var b = bar(state)
            b.onToggleFill = { calls += 1 }
            b.tapFill()
        }
        #expect(calls == 2)
    }

    @Test("VT-01：倍速按钮默认 1×；按钮上的字「0.5×」「1.25×」")
    func speedPlaceholder() {
        #expect(bar().speed == 1 && VideoPlayerController.label(bar().speed) == "1×")
        #expect(VideoPlayerController.speeds.map(VideoPlayerController.label) == ["0.5×", "1×", "1.25×", "1.5×", "2×"])
    }

    @Test("VT-31 拷贝与铺满共用放映条的 16 点图标槽，切换状态保留原有 27 点热区")
    func videoActionSizes() {
        let actions: [VideoActionLabel.Action] = [.copyFrame, .fill(.off), .fill(.on), .fill(.disabled)]
        for action in actions {
            let label = VideoActionLabel(action: action)
            let slot = NSHostingView(rootView: label.glyph).fittingSize
            #expect(slot == CGSize(width: 16, height: 16))
            #expect(NSHostingView(rootView: label).fittingSize == CGSize(width: 27, height: 27))
        }
    }

    @Test("铺满按钮的图形：没铺满角标朝外、铺满中朝里，都在 24 × 24 的框里")
    func fillGlyph() {
        let rect = CGRect(x: 0, y: 0, width: 24, height: 24)
        for inward in [false, true] {
            let box = FillGlyph(inward: inward).path(in: rect).boundingRect
            #expect(box.minX >= 2.5 && box.maxX <= 21.5 && box.minY >= 4.5 && box.maxY <= 19.5)
        }
        #expect(FillGlyph(inward: false).path(in: rect) != FillGlyph(inward: true).path(in: rect))
    }

    @Test("进度条时间气泡：中心在进度条中线上方 23（设计稿 .trk .tip bottom:16），横向夹在进度条两端；控制条高 46 时气泡中线正好在控制条上沿")
    func scrubTooltipPlacement() {
        #expect(ScrubTooltipItem.lift == 23)
        // 控制条高 46，进度条那一格高 28、竖直居中：上沿 9
        let track = CGRect(x: 120, y: 9, width: 300, height: 28)
        #expect(ScrubTooltipItem.center(x: 150, trackWidth: 300, track: track) == CGPoint(x: 270, y: 0))
        #expect(ScrubTooltipItem.center(x: -20, trackWidth: 300, track: track).x == 120)
        #expect(ScrubTooltipItem.center(x: 999, trackWidth: 300, track: track).x == 420)
    }

    @Test("倍速菜单下沿比倍速按钮下沿高 34（设计稿 v1spMenu bottom:34px），菜单画在控制条玻璃外面那一层")
    func speedMenuLift() {
        #expect(VideoControlBar.speedMenuLift == 34)
    }

    /// 时间气泡、倍速菜单在玻璃外面按偏好值找位置；控制条用 ViewThatFits 在两排之间挑，
    /// 必须只有选中的那一排把位置往上传，否则窄的时候气泡、菜单会按没显示的那一排摆
    @Test("ViewThatFits 只把选中那一排的偏好值往上传")
    func viewThatFitsPassesChosenPreference() {
        for (width, expected) in [(CGFloat(400), "wide"), (150, "narrow")] {
            let box = PreferenceBox()
            let root = ViewThatFits(in: .horizontal) {
                Color.clear.frame(width: 300, height: 10).preference(key: ProbeKey.self, value: "wide")
                Color.clear.frame(width: 100, height: 10).preference(key: ProbeKey.self, value: "narrow")
            }
            .frame(width: width, height: 10)
            .onPreferenceChange(ProbeKey.self) { value in MainActor.assumeIsolated { box.values.append(value) } }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 40), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: root)
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            window.close()
            let values = box.values
            #expect(values.last == expected, "宽 \(width)：\(values)")
        }
    }
}

/// 提示条、信息面板跟着控制条的新位置走（VX-33；技术方案第二部分 3.2）
@Suite("底部提示条、信息面板的位置")
struct BottomToastPlacementTests {
    private let size = CGSize(width: 1200, height: 800)

    @Test("VX-33：视频上提示条在控制条上方 12：平时 206、T 收起 98、铺满 74、浮出缩略图栏时 206（控制条位置按 UI-89）")
    func videoToast() {
        let normal = StageLayout(size: size, mode: .normal, panelOpen: false)
        let fill = StageLayout(size: size, mode: .fill, panelOpen: false)
        func bar(_ mode: StageMode, _ shown: Bool) -> CGFloat { StageLayout.floatingBarBottom(mode: mode, stripShown: shown) }
        #expect(normal.bottomToastOffset(isVideo: true, stripVisible: true, barBottom: bar(.normal, true)) == 206)
        #expect(normal.bottomToastOffset(isVideo: true, stripVisible: false, barBottom: bar(.normal, false)) == 98)
        #expect(fill.bottomToastOffset(isVideo: true, stripVisible: true, barBottom: bar(.fill, false)) == 74)
        #expect(fill.bottomToastOffset(isVideo: true, stripVisible: true, barBottom: bar(.fill, true)) == 206)
    }

    @Test("照片上照 0.6：缩略图栏显示 148，收起或四周收起时 40")
    func photoToast() {
        let normal = StageLayout(size: size, mode: .normal, panelOpen: false)
        let fill = StageLayout(size: size, mode: .fill, panelOpen: false)
        #expect(normal.bottomToastOffset(isVideo: false, stripVisible: true, barBottom: 144) == 148)
        #expect(normal.bottomToastOffset(isVideo: false, stripVisible: false, barBottom: 36) == 40)
        #expect(fill.bottomToastOffset(isVideo: false, stripVisible: true, barBottom: 16) == 40)
    }

    @Test("信息面板停在控制条上沿再往上 12：平时 144 + 46、铺满 16 + 46；铺满且让开面板时不算控制条")
    func panelAboveBar() {
        let normal = StageLayout(size: size, mode: .normal, panelOpen: true)
        let top = normal.bottomChromeTop(isVideo: true, stripShown: true, barBottom: 144)
        #expect(StageLayout.panelBottomMargin(chromeTop: top) == CGFloat(202))
        let fillNarrow = StageLayout(size: CGSize(width: 640, height: 600), mode: .fill, panelOpen: true)
        #expect(!fillNarrow.avoidsPanel)
        #expect(StageLayout.panelBottomMargin(chromeTop: fillNarrow.bottomChromeTop(isVideo: true, stripShown: false, barBottom: 16)) == CGFloat(74))
        let fillWide = StageLayout(size: size, mode: .fill, panelOpen: true)
        #expect(StageLayout.panelBottomMargin(chromeTop: fillWide.bottomChromeTop(isVideo: true, stripShown: false, barBottom: 16)) == 16)
    }

}

private struct ProbeKey: PreferenceKey {
    static let defaultValue: String? = nil
    static func reduce(value: inout String?, nextValue: () -> String?) { value = value ?? nextValue() }
}

@MainActor
private final class PreferenceBox {
    var values: [String?] = []
}
