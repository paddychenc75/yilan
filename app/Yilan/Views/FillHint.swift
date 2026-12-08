import SwiftUI

/// 铺满窗口的两种提示（VX-36 至 VX-41、VX-98；设计稿 430、431）
enum FillHint: Equatable, Sendable {
    /// 第一次打开铺满：标题 + 一行说明，5 秒（VX-36）
    case first
    /// 打开窗口时铺满的开关已经是开的：一行短提示，2 秒（VX-40）
    case restored

    var duration: Duration { self == .first ? .seconds(5) : .seconds(2) }

    /// 距窗口顶（设计稿：上方居中，距顶 28）
    static let top: CGFloat = 28
}

/// 提示本体（设计稿 .v1hint）：厚玻璃，标题 Semibold 13，说明 Regular 12 白 68%，「Esc」画成键帽；
/// 短提示 Medium 12.5、上下 8 左右 18、圆角 17。不挡鼠标（VX-38）
struct FillHintView: View {
    let hint: FillHint
    /// 最宽多少：所在区域宽 − 32，英文的说明放不下时折成两行（VX-41）
    let maxWidth: CGFloat

    var body: some View {
        Group {
            switch hint {
            case .first:
                VStack(spacing: 3) {
                    KeycapText(String(localized: "已铺满窗口 · 按 [Esc] 退出",
                                      comment: "第一次进入铺满时的提示标题（VX-36）；方括号里的是键帽，不要翻译方括号里的按键"),
                               dimsDots: true)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("把鼠标移到窗口的上边缘或下边缘，会显示顶部的控件和缩略图栏", comment: "第一次进入铺满时的提示第二行（VX-36）")
                        .font(.system(size: 12))
                        .lineSpacing(2)
                        .foregroundStyle(Theme.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.center)
                .padding(EdgeInsets(top: 10, leading: 20, bottom: 11, trailing: 20))
                .thickGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
            case .restored:
                KeycapText(String(localized: "铺满窗口 · 按 [Esc] 退出",
                                  comment: "打开窗口时已经铺满的短提示（VX-40）；方括号里的是键帽，不要翻译方括号里的按键"),
                           dimsDots: true)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 18)
                    .thickGlass(RoundedRectangle(cornerRadius: 17, style: .continuous))
            }
        }
        .frame(maxWidth: max(0, maxWidth))
        .fixedSize(horizontal: false, vertical: true)
        .allowsHitTesting(false)
    }
}
