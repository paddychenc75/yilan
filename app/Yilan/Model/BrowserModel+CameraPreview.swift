import Foundation

/// 相机预览图气泡的内容（v0.6 PV2）
struct CameraPreviewPopoverContent: Equatable, Sendable {
    let body: String
    /// 有没有「导出为 JPEG」按钮（简洁模式里没有，spec PV2-05）
    let showsExport: Bool
    /// 按钮能不能点（正在导出时置灰，spec PV2-03）
    let canExport: Bool
}

/// 相机预览图的提示（v0.6 PV1–PV3）
extension BrowserModel {
    // MARK: - PV1 黄色「预览」角标

    /// 某个文件缩略图上的类型角标（缩略图栏、图标视图共用）
    func typeBadge(for item: MediaItem, thumbnail: Thumbnail?) -> TypeBadge? {
        TypeBadge.make(for: item, thumbnail: thumbnail, previewSeen: cameraPreviewSeen.contains(item.url))
    }

    // MARK: - PV2 可点的黄标和气泡

    /// 气泡开着（只对它弹出时的那个文件算数：切到别的文件就关了，spec PV2-04）
    var cameraPreviewPopoverOpen: Bool { cameraPreviewPopoverURL != nil && cameraPreviewPopoverURL == current?.url }

    var cameraPreviewPopoverContent: CameraPreviewPopoverContent {
        if has(.edit) {
            return CameraPreviewPopoverContent(
                body: String(localized: "macOS 暂时还不支持这台相机的 RAW，一览改为显示相机存在文件里的 JPEG 预览图。可以照常翻看、放大、打星和删除；要编辑，先「导出为 JPEG」。macOS 支持这台相机后会自动换成完整解码。"),
                showsExport: true, canExport: canExportCurrent)
        }
        return CameraPreviewPopoverContent(
            body: String(localized: "macOS 暂时还不支持这台相机的 RAW，一览改为显示相机存在文件里的 JPEG 预览图。可以照常翻看、放大和删除。macOS 支持这台相机后会自动换成完整解码。"),
            showsExport: false, canExport: false)
    }

    /// 点黄标：开着就关，关着就开。
    /// 气泡开着时点黄标，系统会先因为「点了气泡外面」把它关掉，紧接着才轮到黄标的点按：刚关掉的这一下不再打开
    func toggleCameraPreviewPopover(now: Date = Date()) {
        if cameraPreviewPopoverOpen {
            closeCameraPreviewPopover(now: now)
            return
        }
        if let closed = cameraPreviewPopoverClosedAt, now.timeIntervalSince(closed) < 0.35 { return }
        guard let item = current else { return }
        // 说明卡和气泡不同时出现：说明卡淡出（0.15 秒），这次不算看过；在这张图上不再回来（设计师修改意见 1）
        if hint == .cameraPreview || hintQueue.contains(.cameraPreview) {
            hintQueue.removeAll { $0 == .cameraPreview }
            if hint == .cameraPreview { dismissHint(.cameraPreview, fade: 0.15) }
            cameraPreviewHintHeldFor = item.url
        }
        cameraPreviewPopoverURL = item.url
    }

    func closeCameraPreviewPopover(now: Date = Date()) {
        guard cameraPreviewPopoverURL != nil else { return }
        cameraPreviewPopoverURL = nil
        cameraPreviewPopoverClosedAt = now
    }

    /// 气泡里的「导出为 JPEG」：和 ⇧⌘E 完全一样，同时关掉气泡（spec PV2-03）
    func exportFromCameraPreviewPopover() {
        closeCameraPreviewPopover()
        exportCurrentAsJPEG()
    }

    // MARK: - PV3 说明卡

    /// 当前（要显示的）文件不是相机预览图状态时，收起还没被用户点掉的「相机预览图」说明卡；
    /// 收起不算看过，之后再看到相机预览图时还会出现（spec PV3-01、PV3-02）
    func collapseCameraPreviewHintIfNeeded() {
        let stillPreview = viewMode == .gallery && current.map { cameraPreviewSeen.contains($0.url) } == true
        guard !stillPreview else { return }
        hintQueue.removeAll { $0 == .cameraPreview }
        if hint == .cameraPreview { dismissHint(.cameraPreview) }
    }

    /// 用户点了说明卡的「知道了」或关闭叉：相机预览图那张记成看过，这台电脑上以后不再出现（spec PV3-03）
    func dismissHintByUser() {
        if hint == .cameraPreview { settings.didShowCameraPreviewHint = true }
        dismissHint()
    }
}
