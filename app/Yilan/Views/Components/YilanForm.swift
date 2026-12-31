import SwiftUI

/// 文本、键盘提交、选择范围和输入法由原生编辑器处理。外层提供容器与校验规则。
struct YilanTextField: View {
    let label: LocalizedStringKey
    @Binding var text: String

    init(_ label: LocalizedStringKey, text: Binding<String>) {
        self.label = label
        _text = text
    }

    var body: some View {
        TextField(label, text: $text).textFieldStyle(.plain)
    }
}

/// 量纲、舍入和持久化由提供绑定的一侧决定。拖动与键盘共用一个值。
struct YilanSlider: View {
    let label: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>

    init(_ label: LocalizedStringKey, value: Binding<Double>, in range: ClosedRange<Double>) {
        self.label = label
        _value = value
        self.range = range
    }

    var body: some View {
        Slider(value: $value, in: range) { Text(label) }
            .labelsHidden()
            .tint(YilanColor.control)
            .accessibilityLabel(Text(label))
    }
}

/// 用于旁边已经展示标题的设置行，保留同一标题作为开关的读屏名称。
struct YilanSwitch: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool

    var body: some View {
        Toggle(title, isOn: $isOn)
            .toggleStyle(YilanToggleStyle())
            .labelsHidden()
            .frame(minWidth: 38, minHeight: 22)
    }
}
