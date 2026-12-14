import Foundation
import Testing
@testable import Yilan

// v0.8 复制到常用文件夹：“已经有这张了”（技术方案第三部分 2.4；spec FV-54、FV-70 至 FV-79、FV-112；
// PRD 第 5 节 SP8 第 1 条；实验 X16：FAT32 最多差 1.999999999 秒，负责人定“相差不超过 2 秒，正好 2 秒也算”）。
// 判断错的代价只能是少复制一项，绝不覆盖：每个用例都核对目标里原有的文件逐字节、修改时间不变

private let second: Int64 = 1_000_000_000

/// 固定的大小和修改时间（纳秒）
private func stamps(_ table: [String: BatchTransfer.FileStamp]) -> (URL) -> BatchTransfer.FileStamp? {
    { table[$0.path] }
}

private func regular(_ size: Int64, _ modified: Int64) -> BatchTransfer.FileStamp {
    BatchTransfer.FileStamp(size: size, modified: modified, isRegular: true)
}

@Suite("复制到常用文件夹：已经有这张了", .serialized)
@MainActor
struct FavoriteCopyTests {
    // MARK: 判断本身（整数纳秒，不经浮点数）

    @Test("修改时间相差 0、1.999999999、正好 2.000000000 秒：算已经有了；2.000000001、2.5 秒：不算；先后反过来一样（FV-72、X16）")
    func toleranceBoundary() {
        let base: Int64 = 1_765_000_000 * second + 123_456_789
        let src = URL(fileURLWithPath: "/s/a.jpg"), dst = URL(fileURLWithPath: "/d/a.jpg")
        let cases: [(Int64, Bool)] = [
            (0, true), (1, true), (1_999_999_999, true), (2_000_000_000, true),
            (2_000_000_001, false), (2_500_000_000, false), (3 * second, false),
        ]
        for (diff, same) in cases {
            for sign: Int64 in [1, -1] {
                let look = stamps([src.path: regular(100, base), dst.path: regular(100, base + sign * diff)])
                #expect(BatchTransfer.isSameFile(src, as: dst, stamp: look) == same, "相差 \(sign * diff) 纳秒")
            }
        }
        #expect(BatchTransfer.sameTimeTolerance == 2_000_000_000)
    }

    @Test("大小差 1 字节、一边不是普通文件（文件夹、符号链接）、一边读不到、修改时间相减溢出：都不算（FV-72、FV-74）")
    func notSame() {
        let src = URL(fileURLWithPath: "/s/a.jpg"), dst = URL(fileURLWithPath: "/d/a.jpg")
        let t: Int64 = 1_765_000_000 * second
        #expect(!BatchTransfer.isSameFile(src, as: dst, stamp: stamps([src.path: regular(100, t), dst.path: regular(101, t)])))
        #expect(!BatchTransfer.isSameFile(src, as: dst, stamp: stamps([src.path: regular(100, t),
                                                                       dst.path: .init(size: 100, modified: t, isRegular: false)])))
        #expect(!BatchTransfer.isSameFile(src, as: dst, stamp: stamps([src.path: regular(100, t)])))
        #expect(!BatchTransfer.isSameFile(src, as: dst, stamp: stamps([src.path: regular(100, .max), dst.path: regular(100, .min)])))
    }

    @Test("真实文件：用 utimensat 精确到纳秒设修改时间，liveStamp 读出整数纳秒；符号链接不跟进去")
    func liveStamp() throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let dir = try FV.folder(root, "a", [("x.jpg", "aurora.jpg")])
        let file = dir.appendingPathComponent("x.jpg")
        try FV.setModified(file, sec: 1_765_000_000, nsec: 999_999_999)
        let stamp = try #require(BatchTransfer.liveStamp(file))
        #expect(stamp.modified == 1_765_000_000 * second + 999_999_999 && stamp.isRegular)
        #expect(stamp.size == Int64(try Data(contentsOf: file).count))
        let link = dir.appendingPathComponent("l.jpg")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(BatchTransfer.liveStamp(link)?.isRegular == false)
        #expect(BatchTransfer.liveStamp(dir.appendingPathComponent("不在.jpg")) == nil)
    }

    // MARK: 按键送

    /// 张三里一张 aurora.jpg，精修里有一份同名同大小、修改时间差 offset 纳秒的；按 ⌥1（复制到“当前文件夹里的‘精修’”）
    private func copyOnce(offset: Int64) async throws -> (toast: Toast?, listing: [String], theirsKept: Bool, mineKept: Bool) {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let dest = try FV.folder(root, "张三/精修", [("aurora.jpg", "aurora.jpg")])
        try FV.setModified(here.appendingPathComponent("aurora.jpg"), sec: 1_765_000_000, nsec: 0)
        let total = 1_765_000_000 * second + offset
        try FV.setModified(dest.appendingPathComponent("aurora.jpg"), sec: Int(total / second), nsec: Int(total % second))
        let mine = try FV.tree(here).filter { !$0.key.hasPrefix("精修") && $0.key != "." }
        let theirs = try FV.tree(dest)["aurora.jpg"]
        let m = try FV.model(here, [FV.inside("精修", .copy)])
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        let mineAfter = try FV.tree(here).filter { !$0.key.hasPrefix("精修") && $0.key != "." }
        return (m.toast, FV.listing(dest), try FV.tree(dest)["aurora.jpg"] == theirs, mineAfter == mine)
    }

    @Test("SP8 第 1 条：同一张再复制一次（目标里那份慢 1.999999999 秒 / 正好 2 秒）→ ““精修”里已经有这张了”，信息图标，什么都不复制，不写“那里现在有”（FV-72、FV-75）")
    func againWithinTolerance() async throws {
        for offset in [Int64(0), 1_999_999_999, 2_000_000_000, -2_000_000_000] {
            let r = try await copyOnce(offset: offset)
            #expect(r.toast?.text == String(localized: "“\("精修")”里已经有这张了"), "相差 \(offset)")
            #expect(r.toast?.symbol == "info.circle" && r.toast?.tone == .normal && r.toast?.note == nil, "相差 \(offset)")
            #expect(r.listing == ["aurora.jpg"] && r.theirsKept && r.mineKept, "相差 \(offset)")
        }
    }

    @Test("同名同大小、修改时间差 2.000000001 秒：不是同一个文件，加序号复制一份，原有的不动（FV-74）")
    func beyondTolerance() async throws {
        let r = try await copyOnce(offset: 2_000_000_001)
        #expect(r.listing == ["aurora 2.jpg", "aurora.jpg"] && r.theirsKept && r.mineKept)
        let text = OpSummary.copied(units: 1, files: 1, folder: "精修", renamed: 1)
        #expect(r.toast?.text == OpSummary.withCount(text, count: 2).text && r.toast?.note == OpSummary.countNote(2))
    }

    @Test("同名、大小不同（同样的修改时间）：加序号，不覆盖（FV-74）")
    func differentSize() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let dest = try FV.folder(root, "张三/精修", [("aurora.jpg", "IMG_2034.jpg")])
        try FV.setModified(here.appendingPathComponent("aurora.jpg"), sec: 1_765_000_000, nsec: 0)
        try FV.setModified(dest.appendingPathComponent("aurora.jpg"), sec: 1_765_000_000, nsec: 0)
        let theirs = try FV.tree(dest)
        let m = try FV.model(here, [FV.inside("精修", .copy)])
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(FV.listing(dest) == ["aurora 2.jpg", "aurora.jpg"])
        #expect(try FV.tree(dest)["aurora.jpg"] == theirs["aurora.jpg"])
    }

    @Test("多选 3 项、其中 2 项已经有了：只复制没有的，“已复制 1 项到“精修”，另有 2 项那里已经有了 · 那里现在有 3 项”（FV-76）；全都有了：““精修”里已经有这 3 项了”（FV-75）")
    func partlyThere() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", FV.jpegs(3))
        let dest = try FV.folder(root, "张三/精修")
        for name in ["p01.jpg", "p02.jpg"] {
            try FileManager.default.copyItem(at: here.appendingPathComponent(name), to: dest.appendingPathComponent(name))
        }
        let theirs = try FV.tree(dest)
        let mine = try FV.snapshot(here).filter { $0.key != "精修" }
        let m = try FV.model(here, [FV.inside("精修", .copy)], grid: true)
        m.selectAllInGrid()
        #expect(m.transferTargets.count == 3)
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        let text = OpSummary.copied(units: 1, files: 1, folder: "精修", renamed: 0, alreadyThere: 2)
        #expect(text == String(localized: "已复制 \(1) 项到“\("精修")”") + String(localized: "，另有 \(2) 项那里已经有了") + OpSummary.sentenceEnd)
        #expect(m.toast?.text == OpSummary.withCount(text, count: 3).text)
        #expect(m.toast?.note == OpSummary.countNote(3))
        #expect(FV.listing(dest) == ["p01.jpg", "p02.jpg", "p03.jpg"])
        let destNow = try FV.tree(dest)
        #expect(destNow["p01.jpg"] == theirs["p01.jpg"] && destNow["p02.jpg"] == theirs["p02.jpg"])
        #expect(try FV.snapshot(here).filter { $0.key != "精修" } == mine)
        // 再来一次：全都有了
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == String(localized: "“\("精修")”里已经有这 \(3) 项了"))
        #expect(m.toast?.symbol == "info.circle" && m.toast?.note == nil)
        #expect(FV.listing(dest).count == 3)
    }

    @Test("移动到常用文件夹、“复制到文件夹…”都不判断：同名同一个文件也加序号（FV-78）")
    func onlyFavoriteCopyChecks() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let dest = try FV.folder(root, "张三/精修")
        for name in ["aurora.jpg", "IMG_2034.jpg"] {
            try FileManager.default.copyItem(at: here.appendingPathComponent(name), to: dest.appendingPathComponent(name))
        }
        let theirs = try FV.tree(dest)
        let m = try FV.model(here, [FV.inside("精修", .move)])
        // 面板的“复制到文件夹…”（origin .panel，不带 skipExisting）
        await m.performTransfer(.copy, [try #require(m.current)], to: dest)
        #expect(FV.listing(dest) == ["IMG_2034.jpg", "aurora 2.jpg", "aurora.jpg"])
        #expect(m.toast?.note == nil)
        // 移动到常用文件夹
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(FV.listing(dest).contains("aurora 3.jpg") && !FV.exists(here.appendingPathComponent("aurora.jpg")))
        let destNow = try FV.tree(dest)
        #expect(destNow["aurora.jpg"] == theirs["aurora.jpg"] && destNow["IMG_2034.jpg"] == theirs["IMG_2034.jpg"])
    }

    @Test("固定的文件夹就是当前文件夹：复制时每个都“已经有了”，不复制出带序号的副本；移动照 0.7 TF-51（FV-54）")
    func fixedIsCurrent() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "交付", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let before = try FV.tree(root)
        let m = try FV.model(here, [FV.fixed(here, .copy), FV.fixed(here, .move)])
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == String(localized: "“\("交付")”里已经有这张了"))
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(1)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == String(localized: "这些文件已经在这个文件夹里"))
        #expect(try FV.tree(root) == before)
    }

    @Test("复制之后在原处改了这张（修改时间变了），再复制：加序号复制一份新的（FV-79）")
    func changedAfterCopy() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let m = try FV.model(here, [FV.inside("精修", .copy)])
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        let dest = here.appendingPathComponent("精修")
        let (sec, nsec) = FV.modified(dest.appendingPathComponent("aurora.jpg"))
        try FV.setModified(here.appendingPathComponent("aurora.jpg"), sec: sec + 3, nsec: nsec)
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(FV.listing(dest) == ["aurora 2.jpg", "aurora.jpg"])
    }

    @Test("RAW + JPEG 的一项：两个都已经有了才不复制；只有一个有了，整项照常复制、两个用同一个序号，原有的不动（FV-73）")
    func pairs() async throws {
        let dir = try pairTmpFolder("fvcopy", ["A.ARW", "A.JPG", "B.JPG"])
        defer { FV.cleanup(dir) }
        let dest = try FV.folder(dir, "精修")
        let settings = pairSettings()
        settings.favoriteFolders = [FV.inside("精修", .copy)]
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]), settings: settings)
        #expect(m.current?.name == "A.JPG")
        // 先送一次：两个都进去
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(FV.listing(dest) == ["A.ARW", "A.JPG"])
        // 再送：两个都有了
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == String(localized: "“\("精修")”里已经有这张了"))
        #expect(FV.listing(dest) == ["A.ARW", "A.JPG"])
        // 删掉目标里的 RAW，再送：整项复制，两个都带“ 2”，原有的 JPEG 不动
        try FileManager.default.removeItem(at: dest.appendingPathComponent("A.ARW"))
        let theirs = try FV.tree(dest)["A.JPG"]
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(FV.listing(dest) == ["A 2.ARW", "A 2.JPG", "A.JPG"])
        #expect(try FV.tree(dest)["A.JPG"] == theirs)
    }

    @Test("文字：中英文都有、复数对（FV-T23 至 FV-T25）")
    func texts() {
        #expect(OpSummary.favoriteAlready(name: "精修", count: 1) == String(localized: "“\("精修")”里已经有这张了"))
        #expect(OpSummary.favoriteAlready(name: "精修", count: 4) == String(localized: "“\("精修")”里已经有这 \(4) 项了"))
        #expect(OpSummary.alreadyThereClause(2) == String(localized: "，另有 \(2) 项那里已经有了"))
        // 有“已经有了”半句时末尾有句号；没有时（0.6 原样）不加
        #expect(OpSummary.copied(units: 3, files: 3, folder: "精修", renamed: 0) == String(localized: "已复制 \(3) 项到“\("精修")”"))
        #expect(OpSummary.copied(units: 1, files: 1, folder: "精修", renamed: 0, newFolder: true, alreadyThere: 1)
                .hasPrefix(String(localized: "已复制 \(1) 项到“\("精修")”（新建）")))
    }
}
