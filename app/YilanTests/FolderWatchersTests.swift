import Foundation
import Testing
@testable import Yilan

// v0.8 FT22 边栏自己跟着变（技术方案第二部分做法 A8）：真实临时目录当“个人文件夹”，在访达之外直接新建、删除、改名，
// 看边栏 1 秒内跟着变；收起后不再监视、再展开补读；64 个上限；网络盘不开。对应 spec SB-124 至 SB-129、SB-188。

/// 临时目录里的“个人文件夹”，按表建子文件夹（路径用“/”分层）
@MainActor
private func makeHome(_ folders: [String]) throws -> String {
    let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-watch-\(UUID().uuidString)")
    for f in folders {
        try FileManager.default.createDirectory(at: home.appendingPathComponent(f, isDirectory: true), withIntermediateDirectories: true)
    }
    return VolumeTable.normalized(home.standardizedFileURL.path)
}

/// 真实读盘的边栏，卷表换成给定的（默认空：临时目录在启动盘上）
@MainActor
private func liveSidebar(home: String, volumes: [VolumeInfo] = []) -> SidebarModel {
    let defaults = UserDefaults(suiteName: "yilan.watch.test.\(UUID().uuidString)")!
    var io = SidebarIO.live
    io.volumes = { VolumeSnapshot(volumes: volumes, boot: nil) }
    let m = SidebarModel(store: SidebarStore(defaults: defaults), io: io, home: home)
    m.restoreDelay = .seconds(3600)
    return m
}

private func homeID(_ home: String) -> NodeID { NodeID(root: SidebarRootID(kind: .favorite, key: "home"), path: home) }

/// 条件成立为止，最多等 timeout
@MainActor
private func wait(_ timeout: Duration = .seconds(1), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@MainActor
private func children(_ m: SidebarModel, _ id: NodeID) -> [String] {
    guard case .loaded(let list) = m.tree.state(id) else { return [] }
    return list.map { ($0 as NSString).lastPathComponent }
}

@MainActor
private func expandAndLoad(_ m: SidebarModel, _ id: NodeID) async {
    m.expand(id)
    _ = await wait(.seconds(2)) { if case .loaded = m.tree.state(id) { return m.pendingReads == 0 } else { return false } }
}

@Suite("边栏：自己跟着变", .serialized)
@MainActor
struct FolderWatchersTests {
    @Test("SB-124：读过并展开着的层，新建、删除、改名文件夹 1 秒内边栏跟着变，不用刷新")
    func followsChanges() async throws {
        #expect(BuildFeature.watchFolders.isBuilt)
        let home = try makeHome(["甲", "乙"])
        let m = liveSidebar(home: home)
        m.start()
        let id = homeID(home)
        await expandAndLoad(m, id)
        #expect(children(m, id) == ["甲", "乙"])
        #expect(m.watchedPaths.contains(home))
        let fm = FileManager.default
        try fm.createDirectory(atPath: home + "/丙", withIntermediateDirectories: false)
        #expect(await wait { children(m, id) == ["丙", "甲", "乙"] || children(m, id) == ["甲", "乙", "丙"] })
        let sorted = SidebarTree.sortedPaths([home + "/甲", home + "/乙", home + "/丙"]).map { ($0 as NSString).lastPathComponent }
        #expect(children(m, id) == sorted)
        try fm.removeItem(atPath: home + "/甲")
        #expect(await wait { !children(m, id).contains("甲") })
        try fm.moveItem(atPath: home + "/乙", toPath: home + "/乙-改名")
        #expect(await wait { children(m, id).contains("乙-改名") && !children(m, id).contains("乙") })
        // 不是文件夹的变化（新建一个文件）不改边栏，也不出“正在读取…”
        try Data().write(to: URL(fileURLWithPath: home + "/a.jpg"))
        try await Task.sleep(for: .milliseconds(500))
        #expect(!m.tree.rows().contains { if case .note(_, .loading) = $0.kind { true } else { false } })
    }

    @Test("SB-125：收起的层不监视；再展开时重新读，收起期间的变化补上")
    func collapsedNotWatched() async throws {
        let home = try makeHome(["甲"])
        let m = liveSidebar(home: home)
        m.start()
        let id = homeID(home)
        await expandAndLoad(m, id)
        #expect(m.watchedPaths.contains(home))
        m.collapse(id)
        #expect(!m.watchedPaths.contains(home))
        try FileManager.default.createDirectory(atPath: home + "/乙", withIntermediateDirectories: false)
        try await Task.sleep(for: .milliseconds(600))
        #expect(children(m, id) == ["甲"])
        m.expand(id)
        #expect(await wait { children(m, id) == ["甲", "乙"] })
        #expect(m.watchedPaths.contains(home))
    }

    @Test("最多监视 64 层，超过的最早展开的那些不监视")
    func limit() async throws {
        let names = (0..<70).map { String(format: "d%02d", $0) }
        let home = try makeHome(names.map { $0 + "/x" })
        let m = liveSidebar(home: home)
        m.start()
        await expandAndLoad(m, homeID(home))
        for n in names {
            await expandAndLoad(m, NodeID(root: SidebarRootID(kind: .favorite, key: "home"), path: home + "/" + n))
        }
        #expect(m.watchedPaths.count == FolderWatchers.limit)
        #expect(!m.watchedPaths.contains(home))
        #expect(!m.watchedPaths.contains(home + "/d00"))
        #expect(m.watchedPaths.contains(home + "/d69"))
        #expect(FolderWatchers.kept(["a", "b", "c"], limit: 2) == ["b", "c"])
    }

    @Test("SB-126：网络盘上的层不监视")
    func networkNotWatched() async throws {
        let home = try makeHome(["nas/客户"])
        let nas = VolumeInfo(mountPoint: home + "/nas", name: "studio-nas", kind: .network, readOnly: false, ejectable: true,
                             server: "smb://studio-nas.local/studio-nas")
        let m = liveSidebar(home: home, volumes: [nas])
        m.start()
        _ = await wait { !m.volumes.isEmpty }
        let nasID = NodeID(root: SidebarRootID(kind: .volume, key: nas.mountPoint), path: nas.mountPoint)
        await expandAndLoad(m, nasID)
        #expect(children(m, nasID) == ["客户"])
        #expect(!m.watchedPaths.contains(nas.mountPoint))
        // 本机的照样监视
        await expandAndLoad(m, homeID(home))
        #expect(m.watchedPaths.contains(home))
    }

    @Test("SB-153：推出前停下对这个盘的监视，推不出去时恢复")
    func suspendForEject() async throws {
        let home = try makeHome(["卡/DCIM"])
        let card = VolumeInfo(mountPoint: home + "/卡", name: "卡", kind: .removable, readOnly: false, ejectable: true)
        let m = liveSidebar(home: home, volumes: [card])
        m.start()
        _ = await wait { !m.volumes.isEmpty }
        let cardID = NodeID(root: SidebarRootID(kind: .volume, key: card.mountPoint), path: card.mountPoint)
        await expandAndLoad(m, cardID)
        #expect(m.watchedPaths.contains(card.mountPoint))
        m.suspendWatching(volume: card.mountPoint)
        #expect(!m.watchedPaths.contains(card.mountPoint))
        m.resumeWatching(volume: card.mountPoint)
        #expect(m.watchedPaths.contains(card.mountPoint))
    }

    @Test("SB-127：当前文件夹在访达里被改名：边栏这一行显示新名字，仍然高亮")
    func currentRenamed() async throws {
        let home = try makeHome(["2026/精修", "2026/初选"])
        let m = liveSidebar(home: home)
        m.start()
        m.currentFolderDidChange(URL(fileURLWithPath: home + "/2026/精修"))
        let parent = NodeID(root: SidebarRootID(kind: .favorite, key: "home"), path: home + "/2026")
        await expandAndLoad(m, homeID(home))
        await expandAndLoad(m, parent)
        #expect(m.watchedPaths.contains(home + "/2026"))
        try FileManager.default.moveItem(atPath: home + "/2026/精修", toPath: home + "/2026/精修-终版")
        #expect(await wait { m.tree.current == home + "/2026/精修-终版" })
        let current = m.tree.rows().first { $0.isCurrent }
        #expect(current?.name == "精修-终版")
        #expect(!m.tree.rows().contains { $0.name == "精修" })
    }

    @Test("SB-188：当前文件夹在访达里被删：边栏里这一行立即消失")
    func currentDeleted() async throws {
        let home = try makeHome(["2026/精修", "2026/初选"])
        let m = liveSidebar(home: home)
        m.start()
        m.currentFolderDidChange(URL(fileURLWithPath: home + "/2026/精修"))
        let parent = NodeID(root: SidebarRootID(kind: .favorite, key: "home"), path: home + "/2026")
        await expandAndLoad(m, homeID(home))
        await expandAndLoad(m, parent)
        #expect(m.tree.rows().contains { $0.isCurrent && $0.name == "精修" })
        try FileManager.default.removeItem(atPath: home + "/2026/精修")
        #expect(await wait { !m.tree.rows().contains { $0.name == "精修" } })
        #expect(m.tree.rows().contains { $0.name == "初选" })
    }

    @Test("隐藏的当前文件夹不在列表里照样显示（SB-77），磁盘上有别的变化时也不被当成删了")
    func hiddenCurrentKept() async throws {
        let home = try makeHome([".私密", "甲"])
        let m = liveSidebar(home: home)
        m.start()
        m.currentFolderDidChange(URL(fileURLWithPath: home + "/.私密"))
        await expandAndLoad(m, homeID(home))
        try FileManager.default.createDirectory(atPath: home + "/乙", withIntermediateDirectories: false)
        #expect(await wait { children(m, homeID(home)).contains("乙") })
        #expect(m.tree.rows().contains { $0.isCurrent && $0.name == ".私密" })
    }
}
