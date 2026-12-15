import AppKit
import SwiftUI

// 边栏外壳（技术方案第二部分做法 A1、A3）：面板（macOS 26 浮动玻璃 / macOS 15 贴边满高）、红绿灯那一行的留白、
// 右边缘拖宽度、自动收起时临时浮出的暗层。里面的文件夹列表是 SidebarOutline（NSOutlineView）。

struct SidebarPanel: View {
    let model: BrowserModel
    let presentation: SidebarPresentation
    let height: CGFloat
    /// 拖宽度开始时的宽
    @State private var dragStart: CGFloat?

    /// 面板上边到第一个组标题：上内边距 14 + 红绿灯 12 + 16（设计稿 .sbp8 > .lights）。macOS 15 面板贴着窗口上边，
    /// 红绿灯中线仍在 28，所以上面多留 8。source list 自己在第一行上面留了 10 点，从这里扣掉，组标题才落在设计稿的位置
    private var lightsArea: CGFloat { (Theme.sidebarFloats ? 42 : 50) - SidebarOutlineView.sourceListTopPadding }

    var body: some View {
        let sidebar = model.sidebar
        let margin = Theme.sidebarMargin
        let panelWidth = presentation.width - 2 * margin
        VStack(spacing: 0) {
            Color.clear.frame(height: lightsArea)
            SidebarOutline(sidebar: sidebar, revision: sidebar.revision, revealRevision: sidebar.revealRevision,
                           keyboardSelection: sidebar.keyboardSelection, keyboardFocus: model.sidebarHasKeyboardFocus,
                           menuFor: { [model] id in Self.contextMenu(model, id) }, pointerInGlass: sidebar.pointerInGlass)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .frame(width: panelWidth, height: max(0, height - 2 * margin))
        .sidebarPanel(raised: presentation.overlay)
        .onHover { model.sidebar.pointerInGlass = $0 }   // 鼠标进了玻璃，三角变亮（SB-207）
        .overlay(alignment: .trailing) { resizeHandle }
        .padding(margin)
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

    /// 右边缘左右各 4 的范围：光标变成左右调整，拖动改宽度，夹在 180–360（SB-07、SB-08）；松手记住（SB-09）
    private var resizeHandle: some View {
        Color.clear
            .frame(width: SidebarLayout.resizeHandle * 2)
            .contentShape(Rectangle())
            .offset(x: SidebarLayout.resizeHandle + Theme.sidebarMargin)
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
    /// 边栏那一层：停靠时贴在左边；自动收起后临时浮出时盖在照片上，后面一层 28% 黑，点暗层收回（SB-45、SB-46）
    @ViewBuilder
    func sidebarLayer(_ presentation: SidebarPresentation, size: CGSize) -> some View {
        let model = BrowserModel.shared
        if presentation.overlay {
            Color.black.opacity(0.28)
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
