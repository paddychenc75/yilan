import AppKit
import SwiftUI

// 边栏外壳（v0.8 第二轮界面 UI-40、UI-41、UI-48）：
// - 停靠：贴着窗口左边、从窗口顶到窗口底满高，底色 VP-13（和访达一样，红绿灯和左上角一组落在它上面），和看图区之间一条贯通上下的细线；
//   内容从离窗口顶 66（54 + 12）开始，左右 10、下 16，上面 54 不放内容。
// - 浮出：离窗口左 12、上 54、下 12，宽同边栏宽、最宽 310，圆角 17，玻璃 VP-23；后面压暗 VP-24。
// 右边缘里外各 5 拖宽度，鼠标停上去边缘的线变亮。里面的文件夹列表是 SidebarOutline（NSOutlineView）。

struct SidebarPanel: View {
    let model: BrowserModel
    let presentation: SidebarPresentation
    let height: CGFloat
    /// 拖宽度开始时的宽
    @State private var dragStart: CGFloat?
    @State private var handleHover = false
    @Environment(\.displayScale) private var displayScale

    /// source list 自己在第一行上面留了一段（sourceListTopPadding），从上内边距里扣掉，组标题才落在设计稿的位置
    private var geometry: SidebarGlassGeometry {
        SidebarGlassGeometry(width: presentation.width, windowHeight: height, floating: presentation.overlay)
    }

    var body: some View {
        let sidebar = model.sidebar
        let g = geometry
        let frame = g.frame
        let content = g.contentInsets
        SidebarOutline(sidebar: sidebar, revision: sidebar.revision, revealRevision: sidebar.revealRevision,
                       keyboardSelection: sidebar.keyboardSelection, keyboardFocus: model.sidebarHasKeyboardFocus,
                       menuFor: { [model] id in Self.contextMenu(model, id) }, pointerInGlass: sidebar.pointerInGlass,
                       sidebarWidth: presentation.width, previewInsertion: sidebar.previewFavoriteInsertion,
                       menuTarget: sidebar.menuTarget)
        .padding(.top, max(0, content.top - SidebarOutlineView.sourceListTopPadding))
        .padding(.leading, content.leading)
        .padding(.trailing, content.trailing)
        .padding(.bottom, content.bottom)
        .frame(width: frame.width, height: frame.height)
        .background { panelBackground }
        .onHover { model.sidebar.pointerInGlass = $0 }
        .overlay(alignment: .trailing) { resizeHandle }
        .padding(.leading, frame.minX)
        .padding(.top, frame.minY)
        .frame(width: presentation.overlay ? frame.maxX : presentation.width, height: height, alignment: .topLeading)
    }

    @ViewBuilder
    private var panelBackground: some View {
        if presentation.overlay {
            FloatingSidebarBackground()
        } else {
            // VP-13：165° #262729 → #1D1E20，上面 180 一层很淡的白；右边一条贯通上下的细线（sidebarEdge）
            ZStack(alignment: .top) {
                Rectangle().fill(Look.sidebarDocked)
                Rectangle().fill(Look.sidebarSheen).frame(height: Look.sidebarSheenHeight)
            }
            .overlay(alignment: .trailing) {
                Rectangle().fill(handleHover ? Look.sidebarResizeHover : Look.sidebarEdge)
                    .frame(width: Look.hairline(displayScale))
            }
        }
    }

    /// 右键一行的菜单（SB-159、SB-244、MN-23 至 MN-25）：项和灰不灰由模型排（BrowserModel+SidebarMenu），这里变成系统菜单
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

    /// 右边缘里外各 5 的范围（UI-48）：光标变成左右调整，拖动改宽度，夹在 180–360（SB-07）；松手记住（SB-09）。
    /// 鼠标停上去边缘的线变亮（material.css `.resize:hover:after` 1 点白 34%）
    private var resizeHandle: some View {
        Color.clear
            .frame(width: SidebarLayout.resizeHandle * 2)
            .contentShape(Rectangle())
            .offset(x: SidebarLayout.resizeHandle)
            .pointerStyle(.columnResize)
            .onHover { handleHover = $0 }
            .overlay {
                if presentation.overlay && handleHover {
                    Rectangle().fill(Look.sidebarResizeHover).frame(width: 1).padding(.vertical, 8).allowsHitTesting(false)
                }
            }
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

/// 浮出边栏的底（VP-23）：153° #333538 90% → #212225 94%，下面一层系统材质（macOS 26 玻璃、macOS 15 HUD 材质）；
/// glassStroke 一圈、上沿 glassSheen、shadowPanel，圆角 17
struct FloatingSidebarBackground: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.sidebarGlassRadius, style: .continuous)
        ZStack {
            if #available(macOS 26.0, *) {
                shape.fill(.clear).glassEffect(.regular, in: shape)
            } else {
                SidebarMaterialView()
            }
            shape.fill(Look.sidebarFloating)
        }
        .clipShape(shape)
        .compositingGroup()
        .lookShadow(Look.shadowPanel, in: shape)
        .overlay(shape.strokeBorder(Look.glassStroke, lineWidth: Look.glassStrokeWidth))
        .overlay(alignment: .top) {
            shape.strokeBorder(Look.glassSheen, lineWidth: Look.glassSheenWidth).padding(Look.glassStrokeWidth)
                .mask(alignment: .top) { Rectangle().frame(height: 3) }
        }
    }
}

extension RootView {
    /// 边栏那一层：停靠时满高贴在窗口左边；自动收起后临时浮出时盖在照片上，后面压暗（VP-24），点暗层收回
    /// （UI-41、UI-06）。左上角一组（红绿灯、边栏按钮、视图切换）画在这一层上面，暗层挡不住它（TitleBarLeadingGroup）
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

/// 边栏在窗口里的位置（UI-40、UI-41）。
/// 停靠：x 0、y 0、宽 = 边栏宽、高 = 窗口高；内容上 66、左右 10、下 16。
/// 浮出：x 12、y 54、宽 = min(边栏宽, 310)、下边离窗口底 12；内容上 13、左右 9、下 12
struct SidebarGlassGeometry: Equatable {
    /// 边栏宽（180–360）
    var width: CGFloat
    var windowHeight: CGFloat
    var floating = false

    /// 临时浮出时后面压暗多少（VP-24，黑约 27%）
    static let overlayDim: Double = Look.sidebarOverlayDim
    /// 浮出时最宽（UI-41）
    static let floatingMaxWidth: CGFloat = 310
    /// 停靠时内容离窗口顶（54 + 12）
    static let dockedContentTop: CGFloat = 66

    var frame: CGRect {
        if floating {
            return CGRect(x: Theme.sidebarGlassInset, y: Theme.sidebarGlassTop,
                          width: min(width, Self.floatingMaxWidth),
                          height: max(0, windowHeight - Theme.sidebarGlassTop - Theme.sidebarGlassInset))
        }
        return CGRect(x: 0, y: 0, width: width, height: windowHeight)
    }

    var contentInsets: EdgeInsets {
        floating ? EdgeInsets(top: 13, leading: 9, bottom: 12, trailing: 9)
            : EdgeInsets(top: Self.dockedContentTop, leading: 10, bottom: 16, trailing: 10)
    }
}
