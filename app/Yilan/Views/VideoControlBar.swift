import SwiftUI

/// 控制条最右端铺满按钮的三种样子（VX-42 至 VX-44）
enum FillButtonState: Equatable {
    /// 没铺满：点了进入铺满
    case off
    /// 铺满中：亮着，图形换成向里收的箭头
    case on
    /// 全屏：灰的，点了没有反应
    case disabled

    /// 鼠标停在上面的提示（设计稿 433）；键跟着按键数据变（KC-166）
    @MainActor
    var help: String {
        switch self {
        case .off: Shortcuts.help(String(localized: "铺满窗口"), .fillWindow)
        case .on: Shortcuts.help(String(localized: "退出铺满窗口"), .fillWindow)
        case .disabled: String(localized: "全屏时画面已经占满")
        }
    }

    /// 辅助功能名称（复用菜单项的两条）
    var accessibilityLabel: String {
        self == .on ? String(localized: "退出铺满窗口") : String(localized: "铺满窗口")
    }
}

/// 视频控制条（v0.7 VX-05 起的功能不变）。v0.8 第二轮（UI-89、VP-41，画板 552）换外形：
/// 高 46，圆角 25，玻璃（videoBarTint、glassStroke、glassSheen、shadowBar）；从左到右：播放（36，玉青底）、当前时间、进度条、
/// 总时长、倍速（宽 43）、循环、静音和音量（滑杆 64）、拷贝当前画面、铺满；除了播放，其余按钮都是 27。
/// 时间用系统字体 12 号中等的等宽数字（videoTime），宽度放得下“59:59”，数字变了也不晃；总时长白 62%。
/// 控制条不到 524 宽时不显示音量滑杆（静音按钮留着）；不到 378 宽时折成两行，高 70：上一行时间和进度条，下一行按钮
struct VideoControlBar: View {
    let video: VideoPlayerController
    @Bindable var settings: AppSettings
    /// 拖进度、拖音量、倍速菜单开着：控制条在这期间不淡出（VX-13）
    var onHold: (FloatingBarHold, Bool) -> Void = { _, _ in }
    var fill: FillButtonState = .off
    var onToggleFill: () -> Void = {}
    var onCopyFrame: (() -> Void)?
    var canCopyFrame = false
    /// 选定的倍速：按钮上写「1×」「1.5×」，不是 1× 时亮着（VT-01、VT-05）。点按钮开关倍速菜单
    var speed: Float = 1
    var onSpeed: () -> Void = {}
    /// 倍速菜单（A8 给）：从倍速按钮上方弹出，菜单下沿离按钮下沿 34（设计稿 v1spMenu）
    var speedMenu: AnyView?

    /// 控制条的宽（由外面定，这里量出来决定排法）
    @State private var barWidth: CGFloat = Theme.videoBarWidth

    /// 倍速菜单下沿比倍速按钮下沿高 34（设计稿 v1spMenu）
    static let speedMenuLift: CGFloat = 34
    /// 进度条最短：一排时 120；收起音量、折两行时可以更短（video.css `.video-progress{min-width:0}`）
    static let minTrackWidth: CGFloat = 120
    static let minTrackWidthNarrow: CGFloat = 60
    /// 时间那一格的最小宽：放得下“59:59”（UI-89）；一小时以上的照实际宽度
    static let timeMinWidth: CGFloat = 34

    /// 三种排法（UI-89）
    enum Arrangement: Equatable {
        /// 一排，带音量滑杆
        case full
        /// 一排，不带音量滑杆（控制条不到 524 宽）
        case noVolume
        /// 两排（控制条不到 378 宽）
        case twoRows
    }

    static func arrangement(width: CGFloat) -> Arrangement {
        if width < Look.videoBarTwoRowsBelow { return .twoRows }
        if width < Look.videoBarHidesVolumeBelow { return .noVolume }
        return .full
    }

    /// 控制条的高：两排时 70（UI-89）
    static func height(width: CGFloat) -> CGFloat {
        arrangement(width: width) == .twoRows ? Look.videoBarTwoRowHeight : Theme.videoBarHeight
    }

    var body: some View {
        let arrangement = Self.arrangement(width: barWidth)
        let shape = RoundedRectangle(cornerRadius: arrangement == .twoRows ? Look.videoBarTwoRowRadius : Look.videoBarRadius,
                                     style: .continuous)
        Group {
            switch arrangement {
            case .full: row(showsVolume: true)
            case .noVolume: row(showsVolume: false)
            case .twoRows: twoRows
            }
        }
        // 播放键离上、下、左边一样远
        .padding(.leading, 5)
        .padding(.trailing, arrangement == .full ? 10 : 7)
        .frame(maxWidth: .infinity)
        .frame(height: Self.height(width: barWidth))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .stateGlass(shape, tint: Look.videoBarTint, shadow: Look.shadowBar)
        // 滚轮在控制条上调进度时边缘亮起（TW-17，设计稿 414）；停止滚动 0.8 秒后熄灭
        .overlay {
            shape.strokeBorder(video.wheelGlow ? Look.videoWheelGlow : .clear, lineWidth: 1.5)
                .animation(.easeOut(duration: 0.2), value: video.wheelGlow)
                .allowsHitTesting(false)
        }
        // 时间气泡画在玻璃和描边上面（不被控制条的边缘压住）
        .scrubTooltipLayer()
        // 倍速菜单也画在玻璃和描边上面：菜单下沿离按钮下沿 34，压进控制条上沿约 1（设计稿 v1spMenu）
        .overlayPreferenceValue(SpeedButtonAnchorKey.self) { anchor in
            if let speedMenu, let anchor {
                GeometryReader { proxy in
                    let button = proxy[anchor]
                    Color.clear
                        .frame(width: button.width, height: button.height)
                        .overlay(alignment: .bottom) {
                            speedMenu.fixedSize().offset(y: -Self.speedMenuLift)
                        }
                        .offset(x: button.minX, y: button.minY)
                }
            }
        }
        .onChange(of: speedMenu != nil) { _, open in onHold(.speedMenu, open) }
    }

    /// 点铺满按钮：全屏时灰的，点了没有反应（VX-44）
    func tapFill() {
        if fill != .disabled { onToggleFill() }
    }

    /// 一整排按钮（测试也用它量宽度）：用间距吸收取帧按钮的宽度，保留进度条最小热区
    func row(showsVolume: Bool) -> some View {
        HStack(spacing: onCopyFrame == nil ? (showsVolume ? 9 : 6) : (showsVolume ? 5 : 3)) {
            playButton
            currentTime
            ScrubTrack(video: video, onHold: onHold)
                .frame(minWidth: showsVolume ? Self.minTrackWidth : Self.minTrackWidthNarrow)
            totalTime
            speedButton
            loopButton
            muteButton
            if showsVolume {
                VolumeSlider(video: video, onHold: onHold)
                    .padding(.leading, -8)
            }
            copyFrameButton
            fillButton
        }
    }

    /// 两排（UI-89）：上一排当前时间、进度条、总时长；下一排播放在最左，其余按钮靠右
    private var twoRows: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                currentTime
                ScrubTrack(video: video, onHold: onHold)
                totalTime
            }
            .padding(.horizontal, 3)
            HStack(spacing: 6) {
                playButton
                Spacer(minLength: 0)
                speedButton
                loopButton
                muteButton
                copyFrameButton
                fillButton
            }
        }
        .padding(.top, 1)
        .padding(.bottom, 6)
    }

    private var playButton: some View {
        let label = video.isPlaying ? String(localized: "暂停") : String(localized: "播放")
        // 括号里写“播放 / 暂停”现在的键（KC-165、v0.8 8.37 KO-17）
        return YilanPlayButton(playing: video.isPlaying, label: label, help: Shortcuts.help(label, .videoPlayPause), action: video.togglePlay)
    }

    private var currentTime: some View {
        Text(verbatim: Formatting.clock(video.currentTime))
            .font(Look.videoTime)
            .foregroundStyle(.white)
            .frame(minWidth: Self.timeMinWidth)
            .fixedSize()
    }

    private var totalTime: some View {
        Text(verbatim: Formatting.duration(video.duration))
            .font(Look.videoTime)
            .foregroundStyle(Look.videoTimeTotal)
            .frame(minWidth: Self.timeMinWidth)
            .fixedSize()
    }

    /// 倍速按钮：挨着总时长（VT-01）；不是 1× 时亮着（VT-05）
    private var speedButton: some View {
        Button(action: onSpeed) { SpeedButtonLabel(text: VideoPlayerController.label(speed), isOn: speed != 1) }
            .buttonStyle(YilanItemStyle(selected: speed != 1, inset: 0))
            // 倍速菜单不在这里画（会被控制条的玻璃边缘压住下沿），只报出按钮的位置，由外面在玻璃上面画
            .anchorPreference(key: SpeedButtonAnchorKey.self, value: .bounds) { $0 }
            .help(Text("播放速度"))
            .accessibilityLabel(Text("播放速度"))
            .accessibilityValue(Text(verbatim: BrowserModel.speedAccessibilityValue(speed)))
    }

    private var loopButton: some View {
        Button { settings.loopVideo.toggle() } label: {
            Image(systemName: "repeat")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(settings.loopVideo ? Look.jade : Look.videoIcon)
                .frame(width: 27, height: 27)
                .contentShape(Circle())
        }
        .buttonStyle(YilanItemStyle(selected: settings.loopVideo, inset: 0, circular: true))
        .help(settings.loopVideo ? "循环播放：开" : "循环播放：关")
        .accessibilityLabel("循环播放")
        .accessibilityValue(settings.loopVideo ? "开" : "关")
    }

    /// 窄的时候收起音量滑杆，喇叭仍可点（VX-06）
    private var muteButton: some View {
        Button(action: video.toggleMute) {
            Image(systemName: video.isMuted || video.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Look.videoIcon)
                .frame(width: 27, height: 27)
                .contentShape(Circle())
        }
        .buttonStyle(YilanItemStyle(inset: 0, circular: true))
        .help(Text(verbatim: Shortcuts.help(video.isMuted ? String(localized: "取消静音") : String(localized: "静音"), .videoMute)))
        .accessibilityLabel(video.isMuted ? "取消静音" : "静音")
    }

    @ViewBuilder private var copyFrameButton: some View {
        if let onCopyFrame {
            let label = String(localized: "拷贝当前画面")
            Button(action: onCopyFrame) {
                VideoActionLabel(action: .copyFrame)
            }
            .buttonStyle(YilanItemStyle(inset: 0, circular: true))
            .help(Text(verbatim: Shortcuts.help(label, .videoCopyFrame)))
            .accessibilityLabel(Text(verbatim: label))
            .disabled(!canCopyFrame)
        }
    }

    /// 铺满按钮：最右端（VX-42 至 VX-45）
    private var fillButton: some View {
        Button(action: tapFill) {
            VideoActionLabel(action: .fill(fill))
        }
        .buttonStyle(YilanItemStyle(selected: fill == .on, inset: 0, circular: true))
        .help(fill.help)
        .accessibilityLabel(fill.accessibilityLabel)
        .accessibilityAddTraits(fill == .on ? .isSelected : [])
    }
}

/// 控制条上的圆按钮（video.css `.video-stage button`）：平时 resting 底，悬停换 hover 底，亮着 videoButtonOn，按下 fillPress
struct VideoBarButtonStyle: ButtonStyle {
    var diameter: CGFloat = 27
    var on = false
    var resting: Color = .clear
    var hover: Color = Look.videoButtonHover

    func makeBody(configuration: Configuration) -> some View {
        VideoBarButtonBody(configuration: configuration, style: self)
    }
}

private struct VideoBarButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let style: VideoBarButtonStyle
    @State private var hovering = false

    var body: some View {
        let fill = configuration.isPressed ? Look.fillPress
            : style.on ? Look.videoButtonOn : hovering ? style.hover : style.resting
        configuration.label
            .frame(width: style.diameter, height: style.diameter)
            .background(Circle().fill(fill))
            .contentShape(Circle())
            .onHover { hovering = $0 }
    }
}

/// 倍速按钮（video.css `.video-speed`）：宽 43、高 27，系统字体 11.5 半粗、等宽数字；
/// 平时白 83% 字，悬停白字，亮着玉青字；底由 YilanItemStyle 画
struct SpeedButtonLabel: View {
    let text: String
    let isOn: Bool
    @State private var hovering = false

    var body: some View {
        Text(verbatim: text)
            .font(Look.numbers(.system(size: 11.5, weight: .semibold)))
            .foregroundStyle(isOn ? Look.jade : hovering ? Color.white : Look.videoIcon)
            .padding(.horizontal, 4)
            .frame(minWidth: 43, minHeight: 27, maxHeight: 27)
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}

/// 右侧两个动作共用放映条的图标槽和视频条的圆形热区，按图形轮廓而非系统字号居中。
struct VideoActionLabel: View {
    enum Action: Equatable {
        case copyFrame
        case fill(FillButtonState)
    }
    let action: Action
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var glyph: some View {
        Group {
            switch action {
            case .copyFrame:
                // 叠页比横框窄，等比缩放后用粗体补足笔画分量。
                Image(systemName: "doc.on.doc")
                    .resizable().scaledToFit().fontWeight(.bold)
                    .frame(width: YilanMetrics.playbackIconSlot, height: YilanMetrics.playbackGlyph)
            case .fill(let state):
                // 24 点原稿自带留白，18 点画布含描边后实际约 15.5 × 12.5 点。
                FillGlyph(inward: state == .on)
                    .stroke(style: StrokeStyle(lineWidth: Look.iconStrokeToolbar, lineCap: .round, lineJoin: .round))
                    .frame(width: 18, height: 18)
            }
        }
        .frame(width: YilanMetrics.playbackIconSlot, height: YilanMetrics.playbackIconSlot)
        .accessibilityHidden(true)
    }

    var body: some View {
        let selected = action == .fill(.on)
        let disabled = action == .fill(.disabled)
        let hot = enabled && !disabled && hovering
        glyph
            .foregroundStyle(selected ? Look.jade : hot ? Color.white : Look.videoIcon)
            .opacity(disabled ? FloatingBarButtonFill.disabledGlyph : 1)
            .frame(width: 27, height: 27)
            .contentShape(Circle())
            .onHover { hovering = $0 }
    }
}

/// 亮着、悬停、按下的底色统一由 YilanItemStyle 画
enum FloatingBarButtonFill {
    /// 全屏时铺满按钮的图形 32%（VX-44）
    static let disabledGlyph: Double = 0.32
}

/// 铺满按钮的图形（设计稿 I7.fill / I7.unfill，24 × 24 的画布）：一个圆角框，右上、左下两个角标。
/// 没铺满时角标朝外（长大），铺满中朝里（收回），和全屏的对角箭头区分开
struct FillGlyph: Shape {
    let inward: Bool

    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var path = Path()
        path.addRoundedRect(in: CGRect(origin: p(2.6, 4.6), size: CGSize(width: 18.8 * k, height: 14.8 * k)),
                            cornerSize: CGSize(width: 3.2 * k, height: 3.2 * k), style: .continuous)
        if inward {
            // M17.2 11.6h-3.4V8.2  M6.8 12.4h3.4v3.4
            path.move(to: p(17.2, 11.6)); path.addLine(to: p(13.8, 11.6)); path.addLine(to: p(13.8, 8.2))
            path.move(to: p(6.8, 12.4)); path.addLine(to: p(10.2, 12.4)); path.addLine(to: p(10.2, 15.8))
        } else {
            // M13.6 8.6h3.4V12  M10.4 15.4H7V12
            path.move(to: p(13.6, 8.6)); path.addLine(to: p(17, 8.6)); path.addLine(to: p(17, 12))
            path.move(to: p(10.4, 15.4)); path.addLine(to: p(7, 15.4)); path.addLine(to: p(7, 12))
        }
        return path
    }
}

/// 进度条：高 4，已缓冲浅色、已播放白色、12pt 圆点；悬停或拖动时上方显示时间
struct ScrubTrack: View {
    let video: VideoPlayerController
    /// 放映条压在照片上，缓冲那层会让已播放和未播放分不清，不画（设计师 2026-12-31）
    var showsBuffer = true
    var onHold: (FloatingBarHold, Bool) -> Void = { _, _ in }
    @State private var hoverX: CGFloat?
    @State private var dragX: CGFloat?

    nonisolated static let trackHeight: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let played = dragX.map { $0 / w } ?? VideoTransport.fraction(of: video.currentTime, duration: video.duration)
            let buffered = VideoTransport.fraction(of: video.bufferedTime, duration: video.duration)
            let tipX = dragX ?? hoverX ?? ShotHooks.hoverFraction.map { $0 * w }
            let tip: (text: String, x: CGFloat)? = if dragX == nil, let readout = video.readout {
                // 逐帧、滚轮调进度：画在进度圆点上方（VT-23、TW-17）
                (readout.text, w * played)
            } else if let x = tipX {
                (Formatting.clock(VideoTransport.time(atFraction: x / w, duration: video.duration)), x)
            } else {
                nil
            }
            // v0.8 第二轮（video.css、细节稿第 42 条）：槽 4 高，白 31%；圆点 12，外沿 0.5 点黑 18% + `0 1 3 黑 45%`
            ZStack(alignment: .leading) {
                // 三层各自写明高 4：只限外面的话，会跟着圆点撑到 12
                Capsule().fill(Look.videoTrack).frame(height: Self.trackHeight)
                if showsBuffer { Capsule().fill(Look.videoBuffered).frame(width: w * buffered, height: Self.trackHeight) }
                Capsule().fill(YilanColor.control).frame(width: w * played, height: Self.trackHeight)
                Circle()
                    .fill(.white)
                    .frame(width: 12, height: 12)
                    .lookShadow(Look.videoKnobShadow, in: Circle())
                    .offset(x: w * played - 6)
            }
            .frame(height: Self.trackHeight)
            .frame(maxHeight: .infinity)
            // 时间气泡不在这里画：进度条在控制条的玻璃里面，气泡画在这里会被控制条的玻璃边缘（macOS 26 的
            // Liquid Glass 高光边、macOS 15 的 1pt 描边）压住。这里只报出气泡的文字和位置，
            // 由控制条在玻璃外面画（scrubTooltipLayer）
            .anchorPreference(key: ScrubTooltipKey.self, value: .bounds) { bounds in
                tip.map { ScrubTooltipItem(text: $0.text, x: $0.x, trackWidth: w, track: bounds) }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): hoverX = min(max(p.x, 0), w)
                case .ended: hoverX = nil
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let x = min(max(g.location.x, 0), w)
                        if dragX == nil {
                            video.beginScrub()
                            onHold(.scrub, true)
                        }
                        dragX = x
                        video.scrub(toFraction: x / w)
                    }
                    .onEnded { g in
                        let x = min(max(g.location.x, 0), w)
                        video.endScrub(atFraction: x / w)
                        dragX = nil
                        onHold(.scrub, false)
                    }
            )
        }
        .frame(height: 28)
        .accessibilityElement()
        .accessibilityLabel("播放进度")
        .accessibilityValue(Text(verbatim: "\(Formatting.clock(video.currentTime)) / \(Formatting.clock(video.duration))"))
        .accessibilityAdjustableAction { direction in
            video.skip(by: direction == .increment ? VideoTransport.skipSeconds : -VideoTransport.skipSeconds)
        }
    }
}

/// 进度条报给控制条的时间气泡：文字、气泡中线在进度条里的横坐标、进度条的位置
struct ScrubTooltipItem {
    let text: String
    let x: CGFloat
    let trackWidth: CGFloat
    let track: Anchor<CGRect>

    /// 气泡中心离进度条中线往上 23：气泡底边距进度条底边 16（设计稿 .trk .tip bottom:16px），
    /// 气泡下半截压在控制条上沿，整个气泡画在控制条上面（设计稿画板 433「逐帧时」）
    static let lift: CGFloat = 23

    /// 气泡中心在控制条坐标里的位置；横向夹在进度条两端之间
    static func center(x: CGFloat, trackWidth: CGFloat, track: CGRect) -> CGPoint {
        CGPoint(x: track.minX + min(max(x, 0), trackWidth), y: track.midY - lift)
    }
}

struct ScrubTooltipKey: PreferenceKey {
    static let defaultValue: ScrubTooltipItem? = nil
    static func reduce(value: inout ScrubTooltipItem?, nextValue: () -> ScrubTooltipItem?) {
        value = value ?? nextValue()
    }
}

/// 倍速按钮的位置（倍速菜单在控制条玻璃外面按它摆）
struct SpeedButtonAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

extension View {
    /// 在控制条的玻璃和描边外面、最上层画进度条的时间气泡。要放在 regularGlass 和描边 overlay 之后
    func scrubTooltipLayer() -> some View {
        overlayPreferenceValue(ScrubTooltipKey.self) { item in
            if let item {
                GeometryReader { proxy in
                    ScrubTooltip(text: item.text)
                        .fixedSize()
                        .position(ScrubTooltipItem.center(x: item.x, trackWidth: item.trackWidth, track: proxy[item.track]))
                }
                .allowsHitTesting(false)
            }
        }
    }
}

/// 进度条上方的时间气泡（v0.8 第二轮 video.css `.video-tip`、polish.css）：系统字体 12 号中等等宽数字（videoTime），
/// 深色底 rgba(23,24,25,.86)，glassStroke 描边，shadowBar，圆角 13
struct ScrubTooltip: View {
    let text: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        Text(verbatim: text)
            .font(Look.videoTime)
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(shape.fill(Look.videoTipFill))
            .overlay(shape.strokeBorder(Look.glassStroke, lineWidth: Look.glassStrokeWidth))
            .lookShadow(Look.shadowBar, in: shape)
    }
}

/// 音量条（v0.8 第二轮 UI-89：滑杆 64）
struct VolumeSlider: View {
    static let width: CGFloat = 64
    let video: VideoPlayerController
    var onHold: (FloatingBarHold, Bool) -> Void = { _, _ in }
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let level = video.isMuted ? 0 : CGFloat(video.volume)
            // v0.8 第二轮（video.css `.video-volume`）：宽 64，槽 4 高，白 31%；圆点 10
            ZStack(alignment: .leading) {
                Capsule().fill(Look.videoTrack).frame(height: 4)
                Capsule().fill(YilanColor.control).frame(width: geo.size.width * level, height: 4)
                Circle()
                    .fill(.white)
                    .frame(width: 10, height: 10)
                    .lookShadow(Look.videoKnobShadow, in: Circle())
                    .offset(x: (geo.size.width - 10) * level)
            }
            .frame(height: 10)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if !dragging {
                            dragging = true
                            onHold(.volume, true)
                        }
                        video.volume = Float(min(max(g.location.x / geo.size.width, 0), 1))
                    }
                    .onEnded { _ in
                        dragging = false
                        onHold(.volume, false)
                    }
            )
        }
        .frame(width: Self.width, height: 20)
        .accessibilityElement()
        .accessibilityLabel("音量")
        .accessibilityValue(Text(verbatim: Double(video.isMuted ? 0 : video.volume).formatted(.percent.precision(.fractionLength(0)))))
        .accessibilityAdjustableAction { direction in
            video.volume = min(1, max(0, video.volume + (direction == .increment ? 0.1 : -0.1)))
        }
    }
}
