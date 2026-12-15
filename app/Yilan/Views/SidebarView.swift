import AppKit
import SwiftUI

// 边栏外壳（技术方案第二部分做法 A1、A3，第四部分通栏第 3、5 节）：标题栏下面的一块玻璃（左 16、上 64、下 16，
// macOS 26 / 15 同位置同圆角）、玻璃右边缘拖宽度、自动收起时临时浮出的暗层。红绿灯不在边栏里（SB-195）。
// 里面的文件夹列表是 SidebarOutline（NSOutlineView）。

struct SidebarPanel: View {
    let model: BrowserModel
    let presentation: SidebarPresentation
    let height: CGFloat
    /// 拖宽度开始时的宽
    @State private var dragStart: CGFloat?

    /// 玻璃里面的留白（设计稿 .sbp8 padding 12 8 10）：上 12、左右 8、下 10。
    /// source list 自己在第一行上面留的 10 点已经在 SidebarOutline 里抵掉（sourceListTopPadding 是 0），这里照设计稿留 12
    static let innerTop: CGFloat = 12
    static let innerSide: CGFloat = 8
    static let innerBottom: CGFloat = 10
    private var topPadding: CGFloat { max(0, Self.innerTop - SidebarOutlineView.sourceListTopPadding) }

    var body: some View {
        let sidebar = model.sidebar
        let geometry = SidebarGlassGeometry(width: presentation.width, windowHeight: height)
        SidebarOutline(sidebar: sidebar, revision: sidebar.revision, revealRevision: sidebar.revealRevision,
                       keyboardSelection: sidebar.keyboardSelection, keyboardFocus: model.sidebarHasKeyboardFocus,
                       menuFor: { [model] id in Self.contextMenu(model, id) }, pointerInGlass: sidebar.pointerInGlass)
        .padding(.top, topPadding)
        .padding(.horizontal, Self.innerSide)
        .padding(.bottom, Self.innerBottom)
        .frame(width: geometry.frame.width, height: geometry.frame.height)
        .sidebarPanel(raised: presentation.overlay)
        .onHover { model.sidebar.pointerInGlass = $0 }   // 鼠标进了玻璃，三角变亮（SB-207）
        .overlay(alignment: .trailing) { resizeHandle }
        .padding(.leading, geometry.frame.minX)
        .padding(.top, geometry.frame.minY)
        .frame(width: presentation.width, height: height, alignment: .topLeading)
    }

    /// 右键一行的菜单（SB-159、MN-23 至 MN-25）：项和灰不灰由模型排（BrowserModel+SidebarMenu），这里变成系统菜单
    @MainActor
    static func contextMenu(_ model: BrowserModel, _ id: NodeID) -> NSMenu {
        let entries = model.sidebarMenu(for: id).map { entry -> ContextMenuPresenter.Entry in
            switch entry.kind {
            case .separator:
                return .separator
            case .command(let command):
                return ContextMenuPresenter.Entry(title: entry.title, shortcut: entry.shortcut, enabled: entry.enabled,
                                                  run: { model.performSidebarMenu(command) })
            case .favoriteSlots(let item):
                return ContextMenuPresenter.Entry(title: entry.title, enabled: entry.enabled, submenu: item.submenu ?? [],
                                                  perform: { model.perform($0) })
            }
        }
        return ContextMenuPresenter.makeMenu(entries: entries)
    }

    /// 玻璃右边缘左右各 4 的范围（上下只在玻璃里，SB-08）：光标变成左右调整，拖动改宽度，夹在 180–360（SB-07）；松手记住（SB-09）
    private var resizeHandle: some View {
        Color.clear
            .frame(width: SidebarLayout.resizeHandle * 2)
            .contentShape(Rectangle())
            .offset(x: SidebarLayout.resizeHandle)
            .pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = dragStart ?? model.sidebar.width
                    if dragStart == nil { dragStart = start }
                    model.sidebar.width = SidebarLayout.clampWidth(start + value.translation.width)
                }
                .onEnded { _ in
                    dragStart = nil
                    model.sidebar.commitWidth()
                })
    }
}

extension RootView {
    /// 边栏那一层：停靠时在标题栏下面、窗口左边；自动收起后临时浮出时同一位置盖在照片上，后面一层 30% 黑，点暗层收回
    /// （SB-45、SB-46）。左上角一组（红绿灯、边栏按钮、视图切换）画在这一层上面，暗层挡不住它（TitleBarLeadingGroup）
    @ViewBuilder
    func sidebarLayer(_ presentation: SidebarPresentation, size: CGSize) -> some View {
        let model = BrowserModel.shared
        if presentation.overlay {
            Color.black.opacity(SidebarGlassGeometry.overlayDim)
                .contentShape(Rectangle())
                .onTapGesture { model.closeSidebarOverlay() }
                .frame(width: size.width, height: size.height)
                .transition(.opacity)
        }
        if presentation.visible {
            SidebarPanel(model: model, presentation: presentation, height: size.height)
                .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }
}

/// 边栏玻璃在窗口里的位置（SB-03、SB-07、SB-45）：左 16、上 64、下 16，宽 = 边栏宽 − 16。停靠和临时浮出同一位置
struct SidebarGlassGeometry: Equatable {
    /// 边栏宽（从窗口左边到玻璃右边，180–360）
    var width: CGFloat
    var windowHeight: CGFloat

    /// 临时浮出时后面压暗多少（SB-45）
    static let overlayDim: Double = 0.30

    var frame: CGRect {
        CGRect(x: Theme.sidebarGlassInset, y: Theme.sidebarGlassTop,
               width: max(0, width - Theme.sidebarGlassInset),
               height: max(0, windowHeight - Theme.sidebarGlassTop - Theme.sidebarGlassInset))
    }
}
