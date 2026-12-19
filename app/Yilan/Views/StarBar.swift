import AppKit
import SwiftUI

/// 设计稿的星形（24 网格：M12 3.8 l2.5 5.2 5.7.8 -4.1 4 1 5.7 L12 16.8 l-5.1 2.7 1-5.7 -4.1-4 5.7-.8z）
struct StarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let pts: [CGPoint] = [(12, 3.8), (14.5, 9.0), (20.2, 9.8), (16.1, 13.8), (17.1, 19.5),
                              (12, 16.8), (6.9, 19.5), (7.9, 13.8), (3.8, 9.8), (9.5, 9.0)]
            .map { CGPoint(x: rect.minX + $0.0 / 24 * rect.width, y: rect.minY + $0.1 / 24 * rect.height) }
        var p = Path()
        p.addLines(pts)
        p.closeSubpath()
        return p
    }
}

/// 一颗星：亮星实心 sun #F9E1B3（v0.7 LG1，旧 #FFE2A0）；未亮的白 62% 描边（线宽 1.7 / 24）；悬停预览半透明填充（设计稿 .st）
struct RatingStar: View {
    enum Look { case off, on, preview, included }
    let look: Look
    let size: CGFloat

    var body: some View {
        let line = 1.7 / 24 * size
        ZStack {
            switch look {
            case .on:
                StarShape().fill(Theme.Brand.sun)
                StarShape().stroke(Theme.Brand.sun, style: StrokeStyle(lineWidth: line, lineJoin: .round))
            case .preview:
                StarShape().fill(Theme.Brand.sun.opacity(0.42))
                StarShape().stroke(Theme.Brand.sun, style: StrokeStyle(lineWidth: line, lineJoin: .round))
            case .off:
                StarShape().stroke(Color.white.opacity(0.62), style: StrokeStyle(lineWidth: line, lineJoin: .round))
            case .included:
                // 筛选「及以上」：更高的星级也算在内，同样的黄色 40%
                StarShape().fill(Theme.Brand.sun.opacity(0.4))
            }
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(look == .on ? 0.45 : 0), radius: 1, y: 1)
    }
}

/// 五颗可点的星（画面胶囊和信息面板共用）：点第 N 颗 = N 星，点当前已亮的最后一颗 = 清除（spec R2-06、R2-07）
struct StarRow: View {
    let rating: Int
    let size: CGFloat
    let spacing: CGFloat
    var enabled = true
    /// 正在闪现的星级（第 N 颗放大 130% 并发光）
    var flash: RatingFlash?
    /// 筛选「及以上」：N 以上的星画成半透明黄色
    var includesHigher = false
    /// 悬停第 N 颗星时的提示（筛选面板里写两种数量）
    var help: ((Int) -> String)? = nil
    let onRate: (Int) -> Void

    @State private var hovered: Int?
    @State private var popped: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(1...5, id: \.self) { n in
                RatingStar(look: look(n), size: size)
                    .scaleEffect(popped == n ? 1.3 : 1)
                    .shadow(color: Theme.Brand.sun.opacity(popped == n ? 0.7 : 0), radius: 6)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { hovered = n } else if hovered == n { hovered = nil }
                    }
                    .onTapGesture { onRate(n == rating ? 0 : n) }
                    .help(help?(n) ?? "")
                    .accessibilityElement()
                    .accessibilityLabel(Text("\(n) 星", comment: "读屏：第 N 颗星"))
                    .accessibilityAddTraits(.isButton)
            }
        }
        .allowsHitTesting(true)
        .onChange(of: flash?.serial) {
            guard let value = flash?.value, value > 0, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.15)) { popped = value }
            Task {
                try? await Task.sleep(for: .milliseconds(150))
                withAnimation(.easeInOut(duration: 0.6)) { popped = nil }
            }
        }
    }

    private func look(_ n: Int) -> RatingStar.Look {
        if n <= rating { return .on }
        if enabled, let h = hovered, h > rating, n <= h { return .preview }
        if includesHigher, rating > 0 { return .included }
        return .off
    }
}

/// 按键评星时闪现的五星胶囊（设计稿 .rate，spec R3a）：高 38，圆角 19，左右 14，星 22、间距 4；深色玻璃；不能点
struct StarBar: View {
    let rating: Int
    let enabled: Bool
    let flash: RatingFlash?

    var body: some View {
        let flashing = flash != nil
        HStack(spacing: 12) {
            StarRow(rating: rating, size: 22, spacing: 4, enabled: false, flash: flash) { _ in }
            // 批量评星：星的右边写改了几张（设计稿 43，spec X7-02）
            if let count = flash?.count {
                Text("\(count) 张图片", comment: "多选的构成；%lld 是数量")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.text2)
                    .fixedSize()
                    .padding(.trailing, 2)
            }
        }
            .allowsHitTesting(false)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(Capsule().fill(LinearGradient(
                colors: [Color(red: 44 / 255, green: 44 / 255, blue: 50 / 255).opacity(0.62),
                         Color(red: 28 / 255, green: 28 / 255, blue: 32 / 255).opacity(0.68)],
                startPoint: .top, endPoint: .bottom)))
            .systemGlass(Capsule())
            .overlay(Capsule().stroke(flashing ? Theme.Brand.sun.opacity(0.6) : Color.white.opacity(0.16), lineWidth: 1))
            .shadow(color: Theme.Brand.sun.opacity(flashing ? 0.26 : 0), radius: 13)
            .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
            .animation(.easeOut(duration: 0.2), value: flashing)
            .accessibilityHidden(true)
    }

    /// 按键评星、打标签的闪现放在哪（VX-72、VX-78、VX-79、VR-06；技术方案第二部分 3.6）：
    /// 平时照片在底部 140 / 32（缩略图栏显示 / 收起，同 0.6）；平时视频在控制条上方 12（202 / 94，控制条淡没淡出都是这里）；
    /// 铺满和全屏都在上方居中、距窗口顶 28
    static func flashPlacement(mode: StageMode, isVideo: Bool, stripVisible: Bool) -> FlashPlacement {
        guard mode == .normal else { return .top(FillHint.top) }
        if isVideo {
            return .bottom(StageLayout.floatingBarBottom(mode: .normal, stripShown: stripVisible) + Theme.videoBarHeight + 12)
        }
        return .bottom(stripVisible ? 140 : 32)
    }

    /// 闪现停多久：在上方的 0.8 秒（VX-72、VX-79），在底部的照 0.6 约 1 秒
    static func flashDuration(atTop: Bool) -> Duration { atTop ? .milliseconds(800) : .seconds(1) }
}

/// 闪现的位置：底部（底边离窗口底）或顶部（上边离窗口顶）
enum FlashPlacement: Equatable {
    case bottom(CGFloat)
    case top(CGFloat)
}

/// 缩略图左上角的星级角标“★ 4”（设计稿 .bdg.s）：高 16，左 4 右 5，星 9 + 白色数字。
/// v0.8 第二轮（细节稿第 28、35 条，参数表 `badge`）：胶囊，底 #121315 58%，内圈 1 像素白 12%，`0 0.5 1.5 黑 25%`，
/// 字 10 号半粗、等宽数字。缩略图栏（乙）、标题里的文件名一行（甲）都用它
struct RatingBadge: View {
    let rating: Int
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let badge = Look.badge
        HStack(spacing: 2) {
            StarShape().fill(Theme.Brand.sun).frame(width: 9, height: 9)
            Text(verbatim: "\(rating)")
                .font(badge.font())
                .foregroundStyle(.white)
        }
        .padding(.leading, 4)
        .padding(.trailing, 5)
        .frame(height: 16)
        .background(Capsule().fill(badge.fill))
        .overlay(Capsule().strokeBorder(badge.ring, lineWidth: Look.hairline(displayScale)))
        .lookShadow(badge.shadow, in: Capsule())
        .accessibilityLabel(Text("\(rating) 星", comment: "星级值"))
    }
}

/// 顶部提示卡片（设计稿 .hint）：宽 430 / 480，圆角 22，左边 34 的图标块，标题 13 粗、正文 12，按钮 26 高
struct HintCardView: View {
    let card: HintCard
    let onPrimary: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: card == .shortcutsChanged ? "keyboard" : card == .cameraPreview ? "eye" : card == .whatsNew ? "sparkles" : "doc")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(card == .cameraPreview ? Theme.previewTag : .white)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.12)))
            VStack(alignment: .leading, spacing: 3) {
                title.font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                message
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    // 每张卡片一个按钮；「0.5 的新变化」只有「知道了」（v0.7 spec SM-25）
                    Button(action: onPrimary) { primaryTitle }
                        .buttonStyle(card.usesPrimaryButton ? AnyHintButtonStyle.primary : AnyHintButtonStyle.glass)
                }
                .padding(.top, 7)
            }
            .padding(.trailing, card.hasCloseButton ? 20 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 16))
        .frame(width: card == .shortcutsChanged || card == .whatsNew ? 480 : 430)
        // v0.8 第二轮：提示卡片和提示条同一种玻璃浮层（VP-11），圆角照旧 22
        .stateGlass(RoundedRectangle(cornerRadius: 22, style: .continuous), tint: Look.popupTint, shadow: Look.shadowMenu)
        .overlay(alignment: .topTrailing) {
            if card.hasCloseButton {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Theme.text2)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(10)
                .accessibilityLabel(Text("关闭"))
            }
        }
    }

    @ViewBuilder private var title: some View {
        switch card {
        case .shortcutsChanged: Text("快捷键有变化")
        case .sidecarCreated(let name, _), .videoSidecarCreated(let name): Text("已在旁边创建 \(name)", comment: "第一次为图片创建 .xmp 的提示；%@ 是小文件名")
        case .cameraPreview: Text("这张 RAW 显示的是相机预览图")
        case .whatsNew: Text("0.5 的新变化")
        }
    }

    @ViewBuilder private var message: some View {
        switch card {
        case .shortcutsChanged:
            // 方括号里的是键帽（设计稿 .hint .kc）。v0.8 KC-168：写这些动作现在排在前面的键，没有键写“未设置”；
            // “[0] 和 [1] 不再用来缩放”说的是 0.2 的旧键，不变
            KeycapText(Self.shortcutsChangedText(KeymapStore.shared.keymap, layout: KeymapStore.shared.layout))
        case .sidecarCreated(_, let isRaw):
            // RAW 多一句 Lightroom 的读取方法
            isRaw ? Text("照片本身不会被改动，星级记在这个同名的 .xmp 小文件里。Lightroom 里要用“元数据 › 从文件读取元数据”才会看到新星级。") : Text("照片本身不会被改动，星级记在这个同名的 .xmp 小文件里。")
        case .videoSidecarCreated:
            // 第一次给视频建星级小文件（VR-10）
            Text("视频本身不会被改动，星级记在旁边的 .xmp 小文件里。")
        case .cameraPreview:
            Text("macOS 暂时还不支持这台相机的 RAW，一览改为显示相机存在文件里的 JPEG 预览图。可以照常翻看、放大、评星和删除；要编辑，先“导出为 JPEG”。macOS 支持这台相机后会自动换成完整解码。")
        case .whatsNew:
            Text(verbatim: Self.whatsNewText(KeymapStore.shared.keymap, layout: KeymapStore.shared.layout))
        }
    }

    /// “快捷键有变化”卡片的正文（KC-168）：写这些动作现在排在前面的键，没有键写“未设置”；
    /// “[0] 和 [1] 不再用来缩放”说的是 0.2 的旧键，不变。方括号里的内容显示成键帽
    static func shortcutsChangedText(_ keymap: Keymap, layout: KeyLayout) -> String {
        let k = { (a: ShortcutAction) in keymap.primaryKey(for: a)?.label(in: layout) ?? ShortcutCatalog.unsetText }
        return String(localized: "数字键 [\(k(.rate1))]–[\(k(.rate5))] 现在用来评星，[\(k(.rateClear))] 清除星级。[0] 和 [1] 不再用来缩放：按 [\(k(.zoomToggle))] 在适应窗口和实际大小之间切换，[\(k(.zoomActual))] 实际大小，[\(k(.zoomFit))] 适应窗口。",
                      comment: "快捷键变化提示；方括号里的内容显示成键帽；各 %@ 依次是评 1 星、评 5 星、清除星级、适应窗口 ↔ 实际大小、实际大小、适应窗口现在的键")
    }

    /// “0.5 的新变化”卡片的正文（SM-T04）：G 写“画廊视图 ↔ 图标视图”现在的键（KC-168）
    static func whatsNewText(_ keymap: Keymap, layout: KeyLayout) -> String {
        let key = keymap.primaryKey(for: .viewToggleMode)?.label(in: layout) ?? ShortcutCatalog.unsetText
        return String(localized: "按 \(key) 切换到图标视图，一屏看很多张，可以选中多张一起删除或拷贝。在图片上点右键能直接操作。",
                      comment: "“0.5 的新变化”卡片（SM-T04）；%@ 是“画廊视图 ↔ 图标视图”现在的键（v0.8 KC-168）")
    }

    @ViewBuilder private var primaryTitle: some View {
        switch card {
        case .shortcutsChanged: Text("查看快捷键")
        case .sidecarCreated, .videoSidecarCreated, .cameraPreview, .whatsNew: Text("知道了")
        }
    }
}

/// 提示卡片里的小按钮：高 26，字 12（设计稿 .hint .btn）。v0.8 第二轮：主按钮是强调色胶囊，其余是次按钮（VP-37）
enum AnyHintButtonStyle: ButtonStyle {
    case glass, primary

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        switch self {
        case .primary:
            PrimaryCapsuleButtonStyle(height: 26, horizontalPadding: 12, fontSize: 12).makeBody(configuration: configuration)
        case .glass:
            SecondaryButtonStyle(height: 26, horizontalPadding: 12, fontSize: 12).makeBody(configuration: configuration)
        }
    }
}

/// 一段文字，方括号里的部分画成小键帽（设计稿 .hint .kc：最小宽 18，高 18，圆角 5，字 11）
struct KeycapText: View {
    let source: String
    /// 文字里的「·」画成浅灰（设计稿 .v1hint i：白 44%），铺满提示用
    var dimsDots = false
    /// 键帽的记号：平常是方括号；快捷键的确认框用私用区字符（键本身可能是 ⌘]）
    var open: Character = "["
    var close: Character = "]"
    @Environment(\.displayScale) private var scale

    init(_ source: String, dimsDots: Bool = false, open: Character = "[", close: Character = "]") {
        self.source = source
        self.dimsDots = dimsDots
        self.open = open
        self.close = close
    }

    var body: some View {
        Self.segments(source, open: open, close: close).reduce(Text(verbatim: "")) { text, segment in
            switch segment {
            case .plain(let s): text + plain(s)
            case .key(let k): text + Text(Image(nsImage: Self.keycap(k, scale: scale))).baselineOffset(-4)
            }
        }
    }

    private func plain(_ s: String) -> Text {
        guard dimsDots, s.contains("·") else { return Text(verbatim: s) }
        let parts = s.components(separatedBy: "·")
        return parts.dropFirst().reduce(Text(verbatim: parts[0])) { text, part in
            text + Text(verbatim: "·").foregroundColor(Theme.text3) + Text(verbatim: part)
        }
    }

    enum Segment: Equatable { case plain(String), key(String) }

    /// “按 [Z] 切换” → [.plain("按 "), .key("Z"), .plain(" 切换")]
    static func segments(_ source: String, open openMark: Character = "[", close closeMark: Character = "]") -> [Segment] {
        var out: [Segment] = []
        var rest = Substring(source)
        while let open = rest.firstIndex(of: openMark), let close = rest[open...].firstIndex(of: closeMark) {
            if open > rest.startIndex { out.append(.plain(String(rest[..<open]))) }
            out.append(.key(String(rest[rest.index(after: open)..<close])))
            rest = rest[rest.index(after: close)...]
        }
        if !rest.isEmpty { out.append(.plain(String(rest))) }
        return out
    }

    @MainActor
    private static func keycap(_ key: String, scale: CGFloat) -> NSImage {
        // 动作没有键时写的“未设置”画成虚线框、灰字、常规字重，和速查表一样（KC-168、KC-161，设计稿 .kc.unset）
        let unset = key == ShortcutCatalog.unsetText
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        let view = Text(verbatim: key)
            .font(.system(size: 11, weight: unset ? .regular : .medium))
            .foregroundStyle(unset ? Theme.text3 : .white)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18, maxHeight: 18)
            .background(shape.fill(unset ? Color.clear : Color.white.opacity(0.1)))
            .overlay {
                if unset {
                    shape.strokeBorder(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 1, dash: [2.5, 2]))
                } else {
                    shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                }
            }
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = max(scale, 2)
        return renderer.nsImage ?? NSImage()
    }
}

extension HintCard {
    /// 右上角有关闭叉的卡片（设计稿：快捷键变化、相机预览图说明）
    var hasCloseButton: Bool {
        switch self {
        case .shortcutsChanged, .cameraPreview, .whatsNew: true
        case .sidecarCreated, .videoSidecarCreated: false
        }
    }

    /// 按钮是白底的主按钮（只有「知道了」一个动作的 .xmp 说明）
    var usesPrimaryButton: Bool {
        switch self {
        case .sidecarCreated, .videoSidecarCreated: true
        default: false
        }
    }
}
