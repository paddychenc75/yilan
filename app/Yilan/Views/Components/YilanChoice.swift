import SwiftUI

/// 业务值直接绑定系统分段选择器。选中、焦点、键盘和动效均交给系统。
struct YilanSegments<Value: Hashable>: View {
    let label: String
    let options: [Value]
    @Binding var selection: Value
    private let minimumHeight: CGFloat
    let title: (Value) -> String
    private let symbol: ((Value) -> String)?
    private let showsLabel: Bool

    init(_ label: String, options: [Value], selection: Binding<Value>,
         minimumHeight: CGFloat = YilanMetrics.row, showsLabel: Bool = false,
         symbol: ((Value) -> String)? = nil, title: @escaping (Value) -> String) {
        self.label = label
        self.options = options
        _selection = selection
        self.minimumHeight = minimumHeight
        self.symbol = symbol
        self.showsLabel = showsLabel
        self.title = title
    }

    var body: some View {
        let picker = Picker(selection: $selection) {
            ForEach(options, id: \.self) { option in
                if let symbol {
                    Image(systemName: symbol(option)).accessibilityLabel(Text(verbatim: title(option))).tag(option)
                } else {
                    Text(verbatim: title(option)).tag(option)
                }
            }
        } label: {
            Text(verbatim: label)
        }
        .pickerStyle(.segmented)
        .tint(YilanColor.control)
        if showsLabel { picker.frame(minHeight: minimumHeight) }
        else { picker.labelsHidden().frame(maxWidth: .infinity, minHeight: minimumHeight) }
    }
}

// macOS 26 起仅拉伸外框仍会按文字宽度绘制，给系统分段本身传入可伸展尺寸。
extension YilanSegments {
    @ViewBuilder func fillingRow() -> some View {
        if #available(macOS 26.0, *) { buttonSizing(.flexible) }
        else { self }
    }
}

/// 使用稳定的业务值作选项标识，标题可本地化，也可以重名。菜单项的勾选由系统绘制。
struct YilanMenuPicker<Value: Hashable>: View {
    let label: String
    let options: [Value]
    @Binding var selection: Value
    let inline: Bool
    let title: (Value) -> String

    init(_ label: String, options: [Value], selection: Binding<Value>,
         inline: Bool = true, title: @escaping (Value) -> String) {
        self.label = label
        self.options = options
        _selection = selection
        self.inline = inline
        self.title = title
    }

    var body: some View {
        let picker = Picker(selection: $selection) {
            ForEach(options, id: \.self) { option in
                Text(verbatim: title(option)).tag(option)
            }
        } label: { Text(verbatim: label) }
        if inline {
            picker.pickerStyle(.inline).tint(YilanColor.control).labelsHidden()
        } else {
            picker.pickerStyle(.menu)
        }
    }
}

/// 选项行的样子（VA5-91）：图标、名字、数值、快捷键、勾。勾的位置始终留着，选没选都不动。
/// 悬停和键盘落点由外面告诉它，按钮本身用 `YilanChoiceRow` 或 `YilanOptionList`。
struct YilanChoiceLabel: View {
    static let leading: CGFloat = 12
    static let trailing: CGFloat = 10
    static let gap: CGFloat = 8
    static let check: CGFloat = 16
    static let detailSize: CGFloat = 11

    let title: String
    var detail: String?
    var symbol: String?
    var value: String?
    var shortcut: String?
    var selected = false
    var height: CGFloat = YilanMetrics.action
    var isFile = false
    var lit = false
    var ringed = false
    /// 和没有图标的行混排时，图标靠左，和上面的文字对齐
    var iconLeads = false
    private var display = ViewerContrast()

    init(title: String, detail: String? = nil, symbol: String? = nil, value: String? = nil, shortcut: String? = nil,
         selected: Bool = false, height: CGFloat = YilanMetrics.action, isFile: Bool = false, lit: Bool = false, ringed: Bool = false, iconLeads: Bool = false) {
        self.iconLeads = iconLeads
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.value = value
        self.shortcut = shortcut
        self.selected = selected
        self.height = height
        self.isFile = isFile
        self.lit = lit
        self.ringed = ringed
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: YilanMetrics.choiceRadius, style: .continuous)
        HStack(spacing: Self.gap) {
            if let symbol { Image(systemName: symbol).font(.system(size: YilanMetrics.labelSize, weight: .medium)).frame(width: iconLeads ? 13 : 20, alignment: iconLeads ? .leading : .center) }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.system(size: YilanMetrics.labelSize, weight: selected ? .semibold : .medium)).monospacedDigit()
                    .lineLimit(1).truncationMode(isFile ? .middle : .tail)
                if let detail {
                    Text(verbatim: detail).font(.system(size: Self.detailSize)).lineLimit(1).foregroundStyle(YilanColor.textSecondary)
                }
            }
            Spacer(minLength: 0)
            Group {
                if let value { Text(verbatim: value).foregroundStyle(YilanColor.textSecondary).fixedSize() }
                if let shortcut { Text(verbatim: shortcut).foregroundStyle(YilanColor.textTertiary).fixedSize().frame(minWidth: 30, alignment: .trailing) }
            }
            .font(.system(size: YilanMetrics.smallLabelSize)).monospacedDigit()
            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                .frame(width: Self.check, height: Self.check)
                .opacity(selected ? 1 : 0)
                .accessibilityHidden(true)
        }
        .foregroundStyle(selected ? YilanColor.selectionLabel : YilanColor.textPrimary)
        .padding(.leading, Self.leading).padding(.trailing, Self.trailing)
        .frame(height: height)
        .background(shape.fill(lit ? (display.solid ? Color.white.opacity(0.18) : YilanColor.hover) : .clear))
        .overlay { if ringed || (lit && display.markSelection) { shape.strokeBorder(YilanColor.focus.opacity(0.67)) } }
        .contentShape(Rectangle())
    }
}

/// 面板里的一行选项。
struct YilanChoiceRow: View {
    let title: String
    var detail: String?
    var symbol: String?
    var value: String?
    var shortcut: String?
    var selected = false
    var height: CGFloat = YilanMetrics.action
    let action: () -> Void

    var body: some View {
        Button(action: action) { Color.clear }
            .buttonStyle(YilanChoiceStyle { lit, ringed in
                YilanChoiceLabel(title: title, detail: detail, symbol: symbol, value: value, shortcut: shortcut,
                                 selected: selected, height: height, lit: lit, ringed: ringed)
            })
            .focusEffectDisabled()
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(Text(verbatim: [value, detail].compactMap { $0 }.joined(separator: " ")))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 键盘落在这一行时画在里面，行挨得近，外圈会碰到
private struct YilanChoiceStyle: ButtonStyle {
    let label: (_ lit: Bool, _ ringed: Bool) -> YilanChoiceLabel
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    @State private var hovering = false

    init(label: @escaping (Bool, Bool) -> YilanChoiceLabel) { self.label = label }

    func makeBody(configuration: Configuration) -> some View {
        label(enabled && (hovering || focused || configuration.isPressed), enabled && focused)
            .opacity(enabled ? 1 : Look.disabledOpacity)
            .onHover { hovering = $0 }
    }
}

struct YilanIconButton: View {
    let symbol: String
    let label: String
    var hint: String?
    var selected = false
    var diameter: CGFloat = YilanMetrics.row
    var glyph: CGFloat = YilanMetrics.iconSize
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: glyph, weight: .medium))
                .foregroundStyle(selected ? Look.jade : Look.paper)
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
        }
        .buttonStyle(YilanItemStyle(selected: selected, inset: diameter < 30 ? 0 : YilanMetrics.itemInset, circular: true))
        .help(Text(verbatim: hint ?? label))
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 面板、提示卡右上角的关闭键：24 的圆，图形 13。关闭以外的说法（例如“取消导出”）由调用处给 `label`。
struct YilanCloseButton: View {
    var label = String(localized: "关闭")
    var hint: String?
    let action: () -> Void

    var body: some View {
        YilanIconButton(symbol: "xmark", label: label, hint: hint, diameter: 24, glyph: 13, action: action)
    }
}

/// 小号清除键（VA5-85）：清掉框里的字、一个条件、一个标签。画出来 16，能点 24；标签上画 14，能点 18 × 22。
/// 没有可清的内容时不放它。清完把焦点还给输入框由调用方做。
struct YilanClearButton: View {
    let label: String
    var hint: String?
    var size: CGFloat = 16
    var hit = CGSize(width: 24, height: 24)
    var tint: Color = YilanColor.textPrimary
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.system(size: 7, weight: .bold)) }
            .buttonStyle(YilanClearStyle(size: size, hit: hit, tint: tint))
            .help(Text(verbatim: hint ?? label))
            .accessibilityLabel(Text(verbatim: label))
    }
}

private struct YilanClearStyle: ButtonStyle {
    let size: CGFloat
    let hit: CGSize
    let tint: Color
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    private var contrast = ViewerContrast()

    init(size: CGFloat, hit: CGSize, tint: Color) {
        self.size = size
        self.hit = hit
        self.tint = tint
    }

    func makeBody(configuration: Configuration) -> some View {
        let strong = contrast.increased || configuration.isPressed
        let opacity = contrast.increased ? 1 : configuration.isPressed ? 0.7 : hovering && enabled ? 0.42 : 0.2
        configuration.label
            .foregroundStyle(strong ? YilanColor.onPrimary : tint)
            .frame(width: size, height: size)
            .background(Circle().fill(tint.opacity(opacity)))
            .contentShape(.focusEffect, Circle())
            .frame(width: hit.width, height: hit.height)
            .contentShape(.interaction, Rectangle())
            .opacity(enabled ? 1 : Look.disabledOpacity)
            .onHover { hovering = $0 }
    }
}

/// 设置行里的小号下拉。`label` 给读屏用，和行上的名字相同。
struct YilanCompactMenu<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(Value, LocalizedStringResource)]

    var body: some View {
        YilanDropdown(label, options: options.map(\.0), selection: $selection) { value in
            options.first { $0.0 == value }.map { String(localized: $0.1) } ?? ""
        }
    }
}

/// 设置行只负责紧凑尺寸和文案，本身不管理选中状态。
struct YilanCompactSegments<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(Value, LocalizedStringResource)]

    var body: some View {
        YilanSegments(label, options: options.map(\.0), selection: $selection, minimumHeight: 0) { value in
            options.first { $0.0 == value }.map { String(localized: $0.1) } ?? ""
        }
        .controlSize(.small)
        .fixedSize()
    }
}

/// 带说明的单选行。状态由外层决定，整行触发一个动作。
struct YilanRadioRow: View {
    let title: LocalizedStringKey
    let note: LocalizedStringKey
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: YilanMetrics.choiceGap) {
                Circle()
                    .fill(selected ? YilanColor.selectionLabel : YilanColor.hover)
                    .overlay(Circle().strokeBorder(Color.white.opacity(selected ? 0 : 0.25), lineWidth: 1))
                    .overlay(Circle().fill(YilanColor.onPrimary).frame(width: 6, height: 6).opacity(selected ? 1 : 0))
                    .frame(width: 16, height: 16)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: YilanMetrics.labelSize)).foregroundStyle(.white)
                    Text(note).font(.system(size: YilanMetrics.captionSize)).foregroundStyle(YilanColor.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(YilanItemStyle(inset: 4, radius: 8))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
