import AVFoundation
import Synchronization
import Testing
@testable import Yilan

// 离线渲染也在播放器队列执行，测试只拿到采样副本，不跨线程共享引擎和缓冲区。
private extension MoviePreviewAudio {
    var running: Bool { engine?.isRunning == true }

    func renderSamples() throws -> [Float] {
        #expect(!Thread.isMainThread)
        let current = self.engine
        let engine = try #require(current)
        try #require(engine.isInManualRenderingMode && engine.manualRenderingMode == .offline)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 2048))
        try #require(engine.renderOffline(2048, to: buffer) == .success)
        try #require(buffer.frameLength == 2048)
        let actual = try #require(buffer.floatChannelData)
        return Array(UnsafeBufferPointer(start: actual[0], count: 2048))
    }
}

@Suite("照片短片 · 真实 MP4 编码与回读", .serialized)
struct MovieExporterTests {
    private func plan(_ effect: ViewingEffect = .plain, score: PresentationScore? = nil,
                      interval: Int = 2, width: Int = 640, volume: Float = 0.8) throws -> MoviePlan {
        let photos = try ["IMG_2052.jpg", "aurora.jpg"].map {
            MoviePhoto(item: try MetaFixtures.item(MetaFixtures.sample.appendingPathComponent($0)), rotation: 0)
        }
        return MoviePlan(photos: photos, interval: interval, width: width, height: width * 9 / 16,
                         effect: effect, reduceMotion: false, caption: "", score: score, volume: volume)
    }

    // 保留样片时用 TEST_RUNNER_YILAN_MOVIE_SAMPLES 指向一个新目录，常规测试自行清理。
    private func output() throws -> (URL, Bool) {
        guard let path = ProcessInfo.processInfo.environment["YILAN_MOVIE_SAMPLES"], !path.isEmpty else {
            return (try CaptureFixtures.folder(), true)
        }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (folder, false)
    }

    @Test("VX2-01：4K 单张成片带年月、题注和手选配乐，逐帧解码两秒")
    func ultraHD() async throws {
        let (folder, temporary) = try output()
        defer { if temporary { try? FileManager.default.removeItem(at: folder) } }
        let url = folder.appendingPathComponent("paper-4k.mp4")
        let item = try MetaFixtures.item(MetaFixtures.sample.appendingPathComponent("IMG_2052.jpg"))
        let photo = MoviePhoto(item: item, date: PhotoDate(clock: 1_597_000_000, style: .month), rotation: 0)
        let movie = MoviePlan(photos: [photo], interval: 2, width: 3840, height: 2160, effect: .paper,
                              reduceMotion: true, caption: "Summer", score: .hall, volume: 1)
        try await MovieExporter.write(movie, to: url) { _ in }
        let asset = AVURLAsset(url: url)
        let videos = try await asset.loadTracks(withMediaType: .video)
        let track = try #require(videos.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        try #require(reader.startReading())
        var frame = 0
        while let sample = output.copyNextSampleBuffer() {
            let image = try #require(sample.imageBuffer)
            #expect(CVPixelBufferGetWidth(image) == 3840 && CVPixelBufferGetHeight(image) == 2160)
            #expect(sample.presentationTimeStamp == CMTime(value: Int64(frame), timescale: 30))
            frame += 1
        }
        #expect(reader.status == .completed && frame == 60)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        try verifyAudio(asset: asset, track: #require(audio.first), movie: movie)
    }

    @Test("VX2-05：五套效果与配声加一条静音，比较首帧、换片中、末帧与音轨")
    func readBack() async throws {
        let (folder, temporary) = try output()
        defer { if temporary { try? FileManager.default.removeItem(at: folder) } }
        for score in PresentationScore.allCases.map(Optional.some) + [nil] {
            let effect = ViewingEffect.allCases.first { PresentationScore(effect: $0) == score } ?? .plain
            let movie = try plan(effect, score: score, width: score == .hall ? 1920 : 1280)
            let url = folder.appendingPathComponent("\(score?.rawValue ?? "silent").mp4")
            let progress = Mutex<[Double]>([])
            try await MovieExporter.write(movie, to: url) { value in progress.withLock { $0.append(value) } }
            let values = progress.withLock { $0 }
            #expect(values.first == 0 && values.last == 1 && values == values.sorted())
            #expect(values.dropLast().allSatisfy { $0 < 0.995 })

            #expect(await MovieExporter.hasEffect(at: url) == (effect != .plain))
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            let duration = try await asset.load(.duration)
            #expect(abs(duration.seconds - movie.duration) < 0.001)
            let videos = try await asset.loadTracks(withMediaType: .video)
            let track = try #require(videos.first)
            let (size, fps, descriptions) = try await track.load(.naturalSize, .nominalFrameRate, .formatDescriptions)
            #expect(size == CGSize(width: movie.width, height: movie.height))
            #expect(abs(fps - Float(movie.fps)) < 0.01)
            #expect(descriptions.first?.mediaSubType.rawValue == kCMVideoCodecType_H264)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            let preview = MovieRenderer(plan: movie)
            for frame in [0, movie.interval * movie.fps + 5, movie.frameCount - 1] {
                let time = CMTime(value: Int64(frame), timescale: CMTimeScale(movie.fps))
                let (image, actual) = try await generator.image(at: time)
                #expect(actual == time)
                let decoded = try pixels(image)
                let expected = try pixels(preview.image(frame: frame))
                let error = zip(decoded, expected).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
                #expect(Double(error) / Double(decoded.count) < 3, "\(effect) 帧 \(frame) 和预览色差过大")
            }
            let audio = try await asset.loadTracks(withMediaType: .audio)
            #expect(audio.count == (score == nil ? 0 : 1))
            if let track = audio.first {
                let (range, formats) = try await track.load(.timeRange, .formatDescriptions)
                #expect(abs(range.duration.seconds - movie.duration) < 0.025)
                #expect(formats.first?.mediaSubType.rawValue == kAudioFormatMPEG4AAC)
                try verifyAudio(asset: asset, track: track, movie: movie)
            }
        }
    }

    // 固定 sRGB 后比较低分辨率采样，容许 H.264 的量化和色度抽样。
    private func pixels(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 64 * 36 * 4)
        try bytes.withUnsafeMutableBytes { ptr in
            let context = try #require(CGContext(data: ptr.baseAddress, width: 64, height: 36, bitsPerComponent: 8,
                                                 bytesPerRow: 256, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 36))
        }
        return bytes
    }

    private func verifyAudio(asset: AVAsset, track: AVAssetTrack, movie: MoviePlan) throws {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        try #require(reader.startReading())
        var samples = [Float]()
        while let sample = output.copyNextSampleBuffer() {
            try sample.withAudioBufferList { list, _ in
                let buffer = try #require(list.first)
                try #require(buffer.mNumberChannels == 2 && Int(buffer.mDataByteSize) >= sample.numSamples * 2 * MemoryLayout<Float>.size)
                let data = try #require(buffer.mData?.assumingMemoryBound(to: Float.self))
                samples.append(contentsOf: UnsafeBufferPointer(start: data, count: sample.numSamples * 2))
            }
        }
        #expect(reader.status == .completed)
        let audio = try #require(try MovieAudio(movie))
        #expect(abs(samples.count / 2 - audio.length) <= 1024)
        let count = min(samples.count / 2, audio.length)
        let expected = try audio.pcm(start: 0, count: count)
        let channels = try #require(expected.floatChannelData)
        var signal = 0.0, noise = 0.0
        for i in 0..<count {
            for channel in 0..<2 {
                let x = Double(channels[channel][i])
                let difference = x - Double(samples[2 * i + channel])
                signal += x * x
                noise += difference * difference
            }
        }
        #expect(signal > 0.1)
        #expect(noise < signal * 0.12, "AAC 音轨与预览时间轴不符")
    }

    @Test("VX2-08：任意片长都从头排到尾，积攒后必是高潮，一分钟以上有高潮并紧接收尾")
    func arrangement() {
        for seconds in 1...2400 {
            let cues = ScoreArrangement(frames: seconds * MovieAudio.rate).cues
            let bars = max(1, seconds / 3)
            let ends = cues.last.map { $0.bar + $0.part.bars }
            #expect(cues.last?.part == .ending && ends == bars, "\(seconds) 秒")
            for (a, b) in zip(cues, cues.dropFirst()) {
                #expect(a.bar + a.part.bars == b.bar)
                #expect(a.part != .build || b.part == .peak)
            }
            #expect((cues.first?.bar ?? 1) <= 0 && cues.filter { $0.part == .vamp }.count <= 3)
            if seconds >= 60 { #expect(cues.dropLast().last?.part == .peak, "\(seconds) 秒") }
        }
        #expect(ScoreArrangement(frames: 84 * MovieAudio.rate).cues.map(\.part) == [.intro, .theme, .build, .peak, .ending])
    }

    @Test("VX2：任意位置取样一致，换片声、首尾淡化和零音量")
    func mix() throws {
        let rate = MovieAudio.rate
        func slice(_ audio: MovieAudio, _ offset: Int, _ count: Int = 3000) throws -> [Float] {
            let pcm = try audio.pcm(start: offset, count: count)
            return Array(UnsafeBufferPointer(start: pcm.floatChannelData?[0], count: count))
        }
        // 两张各停 45 秒，正好是前奏、主题、积攒、高潮、收尾各一遍再加两小节伴奏。
        let music = try #require(try MovieAudio(plan(score: .camera, interval: 45)))
        #expect(music.length == 90 * rate)
        #expect(try slice(music, 0, 1) == [0])
        #expect(try slice(music, music.length - 1, 1) == [0])
        // 跨段落接点分块取和整块取必须相同。
        let seam = 18 * rate - 1500
        #expect(try slice(music, seam) == slice(music, seam, 1000) + slice(music, seam + 1000, 2000))
        // 总长相同时配乐编排相同，第一张停留期间一致，只有换片处多出过片声。
        let photo = try plan(score: .camera, interval: 30).photos[0]
        let once = MoviePlan(photos: [photo], interval: 60, width: 640, height: 360, effect: .plain, reduceMotion: false,
                             caption: "", score: .camera, volume: 0.8)
        let turning = try #require(try MovieAudio(plan(score: .camera, interval: 30)))
        let still = try #require(try MovieAudio(once, reusing: turning))
        #expect(try slice(turning, 10 * rate) == slice(still, 10 * rate))
        #expect(try slice(turning, 30 * rate, rate) != slice(still, 30 * rate, rate))
        #expect(try MovieAudio(plan(score: .hall, volume: 0)) == nil)
    }

    @Test("五套配乐的分段素材齐全，段落叠加不过载，高潮比前奏响，循环版首尾相接")
    func scoreMaterial() throws {
        for score in PresentationScore.allCases {
            let rate = MovieAudio.rate
            let parts = try #require(PresentationScore.resource(score.partsName))
            #expect(try AVAudioFile(forReading: parts).length >= Int64(ScoreArrangement.fileLength), "\(score)")
            let audio = try #require(try MovieAudio(plan(score: score, interval: 42)))
            func level(_ from: Int, _ to: Int) throws -> (rms: Float, peak: Float) {
                let count = (to - from) * rate
                let pcm = try audio.pcm(start: from * rate, count: count)
                let samples = UnsafeBufferPointer(start: try #require(pcm.floatChannelData?[0]), count: count)
                return ((samples.reduce(0) { $0 + $1 * $1 } / Float(count)).squareRoot(), samples.map(abs).max() ?? 0)
            }
            let intro = try level(1, 12), peak = try level(49, 70)
            #expect(intro.rms > 0.004 && peak.rms > intro.rms * 1.3 && peak.peak < 0.95, "\(score)")

            let url = try #require(PresentationScore.resource(score.rawValue))
            let file = try AVAudioFile(forReading: url)
            #expect(file.length == Int64(120 * rate) && file.processingFormat.sampleRate == Double(rate), "\(score)")
            let whole = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: whole)
            let data = try #require(whole.floatChannelData)
            for channel in 0..<2 {
                #expect(abs(data[channel][Int(whole.frameLength) - 1] - data[channel][0]) < 0.03, "循环接点 \(score) 声道 \(channel)")
            }
        }
    }

    private static func offlineEngine() throws -> AVAudioEngine {
        #expect(!Thread.isMainThread)
        let engine = AVAudioEngine()
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Double(MovieAudio.rate), channels: 2))
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 2048)
        return engine
    }

    @MainActor
    @Test("VX2-02：预览暂停、跳到换片中和切歌后，实际播放器输出与编码的混音相符")
    func audition() async throws {
        let player = MoviePreviewAudio(offlineEngine: Self.offlineEngine)
        for (score, time) in [(PresentationScore.camera, 0.25), (.camera, 2.125), (.paper, 2.25)] {
            let movie = try plan(score: score)
            try await player.play(movie, at: time)
            let actual = try await player.renderSamples()
            let audio = try #require(try MovieAudio(movie))
            let expected = try audio.pcm(start: Int(time * Double(MovieAudio.rate)), count: 2048)
            let samples = try #require(expected.floatChannelData)
            let error = (0..<2048).map { abs(actual[$0] - samples[0][$0]) }.max()
            #expect(try #require(error) < 0.0001)
            await player.pause()
            #expect(await player.running == false)
        }
        try await player.play(plan(), at: 0)
        #expect(await player.running == false)
        await player.stop()
    }

    @MainActor
    @Test("VX2-02：音频启动时可以取消，迟到的旧请求不会停掉新的预览，静音不启动设备")
    func cancelAudition() async throws {
        let starting = Mutex(false)
        let gate = DispatchSemaphore(value: 0)
        let player = MoviePreviewAudio {
            let first = starting.withLock { value in
                defer { value = true }
                return !value
            }
            if first { try #require(gate.wait(timeout: .now() + 5) == .success) }
            return try Self.offlineEngine()
        }
        try await player.play(plan(score: .camera, volume: 0), at: 0)
        let startedWhileMuted = starting.withLock { $0 }
        #expect(!startedWhileMuted)
        let movie = try plan(score: .camera)
        let pending = Task { try await player.play(movie, at: 0) }
        let preparing = await T5.waitFor { starting.withLock { $0 } }
        pending.cancel()
        gate.signal()
        try #require(preparing)
        await #expect(throws: CancellationError.self) { try await pending.value }
        #expect(await player.running == false)

        try await player.play(movie, at: 2.125)
        let stale = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await player.play(movie, at: 0)
        }
        await #expect(throws: CancellationError.self) { try await stale.value }
        #expect(await player.running)
        try await player.play(plan(), at: 0)
        #expect(await player.running == false)
        await player.stop()
    }

    @Test("VX3：中途取消后同名重试，无残留，原图不变")
    func cancellation() async throws {
        let folder = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("film.mp4")
        let movie = try plan(score: .single)
        let before = try movie.photos.map { try MetaFixtures.sha($0.item.url) }
        let task = Task {
            try await MovieExporter.write(movie, to: url) { value in
                if value > 0 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        try await MovieExporter.write(movie, to: url) { _ in }
        let after = try movie.photos.map { try MetaFixtures.sha($0.item.url) }
        #expect(before == after)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["film.mp4"])
    }

    @Test("VX3：已有目标或编码期间出现同名文件均不能覆盖")
    func noOverwrite() async throws {
        let folder = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("film.mp4")
        let sentinel = Data("已有文件".utf8)
        let movie = try plan()
        for race in [true, false] {
            do {
                try await MovieExporter.write(movie, to: url) { value in
                    if race, value == 0 { try? sentinel.write(to: url, options: .withoutOverwriting) }
                }
                Issue.record("重名文件未拦截")
            } catch let error as CocoaError {
                #expect(error.code == .fileWriteFileExists)
            }
            #expect(try Data(contentsOf: url) == sentinel)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["film.mp4"])
        }
    }

    @Test("VX3：存到 exFAT、FAT32 盘也能写成，不留临时文件，同名仍不覆盖", arguments: ["ExFAT", "MS-DOS FAT32"])
    func foreignVolume(format: String) async throws {
        let root = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        func hdiutil(_ args: [String]) throws -> (Int32, String) {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            process.arguments = args
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            try process.run()
            let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (process.terminationStatus, text)
        }
        let image = root.appendingPathComponent("movie.dmg"), mount = root.appendingPathComponent("mnt")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try #require(try hdiutil(["create", "-size", "64m", "-fs", format, "-volname", "YILANMOVIE", image.path]).0 == 0)
        let attached = try hdiutil(["attach", "-nobrowse", "-mountpoint", mount.path, image.path])
        try #require(attached.0 == 0)
        let device = attached.1.split(separator: "\n").first?.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init)
        defer { if let device { _ = try? hdiutil(["detach", device, "-force"]) } }

        let url = mount.appendingPathComponent("movie.mp4")
        let movie = try plan()
        try await MovieExporter.write(movie, to: url) { _ in }
        #expect(try await AVURLAsset(url: url).load(.isPlayable))
        let data = try Data(contentsOf: url)
        await #expect(throws: CocoaError.self) { try await MovieExporter.write(movie, to: url) { _ in } }
        #expect(try Data(contentsOf: url) == data)
        // 编码期间才出现的同名文件也不替换
        let late = mount.appendingPathComponent("late.mp4")
        let error = await #expect(throws: CocoaError.self) {
            try await MovieExporter.write(movie, to: late) { if $0 == 0 { try? Data("keep".utf8).write(to: late) } }
        }
        #expect(error?.code == .fileWriteFileExists)
        #expect(try Data(contentsOf: late) == Data("keep".utf8))
        let names = try FileManager.default.contentsOfDirectory(atPath: mount.path)
        #expect(!names.contains { $0.hasPrefix(".yilan-") })
    }
}
