import SwiftUI

/// 倍速菜单（v0.7 VT-02，设计稿 432、433 的 v1spMenu）：厚玻璃、宽 128，第一行是不能点的标题「播放速度」，
/// 下面五档，当前的一档打勾；悬停的一行强调色底。画在控制条上倍速按钮的正上方（VideoControlBar 的 speedMenu 插槽）。
/// 不用系统菜单：系统菜单的样子、宽度、从上方弹出都不由我们定（技术方案第二部分 3.7）
struct SpeedMenu: View {
    static let width: CGFloat = 128

    let current: Float
    let onChoose: (Float) -> Void

    var body: some View {
        EditMenuPanel(minWidth: Self.width) {
            Text("播放速度", comment: "倍速按钮的悬停提示、倍速菜单的标题")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text3)
                .padding(.leading, 9)
                .padding(.top, 4)
                .padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
            ForEach(VideoPlayerController.speeds, id: \.self) { s in
                EditMenuRow(title: VideoPlayerController.label(s), checked: s == current) { onChoose(s) }
                    .accessibilityAddTraits(s == current ? .isSelected : [])
            }
        }
        .frame(width: Self.width)
        // 点在菜单里不往下传（不让下面的「点外面关掉」收到）
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {}
    }
}
