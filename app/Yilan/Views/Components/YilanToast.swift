import SwiftUI

/// 提示条共用的尺寸和字号（VA5-75）。一行时高 34、两端全圆，折行时高随文字、圆角 20。
enum YilanToast {
    static let height: CGFloat = 34
    static let inset: CGFloat = 16
    static let fontSize: CGFloat = YilanMetrics.smallLabelSize
    /// 折行的提示右边放按钮时的内距
    static let wrappedTrailing: CGFloat = 12
}

/// 提示条的底。平时是玻璃，警告条（`solid`）是深色实底，压在亮照片上也看得清。
struct YilanToastSurface: ViewModifier {
    var solid = false
    private var display = ViewerContrast()

    init(solid: Bool = false) { self.solid = solid }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Look.toastRadius, style: .continuous)
        if solid || display.solid {
            content
                .background(shape.fill(display.solid ? display.panelBase : Look.toastSolid))
                .overlay(shape.strokeBorder(display.solid ? display.outline : Look.glassStroke, lineWidth: Look.glassStrokeWidth)
                    .allowsHitTesting(false))
                .lookShadow(Look.shadowMenu, in: shape)
        } else {
            content.stateGlass(shape, tint: Look.popupTint, shadow: Look.shadowMenu)
        }
    }
}

/// 一行的提示条：内容横排，高度、字号、左右内距和底都在这里定。
/// 右边带按钮时 `trailing` 收到 4，按钮上下左右离边一样远。
struct YilanToastBar<Content: View>: View {
    var trailing: CGFloat = YilanToast.inset
    var solid = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 8) { content() }
            .font(.system(size: YilanToast.fontSize, weight: .medium))
            .foregroundStyle(YilanColor.textPrimary)
            .lineLimit(1)
            .padding(.leading, YilanToast.inset)
            .padding(.trailing, trailing)
            .frame(height: YilanToast.height)
            .modifier(YilanToastSurface(solid: solid))
    }
}

/// 提示条右边的按钮：“撤销 ⌘Z”“显示”“停止”。顶部和底部同一种，最多一个（VA5-82）
struct YilanToastAction: View {
    let title: String
    /// 写在名字后面的快捷键
    var shortcut: String?
    /// 键盘焦点进出这个按钮，焦点在上面时提示条不消失
    var onFocus: (Bool) -> Void = { _ in }
    let action: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(verbatim: title)
                if let shortcut {
                    Text(verbatim: shortcut).font(.system(size: 11, weight: .medium)).foregroundStyle(YilanColor.textSecondary)
                }
            }
        }
        .buttonStyle(YilanActionStyle.hint(.secondary))
        .focused($focused)
        .onChange(of: focused) { _, on in onFocus(on) }
        .accessibilityLabel(Text(verbatim: title))
        .fixedSize()
        .layoutPriority(1)
    }
}

/// 提示条左边的转圈
struct YilanToastSpinner: View {
    var body: some View {
        YilanProgress().controlSize(.small).tint(.white).frame(width: 16, height: 16)
    }
}
