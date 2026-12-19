import SwiftUI

/// 顶部栏红绿灯右边的视图切换（设计稿 19、21，spec V2-01、V2-02）：高 36，每段 32 × 28
struct ViewSwitch: View {
    let mode: ViewMode
    /// 窗口宽度小于 760：缩成一个按钮，图标是另一种视图
    var single = false
    let onSelect: (ViewMode) -> Void

    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 两段时的宽度：3 + 32 + 2 + 32 + 3；一个按钮时是 40
    nonisolated static func width(single: Bool) -> CGFloat { single ? 40 : 72 }
    nonisolated static let narrowBelow: CGFloat = 760

    var body: some View {
        Group {
            if single {
                let other: ViewMode = mode == .gallery ? .grid : .gallery
                Button { onSelect(other) } label: {
                    Image(systemName: Self.symbol(other))
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 36)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(Text(verbatim: Shortcuts.help(other == .grid ? String(localized: "切换到图标视图") : String(localized: "切换到画廊视图"), .viewToggleMode)))
                .accessibilityLabel(other == .grid ? Text("切换到图标视图") : Text("切换到画廊视图"))
            } else {
                HStack(spacing: 2) {
                    segment(.gallery)
                    segment(.grid)
                }
                .padding(3)
            }
        }
        .frame(height: 36)
        .regularGlass(Capsule(), interactive: single)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.4, dampingFraction: 0.8), value: mode)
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

private struct SwitchSegment: View {
    let symbol: String
    let selected: Bool
    let highlight: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.82))
                .frame(width: 32, height: 28)
                .background {
                    if selected {
                        Capsule().fill(Theme.selectedFill)
                            .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                            .matchedGeometryEffect(id: "view", in: highlight)
                    } else if hovering {
                        Capsule().fill(Color.white.opacity(0.12))
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
