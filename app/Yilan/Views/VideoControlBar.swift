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

/// 视频控制条（设计稿 v0.7 .vbar，画板 403、433）：高 46，常规玻璃胶囊；从左到右：播放键、当前时间、进度条、
/// 总时长、倍速、循环、静音和音量、铺满窗口（VX-05）。窄的时候先收起音量滑杆，只留喇叭（VX-06）
struct VideoControlBar: View {
    let video: VideoPlayerController
    @Bindable var settings: AppSettings
    /// 拖进度、拖音量、倍速菜单开着：控制条在这期间不淡出（VX-13）
    var onHold: (FloatingBarHold, Bool) -> Void = { _, _ in }
    var fill: FillButtonState = .off
    var onToggleFill: () -> Void = {}
    /// 选定的倍速：按钮上写「1×」「1.5×」，不是 1× 时亮着（VT-01、VT-05）。点按钮开关倍速菜单
    var speed: Float = 1
    var onSpeed: () -> Void = {}
    /// 倍速菜单（A8 给）：从倍速按钮上方弹出，菜单下沿离按钮下沿 34（设计稿 v1spMenu）
    var speedMenu: AnyView?

    /// 倍速菜单下沿比倍速按钮下沿高 34（设计稿 v1spMenu）
    static let speedMenuLift: CGFloat = 34

    /// 进度条最短 120：再短就先收起音量滑杆（VX-06）
    static let minTrackWidth: CGFloat = 120

    var body: some View {
        // 两个候选：带音量滑杆的、不带的；倍速、铺满按钮两个候选里都有（技术方案 3.2）
        ViewThatFits(in: .horizontal) {
            row(showsVolume: true)
            row(showsVolume: false)
        }
        .padding(.leading, 7)
        .padding(.trailing, 14)
        .frame(height: 46)
        .regularGlass(Capsule())
        // 滚轮在控制条上调进度时边缘亮起（TW-17，设计稿 414）；停止滚动 0.8 秒后熄灭
        .overlay {
            Capsule().strokeBorder(Color.white.opacity(video.wheelGlow ? 0.55 : 0), lineWidth: 1.5)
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

    /// 一整排按钮（测试也用它量宽度）
    func row(showsVolume: Bool) -> some View {
        HStack(spacing: 12) {
            Button(action: video.togglePlay) {
                Image(systemName: video.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.2)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(video.isPlaying ? "暂停（空格）" : "播放（空格）")
            .accessibilityLabel(video.isPlaying ? "暂停" : "播放")

            Text(verbatim: Formatting.clock(video.currentTime))
                .font(Theme.mono(11.5))
                .foregroundStyle(.white)
                .monospacedDigit()

            ScrubTrack(video: video, onHold: onHold)
                .frame(minWidth: Self.minTrackWidth)

            Text(verbatim: Formatting.duration(video.duration))
                .font(Theme.mono(11.5))
                .foregroundStyle(Theme.text2)

            // 倍速按钮：挨着总时长（VT-01）；不是 1× 时亮着（VT-05）
            Button(action: onSpeed) { SpeedButtonLabel(text: VideoPlayerController.label(speed), isOn: speed != 1) }
                .buttonStyle(.plain)
                .padding(.horizontal, -4)
                // 倍速菜单不在这里画（会被控制条的玻璃边缘压住下沿），只报出按钮的位置，由 speedMenuLayer 在玻璃外面画
                .anchorPreference(key: SpeedButtonAnchorKey.self, value: .bounds) { $0 }
                .help(Text("播放速度"))
                .accessibilityLabel(Text("播放速度"))
                .accessibilityValue(Text(verbatim: BrowserModel.speedAccessibilityValue(speed)))

            Button { settings.loopVideo.toggle() } label: {
                Image(systemName: "repeat")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(settings.loopVideo ? Color.white : Theme.text2)
                    .frame(width: 18, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(settings.loopVideo ? "循环播放：开" : "循环播放：关")
            .accessibilityLabel("循环播放")
            .accessibilityValue(settings.loopVideo ? "开" : "关")

            // 窄的时候收起音量滑杆，喇叭仍可点（VX-06）
            Button(action: video.toggleMute) {
                Image(systemName: video.isMuted || video.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.text2)
                    .frame(width: 20, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: Shortcuts.help(video.isMuted ? String(localized: "取消静音") : String(localized: "静音"), .videoMute)))
            .accessibilityLabel(video.isMuted ? "取消静音" : "静音")
            if showsVolume {
                VolumeSlider(video: video, onHold: onHold)
            }

            // 铺满按钮：最右端（VX-42 至 VX-45）
            Button(action: tapFill) {
                FillButtonLabel(state: fill)
            }
            .buttonStyle(.plain)
            .padding(.leading, -2)
            .padding(.trailing, -7)
            .help(fill.help)
            .accessibilityLabel(fill.accessibilityLabel)
            .accessibilityAddTraits(fill == .on ? .isSelected : [])
        }
    }
}

/// 倍速按钮（设计稿 .v1sp）：高 24、最小宽 34、圆角 12，等宽 11.5 粗；
/// 平时灰白字，亮着白字 + 白 26% 底；悬停白字 + 白 16% 底（亮着时 34%）；按下略缩
struct SpeedButtonLabel: View {
    let text: String
    let isOn: Bool
    @State private var hovering = false

    var body: some View {
        Text(verbatim: text)
            .font(Theme.mono(11.5, .semibold))
            .foregroundStyle(isOn || hovering ? Color.white : Theme.text2)
            .padding(.horizontal, 7)
            .frame(minWidth: 34, minHeight: 24, maxHeight: 24)
            .background(Capsule().fill(Color.white.opacity(FloatingBarButtonFill.opacity(on: isOn, hovering: hovering))))
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}

/// 铺满按钮（设计稿 .v1fl）：28 × 28 圆，图形 17；亮着、悬停的底色同倍速按钮；全屏时图形 32%
struct FillButtonLabel: View {
    let state: FillButtonState
    @State private var hovering = false

    var body: some View {
        let hot = state != .disabled && hovering
        FillGlyph(inward: state == .on)
            .stroke(style: StrokeStyle(lineWidth: 1.8 * 17 / 24, lineCap: .round, lineJoin: .round))
            .frame(width: 17, height: 17)
            .foregroundStyle(state == .on || hot ? Color.white : Theme.text2)
            .opacity(state == .disabled ? 0.32 : 1)
            .frame(width: 28, height: 28)
            .background(Circle().fill(Color.white.opacity(FloatingBarButtonFill.opacity(on: state == .on, hovering: hot))))
            .contentShape(Circle())
            .onHover { hovering = $0 }
    }
}

/// 控制条上亮着、悬停的底色（设计稿 .v1sp / .v1fl 的 on、hov）
enum FloatingBarButtonFill {
    static func opacity(on: Bool, hovering: Bool) -> Double {
        switch (on, hovering) {
        case (true, true): 0.34
        case (true, false): 0.26
        case (false, true): 0.16
        case (false, false): 0
        }
    }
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

/// 进度条：高 5，已缓冲浅色、已播放白色、13pt 圆点；悬停或拖动时上方显示时间
struct ScrubTrack: View {
    let video: VideoPlayerController
    var onHold: (FloatingBarHold, Bool) -> Void = { _, _ in }
    @State private var hoverX: CGFloat?
    @State private var dragX: CGFloat?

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
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2))
                Capsule().fill(Color.white.opacity(0.28)).frame(width: w * buffered)
                Capsule().fill(Color.white).frame(width: w * played)
                Circle()
                    .fill(.white)
                    .frame(width: 13, height: 13)
                    .shadow(color: .black.opacity(0.45), radius: 2.5, y: 1)
                    .offset(x: w * played - 6.5)
            }
            .frame(height: 5)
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

/// 进度条上方的时间气泡（设计稿 .tip：厚玻璃，圆角 7）
struct ScrubTooltip: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(Theme.mono(11))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .thickGlass(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// 音量条（设计稿 .vol：56 × 4）
struct VolumeSlider: View {
    let video: VideoPlayerController
    var onHold: (FloatingBarHold, Bool) -> Void = { _, _ in }
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let level = video.isMuted ? 0 : CGFloat(video.volume)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2))
                Capsule().fill(Color.white.opacity(0.85)).frame(width: geo.size.width * level)
            }
            .frame(height: 4)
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
        .frame(width: 56, height: 20)
        .accessibilityElement()
        .accessibilityLabel("音量")
        .accessibilityValue(Text(verbatim: Double(video.isMuted ? 0 : video.volume).formatted(.percent.precision(.fractionLength(0)))))
        .accessibilityAdjustableAction { direction in
            video.volume = min(1, max(0, video.volume + (direction == .increment ? 0.1 : -0.1)))
        }
    }
}
