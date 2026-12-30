import SwiftUI

/// 底部提示条：图标 + 文字 + “撤销 ⌘Z”按钮。外壳和按钮同顶部提示条（VA5-75、VA5-82）
struct BottomToastView: View {
    let toast: Toast
    var onAction: ((ToastAction) -> Void)?
    var onFocus: (Bool) -> Void = { _ in }

    var body: some View {
        YilanToastBar(trailing: toast.action == nil ? YilanToast.inset : 4) {
            if toast.symbol == Toast.progressSymbol {
                YilanToastSpinner()
            } else {
                Image(systemName: toast.symbol).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(toast.tone == .warning ? Theme.yellow : YilanColor.textPrimary)
                    .accessibilityHidden(true)
            }
            // 放不下时只截短文件名，按钮始终完整
            Text(verbatim: toast.text).truncationMode(.middle)
            if let action = toast.action {
                // 按钮上写别的字时用 detail（存好当前画面的“显示”，设计稿 435、436）
                YilanToastAction(title: toast.detail ?? String(localized: "撤销"), shortcut: action.shortcut, onFocus: onFocus) { onAction?(action) }
            }
        }
    }
}
