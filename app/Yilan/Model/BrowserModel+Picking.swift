import Foundation
import Observation

/// 打开时冻结有序列表，目录刷新不会扩大导出范围。草稿和待确认的操作只属于本次编辑。
@MainActor @Observable
final class FrameSessionRequest {
    enum Exit: Equatable {
        case back
        case navigate(URL, asFolder: Bool, via: OpenRoute)
    }

    let id = UUID()
    let items: [MediaItem]
    let skippedFolders: [FrameFolderSkip]
    let session = FrameSession()
    let resumeVideo: URL?
    var pendingExit: Exit?

    init(items: [MediaItem], skippedFolders: [FrameFolderSkip], resumeVideo: URL?) {
        self.items = items
        self.skippedFolders = skippedFolders
        self.resumeVideo = resumeVideo
    }

    /// 关掉“放弃未导出的更改？”（等于继续编辑）或出错提示（等于“好”）。没有框开着时返回 false
    func dismissDialog() -> Bool {
        if pendingExit != nil { pendingExit = nil; return true }
        if session.notice != nil { session.notice = nil; return true }
        return false
    }
}

extension BrowserModel {
    func requestFrames(_ sources: [MediaItem], skipping folders: [Subfolder] = []) {
        // 删除、移动前还在核对，或正在动文件：等它完，不然确认框会被相框盖住
        guard frameRequest == nil, !sources.isEmpty, canSwitchView, slideshow == nil, !trashBusy, !pairCheckRunning else { return }
        closeFilterPanel()
        cancelNavigationForFrame()
        let resume = video.isPlaying ? video.item?.url : nil
        if resume != nil { video.pause() }
        frameRequest = FrameSessionRequest(items: sources, skippedFolders: folders.map { FrameFolderSkip(id: $0.url) },
                                           resumeVideo: resume)
    }

    /// 保留真正的目录栏。选帧、检查、导出、结果页和确认期间不响应换目录。
    var frameSidebarEnabled: Bool {
        guard let request = frameRequest else { return true }
        let session = request.session
        return session.step == .editing && !session.importing && session.notice == nil && request.pendingExit == nil
    }

    func queueFrameNavigation(_ url: URL, asFolder: Bool, via: OpenRoute) {
        guard frameRequest != nil, frameSidebarEnabled else { return }
        sidebar.closeOverlayOnOpen = nil
        closeSidebarOverlay()
        requestFrameExit(.navigate(url, asFolder: asFolder, via: via))
    }

    func frameBack() {
        guard let request = frameRequest, request.pendingExit == nil, !closeSidebarOverlay() else { return }
        let session = request.session
        switch session.step {
        case .checking, .writing: session.stop()
        case .confirm: session.step = .editing
        default: requestFrameExit(.back)
        }
    }

    private func requestFrameExit(_ exit: FrameSessionRequest.Exit) {
        guard let request = frameRequest else { return }
        if request.session.dirty {
            request.pendingExit = exit
        } else {
            finishFrame(request, exit: exit)
        }
    }

    /// SwiftUI 关闭确认框时可能已清掉绑定，使用 presenting 冻结的目标，并核对会话。
    func finishFrame(_ request: FrameSessionRequest, exit: FrameSessionRequest.Exit) {
        guard frameRequest === request, request.session.step != .writing else { return }
        request.session.stop()
        frameRequest = nil
        switch exit {
        case .back:
            if let url = request.resumeVideo, video.item?.url == url, current?.url == url { video.play() }
        case let .navigate(url, asFolder, via):
            if via == .sidebar && mainWindowIsKey {
                visitSidebarFolder(url)
            } else {
                open(url, asFolder: asFolder, via: via)
            }
        }
    }

    func backToOverview() {
        guard !isGrid else { return }
        setViewMode(.grid, remember: false)
    }

    func beginPicking() {
        guard isGrid, !batchRunning else { return }
        pickingMode = true
        hiddenPicks.removeAll()
        deselectAllInGrid()
    }

    func endPicking() {
        guard isGrid, !batchRunning else { return }
        pickingMode = false
        hiddenPicks.removeAll()
        deselectAllInGrid()
    }

    /// 分组时目录也可勾选，媒体操作另通过 selectedItems 提取。旧标题的过期目标不可选。
    func changeVisiblePicks(_ targets: Set<URL>, invert: Bool = false) {
        guard isGrid, !batchRunning else { return }
        let urls = visiblePickURLs
        let visible = targets.intersection(urls)
        guard !visible.isEmpty else { return }
        pickingMode = true
        var next = grid
        if invert { next.selection.formSymmetricDifference(visible) }
        else if visible.isSubset(of: next.selection) { next.selection.subtract(visible) }
        else { next.selection.formUnion(visible) }
        if next.focus == nil { next.focus = urls.first(where: visible.contains) }
        setGridSelection(next)
    }

    /// 菜单和 ⌥⌘A 使用同一范围。非选片态仍能清除单一的活动格子。
    func cancelVisibleSelection() {
        if isPicking { clearVisiblePicks() } else { deselectAllInGrid() }
    }

    func clearVisiblePicks() {
        guard isGrid, !batchRunning else { return }
        var next = grid
        next.selection.subtract(visiblePickURLs)
        setGridSelection(next)
    }

    /// GridSelection 的传统方向键在空选时只选中焦点。选片模式把焦点单独移动，
    /// 计算目标时临时提供起点，不向实际勾选写入该项。
    var navigationGrid: GridSelectionState {
        if pickingMode, grid.selection.isEmpty, let focus = grid.focus { return .single(focus) }
        return grid
    }

    func moveGridRange(to target: GridSelectionState, extend: Bool) {
        guard extend, let url = target.focus else { moveGridFocus(target); return }
        var start = grid
        if start.anchor == nil { start.anchor = start.focus }
        moveGridFocus(GridSelection.shiftClick(url, state: start, items: gridEntryURLs), extending: true)
    }

    func moveGridFocus(_ moved: GridSelectionState, extending: Bool = false) {
        if extending { pickingMode = true }
        var next = moved
        if pickingMode && !extending {
            next = grid
            next.focus = moved.focus
        }
        setGridSelection(next, scrollToFocus: true)
    }
}
