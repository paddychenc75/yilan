import AppKit
import AVFoundation

// 把当前画面存为图片、拷贝当前画面（v0.7 VT3，技术方案第二部分 3.10、第 5 节第 1–7 行）。
// 取帧、编码、写盘都在后台（Stage/FrameGrabber.swift）；主线程只做「显示提示条、把新文件插进列表」。
// 存出来的文件不进撤销（VT-66）；拷贝只写剪贴板，不碰磁盘（VT-46）

/// 存当前画面的状态（存在 BrowserModel.frameSave）
struct FrameSaveState {
    /// 正在存或拷贝：两个菜单项变灰，避免连续取帧乱序写入（VT-34、VT-69）
    var busy = false
    /// 存不了时留着的那一帧，给警告条上的「拷贝当前画面」用（VT-48）；警告条消失时放掉
    var held: CGImage?
    /// held 属于哪一条提示条
    var heldToast = 0
    /// 右键菜单是不是对着当前这一张：缩略图栏里点别的视频的缩略图时为 false（VT-33）。
    /// 由弹菜单的地方在切到那一张之前设（D3-1 接线：RootView 缩略图栏的 onContext）
    var menuOnCurrent = true
}

/// 存一帧的结果（后台算好交回主线程）
private enum FrameSaveOutcome: @unchecked Sendable {
    case saved(url: URL, item: MediaItem?, stamp: FileStamp)
    case failed(FrameGrabber.Failure, image: CGImage?)
}

extension BrowserModel {
    /// 菜单里的两项（VT-31、VT-32）：大图视图里、当前是能播放的视频、不是合成的一项；大图右键和「⋯」共用，拷贝也在视频控制条（VT-31 至 VT-33）。
    /// 缩略图栏里别的视频的缩略图上没有（menuOnCurrent）。两处都显示当前用户的快捷键。
    func frameMenuItems(_ context: FileMenuContext) -> [FileMenuItem] {
        switch context {
        case .single: guard frameSave.menuOnCurrent else { return [] }
        case .more: break
        case .gridItem, .menuBarFile, .menuBarView: return []
        }
        guard showsFrameActions else { return [] }
        let enabled = canGrabFrame
        return [
            FileMenuItem(kind: .action(.saveFrame), title: String(localized: "把当前画面存为图片", comment: "视频右键、⋯ 菜单（VT-31）"),
                         shortcut: menuShortcut(.videoSaveFrame), enabled: enabled),
            FileMenuItem(kind: .action(.copyFrame), title: String(localized: "拷贝当前画面", comment: "视频右键、⋯ 菜单（VT-31）"),
                         shortcut: menuShortcut(.videoCopyFrame), enabled: enabled),
        ]
    }

    /// 缩略图栏里点右键：先切到那一张，再拼菜单（spec M2-01）。点的不是当前这一张时没有存当前画面这两项（VT-33）：
    /// 切过去之前记下来，菜单拼好就恢复，免得影响大图上的右键
    func stripContextMenu(at index: Int) -> [FileMenuItem] {
        frameSave.menuOnCurrent = index == currentIndex
        defer { frameSave.menuOnCurrent = true }
        select(index)
        return fileMenu(.single)
    }

    var showsFrameActions: Bool {
        guard !isGrid, let item = current, item.kind == .video else { return false }
        return grouping.group(for: item) == nil
    }

    /// 两项可不可以用：不是出错卡片、第一帧出来了（播放项准备好）、上一张没在存（VT-34）
    var canGrabFrame: Bool {
        guard showsFrameActions, let item = current, failure == nil, !frameSave.busy else { return false }
        return video.item == item && video.isReady
    }

    /// 选下去那一刻播放器的时间（VT-35、VT-36）。只读，播放不停、进度不变（VT-37）
    var frameTime: CMTime? {
        guard let playerItem = video.player.currentItem else { return nil }
        let time = playerItem.currentTime()
        return time.isValid && time.isNumeric ? time : nil
    }

    // MARK: - 存为图片

    /// 「把当前画面存为图片」（VT-35 至 VT-44、VT-58 至 VT-71）：存在视频旁边，自动命名，不覆盖；不进撤销（VT-66）
    func saveCurrentFrame() {
        guard canGrabFrame, let item = current, let time = frameTime else { return }
        frameSave.busy = true
        let known = captureRecords[item.url]
        let folder = item.url.deletingLastPathComponent()
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                await Self.grabAndWrite(item, at: time, known: known, folder: folder)
            }.value
            frameSave.busy = false
            switch outcome {
            case .saved(let url, let fresh, let stamp): frameSaved(url, item: fresh, stamp: stamp)
            case .failed(let failure, let image): frameSaveFailed(failure, image: image)
            }
        }
    }

    /// 后台：取帧 → 转色 → 拍摄时间 → 编码 → 写文件
    private nonisolated static func grabAndWrite(_ item: MediaItem, at time: CMTime, known: CaptureRecord?,
                                                 folder: URL) async -> FrameSaveOutcome {
        let frame: FrameGrabber.Frame
        do { frame = try await FrameGrabber.grab(item.url, at: time) } catch {
            return .failed(.undecodable, image: nil)
        }
        let image = FrameGrabber.normalized(frame.image)
        // 拍摄时间：还没读到就单独读这一个文件，不等整个文件夹（VT-71）；读不出不写、不顶替
        let record = if let known { known } else { await CaptureReader.read(item) }
        let stamp = record.wallClock.map {
            FrameGrabber.captureStamp(wallClock: $0, zoneOffset: record.zoneOffset, position: frame.seconds)
        }
        do {
            let data = try FrameGrabber.jpegData(image, stamp: stamp)
            let url = try FrameGrabber.write(data, named: FrameGrabber.baseName(video: item.url, seconds: frame.seconds), in: folder)
            return .saved(url: url, item: FolderScanner.item(at: url), stamp: FileStamp(url: url))
        } catch let failure as FrameGrabber.Failure {
            return .failed(failure, image: image)
        } catch {
            return .failed(.write(SafeReplace.map(error)), image: image)
        }
    }

    /// 存好了：进列表（不跳过去，VT-37）、缩略图高亮 2 秒、计数加 1（VT-38），底部提示条带「显示」（VT-39）
    private func frameSaved(_ url: URL, item fresh: MediaItem?, stamp: FileStamp) {
        // 文件夹同步不再把它当成外部新增的（VT-68）
        ownWrites.record([stamp])
        if let fresh, isInCurrentFolder(url), !allFiles.contains(where: { $0.url == url }) {
            noteCreatedFile(fresh, reveal: false)
            markFresh([url])
        }
        let name = url.lastPathComponent
        showToast(symbol: "checkmark.circle",
                  text: String(localized: "已把当前画面存为“\(name)”", comment: "存好当前画面的底部提示条；%@ 是新文件名（VT-39）"),
                  detail: String(localized: "显示", comment: "存好当前画面的提示条右边可以点的字（VT-39）"),
                  action: .showFile(url), bottom: true, duration: 4)
    }

    /// 存不了（VT-48、VT-63）：顶部深色警告条 4 秒；写不进去的带「拷贝当前画面」，读不出这一帧的不带
    private func frameSaveFailed(_ failure: FrameGrabber.Failure, image: CGImage?) {
        let text = Self.frameSaveFailureText(failure)
        guard case .write = failure, let image else {
            showToast(symbol: "exclamationmark.triangle", text: text, tone: .warning, solid: true, duration: 4)
            return
        }
        showToast(symbol: "exclamationmark.triangle", text: text,
                  detail: String(localized: "拷贝当前画面", comment: "存不了的警告条右边可以点的字（VT-48）"),
                  action: .copyFrame, tone: .warning, solid: true, duration: 4)
        holdFrame(image)
    }

    /// 存不了的文字（VT-63）
    /// 要存的文件夹不见了，多半是盘断开。相框和短片也用这句（EX5-01）
    nonisolated static var folderVanishedText: String { String(localized: "找不到这个文件夹，它所在的磁盘可能没有接上。") }

    nonisolated static func frameSaveFailureText(_ failure: FrameGrabber.Failure) -> String {
        switch failure {
        case .undecodable:
            return String(localized: "无法存为图片：读不出这一帧画面", comment: "存当前画面失败（VT-63）")
        case .write(.notWritable):
            return String(localized: "无法存为图片：这个文件夹是只读的", comment: "存当前画面失败：只读、写保护、没有权限（VT-63）")
        case .write(.diskFull):
            return String(localized: "无法存为图片：磁盘空间不足", comment: "存当前画面失败（VT-63）")
        case .write(.other(let reason)), .write(.unsupported(let reason)):
            return String(localized: "无法存为图片：\(reason)", comment: "存当前画面失败；%@ 是系统给的原因（VT-63）")
        case .write(.vanished):
            let reason = folderVanishedText
            return String(localized: "无法存为图片：\(reason)", comment: "存当前画面失败；%@ 是系统给的原因（VT-63）")
        }
    }

    /// 留着这一帧，直到这条警告条消失
    private func holdFrame(_ image: CGImage) {
        guard let serial = toast?.serial else { return }
        frameSave.held = image
        frameSave.heldToast = serial
        Task {
            while toast?.serial == serial { try? await Task.sleep(for: .milliseconds(200)) }
            if frameSave.heldToast == serial { frameSave.held = nil }
        }
    }

    /// 警告条上的「拷贝当前画面」：拷刚才没存成的那一帧（VT-48；播放中的话画面已经往前走了，规格第 24 条）
    func copyHeldFrame() {
        hideToast()
        guard let image = frameSave.held else { return }
        frameSave.held = nil
        putFrameOnPasteboard(image, on: Self.framePasteboard ?? AppPasteboard.shared)
    }

    // MARK: - 拷贝

    /// 「拷贝当前画面」（VT-45 至 VT-47）：同一帧放进剪贴板，不产生文件。先取到帧再清剪贴板，取不到时剪贴板原样不动
    func copyCurrentFrame() {
        guard canGrabFrame, let item = current, let time = frameTime else { return }
        let board = Self.framePasteboard ?? AppPasteboard.shared
        let revision = board.changeCount
        frameSave.busy = true
        Task {
            defer { frameSave.busy = false }
            let box = await Task.detached(priority: .userInitiated) { () -> CGImageBox? in
                guard let frame = try? await FrameGrabber.grab(item.url, at: time) else { return nil }
                return CGImageBox(FrameGrabber.normalized(frame.image))
            }.value
            // 解码期间如果有更新的拷贝操作，不覆盖用户刚拷贝的内容。
            guard board.changeCount == revision else { return }
            guard let box else { frameCopyFailed(); return }
            putFrameOnPasteboard(box.image, on: board)
        }
    }

    private func frameCopyFailed() {
        showToast(symbol: "exclamationmark.triangle", text: String(localized: "无法拷贝当前画面", comment: "拷贝当前画面失败（VT-47）"),
                  tone: .warning, solid: true, duration: 4)
    }

    private func putFrameOnPasteboard(_ image: CGImage, on board: NSPasteboard) {
        // 原始分辨率：点数等于像素数
        let picture = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        board.clearContents()
        guard board.writeObjects([picture]) else { frameCopyFailed(); return }
        showToast(symbol: "doc.on.doc", text: String(localized: "已拷贝当前画面", comment: "拷贝当前画面后的底部提示条（VT-45）"),
                  bottom: true, duration: 2)
    }

    /// 测试换成自己的剪贴板，不碰系统剪贴板
    nonisolated(unsafe) static var framePasteboard: NSPasteboard?

    // MARK: - 「显示」

    /// 提示条上的「显示」（VT-40 至 VT-42）：跳到新图片。被类型挡住先切到「全部」；
    /// 被筛选条件挡住时类型也切到「全部」，并清除筛选（出「已清除筛选 · 恢复」）
    func showSavedFrame(_ url: URL) {
        hideToast()
        guard let saved = allItems.first(where: { $0.url == url }) else { return }
        if !items.contains(saved) {
            // 清除筛选连类型一起回到“全部”，所以只做一样，只出一条提示（v0.8.1 FB5）
            if matchesBrowseFilter(saved) { setFilter(.all) } else { clearFilterWithToast() }
        }
        guard let index = items.firstIndex(of: saved) else { return }
        select(index)
        if isGrid { setGridSelection(GridSelection.click(url), scrollToFocus: true) }
    }
}
