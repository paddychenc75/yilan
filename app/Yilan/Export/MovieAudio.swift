import AVFoundation

/// 短片配乐按片长编排：前奏、主题、间奏、积攒、高潮、收尾。每格 3 秒。
/// 从片尾往前排，最后一个和弦总在结束前 3 到 6 秒落下，长片反复主体，短片只留收尾。
/// 每段在素材文件里都带起音前的留白和完整余音，相邻两段叠加播放，接点不剪断乐器。
struct ScoreArrangement: Equatable {
    enum Part: Int, CaseIterable {
        case vamp, intro, theme, interlude, build, peak, ending

        var bars: Int {
            switch self {
            case .vamp: 1
            case .intro, .build, .ending: 4
            case .theme, .interlude, .peak: 8
            }
        }
    }

    struct Cue: Equatable {
        let part: Part
        /// 从第几小节开始。很短的片子从收尾的中间进来，这时是负数。
        let bar: Int
    }

    static let bar = 3 * MovieAudio.rate
    static let lead = MovieAudio.rate * 3 / 10
    static let tail = MovieAudio.rate * 9 / 2
    static func length(_ part: Part) -> Int { lead + part.bars * bar + tail }
    static func offset(_ part: Part) -> Int { Part.allCases.prefix(part.rawValue).reduce(0) { $0 + length($1) } }
    static var fileLength: Int { Part.allCases.reduce(0) { $0 + length($1) } }

    let cues: [Cue]

    init(frames: Int) {
        let bars = max(1, frames / Self.bar)
        guard bars >= Part.ending.bars else {
            cues = [Cue(part: .ending, bar: bars - Part.ending.bars)]
            return
        }
        let rest = bars - Part.ending.bars
        // 不足四小节的零头在开头多弹几遍伴奏，旋律再进来。
        var parts = [Part](repeating: .vamp, count: rest % 4) + Self.body(rest / 4 * 4)
        parts.append(.ending)
        var start = 0
        cues = parts.map { part in
            defer { start += part.bars }
            return Cue(part: part, bar: start)
        }
    }

    /// 一分钟以上都有高潮，而且最后一次紧挨着收尾。
    private static func body(_ bars: Int) -> [Part] {
        switch bars {
        case 0: return []
        case 4: return [.intro]
        case 8: return [.theme]
        case 12: return [.intro, .theme]
        case 16: return [.intro, .build, .peak]
        case 20: return [.theme, .build, .peak]
        default: break
        }
        let extra = bars - 24
        let cycle: [Part] = [.theme, .build, .peak, .interlude]
        let fill: [Part] = switch extra % 28 {
        case 4: [.intro]
        case 8: [.interlude]
        case 12: [.interlude, .intro]
        case 16: [.interlude, .theme]
        case 20: [.interlude, .theme, .intro]
        case 24: [.interlude, .theme, .interlude]
        default: []
        }
        return [.intro] + (0..<(extra / 28)).flatMap { _ in cycle } + [.theme] + fill + [.build, .peak]
    }
}

/// 预览和编码共用 48 kHz 时间轴。只解码一遍内置曲目和动作音，输出缓冲区按需分配。
struct MovieAudio {
    static let rate = 48_000
    private let score: PresentationScore
    /// 自带配乐的分段素材；用自己的音乐时没有
    private let track: AVAudioPCMBuffer?
    private let music: MusicTrack?
    private let cues: [AVAudioPCMBuffer]
    private let segments: [(source: Int, start: Int, length: Int)]
    private let interval: Int
    let length: Int
    private let volume: Float

    init?(_ plan: MoviePlan, reusing cached: MovieAudio? = nil) throws {
        guard let score = plan.score, plan.volume > 0 else { return nil }
        self.score = score
        if let url = plan.music {
            // 只有音乐，不放换片声（VA6-34）
            music = cached?.music?.url == url ? cached?.music : try MusicTrack(url)
            track = nil
            cues = []
        } else if let cached, cached.score == score, cached.track != nil {
            music = nil
            track = cached.track
            cues = cached.cues
        } else {
            music = nil
            track = try Self.load(score.partsName)
            cues = try score.cues.map(Self.load)
        }
        interval = plan.interval * Self.rate
        let frames = Int(plan.duration * Double(Self.rate))
        length = frames
        volume = min(plan.volume, 1)
        guard let track else { segments = []; return }
        guard Int(track.frameLength) >= ScoreArrangement.fileLength else { throw CocoaError(.fileReadCorruptFile) }
        segments = ScoreArrangement(frames: frames).cues.map {
            (ScoreArrangement.offset($0.part), $0.bar * ScoreArrangement.bar - ScoreArrangement.lead, ScoreArrangement.length($0.part))
        }
    }

    private static func load(_ name: String) throws -> AVAudioPCMBuffer {
        guard let url = PresentationScore.resource(name) else { throw CocoaError(.fileNoSuchFile) }
        let file = try AVAudioFile(forReading: url)
        guard file.processingFormat.sampleRate == Double(rate), file.processingFormat.channelCount == 2,
              let count = AVAudioFrameCount(exactly: file.length), count > 0,
              let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count)
        else { throw CocoaError(.fileReadCorruptFile) }
        try file.read(into: pcm)
        guard pcm.frameLength > 0, pcm.floatChannelData != nil else { throw CocoaError(.fileReadCorruptFile) }
        return pcm
    }

    /// 以绝对采样点定位，暂停后续播、拖动到转场中间和离线写入的混音相同。
    func pcm(start: Int, count: Int) throws -> AVAudioPCMBuffer {
        guard interval > 0, start >= 0, count > 0, count <= length - start, let capacity = AVAudioFrameCount(exactly: count),
              let format = AVAudioFormat(standardFormatWithSampleRate: Double(Self.rate), channels: 2),
              let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity),
              let out = result.floatChannelData
        else { throw CocoaError(.fileReadCorruptFile) }
        result.frameLength = capacity
        let turns = cues.compactMap { cue in cue.floatChannelData.map { ($0, Int(cue.frameLength)) } }
        let fadeIn = Float(Self.rate) * 0.2
        let fadeOut = Float(Self.rate) * 1.5
        for channel in 0..<2 { out[channel].update(repeating: 0, count: count) }
        try music?.add(into: out, start: start, count: count, gain: 0.76)
        if let data = track?.floatChannelData { for part in segments {
            let from = max(start, part.start), to = min(start + count, part.start + part.length)
            guard from < to else { continue }
            for t in from..<to {
                out[0][t - start] += data[0][part.source + t - part.start] * 0.76
                out[1][t - start] += data[1][part.source + t - part.start] * 0.76
            }
        } }
        for i in 0..<count {
            let t = start + i
            let offset = t % interval
            var left = out[0][i]
            var right = out[1][i]
            if t >= interval {
                for (cue, size) in turns where offset < size {
                    left += cue[0][offset] * 0.84
                    right += cue[1][offset] * 0.84
                }
            }
            let fade = min(1, Float(t) / fadeIn, Float(length - t - 1) / fadeOut) * volume
            out[0][i] = max(-1, min(1, left * fade))
            out[1][i] = max(-1, min(1, right * fade))
        }
        return result
    }

    func sample(start: Int, count: Int) throws -> CMSampleBuffer {
        let buffer = try pcm(start: start, count: count)
        let scale = CMTimeScale(Self.rate)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: scale),
                                        presentationTimeStamp: CMTime(value: Int64(start), timescale: scale),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
                                          refcon: nil, formatDescription: buffer.format.formatDescription, sampleCount: count,
                                          sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0,
                                          sampleSizeArray: nil, sampleBufferOut: &sample)
        guard status == noErr, let sample else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        try sample.setDataBuffer(fromAudioBufferList: buffer.audioBufferList)
        let ready = CMSampleBufferSetDataReady(sample)
        guard ready == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(ready)) }
        return sample
    }
}

/// 设备启动、解码、预混和补帧都在专用串行队列上。引擎只在第一次有声预览时创建。
actor MoviePreviewAudio {
    private let queue = DispatchSerialQueue(label: "com.yilan.movie.preview.audio", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let offlineEngine: (@Sendable () throws -> AVAudioEngine)?
    private(set) var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var mix: MovieAudio?
    private var cursor = 0
    private var generation = 0

    init(offlineEngine: (@Sendable () throws -> AVAudioEngine)? = nil) {
        self.offlineEngine = offlineEngine
    }

    private func prepare() throws {
        guard engine == nil else { return }
        // 一个输出设备都没有时连接引擎会直接抛系统异常，先问一下
        guard offlineEngine != nil || AudioDevice.hasOutput else { throw AudioDevice.NoOutput() }
        let engine = try offlineEngine?() ?? AVAudioEngine()
        // 测试工厂只能提供手动离线引擎，不接受会连接到扬声器的配置。
        if offlineEngine != nil {
            guard engine.isInManualRenderingMode, engine.manualRenderingMode == .offline else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
        }
        let player = AVAudioPlayerNode()
        engine.attach(player)
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(MovieAudio.rate), channels: 2)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        self.engine = engine
        self.player = player
    }

    func play(_ plan: MoviePlan, at seconds: Double) throws {
        // 被拖动取消、晚于新请求才到达队列的旧任务不能停掉当前播放器。
        try Task.checkCancellation()
        pause()
        guard !TestHostAudio.silent || offlineEngine != nil,
              seconds.isFinite, seconds < plan.duration, let audio = try MovieAudio(plan, reusing: mix) else { return }
        mix = audio
        cursor = Int(max(0, seconds) * Double(MovieAudio.rate))
        try Task.checkCancellation()
        do {
            try prepare()
            try Task.checkCancellation()
            guard let engine, let player else { return }
            try engine.start()
            try Task.checkCancellation()
            try schedule()
            try schedule()
            try Task.checkCancellation()
            // 系统启动期间可能已经暂停或换曲。确认仍是本轮后才放出声音。
            if offlineEngine == nil { player.volume = 0 }
            player.play()
            try Task.checkCancellation()
            if offlineEngine == nil { player.volume = 1 }
        } catch {
            stop()
            throw error
        }
    }

    private func schedule() throws {
        guard let mix, let player, cursor < mix.length else { return }
        let count = min(MovieAudio.rate / 4, mix.length - cursor)
        let block = try mix.pcm(start: cursor, count: count)
        cursor += count
        player.scheduleBuffer(block, completionCallbackType: .dataRendered) { @Sendable [weak self, generation] _ in
            Task { await self?.refill(generation) }
        }
    }

    private func refill(_ expected: Int) {
        guard generation == expected else { return }
        do { try schedule() } catch { stop() }
    }

    func pause() {
        generation &+= 1
        player?.stop()
        engine?.stop()
    }

    func stop() {
        pause()
        mix = nil
        player = nil
        engine = nil
    }
}
