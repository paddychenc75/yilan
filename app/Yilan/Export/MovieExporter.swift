import AVFoundation

/// 逐帧送入 H.264 编码器，同时按相同时间轴写 AAC。只在两条轨都收尾成功后交付。
enum MovieExporter {
    private static let mark = "com.yilan.movie effect="

    /// 画面里已经有特效的成片写一条注释，再次打开时不会重复套框。无特效的短片不标记。
    private static func metadata(_ plan: MoviePlan) -> [AVMetadataItem] {
        guard plan.effect != .plain else { return [] }
        let item = AVMutableMetadataItem()
        item.identifier = .iTunesMetadataUserComment
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        item.extendedLanguageTag = "und"
        item.value = (mark + PresentationScore(effect: plan.effect).rawValue) as NSString
        return [item]
    }

    /// 文件是不是一览导出的、画面里已经带特效的短片。只读文件头里的元数据。
    static func hasEffect(at url: URL) async -> Bool {
        let items = (try? await AVURLAsset(url: url).load(.metadata)) ?? []
        for item in items where item.identifier == .iTunesMetadataUserComment {
            if let text = try? await item.load(.stringValue), text.hasPrefix(mark) { return true }
        }
        return false
    }

    static func write(_ plan: MoviePlan, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        guard url.isFileURL, !plan.photos.isEmpty, plan.interval > 0, plan.width > 0, plan.height > 0,
              plan.width.isMultiple(of: 2), plan.height.isMultiple(of: 2)
        else { throw CocoaError(.fileWriteInvalidFileName) }
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".yilan-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let mix = try MovieAudio(plan)
        let writer = try AVAssetWriter(outputURL: temporary, fileType: .mp4)
        writer.metadata = metadata(plan)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: plan.width, AVVideoHeightKey: plan.height,
            // 与预览的 sRGB 画布一致，避免播放器把没有色彩描述的素材当作其他传递曲线。
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(1_000_000, plan.width * plan.height * 6),
                AVVideoExpectedSourceFrameRateKey: plan.fps,
                AVVideoMaxKeyFrameIntervalKey: plan.fps * 2
            ]
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: plan.width, kCVPixelBufferHeightKey as String: plan.height,
            kCVPixelBufferCGImageCompatibilityKey as String: true, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ])
        guard writer.canAdd(video) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(video)
        let audio = mix.map { _ in
            AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: MovieAudio.rate,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000
            ])
        }
        if let audio {
            guard writer.canAdd(audio) else { throw CocoaError(.fileWriteUnknown) }
            writer.add(audio)
        }
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        let renderer = MovieRenderer(plan: plan)
        let timescale = CMTimeScale(plan.fps)
        progress(0)
        // 两条轨道独立施加背压。只等待一条会让另一条一直拿不到需要的数据。
        var frame = 0
        var sample = 0
        // 睡眠的时间不算卡住：只数醒着的
        var lastPush = SuspendingClock.now
        while frame < plan.frameCount || sample < (mix?.length ?? 0) {
            try Task.checkCancellation()
            guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
            var pushed = false
            if frame < plan.frameCount, video.isReadyForMoreMediaData {
                try autoreleasepool {
                    var pixelBuffer: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixelBuffer) == kCVReturnSuccess, let pixelBuffer
                    else { throw CocoaError(.fileWriteUnknown) }
                    try renderer.render(frame: frame, into: pixelBuffer)
                    let time = CMTime(value: Int64(frame), timescale: timescale)
                    guard adaptor.append(pixelBuffer, withPresentationTime: time) else {
                        throw writer.error ?? CocoaError(.fileWriteUnknown)
                    }
                }
                frame += 1
                if frame == plan.frameCount { video.markAsFinished() }
                // 预留最后 1%，避免整数百分比在封装和改名之前就显示 100%。
                if frame.isMultiple(of: 3) { progress(0.99 * Double(frame) / Double(plan.frameCount)) }
                pushed = true
            }
            if let audio, let mix, sample < mix.length, audio.isReadyForMoreMediaData {
                let count = min(MovieAudio.rate / plan.fps, mix.length - sample)
                try autoreleasepool {
                    guard audio.append(try mix.sample(start: sample, count: count)) else {
                        throw writer.error ?? CocoaError(.fileWriteUnknown)
                    }
                }
                sample += count
                if sample == mix.length { audio.markAsFinished() }
                pushed = true
            }
            if pushed {
                lastPush = .now
            } else {
                guard lastPush.duration(to: .now) < .seconds(60) else { throw POSIXError(.ETIMEDOUT) }
                try await Task.sleep(for: .milliseconds(2))
            }
        }
        try Task.checkCancellation()
        writer.endSession(atSourceTime: CMTime(value: Int64(plan.frameCount), timescale: timescale))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        try Task.checkCancellation()
        // 在目的卷内改名，编码期间出现同名文件也不替换。exFAT、FAT32 没有“不覆盖改名”，和相框一样先查再改。
        do {
            try BatchTransfer.renameExclusive(temporary, to: url)
        } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(EEXIST) {
            throw CocoaError(.fileWriteFileExists)
        }
        progress(1)
    }
}
