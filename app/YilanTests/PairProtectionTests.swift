import Darwin
import Foundation
import Testing
@testable import Yilan

// v0.7 C12：受保护按项算（技术方案第四部分 3.14、5.2「受保护」一行；spec PR-206 至 PR-222）。
// 写文件的测试只在 /tmp 下新建的临时文件夹里做；锁定用真的 chflags uchg，结束时解锁再删。
// 合成开关由测试自己打开，后台读拍摄信息卡住，一对只由当场验来判（见 PairCheckTests 的 pairModel）

private let sameShot = ["A.JPG": pcCam, "A.ARW": pcCam]

private func lock(_ url: URL) { #expect(chflags(url.path, UInt32(UF_IMMUTABLE)) == 0) }

private func cleanup(_ dir: URL) {
    for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] {
        _ = chflags(dir.appendingPathComponent(name).path, 0)
    }
    try? FileManager.default.removeItem(at: dir)
}

@MainActor
private func protectedModel(_ dir: URL, locked: Int, grid: Bool = false) async throws -> BrowserModel {
    let m = try pairModel(dir, reader: PairTestReader(sameShot), grid: grid)
    #expect(await T5.waitFor { m.protectedURLs.count == locked })
    // 先当场验一次，记成已验明
    _ = await m.planUnits(for: m.items, action: .copy)
    return m
}

@Suite("受保护按项算（C12）", .serialized)
@MainActor
struct PairProtectionTests {
    @Test("PR-206、PR-207：RAW 锁定，这一项就受保护；按文件的 isFileLocked 只认 RAW；小锁画在显示文件上")
    func itemLevel() async throws {
        let dir = try pairTmpFolder("prot-item", ["A.ARW", "A.JPG", "B.jpg"])
        defer { cleanup(dir) }
        lock(dir.appendingPathComponent("A.ARW"))
        let m = try await protectedModel(dir, locked: 1)
        let a = try #require(m.items.first { $0.name == "A.JPG" })
        let b = try #require(m.items.first { $0.name == "B.jpg" })
        #expect(m.isProtected(a) && !m.isProtected(b))
        #expect(!m.isFileLocked(a.url))
        #expect(m.lockedFiles(of: a).map(\.name) == ["A.ARW"])
        #expect(m.displayProtected.contains(a.url))
        #expect(m.current == a && m.currentIsProtected)
        #expect(m.currentProtectionText == String(localized: "已保护（\("A.ARW") 已锁定）", comment: "信息面板「保护」一行、小锁悬停提示：合成的一项里锁定的那个文件；%@ 是文件名"))
        // 关掉合成：各管各的，JPEG 不再算受保护（0.6）
        m.settings.pairRawJPEG = false
        m.pairingSettingsChanged()
        let jpeg = try #require(m.items.first { $0.name == "A.JPG" })
        #expect(!m.isProtected(jpeg))
    }

    @Test("PR-210：删除受保护的一项：不弹确认框，两个文件都不删，警告条写明哪个文件锁定；两个都锁定时换括号")
    func deleteRefused() async throws {
        let dir = try pairTmpFolder("prot-del", ["A.ARW", "A.JPG"])
        defer { cleanup(dir) }
        lock(dir.appendingPathComponent("A.ARW"))
        let before = try T5.snapshot(dir)
        let m = try await protectedModel(dir, locked: 1)
        m.settings.confirmBeforeDelete = true
        m.requestDelete()
        #expect(m.pendingDelete == nil)
        #expect(m.toast?.text == m.protectedNotDeletedText(m.current!))
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "这一项受保护（\("A.ARW") 已锁定），两个文件都没有删除。先在访达的“显示简介”里取消“已锁定”。",
                                        comment: "删除受保护的一项的警告条（PR-210）；%@ 是锁定的文件名"))
        try await Task.sleep(for: .milliseconds(100))
        #expect(try T5.snapshot(dir) == before)
        // 两个都锁定
        lock(dir.appendingPathComponent("A.JPG"))
        m.rereadProtection(m.allFiles.map(\.url))
        #expect(await T5.waitFor { m.protectedURLs.count == 2 })
        m.requestDelete()
        #expect(m.pendingDelete == nil)
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "这一项受保护（两个文件都已锁定），两个文件都没有删除。先在访达的“显示简介”里取消“已锁定”。",
                                        comment: "删除受保护的一项的警告条（PR-210）：两个文件都锁定"))
        #expect(try T5.snapshot(dir) == before)
    }

    @Test("PR-211、PR-219、PR-220：受保护的一项「移动到文件夹…」是灰的，悬停写明哪个文件锁定；批量移动时跳过它、两个文件都不动")
    func moveRefused() async throws {
        let dir = try pairTmpFolder("prot-move", ["A.ARW", "A.JPG", "B.jpg"])
        let dest = try pairTmpFolder("prot-move-dest", [])
        defer { cleanup(dir); cleanup(dest) }
        lock(dir.appendingPathComponent("A.ARW"))
        let m = try await protectedModel(dir, locked: 1, grid: true)
        let a = try #require(m.items.first { $0.name == "A.JPG" })
        m.setGridSelection(GridSelection.click(a.url), scrollToFocus: false)
        #expect(m.transferTargets.map(\.name) == ["A.JPG"])
        #expect(!m.canMove)
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        let hint = String(localized: "这一项受保护（\("A.ARW") 已锁定），先在访达的“显示简介”里取消“已锁定”才能移动。",
                          comment: "移动受保护的一项的警告条（PR-211）；%@ 是锁定的文件名")
        #expect(m.moveProtectedHint == hint)
        let menu = m.fileMenu(.gridItem).first { if case .action(.moveTo) = $0.kind { true } else { false } }
        #expect(menu?.help == hint && menu?.enabled == false)
        // 全是受保护的：直接调也一个都不动，警告条同一句（PR-220）
        await m.performTransfer(.move, [a], to: dest)
        #expect(m.toast?.text == hint)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        // 批量：跳过它，另一项照常（PR-219）
        m.selectAllInGrid()
        await m.performTransfer(.move, m.selectedItems, to: dest)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dest.path).sorted() == ["B.jpg"])
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("A.ARW").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("A.JPG").path))
        #expect(m.toast?.text.contains(String(localized: "，\(1) 张受保护的没有移动")) == true)
    }

    @Test("PR-213：锁的只是 RAW，这一项也不能打标签：色点置灰，⌃ 快捷键出 0.6 的提示，两个文件都不改")
    func tagsRefused() async throws {
        let dir = try pairTmpFolder("prot-tag", ["A.ARW", "A.JPG"])
        defer { cleanup(dir) }
        lock(dir.appendingPathComponent("A.ARW"))
        let m = try await protectedModel(dir, locked: 1)
        m.mainWindowIsKey = true
        #expect(m.tagTargets.isEmpty && m.tagTargetsAllProtected && !m.canEditTags)
        m.toggleTag(.color(.red), source: .menu)
        m.tagShortcut(1)
        #expect(m.toast?.text == BrowserModel.protectedTagHint)
        try await Task.sleep(for: .milliseconds(100))
        #expect(FinderTags.attribute(dir.appendingPathComponent("A.JPG")) == nil)
        #expect(FinderTags.attribute(dir.appendingPathComponent("A.ARW")) == nil)
    }

    @Test("PR-217：锁的是另一个文件，「替换原图」「改原图方向」也按受保护置灰")
    func editRefused() async throws {
        let dir = try pairTmpFolder("prot-edit", ["A.ARW", "A.JPG"])
        defer { cleanup(dir) }
        lock(dir.appendingPathComponent("A.ARW"))
        let m = try await protectedModel(dir, locked: 1)
        #expect(m.currentIsProtected)
        // 编辑中锁定状态变了也按项算（LK4-07）
        let a = try #require(m.current)
        let raw = m.allFiles.filter { $0.name == "A.ARW" }.map(\.url)
        m.applyProtection(checked: raw, locked: [], from: m.protectionOrder.begin())
        #expect(!m.isProtected(a))
        m.applyProtection(checked: raw, locked: Set(raw), from: m.protectionOrder.begin())
        #expect(m.isProtected(a))
    }

    @Test("PR-221：在访达里给其中一个文件勾上、去掉「已锁定」：小锁和菜单跟着变")
    func followsFinder() async throws {
        let dir = try pairTmpFolder("prot-follow", ["A.ARW", "A.JPG"])
        defer { cleanup(dir) }
        let m = try await protectedModel(dir, locked: 0)
        let a = try #require(m.current)
        #expect(!m.isProtected(a))
        let raw = dir.appendingPathComponent("A.ARW")
        lock(raw)
        m.folderAttributesDidChange(realPaths: [raw.resolvingSymlinksInPath().path])
        #expect(await T5.waitFor { m.isProtected(a) })
        #expect(m.displayProtected.contains(a.url))
        _ = chflags(raw.path, 0)
        m.folderAttributesDidChange(realPaths: [raw.resolvingSymlinksInPath().path])
        #expect(await T5.waitFor { !m.isProtected(a) })
    }
}
