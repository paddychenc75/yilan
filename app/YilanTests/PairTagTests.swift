import Darwin
import Foundation
import Testing
@testable import Yilan

// v0.7 C11：合成一项的访达标签（技术方案第四部分 3.13、5.2「打标签」一行；spec PR-154 至 PR-161、PR-21）。
// 写文件的测试只在 /tmp 下新建的临时文件夹里做。合成开关由测试自己打开，后台读拍摄信息卡住，一对只由当场验来判
// （见 PairCheckTests 的 pairModel）

private func red() -> TagEdit { .add(raw: FinderTagWriter.entry(name: TagNaming.current.name(.red), color: .red), key: .color(.red)) }
private func blue() -> TagEdit { .add(raw: FinderTagWriter.entry(name: TagNaming.current.name(.blue), color: .blue), key: .color(.blue)) }

/// 文件上的标签键（按文件上的顺序）
private func keys(_ dir: URL, _ name: String) -> [TagKey] {
    (FinderTags.read(dir.appendingPathComponent(name)) ?? []).map(\.key)
}

/// 写一段看不懂的标签属性（FinderTagWriter 不会去改它）
private func garble(_ url: URL) {
    let data = Data([1, 2, 3])
    _ = data.withUnsafeBytes { setxattr(url.path, FinderTags.attributeName, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
}

@MainActor
private func tagModel(_ dir: URL, reader: PairTestReader, grid: Bool = false) async throws -> BrowserModel {
    let m = try pairModel(dir, reader: reader, grid: grid)
    #expect(await T5.waitFor { m.tagsLoaded })
    return m
}

@MainActor
private func settle(_ m: BrowserModel) async {
    _ = await T5.waitFor { !m.tagWriteBusy && !m.pairCheckRunning }
    // 核对完后 runTagEdits 还会再置一次忙
    try? await Task.sleep(for: .milliseconds(30))
    _ = await T5.waitFor { !m.tagWriteBusy }
}

private let sameShot = ["A.JPG": pcCam, "A.ARW": pcCam]

@Suite("合成一项的标签（C11）", .serialized)
@MainActor
struct PairTagTests {
    @Test("PR-155、PR-156、PR-157、PR-158：RAW 红、JPEG 蓝显示合集；打绿后两个都是红蓝绿；⌘Z 各回各的；内容和修改时间不变")
    func unionFillAndUndo() async throws {
        let dir = try pairTmpFolder("tag-union", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try FinderTagWriter.apply(red(), to: dir.appendingPathComponent("A.ARW"))
        _ = try FinderTagWriter.apply(blue(), to: dir.appendingPathComponent("A.JPG"))
        let before = try T5.snapshot(dir)
        let shas = try ["A.ARW", "A.JPG"].map { try MetaFixtures.sha(dir.appendingPathComponent($0)) }
        let m = try await tagModel(dir, reader: PairTestReader(sameShot))
        #expect(Set(m.currentTags.map(\.key)) == [.color(.red), .color(.blue)])
        #expect(m.tagMark(.color(.red)) == .all && m.tagMark(.color(.blue)) == .all && m.tagMark(.color(.green)) == .none)
        // 只是打开、翻看：文件不变（PR-155）
        #expect(try T5.snapshot(dir) == before)
        m.toggleTag(.color(.green), source: .menu)
        await settle(m)
        #expect(Set(keys(dir, "A.ARW")) == [.color(.red), .color(.blue), .color(.green)])
        #expect(Set(keys(dir, "A.JPG")) == [.color(.red), .color(.blue), .color(.green)])
        // 标签只在扩展属性里：内容不变
        #expect(try ["A.ARW", "A.JPG"].map { try MetaFixtures.sha(dir.appendingPathComponent($0)) } == shas)
        await m.undoLast()
        await settle(m)
        #expect(keys(dir, "A.ARW") == [.color(.red)])
        #expect(keys(dir, "A.JPG") == [.color(.blue)])
    }

    @Test("PR-156、PR-157：合集里有红，点一下两个文件都去掉红，同时补齐对方独有的；撤销后各回原样")
    func removeFromBoth() async throws {
        let dir = try pairTmpFolder("tag-remove", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try FinderTagWriter.apply(red(), to: dir.appendingPathComponent("A.ARW"))
        _ = try FinderTagWriter.apply(blue(), to: dir.appendingPathComponent("A.JPG"))
        let m = try await tagModel(dir, reader: PairTestReader(sameShot))
        m.toggleTag(.color(.red), source: .keyboard)
        await settle(m)
        #expect(keys(dir, "A.ARW") == [.color(.blue)])
        #expect(keys(dir, "A.JPG") == [.color(.blue)])
        await m.undoLast()
        await settle(m)
        #expect(keys(dir, "A.ARW") == [.color(.red)])
        #expect(keys(dir, "A.JPG") == [.color(.blue)])
    }

    @Test("⌃0 清除：两个文件都清；撤销各回各的")
    func clearBoth() async throws {
        let dir = try pairTmpFolder("tag-clear", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try FinderTagWriter.apply(red(), to: dir.appendingPathComponent("A.ARW"))
        let m = try await tagModel(dir, reader: PairTestReader(sameShot))
        m.clearTags(source: .keyboard)
        await settle(m)
        #expect(keys(dir, "A.ARW").isEmpty && keys(dir, "A.JPG").isEmpty)
        await m.undoLast()
        await settle(m)
        #expect(keys(dir, "A.ARW") == [.color(.red)] && keys(dir, "A.JPG").isEmpty)
    }

    @Test("PR-159：一边打上、一边失败：按磁盘上的实际情况显示，警告条写明哪个没打上；没打上的那个属性原样")
    func oneSideFails() async throws {
        let dir = try pairTmpFolder("tag-one", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let raw = dir.appendingPathComponent("A.ARW")
        garble(raw)
        let m = try await tagModel(dir, reader: PairTestReader(sameShot))
        m.toggleTag(.color(.red), source: .menu)
        await settle(m)
        #expect(keys(dir, "A.JPG") == [.color(.red)])
        #expect(FinderTags.attribute(raw) == Data([1, 2, 3]))
        #expect(m.currentTags.map(\.key) == [.color(.red)])
        // v0.7 CW-66 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "\("A.ARW") 没打上标签：\(String(localized: "这个文件上已有的标签读不出来", comment: "标签属性格式不认识时的原因（新拟）"))"))
        #expect(m.toast?.tone == .warning)
        // 撤销只撤打上的那个
        await m.undoLast()
        await settle(m)
        #expect(keys(dir, "A.JPG").isEmpty && FinderTags.attribute(raw) == Data([1, 2, 3]))
    }

    @Test("PR-160：两个文件都存不了标签：按 0.6 的提示，不写任何文件")
    func bothFail() async throws {
        let dir = try pairTmpFolder("tag-both", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        garble(dir.appendingPathComponent("A.ARW"))
        garble(dir.appendingPathComponent("A.JPG"))
        let m = try await tagModel(dir, reader: PairTestReader(sameShot))
        let entries = m.undoHistory.entries.count
        m.toggleTag(.color(.red), source: .menu)
        await settle(m)
        #expect(FinderTags.attribute(dir.appendingPathComponent("A.ARW")) == Data([1, 2, 3]))
        #expect(FinderTags.attribute(dir.appendingPathComponent("A.JPG")) == Data([1, 2, 3]))
        #expect(m.undoHistory.entries.count == entries)
        // v0.7 CW-66 文案统一，负责人 2026-12-08 同意
        let reason = String(localized: "这个文件上已有的标签读不出来", comment: "标签属性格式不认识时的原因（新拟）")
        #expect(m.toast?.text == String(localized: "无法保存标签：\(reason)", comment: "TX-G21；%@ 是原因"))
    }

    @Test("PR-154：实况照片的项打标签，照片和小视频都改")
    func livePhotoBoth() async throws {
        let dir = try pairTmpFolder("tag-live", ["IMG_1.HEIC", "IMG_1.MOV"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let live = CaptureRecord(livePhotoID: "L1")
        let m = try await tagModel(dir, reader: PairTestReader(["IMG_1.HEIC": live, "IMG_1.MOV": live]))
        #expect(m.items.map(\.name) == ["IMG_1.HEIC"])
        m.toggleTag(.color(.red), source: .menu)
        await settle(m)
        #expect(keys(dir, "IMG_1.HEIC") == [.color(.red)] && keys(dir, "IMG_1.MOV") == [.color(.red)])
    }

    @Test("PR-21：还没验明、验不过：拆成两项，标签只打在显示的那个上，RAW 的扩展属性不变，警告条带撤销")
    func rejectedSplit() async throws {
        let dir = try pairTmpFolder("tag-split", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let raw = dir.appendingPathComponent("A.ARW")
        let before = try T5.snapshot(dir)["A.ARW"]
        let m = try await tagModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcOther]))
        m.toggleTag(.color(.red), source: .menu)
        await settle(m)
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG"])
        #expect(keys(dir, "A.JPG") == [.color(.red)])
        #expect(FinderTags.attribute(raw) == nil)
        #expect(try T5.snapshot(dir)["A.ARW"] == before)
        #expect(m.toast?.text == OpSummary.splitTagged(name: "A.JPG"))
        #expect(m.toast?.action == .undo)
    }

    @Test("PR-161：多选打标签：合成的一项两个文件都改，提示条里的数量是项数")
    func batch() async throws {
        let dir = try pairTmpFolder("tag-batch", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try await tagModel(dir, reader: PairTestReader(sameShot), grid: true)
        m.selectAllInGrid()
        #expect(m.selectedItems.map(\.name) == ["A.JPG", "B.jpg"])
        m.toggleTag(.color(.red), source: .menu)
        await settle(m)
        #expect(keys(dir, "A.JPG") == [.color(.red)] && keys(dir, "A.ARW") == [.color(.red)] && keys(dir, "B.jpg") == [.color(.red)])
        let name = TagNaming.current.name(.red)
        #expect(m.toast?.text == String(localized: "已给 \(2) 项添加标签“\(name)”"))
        await m.undoLast()
        await settle(m)
        #expect(keys(dir, "A.JPG").isEmpty && keys(dir, "A.ARW").isEmpty && keys(dir, "B.jpg").isEmpty)
    }

    // MARK: - C7–C12 审查修正

    @Test("审查第 3 条：RAW 的标签还没读到时去掉红：RAW 上的红也去掉（不按「没有标签」漏掉）；撤销各回各的")
    func otherTagsNotLoaded() async throws {
        let dir = try pairTmpFolder("tag-unread", ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = try FinderTagWriter.apply(red(), to: dir.appendingPathComponent("A.ARW"))
        _ = try FinderTagWriter.apply(red(), to: dir.appendingPathComponent("A.JPG"))
        let m = try await tagModel(dir, reader: PairTestReader(sameShot))
        let raw = try #require(m.allFiles.first { $0.name == "A.ARW" })
        // 模拟后台还没读到 RAW 的标签
        m.tags[raw.url] = nil
        #expect(m.tagMark(.color(.red)) == .all)
        m.toggleTag(.color(.red), source: .menu)
        await settle(m)
        #expect(keys(dir, "A.ARW").isEmpty)
        #expect(keys(dir, "A.JPG").isEmpty)
        await m.undoLast()
        await settle(m)
        #expect(keys(dir, "A.ARW") == [.color(.red)])
        #expect(keys(dir, "A.JPG") == [.color(.red)])
    }

    @Test("审查第 6 条：标签还在核对、还没进撤销记录时按 ⌘Z：先不接（菜单置灰），不去撤上一次、不和这次的写入并发")
    func undoWhileTagChecking() async throws {
        let dir = try pairTmpFolder("tag-undo-busy", ["A.ARW", "A.JPG", "B.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try await tagModel(dir, reader: PairTestReader(sameShot, delays: ["A.ARW": .milliseconds(300)]))
        // 先给 B 打上蓝（进撤销记录）
        let b = try #require(m.items.firstIndex { $0.name == "B.jpg" })
        m.select(b)
        m.toggleTag(.color(.blue), source: .menu)
        await settle(m)
        #expect(keys(dir, "B.jpg") == [.color(.blue)])
        // 再给还没验明的 A 打红：当场验 300 毫秒
        let a = try #require(m.items.firstIndex { $0.name == "A.JPG" })
        m.select(a)
        m.toggleTag(.color(.red), source: .menu)
        #expect(m.tagWriteBusy && !m.canUndo)
        await m.undoLast()
        #expect(keys(dir, "B.jpg") == [.color(.blue)])
        await settle(m)
        #expect(keys(dir, "A.ARW") == [.color(.red)] && keys(dir, "A.JPG") == [.color(.red)])
        // 写完后 ⌘Z 撤的是这一次
        await m.undoLast()
        await settle(m)
        #expect(keys(dir, "A.ARW").isEmpty && keys(dir, "A.JPG").isEmpty)
        #expect(keys(dir, "B.jpg") == [.color(.blue)])
    }
}
