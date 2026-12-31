import SwiftUI

/// 倍速菜单（v0.7 VT-02，设计稿 432、433 的 v1spMenu）：宽 128，第一行是不能点的标题「播放速度」，
/// 下面五档用公用选项行（高 28，勾在右）。画在控制条上倍速按钮的正上方（VideoControlBar 的 speedMenu 插槽）。
/// 不用系统菜单：系统菜单的样子、宽度、从上方弹出都不由我们定（技术方案第二部分 3.7）。
/// v0.8 第二轮（VP-41、细节稿第 8、11、27、31 条）：玻璃同别的浮层（glassStroke、glassSheen、shadowMenu），
/// 外框圆角 14、内边距 5
struct SpeedMenu: View {
    static let width: CGFloat = 128

    let current: Float
    let onChoose: (Float) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Look.radiusRateMenu, style: .continuous)
        VStack(alignment: .leading, spacing: YilanOptionLayout.spacing) {
            Text("播放速度", comment: "倍速按钮的悬停提示、倍速菜单的标题")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Look.rateMenuCaption)
                .padding(EdgeInsets(top: 3, leading: YilanChoiceLabel.leading, bottom: 4, trailing: 9))
                .accessibilityAddTraits(.isHeader)
            ForEach(VideoPlayerController.speeds, id: \.self) { s in
                YilanChoiceRow(title: VideoPlayerController.label(s), selected: s == current, height: YilanMetrics.compactChoice) { onChoose(s) }
            }
        }
        .padding(Look.rateMenuInset)
        .frame(width: Self.width, alignment: .leading)
        .stateGlass(shape, tint: Look.rateMenuTint, shadow: Look.shadowMenu)
        // 点在菜单里不往下传（不让下面的「点外面关掉」收到）
        .contentShape(shape)
        .onTapGesture {}
    }
}
