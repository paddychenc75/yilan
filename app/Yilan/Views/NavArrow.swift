import SwiftUI

/// 左右切换箭头（设计稿 .nav）：44pt 圆形玻璃
struct NavArrow: View {
    let isNext: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isNext ? "chevron.right" : "chevron.left")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .regularGlass(Circle(), interactive: enabled)
        .opacity(enabled ? 1 : 0.35)
        .allowsHitTesting(enabled)
        .help(isNext ? "下一个（→ ↓）" : "上一个（← ↑）")
        .accessibilityLabel(isNext ? "下一个" : "上一个")
    }
}
