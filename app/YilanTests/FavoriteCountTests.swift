import Foundation
import Testing
@testable import Yilan

// v0.8 送完说“那里现在有 N 项”（技术方案第三部分 2.6；spec FV-100 至 FV-104、FV-114；PRD 第 5 节 SP10）。
// 数法和主窗口一样；在目标所在盘的读盘队上数，最多等 0.5 秒，没数完就不写、之后也不补

/// 目标文件夹：5 对 RAW + JPEG、25 张 JPEG、1 段视频 + 它的 .LRF、2 个 .xmp、1 个隐藏文件、1 个子文件夹（里面 3 张）。
/// 一共 40 个文件；按合成设置打开时一览显示 31 项
private func countFolder(_ root: URL) throws -> URL {
    let dir = try FV.folder(root, "精修", FV.jpegs(25))
    for i in 1...5 {
        try Data("raw \(i)".utf8).write(to: dir.appendingPathComponent("DSC_000\(i).ARW"))
        try Data("jpeg \(i)".utf8).write(to: dir.appendingPathComponent("DSC_000\(i).JPG"))
    }
    try Data("video".utf8).write(to: dir.appendingPathComponent("DJI_0001.MP4"))
    try Data("lrf".utf8).write(to: dir.appendingPathComponent("DJI_0001.LRF"))
    try Data("<x/>".utf8).write(to: dir.appendingPathComponent("DSC_0001.xmp"))
    try Data("<x/>".utf8).write(to: dir.appendingPathComponent("p01.xmp"))
    try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent("aurora.jpg"), to: dir.appendingPathComponent(".hidden.jpg"))
    try FV.folder(root, "精修/子文件夹", FV.jpegs(3))
    return dir
}

@Suite("送完说那里现在有几项", .serialized)
@MainActor
struct FavoriteCountTests {
    @Test("数法：40 个文件 → 31 项（合成的一对算一项、不数 .xmp / .LRF / 隐藏文件 / 子文件夹）；合成关掉 → 36 项；读不了 → nil（FV-101）")
    func countRule() throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let dir = try countFolder(root)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter {
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path, isDirectory: &isDir)
            return !isDir.boolValue
        }
        #expect(files.count == 40)
        let on = PairingSettings(rawPlusJPEG: true, livePhoto: true, companions: true)
        #expect(FavoriteFolders.itemCount(in: dir, pairing: on) == 31)
        #expect(FavoriteFolders.itemCount(in: dir, pairing: .off) == 36)
        #expect(chmod(dir.path, 0o000) == 0)
        #expect(FavoriteFolders.itemCount(in: dir, pairing: on) == nil)
        _ = chmod(dir.path, 0o755)
        #expect(FavoriteFolders.itemCount(in: root.appendingPathComponent("不在"), pairing: on) == nil)
    }

    @Test("SP10：目标里原有 31 项，移动 1 张进去 → 提示条最后接“· 那里现在有 32 项”（次要文字色的半句，FV-100、FV-T22）；复制也一样")
    func noteAfterSend() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("harbor_night.png", "harbor_night.png")])
        _ = try countFolder(here)
        let settings = pairSettings()
        let m = try FV.model(here, [FV.inside("精修"), FV.inside("精修", .copy)], settings: settings)
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == OpSummary.moved(units: 1, files: 1, folder: "精修", origin: .favorite))
        #expect(m.toast?.note == String(localized: "· 那里现在有 \(32) 项"))
        #expect(OpSummary.countNote(32) == String(localized: "· 那里现在有 \(32) 项"))
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(1)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == OpSummary.copied(units: 1, files: 1, folder: "精修", renamed: 0))
        #expect(m.toast?.note == OpSummary.countNote(33))
    }

    @Test("数得慢（网络盘，数一次要 1 秒）：送完最多等 0.5 秒，提示条照常出、不写这半句，之后也不补（FV-102、FV-114）")
    func slowCount() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("harbor_night.png", "harbor_night.png")])
        let m = try FV.model(here, [FV.inside("精修")])
        let done = FVFlag()
        m.favoriteCounter = { folder, pairing in
            Thread.sleep(forTimeInterval: 1)
            done.set()
            return FavoriteFolders.itemCount(in: folder, pairing: pairing)
        }
        let start = ContinuousClock.now
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await T5.waitFor { m.toast != nil })
        let elapsed = ContinuousClock.now - start
        #expect(elapsed < .milliseconds(950), "提示条应当在送完 0.5 秒内出现，实际 \(elapsed)")
        #expect(!done.isSet)
        #expect(m.toast?.text == String(localized: "已移动 \(1) 项到“\("精修")”（新建）"))
        #expect(m.toast?.note == nil)
        #expect(await T5.waitFor { done.isSet })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(m.toast?.note == nil)
        // 数完之前也不挡下一次：提示条出现后就能再送
        #expect(!m.trashBusy)
    }

    @Test("不写这半句：“复制到文件夹…”“移动到文件夹…”（不数）、“已经有这张了”、“已经在“…”里了”、撤销后的“已放回”（FV-104）")
    func notWritten() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("harbor_night.png", "harbor_night.png")])
        let other = try FV.folder(root, "别处")
        let m = try FV.model(here, [FV.inside("精修", .copy), FV.inside("张三")])
        let calls = FVCounter()
        m.favoriteCounter = { folder, pairing in
            calls.add()
            return FavoriteFolders.itemCount(in: folder, pairing: pairing)
        }
        await m.performTransfer(.copy, [try #require(m.current)], to: other)
        #expect(m.toast != nil && m.toast?.note == nil)
        await m.performTransfer(.move, [try #require(m.current)], to: other)
        #expect(m.toast != nil && m.toast?.note == nil)
        #expect(calls.count == 0)
        await m.undoLast()
        #expect(m.toast?.note == nil)
        // 已经有这张了
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(m.toast?.note == OpSummary.countNote(1))
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == String(localized: "“\("精修")”里已经有这张了") && m.toast?.note == nil)
        // 已经在“张三”里了
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(1)))
        #expect(m.toast?.text == String(localized: "已经在“\("张三")”里了") && m.toast?.note == nil)
    }

    @Test("“那里现在有”跟在重名半句后面：先去掉句号再接（FV-103）")
    func stripsSentenceEnd() {
        let end = OpSummary.sentenceEnd
        let (text, note) = OpSummary.withCount("已移动 1 项到“精修”，1 项因重名已改名" + end, count: 4)
        #expect(text == "已移动 1 项到“精修”，1 项因重名已改名" && note == OpSummary.countNote(4))
        #expect(OpSummary.withCount("已移动 1 项到“精修”", count: nil) == ("已移动 1 项到“精修”", nil))
    }
}
