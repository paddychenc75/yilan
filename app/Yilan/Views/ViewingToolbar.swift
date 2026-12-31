import AppKit
import SwiftUI

// MARK: - VA1、VA5 共用控件

extension ViewingToolbarLayout.Labels {
    // 网格入口是动作，英文不用快捷键速查分组的 “Selecting”。
    static let selectAction = String(localized: LocalizedStringResource(
        "toolbar.select", defaultValue: "选择", comment: "网格顶栏，进入选片模式"))

    static func width(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width) + 2
    }

    @MainActor static let localized: Self = {
        return Self(filter: width(String(localized: "筛选")), sort: width(String(localized: "排序")),
                    arrange: width(String(localized: "排序与分组")), effect: width(String(localized: "特效")),
                    frame: max(width(String(localized: "加相框")), width(String(localized: "选帧加框"))),
                    play: width(String(localized: "放映")), options: width(String(localized: "放映选项")),
                    select: max(width(selectAction), width(String(localized: "取消"))))
    }()
}

/// 一组复用同一层系统玻璃，组内只响应鼠标所在的按钮。
struct ViewingGlass: ViewModifier {
    var display = ViewerContrast()

    func body(content: Content) -> some View {
        let shell = Capsule(style: .circular)
        content
            .background {
                if display.solid {
                    shell.fill(display.panelBase)
                        .overlay(shell.strokeBorder(display.outline))
                        .allowsHitTesting(false)
                }
            }
            .systemGlass(shell, enabled: !display.solid)
            .environment(\.colorScheme, .dark)
    }
}

/// 两个目录工具共用同一条笔画、基线和绘制范围。窄档隐藏文字、箭头，热区不缩到 36 点以下。
private struct BrowseGlyph: Shape {
    let sorting: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func line(_ a: CGFloat, _ b: CGFloat, _ y: CGFloat) {
            p.move(to: CGPoint(x: a, y: y))
            p.addLine(to: CGPoint(x: b, y: y))
        }
        if sorting {
            line(2, 10, 4); line(2, 8, 9); line(2, 6, 14)
            p.move(to: CGPoint(x: 13.5, y: 3))
            p.addLine(to: CGPoint(x: 13.5, y: 15))
            p.move(to: CGPoint(x: 10.5, y: 12))
            p.addLine(to: CGPoint(x: 13.5, y: 15))
            p.addLine(to: CGPoint(x: 16.5, y: 12))
        } else {
            line(1.5, 16.5, 4); line(4, 14, 9); line(7, 11, 14)
        }
        return p
    }
}

struct ViewingButton: View {
    var symbol: String? = nil
    var title: String? = nil
    var help: String? = nil
    var value = ""
    var customHint = false
    /// 提示本身已写全时直接用它，不再加按钮名
    var tooltip: String? = nil
    /// 不写就按内容定宽，左右各留 10
    var width: CGFloat? = nil
    /// 独立按钮把整颗玻璃纳入 Button 的热区，内部图文、悬停底仍保持 32pt 高。
    var glassWidth: CGFloat? = nil
    var menu = false
    var active = false
    var expanded = false
    var enabled = true
    let action: () -> Void
    var display = ViewerContrast()
    @ViewerReduceMotion private var reduced

    /// 折叠为独立图标时，悬停仍能读到实际生效的条件和方向。
    static func hint(_ label: String, value: String) -> String {
        value.isEmpty || label == value ? label : label + "\n" + value
    }

    @ViewBuilder private func glyph(_ name: String) -> some View {
        if name == "filter" || name == "sort" {
            BrowseGlyph(sorting: name == "sort")
                .stroke(style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round))
                .frame(width: 18, height: 18)
        } else {
            Image(systemName: name).font(.system(size: name == "xmark" ? 11 : 15, weight: .medium))
                .frame(width: 18, height: 18)
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { glyph(symbol) }
                if let title {
                    Text(verbatim: title).lineLimit(1).truncationMode(.middle)
                        .font(.system(size: YilanMetrics.labelSize, weight: .medium))
                }
                if menu {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .medium))
                        .frame(width: 12, height: 12)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .animation(reduced ? nil : .easeOut(duration: 0.16), value: expanded)
                        .opacity(0.76)
                }
            }
            .foregroundStyle(active ? Look.jade : Look.paper)
            .padding(.horizontal, width == nil ? 10 : 0)
            .frame(width: width, height: ViewingToolbarLayout.button)
            .overlay(alignment: .bottom) {
                if display.markSelection && active {
                    Capsule().fill(Color.white).frame(width: 12, height: 2).padding(.bottom, 2)
                }
            }
            .frame(width: glassWidth, height: glassWidth == nil ? nil : ViewingToolbarLayout.height)
            .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(YilanItemStyle(selected: expanded, inset: glassWidth == nil ? 2 : 4,
                                    circular: symbol != nil && title == nil && !menu))
        .disabled(!enabled)
        .help(Text(verbatim: customHint ? "" : tooltip ?? Self.hint(help ?? title ?? "", value: value)))
        .accessibilityLabel(Text(verbatim: help ?? title ?? ""))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// 整页界面左上角的返回键（VA5-99）：36 的圆玻璃，整颗能点。看图页和相框页共用，不另写箭头按钮。
struct YilanBackButton: View {
    var label = String(localized: "返回")
    var enabled = true
    let action: () -> Void

    var body: some View {
        ViewingButton(symbol: "chevron.left", help: label, width: ViewingToolbarLayout.button,
                      glassWidth: ViewingToolbarLayout.back, enabled: enabled, action: action)
            .modifier(ViewingGlass())
    }
}

// MARK: - VA4 导航

/// 常驻标题只需要当前目录和上一级。完整祖先、快捷键和菜单状态等点开时再取。
struct ToolbarFolder {
    let path: String
    let name: String
    let parentName: String?

    @MainActor init?(_ model: BrowserModel) {
        guard model.hasOpenedFolder, let folder = model.folderURL else { return nil }
        path = VolumeTable.normalized(folder.standardizedFileURL.path)
        name = FolderDisplayName.name(ofPath: path)
        parentName = model.isVolumeRoot(folder) ? nil
            : FolderDisplayName.name(ofPath: (path as NSString).deletingLastPathComponent)
    }
}

struct ViewingNavigation: View {
    let model: BrowserModel
    let folder: ToolbarFolder
    let layout: ViewingToolbarLayout
    let fileLine: TitleFileLine?
    @State private var anchor = MenuAnchor.Box()
    @State private var menuOpen = false

    private var parent: Bool { model.isGrid || model.showsEmptyFolderCard }
    private var backHelp: String {
        if !parent { return String(localized: "返回网格") }
        if let name = folder.parentName { return String(localized: "返回“\(name)”") }
        return String(localized: "上一级文件夹")
    }

    var body: some View {
        let canGoBack = model.openingFolder == nil && (parent ? model.canGoEnclosing : model.canSwitchToGridFromGallery)
        HStack(spacing: layout.gap) {
            YilanBackButton(label: backHelp, enabled: canGoBack) {
                if parent { model.returnToParentGrid() } else { model.backToOverview() }
            }

            Button(action: showPath) {
                HStack(spacing: 6) {
                    if layout.cover {
                        YilanAlbumCover(items: model.allItems, menuOpen: menuOpen)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(verbatim: folder.name)
                                .font(.system(size: fileLine == nil ? 16 : 14, weight: .semibold))
                                .lineLimit(1).truncationMode(.middle)
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium))
                                .frame(width: 12).opacity(0.7).rotationEffect(.degrees(menuOpen ? 180 : 0))
                        }
                        if let fileLine, layout.titleWidth >= 145 { fileLine }
                    }
                    .shadow(color: model.isGrid ? .black.opacity(0.4) : .clear, radius: 1, y: 0.5)
                }
                .foregroundStyle(.white)
                .frame(width: layout.titleWidth, height: ViewingToolbarLayout.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(YilanItemStyle(selected: menuOpen, inset: 0, radius: 11))
            .background(MenuAnchor(box: anchor))
            .help(Text(verbatim: folder.path))
            .accessibilityLabel(Text(verbatim: FolderTitleButton.help(folder.name)))
            .onReceive(NotificationCenter.default.publisher(for: FolderTitleButton.shotOpenMenu)) { _ in showPath() }
        }
    }

    private func showPath() {
        guard !menuOpen, model.pathMenuWillOpen(), let view = anchor.view, let content = model.pathMenuContent else { return }
        let menu = ContextMenuPresenter.makeMenu(entries: Self.entries(model: model, content: content))
        menuOpen = true
        model.setHovering("pathMenu", true)
        DispatchQueue.main.async {
            PathMenu.present(menu, below: view.bounds, in: view)
            menuOpen = false
            model.setHovering("pathMenu", false)
        }
    }

    /// 历史与父级不是同一个目的地。旧的位置、同级目录和侧栏入口仍用原路径菜单。
    static func entries(model: BrowserModel, content: PathMenuContent) -> [ContextMenuPresenter.Entry] {
        typealias Entry = ContextMenuPresenter.Entry
        let history: [Entry] = [
            Entry(title: String(localized: "后退"), shortcut: model.menuShortcut(.folderBack),
                  enabled: model.canGoBack, run: { model.goBack() }, image: "chevron.backward"),
            Entry(title: String(localized: "前进"), shortcut: model.menuShortcut(.folderForward),
                  enabled: model.canGoForward, run: { model.goForward() }, image: "chevron.forward"),
            .separator
        ]
        var entries = PathMenu.entries(content, onChoose: model.choosePathMenuItem)
        entries.insert(contentsOf: history, at: 2)
        let mode: ViewMode = model.isGrid ? .gallery : .grid
        entries.append(.separator)
        entries.append(Entry(title: mode == .gallery ? String(localized: "画廊视图") : String(localized: "图标视图"),
                             shortcut: model.menuShortcut(.viewToggleMode), enabled: model.canSelectViewMode(mode),
                             run: { model.setViewMode(mode) }, image: mode == .gallery ? "photo" : "square.grid.2x2"))
        return entries
    }
}

// MARK: - VA5 目录范围

struct ToolbarFilterSummary {
    let details: FilterSummary
    let matching: Int
    let total: Int
    let counts: String
    let criteria: String?
    let width: CGFloat

    @MainActor init(_ model: BrowserModel) {
        details = model.filterSummary
        guard let text = details.buttonText else {
            matching = 0
            total = 0
            counts = ""
            criteria = nil
            width = 0
            return
        }
        // 只选类型时复用文件夹计数。附加条件时取面板同一趟算出的匹配数，不计暂留项。
        matching = model.filteredCounts[model.filter, default: 0]
        total = model.allItems.count
        counts = "\(matching)/\(total)"
        let line = counts + " · " + text
        criteria = line
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        width = ceil((line as NSString).size(withAttributes: [.font: font]).width) + 2
    }
}

struct ViewingBrowseTools: View {
    let model: BrowserModel
    let layout: ViewingToolbarLayout
    let filtering: ToolbarFilterSummary
    @Binding var hoveringFilter: Bool
    @State private var arranging = false
    @State private var shownGrouping: DateGrouping?

    /// 完整设置，提示和读屏共用。分组后先写分组，再写组内排序（VA5-110）
    static func summary(order: ItemSortOrder, rule: GroupRule) -> String {
        let key = ArrangementMenu.title(order.key), direction = ArrangementMenu.directionTitle(order.key, ascending: order.ascending)
        guard rule.unit != .none else { return key + " · " + direction }
        return [rule.unit.summary, rule.date.title, ArrangementMenu.directionTitle(.captureTime, ascending: !rule.newestFirst)]
            .joined(separator: " · ") + "\n" + String(localized: "组内按\(key) · \(direction)")
    }

    var body: some View {
        let summary = filtering
        let filter = String(localized: "筛选")
        let arrange = String(localized: "排序与分组")
        let grouped = model.dateGrouping != .none
        let sort = grouped ? model.dateGrouping.buttonTitle : layout.fullSort ? arrange : String(localized: "排序")
        let setting = Self.summary(order: model.sortOrder, rule: model.groupRule)
        let active = summary.criteria != nil
        let filterLabel = layout.filterWidth >= min(summary.width + 58, 126)
            ? summary.criteria ?? filter : active ? summary.counts : filter
        HStack(spacing: 0) {
            if layout.filterWidth > 0 {
                ViewingButton(symbol: "filter", title: layout.browseLabels ? filterLabel : nil,
                              help: Shortcuts.help(filter, .filterPanel), value: summary.criteria ?? "", customHint: active,
                              width: layout.filterWidth, menu: layout.browseLabels, active: active,
                              expanded: model.filterPanelOpen, enabled: !model.batchRunning) {
                    model.toggleFilterPanel()
                }
                .onHover { hoveringFilter = $0 }
                .onDisappear { hoveringFilter = false }
                if layout.clearFilter {
                    ViewingButton(symbol: "xmark", help: Shortcuts.help(String(localized: "清除筛选"), .filterClear),
                                  width: ViewingToolbarLayout.clearSlot, enabled: !model.batchRunning) {
                        model.clearFilterWithToast()
                    }
                }
                YilanDivider(axis: .vertical).frame(width: ViewingToolbarLayout.divider)
            }
            ViewingButton(symbol: "sort", title: layout.browseLabels ? sort : nil, help: arrange,
                          value: setting, tooltip: grouped ? setting : nil,
                          width: layout.sortWidth, menu: layout.browseLabels,
                          active: model.sortIsCustom || grouped, expanded: arranging, enabled: model.canChangeSort && !model.batchRunning) {
                arranging.toggle()
            }
            .popover(isPresented: $arranging, arrowEdge: .bottom) {
                ArrangementMenu(model: model)
            }
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
        .modifier(ViewingGlass())
        .onChange(of: model.folderURL) { arranging = false }
        .onAppear { shownGrouping = model.dateGrouping }
        .task { if ShotHooks.arrangePanel { try? await Task.sleep(for: .seconds(1.5)); arranging = true } }
        // 在面板里换分组也会改按钮的字宽，这时面板要留着
        .onChange(of: layout) {
            if shownGrouping == model.dateGrouping { arranging = false }
            shownGrouping = model.dateGrouping
        }
        .onChange(of: arranging) { model.setHovering("arrangeMenu", arranging) }
        .onDisappear { model.setHovering("arrangeMenu", false) }
    }
}

// MARK: - VA2、VA6、FR1 当前项与放映

private struct DetailPlaybackCommands: View {
    let model: BrowserModel

    var body: some View {
        let plan = model.presentationPlan()
        if !plan.picked && plan.offset > 0 {
            Button("从头开始") {
                model.presentationOptions.fromBeginning = true
                model.startPresentation()
            }
        }
        if plan.photoCount > 0 && plan.videoCount > 0 {
            Button(String(localized: "只放照片 · \(plan.photoCount) 张")) {
                model.startPresentation(photosOnly: true)
            }
        }
    }
}

struct ViewingActions: View {
    let model: BrowserModel
    let layout: ViewingToolbarLayout
    let selecting: Bool
    let canPlay: Bool
    let onFrame: () -> Void
    let onPlay: () -> Void
    @State private var effects = false
    @State private var options = false

    var body: some View {
        HStack(spacing: 0) {
            if layout.frameWidth > 0 {
                itemActions.padding(.trailing, ViewingToolbarLayout.innerGap)
            }
            if !selecting {
                let play = String(localized: "放映")
                ViewingButton(symbol: "play.rectangle", title: layout.actionLabels ? play : nil,
                              help: canPlay ? Shortcuts.help(play, .slideshow) : String(localized: "没有可放映的照片或视频"),
                              width: layout.playWidth, enabled: canPlay, action: onPlay)
                    .contextMenu {
                        // 单击始终直接放映。右键保留从头、仅放照片两个已有的开始动作。
                        if !model.isGrid && canPlay {
                            DetailPlaybackCommands(model: model)
                        }
                    }
            }
            if model.isGrid {
                if !selecting { YilanDivider(axis: .vertical).frame(width: ViewingToolbarLayout.divider) }
                let title = String(localized: "放映选项")
                ViewingButton(symbol: "slider.horizontal.3", title: selecting && layout.actionLabels ? title : nil,
                              help: canPlay ? title : String(localized: "请先选择照片或视频"),
                              width: selecting ? layout.actionWidth - 2 * ViewingToolbarLayout.groupInset : ViewingToolbarLayout.button,
                              glassWidth: selecting ? layout.actionWidth : nil,
                              expanded: options, enabled: canPlay) {
                    options.toggle()
                }
                .popover(isPresented: $options, arrowEdge: .bottom) {
                    SlideshowOptionsView(model: model)
                }
            }
        }
        .padding(.horizontal, selecting ? 0 : ViewingToolbarLayout.groupInset)
        .padding(.vertical, selecting ? 0 : 2)
        .modifier(ViewingGlass())
        .onChange(of: model.folderURL) { dismiss() }
        .onChange(of: model.current?.url) { dismiss() }
        .onChange(of: model.slideshow != nil) { dismiss() }
        .onChange(of: layout) { dismiss() }
        .onChange(of: selecting) { dismiss() }
        .onChange(of: model.presentationOptions.reopened) { if !model.canStartPresentation { return }; options = true }
        .onChange(of: effects || options) { model.setHovering("viewingMenu", effects || options) }
        .onDisappear { model.setHovering("viewingMenu", false) }
    }

    private func dismiss() {
        options = false
        effects = false
    }

    private var itemActions: some View {
        let effect = model.presentedViewingEffect
        let active = effect != .plain
        let title = String(localized: "特效")
        let enabled = !model.batchRunning && model.current != nil && model.failure == nil
        return HStack(spacing: ViewingToolbarLayout.innerGap) {
            if layout.effectWidth > 0 {
                ViewingButton(symbol: "sparkles",
                              title: layout.actionLabels ? title : nil, help: title,
                              value: effect.title, width: layout.effectWidth, menu: layout.actionLabels,
                              active: active, expanded: effects, enabled: enabled) {
                    effects.toggle()
                }
                .popover(isPresented: $effects, arrowEdge: .bottom) {
                    ViewingEffectsMenu(model: model)
                }
            }
            if let frame = model.frameActionTitle {
                ViewingButton(symbol: "photo.artframe", title: layout.actionLabels ? frame : nil, help: frame,
                              width: layout.frameWidth, enabled: enabled, action: onFrame)
            }
        }
    }
}
