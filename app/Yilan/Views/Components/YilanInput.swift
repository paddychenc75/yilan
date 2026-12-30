import SwiftUI

/// 侧栏与设置直接绑定各自的焦点。保留系统编辑、外层 onSubmit 以及窗口现有的 Esc 路由。
struct YilanSearchField: View {
    enum Placement {
        case standalone
        case sidebar(FocusState<Bool>.Binding)
        case settings(FocusState<Bool>.Binding)
    }

    @Binding var text: String
    let prompt: String
    let placement: Placement
    @Environment(\.isEnabled) private var enabled
    @Environment(\.displayScale) private var scale
    @FocusState private var focus: Part?
    private var contrast = ViewerContrast()

    enum Part: Hashable { case field, clear }

    init(text: Binding<String>, prompt: String, placement: Placement = .standalone) {
        _text = text
        self.prompt = prompt
        self.placement = placement
    }

    /// 独立搜索框清空后保留焦点，空框按 Esc 才交还焦点。
    static func clear(_ query: Binding<String>) -> Part? {
        guard !query.wrappedValue.isEmpty else { return nil }
        query.wrappedValue = ""
        return .field
    }

    private var placeholder: Text? {
        guard case .standalone = placement else { return nil }
        return Text(verbatim: prompt).foregroundColor(contrast.increased ? .primary : .secondary)
    }

    @ViewBuilder var body: some View {
        let magnifier = Image(systemName: "magnifyingglass").accessibilityHidden(true)
        let hint = placeholder
        let editor = TextField(hint == nil ? prompt : "", text: $text, prompt: hint).textFieldStyle(.plain)
        switch placement {
        case .sidebar(let searching):
            HStack(spacing: YilanMetrics.fieldGap) {
                magnifier.foregroundStyle(.secondary)
                editor.focused(searching)
                if !text.isEmpty {
                    clearButton(searching)
                }
            }
            .padding(.leading, YilanMetrics.fieldInset).padding(.trailing, text.isEmpty ? YilanMetrics.fieldInset : 4).frame(height: 31)
            .background(RoundedRectangle(cornerRadius: YilanMetrics.fieldRadius).fill(Look.fillHover))
            .overlay {
                RoundedRectangle(cornerRadius: YilanMetrics.fieldRadius)
                    .strokeBorder(searching.wrappedValue ? Look.focusRing : Look.separator,
                                  lineWidth: searching.wrappedValue ? 2 : Look.hairline(scale))
            }
        case .settings(let searching):
            HStack(spacing: YilanMetrics.fieldGap) {
                magnifier.font(.system(size: 12)).foregroundStyle(.secondary)
                editor.font(.system(size: YilanMetrics.compactLabelSize)).focused(searching).focusEffectDisabled()
                if !text.isEmpty { clearButton(searching) }
            }
            .padding(.leading, YilanMetrics.fieldInset).padding(.trailing, text.isEmpty ? YilanMetrics.fieldInset : 2).frame(height: 28)
            .modifier(YilanFieldSurface(radius: YilanMetrics.fieldRadius, focused: searching.wrappedValue))
        case .standalone:
            standalone(editor: editor, magnifier: magnifier)
        }
    }

    private func clearButton(_ searching: FocusState<Bool>.Binding) -> some View {
        YilanClearButton(label: String(localized: "清除查找")) {
            text = ""
            searching.wrappedValue = true
        }
    }

    private func standalone(editor: some View, magnifier: some View) -> some View {
        let editing = enabled && focus != nil
        let tint = contrast.increased ? Color.primary : .secondary
        return HStack(spacing: YilanMetrics.fieldGap) {
            magnifier
                .font(.system(size: YilanMetrics.labelSize, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 16)
                .allowsHitTesting(false)
            editor
                .focused($focus, equals: .field)
                .accessibilityLabel(Text(verbatim: prompt))
                .frame(minWidth: 0, maxWidth: .infinity)
            if !text.isEmpty && enabled {
                YilanClearButton(label: String(localized: "清除查找")) { focus = Self.clear($text) }
                    .focused($focus, equals: .clear)
            }
        }
        .font(.system(size: YilanMetrics.labelSize))
        .padding(.leading, YilanMetrics.fieldInset)
        .padding(.trailing, text.isEmpty || !enabled ? YilanMetrics.fieldInset : 4)
        .frame(height: YilanMetrics.row)
        .background {
            // 在内边距、放大镜上也能进入编辑，不抢文本本身的双击和拖选。
            Color.clear.contentShape(Rectangle()).onTapGesture { if enabled { focus = .field } }
        }
        .modifier(YilanFieldSurface(radius: YilanMetrics.fieldRadius, focused: editing))
        .onExitCommand {
            guard enabled, focus != nil else { return }
            focus = Self.clear($text)
        }
        .onChange(of: enabled) { if !enabled { focus = nil } }
    }
}

/// 沿用原始配置，混合值、键盘、禁用和辅助功能都由系统控件处理。
struct YilanToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .controlSize(.small)
            .modifier(YilanToggleRow(minWidth: 32))
    }
}

struct YilanCheckboxStyle: ToggleStyle {
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.checkbox)
            .modifier(YilanToggleRow(minWidth: 16, compact: compact))
    }
}

/// 只设最小尺寸，不压缩系统外观或裁切键盘焦点环。
private struct YilanToggleRow: ViewModifier {
    let minWidth: CGFloat
    var compact = false
    @Environment(\.labelsVisibility) private var visibility

    func body(content: Content) -> some View {
        content
            .font(.system(size: YilanMetrics.labelSize))
            .tint(Look.accent)
            .frame(minWidth: minWidth, minHeight: visibility == .hidden || compact ? 20 : YilanMetrics.row)
            .contentShape(Rectangle())
    }
}

/// 共用搜索和目录输入框的底色与焦点。焦点圈画在布局之外，校验失败优先显示红圈。
struct YilanFieldSurface: ViewModifier {
    let radius: CGFloat
    let focused: Bool
    var invalid = false
    var backgroundAlpha: Double = 0.30
    @Environment(\.colorScheme) private var scheme
    private var contrast = ViewerContrast()

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let border = (dark ? Color.white : .black).opacity(contrast.increased ? 0.65 : 0.16)
        let fill = dark ? Color.black.opacity(contrast.solid ? 1 : backgroundAlpha) : Color.white
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .foregroundStyle(.primary)
            .background(shape.fill(fill))
            .overlay {
                shape.strokeBorder(border).allowsHitTesting(false)
                if invalid || focused {
                    RoundedRectangle(cornerRadius: radius + YilanMetrics.fieldFocusWidth, style: .continuous)
                        .strokeBorder((invalid ? Theme.danger : YilanColor.focus).opacity(contrast.increased ? 1 : 0.55),
                                      lineWidth: YilanMetrics.fieldFocusWidth)
                        .padding(-YilanMetrics.fieldFocusWidth)
                        .allowsHitTesting(false)
                }
            }
    }
}
