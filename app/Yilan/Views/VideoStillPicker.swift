import AVFoundation
import SwiftUI

/// 选帧专用播放项，和浏览器的播放进度、循环、倍速完全隔离。
struct VideoStillPicker: View {
    let item: MediaItem
    let start: CMTime
    let multiple: Bool
    let hasPhotos: Bool
    let cancel: () -> Void
    let skip: (Bool) -> Void
    let choose: (FrameGrabber.Frame) -> Void

    @State private var video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
    @State private var strip: [Int: CGImage] = [:]
    @State private var ready = false
    @State private var failure: String?
    @State private var capturing = false
    @State private var seekTask: Task<Void, Never>?
    @State private var preview: (time: Double, frame: FrameGrabber.Frame)?

    private var pausedTime: Double? {
        ready && !video.isPlaying && !video.isScrubbing ? video.currentTime : nil
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("选取视频帧").yilanDialogTitle()
                Spacer()
                Text(item.name).lineLimit(1).truncationMode(.middle).yilanDialogMessage().help(Text(verbatim: item.name))
            }
            ZStack {
                Color.black
                FrameVideoSurface(layer: video.layer)
                if let preview, preview.time == pausedTime {
                    Image(decorative: preview.frame.image, scale: 1).resizable().scaledToFit()
                } else if (!ready || pausedTime != nil) && failure == nil {
                    YilanProgress()
                }
            }
            .aspectRatio(16/9, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 9))
            .onTapGesture { togglePlay() }
            .accessibilityHidden(true)
            .task(id: capturing ? nil : pausedTime) { await showPausedFrame() }
            timeline.disabled(!ready || capturing)
            HStack {
                Text(FrameSource.timestamp(video.currentTime))
                Spacer()
                YilanIconButton(symbol: "backward.frame", label: String(localized: "上一帧")) { video.stepFrame(-1) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                YilanPlayButton(playing: video.isPlaying, label: video.isPlaying ? String(localized: "暂停") : String(localized: "播放"),
                                quiet: true, action: togglePlay)
                    .keyboardShortcut(.space, modifiers: [])
                YilanIconButton(symbol: "forward.frame", label: String(localized: "下一帧")) { video.stepFrame(1) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                Spacer()
                Text(FrameSource.timestamp(video.duration))
            }
            .monospacedDigit().disabled(!ready || capturing || video.isScrubbing)
            HStack(spacing: 8) {
                YilanInlineNote(failure ?? String(localized: "仅为静帧加框，保留原视频"), tone: failure == nil ? .info(symbol: nil) : .error)
                Spacer()
                if hasPhotos { Button("仅处理照片") { skip(true) } }
                if multiple { Button("跳过") { skip(false) } }
                Button("取消", action: cancel)
                Button("使用这一帧", action: takeFrame)
                    .buttonStyle(YilanActionStyle.confirmation(.primary))
                    .disabled(!ready || capturing || video.isScrubbing)
            }
            .buttonStyle(YilanActionStyle.confirmation(.secondary))
            .disabled(capturing)
            .padding(.top, 4)
        }
        .modifier(YilanDialogCard(width: 804))
        .padding(.vertical, 22)
        .task { await load() }
        .onDisappear {
            ready = false
            seekTask?.cancel()
            video.onPlaybackFailed = nil
            video.stop()
            strip.removeAll()
            preview = nil
        }
    }

    private var timeline: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    ForEach(0..<12, id: \.self) { i in
                        ZStack {
                            Color.black.opacity(0.22)
                            if let sample = strip[i] {
                                Image(decorative: sample, scale: 1).resizable().scaledToFill()
                            }
                        }.frame(width: width/12, height: 40).clipped()
                    }
                }.clipShape(.rect(cornerRadius: 7))
                Capsule().fill(YilanColor.control).frame(width: 3, height: 46)
                    .overlay { Capsule().stroke(.black.opacity(0.75), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .offset(x: max(0,width-3) * VideoTransport.fraction(of: video.currentTime, duration: video.duration))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                video.pause()
                video.beginScrub()
                video.scrub(toFraction: event.location.x/max(width,1))
            }.onEnded { event in
                video.endScrub(atFraction: event.location.x/max(width,1))
            })
        }
        .frame(height: 46)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("播放进度"))
        .accessibilityValue(Text(verbatim: "\(FrameSource.timestamp(video.currentTime)) / \(FrameSource.timestamp(video.duration))"))
        .accessibilityAdjustableAction { direction in
            guard ready, !capturing else { return }
            video.stepFrame(direction == .increment ? 1 : -1)
        }
    }

    private func togglePlay() {
        guard ready, !capturing, !video.isScrubbing else { return }
        failure = nil
        if video.isPlaying {
            video.pause()
            // 上次时间条更新可能已有几十毫秒，立即确认时以实际停下的画面为准。
            let stopped = video.player.currentTime()
            if stopped.isNumeric { video.currentTime = stopped.seconds }
        } else {
            video.play()
        }
    }

    /// 逐帧时保留原始时基。刚松开时间轴、尚未完成跳转时才按目标秒数取帧。
    private func mediaTime(_ time: Double) -> CMTime {
        Self.preciseTime(time, current: video.player.currentTime(), start: start)
    }

    /// 刚打开选帧时播放器可能还没完成初始跳转。保留传入时间的原始分母，避免取到前一帧。
    static func preciseTime(_ time: Double, current: CMTime, start: CMTime) -> CMTime {
        if current.isNumeric, current.seconds == time { return current }
        if start.isNumeric, start.seconds == time { return start }
        return CMTime(seconds: time, preferredTimescale: 1_000_000_000)
    }

    /// 有的影片用空白剪辑开头，暂停在 0 时 AVPlayerLayer 还没有可显示的画面。
    /// 预览和「使用这一帧」共用零容差取帧结果，绝不拿时间轴缩略图当作原片。
    private func showPausedFrame() async {
        guard !capturing, let time = pausedTime else { return }
        if preview?.time == time {
            failure = nil
            return
        }
        do {
            if preview != nil { try await Task.sleep(for: .milliseconds(35)) }
            let frame = try await FrameGrabber.grab(item.url, at: mediaTime(time))
            guard !Task.isCancelled, pausedTime == time else { return }
            preview = (time, frame)
            failure = nil
        } catch {
            if !Task.isCancelled, pausedTime == time { failure = String(localized: "读不出这一帧，请选择其他画面。") }
        }
    }

    private func takeFrame() {
        guard ready, !capturing, !video.isScrubbing else { return }
        capturing = true
        // 播放中按下时，界面读数可能比真实游标慢一个刷新周期。
        let playingTime = video.isPlaying ? video.player.currentTime() : nil
        video.pause()
        seekTask = Task {
            defer { capturing = false }
            await video.waitForFrameSteps()
            guard ready, !Task.isCancelled else { return }
            if playingTime == nil, let preview, preview.time == video.currentTime {
                choose(preview.frame)
                return
            }
            do {
                let t = playingTime ?? mediaTime(video.currentTime)
                let frame = try await FrameGrabber.grab(item.url, at: t)
                guard ready, !Task.isCancelled else { return }
                choose(frame)
            } catch {
                if !Task.isCancelled { failure = String(localized: "读不出这一帧，请选择其他画面。") }
            }
        }
    }

    private func load() async {
        video.onPlaybackFailed = { _, message in
            ready = false
            failure = message ?? String(localized: "无法播放这段视频。")
        }
        video.prepare(item)
        while !video.isReady && failure == nil {
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
        }
        guard !Task.isCancelled, video.isReady else { return }
        video.seekToFrame(start)
        ready = true
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: item.url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 120)
        for i in 0..<12 {
            let t = CMTime(seconds: video.duration * (Double(i)+0.5)/12, preferredTimescale: 600)
            guard ready, !Task.isCancelled else { return }
            // 单个空白剪辑不能截断后半段时间轴，也不能把后面的样片往前挪。
            guard let image = try? await generator.image(at: t).image else { continue }
            guard ready, !Task.isCancelled else { return }
            strip[i] = image
        }
    }
}

private struct FrameVideoSurface: NSViewRepresentable {
    let layer: AVPlayerLayer
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
