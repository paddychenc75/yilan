import AVFoundation
import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 A9：逐帧（VT2，技术方案第二部分 3.8、第 7 节、附录实验 4）

/// 测试里现造的短视频：帧率固定、时间刻度精确，所以「第几帧」= 时间 × 帧率，能逐帧核对
enum FrameVideo {
    struct Spec: Sendable {
        var codec: AVVideoCodecType
        var fileType: AVFileType
        var ext: String
        /// 一帧的时长（value / timescale 秒）
        var frameValue: Int64
        var timescale: Int32
        var frames: Int
        /// 变帧率样片指定各帧间距，未指定时仍用统一帧长。
        var durations: [Int64]? = nil
    }

    static let h264 = Spec(codec: .h264, fileType: .mov, ext: "mov", frameValue: 1, timescale: 30, frames: 45)
    static let hevc = Spec(codec: .hevc, fileType: .mov, ext: "mov", frameValue: 1, timescale: 30, frames: 45)
    /// 29.97 帧的 MP4（实验 4 里第一步多走一帧的那一种）
    static let ntsc = Spec(codec: .h264, fileType: .mp4, ext: "mp4", frameValue: 1001, timescale: 30000, frames: 45)

    /// 写一段视频：每一帧的灰度不同（帧号越大越亮），尺寸 160 × 96
    static func make(_ spec: Spec, in dir: URL) async throws -> URL {
        let url = dir.appendingPathComponent("frames-\(spec.codec.rawValue)-\(spec.timescale).\(spec.ext)")
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: spec.fileType)
        let width = 160, height = 96
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: spec.codec, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        var pts: Int64 = 0
        for i in 0..<spec.frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!
            let row = CVPixelBufferGetBytesPerRow(buffer)
            let level = UInt8(min(255, 20 + i * 5))
            memset(base, Int32(level), row * height)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            let time = CMTime(value: pts, timescale: spec.timescale)
            pts += spec.durations?[i] ?? spec.frameValue
            guard adaptor.append(buffer, withPresentationTime: time) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: pts, timescale: spec.timescale))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        return url
    }
}

@Suite("逐帧：播放器（A9）", .serialized)
@MainActor
struct FrameStepTests {
    private func player(_ spec: FrameVideo.Spec) async throws -> (VideoPlayerController, URL) {
        let dir = try CaptureFixtures.folder()
        let url = try await FrameVideo.make(spec, in: dir)
        let video = VideoPlayerController(loopAtEnd: { true }, autoplay: { false })
        video.prepare(try MetaFixtures.item(url))
        for _ in 0..<200 where !video.isReady { try await Task.sleep(for: .milliseconds(20)) }
        try #require(video.isReady)
        return (video, dir)
    }

    /// 现在停在第几帧（必须在帧的开头附近）。MP4 的时间刻度会把 29.97 帧的时间取整，各帧不完全均匀（实验 4 发现三），
    /// 所以容差是 0.1 帧：走错一帧差的是 1
    private func frameIndex(_ video: VideoPlayerController, _ spec: FrameVideo.Spec) -> Double {
        let t = video.player.currentItem!.currentTime()
        return t.seconds * Double(spec.timescale) / Double(spec.frameValue)
    }

    private func step(_ video: VideoPlayerController, _ d: Int) async {
        video.stepFrame(d)
        await video.waitForFrameSteps()
    }

    private func seekAndSettle(_ video: VideoPlayerController, _ seconds: Double) async {
        video.seek(to: seconds, precise: true)
        _ = await video.player.seek(to: CMTime(seconds: seconds, preferredTimescale: 60_000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    @Test("VT-16、VT-20：前进 10 帧再后退 10 帧回到原处；每一步正好一帧", arguments: ["h264", "hevc", "ntsc"])
    func tenForwardTenBack(_ name: String) async throws {
        let spec = name == "h264" ? FrameVideo.h264 : name == "hevc" ? FrameVideo.hevc : FrameVideo.ntsc
        let (video, dir) = try await player(spec)
        defer { video.stop(); try? FileManager.default.removeItem(at: dir) }
        await seekAndSettle(video, Double(5 * spec.frameValue) / Double(spec.timescale))
        let start = frameIndex(video, spec)
        #expect(abs(start - 5) < 0.1)
        for i in 1...10 {
            await step(video, 1)
            #expect(abs(frameIndex(video, spec) - (5 + Double(i))) < 0.1, "前进第 \(i) 步停在 \(frameIndex(video, spec))")
        }
        for i in 1...10 {
            await step(video, -1)
            #expect(abs(frameIndex(video, spec) - (15 - Double(i))) < 0.1, "后退第 \(i) 步停在 \(frameIndex(video, spec))")
        }
        #expect(!video.isPlaying)
        #expect(video.readout == .frame(Formatting.frameClock(video.currentTime)))
    }

    @Test("发现一：停在一帧的 0.5、0.9 处先对齐，前进正好 +1、后退正好 −1", arguments: [0.5, 0.9])
    func alignsBeforeFirstStep(_ fraction: Double) async throws {
        let spec = FrameVideo.h264
        let (video, dir) = try await player(spec)
        defer { video.stop(); try? FileManager.default.removeItem(at: dir) }
        await seekAndSettle(video, (10 + fraction) / 30)
        await step(video, 1)
        #expect(abs(frameIndex(video, spec) - 11) < 0.1, "前进停在 \(frameIndex(video, spec))")
        await seekAndSettle(video, (10 + fraction) / 30)
        await step(video, -1)
        #expect(abs(frameIndex(video, spec) - 9) < 0.1, "后退停在 \(frameIndex(video, spec))")
    }

    @Test("VT-21、VT-22：最后一帧前进不动、时间不等于时长；第一帧后退不动；播完停在末尾后退落在倒数第二帧")
    func endsAndStarts() async throws {
        let spec = FrameVideo.h264
        let (video, dir) = try await player(spec)
        defer { video.stop(); try? FileManager.default.removeItem(at: dir) }
        await seekAndSettle(video, 44.0 / 30)
        await step(video, 1)
        #expect(abs(frameIndex(video, spec) - 44) < 0.1)
        #expect(video.player.currentItem!.currentTime().seconds < video.duration)
        await seekAndSettle(video, 0)
        await step(video, -1)
        #expect(abs(frameIndex(video, spec)) < 0.1)
        // 播完停在末尾
        await seekAndSettle(video, video.duration)
        await step(video, -1)
        #expect(abs(frameIndex(video, spec) - 43) < 0.1, "播完后退停在 \(frameIndex(video, spec))")
    }

    @Test("VT-18：连发 30 次只记最新的一次，不跳帧；VT-19：播放中按先暂停")
    func burstAndPause() async throws {
        let spec = FrameVideo.h264
        let (video, dir) = try await player(spec)
        defer { video.stop(); try? FileManager.default.removeItem(at: dir) }
        await seekAndSettle(video, 3.0 / 30)
        for _ in 0..<30 { video.stepFrame(1) }
        await video.waitForFrameSteps()
        #expect(abs(frameIndex(video, spec) - 5) < 0.1, "连发后停在 \(frameIndex(video, spec))")   // 走一步，再走欠的一步
        // 一边走一边按：每一步仍落在帧的开头
        for _ in 0..<20 {
            video.stepFrame(1)
            try await Task.sleep(for: .milliseconds(3))
        }
        await video.waitForFrameSteps()
        let index = frameIndex(video, spec)
        #expect(abs(index - index.rounded()) < 0.1 && index > 5)
        // 播放中：先暂停再走
        video.play()
        try await Task.sleep(for: .milliseconds(200))
        await step(video, 1)
        #expect(!video.isPlaying)
        let after = frameIndex(video, spec)
        #expect(abs(after - after.rounded()) < 0.1)
    }

    @Test("VT-24：逐帧不改倍速；没准备好时不动（VT-27）")
    func speedAndNotReady() async throws {
        let video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        video.stepFrame(1)
        #expect(!video.frameStepping)
        let (ready, dir) = try await player(FrameVideo.h264)
        defer { ready.stop(); try? FileManager.default.removeItem(at: dir) }
        ready.setSpeed(1.5)
        await step(ready, 1)
        #expect(ready.speed == 1.5 && ready.player.defaultRate == 1.5)
        ready.setSpeed(1)
    }

    @Test("FR6-04：选帧从原暂停时间开始，首尾不越界")
    func startFromPause() async throws {
        let (video, dir) = try await player(FrameVideo.ntsc)
        defer { video.stop(); try? FileManager.default.removeItem(at: dir) }
        let t = CMTime(value: 1001, timescale: 30000)
        video.seekToFrame(t)
        #expect(video.currentTime == t.seconds)
        try #require(await T5.waitFor { abs(video.player.currentTime().seconds - t.seconds) < 0.00001 })
        video.seekToFrame(.invalid)
        #expect(video.currentTime == 0)
        video.seekToFrame(CMTime(seconds: 3600, preferredTimescale: 1))
        #expect(abs(video.currentTime - video.duration) < 0.000001)
    }

    @Test("FR6-05：变帧率按实际呈现顺序逐帧前后移动，取帧与播放器一致")
    func variableTiming() async throws {
        let durations: [Int64] = [40, 100, 20, 80, 40, 120, 60, 20, 100, 40]
        let spec = FrameVideo.Spec(codec: .h264, fileType: .mov, ext: "mov", frameValue: 40,
                                   timescale: 1000, frames: durations.count, durations: durations)
        let (video, dir) = try await player(spec)
        defer { video.stop(); try? FileManager.default.removeItem(at: dir) }
        let url = try #require(video.item?.url)
        await seekAndSettle(video, 0.115)
        var i = 1
        for direction in [1, 1, 1, 1, 1, 1, 1, 1, 1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1] {
            i = min(durations.count-1, max(0, i + direction))
            await step(video, direction)
            let expected = Double(durations.prefix(i).reduce(0,+)) / 1000
            let still = try await FrameGrabber.grab(url, at: video.player.currentTime())
            #expect(abs(video.currentTime - expected) < 0.002, "第 \(i) 帧")
            #expect(abs(still.seconds - expected) < 0.002)
        }
    }

    @Test("FR6-04：按逐帧后立即拖动、播放时，旧的逐帧请求不应覆盖新操作")
    func interruptStep() async throws {
        let (video, dir) = try await player(FrameVideo.h264)
        defer { video.stop(); try? FileManager.default.removeItem(at: dir) }
        await seekAndSettle(video, 0.2)
        video.stepFrame(-1)
        video.stepFrame(1)
        video.beginScrub()
        video.endScrub(atFraction: 0.6)
        #expect(!video.frameStepping && video.framePending == nil)
        await video.waitForFrameSteps()
        #expect(video.readout == nil)
        #expect(abs(video.currentTime - 0.9) < 0.002)
        video.stepFrame(1)
        video.play()
        await video.waitForFrameSteps()
        #expect(video.isPlaying)
        #expect(video.readout == nil)
    }

    @Test("VT-23：百分之一秒向下取；超过 1 小时带小时")
    func frameClock() {
        #expect(Formatting.frameClock(14.28) == Formatting.clock(14) + ".28")
        #expect(Formatting.frameClock(14.289) == Formatting.clock(14) + ".28")
        #expect(Formatting.frameClock(0) == Formatting.clock(0) + ".00")
        #expect(Formatting.frameClock(3734.05) == Formatting.clock(3734) + ".05")
        #expect(Formatting.frameClock(3734.05).hasPrefix("1:02:14"))
    }
}

@Suite("逐帧：按键（A9）", .serialized)
@MainActor
struct FrameStepKeyTests {
    /// 一次按键在默认数据、给定布局下查到的逐帧方向（v0.8 起按动作认，0.7 的“键位或打出的字符”由查找表的同义键给）
    private func step(_ id: String, _ code: UInt16, _ mods: KeyChord.Mods = []) throws -> Int? {
        let layout = try #require(KeyLayout.load(id: "com.apple.keylayout.\(id)"))
        switch Keymap.standard.resolved(in: layout)[KeyChord(.code(code), mods)]?.action {
        case .videoFrameForward?: return 1
        case .videoFrameBack?: return -1
        default: return nil
        }
    }

    /// 合成按键交给视频那一层
    private func videoKey(_ m: BrowserModel, _ code: UInt16, _ chars: String, isRepeat: Bool) throws -> Bool {
        let event = try T5.key(code, chars)
        return m.handleVideoKey(KeyChord(event, layout: m.keymapStore.layout), match: m.shortcutMatch(event), isRepeat: isRepeat)
    }

    @Test("VT-17、VT-25：键位或打出的字符（拼音下按 ASCII 布局认、法文 ⇧ 打出的「.」）；带 ⌘、⌥、⌃ 不算")
    func keyRecognition() throws {
        #expect(try step("ABC", 47) == 1)
        #expect(try step("ABC", 43) == -1)
        #expect(try step("ABC", 41, .shift) == nil)
        let french = try #require(KeyLayout.load(id: "com.apple.keylayout.French"))
        let dot = try #require(french.locate("."))
        let comma = try #require(french.locate(","))
        #expect(!dot.mods.isEmpty && dot.code != 47)        // 法文：「.」要按 ⇧，不在 47 号键
        #expect(try step("French", dot.code, dot.mods) == 1)
        #expect(try step("French", comma.code, comma.mods) == -1)
        #expect(try step("ABC", 43, .command) == nil)       // ⌘, 是设置
        #expect(try step("ABC", 47, .option) == nil)
        #expect(try step("ABC", 47, .control) == nil)
        #expect(try step("ABC", 37) == nil)
    }

    @Test("VT-26：照片上按没有反应；视频上按吃掉并叫出控制条，进度圆点上方出时间")
    func onlyOnVideo() async throws {
        let dir = try MetaFixtures.copy(["river.mp4", "aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try T5.model(dir)
        defer { m.video.stop() }
        let photo = try #require(m.items.firstIndex { $0.kind == .image })
        m.select(photo)
        #expect(try !videoKey(m, 47, ".", isRepeat: false))
        let video = try #require(m.items.firstIndex { $0.kind == .video })
        m.select(video)
        #expect(await T5.waitFor { m.video.isReady })
        #expect(try videoKey(m, 47, ".", isRepeat: true))
        await m.video.waitForFrameSteps()
        #expect(m.floatingBarVisible)
        guard case .frame = m.video.readout else { Issue.record("没有百分之一秒的时间"); return }
    }
}
