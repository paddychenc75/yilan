import AVFoundation

/// 用户的音乐按 48 kHz 双声道随机读取。整首歌可能有一小时，只按用到的段解码，前后各多解一秒，接缝处采样率换算才连续。
final class MusicTrack {
    private static let seconds = 8
    private static var blockLength: Int { seconds * MovieAudio.rate }

    let url: URL
    /// 整首在 48 kHz 下有多少帧，循环按它取余
    let length: Int
    private let file: AVAudioFile
    private let rate: Int
    private let output: AVAudioFormat
    private var blocks: [(index: Int, pcm: AVAudioPCMBuffer)] = []

    init(_ url: URL) throws {
        self.url = url
        do {
            let file = try AVAudioFile(forReading: url)
            let source = file.processingFormat
            guard file.length > 0, source.sampleRate >= 1000, source.sampleRate == source.sampleRate.rounded(), source.channelCount > 0,
                  let output = AVAudioFormat(standardFormatWithSampleRate: Double(MovieAudio.rate), channels: 2)
            else { throw MusicFile.Unreadable(url: url) }
            self.file = file
            self.output = output
            rate = Int(source.sampleRate)
            length = Int(file.length) * MovieAudio.rate / rate
            guard length > 0 else { throw MusicFile.Unreadable(url: url) }
        } catch { throw MusicFile.Unreadable(url: url) }
    }

    /// 选文件时用：开头真的解得出来才算能用
    func probe() throws { _ = try block(0) }

    /// 从 `start` 起混进 `count` 帧，到结尾就从头接着放
    func add(into out: UnsafePointer<UnsafeMutablePointer<Float>>, start: Int, count: Int, gain: Float) throws {
        var done = 0
        while done < count {
            let at = (start + done) % length
            let index = at / Self.blockLength, offset = at % Self.blockLength
            let pcm = try block(index)
            let run = min(count - done, Int(pcm.frameLength) - offset)
            guard run > 0, let data = pcm.floatChannelData else { throw MusicFile.Unreadable(url: url) }
            for channel in 0..<2 {
                for i in 0..<run { out[channel][done + i] += data[channel][offset + i] * gain }
            }
            done += run
        }
    }

    private func block(_ index: Int) throws -> AVAudioPCMBuffer {
        if let hit = blocks.first(where: { $0.index == index }) { return hit.pcm }
        let pcm = try decode(index)
        // 循环的接点会来回用首尾两段，多留一段
        blocks = blocks.suffix(2) + [(index, pcm)]
        return pcm
    }

    private func decode(_ index: Int) throws -> AVAudioPCMBuffer {
        do {
            let begin = index * Self.seconds * rate
            let from = max(0, begin - rate)
            let to = min(Int(file.length), begin + (Self.seconds + 1) * rate)
            guard to > from, let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(to - from)),
                  let piece = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 65_536)
            else { throw MusicFile.Unreadable(url: url) }
            file.framePosition = AVAudioFramePosition(from)
            // 一次读不满是常事，读到要的长度或文件结尾为止
            while Int(input.frameLength) < to - from {
                let want = min(65_536, to - from - Int(input.frameLength))
                try file.read(into: piece, frameCount: AVAudioFrameCount(want))
                guard piece.frameLength > 0, let source = piece.floatChannelData, let target = input.floatChannelData else { break }
                for channel in 0..<Int(input.format.channelCount) {
                    (target[channel] + Int(input.frameLength)).update(from: source[channel], count: Int(piece.frameLength))
                }
                input.frameLength += piece.frameLength
            }
            // 有些文件头写的长度比实际略长，结尾按静音补；开头就没有数据才算坏
            guard input.frameLength > 0 else { throw MusicFile.Unreadable(url: url) }
            let converted = try convert(input)
            let skip = (begin - from) * MovieAudio.rate / rate
            let count = min(Self.blockLength, length - index * Self.blockLength)
            guard count > 0, let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(count)),
                  let target = result.floatChannelData, let source = converted.floatChannelData else { throw MusicFile.Unreadable(url: url) }
            result.frameLength = AVAudioFrameCount(count)
            let ready = max(0, min(count, Int(converted.frameLength) - skip))
            for channel in 0..<2 {
                target[channel].update(from: source[channel] + skip, count: ready)
                (target[channel] + ready).update(repeating: 0, count: count - ready)
            }
            return result
        } catch { throw MusicFile.Unreadable(url: url) }
    }

    private func convert(_ input: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        guard let converter = AVAudioConverter(from: input.format, to: output) else { throw MusicFile.Unreadable(url: url) }
        // 单声道放到左右两边
        if input.format.channelCount == 1 { converter.channelMap = [0, 0] }
        else if input.format.channelCount > 2 { converter.downmix = true }
        let capacity = Int(input.frameLength) * MovieAudio.rate / rate + 4096
        guard let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(capacity)) else { throw MusicFile.Unreadable(url: url) }
        nonisolated(unsafe) let source = input
        nonisolated(unsafe) var given = false
        var problem: NSError?
        let status = converter.convert(to: result, error: &problem) { _, state in
            if given { state.pointee = .endOfStream; return nil }
            given = true
            state.pointee = .haveData
            return source
        }
        guard status != .error, result.frameLength > 0 else { throw MusicFile.Unreadable(url: url) }
        return result
    }
}
