import AppKit
import Foundation
import Testing
@testable import Yilan

// 保护标记（v0.6 LK，缩小后的范围：能读出来、能筛选，对锁定文件的写操作干净地拒绝）。
// 锁定的文件只在测试自己的临时目录里建，结束前解锁以便清理

/// 测试夹具：锁上（设 uchg）。用完调用 unlockAll
@discardableResult
func lockFile(_ url: URL) throws -> URL {
    try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
    return url
}

/// 把目录里的文件全部解锁（测试结束前调用，免得临时目录删不掉）
func unlockAll(_ dir: URL) {
    for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
        try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: dir.appendingPathComponent(name).path)
    }
}

/// 一个锁定文件的「指纹」：内容摘要、修改时间（纳秒）、是否锁定
func lockedFingerprint(_ url: URL) throws -> String {
    let t = MetaFixtures.mtime(url)
    return try MetaFixtures.sha(url) + "@\(t.tv_sec).\(t.tv_nsec)#\(FileLock.isLocked(url))"
}

@MainActor
func protectedModel(_ names: [String] = ["aurora.jpg", "IMG_2034.jpg", "harbor_night.png", "river.mp4"],
                    locked: [String] = ["IMG_2034.jpg", "river.mp4"], settings: AppSettings? = nil) async throws -> (BrowserModel, URL) {
    let dir = try MetaFixtures.copy(names)
    for name in locked { try lockFile(dir.appendingPathComponent(name)) }
    let m = try T5.model(dir, settings: settings)
    _ = await T5.waitFor { m.protectedURLs.count == locked.count && m.tagsLoaded }
    return (m, dir)
}

@Suite("保护标记：读取、显示、筛选（LK1、LK2、LK6）", .serialized)
struct ProtectionReadTests {
    @Test("只认文件自己的「已锁定」：只读权限、只读文件夹都不算（LK1-01）")
    func lockFlag() throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        defer { unlockAll(dir); try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }
        let a = dir.appendingPathComponent("aurora.jpg"), b = dir.appendingPathComponent("IMG_2034.jpg")
        try lockFile(a)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: b.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        #expect(FileLock.isLocked(a))
        #expect(!FileLock.isLocked(b))
        #expect(FileLock.lockedAmong([a, b, dir.appendingPathComponent("missing.jpg")]) == [a])
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: b.path)
    }

    @Test("打开文件夹后在后台读出来；视频也算；信息面板、「拷贝信息」有保护一行；外部去掉锁定后跟着变（LK1-04 至 LK1-07）")
    @MainActor
    func readAndRefresh() async throws {
        let (m, dir) = try await protectedModel()
        defer { unlockAll(dir) }
        let locked = dir.appendingPathComponent("IMG_2034.jpg")
        #expect(m.protectedURLs.map(\.lastPathComponent).sorted() == ["IMG_2034.jpg", "river.mp4"])
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        #expect(m.currentIsProtected)
        m.setInfoVisible(true)
        _ = await T5.waitFor { m.info != nil }
        #expect(m.copyInfoText()?.components(separatedBy: "\n").last == String(localized: "保护：已保护（文件已锁定）", comment: "拷贝信息里的保护行（TX-L13）"))
        // 在访达里去掉「已锁定」：属性变化事件 → 重读
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked.path)
        m.folderAttributesDidChange(realPaths: [locked.resolvingSymlinksInPath().path])
        #expect(await T5.waitFor { !m.currentIsProtected })
        #expect(m.copyInfoText()?.contains(String(localized: "保护：已保护（文件已锁定）", comment: "拷贝信息里的保护行（TX-L13）")) == false)
        try lockFile(locked)
        m.folderAttributesDidChange(realPaths: [locked.resolvingSymlinksInPath().path])
        #expect(await T5.waitFor { m.currentIsProtected })
    }

    @Test("筛选「已保护」：只在有受保护的文件时出现；数量按其他条件算；和格式、标签同时满足；摘要写「已保护」（LK2-01 至 LK2-03）")
    @MainActor
    func filter() async throws {
        let (m, dir) = try await protectedModel()
        defer { unlockAll(dir) }
        #expect(m.filterFacets.hasProtected && m.filterFacets.protectedCount == 2)
        m.toggleProtectionFilter()
        #expect(Set(m.items.map(\.name)) == ["IMG_2034.jpg", "river.mp4"])
        #expect(m.browseFilter.summaryParts == [String(localized: "已保护", comment: "筛选胶囊、按钮摘要（TX-L03）")])
        m.toggleFormat(.jpeg)
        #expect(m.items.map(\.name) == ["IMG_2034.jpg"])
        #expect(m.browseFilter.activeKinds == 2)
        // 「已保护」的数量算上格式条件
        #expect(m.filterFacets.protectedCount == 1)
        #expect(m.filteredCounts[.videos] == 0)
        m.clearBrowseFilter()
        #expect(!m.browseFilter.protection.isActive && m.items.count == 4)
        // 没有受保护文件的文件夹：分区不出现
        let plain = try MetaFixtures.copy(["aurora.jpg"])
        m.apply(FolderScanner.Result(folder: plain, items: try FolderScanner.scan(folder: plain), initialIndex: 0,
                                     sidecars: SidecarIndex.scan(folder: plain, media: [])))
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!m.filterFacets.hasProtected && m.protectedURLs.isEmpty)
    }

    @Test("简洁模式里显示和筛选都保留，筛选条件不清（LK6、SM-12、SM-13）")
    @MainActor
    func simpleMode() async throws {
        let (m, dir) = try await protectedModel()
        defer { unlockAll(dir) }
        m.toggleProtectionFilter()
        m.setSimpleMode(true)
        #expect(m.browseFilter.protection.isActive && m.items.count == 2)
        #expect(m.showsProtection && m.filterFacets.hasProtected)
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        #expect(m.currentIsProtected)
    }
}
