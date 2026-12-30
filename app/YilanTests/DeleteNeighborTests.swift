import Foundation
import Testing
@testable import Yilan

// v0.7 删除后跳错（macOS 15 验证时发现，所有系统都有）：排序不是名称、合成开着、筛选开着时，
// 删除后要显示眼前列表里原来紧跟其后的那一张（已是最后一张时显示上一张；spec PR-126、TF-40 同一规则，0.5 V4-06、X3-10）。
// 以前单张删除从 allFiles（按名称、没合成）里按 items 的位置取下一张，跳到别的照片；移动从 items 取所以对。
// 写文件只在 /tmp 下新建的临时文件夹里做；移到废纸篓用的是测试进程的假废纸篓。

/// 十个文件 P01…P10：拍摄时间、修改时间都和名称顺序不同
private let dnNames = (1...10).map { String(format: "P%02d.jpg", $0) }
/// 第 i 个文件的名次（拍摄时间、修改时间都按它）
private let dnRank = [7, 2, 9, 0, 5, 1, 8, 3, 6, 4]

private func dnFolder(_ label: String, _ names: [String] = dnNames) throws -> URL {
    let dir = URL(fileURLWithPath: "/tmp/yilan-delete-neighbor-\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (i, name) in names.enumerated() {
        let url = dir.appendingPathComponent(name)
        try Data("body of \(name)".utf8).write(to: url)
        let rank = dnRank[i % dnRank.count]
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(rank) * 600)],
                                              ofItemAtPath: url.path)
    }
    return dir
}

/// 拍摄时间按 dnRank 给（和修改时间不同的刻度，免得两种排序碰巧一样）
private func dnRecords(_ names: [String] = dnNames) -> [String: CaptureRecord] {
    var table: [String: CaptureRecord] = [:]
    for (i, name) in names.enumerated() { table[name] = CaptureRecord(wallClock: 1_600_000_000 + Double(dnRank[i % dnRank.count]) * 60) }
    return table
}

@MainActor
private func dnModel(_ dir: URL, records: [String: CaptureRecord] = dnRecords()) async throws -> BrowserModel {
    let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
    m.captureScheduler = CaptureScheduler(reader: NamedCaptureReader(records).reader)
    m.captureMemo = CaptureMemo()
    let items = try FolderScanner.scan(folder: dir)
    m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: 0))
    #expect(await T5.waitFor { m.captureComplete })
    return m
}

@MainActor
private func pickInGrid(_ m: BrowserModel, _ indexes: [Int]) {
    for (n, i) in indexes.enumerated() { m.gridClick(m.items[i].url, command: n > 0, shift: false) }
}

@Suite("删除后显示哪一张：排序、合成、筛选（v0.7 删除后跳错）", .serialized)
@MainActor
struct DeleteNeighborTests {
    /// 画廊视图里在 index 处删除：显示原来紧跟其后的那一张；最后一张时显示上一张
    private func expectNeighbor(_ m: BrowserModel, at index: Int) async {
        m.select(index)
        let before = m.items
        let cur = before[index]
        let expected = index + 1 < before.count ? before[index + 1] : before[index - 1]
        await m.performDelete(cur)
        #expect(m.items.count == before.count - 1)
        #expect(m.current?.url == expected.url, "删 \(cur.name) 后应显示 \(expected.name)，实际 \(m.current?.name ?? "nil")")
        #expect(m.items == before.filter { $0.url != cur.url })
    }

    @Test("按拍摄时间排序：单张删除显示原来紧跟其后的那一张，最后一张时显示上一张")
    func captureTimeSingle() async throws {
        let dir = try dnFolder("capture")
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try await dnModel(dir)
        m.applySort(ItemSortOrder(key: .captureTime, ascending: true))
        #expect(m.items.map(\.name) != dnNames)   // 确实不是名称顺序
        await expectNeighbor(m, at: 6)
        await expectNeighbor(m, at: 2)
        await expectNeighbor(m, at: m.items.count - 1)
    }

    @Test("按修改时间排序（新的在前）：单张删除显示原来紧跟其后的那一张；图标视图里选中后面一张（V4-06）")
    func modifiedSingle() async throws {
        let dir = try dnFolder("modified")
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try await dnModel(dir)
        m.applySort(ItemSortOrder(key: .modified, ascending: false))
        #expect(m.items.map(\.name) != dnNames)
        await expectNeighbor(m, at: 4)
        await expectNeighbor(m, at: m.items.count - 1)
        // 图标视图里单张删除：选中后面一张
        m.setViewMode(.grid)
        pickInGrid(m, [3])
        let before = m.items
        await m.performDelete(before[3])
        #expect(m.grid.only == before[4].url, "图标视图应选中 \(before[4].name)")
    }

    @Test("合成开着（RAW + JPEG 合成一项）：单张删除显示原来紧跟其后的那一项，不跳到合成的那一项")
    func pairedSingle() async throws {
        let dir = try pairTmpFolder("delete-neighbor", ["A.ARW", "A.JPG", "B.jpg", "C.jpg", "D.HEIC", "D.MOV", "E.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let reader = PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam,
                                     "D.HEIC": CaptureRecord(livePhotoID: "X"), "D.MOV": CaptureRecord(livePhotoID: "X")])
        let m = try pairModel(dir, reader: reader)
        #expect(m.items.map(\.name) == ["A.JPG", "B.jpg", "C.jpg", "D.HEIC", "E.jpg"])
        await expectNeighbor(m, at: 1)    // B → C（以前跳到 A）
        await expectNeighbor(m, at: 1)    // C → D（以前跳到别的）
        #expect(m.current?.name == "D.HEIC")
        await expectNeighbor(m, at: 2)    // E 是最后一项 → 上一项 D
    }

    @Test("筛选开着（只看 JPEG），按拍摄时间排序：单张删除显示结果里原来紧跟其后的那一张")
    func filteredSingle() async throws {
        let names = dnNames.enumerated().map { i, n in i % 3 == 0 ? n.replacingOccurrences(of: ".jpg", with: ".png") : n }
        let dir = try dnFolder("filter", names)
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try await dnModel(dir, records: dnRecords(names))
        m.applySort(ItemSortOrder(key: .captureTime, ascending: true))
        var f = BrowseFilter()
        f.format.selected = [.jpeg]
        m.setBrowseFilter(f)
        #expect(m.browseFilter.isActive && m.items.allSatisfy { $0.url.pathExtension == "jpg" } && m.items.count == 6)
        await expectNeighbor(m, at: 1)    // 结果按拍摄时间是 P06 P02 P08 P05 P09 P03：删 P02 应显示 P08
        await expectNeighbor(m, at: 2)
        await expectNeighbor(m, at: m.items.count - 1)
    }

    @Test("批量删除（拍摄时间、修改时间、合成、筛选）：焦点落在第一张被删的原来位置上现在的那一张（X3-10）；画廊视图里 ⌘Z 显示放回的几项里列表最前的那一项")
    func batch() async throws {
        // 按拍摄时间、按修改时间
        for order in [ItemSortOrder(key: .captureTime, ascending: true), ItemSortOrder(key: .modified, ascending: false)] {
            let dir = try dnFolder("batch")
            defer { try? FileManager.default.removeItem(at: dir) }
            let m = try await dnModel(dir)
            m.applySort(order)
            m.setViewMode(.grid)
            let before = m.items
            pickInGrid(m, [5, 2, 7])
            await m.performBatchDelete(m.selectedItems)
            #expect(m.items == before.filter { ![2, 5, 7].map { before[$0].url }.contains($0.url) })
            #expect(m.grid.focus == before[3].url, "\(order.key)：焦点应在 \(before[3].name)")
            // 换到画廊视图再撤销：显示放回的三张里在列表中最前的那一张（before[2]），不是名称最前的
            m.setViewMode(.gallery)
            await m.undoLast()
            // 跨目录移回时，文件的加入时间由文件系统重新给出。文件身份、创建日期和顺序仍需完全恢复。
            let restored = try before.enumerated().map { index, old in
                guard [2, 5, 7].contains(index) else { return old }
                let url = URL(fileURLWithPath: old.url.path)
                let values = try url.resourceValues(forKeys: [.addedToDirectoryDateKey])
                return MediaItem(url: old.url, format: old.format, fileSize: old.fileSize,
                                 modificationDate: old.modificationDate, fileID: old.fileID,
                                 creationDate: old.creationDate, addedDate: values.directoryAddedDate)
            }
            #expect(m.items == restored)
            #expect(m.current?.url == before[2].url, "\(order.key)：撤销后应显示 \(before[2].name)，实际 \(m.current?.name ?? "nil")")
        }
        // 合成开着
        let dir = try pairTmpFolder("delete-neighbor-batch", ["A.ARW", "A.JPG", "B.jpg", "C.jpg", "D.jpg", "E.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]), grid: true)
        pickInGrid(m, [1, 3])   // B、D
        await m.performBatchDelete(m.selectedItems)
        #expect(m.items.map(\.name) == ["A.JPG", "C.jpg", "E.jpg"] && m.grid.focus?.lastPathComponent == "C.jpg")
        // 筛选开着
        let names = dnNames.enumerated().map { i, n in i % 3 == 0 ? n.replacingOccurrences(of: ".jpg", with: ".png") : n }
        let fdir = try dnFolder("batch-filter", names)
        defer { try? FileManager.default.removeItem(at: fdir) }
        let fm = try await dnModel(fdir, records: dnRecords(names))
        fm.applySort(ItemSortOrder(key: .captureTime, ascending: true))
        var f = BrowseFilter()
        f.format.selected = [.jpeg]
        fm.setBrowseFilter(f)
        fm.setViewMode(.grid)
        let before = fm.items
        pickInGrid(fm, [1, 4])
        await fm.performBatchDelete(fm.selectedItems)
        #expect(fm.grid.focus == before[2].url)
    }
}
