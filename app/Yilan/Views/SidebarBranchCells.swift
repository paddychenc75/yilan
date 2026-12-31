import SwiftUI

/// VA3-20：常规列保留前三层的 14 点缩进，窄列先留两层 12 点，随后收紧。
enum SidebarIndent {
    static func offset(depth: Int, width: CGFloat) -> CGFloat {
        let narrow = width < 190
        let levels = narrow ? 2 : 3
        let first = CGFloat(min(max(0, depth), levels)) * (narrow ? 12 : 14)
        // 实际行宽已经扣过边距和常驻滚动条。紧凑行图文、行尾共省 6 点，
        // 余量分给后六层，避免某一级之后所有子目录突然排成一列。
        let budget = max(0, width - (width < 160 ? 106 : 112))
        guard depth > levels, budget > first else { return min(first, budget) }
        let extra = min(budget - first, narrow ? 24 : 36)
        return first + (extra * CGFloat(min(depth - levels, 6)) / 6).rounded()
    }
}

/// 正在看的文件夹不在眼前时，目录树边上浮出“回到 …”，和底片栏的“回到第 N 张”同一种样子（VA3-26）。
/// 点了滚回那一行，随即消失。不打开文件夹。
struct SidebarReturnButton: View {
    static let height: CGFloat = 29
    static let inset: CGFloat = 8
    /// 按钮连同上下空隙占的高度
    static let reserve = height + inset * 2

    let sidebar: SidebarModel
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let place = sidebar.explorer.currentPlace
        ZStack {
            if place != .visible, let current = sidebar.list.current {
                let name = FolderDisplayName.name(of: URL(fileURLWithPath: current, isDirectory: true))
                Button {
                    sidebar.leaveKeyboardFocus(openPending: false)
                    sidebar.explorer.locate(in: sidebar.list)
                    sidebar.revealCurrentRow()
                } label: {
                    HStack(spacing: 4) {
                        if place == .above { Image(systemName: "chevron.up") }
                        if place == .below { Image(systemName: "chevron.down") }
                        Text("回到 \(name)").lineLimit(1).truncationMode(.middle)
                    }
                    .font(.system(size: YilanMetrics.smallLabelSize, weight: .medium))
                    .foregroundStyle(Look.paper)
                    .padding(.horizontal, 10).frame(height: Self.height)
                    .background(.black.opacity(solid ? 1 : 0.82), in: Capsule(style: .circular))
                    .overlay(Capsule(style: .circular).strokeBorder(.white.opacity(0.24)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(current)
                .accessibilityLabel(Text("定位到当前文件夹"))
                .transition(.opacity)
            }
        }
        .padding(Self.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place == .above ? .top : .bottom)
        .animation(.easeOut(duration: 0.15), value: place)
    }
}
