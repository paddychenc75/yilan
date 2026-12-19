import SwiftUI

/// 标题栏左上角的视图切换（v0.8 UI-22，设计稿 .viewgroup）：没有胶囊底，两段各 33 × 29、圆角 8、段间 2，
/// 左边离它 7 处一条 16 高的竖线（VP-04）。选中的底块滑过去（第三轮细节稿第十三节）。
/// 窗口不到 900 宽时合成一个按钮：图标是另一种视图，点了切过去，悬停提示 UI-T02，没有竖线
struct ViewSwitch: View {
    let mode: ViewMode
    /// 窗口不到 900 宽：合成一个按钮
    var single = false
    let onSelect: (ViewMode) -> Void

    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let segmentWidth: CGFloat = 33
    static let segmentHeight: CGFloat = 29
    static let radius: CGFloat = 8
    static let spacing: CGFloat = 2
    /// 竖线离视图切换左边
    static let dividerGap: CGFloat = 7

    /// 两段时 33 + 2 + 33；一个按钮时 34（和工具按钮一样）
    nonisolated static func width(single: Bool) -> CGFloat { single ? 34 : 68 }
    /// 合成一个按钮的窗口宽（UI-22）
    nonisolated static let narrowBelow: CGFloat = 900

    var body: some View {
        Group {
            if single {
                let other: ViewMode = mode == .gallery ? .grid : .gallery
                ToolButton(symbol: Self.symbol(other),
                           help: Shortcuts.help(String(localized: "切换视图", comment: "视图切换合成一个按钮时的悬停提示，后面由 Shortcuts.help 接上键（UI-T02）"), .viewToggleMode)) {
                    onSelect(other)
                }
                .accessibilityLabel(other == .grid ? Text("切换到图标视图") : Text("切换到画廊视图"))
            } else {
                HStack(spacing: Self.spacing) {
                    segment(.gallery)
                    segment(.grid)
                }
                .overlay(alignment: .leading) {
                    ToolbarDivider().offset(x: -Self.dividerGap - Look.toolbarDividerSize.width)
                }
                .segmentAnimation(mode, reduceMotion: reduceMotion)
            }
        }
        .frame(height: 32)
    }

    nonisolated static func symbol(_ mode: ViewMode) -> String {
        mode == .gallery ? "dock.rectangle" : "square.grid.3x3.fill"
    }

    private func segment(_ target: ViewMode) -> some View {
        let selected = target == mode
        return SwitchSegment(symbol: Self.symbol(target), selected: selected, highlight: highlight) {
            onSelect(target)
        }
        .help(Text(verbatim: Shortcuts.help(target == .gallery ? String(localized: "画廊视图") : String(localized: "图标视图"), .viewToggleMode)))
        .accessibilityLabel(target == .gallery ? Text("画廊视图") : Text("图标视图"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 视图切换的选中块（polish.css `.viewgroup .seg-thumb`）：圆角 8，fillOn，`0 1 2 黑 14%`，上沿 0.5 点白 8%
private struct ViewSegmentThumb: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ViewSwitch.radius, style: .continuous)
        shape.fill(Look.fillOn)
            .overlay(alignment: .top) {
                shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                    .mask(alignment: .top) { Rectangle().frame(height: 1.5) }
            }
            .lookShadow([.drop(y: 1, blur: 2, .black.opacity(0.14))], in: shape)
    }
}

private struct SwitchSegment: View {
    let symbol: String
    let selected: Bool
    let highlight: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .regular))
                .frame(width: ViewSwitch.segmentWidth, height: ViewSwitch.segmentHeight)
                .contentShape(RoundedRectangle(cornerRadius: ViewSwitch.radius, style: .continuous))
                .segmentThumb(selected: selected, id: "view", in: highlight) { ViewSegmentThumb() }
        }
        .buttonStyle(SegmentLabelStyle(selected: selected, hovering: hovering))
        .onHover { hovering = $0 }
    }
}
