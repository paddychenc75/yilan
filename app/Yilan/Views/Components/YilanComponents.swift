import SwiftUI

/// 业务视图只声明用途。相同密度的控件在这里一起调整，不固定系统控件自身的绘制高度。
enum YilanMetrics {
    static let row: CGFloat = 32
    static let action: CGFloat = 34
    static let actionWidth: CGFloat = 72
    /// 带第二行说明的选项行；倍速菜单的行
    static let detailedChoice: CGFloat = 48
    static let compactChoice: CGFloat = 28
    /// 小图标按钮能点的最小范围，图形再小也不低于它
    static let smallHit: CGFloat = 28

    static let labelSize: CGFloat = 13
    static let compactLabelSize: CGFloat = 12.5
    static let smallLabelSize: CGFloat = 12
    static let captionSize: CGFloat = 11.5
    static let iconSize: CGFloat = 15

    static let playbackHeight: CGFloat = 36
    static let playbackIconSlot: CGFloat = 16
    static let playbackGlyph: CGFloat = 14

    static let fieldRadius: CGFloat = 9
    static let panelRadius: CGFloat = 22
    static let choiceRadius: CGFloat = 10
    static let compactMenuRadius: CGFloat = 7
    static let thumbnailRadius: CGFloat = 7

    static let fieldInset: CGFloat = 9
    static let fieldGap: CGFloat = 6
    static let fieldFocusWidth: CGFloat = 3
    static let choiceInset: CGFloat = 10
    static let choiceGap: CGFloat = 10
    /// 反馈层向内收，命中范围保持原尺寸。
    static let itemInset: CGFloat = 2

    static let feedbackDuration: TimeInterval = 0.12
    static let coverExpandDuration: TimeInterval = 0.20
    static let coverCollapseDuration: TimeInterval = 0.16
}

/// 同一次交互只绘制一层反馈。按下或禁用时，不再在悬停底上累加透明度。
enum YilanControlState: Equatable {
    case idle, hovered, pressed, selected, disabled

    init(enabled: Bool, pressed: Bool, selected: Bool, hovering: Bool) {
        if !enabled { self = .disabled }
        else if pressed { self = .pressed }
        else if selected { self = .selected }
        else { self = hovering ? .hovered : .idle }
    }

    var itemFill: Color {
        fill(resting: .clear)
    }

    /// 有常驻底色的播放键悬停时也要提亮。反馈替换底色，避免重复叠加。
    func fill(resting: Color) -> Color {
        switch self {
        case .disabled, .idle: resting
        case .hovered: resting == .clear ? Look.fillHover : YilanColor.hoverOnFill
        case .pressed: Look.fillPress
        case .selected: Look.itemSelected
        }
    }
}

/// 工具、菜单、分段和图标。形状仅负责绘制，保留调用处原有的命中范围和键盘焦点。
struct YilanItemStyle: ButtonStyle {
    var selected = false
    var inset: CGFloat = YilanMetrics.itemInset
    var radius: CGFloat?
    /// 纯图标反馈取短边居中画圆，保留工具条给按钮分配的整块热区。
    var circular = false
    var restingFill = Color.clear
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlActiveState) private var window
    @State private var hovered = false
    @ViewerReduceMotion private var reduced
    private var contrast = ViewerContrast()

    func makeBody(configuration: Configuration) -> some View {
        let state = YilanControlState(enabled: enabled, pressed: configuration.isPressed,
                                      selected: selected, hovering: hovered && window != .inactive)
        let fill = state == .selected && window == .inactive ? Look.fillButton : state.fill(resting: restingFill)
        return configuration.label
            .background {
                Group {
                    if circular {
                        feedback(Circle(), fill: fill, state: state)
                    } else {
                        feedback(RoundedRectangle(cornerRadius: radius ?? 100, style: radius == nil ? .circular : .continuous),
                                 fill: fill, state: state)
                    }
                }
                    .padding(inset)
                    .allowsHitTesting(false)
                    .animation(reduced || !enabled || state == .pressed ? nil : .easeOut(duration: YilanMetrics.feedbackDuration),
                               value: state)
            }
            .opacity(enabled ? 1 : Look.disabledOpacity)
            .onHover { hovered = enabled && $0 }
            .onChange(of: enabled) { if !enabled { hovered = false } }
    }
    private func feedback<S: InsettableShape>(_ shape: S, fill: Color, state: YilanControlState) -> some View {
        shape.fill(fill)
            .overlay {
                if state == .selected || (contrast.increased && state != .idle && state != .disabled) {
                    shape.strokeBorder(contrast.markSelection ? contrast.outline : Look.itemRim)
                }
            }
    }
}

/// 系统 Label 的文字基线会随符号的上下留白移动，甚至把同排胶囊撑高。
/// 用相同高度的图文行，图标和文字各自按中心对齐；纯文字按钮仍使用原生排版。
private struct ActionLabelStyle: LabelStyle {
    let fontSize: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        let slot = YilanMetrics.iconSize * fontSize / YilanMetrics.labelSize
        HStack(alignment: .center, spacing: 8) {
            configuration.icon.frame(width: slot, height: slot)
            configuration.title
        }
        .frame(height: ceil(slot) + 1)
    }
}

/// 窗口动作只声明角色与布局。系统处理按压、默认键、焦点和辅助功能。
struct YilanActionStyle: PrimitiveButtonStyle {
    enum Role { case primary, secondary, destructive, accent }
    let role: Role
    let height, minWidth, horizontalPadding, fontSize: CGFloat
    let expand: Bool
    @Environment(\.appearsActive) private var active
    @Environment(\.isEnabled) private var enabled
    private var contrast = ViewerContrast()

    init(_ role: Role, height: CGFloat = YilanMetrics.action, minWidth: CGFloat = YilanMetrics.actionWidth,
         horizontalPadding: CGFloat = 15, fontSize: CGFloat = YilanMetrics.labelSize, expand: Bool = false) {
        self.role = role
        self.height = height
        self.minWidth = minWidth
        self.horizontalPadding = horizontalPadding
        self.fontSize = fontSize
        self.expand = expand
    }

    private var size: ControlSize {
        if height < 26 { return .small }
        return height >= 32 ? .large : .regular
    }

    @ViewBuilder private func styled(_ configuration: Configuration) -> some View {
        let button = Button(role: role == .destructive ? .destructive : configuration.role) {
            configuration.trigger()
        } label: {
            configuration.label
                .labelStyle(ActionLabelStyle(fontSize: fontSize))
                .font(.system(size: fontSize, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.88)
                .frame(minWidth: max(0, minWidth - 2 * horizontalPadding), maxWidth: expand ? .infinity : nil)
        }
        switch role {
        // 主窗口的玉青主色会让系统把灰底按钮的字也染成玉青，和主按钮分不开（VA5-98）。
        case .secondary: button.buttonStyle(.bordered).tint(nil as Color?)
        case .primary, .accent:
            button.buttonStyle(.borderedProminent)
                .tint(contrast.increased ? YilanColor.actionPrimaryHighContrast : YilanColor.actionPrimary)
                // 系统收起主色底时，文字也要回到随外观变化的前景色。
                .foregroundStyle(YilanColor.primaryLabel(active: active, enabled: enabled))
        case .destructive:
            button.buttonStyle(.borderedProminent).tint(YilanColor.actionDestructive)
        }
    }

    @ViewBuilder func makeBody(configuration: Configuration) -> some View {
        // 播放键的标签本身已占满槽位，避免系统文字按钮再添加水平内距。
        if horizontalPadding == 0 && (role == .primary || role == .accent) {
            Button(configuration).buttonStyle(.plain)
                .foregroundStyle(Look.ink)
                .background(Capsule().fill(contrast.increased ? Look.porcelain : YilanColor.actionPrimary))
        } else {
            styled(configuration)
                .controlSize(size)
                .buttonBorderShape(.capsule)
                .frame(minWidth: minWidth, maxWidth: expand ? .infinity : nil)
                .frame(height: height)
        }
    }
}

/// 面板仅管理容器材质。内容尺寸、当前选择与业务动作由调用方持有。
struct YilanPanel: ViewModifier {
    var radius: CGFloat = YilanMetrics.panelRadius
    private var contrast = ViewerContrast()

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if contrast.solid { shape.fill(contrast.panelBase) }
                else { shape.fill(.regularMaterial) }
            }
            .overlay(shape.strokeBorder(contrast.solid ? contrast.outline : Look.itemRim).allowsHitTesting(false))
            .shadow(color: Look.panelShade, radius: 28, y: 12)
    }
}

extension YilanActionStyle {
    /// 带托盘的箭头字形底部比文字中心低一个 Retina 像素。只校正图形，不移动文字、焦点或热区。
    static func label(_ title: LocalizedStringKey, symbol: String) -> some View {
        let tray = symbol == "square.and.arrow.up" || symbol == "square.and.arrow.down"
        return Label { Text(title) } icon: {
            Image(systemName: symbol).resizable().scaledToFit()
                .offset(y: tray ? -0.5 : 0)
                .accessibilityHidden(true)
        }
    }

    /// 设置行按文案宽度布局，让出右侧文件夹和应用名称的空间。
    static func settings(_ role: Role = .secondary, height: CGFloat = 26, fontSize: CGFloat = YilanMetrics.smallLabelSize) -> Self {
        Self(role, height: height, minWidth: 0, horizontalPadding: 13, fontSize: fontSize)
    }

    static func recording(_ role: Role = .secondary) -> Self {
        Self(role, height: 22, minWidth: 0, horizontalPadding: 9, fontSize: YilanMetrics.captionSize)
    }

    static func hint(_ role: Role) -> Self {
        Self(role, height: 26, minWidth: 0, horizontalPadding: 12, fontSize: YilanMetrics.smallLabelSize)
    }

    static func confirmation(_ role: Role) -> Self {
        Self(role, height: 32)
    }
}
