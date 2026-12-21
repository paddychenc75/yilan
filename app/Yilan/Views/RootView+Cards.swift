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
            GridCollection(model: model, items: model.items, folders: model.subfolders, noMatchRow: model.showsGridNoMatchRow,
                           selection: model.grid.selection,
                           ratings: model.displayRatings, size: model.gridSize,
                           viewport: CGSize(width: width, height: size.height),
                           sideMargin: DockGeometry.gridSideMargin(docked: layout.docked), scrollRequest: model.gridScrollRequest,
                           dimmed: model.gridDragging, hiddenThumbnail: gridHiddenThumbnail(layout),
                           previewSeen: model.cameraPreviewSeen, tags: model.displayTags,
                           protectedURLs: model.displayProtected, pairBadges: model.displayPairBadges)
                .frame(width: width, height: size.height)
            // 顶部和底部各一段渐暗（spec V1-09）。v0.8 第二轮底栏不带玻璃（UI-73）：底栏那一段（离底 12 + 高 40）铺实底，
            // 格子滚到底栏后面时不透出来（设计稿里网格区域到底栏的线为止），实底上面再接一小段渐暗
            VStack(spacing: 0) {
                Look.gridFadeTop.frame(height: 74)
                Spacer(minLength: 0)
                if !model.hasOpenedFolder { Look.gridFadeBottom.frame(height: 86) }
            }
            .allowsHitTesting(false)
            if model.hasOpenedFolder {
                // v0.8 第二轮（UI-73）：不带玻璃，离窗口底 12。实底和底栏放在同一组里画：
                // 单独放在网格上面的纯色层会被 AppKit 的网格盖住（只有和控件在一组时才画在网格上面）
                ZStack(alignment: .bottom) {
                    VStack(spacing: 0) {
                        Look.gridFadeBottomShort.frame(height: Self.gridFloorFade)
                        GridStage.color.frame(height: Look.gridBarBottom + GridInfoBar.height)
                    }
                    .allowsHitTesting(false)
                    gridInfoBar
                        .frame(width: layout.gridBarWidth)
                        .padding(.bottom, Look.gridBarBottom)
                }
                .frame(width: size.width, height: size.height, alignment: .bottom)
            }
            // 按键评星的闪现：信息条上方（spec V4-04）
            StarBar(rating: model.ratingFlash?.value ?? model.currentRating ?? 0, enabled: true, flash: model.ratingFlash)
                .frame(width: size.width, height: size.height, alignment: .bottom)
                .padding(.bottom, Look.gridBarBottom + GridInfoBar.height + 12)
                .opacity(model.ratingFlash != nil && model.pendingDelete == nil ? 1 : 0)
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.2), value: model.ratingFlash != nil)
            // ⌃ 快捷键的标签闪现：信息条上方（TG8-05）
            if let flash = model.tagFlash, model.pendingDelete == nil {
                TagFlashView(flash: flash)
                    .frame(width: size.width, height: size.height, alignment: .bottom)
                    .padding(.bottom, Look.gridBarBottom + GridInfoBar.height + 12)
                    .transition(.opacity)
                    .id(flash.serial)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// 底栏实底上面的渐暗高度
    static let gridFloorFade: CGFloat = 24

    /// 图标视图底栏（v0.8 第二轮 UI-73）：只选中一项时是文件信息行（和缩略图栏上的同一行，UI-54）；
    /// 没选中、选了多项时左边“文件夹 · N 项”（UI-T13），多选时右边“合计 X”（UI-T14）
    /// v0.8 第六部分（GF-27、GF-28）：选了不止一格（文件夹也算）时左边照没选中时写，右边只加选中照片的大小、只选了文件夹时不写；
    /// 只选中一个文件夹格子时左边写文件夹名、右边写“文件夹”
    var gridInfoBar: GridInfoBar {
        if model.grid.isMultiple {
            return GridInfoBar(left: .summary(text: model.gridBarFolderText),
                               trailing: model.selectionCount > 0 ? model.selectionSummary.totalText : "",
                               size: model.gridSize, onSize: { model.setGridSize($0) })
        }
        if let only = model.grid.only, model.isFolderEntry(only) {
            // 画板 557：名字靠左、“文件夹”靠右（和多选时左右分开的排法一样），不是照片那种居中的文件信息行
            return GridInfoBar(left: .summary(text: FolderDisplayName.name(of: only)), trailing: String(localized: "文件夹"),
                               size: model.gridSize, onSize: { model.setGridSize($0) })
        }
        guard let item = model.current else {
            return GridInfoBar(left: .summary(text: model.gridBarFolderText),
                               size: model.gridSize, onSize: { model.setGridSize($0) })
        }
        let trailing = model.gridItemTrailing
        let tags = model.currentTags
        let meta = DockMeta(name: item.name, dimensions: trailing?.dims, trailing: trailing?.rest ?? "", failed: false,
                            tag: model.cameraPreviewSeen.contains(item.url) || model.gridCameraPreviewSize != nil ? Self.previewTagText : nil,
                            tagColors: FinderTags.dotColors(tags), tagNames: FinderTags.joinedNames(tags),
                            locked: model.currentShowsProtected, lockHelp: model.currentProtectionText,
                            liveFormat: trailing?.live)
        return GridInfoBar(left: .file(meta), size: model.gridSize, onSize: { model.setGridSize($0) },
                           previewPopover: previewPopoverHook, tagsPanel: tagsPanelHook)
    }

    /// 右上角的计数（spec V1-14）；空列表时不显示
    /// v0.8 第六部分（GF-20 至 GF-25）：“项”只数照片；有子文件夹时前面加“N 个文件夹”，选了文件夹格子时加“已选 N 个文件夹”
    var gridCounter: GridCounterPill.Content? {
        guard model.isGrid, model.hasOpenedFolder else { return nil }
        if model.grid.isMultiple {
            let photos = model.selectionCount
            let folders = model.grid.selection.count - photos
            return folders > 0 ? .selectedFolders(folders: folders, items: photos) : .selected(photos)
        }
        if let i = model.currentIndex { return .position(index: i, total: model.items.count) }
        if !model.subfolders.isEmpty {
            return .folders(model.subfolders.count, items: model.allItems.isEmpty ? nil : model.items.count)
        }
        return .total(model.items.count)
    }

    /// 多选、没有选中时的信息面板（spec V10-04、V10-05）
    var gridSummaryPanel: GridSummaryPanel {
        // 选中里有照片也有文件夹时只讲照片（GF-30）
        if model.isMultiSelection {
            let s = model.selectionSummary
            return GridSummaryPanel(title: String(localized: "所选项目", comment: "信息面板标题：图标视图多选（UI-T11）"),
                                    // 选了几项只在标题栏右边写一次（UI-71），面板里只写构成“4 张图片 · 1 个视频”
                                    lines: [s.composition],
                                    totalSize: s.sizeText,
                                    onClose: { model.setInfoVisible(false) }, onReveal: { model.perform(.reveal) })
        }
        return GridSummaryPanel(title: model.folderURL.map { FolderDisplayName.name(of: $0) } ?? "", lines: [model.folderCountText],
                                totalSize: GridSummary(model.allItems, size: model.entryBytes).sizeText,
                                onClose: { model.setInfoVisible(false) },
                                onReveal: { if let folder = model.folderURL { NSWorkspace.shared.activateFileViewerSelecting([folder]) } })
    }

    // MARK: - 卡片

    /// 欢迎页、空文件夹、筛选为空的卡片上下居中在“离顶 64 到离底 14”这一段（第二轮设计稿 style.css `.card-base{inset:64px 0 14px}`）：
    /// 1280 × 800 时卡片中线在 425（画板 547、551 的 DOM 实测；原来按画板 516、524 的 .welc8 从 56 起算成 428，低 3 点）。
    /// 窗口矮于 550 时是 54 到离底 12（material.css `.short .card-base{inset-block:54px 12px}`）。
    /// v0.8 第二轮起边栏停不停靠都这样排（规格 7.11 作废了 SB-29“收起时和 0.7 一样”）
    static let dockedCardTop: CGFloat = 64
    static let dockedCardBottom: CGFloat = 14
    static let shortCardTop: CGFloat = 54
    static let shortCardBottom: CGFloat = 12

    /// 窗口矮于 550 时欢迎页用紧凑的排法（style.css `#app.short`）
    static let compactCardHeight: CGFloat = 550

    /// 状态卡片（v0.8 第二轮 UI-80 至 UI-87）：都不带玻璃。欢迎页、空文件夹自己画底（VP-36，WelcomeBackdrop、VacantBackdrop），
    /// 底放在这一层最下面（zIndex −1），不盖住标题栏
    @ViewBuilder
    func cards(_ size: CGSize, docked: Bool) -> some View {
        let short = size.height < Self.compactCardHeight
        let cardTop = short ? Self.shortCardTop : Self.dockedCardTop
        let cardBottom = short ? Self.shortCardBottom : Self.dockedCardBottom
        if let failure = model.failure, let item = model.current {
            ErrorCard(name: item.name, failure: failure, isVideo: item.kind == .video, hasNext: model.canGoNext,
                      onReveal: model.revealCurrentInFinder, onNext: model.next)
                .offset(y: -34)
                .onHover { model.setHovering("card", $0) }
        } else if model.showsEmptyFolderCard {
            // 什么都没有的文件夹（GF-70）；只有子文件夹时显示文件夹格子，不出这张卡片（GF-65）
            VacantBackdrop()
                .frame(width: size.width, height: size.height)
                .zIndex(-1)
            DockedCardLayout(top: cardTop, bottom: cardBottom) {
                EmptyFolderCard(folderName: model.folderURL.map { FolderDisplayName.name(of: $0) } ?? "",
                                onOpen: model.showOpenPanel)
            }
        } else if model.showsEmptyFilterResult {
            DockedCardLayout(top: cardTop, bottom: cardBottom) {
                EmptyFilterResultCard(condition: filterConditionText, onClear: model.clearFilterWithToast)
                    .onHover { model.setHovering("card", $0) }
            }
        } else if !model.hasOpenedFolder {
            WelcomeBackdrop()
                .frame(width: size.width, height: size.height)
                .zIndex(-1)
            DockedCardLayout(top: cardTop, bottom: cardBottom) {
                WelcomeCard(
                    recents: model.recents.existing(limit: 3),
                    compact: size.height < Self.compactCardHeight,
                    onOpen: model.showOpenPanel,
                    onOpenRecent: { model.open($0.url) },
                    onRemoveRecent: { model.recents.remove($0) },
                    onShowShortcuts: { model.perform(.cheatSheet) }
                )
            }
        }
    }
}

/// 欢迎卡片、空文件夹卡片的摆法：放得下时在“离顶 top 到离底 bottom”这一段里上下居中，放不下（窗口很矮）时退回在整块里居中（0.7）；
/// 左右总是居中。top 为 0 就是 0.7 的摆法
struct DockedCardLayout: Layout {
    var top: CGFloat
    var bottom: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(bounds.size))
            let y = Self.centerY(height: bounds.height, card: size.height, top: top, bottom: bottom)
            view.place(at: CGPoint(x: bounds.midX, y: bounds.minY + y), anchor: .center, proposal: ProposedViewSize(bounds.size))
        }
    }

    /// 卡片中线离这一块顶边多远
    static func centerY(height: CGFloat, card: CGFloat, top: CGFloat, bottom: CGFloat = 0) -> CGFloat {
        card <= height - top - bottom ? top + (height - top - bottom) / 2 : height / 2
    }
}

/// 图标视图的背景色（v0.8 第二轮 VP-25：material.css `#app.in-grid` #161719）
enum GridStage {
    static let color = Look.gridStage
    static var background: some View { color }
}
