import SwiftUI

/// 分隔线（VA5-97）：横线粗 1，竖线 1 × 16。浮在照片上的控制条里用 `overPhoto`。读屏跳过。
struct YilanDivider: View {
    var axis = Axis.horizontal
    var overPhoto = false
    /// 竖线的长；nil 时跟着旁边的内容
    var length: CGFloat? = 16
    private var contrast = ViewerContrast()

    init(axis: Axis = .horizontal, overPhoto: Bool = false, length: CGFloat? = 16) {
        self.length = length
        self.axis = axis
        self.overPhoto = overPhoto
    }

    var body: some View {
        Rectangle()
            .fill(contrast.increased ? YilanColor.dividerHighContrast : overPhoto ? YilanColor.dividerOverPhoto : YilanColor.divider)
            .frame(width: axis == .vertical ? 1 : nil, height: axis == .vertical ? length : 1)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// 小标签（VA5-94）：文件类型、版本号、“新”、提醒。能点的只有调用处另外传底色的那两种。
struct YilanTag: View {
    enum Size { case small, large }
    enum Tone { case plain, new, warning }

    let text: String
    var tone = Tone.plain
    var size = Size.small
    /// 上下对齐时用固定宽
    var width: CGFloat?
    /// 能点的标签自己给悬停、按下的底和描边
    var fill: Color?
    var stroke: Color?
    var textColor: Color?
    /// 名字后面的小叉
    var closes = false

    private var radius: CGFloat { size == .small ? 5 : 6 }

    private var defaults: (fill: Color, text: Color) {
        switch tone {
        case .plain: (.white.opacity(0.14), .white)
        case .new: (YilanColor.selection, YilanColor.selectionLabel)
        case .warning: (YilanColor.warning.opacity(0.16), Theme.previewTag)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        HStack(spacing: 5) {
            Text(verbatim: text).monospacedDigit()
            if closes { Image(systemName: "xmark").font(.system(size: 7, weight: .bold)).opacity(Look.peekChipGlyphOpacity) }
        }
        .font(.system(size: size == .small ? 10.5 : 11.5, weight: .semibold))
        .foregroundStyle(textColor ?? defaults.text)
        .lineLimit(1)
        .padding(.horizontal, width == nil ? (size == .small ? 6 : 7) : 0)
        .frame(width: width, height: size == .small ? 16 : 20)
        .background(shape.fill(fill ?? defaults.fill))
        .overlay { if let stroke { shape.strokeBorder(stroke, lineWidth: 1) } }
        .contentShape(shape)
        .fixedSize()
    }
}

/// 文字链接按钮（VA5-94）：平时没有底，悬停和按下才有。文字和旁边的内容对齐，底往外多出 6。
struct YilanLinkButton: View {
    let title: String
    var symbol: String?
    let action: () -> Void

    init(_ title: String, symbol: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).accessibilityHidden(true) }
                Text(verbatim: title)
            }
            .font(.system(size: YilanMetrics.smallLabelSize, weight: .medium))
            .foregroundStyle(YilanColor.link)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(height: 24)
            .contentShape(RoundedRectangle(cornerRadius: YilanMetrics.compactMenuRadius, style: .continuous))
        }
        .buttonStyle(YilanItemStyle(inset: 0, radius: YilanMetrics.compactMenuRadius))
        .fixedSize()
        .padding(.horizontal, -6)
    }
}

/// 圆形播放键（VA5-95）。旁边已有玉青主按钮时用 `quiet`。
struct YilanPlayButton: View {
    let playing: Bool
    let label: String
    var help: String?
    var quiet = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: YilanMetrics.iconSize, weight: .semibold))
                // 三角形的重心偏左，右移一点看起来才居中
                .offset(x: playing ? 0 : 1)
                .frame(width: YilanMetrics.playbackHeight, height: YilanMetrics.playbackHeight)
        }
        .buttonStyle(YilanPlayStyle(quiet: quiet))
        .help(Text(verbatim: help ?? label))
        .accessibilityLabel(Text(verbatim: label))
    }
}

private struct YilanPlayStyle: ButtonStyle {
    let quiet: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    private var contrast = ViewerContrast()

    init(quiet: Bool) { self.quiet = quiet }

    func makeBody(configuration: Configuration) -> some View {
        let hovered = hovering && enabled
        configuration.label
            .foregroundStyle(quiet ? .white : YilanColor.onPrimary)
            .background {
                if quiet {
                    Circle().fill(configuration.isPressed ? YilanColor.playPressed : hovered ? YilanColor.playHover : YilanColor.playFill)
                        .overlay { if contrast.increased { Circle().strokeBorder(contrast.outline) } }
                } else {
                    Circle().fill(YilanColor.primaryFill(pressed: configuration.isPressed, hovering: hovered, contrast: contrast.increased))
                }
            }
            .contentShape(Circle())
            .contentShape(.focusEffect, Circle())
            .opacity(enabled ? 1 : Look.disabledOpacity)
            .onHover { hovering = $0 }
    }
}

/// 行内提示（VA5-96）：跟在出问题的那一项下面。出错和提醒一定带图标，不只靠颜色。
struct YilanInlineNote<Trailing: View>: View {
    enum Tone: Equatable {
        case error, warning
        /// 只是说明，图标可以换、可以没有
        case info(symbol: String?)
    }

    let text: String
    let tone: Tone
    @ViewBuilder let trailing: () -> Trailing

    init(_ text: String, tone: Tone, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.text = text
        self.tone = tone
        self.trailing = trailing
    }

    private var color: Color {
        switch tone {
        case .error: YilanColor.error
        case .warning: YilanColor.warning
        case .info: YilanColor.textSecondary
        }
    }

    private var symbol: String? {
        switch tone {
        case .error: "exclamationmark.circle"
        case .warning: "exclamationmark.triangle"
        case .info(let symbol): symbol
        }
    }

    /// 出错的先读“错误”
    var spoken: String { tone == .error ? String(localized: "错误") + String(localized: "，") + text : text }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .medium)).frame(width: 14, height: 16)
                }
                Text(verbatim: text)
                    .font(.system(size: YilanMetrics.captionSize))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 16)
            }
            .foregroundStyle(color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: spoken))
            trailing()
        }
        .onAppear(perform: announce)
        .onChange(of: text) { announce() }
        .onChange(of: tone) { announce() }
    }

    /// 一直在那里的说明不打断读屏
    private func announce() {
        if case .info = tone { return }
        var message = AttributedString(spoken)
        message.accessibilitySpeechAnnouncementPriority = tone == .error ? .high : .default
        AccessibilityNotification.Announcement(message).post()
    }
}
