import SwiftUI

/// 倍速菜单（v0.7 VT-02，设计稿 432、433 的 v1spMenu）：宽 128，第一行是不能点的标题「播放速度」，
/// 下面五档，当前的一档打勾；悬停的一行强调色底。画在控制条上倍速按钮的正上方（VideoControlBar 的 speedMenu 插槽）。
/// 不用系统菜单：系统菜单的样子、宽度、从上方弹出都不由我们定（技术方案第二部分 3.7）。
/// v0.8 第二轮（VP-41、细节稿第 8、11、27、31 条）：玻璃同别的浮层（glassStroke、glassSheen、shadowMenu），
/// 外框圆角 14、内边距 5、选项圆角 9（同心），悬停用 accentFill
struct SpeedMenu: View {
    static let width: CGFloat = 128

    let current: Float
    let onChoose: (Float) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Look.radiusRateMenu, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Text("播放速度", comment: "倍速按钮的悬停提示、倍速菜单的标题")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Look.rateMenuCaption)
                .padding(EdgeInsets(top: 3, leading: 9, bottom: 4, trailing: 9))
                .accessibilityAddTraits(.isHeader)
            ForEach(VideoPlayerController.speeds, id: \.self) { s in
                SpeedMenuRow(title: VideoPlayerController.label(s), checked: s == current) { onChoose(s) }
                    .accessibilityAddTraits(s == current ? .isSelected : [])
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

/// 倍速菜单的一行（video.css `.video-rate`）：高 26，左右 7，勾 14 宽，和字隔 6；字 13 号中等，等宽数字；
/// 悬停时 accentFill 底、圆角 radiusRateItem
private struct SpeedMenuRow: View {
    let title: String
    let checked: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .opacity(checked ? 1 : 0)
                    .frame(width: 14)
                Text(verbatim: title).font(Look.numbers(.system(size: 13, weight: .medium)))
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: Look.radiusRateItem, style: .continuous).fill(hovering ? Look.accentFill : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
