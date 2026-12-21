import AppKit
import SwiftUI

/// 幻灯片控制条（设计稿 v0.7 .slbar，画板 410、412、413；SL-84 至 SL-95；技术方案第三部分 3.4.9）：
/// 高 46 的常规玻璃胶囊，宽度按内容。从左到右：上一张、暂停 / 继续、下一张、（轮到视频时）当前时间、进度条、总时长、
/// 分隔线、「第几张 / 共几张」、分隔线、间隔按钮、退出。没有倍速、循环、音量、铺满（SL-87），照片上不显示倒计时（SL-95）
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

    /// 轮到视频时进度条的宽：设计稿 190；放不下时变短，最短 80（SL-130）
    static let trackWidth: CGFloat = 190
    static let minTrackWidth: CGFloat = 80

    @State private var menuOpen = false

    var body: some View {
        HStack(spacing: 10) {
            // 悬停提示按“上一个 / 下一个”“播放 / 暂停”现在的键拼（KC-165、v0.8 8.37 KO-17）
            SlideshowRoundButton(symbol: "backward.end.fill", help: Shortcuts.help(String(localized: "上一张"), .goPrevious),
                                 label: String(localized: "上一张"), action: onPrevious)
            Button(action: onTogglePause) {
                Image(systemName: paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.2)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(Shortcuts.help(paused ? String(localized: "slideshow.resume") : String(localized: "暂停"), .videoPlayPause))
            .accessibilityLabel(paused ? String(localized: "slideshow.resume") : String(localized: "暂停"))
            SlideshowRoundButton(symbol: "forward.end.fill", help: Shortcuts.help(String(localized: "下一张"), .goNext),
                                 label: String(localized: "下一张"), action: onNext)
            if isVideo {
                SlideshowDivider()
                Text(verbatim: Formatting.clock(video.currentTime))
                    .font(Theme.mono(11.5))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                ScrubTrack(video: video, onHold: onHold)
                    .frame(minWidth: Self.minTrackWidth, idealWidth: Self.trackWidth, maxWidth: Self.trackWidth)
                Text(verbatim: Formatting.duration(video.duration))
                    .font(Theme.mono(11.5))
                    .foregroundStyle(Theme.text2)
            }
            SlideshowDivider()
            HStack(spacing: 6) {
                // 随机标记（设计稿 .v1shuf：14 × 14，图形 13，白色，和数字隔 6）
                if shuffle {
                    Image(systemName: "shuffle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 14, height: 14)
                        .accessibilityLabel(String(localized: "随机顺序"))
                }
                Text(verbatim: "\(position) / \(total)")
                    .font(Theme.mono(11.5))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .accessibilityLabel(Text(verbatim: "\(position) / \(total)"))
            }
            .fixedSize()
            SlideshowDivider()
            // 间隔按钮：写「每张 3 秒」，点了弹出间隔菜单（SL-44、SL-97）；没有悬停提示（SL-94）
            SlideshowIntervalButton(title: Self.intervalTitle(interval), open: menuOpen) { anchor in
                menuOpen = true
                onHold(.menu, true)
                SlideshowIntervalMenu.popUp(above: anchor, interval: interval, loop: loop, shuffle: shuffle,
                                            onInterval: onInterval, onToggleLoop: onToggleLoop,
                                            onToggleShuffle: onToggleShuffle)
                menuOpen = false
                onHold(.menu, false)
            }
            SlideshowRoundButton(symbol: "xmark", size: 10, filled: true, help: String(localized: "退出幻灯片（Esc）"),
                                 label: String(localized: "退出幻灯片"), action: onClose)
        }
        .padding(.leading, 7)
        .padding(.trailing, 8)
        .frame(height: Theme.videoBarHeight)
        .regularGlass(Capsule())
        // 轮到视频时滚轮在控制条上调进度，边缘亮起，和视频控制条一样（TW-17、TW-25）；停止滚动 0.8 秒后熄灭
        .overlay {
            Capsule().strokeBorder(Color.white.opacity(isVideo && video.wheelGlow ? 0.55 : 0), lineWidth: 1.5)
                .animation(.easeOut(duration: 0.2), value: video.wheelGlow)
                .allowsHitTesting(false)
        }
        // 进度条的时间气泡画在玻璃和描边上面（同视频控制条）
        .scrubTooltipLayer()
    }

    /// 「每张 3 秒」
    static func intervalTitle(_ seconds: Int) -> String {
        String(localized: "每张 \(seconds) 秒", comment: "幻灯片控制条的间隔按钮（SL-85）")
    }
}

/// 上一张、下一张、退出（设计稿 .slbar .sb）：28 × 28 圆，图形白 86%；退出的底是白 10%
private struct SlideshowRoundButton: View {
    let symbol: String
    var size: CGFloat = 13
    var filled = false
    let help: String
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Color.white.opacity(hovering ? 1 : 0.86))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white.opacity(filled ? (hovering ? 0.18 : 0.1) : (hovering ? 0.12 : 0))))
                .contentShape(Circle())
                .onHover { hovering = $0 }
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(label)
    }
}

/// 分隔线（设计稿 .sv）：1 × 18，白 16%
private struct SlideshowDivider: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.16)).frame(width: 1, height: 18)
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
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            .padding(.leading, 11)
            .padding(.trailing, 8)
            .frame(height: 28)
            .background(Capsule().fill(Color.white.opacity(open ? 0.26 : hovering ? 0.16 : 0.1)))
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
