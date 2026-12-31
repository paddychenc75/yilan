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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    /// source list 自己在第一行上面留了一段（sourceListTopPadding），从上内边距里扣掉，组标题才落在设计稿的位置
    private var geometry: SidebarGlassGeometry {
        SidebarGlassGeometry(width: presentation.width, windowHeight: height, floating: presentation.overlay)
    }

    var body: some View {
        let sidebar = model.sidebar
        let g = geometry
        let frame = g.frame
        let content = g.contentInsets
        // 滚动条伸到侧栏边，只让开拖宽热区在里面的那一条
        let scrollerEdge = content.trailing - SidebarLayout.resizeInside
        let explorer = sidebar.explorer
        let welcome = !model.hasOpenedFolder
        let short = height < 550
        VStack(spacing: 0) {
            SidebarLocationsHeader(model: model, explorer: explorer, short: short)
            ZStack(alignment: .top) {
                // 保留原生列表和滚动位置，探查、搜索和最近打开不会改变根列表。
                SidebarOutline(sidebar: sidebar, revision: sidebar.revision &+ explorer.treeRevision, revealRevision: sidebar.revealRevision,
                               keyboardSelection: sidebar.keyboardSelection, keyboardFocus: model.sidebarHasKeyboardFocus,
                               menuFor: { [model] id in Self.contextMenu(model, id) }, pointerInGlass: sidebar.pointerInGlass,
                               sidebarWidth: presentation.width, previewInsertion: sidebar.previewFavoriteInsertion,
                               menuTarget: sidebar.menuTarget, onExplore: { id in
                                   model.exploreSidebar(URL(fileURLWithPath: id.path, isDirectory: true), root: id.root)
                               }, onVisit: model.visitSidebarFolder,
                               currentCount: model.allItems.count, navigationOnly: sidebar.navigationOnly(),
                               scrollerEdge: scrollerEdge)
                    .padding(.trailing, -scrollerEdge)
                    .opacity(explorer.showingOverlay ? 0 : 1)
                    .allowsHitTesting(!explorer.showingOverlay)
                    .accessibilityHidden(explorer.showingOverlay)
                if explorer.showingOverlay {
                    SidebarLocationResults(model: model, explorer: explorer, edge: scrollerEdge)
                } else if !welcome {
                    SidebarReturnButton(sidebar: sidebar)
                }
            }
            Group {
                if welcome {
                    SidebarAction(symbol: "gearshape", title: String(localized: "设置")) {
                        SettingsWindow.shared.show()
                    }
                } else {
                    SidebarFooterActions(onSettings: { SettingsWindow.shared.show() },
                                         onShortcuts: { model.perform(.cheatSheet) })
                }
            }
            .disabled(model.frameRequest != nil)
            .frame(height: welcome ? 44 : GridInfoBar.height)
            .overlay(alignment: .top) { YilanDivider() }
        }
        .padding(.top, welcome ? (short ? 54 : 63) : content.top)
        .padding(.leading, content.leading)
        .padding(.trailing, content.trailing)
        .padding(.bottom, welcome ? 6 : (presentation.overlay ? content.bottom : Look.gridBarBottom))
        .frame(width: frame.width, height: frame.height)
        .background { panelBackground }
        .onChange(of: sidebar.keyboardFocus) {
            if sidebar.keyboardFocus { explorer.dismissOverlay() }
        }
        .onHover { model.sidebar.pointerInGlass = $0 }
        // 欢迎页用自己的两档宽度，拖动不应修改浏览时的偏好。
        .overlay(alignment: .trailing) { if !welcome { resizeHandle } }
        .disabled(!model.frameSidebarEnabled)
        .allowsHitTesting(model.frameSidebarEnabled)
        .padding(.leading, frame.minX)
        .padding(.top, frame.minY)
        .frame(width: presentation.overlay ? frame.maxX : presentation.width, height: height, alignment: .topLeading)
    }

    @ViewBuilder
    private var panelBackground: some View {
        if presentation.overlay {
            FloatingSidebarBackground()
        } else {
            ZStack(alignment: .top) {
                if reduceTransparency || contrast == .increased {
                    Look.sidebarBase
                } else {
                    Rectangle().fill(Look.sidebarDocked)
                    Rectangle().fill(Look.sidebarSheen).frame(height: Look.sidebarSheenHeight)
                }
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

    /// 右边缘里 2 外 8 的范围（UI-48，里面让给滚动条，VA1-24）：光标变成左右调整，拖动改宽度，夹在 180–360（SB-07）；松手记住（SB-09）。
    /// 鼠标停上去边缘的线变亮（material.css `.resize:hover:after` 1 点白 34%）
    private var resizeHandle: some View {
        Color.clear
            .frame(width: SidebarLayout.resizeHandle * 2)
            .contentShape(Rectangle())
            .offset(x: SidebarLayout.resizeHandle * 2 - SidebarLayout.resizeInside)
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

/// 浮出边栏的底（VP-23，2026-12-20 改 UI-133）：不透明的 153° #2F3134 → #202124，不加系统玻璃和半透明材质，
/// 盖在氛围上不透色（负责人：“氛围光晕不要影响侧边栏”）；glassStroke 一圈、上沿 glassSheen、shadowPanel，圆角 17
struct FloatingSidebarBackground: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.sidebarGlassRadius, style: .continuous)
        shape.fill(Look.sidebarFloating)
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
                // 停靠的边栏和看图区贴着一起移动，中途不透明，不露出后面的黑底
                .transition(reduceMotion ? .opacity : presentation.docked ? .move(edge: .leading)
                    : .move(edge: .leading).combined(with: .opacity))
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

/// 浏览页底栏的两项一起显示或隐藏文字。按实际字宽判断，不让一侧先截字。
struct SidebarFooterActions: View {
    let onSettings: () -> Void
    let onShortcuts: () -> Void

    private let settings = String(localized: "设置")
    private var shortcutHelp: String { Shortcuts.help(String(localized: "快捷键"), .cheatSheet) }
    private let glyph: CGFloat = 14

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                button("gearshape", title: settings, help: settings, action: onSettings)
                Spacer(minLength: 4)
                button("keyboard", title: String(localized: "sidebar.shortcuts", defaultValue: "快捷键"),
                       help: shortcutHelp, action: onShortcuts)
            }
            compact
        }
    }

    var compact: some View {
        HStack(spacing: 0) {
            YilanIconButton(symbol: "gearshape", label: settings, glyph: glyph, action: onSettings)
            Spacer(minLength: 4)
            YilanIconButton(symbol: "keyboard", label: shortcutHelp, glyph: glyph, action: onShortcuts)
        }
        // 图标中心离边 18 点，与图文按钮的图标槽和外侧文字边缘留白相协调。
        .padding(.horizontal, 2)
    }

    private func button(_ symbol: String, title: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: YilanMetrics.fieldGap) {
                Image(systemName: symbol).font(.system(size: glyph, weight: .medium)).frame(width: 18, height: 18)
                Text(verbatim: title).font(.system(size: YilanMetrics.labelSize, weight: .medium))
            }
            .foregroundStyle(Look.paper)
            .fixedSize()
            .padding(.horizontal, YilanMetrics.fieldInset)
            .frame(height: YilanMetrics.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(YilanItemStyle(inset: 0, radius: YilanMetrics.fieldRadius))
        .help(Text(verbatim: help))
        .accessibilityLabel(Text(verbatim: help))
    }
}

private struct SidebarAction: View {
    let symbol: String
    let title: String
    var trailing = ""
    var expanded = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 14)).frame(width: 18)
                Text(verbatim: title).font(.system(size: YilanMetrics.labelSize, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if !trailing.isEmpty {
                    Text(verbatim: trailing).font(.system(size: YilanMetrics.captionSize)).foregroundStyle(YilanColor.textSecondary)
                }
                if symbol == "clock" {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10)).foregroundStyle(YilanColor.textSecondary).frame(width: 16)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(YilanItemStyle(selected: expanded, inset: 0, radius: YilanMetrics.fieldRadius))
        .help(title)
    }
}

struct SidebarLocationsHeader: View {
    let model: BrowserModel
    @Bindable var explorer: SidebarExplorer
    let short: Bool
    @FocusState private var searching: Bool
    @State private var expanded = true

    var body: some View {
        let welcome = !model.hasOpenedFolder
        let visits = welcome ? model.recents.existing() : []
        VStack(spacing: 2) {
            // 查找放在最上面，下面依次是打开、最近打开和目录树（VA3-25）
            YilanSearchField(text: $explorer.query, prompt: String(localized: "查找文件夹"),
                             placement: .sidebar($searching))
                .onSubmit {
                    guard explorer.searching else { return }
                    let results = explorer.results(roots: model.sidebar.list.roots, visits: model.recents.existing(),
                                                   current: model.folderURL, children: model.subfolders)
                    if let first = results.first { model.visitSidebarFolder(first) }
                }
                .padding(.bottom, welcome ? 0 : 6)
            if !welcome {
                SidebarAction(symbol: "folder", title: String(localized: "打开文件夹"),
                              trailing: model.sidebar.width >= 215 ? "⌘O" : "") {
                    searching = false
                    model.showOpenPanel()
                }
                .disabled(!model.canOpenFromOutside)
                SidebarAction(symbol: "clock", title: String(localized: "最近打开"), expanded: explorer.recent,
                              action: toggleHistory)
            }
            if !explorer.searching, !visits.isEmpty {
                recentFolders(visits).padding(.top, short ? 4 : 8)
            }
        }
        .padding(.bottom, welcome && short ? 4 : 8)
        .onChange(of: searching) {
            explorer.editing = searching
            if searching { model.sidebar.leaveKeyboardFocus(openPending: false) }
        }
        .onChange(of: explorer.editing) { if !explorer.editing { searching = false } }
        .onChange(of: welcome) { expanded = true }
        .onChange(of: welcome && visits.isEmpty, initial: true) {
            // 最后一条从完整历史移除（或对应的盘断开）后立即回到目录树。
            if welcome && visits.isEmpty && explorer.recent { explorer.recent = false }
        }
        .onDisappear { explorer.editing = false }
    }

    private func toggleHistory() {
        model.sidebar.leaveKeyboardFocus(openPending: false)
        searching = false
        explorer.query = ""
        explorer.recent.toggle()
    }

    /// 只固定前三项。完整历史用现有的结果区滚动，Esc、搜索和键盘进入目录树的行为不变。
    private func recentFolders(_ visits: [RecentFolder]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    if explorer.recent { toggleHistory() }
                    else { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        if explorer.recent { Image(systemName: "chevron.left") }
                        Text("最近打开")
                        Spacer(minLength: 0)
                        if !explorer.recent {
                            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 10, weight: .medium))
                        }
                    }
                    .padding(.horizontal, SidebarHeaderCell.textLeading)
                    .frame(height: 29)
                    .contentShape(Rectangle())
                }
                .buttonStyle(YilanItemStyle(inset: 0, radius: YilanMetrics.compactMenuRadius))
                .accessibilityLabel(explorer.recent ? Text("返回") : Text("最近打开"))
                if visits.count > 3 && !explorer.recent {
                    Button(action: toggleHistory) {
                        Text("全部").padding(.horizontal, 9).frame(height: 29).contentShape(Rectangle())
                    }
                    .buttonStyle(YilanItemStyle(inset: 0, radius: YilanMetrics.compactMenuRadius))
                    .help("打开最近使用")
                }
            }
            .font(Look.sectionHeaderFont)
            .foregroundStyle(Look.sectionHeader)
            if expanded && !explorer.recent {
                ForEach(visits.prefix(3)) { folder in
                    SidebarRecentRow(folder: folder, height: short ? 30 : 34,
                                     onOpen: { model.visitSidebarFolder(folder.url) },
                                     onRemove: { model.recents.remove(folder) })
                }
            }
        }
    }
}

/// 欢迎时侧栏与主区共享。父目录只按路径文字解析，显示历史记录不读取受保护位置的封面。
struct SidebarRecentRow: View {
    let folder: RecentFolder
    let height: CGFloat
    let onOpen: () -> Void
    let onRemove: () -> Void

    static func parentName(of folder: RecentFolder) -> String? {
        let parent = (folder.path as NSString).deletingLastPathComponent
        guard !parent.isEmpty, parent != folder.path, parent != "/Volumes" else { return nil }
        return FolderDisplayName.name(ofPath: parent)
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 9) {
                Image(systemName: "folder")
                    .font(.system(size: 14)).frame(width: 18)
                    .foregroundStyle(Color(nsColor: Look.sidebarRowIcon))
                Text(verbatim: folder.name)
                    .font(.system(size: YilanMetrics.labelSize, weight: .medium))
                    .foregroundStyle(Color(nsColor: Look.sidebarRowText))
                    .layoutPriority(1)
                Spacer(minLength: 0)
                if let parent = Self.parentName(of: folder) {
                    Text(verbatim: parent).font(.system(size: 11))
                        .foregroundStyle(Look.recentDetail)
                        .frame(minWidth: 30, maxWidth: 64, alignment: .trailing)
                }
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.leading, 19)
            .padding(.trailing, 9)
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(YilanItemStyle(inset: 0, radius: 8))
        .help(folder.displayPath)
        .contextMenu {
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
            Button("从列表中移除", action: onRemove)
        }
    }
}

private struct SidebarLocationResults: View {
    let model: BrowserModel
    let explorer: SidebarExplorer
    let edge: CGFloat

    var body: some View {
        VStack(spacing: 4) {
            if explorer.searching {
                let results = explorer.results(roots: model.sidebar.list.roots, visits: model.recents.existing(),
                                               current: model.folderURL, children: model.subfolders)
                if results.isEmpty {
                    StateCardText(text: String(localized: "没有匹配的文件夹"))
                    Button("清除查找") { explorer.query = "" }.buttonStyle(YilanActionStyle.settings())
                } else {
                    locations(results, details: true)
                }
            } else if explorer.recent {
                let visits = model.recents.existing()
                if !model.hasOpenedFolder {
                    YilanScrollView(edge: edge) {
                        LazyVStack(spacing: 0) {
                            ForEach(visits) { folder in
                                SidebarRecentRow(folder: folder, height: 34,
                                                 onOpen: { model.visitSidebarFolder(folder.url) },
                                                 onRemove: { model.recents.remove(folder) })
                            }
                        }
                    }
                } else if visits.isEmpty { StateCardText(text: String(localized: "暂无最近打开的文件夹")) }
                else { locations(visits.map(\.url), details: true) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func locations(_ urls: [URL], details: Bool) -> some View {
        YilanScrollView(edge: edge) {
            LazyVStack(spacing: 2) {
                ForEach(urls, id: \.self) { url in
                    SidebarLocationRow(model: model, url: url, details: details)
                }
            }
        }
        .id(explorer.levels.last?.url)
    }
}

private struct SidebarLocationRow: View {
    let model: BrowserModel
    let url: URL
    let details: Bool
    @State private var hovering = false

    var body: some View {
        let name = FolderDisplayName.name(of: url)
        let current = model.sidebar.list.isCurrentPath(url.path)
        let count = current ? model.allItems.count : model.recents.folders.first { $0.path == url.path }?.itemCount
        HStack(spacing: 2) {
            let leaf = model.sidebar.explorer.isLeaf(url.path)
            Button {
                model.exploreSidebar(url)
            } label: {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                    .frame(width: 21, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "查看“\(name)”的子文件夹"))
            .opacity(leaf ? 0 : 1).disabled(leaf).accessibilityHidden(leaf)
            Button { model.visitSidebarFolder(url) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder").font(.system(size: 14)).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: name).font(.system(size: YilanMetrics.labelSize, weight: current ? .semibold : .regular))
                        if details {
                            let path = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
                            Text(verbatim: path).font(.system(size: YilanMetrics.captionSize)).foregroundStyle(YilanColor.textSecondary)
                        }
                    }
                    .lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let count, count > 0 {
                        Text(verbatim: Formatting.count(count))
                            .font(.system(size: YilanMetrics.captionSize).monospacedDigit()).foregroundStyle(YilanColor.textSecondary)
                            .fixedSize()
                    }
                }
                .frame(minHeight: details ? 42 : 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(url.path)
        }
        .padding(.trailing, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(current ? Look.fillOn : hovering ? Look.fillHover : .clear))
        .onHover { hovering = $0 }
    }
}
