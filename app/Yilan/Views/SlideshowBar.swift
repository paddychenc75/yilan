import AppKit
import SwiftUI

/// 退出与位置、播放、画面、配声。窄窗优先保留进度条和上一项、下一项。
struct SlideshowBar: View {
    let video: VideoPlayerController
    /// 轮到的是能播放的视频：多出时间和进度条（SL-86）
    let isVideo: Bool
    /// 控制条画成暂停的样子：用户暂停、确认框开着（SL-74、SL-91）
    let paused: Bool
    let position: Int
    let total: Int
    let interval: Int
    let loop: Bool
    /// 勾了随机顺序：计数前画一个小的随机标记（SL-113），间隔菜单里「随机顺序」打勾
    var shuffle = false
    var onHold: (FloatingBarHold, Bool) -> Void = { _, _ in }
    var onPrevious: () -> Void = {}
    var onTogglePause: () -> Void = {}
    var onNext: () -> Void = {}
    var onInterval: @MainActor (Int) -> Void = { _ in }
    var onToggleLoop: @MainActor () -> Void = {}
    var onToggleShuffle: @MainActor () -> Void = {}
    var onClose: () -> Void = {}
    var model: BrowserModel?
    var availableWidth: CGFloat = .infinity

    /// 轮到视频时进度条的宽：设计稿 190；放不下时变短，最短 80（SL-130）
    nonisolated static let height: CGFloat = 51
    /// 玻璃上再压的一层黑。实测玻璃压在纯白照片上是 180 的灰，压到这么深，计数的白字才有 4.5∶1（VA2-15）
    nonisolated static let shade = 0.48
    nonisolated static let trackWidth: CGFloat = 190
    nonisolated static let minTrackWidth: CGFloat = 80

    @State private var menuOpen = false
    @State private var choices = PresentationMenu()

    /// 传入的是条本身的可用宽度。先收曲名和效果名，最后才收顺序和秒数。
    struct Arrangement {
        let narrow: Bool
        let compactScore: Bool
        let compactEffect: Bool
        let compactOrder: Bool
        let trackWidth: CGFloat
        let trackInset: CGFloat

        init(width: CGFloat, video: Bool, inlineTime: Bool = true) {
            // 时间合入序号时，轨道两侧直接贴着分隔线。给圆点半径 6 点，再留 4 点空隙。
            trackInset = video && inlineTime ? 10 : 0
            let room = width - (video ? SlideshowBar.trackWidth + 10 + 2 * trackInset : 0)
            narrow = room < 718
            compactScore = room < 894
            compactEffect = room < 644
            compactOrder = room < 590
            // 混合放映需要给四个菜单和长计数留足空间，进度条不能缩到 80 以下。
            trackWidth = min(SlideshowBar.trackWidth, max(SlideshowBar.minTrackWidth, width - 508 - 2 * trackInset))
        }
    }

    /// 混合放映多一条可拖动的进度条，留出完整的顺序名称和时间。
    var showActionTitles: Bool { availableWidth >= (isVideo ? 1152 : 1056) }

    var body: some View {
        let layout = Arrangement(width: availableWidth - (model == nil ? 0 : 74), video: isVideo, inlineTime: model != nil)
        let compact = model != nil && layout.narrow
        HStack(spacing: layout.narrow ? 1 : 2) {
            SlideshowRoundButton(symbol: "xmark", compact: compact, help: String(localized: "退出幻灯片（Esc）"),
                                 label: String(localized: "退出幻灯片"), action: onClose)
            if let model {
                Button(action: model.toggleInfo) {
                    VStack(spacing: 1) {
                        HStack(spacing: 5) {
                            counter
                            Image(systemName: "info.circle").font(.system(size: 11)).opacity(0.78)
                        }
                        if isVideo {
                            Text(verbatim: "\(Formatting.clock(video.currentTime)) / \(Formatting.duration(video.duration))")
                                .font(.system(size: YilanMetrics.captionSize)).monospacedDigit()
                                .foregroundStyle(YilanColor.textPrimary)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: total > 99 || shuffle ? 102 : layout.narrow ? 86 : 95, height: YilanMetrics.playbackHeight)
                    .contentShape(Capsule())
                }
                .buttonStyle(YilanItemStyle())
                .help(Shortcuts.help(String(localized: "信息"), .info))
                .accessibilityLabel(Text("信息"))
                .accessibilityValue(Text(verbatim: "\(position) / \(total)"))
                let strip = model.effectiveStripVisible
                let toggle = strip ? String(localized: "隐藏缩略图栏") : String(localized: "显示缩略图栏")
                SlideshowRoundButton(symbol: "film", compact: compact, selected: strip,
                                     title: showActionTitles ? String(localized: "缩略图") : nil,
                                     help: Shortcuts.help(toggle, .viewStrip), label: toggle) {
                    model.effectiveStripVisible.toggle()
                }
            } else {
                counter.fixedSize()
            }
            SlideshowDivider(narrow: layout.narrow)
            // 悬停提示按“上一个 / 下一个”“播放 / 暂停”现在的键拼（KC-165、v0.8 8.37 KO-17）
            SlideshowRoundButton(symbol: "chevron.left", compact: compact, help: Shortcuts.help(String(localized: "上一张"), .goPrevious),
                                 label: String(localized: "上一张"), action: onPrevious)
                .disabled(total <= 1 || (position <= 1 && (!loop || shuffle)))
            let pause = paused ? String(localized: "slideshow.resume") : String(localized: "暂停")
            YilanPlayButton(playing: !paused, label: pause, help: Shortcuts.help(pause, .videoPlayPause), action: onTogglePause)
            if isVideo && position == total && (!loop || total == 1) && model != nil {
                SlideshowRoundButton(symbol: "stop.fill", compact: compact, help: String(localized: "结束放映"),
                                     label: String(localized: "结束放映"), action: onClose)
            } else {
                let next = isVideo ? String(localized: "跳过视频") : String(localized: "下一张")
                SlideshowRoundButton(symbol: isVideo ? "forward.end.fill" : "chevron.right", compact: compact,
                                     help: Shortcuts.help(next, .goNext), label: next, action: onNext)
                    .disabled(total <= 1 || (position == total && !loop && model != nil))
            }
            if isVideo {
                SlideshowDivider(narrow: layout.narrow)
                if model == nil {
                    Text(verbatim: Formatting.clock(video.currentTime))
                        .font(Theme.mono(11.5))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                }
                ScrubTrack(video: video, showsBuffer: false, onHold: onHold)
                    .frame(minWidth: Self.minTrackWidth, idealWidth: layout.trackWidth, maxWidth: layout.trackWidth)
                    .padding(.horizontal, layout.trackInset)
                if model == nil {
                    Text(verbatim: Formatting.duration(video.duration))
                        .font(Theme.mono(11.5))
                        .foregroundStyle(YilanColor.textSecondary)
                }
            }
            SlideshowDivider(narrow: layout.narrow)
            if let model {
                let hasPhotos = model.slideshow?.hasPhotos != false
                PresentationChoice(model: model, kind: .effect, compact: layout.compactEffect, above: true, narrow: layout.narrow, menu: choices)
                PresentationChoice(model: model, kind: .order, compact: layout.compactOrder, above: true, narrow: layout.narrow, menu: choices)
                PresentationChoice(model: model, kind: .interval, compact: layout.compactOrder, above: true, narrow: layout.narrow, menu: choices)
                    .disabled(!hasPhotos)
                SlideshowDivider(narrow: layout.narrow)
                if hasPhotos {
                    PresentationChoice(model: model, kind: .score, compact: layout.compactScore, above: true, narrow: layout.narrow, menu: choices)
                }
                let mute = video.isMuted ? String(localized: "取消静音") : String(localized: "静音")
                SlideshowRoundButton(symbol: video.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", compact: compact, selected: video.isMuted,
                                     help: Shortcuts.help(mute, .videoMute), label: mute) {
                    video.toggleMute()
                    model.syncPresentationSound()
                }
                let export = String(localized: "导出照片短片")
                SlideshowRoundButton(symbol: "square.and.arrow.up", compact: compact,
                                     title: showActionTitles ? String(localized: "导出") : nil,
                                     help: export, label: export, action: model.openMovie)
                    .disabled(!hasPhotos)
            } else {
                SlideshowIntervalButton(title: Self.intervalTitle(interval), open: menuOpen) { anchor in
                    menuOpen = true
                    onHold(.menu, true)
                    SlideshowIntervalMenu.popUp(above: anchor, interval: interval, loop: loop, shuffle: shuffle,
                                                onInterval: onInterval, onToggleLoop: onToggleLoop,
                                                onToggleShuffle: onToggleShuffle)
                    menuOpen = false
                    onHold(.menu, false)
                }
            }
        }
        .padding(.horizontal, layout.narrow ? 5 : 7)
        .frame(height: Self.height)
        .background(Color.black.opacity(Self.shade), in: Capsule())
        .regularGlass(Capsule())
        // 轮到视频时滚轮在控制条上调进度，边缘亮起，和视频控制条一样（TW-17、TW-25）；停止滚动 0.8 秒后熄灭
        .overlay {
            Capsule().strokeBorder(isVideo && video.wheelGlow ? Look.videoWheelGlow : .clear, lineWidth: 1.5)
                .animation(.easeOut(duration: 0.2), value: video.wheelGlow)
                .allowsHitTesting(false)
        }
        // 进度条的时间气泡画在玻璃和描边上面（同视频控制条）
        .scrubTooltipLayer()
    }

    private var counter: some View {
        HStack(spacing: 6) {
            if shuffle {
                Image(systemName: "shuffle")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 14, height: 14)
                    .accessibilityLabel(String(localized: "随机顺序"))
            }
            Text(verbatim: "\(position) / \(total)")
                .font(.system(size: total > 99 ? 12 : 13, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(.white)
    }

    /// 「每张 3 秒」
    static func intervalTitle(_ seconds: Int) -> String {
        String(localized: "每张 \(seconds) 秒", comment: "幻灯片控制条的间隔按钮（SL-85）")
    }
}

/// SF Symbols 的字面高度不一，给图文动作和菜单相同的光学边界，保持原宽高比。
struct PlaybackSymbol: View {
    let name: String

    var body: some View {
        let navigation = name == "xmark" || name == "chevron.left" || name == "chevron.right"
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .fontWeight(navigation ? .semibold : .medium)
            .frame(width: YilanMetrics.playbackIconSlot, height: navigation ? 11 : YilanMetrics.playbackGlyph)
            .frame(width: YilanMetrics.playbackIconSlot, height: YilanMetrics.playbackIconSlot)
            .accessibilityHidden(true)
    }
}

/// 放映条的辅助操作沿用主播放键的点击高度。
private struct SlideshowRoundButton: View {
    let symbol: String
    var compact = false
    var selected = false
    var title: String?
    let help: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                PlaybackSymbol(name: symbol)
                if let title {
                    Text(verbatim: title).font(.system(size: YilanMetrics.labelSize, weight: .medium)).lineLimit(1)
                }
            }
            // 压在照片上，选中时用纯白才够清楚，靠青绿底和描边表示开着（设计师 2026-12-31）
            .foregroundStyle(selected ? .white : Look.paper)
            .padding(.horizontal, title == nil ? 0 : 12)
            .frame(minWidth: compact ? YilanMetrics.row : YilanMetrics.playbackHeight, minHeight: YilanMetrics.playbackHeight)
            .contentShape(Capsule())
        }
        .buttonStyle(YilanItemStyle(selected: selected, circular: title == nil))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(help)
        .accessibilityLabel(label)
    }
}

private struct SlideshowDivider: View {
    let narrow: Bool
    var body: some View {
        YilanDivider(axis: .vertical, overPhoto: true)
            .padding(.horizontal, narrow ? 1 : 4)
    }
}

/// 间隔按钮（设计稿 .spop）：高 28、圆角 14，左 11 右 8，系统字 12 中等；白 10% 底，菜单开着白 26%
private struct SlideshowIntervalButton: View {
    let title: String
    let open: Bool
    let action: (NSView) -> Void
    @State private var anchor: NSView?
    @State private var hovering = false

    var body: some View {
        Button {
            if let anchor { action(anchor) }
        } label: {
            HStack(spacing: 6) {
                Text(verbatim: title)
                    .font(.system(size: YilanMetrics.smallLabelSize, weight: .medium))
                    .foregroundStyle(.white)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            .padding(.leading, 11)
            .padding(.trailing, 8)
            .frame(height: 28)
            .background(Capsule().fill(open ? YilanColor.selectionHover : Color.white.opacity(hovering ? 0.16 : 0.1)))
            .contentShape(Capsule())
            .fixedSize()
            .background(MenuAnchorView { anchor = $0 })
            .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: title))
    }
}

/// 拿到按钮背后的 NSView，菜单对着它弹出
private struct MenuAnchorView: NSViewRepresentable {
    let found: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { found(view) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

/// 间隔菜单（设计稿 411、413；SL-97）：系统样式。小标题「每张停留」；2、3、5、10 秒，当前的打勾；分隔线；「循环播放」；
/// 「随机顺序」（SL11）。菜单开着时幻灯片停住计时（菜单的跟踪通知，SL-44）
@MainActor
enum SlideshowIntervalMenu {
    static func make(interval: Int, loop: Bool, shuffle: Bool, onInterval: @escaping @MainActor (Int) -> Void,
                     onToggleLoop: @escaping @MainActor () -> Void,
                     onToggleShuffle: @escaping @MainActor () -> Void) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)
        menu.addItem(NSMenuItem.sectionHeader(title: String(localized: "每张停留")))
        for seconds in SlideshowSession.intervals {
            let item = item(String(localized: "slideshow.interval.seconds \(seconds)", comment: "幻灯片间隔菜单的一项：「3 秒」"), checked: seconds == interval) {
                onInterval(seconds)
            }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(item(String(localized: "循环播放"), checked: loop, run: onToggleLoop))
        menu.addItem(item(String(localized: "随机顺序"), checked: shuffle, run: onToggleShuffle))
        return menu
    }

    /// 弹在按钮上方，右边和按钮右边对齐，下沿离按钮上沿 6
    static func popUp(above anchor: NSView, interval: Int, loop: Bool, shuffle: Bool,
                      onInterval: @escaping @MainActor (Int) -> Void, onToggleLoop: @escaping @MainActor () -> Void,
                      onToggleShuffle: @escaping @MainActor () -> Void) {
        let menu = make(interval: interval, loop: loop, shuffle: shuffle, onInterval: onInterval,
                        onToggleLoop: onToggleLoop, onToggleShuffle: onToggleShuffle)
        let size = menu.size
        let x = anchor.bounds.maxX - size.width
        let top = anchor.isFlipped ? -(6 + size.height) : anchor.bounds.maxY + 6 + size.height
        menu.popUp(positioning: nil, at: NSPoint(x: x, y: top), in: anchor)
    }

    private static func item(_ title: String, checked: Bool, run: @escaping @MainActor () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(SlideshowMenuTarget.fire(_:)), keyEquivalent: "")
        let target = SlideshowMenuTarget(run)
        item.target = target
        item.representedObject = target
        item.state = checked ? .on : .off
        return item
    }
}

/// 菜单项点了以后执行的闭包（菜单项拿住它）
@MainActor
private final class SlideshowMenuTarget: NSObject {
    let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
    @objc func fire(_ sender: Any?) { run() }
}
