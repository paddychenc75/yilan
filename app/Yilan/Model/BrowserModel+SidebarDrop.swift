import AppKit

// 把照片拖到边栏的文件夹里（FT19、FT20，尽量做；技术方案第二部分做法 A14，DR-01 至 DR-49；实验 X11）。
// 拖出来：大图、缩略图栏、图标视图三处都走 beginItemDrag。落点判断在 SidebarModel.acceptsPhotoDrop（不碰盘），
// 移动还是拷贝在 DropDecision（纯函数），松手后交给 0.7 的 performTransfer（origin: .drag，不弹确认，DR-16）。

extension NSPasteboard.PasteboardType {
    /// 一览自己拖出来的照片的内部标记：里面是文件路径。边栏认它接，主窗口认它不接（X8-04）
    static let yilanInternalDrag = NSPasteboard.PasteboardType("com.yilan.internal-drag")
    /// 拖图标视图里的文件夹格子（v0.8 第六部分接口 B，技术方案 3.6、实验 E1）：里面是一个文件夹路径的 UTF-8 文字。
    /// 只在一览里面用，没有 public.file-url，访达、桌面、程序坞的废纸篓、别的应用都认不出（PRD 决定 ⑤、GF-84）。
    /// 边栏只读这个类型、不管从哪拖来；主窗口的 FileDropDelegate 见到它一律不接。不用在 Info.plist 里登记（同 yilanInternalDrag）
    static let yilanFolderDrag = NSPasteboard.PasteboardType("com.yilan.folder-drag")
}

/// 拖动板上的一个文件夹格子（接口 B）：只写 .yilanFolderDrag 一种。
/// 拖不出一览还要靠拖动源的掩码：一览外是 []（实验 E1：只靠私有类型时程序坞的废纸篓照样接，回报“删除”）；
/// 拖动结束时不管回报什么操作都不碰文件。第 0 步只定类型和写法，还没有地方用它（甲接上）
final class FolderDragWriter: NSObject, NSPasteboardWriting {
    let url: URL

    init(_ url: URL) { self.url = url }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] { [.yilanFolderDrag] }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == .yilanFolderDrag ? url.path : nil
    }

    /// 读回拖动板上的文件夹路径（边栏、格子判断落点时用）；不是文件夹格子的拖动返回 nil
    static func folderPath(on item: NSPasteboardItem) -> String? {
        item.string(forType: .yilanFolderDrag)
    }
}

/// 拖动板上的一项：文件本身（NSURL 的全部类型，拖到访达、别的应用照 0.7，DR-49）加内部标记
final class ItemDragWriter: NSObject, NSPasteboardWriting {
    private let url: NSURL

    init(_ url: URL) { self.url = url as NSURL }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        url.writableTypes(for: pasteboard) + [.yilanInternalDrag]
    }

    func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == .yilanInternalDrag ? [] : url.writingOptions(forType: type, pasteboard: pasteboard)
    }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == .yilanInternalDrag ? url.path : url.pasteboardPropertyList(forType: type)
    }
}

/// 移动还是拷贝（DR-07 至 DR-09，纯函数，单测）
enum DropDecision {
    /// ⌥ → 拷贝；⌘ → 移动；都没按：同一个盘移动、不同的盘拷贝。认不出在哪个盘上时按拷贝（不动原件，宁可多一份）
    static func operation(sourceVolume: String?, targetVolume: String?, modifiers: NSEvent.ModifierFlags) -> BatchTransfer.Mode {
        if modifiers.contains(.option) { return .copy }
        if modifiers.contains(.command) { return .move }
        guard let sourceVolume, let targetVolume else { return .copy }
        return sourceVolume == targetVolume ? .move : .copy
    }

    /// 同上，卷按路径前缀从挂载点表里找（纯字符串，拖动中不碰盘）
    static func operation(source: String, target: String, mountPoints: [String], modifiers: NSEvent.ModifierFlags) -> BatchTransfer.Mode {
        operation(sourceVolume: VolumeTable.mountPoint(for: source, in: mountPoints),
                  targetVolume: VolumeTable.mountPoint(for: target, in: mountPoints), modifiers: modifiers)
    }

    /// 交给系统的操作（系统据此画不画“+”，DR-09）。实验 X11：按住 ⌥ 时源给的掩码只剩 .copy，按住 ⌘ 时只剩 .generic，
    /// 返回掩码里没有的操作会被系统当成不接；所以移动在没有 .move 时用 .generic（光标同样没有“+”）
    static func dragOperation(_ mode: BatchTransfer.Mode, offered: NSDragOperation) -> NSDragOperation {
        let wanted: NSDragOperation = mode == .copy ? .copy : .move
        if offered.contains(wanted) { return wanted }
        return offered.contains(.generic) ? .generic : []
    }
}

extension BrowserModel {
    /// 拖动能不能开始：没有批量操作、确认框、删除、编辑
    var canBeginItemDrag: Bool {
        !batchRunning && !batchModalOpen && pendingDelete == nil && edit == nil
    }

    /// 把这些文件拖出去（DR-01、DR-03；由 0.7 的 beginGridDrag 推广）：拖的那一张排最前，
    /// 鼠标带着它和另外两张叠在一起、右上角是项数。拖到访达、别的应用是拷贝（0.7 X8-03），应用内只有边栏接。
    /// 直接用列表里的项，不在主线程逐个查文件在不在（v0.8 RV-11）：被别处删掉的由文件夹同步从列表里去掉，放下时还会在后台再查（DR-45）
    func beginItemDrag(_ items: [MediaItem], lead: MediaItem, event: NSEvent, from view: NSView) {
        guard canBeginItemDrag, gridDragging.isEmpty else { return }
        let files = items
        guard !files.isEmpty else { return }
        let ordered = files.contains(lead) ? [lead] + files.filter { $0 != lead } : files
        let origin = view.convert(event.locationInWindow, from: nil)
        let dragItems = ordered.enumerated().map { index, file -> NSDraggingItem in
            let dragItem = NSDraggingItem(pasteboardWriter: ItemDragWriter(file.url))
            let size = CGSize(width: 96, height: 64)
            let offset = CGFloat(min(index, 2)) * 6
            let frame = CGRect(x: origin.x - size.width / 2 + offset, y: origin.y - size.height / 2 + offset, width: size.width, height: size.height)
            if index < 3, let image = ThumbnailStore.shared.cached(file)?.image {
                dragItem.setDraggingFrame(frame, contents: NSImage(cgImage: image, size: size))
            } else {
                dragItem.setDraggingFrame(frame, contents: nil)
            }
            return dragItem
        }
        gridDragging = Set(files.map(\.url))
        let source = GridDragSource(inApp: BuildFeature.dragToSidebar.isBuilt) { [weak self] in self?.gridDragging = [] }
        gridDragSource = source
        let session = view.beginDraggingSession(with: dragItems, event: event, source: source)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .stack
    }

    /// 大图上拖出当前这一张（DR-01、DR-02）：只在适应窗口时（放大着是移动画面，ImageStageView 自己判断）；幻灯片、编辑中不拖
    func beginStageDrag(event: NSEvent, from view: NSView) {
        guard BuildFeature.dragToSidebar.isBuilt, !isGrid, slideshow == nil, let item = current else { return }
        beginItemDrag([item], lead: item, event: event, from: view)
    }

    /// 缩略图栏上拖出那一项（DR-01）。SwiftUI 的拖动手势里调：此刻的 NSApp.currentEvent 就是那次拖动事件（实验 X11）。
    /// 开始拖以后这次手势收不到结束，“已经在拖”看 gridDragging（拖动结束时清），不靠手势
    func beginStripDrag(at index: Int) {
        guard BuildFeature.dragToSidebar.isBuilt, gridDragging.isEmpty, items.indices.contains(index),
              let event = NSApp.currentEvent, event.type == .leftMouseDragged,
              let view = event.window?.contentView else { return }
        let item = items[index]
        beginItemDrag([item], lead: item, event: event, from: view)
    }

    /// 拖到边栏的文件夹上松手（DR-16、DR-45）：路径换成当前列表里还在的项，不弹确认，交给 0.7 的复制 / 移动。
    /// 文件在不在放到照片所在卷的读盘队上查，主线程不逐个碰盘（v0.8 RV-11）；查回来时开了确认框、进了编辑、有批量在做就不送
    func dropPhotos(_ paths: [String], to folder: URL, mode: BatchTransfer.Mode) {
        guard BuildFeature.dragToSidebar.isBuilt else { return }
        // 先按路径文字换成列表里的项（不碰盘）：不在列表里的不送
        let listed = Set(allItems.map(\.url.path))
        var seen = Set<String>()
        let candidates = paths.filter { listed.contains($0) && seen.insert($0).inserted }
        guard let first = candidates.first else { return }
        Task {
            // 拖的过程中被别处删掉的：只放还在的（DR-45，和开始拖时一样）
            let alive = await DiskQueues.shared.run(for: URL(fileURLWithPath: first)) { Self.existingPaths(candidates) }
            guard canBeginItemDrag else { return }
            // 查的这一会儿列表可能变了（换了文件夹、被同步去掉）：只送此刻仍在列表里的
            let byPath = Dictionary(allItems.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
            let targets = alive.compactMap { byPath[$0] }
            guard !targets.isEmpty else { return }
            await performTransfer(mode, targets, to: folder, origin: .drag)
        }
    }

    /// 这些路径里现在还在的（碰盘，在 DiskQueues 上调）
    nonisolated static func existingPaths(_ paths: [String]) -> [String] {
        paths.filter { FileManager.default.fileExists(atPath: $0) }
    }
}
