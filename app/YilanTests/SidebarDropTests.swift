import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 把照片拖到边栏（FT19、FT20，尽量做；技术方案第二部分做法 A14，DR-01 至 DR-49；实验 X11）。
// 移动还是拷贝的矩阵、落点表（只用已知的、不碰盘）、松手后的执行：提示条、撤销、重名、受保护，
// 以及会动用户文件的失败注入（拷贝失败、磁盘满、只读的源删不掉、中途停止）：每个文件要么在原处、要么在目标完整一份，
// 目标里没有正式名字的半成品，原有的文件不被覆盖。会动文件的只在临时目录里做

private func tempFolder(_ label: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("yilan-drop-\(label)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func listing(_ folder: URL) -> Set<String> {
    Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") })
}

/// 隐藏的临时文件（半成品）
private func hiddenLeftovers(_ folder: URL) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix(".yilan-") }
}

/// 跨盘：不能直接改名，走“拷贝、核对、删原件”
private func crossVolume(copy: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) },
                         remove: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) -> BatchTransfer.Disk {
    BatchTransfer.Disk(sameVolume: { _, _ in false }, copy: copy, remove: remove)
}

private struct DiskFull: Error, LocalizedError {
    var errorDescription: String? { FolderIO.posixError(ENOSPC).localizedDescription }
}

/// 每个原文件：要么还在原处（内容、修改时间不变），要么在目标里完整一份（同名或加了序号），不会两边都没有
private func everyFileSomewhere(_ before: [String: String], source: URL, dest: URL) throws {
    let here = try T5.snapshot(source)
    let there = try T5.snapshot(dest)
    for (name, print) in before {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        let inDest = there.contains { key, value in
            value == print && (key == name || (key.hasPrefix(base + " ") && (key as NSString).pathExtension == ext))
        }
        #expect(here[name] == print || inDest, "\(name) 两边都没有完整的一份")
    }
}

@Suite("拖到边栏：移动还是拷贝（DR-07 至 DR-09）")
struct DropDecisionTests {
    @Test("同一个盘移动、不同的盘拷贝；⌥ 一律拷贝、⌘ 一律移动；认不出盘时按拷贝")
    func matrix() {
        let same = (s: "/", t: "/")
        let cross = (s: "/", t: "/Volumes/T7")
        #expect(DropDecision.operation(sourceVolume: same.s, targetVolume: same.t, modifiers: []) == .move)
        #expect(DropDecision.operation(sourceVolume: cross.s, targetVolume: cross.t, modifiers: []) == .copy)
        #expect(DropDecision.operation(sourceVolume: same.s, targetVolume: same.t, modifiers: .option) == .copy)
        #expect(DropDecision.operation(sourceVolume: cross.s, targetVolume: cross.t, modifiers: .option) == .copy)
        #expect(DropDecision.operation(sourceVolume: same.s, targetVolume: same.t, modifiers: .command) == .move)
        #expect(DropDecision.operation(sourceVolume: cross.s, targetVolume: cross.t, modifiers: .command) == .move)
        #expect(DropDecision.operation(sourceVolume: nil, targetVolume: "/", modifiers: []) == .copy)
        // ⇧、⌃ 不影响
        #expect(DropDecision.operation(sourceVolume: same.s, targetVolume: same.t, modifiers: [.shift, .control]) == .move)
    }

    @Test("盘按路径分段比（“/Volumes/卡 1”不是“/Volumes/卡”），纯字符串")
    func volumesByPath() {
        let mounts = ["/", "/Volumes/卡", "/Volumes/卡 1", "/Volumes/T7"]
        #expect(DropDecision.operation(source: "/Users/t/Pictures/a.jpg", target: "/Users/t/Desktop/精修", mountPoints: mounts, modifiers: []) == .move)
        #expect(DropDecision.operation(source: "/Users/t/Pictures/a.jpg", target: "/Volumes/T7/交付", mountPoints: mounts, modifiers: []) == .copy)
        #expect(DropDecision.operation(source: "/Volumes/卡 1/DCIM/a.jpg", target: "/Volumes/卡/x", mountPoints: mounts, modifiers: []) == .copy)
        #expect(DropDecision.operation(source: "/Volumes/卡/DCIM/a.jpg", target: "/Volumes/卡/精选", mountPoints: mounts, modifiers: []) == .move)
    }

    @Test("交给系统的操作（实验 X11）：⌥ 时掩码只剩拷贝，⌘ 时只剩 .generic，移动就用 .generic；不在掩码里的不返回")
    func dragOperation() {
        let all: NSDragOperation = [.copy, .move, .generic]
        #expect(DropDecision.dragOperation(.copy, offered: all) == .copy)
        #expect(DropDecision.dragOperation(.move, offered: all) == .move)
        #expect(DropDecision.dragOperation(.copy, offered: .copy) == .copy)
        #expect(DropDecision.dragOperation(.move, offered: .generic) == .generic)
        #expect(DropDecision.dragOperation(.copy, offered: .generic) == .generic)
        #expect(DropDecision.dragOperation(.move, offered: []) == [])
    }
}

@Suite("拖到边栏：落点（DR-04 至 DR-06、DR-11、DR-14、SB-185）")
@MainActor
struct SidebarDropTargetTests {
    private let pictures = NodeID(root: SidebarRootID(kind: .favorite, key: "pictures"), path: "/Users/t/Pictures")

    private func favoriteID(_ s: SidebarModel, kind: SidebarFavorite.Kind) -> NodeID {
        let fav = s.favorites.first { $0.kind == kind }!
        return NodeID(root: SidebarRootID(kind: .favorite, key: fav.id), path: fav.resolvedPath(home: "/Users/t"))
    }

    @Test("能放：不受保护的文件夹行；当前文件夹自己不能放；判断一次都不碰盘（SB-241）")
    func plainFolders() async {
        let disk = FakeSidebarDisk()
        let (s, _) = makeSidebar(disk)
        await settle(s)
        let before = disk.touched
        #expect(s.acceptsPhotoDrop(pictures))
        s.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures/精修", isDirectory: true))
        #expect(s.acceptsPhotoDrop(pictures))   // 当前文件夹在它里面：照常能放
        s.currentFolderDidChange(URL(fileURLWithPath: "/Users/t/Pictures", isDirectory: true))
        #expect(!s.acceptsPhotoDrop(pictures))
        #expect(disk.touched == before)
    }

    @Test("没读成功过的受保护位置（下载、桌面、外接盘、网络盘）不能放；读成功过一次后能放")
    func protectedNeedsGrant() async {
        let disk = FakeSidebarDisk()
        let card = VolumeInfo(mountPoint: "/Volumes/EOS", name: "EOS", kind: .removable, readOnly: false, ejectable: true)
        let nas = VolumeInfo(mountPoint: "/Volumes/nas", name: "nas", kind: .network, readOnly: false, ejectable: true, server: "smb://nas/share")
        disk.snapshot = VolumeSnapshot(volumes: [card, nas])
        let (s, _) = makeSidebar(disk)
        s.adopt(disk.snapshot)
        let downloads = favoriteID(s, kind: .downloads)
        let desktop = favoriteID(s, kind: .desktop)
        let cardRow = NodeID(root: SidebarRootID(kind: .volume, key: card.mountPoint), path: card.mountPoint)
        let nasRow = NodeID(root: SidebarRootID(kind: .volume, key: nas.mountPoint), path: nas.mountPoint)
        for id in [downloads, desktop, cardRow, nasRow] {
            #expect(!s.acceptsPhotoDrop(id), "\(id.path)")
            #expect(!s.grantedForDrag(id.path), "\(id.path)")
        }
        // 用户在边栏点开过一次“下载”，读成功：这一类记下了
        s.folderRead(URL(fileURLWithPath: "/Users/t/Downloads", isDirectory: true))
        #expect(s.acceptsPhotoDrop(downloads))
        #expect(!s.acceptsPhotoDrop(desktop))
        // 右边读出了卡上的一个文件夹（从打开面板、访达打开的）：可移除卷这一类也记下（DR-05“成功读过”）
        s.folderRead(URL(fileURLWithPath: "/Volumes/EOS/DCIM", isDirectory: true))
        #expect(s.acceptsPhotoDrop(cardRow))
        // 网络盘能不能写还不知道：记下授权后先按能放（DR-06）
        s.folderRead(URL(fileURLWithPath: "/Volumes/nas/交付", isDirectory: true))
        #expect(s.acceptsPhotoDrop(nasRow))
    }

    @Test("只读的盘和上面的文件夹、没有权限的、连不上的、找不到的收藏：不能放（DR-05、SB-185）")
    func unwritableAndBroken() async {
        let disk = FakeSidebarDisk()
        let ro = VolumeInfo(mountPoint: "/Volumes/RO", name: "RO", kind: .diskImage, readOnly: true, ejectable: true)
        disk.snapshot = VolumeSnapshot(volumes: [ro])
        let (s, _) = makeSidebar(disk)
        s.adopt(disk.snapshot)
        s.folderRead(URL(fileURLWithPath: "/Volumes/RO", isDirectory: true))   // 授权有了，只读照样不能放
        let roRow = NodeID(root: SidebarRootID(kind: .volume, key: ro.mountPoint), path: ro.mountPoint)
        #expect(!s.acceptsPhotoDrop(roRow))
        #expect(!s.acceptsPhotoDrop(NodeID(root: roRow.root, path: "/Volumes/RO/精选")))
        // 点开“图片”没有权限：那一行下面说明，不能放
        s.openFolder = { [weak s] url in s?.openBegan(url) }
        s.click(pictures)
        s.openEnded(URL(fileURLWithPath: "/Users/t/Pictures"), outcome: .denied)
        #expect(!s.acceptsPhotoDrop(pictures))
        // 盘没接上的收藏：找不到，变淡
        s.addFavorites([URL(fileURLWithPath: "/Volumes/T7/交付", isDirectory: true)])
        let fav = s.favorites.last!
        #expect(!s.acceptsPhotoDrop(NodeID(root: SidebarRootID(kind: .favorite, key: fav.id), path: "/Volumes/T7/交付")))
    }
}

@Suite("拖到边栏：执行（DR-16 至 DR-39、DR-45 至 DR-48）", .serialized)
@MainActor
struct SidebarDropRunTests {
    /// 源文件夹：四个文件，aurora.jpg 带一个 .xmp 小文件
    private func makeModel(_ files: [String] = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"]) throws -> (BrowserModel, URL) {
        let folder = try MetaFixtures.copy(files)
        if files.contains("aurora.jpg") {
            try Data("<x:xmpmeta xmp:Rating=\"4\" aurora/>".utf8).write(to: folder.appendingPathComponent("aurora.xmp"))
        }
        let m = try T5.model(folder)
        m.setViewMode(.grid)
        return (m, folder)
    }

    private func items(_ m: BrowserModel, _ names: [String]) -> [MediaItem] {
        names.compactMap { n in m.allItems.first { $0.name == n } }
    }

    @Test("松手直接移动（不弹确认）：列表里少了这几项；提示条 DR-T01 带“⌘Z 撤销”、4 秒；⌘Z 全部回到原处，内容和修改时间不变（DR-16、DR-19、DR-22、DR-27）")
    func moveAndUndo() async throws {
        let (m, source) = try makeModel()
        let dest = try tempFolder("精修")
        let before = try T5.snapshot(source)
        let dragged = items(m, ["aurora.jpg", "IMG_2034.jpg"])
        m.dropPhotos(dragged.map(\.url.path), to: dest, mode: .move)
        #expect(await T5.waitFor { m.toast != nil && !m.batchRunning && !m.trashBusy })
        #expect(m.batchModalOpen == false)
        #expect(listing(source) == ["harbor_night.png", "IMG_2052.jpg"])
        #expect(listing(dest) == ["aurora.jpg", "aurora.xmp", "IMG_2034.jpg"])
        #expect(m.items.map(\.name) == ["harbor_night.png", "IMG_2052.jpg"])
        #expect(m.toast?.text == String(localized: "已移动 \(2) 项到“\(dest.lastPathComponent)”"))
        #expect(m.toast?.action == .undo)
        #expect(m.toast?.detail == String(localized: "⌘Z 撤销", comment: "删除后提示条里可以点的链接"))
        await m.undoLast()
        #expect(try T5.snapshot(source) == before)
        #expect(listing(dest).isEmpty && hiddenLeftovers(dest).isEmpty)
        #expect(m.toast?.text == String(localized: "已放回 \(2) 项", comment: "撤销批量删除后的提示条；%lld 是数量"))
    }

    @Test("拷贝：副本逐字节一样、修改时间保留、带访达标签和小文件；原文件不变；提示条 DR-T02 没有撤销和“在访达中显示”、2 秒；⌘Z 不删副本（DR-20、DR-23、DR-30、DR-47）")
    func copyKeepsOriginals() async throws {
        let (m, source) = try makeModel()
        try writeTagAttribute(source.appendingPathComponent("IMG_2034.jpg"), entries: ["红色\n6"])
        let dest = try tempFolder("交付")
        let before = try T5.snapshot(source)
        m.dropPhotos(items(m, ["aurora.jpg", "IMG_2034.jpg"]).map(\.url.path), to: dest, mode: .copy)
        #expect(await T5.waitFor { m.toast != nil && !m.batchRunning && !m.trashBusy })
        #expect(try T5.snapshot(source) == before)
        let there = try T5.snapshot(dest)
        for name in ["aurora.jpg", "aurora.xmp", "IMG_2034.jpg"] { #expect(there[name] == before[name], "\(name)") }
        let copyTags = try dest.appendingPathComponent("IMG_2034.jpg").resourceValues(forKeys: [.tagNamesKey]).tagNames
        #expect(copyTags == ["红色"])   // 访达标签（扩展属性）跟着走
        #expect(m.toast?.text == OpSummary.dragCopied(units: 2, files: 2, folder: dest.lastPathComponent, renamed: 0))
        #expect(m.toast?.text == String(localized: "已拷贝 \(2) 项到“\(dest.lastPathComponent)”"))
        #expect(m.toast?.action == nil && m.toast?.detail == nil)
        #expect(m.items.count == 4)
        #expect(!m.canUndo)
        await m.undoLast()
        #expect(listing(dest) == ["aurora.jpg", "aurora.xmp", "IMG_2034.jpg"])
    }

    @Test("拷贝的提示条最多显示 2 秒（DR-20）")
    func copyToastDuration() async throws {
        let (m, _) = try makeModel(["IMG_2052.jpg"])
        let dest = try tempFolder("交付")
        await m.performTransfer(.copy, items(m, ["IMG_2052.jpg"]), to: dest, origin: .drag)
        #expect(m.toast != nil)
        try await Task.sleep(for: .milliseconds(2600))
        #expect(m.toast == nil)
    }

    @Test("目标里有同名文件：不覆盖，加序号；提示条接 DR-T03（DR-24）")
    func renames() async throws {
        let (m, source) = try makeModel()
        let dest = try tempFolder("精修")
        try Data("theirs".utf8).write(to: dest.appendingPathComponent("IMG_2034.jpg"))
        let theirs = try T5.snapshot(dest)["IMG_2034.jpg"]
        let before = try T5.snapshot(source)
        await m.performTransfer(.move, items(m, ["IMG_2034.jpg", "IMG_2052.jpg"]), to: dest, origin: .drag)
        let after = try T5.snapshot(dest)
        #expect(after["IMG_2034.jpg"] == theirs)
        #expect(after["IMG_2034 2.jpg"] == before["IMG_2034.jpg"])
        #expect(m.toast?.text == String(localized: "已移动 \(2) 项到“\(dest.lastPathComponent)”") + OpSummary.renamedClause(1) + OpSummary.sentenceEnd)
        // 拷贝同样
        let dest2 = try tempFolder("交付")
        try Data("theirs".utf8).write(to: dest2.appendingPathComponent("harbor_night.png"))
        await m.performTransfer(.copy, items(m, ["harbor_night.png"]), to: dest2, origin: .drag)
        #expect(listing(dest2) == ["harbor_night 2.png", "harbor_night.png"])
        #expect(m.toast?.text == OpSummary.dragCopied(units: 1, files: 1, folder: dest2.lastPathComponent, renamed: 1))
        #expect(m.toast?.text.hasSuffix(OpSummary.renamedClause(1) + OpSummary.sentenceEnd) == true)
    }

    @Test("受保护的照片：移动时跳过、留在原处，提示条接 DR-T04；全是受保护的什么都不动、出 0.7 的警告条；拷贝照常、副本保持锁定（DR-25、DR-26）")
    func protectedPhotos() async throws {
        let (m, dir) = try await protectedModel(["aurora.jpg", "IMG_2034.jpg"], locked: ["IMG_2034.jpg"])
        defer { unlockAll(dir) }
        let dest = try tempFolder("精修")
        defer { unlockAll(dest) }
        let locked = try lockedFingerprint(dir.appendingPathComponent("IMG_2034.jpg"))
        await m.performTransfer(.move, m.allItems, to: dest, origin: .drag)
        #expect(listing(dest) == ["aurora.jpg"])
        #expect(try lockedFingerprint(dir.appendingPathComponent("IMG_2034.jpg")) == locked)
        #expect(m.toast?.text.hasSuffix("，1 张受保护的没有移动。") == true || m.toast?.text.hasSuffix(". 1 protected photo was not moved.") == true)
        // 剩下的全是受保护的
        await m.performTransfer(.move, m.allItems, to: dest, origin: .drag)
        #expect(listing(dest) == ["aurora.jpg"])
        #expect(m.toast?.tone == .warning)
        #expect(m.toast?.text == m.protectedNotMovedText(m.allItems[0]))
        // 拷贝照常，副本保持锁定
        let dest2 = try tempFolder("交付")
        defer { unlockAll(dest2) }
        await m.performTransfer(.copy, m.allItems, to: dest2, origin: .drag)
        #expect(listing(dest2) == ["IMG_2034.jpg"])
        #expect(FileLock.isLocked(dest2.appendingPathComponent("IMG_2034.jpg")))
    }

    @Test("开始拖之前已经被删掉的、不在列表里的路径：只拖还在的（DR-45）")
    func onlyExisting() async throws {
        let (m, source) = try makeModel()
        let dest = try tempFolder("精修")
        // 拖动板上的路径就是列表里每一项的路径
        let kept = try #require(m.allItems.first { $0.name == "IMG_2052.jpg" }).url
        let gone = try #require(m.allItems.first { $0.name == "IMG_2034.jpg" }).url
        try FileManager.default.removeItem(at: gone)
        m.dropPhotos([gone.path, kept.path, kept.path, "/nonexistent/x.jpg"], to: dest, mode: .move)
        #expect(await T5.waitFor { m.toast != nil && !m.batchRunning && !m.trashBusy })
        #expect(listing(dest) == ["IMG_2052.jpg"])
        #expect(listing(source) == ["aurora.jpg", "aurora.xmp", "harbor_night.png"])
        // 一个都不在：什么都不做
        m.hideToast()
        m.dropPhotos(["/nonexistent/a.jpg"], to: dest, mode: .move)
        try await Task.sleep(for: .milliseconds(200))
        #expect(m.toast == nil)
    }

    @Test("RV-11：放下时文件在不在在后台查；查回来时开着确认框就什么都不动，收起后再放照常")
    func dropRechecksAfterLookup() async throws {
        let (m, source) = try makeModel()
        let dest = try tempFolder("精修")
        let before = try T5.snapshot(source)
        let paths = items(m, ["aurora.jpg"]).map(\.url.path)
        m.dropPhotos(paths, to: dest, mode: .move)
        // 后台查的这一会儿弹出了删除确认框
        m.pendingDelete = m.allItems.first
        try await Task.sleep(for: .milliseconds(300))
        #expect(listing(dest).isEmpty && !m.batchRunning)
        #expect(try T5.snapshot(source) == before)
        m.pendingDelete = nil
        m.dropPhotos(paths, to: dest, mode: .move)
        #expect(await T5.waitFor { m.toast != nil && !m.batchRunning && !m.trashBusy })
        #expect(listing(dest) == ["aurora.jpg", "aurora.xmp"])
        await m.undoLast()
        #expect(try T5.snapshot(source) == before)
    }

    @Test("RV-11：拖出、放下都不在主线程逐个查文件：SidebarDrop 里查文件在不在只在 existingPaths（在读盘队上调）")
    func noMainThreadExistenceChecks() throws {
        let file = try #require(try T5.sources().first { $0.path == "Model/BrowserModel+SidebarDrop.swift" })
        let hits = file.lines.enumerated().filter { _, line in
            !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && (line.contains("fileExists") || line.contains("resourceValues"))
        }
        #expect(hits.count == 1 && hits.first?.element.contains("paths.filter") == true, "\(hits.map(\.element))")
        #expect(file.lines.contains { $0.contains("DiskQueues.shared.run") && $0.contains("Self.existingPaths(") })
    }

    @Test("跨盘移动：每一项先拷到目标、核对，再删原件；撤销后逐字节回到原处，目标里不留副本（DR-28、DR-31）")
    func crossVolumeMoveAndUndo() async throws {
        let (m, source) = try makeModel()
        let dest = try tempFolder("T7")
        let before = try T5.snapshot(source)
        await m.performTransfer(.move, items(m, ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"]), to: dest, origin: .drag, disk: crossVolume())
        #expect(listing(source) == ["harbor_night.png"])
        try everyFileSomewhere(before, source: source, dest: dest)
        #expect(hiddenLeftovers(dest).isEmpty)
        let entry = try #require(m.undoHistory.last)
        guard case .moveBatch(let placed, let info) = entry else { Issue.record("没有撤销记录"); return }
        await m.undoMoveBatch(placed, info: info, disk: crossVolume())
        #expect(try T5.snapshot(source) == before)
        #expect(listing(dest).isEmpty && hiddenLeftovers(dest).isEmpty)
    }

    @Test("跨盘移动中途拔卡 / 断网：正在拷的那一项回退（原件不动、目标没有半成品），后面的照常；失败提示框 DR-T05 + DR-T07；已经过去的能撤销（DR-32 至 DR-34、DR-48）")
    func unplugMidway() async throws {
        let (m, source) = try makeModel()
        let dest = try tempFolder("T7")
        let before = try T5.snapshot(source)
        // IMG_2034.jpg 拷了一半连不上了
        let disk = crossVolume(copy: { from, to in
            if from.lastPathComponent == "IMG_2034.jpg" {
                try Data(try Data(contentsOf: from).prefix(100)).write(to: to)
                throw FolderIO.posixError(ENXIO)
            }
            try FileManager.default.copyItem(at: from, to: to)
        })
        await m.performTransfer(.move, items(m, ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"]), to: dest, origin: .drag, disk: disk)
        try everyFileSomewhere(before, source: source, dest: dest)
        #expect(try T5.snapshot(source)["IMG_2034.jpg"] == before["IMG_2034.jpg"])
        #expect(!listing(dest).contains("IMG_2034.jpg"))
        #expect(hiddenLeftovers(dest).isEmpty)
        #expect(listing(dest) == ["aurora.jpg", "aurora.xmp", "IMG_2052.jpg"])
        let report = try #require(m.batchReport)
        #expect(report.title == String(localized: "有 \(1) 项无法移动", comment: "移动到文件夹有文件失败的提示框标题；%lld 是数量"))
        #expect(report.message == OpSummary.dragOthersDone(.move, count: 2))
        #expect(report.message == String(localized: "其余 \(2) 项已经移过去。"))
        #expect(m.toast == nil || m.toast?.action != .undo)
        m.dismissBatchReport(performAction: false)
        #expect(m.canUndo)
        await m.undoLast()
        #expect(try T5.snapshot(source) == before)
    }

    @Test("目标磁盘满：放不下的那一项失败，原文件不动，目标里的半成品删掉；其余照常（DR-35）。拷贝的提示框标题是 DR-T06")
    func diskFull() async throws {
        let (m, source) = try makeModel()
        let dest = try tempFolder("满")
        try Data("theirs".utf8).write(to: dest.appendingPathComponent("aurora.jpg"))
        let theirs = try T5.snapshot(dest)["aurora.jpg"]
        let before = try T5.snapshot(source)
        let disk = crossVolume(copy: { from, to in
            if from.lastPathComponent == "harbor_night.png" {
                try Data(try Data(contentsOf: from).prefix(64)).write(to: to)
                throw DiskFull()
            }
            try FileManager.default.copyItem(at: from, to: to)
        })
        await m.performTransfer(.copy, items(m, ["aurora.jpg", "harbor_night.png", "IMG_2052.jpg"]), to: dest, origin: .drag, disk: disk)
        #expect(try T5.snapshot(source) == before)
        #expect(try T5.snapshot(dest)["aurora.jpg"] == theirs)   // 原有的同名文件不被覆盖
        #expect(listing(dest) == ["aurora 2.jpg", "aurora 2.xmp", "aurora.jpg", "IMG_2052.jpg"])
        #expect(hiddenLeftovers(dest).isEmpty)
        let report = try #require(m.batchReport)
        #expect(report.title == OpSummary.dragCopyFailedTitle(1))
        #expect(report.title == String(localized: "有 \(1) 项无法拷贝"))
        #expect(report.message == String(localized: "其余 \(2) 项已经拷过去。"))
        m.dismissBatchReport(performAction: false)
    }

    @Test("照片在写保护的卡上按住 ⌘ 移动：原件删不掉，这一项算失败，目标里的副本删掉，两边恢复原样（DR-36）")
    func readOnlySource() async throws {
        let (m, source) = try makeModel()
        let dest = try tempFolder("T7")
        let before = try T5.snapshot(source)
        let disk = crossVolume(remove: { url in
            // 删原件被拒（只读的卡）；删一览自己的副本照常
            if !url.path.contains(dest.lastPathComponent) { throw FolderIO.posixError(EROFS) }
            try FileManager.default.removeItem(at: url)
        })
        await m.performTransfer(.move, items(m, ["IMG_2034.jpg", "IMG_2052.jpg"]), to: dest, origin: .drag, disk: disk)
        #expect(try T5.snapshot(source) == before)
        #expect(listing(dest).isEmpty && hiddenLeftovers(dest).isEmpty)
        #expect(m.items.count == 4)
        m.dismissBatchReport(performAction: false)
    }

    @Test("拷贝中途点“停止”：做完正在处理的那一项后停下，提示条 DR-T08；没拷的原样（DR-38、DR-39）")
    func stopCopy() async throws {
        let (m, source) = try makeModel()
        let dest = try tempFolder("交付")
        let before = try T5.snapshot(source)
        // 每一项慢一点，好在第二项拷的时候点“停止”
        let disk = crossVolume(copy: { from, to in
            try FileManager.default.copyItem(at: from, to: to)
            Thread.sleep(forTimeInterval: 0.3)
        })
        let run = Task { await m.performTransfer(.copy, items(m, ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"]), to: dest,
                                                 origin: .drag, disk: disk) }
        // 停止按钮：在第二项拷的时候点
        _ = await T5.waitFor { listing(dest).contains("harbor_night.png") }
        m.batchStop?.stop()
        await run.value
        #expect(try T5.snapshot(source) == before)
        #expect(listing(dest).count < 5)
        let placed = listing(dest).filter { !$0.hasSuffix(".xmp") }.count
        #expect(placed >= 1 && placed < 4)
        #expect(m.toast?.text == OpSummary.dragCopyStopped(placed: placed, untouched: 4 - placed))
        #expect(m.toast?.text == String(localized: "已停止：\(placed) 项已拷贝，\(4 - placed) 项没有拷贝"))
    }

    @Test("拷贝、移动进行中，涉及的盘记在 activeTransferVolumes 里，结束后清掉（SB-156、DR-37 用）")
    func busyVolumes() async throws {
        let (m, source) = try makeModel(["IMG_2052.jpg"])
        let dest = try tempFolder("T7")
        m.sidebar.adopt(VolumeSnapshot(volumes: [VolumeInfo(mountPoint: dest.path, name: "T7", kind: .external, readOnly: false, ejectable: true)]))
        let disk = crossVolume(copy: { from, to in
            try FileManager.default.copyItem(at: from, to: to)
            Thread.sleep(forTimeInterval: 0.5)
        })
        let run = Task { await m.performTransfer(.copy, m.allItems, to: dest, origin: .drag, disk: disk) }
        #expect(await T5.waitFor { !m.activeTransferVolumes.isEmpty })
        #expect(m.activeTransferVolumes[VolumeTable.normalized(dest.path)] == 1)
        #expect(m.activeTransferVolumes[VolumeTable.normalized(source.path)] == nil)   // 源在启动盘上，不记
        await run.value
        #expect(m.activeTransferVolumes.isEmpty)
    }
}
