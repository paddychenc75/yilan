import SwiftUI

extension RootView {
    var toolbarSelecting: Bool { model.isPicking }
    var canShowToolbarSlideshow: Bool { model.canStartPresentation }

    func toggleToolbarSelection() {
        if toolbarSelecting { model.endPicking() } else { model.beginPicking() }
    }

    func addFrameToCurrent() {
        if let item = model.stageItem ?? model.current { model.requestFrames([item]) }
    }

    func startToolbarSlideshow() { model.startPresentation() }

    private func showSelectionMenu(_ items: [FileMenuItem]) {
        ContextMenuPresenter.show(items, upward: true, openWith: { [model] in model.openWithItems() }) { [model] in
            model.perform($0)
        }
    }

    @ViewBuilder
    private var selectionTools: some View {
        let rating = model.ratingMenuItem(.gridItem)
        ViewingButton(symbol: "star", title: String(localized: "评星"), width: 72, enabled: rating.enabled) {
            if let choices = rating.submenu { showSelectionMenu(choices) }
        }
        ViewingButton(symbol: "tag", title: String(localized: "标签"), width: 72, enabled: model.canEditTags) {
            showSelectionMenu(model.fileMenu(.gridItem).filter {
                if case .tagRow = $0.kind { return true }
                return $0.action == .tagsPanel
            })
        }
        ViewingButton(symbol: "folder", title: String(localized: "整理"), width: 94) {
            showSelectionMenu(model.fileMenu(.gridItem).filter { $0.action == .copyTo || $0.action == .moveTo })
        }
    }

    @ViewBuilder
    func selectionBar(width: CGFloat) -> some View {
        let picking = toolbarSelecting
        let all = model.visiblePickCount > 0 && model.pickedVisibleCount == model.visiblePickCount && picking
        let compact = width < 750
        let selected = model.selectedItems
        let count = model.grid.selection.count
        HStack(spacing: compact ? 4 : 10) {
            if model.visiblePickCount > 0 {
                let title = all ? String(localized: "取消全选") : String(localized: "全选")
                ViewingButton(symbol: all ? "square.dashed" : "square.grid.2x2",
                              title: compact && picking ? nil : title, help: title, width: compact && picking ? 32 : 98) {
                    if !picking { model.beginPicking() }
                    model.changeVisiblePicks(Set(model.visiblePickURLs))
                }
                if picking && !all && model.pickedVisibleCount > 0 {
                    let invert = String(localized: "反选")
                    ViewingButton(symbol: "circle.lefthalf.filled", title: compact ? nil : invert,
                                  help: invert, width: compact ? 32 : 78) {
                        model.changeVisiblePicks(Set(model.visiblePickURLs), invert: true)
                    }
                }
            }
            if picking {
                YilanDivider(axis: .vertical)
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(format: String(localized: "已选 %lld 项"), count))
                        .fontWeight(.medium).monospacedDigit()
                    if !model.hiddenPicks.isEmpty {
                        Text(String(format: String(localized: "另有 %lld 项已隐藏"), model.hiddenPicks.count))
                            .font(.system(size: YilanMetrics.captionSize)).foregroundStyle(YilanColor.textSecondary)
                    } else if !compact && count > 0 {
                        let dirs = count - selected.count
                        let parts = [selected.isEmpty ? nil : model.selectionSummary.composition,
                                     dirs > 0 ? String(format: String(localized: "%lld 个文件夹"), dirs) : nil]
                        Text(verbatim: parts.compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: YilanMetrics.captionSize)).foregroundStyle(YilanColor.textSecondary)
                    }
                }.lineLimit(1).modifier(TagsPanelAnchor(hook: tagsPanelHook))
                Spacer(minLength: 0)
                if width > 970 { GridSizeSlider(size: model.gridSize, onSize: model.setGridSize) }
                if selected.isEmpty {
                    if let only = model.grid.only, let folder = model.subfolders.first(where: { $0.url == only }) {
                        ViewingButton(symbol: "folder", title: String(localized: "打开"), width: 88) { model.enterFolder(folder) }
                    }
                } else {
                    if width >= 1180 { selectionTools }
                    let play = String(format: String(localized: "放映所选 · %lld 项"), selected.count)
                    if let frame = model.frameActionTitle {
                        ViewingButton(symbol: "photo.artframe", title: compact ? nil : frame,
                                      help: frame, width: compact ? 32 : 116) { model.perform(.addFrame) }
                    }
                    ViewingButton(symbol: "ellipsis", help: String(localized: "更多"), width: 32) {
                        showSelectionMenu(model.fileMenu(.gridItem))
                    }
                    Button(action: startToolbarSlideshow) {
                        HStack(spacing: 6) {
                            Image(systemName: "play.rectangle")
                            if width > 520 { Text(verbatim: play) }
                        }.fontWeight(.semibold).padding(.horizontal, 14).frame(height: YilanMetrics.row)
                    }
                    .buttonStyle(YilanActionStyle(.primary, height: YilanMetrics.row, minWidth: YilanMetrics.row, horizontalPadding: 0))
                    .help(play).accessibilityLabel(play)
                    .disabled(!canShowToolbarSlideshow)
                }
            } else {
                gridInfoBar
            }
        }
        .frame(width: width, height: GridInfoBar.height)
        .overlay(alignment: .top) { YilanDivider() }
        .disabled(model.batchRunning)
    }
}
