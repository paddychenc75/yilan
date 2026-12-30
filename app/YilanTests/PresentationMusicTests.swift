import AVFoundation
import SwiftUI
import Testing
@testable import Yilan

@MainActor
@Suite("自己选音乐（VA6-32 至 36、VX2-09 至 11）", .serialized)
struct PresentationMusicTests {
    /// 现写一段正弦波。每个声道频率不同，左右放反或单声道只响一边都看得出来
    nonisolated static func tone(_ url: URL, seconds: Double, rate: Double = 48_000, channels: AVAudioChannelCount = 2) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
        let count = AVAudioFrameCount(seconds * rate)
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count))
        pcm.frameLength = count
        let data = try #require(pcm.floatChannelData)
        for channel in 0..<Int(channels) {
            for i in 0..<Int(count) { data[channel][i] = 0.5 * sin(Float(i) / Float(rate) * 2 * .pi * Float(200 * (channel + 1))) }
        }
        var settings = format.settings
        settings[AVFormatIDKey] = kAudioFormatLinearPCM
        settings[AVLinearPCMBitDepthKey] = 16
        settings[AVLinearPCMIsFloatKey] = false
        settings[AVLinearPCMIsNonInterleaved] = false
        try AVAudioFile(forWriting: url, settings: settings).write(from: pcm)
    }

    private func plan(_ music: URL?, seconds: Int = 10, volume: Float = 1, count: Int = 2) throws -> MoviePlan {
        let item = try MetaFixtures.item(MetaFixtures.sample.appendingPathComponent("IMG_2052.jpg"))
        return MoviePlan(photos: Array(repeating: MoviePhoto(item: item, month: "", rotation: 0), count: count), interval: seconds / count,
                         width: 320, height: 180, effect: .plain, reduceMotion: true, caption: "", showMonth: false,
                         score: .single, volume: volume, music: music)
    }

    private func samples(_ audio: MovieAudio, _ start: Int, _ count: Int, channel: Int = 0) throws -> [Float] {
        let pcm = try audio.pcm(start: start, count: count)
        return Array(UnsafeBufferPointer(start: try #require(pcm.floatChannelData)[channel], count: count))
    }

    /// 某一段里最接近的频率：数过零点
    private func pitch(_ values: [Float]) -> Double {
        var crossings = 0
        for i in 1..<values.count where values[i - 1] < 0 && values[i] >= 0 { crossings += 1 }
        return Double(crossings) / (Double(values.count) / 48_000)
    }

    @Test("比片子短就循环，长就截短，片长不变，开头淡入、结尾 1.5 秒淡出，换片处没有自带的换片声")
    func lengths() throws {
        let folder = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, seconds) in [("短.wav", 3.0), ("长.wav", 40.0)] {
            let url = folder.appendingPathComponent(name)
            try Self.tone(url, seconds: seconds)
            let audio = try #require(try MovieAudio(plan(url)))
            #expect(audio.length == 480_000)
            #expect(try samples(audio, 0, 1)[0] == 0)
            // 3 秒处是循环接点，5 秒处换片，两处都应和中间一样响、同一个音高
            for second in [1, 2, 5, 7] {
                let part = try samples(audio, second * 48_000 + 24_000, 48_000)
                #expect(abs(pitch(part) - 200) < 3, "\(name) 第 \(second) 秒")
                #expect(abs((part.map(abs).max() ?? 0) - 0.38) < 0.01, "\(name) 第 \(second) 秒")
            }
            let tail = try samples(audio, 480_000 - 36_000, 2_400).map(abs).max() ?? 0
            #expect(abs(tail - 0.19) < 0.02)
            #expect(abs(try samples(audio, 479_999, 1)[0]) < 0.0001)
        }
    }

    @Test("44.1 kHz 和单声道换算后音高不变、左右都响，分段处没有跳变，从中间读和从头读一样")
    func formats() throws {
        let folder = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, rate, channels) in [("mono.wav", 44_100.0, AVAudioChannelCount(1)), ("stereo.wav", 44_100.0, 2), ("low.wav", 22_050.0, 1)] {
            let url = folder.appendingPathComponent(name)
            try Self.tone(url, seconds: 21, rate: rate, channels: channels)
            let audio = try #require(try MovieAudio(plan(url, seconds: 20)))
            for channel in 0..<2 {
                let part = try samples(audio, 96_000, 96_000, channel: channel)
                #expect(abs(pitch(part) - (channel == 1 && channels == 2 ? 400 : 200)) < 3, "\(name) 声道 \(channel)")
            }
            // 解码按 8 秒一段，8 秒处前后差值不超过正弦波自己的斜率
            let seam = try samples(audio, 8 * 48_000 - 200, 400)
            let jump = zip(seam, seam.dropFirst()).map { abs($0 - $1) }.max() ?? 1
            #expect(jump < 0.38 * 2 * .pi * 200 / 48_000 * 1.2, "\(name) 接缝 \(jump)")
            let fresh = try #require(try MovieAudio(plan(url, seconds: 20)))
            #expect(try samples(fresh, 8 * 48_000 - 200, 400) == seam)
        }
    }

    @Test("成片里的声音和预览的混音一致，片长不变")
    func export() async throws {
        let folder = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("歌.wav"), movie = folder.appendingPathComponent("a.mp4")
        try Self.tone(url, seconds: 1.5, rate: 44_100, channels: 1)
        let before = try Data(contentsOf: url)
        let plan = try plan(url, seconds: 4)
        try await MovieExporter.write(plan, to: movie) { _ in }
        let asset = AVURLAsset(url: movie)
        #expect(abs(try await asset.load(.duration).seconds - 4) < 0.05)
        let track = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        try #require(reader.startReading())
        var left: [Float] = []
        while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
            var bytes = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            let size = bytes.count * 4
            _ = bytes.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: size, destination: $0.baseAddress!) }
            left += stride(from: 0, to: bytes.count, by: 2).map { bytes[$0] }
        }
        let mix = try #require(try MovieAudio(plan))
        let expected = try samples(mix, 48_000, 48_000)
        try #require(left.count >= 96_000)
        let error = zip(left[48_000..<96_000], expected).map { abs($0 - $1) }.max() ?? 1
        #expect(error < 0.05)
        #expect(try Data(contentsOf: url) == before)
    }

    @Test("损坏的文件、空文件、不是音频的文件都算读不了")
    func broken() async throws {
        let folder = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let bad = folder.appendingPathComponent("坏.mp3"), empty = folder.appendingPathComponent("空.m4a")
        try Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 37) }).write(to: bad)
        try Data().write(to: empty)
        let good = folder.appendingPathComponent("好.wav")
        try Self.tone(good, seconds: 1)
        #expect(await MusicFile.playable(bad) == false)
        #expect(await MusicFile.playable(empty) == false)
        #expect(await MusicFile.playable(folder.appendingPathComponent("没有.wav")) == false)
        #expect(await MusicFile.playable(good))
        #expect(throws: MusicFile.Unreadable.self) { try MovieAudio(plan(bad)) }
    }

    @Test("选一首、换一首、换回自带、重启后仍记得，读不了和取消都不改原来的选择")
    func choosing() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("海边的下午.wav"), second = folder.appendingPathComponent("第二首.wav")
        try Self.tone(first, seconds: 1)
        try Self.tone(second, seconds: 1)
        let bad = folder.appendingPathComponent("坏.mp3")
        try Data(repeating: 7, count: 4000).write(to: bad)
        let settings = T5.settings()
        let m = try T5.model(folder, settings: settings)
        let options = m.presentationOptions
        var menu: ScoreMenu { ScoreMenu(options: options, effect: .plain) }
        #expect(menu.rows.count == 7 && menu.selected == 0)
        #expect(menu.rows.last?.isAction == true && menu.pick(6) == .chooseFile)

        func choose(_ url: URL?) async {
            m.musicChooser = { url }
            m.choosePresentationMusic()
            #expect(await T5.waitFor { !m.choosingMusic })
        }
        await choose(nil)
        #expect(options.sound == .follow && options.music == nil && m.toast == nil)
        await choose(first)
        #expect(m.presentationMusic == first && m.presentationSoundTitle == "海边的下午.wav")
        #expect(menu.rows.count == 8 && menu.selected == 6 && menu.pick(7) == .chooseFile)
        #expect(menu.rows[6].separated && menu.rows[6].pinned && !menu.rows[7].separated)
        await choose(bad)
        #expect(m.presentationMusic == first && m.toast?.action == .chooseMusic)
        await choose(second)
        #expect(m.presentationMusic == second)
        // 特效换了不影响
        m.viewingEffect = .camera
        #expect(m.presentationMusic == second)

        let restarted = try T5.model(folder, settings: settings)
        #expect(restarted.presentationMusic?.path == second.path)
        m.choosePresentationSound(.score(.hall))
        #expect(options.music == second && m.presentationMusic == nil && menu.selected == 2)
        let again = try T5.model(folder, settings: settings)
        #expect(again.presentationOptions.score == .hall && again.presentationOptions.music?.path == second.path)
    }

    @Test("文件不见了换回跟随特效，只提示一次，那一行点不了；文件回来后能点，不自动换回")
    func missing() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("歌.wav"), away = folder.appendingPathComponent("移走.wav")
        try Self.tone(url, seconds: 1)
        let m = try T5.model(folder)
        let options = m.presentationOptions
        options.use(url)
        try FileManager.default.moveItem(at: url, to: away)
        m.refreshPresentationMusic()
        #expect(await T5.waitFor { options.musicMissing })
        #expect(options.sound == .follow && options.music == url)
        let serial = try #require(m.toast?.serial)
        let row = ScoreMenu(options: options, effect: .plain).rows[6]
        #expect(!row.enabled && ScoreMenu(options: options, effect: .plain).pick(6) == nil)
        m.presentationMusicFailed(url, missing: true)
        #expect(m.toast?.serial == serial)
        try FileManager.default.moveItem(at: away, to: url)
        m.refreshPresentationMusic()
        #expect(await T5.waitFor { !options.musicMissing })
        #expect(options.sound == .follow && ScoreMenu(options: options, effect: .plain).pick(6) == .sound(.music))
    }

    @Test("导出短片和放映共用选择；文件不见了照常导出，用自带配乐，途中才发现的写在结果里")
    func movie() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("歌.wav")
        try Self.tone(url, seconds: 1)
        let m = try T5.model(folder)
        m.setSlideshowInterval(2)
        m.setViewMode(.grid, remember: false)
        m.presentationOptions.use(url)
        m.openMovie()
        let session = try #require(m.movieRequest)
        defer { m.closeMovie(session) }
        session.muted = false
        #expect(session.plan().music == url && session.soundTitle == "歌.wav")
        session.muted = true
        #expect(session.plan().music == nil)
        session.muted = false
        m.choosePresentationSound(.score(.paper))
        #expect(session.plan().music == nil && session.plan().score == .paper)
        m.choosePresentationSound(.music)
        #expect(session.plan().music == url)
        try FileManager.default.removeItem(at: url)
        session.write(to: folder.appendingPathComponent("a.mp4"))
        #expect(await T5.waitFor { if case .saved = session.phase { true } else { false } })
        #expect(m.presentationOptions.sound == .follow && session.toast != nil && m.toast == nil)

        // 看起来还在、读的时候才坏：成片整段换成自带的，结果里写一句
        try Data(repeating: 7, count: 4000).write(to: url)
        m.closeMovie(session)
        m.presentationOptions.use(url)
        m.openMovie()
        let next = try #require(m.movieRequest)
        defer { m.closeMovie(next) }
        next.muted = false
        next.write(to: folder.appendingPathComponent("b.mp4"))
        #expect(await T5.waitFor { if case .saved = next.phase { true } else { false } })
        #expect(next.substitution?.contains("歌.wav") == true && m.presentationOptions.sound == .follow)
    }

    @Test("长文件名省略中间，留住格式")
    func names() {
        let url = URL(fileURLWithPath: "/tmp/2026-10-03_克里特岛_现场录音_第二次混音_最终版本_再改一次.m4a")
        let short = MusicFile.shortName(url)
        #expect(short.count == 30 && short.hasPrefix("2026-10-03") && short.hasSuffix(".m4a") && short.contains("…"))
        #expect(MusicFile.shortName(URL(fileURLWithPath: "/tmp/短.mp3")) == "短.mp3")
    }
}
