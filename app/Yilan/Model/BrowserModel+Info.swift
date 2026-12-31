import AppKit
import SwiftUI

/// 信息面板：开关、读取当前文件的信息、拷贝
extension BrowserModel {
    /// 菜单栏“信息面板”能不能点：图标视图打开了文件夹、或者有当前项时能点；只选了文件夹格子时灰（GF-29），
    /// 打不开的图片上灰（UI-110，和标题栏信息按钮一致）；面板已经开着时都能点它关掉
    var canToggleInfoFromMenu: Bool {
        guard mainWindowIsKey else { return false }
        if infoVisible { return true }
        if isGrid { return hasOpenedFolder && !gridSelectsOnlyFolders }
        return current != nil && failure == nil
    }

    func toggleInfo() { setInfoVisible(!infoVisible) }

    var infoItem: MediaItem? { isGrid && infoVisible ? gridInfoTarget ?? current : current }

    /// 信息卡正指着、却没有选中的那一张。右键命中了别的项时以命中项为准
    var inspectedItem: MediaItem? {
        guard isGrid, infoVisible, temporaryGridMenuTarget == nil, let item = gridInfoTarget, items.contains(item) else { return nil }
        return item
    }

    /// VA5-17：⌫、⌘C、⌥1–⌥3 和菜单栏里对应的几项跟着信息卡走，原来的选中和勾选不动。没有指着别的项时照常执行
    func actingOnInspectedItem(_ body: () -> Void) {
        if let item = inspectedItem { withGridMenuTarget(item, body) } else { body() }
    }

    func showGridInfo(for item: MediaItem) {
        guard isGrid, items.contains(item), !grid.selection.contains(item.url) else { return }
        gridInfoTarget = item
        if infoVisible { refreshInfo() } else { setInfoVisible(true) }
    }

    var infoCameraPreviewSize: CGSize? {
        guard let target = gridInfoTarget else { return gridCameraPreviewSize }
        return metadataCache[Self.cacheKey(target)]?.cameraPreviewSize
    }

    var infoFrameTitle: String? {
        guard let target = gridInfoTarget else { return frameActionTitle }
        return frameActionTitle(for: [target])
    }

    func frameInfoItem(_ item: MediaItem) {
        guard infoVisible, infoItem == item, infoFrameTitle != nil else { return }
        if gridInfoTarget != nil { requestFrames([item]) } else { perform(.addFrame) }
    }

    func revealInfoItem(_ item: MediaItem) {
        guard infoVisible, infoItem == item else { return }
        revealInFinder([item])
    }

    /// 现在打不开信息面板：画廊视图里当前项打不开（UI-110）
    var infoOpenBlocked: Bool { !isGrid && current != nil && failure != nil }

    func setInfoVisible(_ visible: Bool) {
        guard visible != infoVisible else { return }
        // 画廊视图里打不开的图片：信息按钮灰，按 I 打不开面板（v0.8 UI-110，画板 553）；已经开着的照样能关
        if visible, infoOpenBlocked { return }
        // 只选了文件夹格子：按 I、点信息按钮、菜单都打不开（GF-29）
        if visible, gridSelectsOnlyFolders, gridInfoTarget == nil { return }
        let wasInspecting = gridInfoTarget != nil
        if !visible { gridInfoTarget = nil }
        withAnimation(.easeInOut(duration: 0.25)) { infoVisible = visible }
        if visible || (wasInspecting && isGrid) {
            refreshInfo()
        } else if !isGrid {
            // 网格底栏仍在等同一份尺寸数据，关闭信息卡不应取消它的读取。
            infoTask?.cancel()
        }
    }

    private static func cacheKey(_ item: MediaItem) -> String {
        "\(item.url.path)|\(item.modificationDate.timeIntervalSinceReferenceDate)|\(item.fileSize)"
    }

    /// 换项时同步切到新文件的基本信息，避免旧文件的参数、位置和当前评星混在一起。
    /// 基本信息只用扫描到的值，磁盘读取仍在后台完成。
    func refreshInfo() {
        infoTask?.cancel()
        if !isGrid || !infoVisible { gridInfoTarget = nil }
        // 图标视图里面板没开也要读：信息条右边显示尺寸（spec V1-10）
        // 临时查看 RAW 时读 RAW 的（「文件」一组的像素尺寸和格式写 RAW 的，PR-234）
        guard infoVisible || viewMode == .grid, let item = gridInfoTarget ?? stageItem else {
            if current == nil { info = nil; gridMeta = nil }
            return
        }
        if gridMeta?.url != current?.url { gridMeta = nil }
        let key = Self.cacheKey(item)
        if let cached = metadataCache[key] {
            info = InfoContent.make(cached)
            if gridInfoTarget == nil { gridMeta = cached }
            return
        }
        info = infoVisible ? InfoContent.make(MetadataReader.basic(item)) : nil
        infoTask = Task {
            guard !Task.isCancelled else { return }
            let reader = Task.detached(priority: .userInitiated) { await MetadataReader.read(item) }
            let meta = await withTaskCancellationHandler { await reader.value } onCancel: { reader.cancel() }
            guard !Task.isCancelled, item == (gridInfoTarget ?? stageItem) else { return }
            if metadataCache.count > 300 { metadataCache.removeAll() }
            metadataCache[key] = meta
            info = InfoContent.make(meta)
            if isGrid && gridInfoTarget == nil { gridMeta = meta }
        }
    }

    /// 文件变了（外部修改、删除）：忘掉它的缓存信息
    func forgetMetadata(for urls: Set<URL>) {
        let paths = Set(urls.map(\.path))
        metadataCache = metadataCache.filter { key, _ in
            !paths.contains(String(key.split(separator: "|", maxSplits: 1).first ?? ""))
        }
    }

    func copyInfo() {
        guard let text = copyInfoText() else { return }
        AppPasteboard.shared.clearContents()
        AppPasteboard.shared.setString(text, forType: .string)
        showToast(symbol: "doc.on.doc", text: String(localized: "已拷贝"))
    }

    /// 「拷贝信息」拷出的文字
    func copyInfoText() -> String? {
        guard let info else { return nil }
        var lines = info.copyText().components(separatedBy: "\n")
        // 合成的一项：「文件」一组的第一行列出两个文件的名字和大小（PR-80）
        if let pair = pairSummary(for: infoItem), let header = lines.firstIndex(of: String(localized: "文件")) {
            lines.insert(pair.copyLine, at: header + 1)
        }
        // 第二行加上星级（spec R3-08）
        var after = min(1, lines.count)
        if let r = infoItem.flatMap({ displayRating(for: $0) }) {
            let value = r > 0 ? String(localized: "\(r) 星", comment: "星级值") : String(localized: "未评星")
            lines.insert(String(localized: "评星：\(value)", comment: "拷贝信息里的星级行；%@ 是“4 星”或“未评星”"), at: after)
            after += 1
        }
        // 标签一行在评星那一行后面；没有评星行时在文件名后面（spec TG1-11）
        if let tagLine = copyInfoTagLine { lines.insert(tagLine, at: min(after, lines.count)) }
        // 保护一行（LK1-05）：放在最后
        if let protection = copyInfoProtectionLine { lines.append(protection) }
        return lines.joined(separator: "\n")
    }

    func copyCoordinates() {
        guard let text = info?.coordinates else { return }
        AppPasteboard.shared.clearContents()
        AppPasteboard.shared.setString(text, forType: .string)
        showToast(symbol: "doc.on.doc", text: String(localized: "已拷贝"))
    }
}
