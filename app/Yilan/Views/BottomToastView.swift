import SwiftUI

/// 底部提示条：图标 + 文字 +「撤销 ⌘Z」胶囊；高 36，厚玻璃
struct BottomToastView: View {
    let toast: Toast
    let maxWidth: CGFloat
    var onAction: ((ToastAction) -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            if toast.symbol == Toast.progressSymbol {
                ProgressView().controlSize(.small).tint(.white).frame(width: 16, height: 16)
            } else {
                Image(systemName: toast.symbol).font(.system(size: 14, weight: .medium))
                    .foregroundStyle(toast.tone == .warning ? Theme.yellow : .white)
            }
            Text(verbatim: toast.text).font(.system(size: 12.5, weight: .medium)).truncationMode(.middle)
            if let action = toast.action {
                Button { onAction?(action) } label: {
                    HStack(spacing: 6) {
                        if let detail = toast.detail {
                            // 胶囊上写别的字（存好当前画面的「显示」，设计稿 435、436）
                            Text(verbatim: detail).font(.system(size: 12.5, weight: .semibold))
                        } else {
                            Text("撤销").font(.system(size: 12.5, weight: .semibold))
                            Text(verbatim: "⌘Z").font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.text2)
                        }
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .padding(.leading, 14)
        .padding(.trailing, toast.action == nil ? 14 : 6)
        .frame(height: 36)
        .frame(maxWidth: maxWidth)
        .fixedSize(horizontal: maxWidth > 900, vertical: false)
        .thickGlass(Capsule())
    }
}
