import AppKit
import SwiftUI

/// RootView 的图标视图和卡片（v0.8 第二轮界面准备提交从 RootView.swift 原样挪出，丙包负责）：
/// 图标视图那一层、信息条、计数内容、多选时的信息面板、欢迎 / 空文件夹 / 出错 / 空结果卡片
extension RootView {
    /// 空结果卡片里的条件：类型（不是全部时）+ 摘要，例如“视频 · ≥5 星”
    var filterConditionText: String {
        var parts: [String] = []
        switch model.filter {
        case .images: parts.append(String(localized: "图片"))
        case .videos: parts.append(String(localized: "视频"))
        case .all: break
        }
        return (parts + model.filterSummary.parts).joined(separator: " · ")
    }

    // MARK: - 图标视图（设计稿 11）

    /// 网格的宽度就是窗口宽度：信息面板浮在缩略图上面，开关面板时缩略图不重新排列（spec V10-02，和画廊视图一致）
    func gridWidth(_ size: CGSize) -> CGFloat { size.width }

    func gridStage(_ layout: StageLayout) -> some View {
        let size = layout.size
        let width = gridWidth(size)
        return ZStack(alignment: .topLeading) {
            GridCollection(model: model, items: model.items, selection: model.grid.selection,
                           ratings: model.displayRatings, size: model.gridSize,
                           viewport: CGSize(width: width, height: size.height),
                           sideMargin: DockGeometry.gridSideMargin(docked: layout.docked), scrollRequest: model.gridScrollRequest,
                           dimmed: model.gridDragging, hiddenThumbnail: gridHiddenThumbnail(layout),
                           previewSeen: model.cameraPreviewSeen, tags: model.displayTags,
                           protectedURLs: model.displayProtected, pairBadges: model.displayPairBadges)
                .frame(width: width, height: size.height)
            // 顶部和底部各一段渐暗（spec V1-09）
            VStack(spacing: 0) {
                LinearGradient(stops: [.init(color: GridStage.color.opacity(0.96), location: 0.45), .init(color: GridStage.color.opacity(0), location: 1)],
                               startPoint: .top, endPoint: .bottom).frame(height: 74)
                Spacer(minLength: 0)
                LinearGradient(stops: [.init(color: GridStage.color.opacity(0.94), location: 0.2), .init(color: GridStage.color.opacity(0), location: 1)],
                               startPoint: .bottom, endPoint: .top).frame(height: 86)
            }
            .allowsHitTesting(false)
            if model.hasOpenedFolder {
                gridInfoBar
                    .frame(width: layout.gridBarWidth)
                    .padding(.bottom, 16)
                    .frame(width: size.width, height: size.height, alignment: .bottom)
            }
            // 按键评星的闪现：信息条上方（spec V4-04）
            StarBar(rating: model.ratingFlash?.value ?? model.currentRating ?? 0, enabled: true, flash: model.ratingFlash)
                .frame(width: size.width, height: size.height, alignment: .bottom)
                .padding(.bottom, 16 + GridInfoBar.height + 12)
                .opacity(model.ratingFlash != nil && model.pendingDelete == nil ? 1 : 0)
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.2), value: model.ratingFlash != nil)
            // ⌃ 快捷键的标签闪现：信息条上方（TG8-05）
            if let flash = model.tagFlash, model.pendingDelete == nil {
                TagFlashView(flash: flash)
                    .frame(width: size.width, height: size.height, alignment: .bottom)
                    .padding(.bottom, 16 + GridInfoBar.height + 12)
                    .transition(.opacity)
                    .id(flash.serial)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    var gridInfoBar: GridInfoBar {
        let folder = model.folderURL.map { FolderDisplayName.name(of: $0) } ?? ""
        if model.isMultiSelection {
            let s = model.selectionSummary
            return GridInfoBar(left: .summary(title: s.selectedText, detail: s.composition), trailing: s.totalText,
                               size: model.gridSize, onSize: { model.setGridSize($0) })
        }
        guard let item = model.current else {
            return GridInfoBar(left: .summary(title: folder, detail: model.listCountText),
                               trailing: model.items.isEmpty ? "" : model.listSummary.totalText,
                               size: model.gridSize, onSize: { model.setGridSize($0) })
        }
        let trailing = model.gridItemTrailing
        let tags = model.currentTags
        return GridInfoBar(left: .file(name: item.name, tag: model.cameraPreviewSeen.contains(item.url) || model.gridCameraPreviewSize != nil ? Self.previewTagText : nil,
                                       tagColors: FinderTags.dotColors(tags), tagNames: FinderTags.joinedNames(tags),
                                       locked: model.currentShowsProtected, lockHelp: model.currentProtectionText),
                           dims: trailing?.dims, trailing: trailing?.rest ?? "", liveFormat: trailing?.live,
                           size: model.gridSize, onSize: { model.setGridSize($0) },
                           previewPopover: previewPopoverHook, tagsPanel: tagsPanelHook)
    }

    /// 右上角的计数（spec V1-14）；空列表时不显示
    var gridCounter: GridCounterPill.Content? {
        guard model.isGrid, model.hasOpenedFolder else { return nil }
        if model.isMultiSelection { return .selected(model.grid.selection.count) }
        if let i = model.currentIndex { return .position(index: i, total: model.items.count) }
        return .total(model.items.count)
    }

    /// 多选、没有选中时的信息面板（spec V10-04、V10-05）
    var gridSummaryPanel: GridSummaryPanel {
        if model.isMultiSelection {
            let s = model.selectionSummary
            return GridSummaryPanel(title: s.selectedText, lines: [s.composition], totalSize: s.sizeText,
                                    onClose: { model.setInfoVisible(false) }, onReveal: { model.perform(.reveal) })
        }
        return GridSummaryPanel(title: model.folderURL.map { FolderDisplayName.name(of: $0) } ?? "", lines: [model.folderCountText],
                                totalSize: GridSummary(model.allItems, size: model.entryBytes).sizeText,
                                onClose: { model.setInfoVisible(false) },
                                onReveal: { if let folder = model.folderURL { NSWorkspace.shared.activateFileViewerSelecting([folder]) } })
    }

    // MARK: - 卡片

    /// 边栏停靠时，欢迎卡片、空文件夹卡片在看图区里上下也居中：标题栏下沿（56）到窗口底的中间，
    /// 1280 × 800 时卡片中线在 428（画板 516、524 的 .welc8 从 56 起）；不停靠时照 0.7 在整个窗口里居中
    static let dockedCardTop: CGFloat = 56

    @ViewBuilder
    func cards(_ size: CGSize, docked: Bool) -> some View {
        if let failure = model.failure, let item = model.current {
            ErrorCard(name: item.name, failure: failure, hasNext: model.canGoNext,
                      onReveal: model.revealCurrentInFinder, onNext: model.next)
                .offset(y: -34)
                .onHover { model.setHovering("card", $0) }
        } else if model.hasOpenedFolder && model.allItems.isEmpty {
            DockedCardLayout(top: docked ? Self.dockedCardTop : 0) {
                EmptyFolderCard(sidebarVisible: model.sidebarShown, folderName: model.folderURL.map { FolderDisplayName.name(of: $0) } ?? "",
                                onOpen: model.showOpenPanel)
            }
        } else if model.showsEmptyFilterResult {
            EmptyFilterResultCard(condition: filterConditionText, onClear: model.clearFilterWithToast)
                .onHover { model.setHovering("card", $0) }
        } else if !model.hasOpenedFolder {
            DockedCardLayout(top: docked ? Self.dockedCardTop : 0) {
                WelcomeCard(
                    recents: model.recents.existing(limit: 3),
                    onOpen: model.showOpenPanel,
                    onOpenRecent: { model.open($0.url) },
                    onRemoveRecent: { model.recents.remove($0) }
                )
            }
        }
    }
}

/// 欢迎卡片、空文件夹卡片的摆法：放得下时在“离顶 top 到底”这一段里上下居中，放不下（窗口很矮）时退回在整块里居中（0.7）；
/// 左右总是居中。top 为 0 就是 0.7 的摆法
struct DockedCardLayout: Layout {
    var top: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(bounds.size))
            let y = Self.centerY(height: bounds.height, card: size.height, top: top)
            view.place(at: CGPoint(x: bounds.midX, y: bounds.minY + y), anchor: .center, proposal: ProposedViewSize(bounds.size))
        }
    }

    /// 卡片中线离这一块顶边多远
    static func centerY(height: CGFloat, card: CGFloat, top: CGFloat) -> CGFloat {
        card <= height - top ? top + (height - top) / 2 : height / 2
    }
}

/// 图标视图的背景色（设计稿 .gstage：#0c0c0e）
enum GridStage {
    static let color = Color(red: 12 / 255, green: 12 / 255, blue: 14 / 255)
    static var background: some View { color }
}
