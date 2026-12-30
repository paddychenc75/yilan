import Foundation
import Testing
@testable import Yilan

// v0.7 D2-1：FolderMemory 和「记住每个文件夹上次看到哪一张」（RM1；技术方案第五部分 3.5、第 7 节）

private func tempDir(_ label: String) throws -> URL {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-rm-\(label)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// 造一个文件夹：names 里的文件（内容随便写，只扫描不解码）
private func folder(_ names: [String]) throws -> URL {
    let dir = try tempDir("f")
    for (i, name) in names.enumerated() {
        try Data(repeating: UInt8(i % 250), count: 64 + i).write(to: dir.appendingPathComponent(name))
    }
    return dir
}

/// 50 张图：IMG_001.jpg … IMG_050.jpg
private func fiftyImages() throws -> URL {
    try folder((1...50).map { String(format: "IMG_%03d.jpg", $0) })
}

/// 和 FolderScanner.open 打开文件夹时一样的扫描结果（openedFolder）
@MainActor
private func openFolder(_ model: BrowserModel, _ dir: URL) throws {
    let items = try FolderScanner.scan(folder: dir)
    model.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: items.isEmpty ? nil : 0,
                                     sidecars: SidecarIndex.scan(folder: dir, media: items), openedFolder: true))
}

/// 打开一个具体文件（RM-09）
@MainActor
private func openFile(_ model: BrowserModel, _ file: URL) throws {
    let result = try FolderScanner.open(file)
    model.apply(result)
}

@MainActor
private func makeModel(_ settings: AppSettings = T5.settings()) -> BrowserModel {
    let m = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
    m.folderMemory = FolderMemory(fileURL: nil)
    return m
}

@Suite("FolderMemory 本身（D2-1）", .serialized)
@MainActor
struct FolderMemoryStoreTests {
    private let a = URL(fileURLWithPath: "/tmp/yilan-rm/A")
    private let b = URL(fileURLWithPath: "/tmp/yilan-rm/B")

    @Test("读写往返：写盘后另建一份读回来相同；文件格式带 version 1、键排好序、没有的字段不写")
    func roundTrip() throws {
        let dir = try tempDir("store")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("sub/folder-memory.json")
        let m = FolderMemory(fileURL: file)
        m.setLastFile("IMG_0037.HEIC", for: a, at: Date(timeIntervalSince1970: 100))
        m.setSort(ItemSortOrder(key: .captureTime, ascending: false), for: b, at: Date(timeIntervalSince1970: 200))
        m.flush()
        let again = FolderMemory(fileURL: file)
        #expect(again.record(for: a) == FolderRecord(sort: nil, lastFile: "IMG_0037.HEIC", touched: Date(timeIntervalSince1970: 100)))
        #expect(again.record(for: b)?.sort == ItemSortOrder(key: .captureTime, ascending: false))
        #expect(again.record(for: b)?.lastFile == nil)
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.hasPrefix(#"{"folders":{"#))
        #expect(text.contains(#""version":1"#))
        #expect(text.contains(#""/tmp/yilan-rm/A":{"lastFile":"IMG_0037.HEIC","touched":100}"#))
        #expect(text.contains(#""sort":{"ascending":false,"key":"captureTime"}"#))
        // 同样的内容写出同样的字节
        #expect(try FolderMemory.encode(again.records) == Data(contentsOf: file))
    }

    @Test("键是标准化的路径：/x/./A 和 /x/A 是同一个文件夹")
    func standardizedKey() {
        let m = FolderMemory(fileURL: nil)
        m.setLastFile("a.jpg", for: URL(fileURLWithPath: "/tmp/yilan-rm/./A"))
        #expect(m.record(for: a)?.lastFile == "a.jpg")
    }

    @Test("RM-17：最多 500 条，超过时最久没打开的先丢；touch 让它变成最近的")
    func evictsOldest() {
        let m = FolderMemory(fileURL: nil)
        for i in 0..<FolderMemory.limit {
            m.setLastFile("x.jpg", for: URL(fileURLWithPath: "/tmp/yilan-rm/\(i)"), at: Date(timeIntervalSince1970: Double(i + 10)))
        }
        // 第 0 个最久，但刚打开过
        m.touch(URL(fileURLWithPath: "/tmp/yilan-rm/0"), at: Date(timeIntervalSince1970: 10_000))
        m.setLastFile("y.jpg", for: a, at: Date(timeIntervalSince1970: 20_000))
        #expect(m.records.count == FolderMemory.limit)
        #expect(m.record(for: URL(fileURLWithPath: "/tmp/yilan-rm/0")) != nil)
        #expect(m.record(for: URL(fileURLWithPath: "/tmp/yilan-rm/1")) == nil)   // 第 1 个成了最久的，丢掉
        #expect(m.record(for: a)?.lastFile == "y.jpg")
    }

    @Test("空记录不占名额：sort 和 lastFile 都没有的不留；touch 不新建记录")
    func emptyRecordsDropped() {
        let m = FolderMemory(fileURL: nil)
        m.touch(a)
        #expect(m.records.isEmpty)
        m.setSort(nil, for: a)
        #expect(m.records.isEmpty)
        m.setSort(ItemSortOrder(key: .modified, ascending: true), for: a)
        m.setSort(nil, for: a)
        #expect(m.record(for: a) == nil)
    }

    @Test("RM-15、RM-16：clearPositions 只清位置，排序留着")
    func clearPositionsKeepsSort() {
        let m = FolderMemory(fileURL: nil)
        m.setLastFile("1.jpg", for: a)
        m.setLastFile("2.jpg", for: b)
        m.setSort(ItemSortOrder(key: .captureTime, ascending: true), for: b)
        m.clearPositions()
        #expect(m.record(for: a) == nil)
        #expect(m.record(for: b)?.lastFile == nil)
        #expect(m.record(for: b)?.sort == ItemSortOrder(key: .captureTime, ascending: true))
    }

    @Test("文件损坏当成空的，下次写入时覆盖")
    func corruptIsEmpty() throws {
        let dir = try tempDir("corrupt")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(FolderMemory.fileName)
        try Data("not json {".utf8).write(to: file)
        let m = FolderMemory(fileURL: file)
        #expect(m.records.isEmpty && !m.readOnly && !m.fileWasMissing)
        m.setLastFile("a.jpg", for: a)
        m.flush()
        #expect(FolderMemory(fileURL: file).record(for: a)?.lastFile == "a.jpg")
    }

    @Test("文件里的 version 比认识的大：照读，但这一次运行不写文件")
    func newerVersionIsReadOnly() throws {
        let dir = try tempDir("newer")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(FolderMemory.fileName)
        let original = Data(#"{"folders":{"/tmp/yilan-rm/A":{"lastFile":"a.jpg","touched":5}},"version":2}"#.utf8)
        try original.write(to: file)
        let m = FolderMemory(fileURL: file)
        #expect(m.readOnly)
        #expect(m.record(for: a)?.lastFile == "a.jpg")
        m.setLastFile("b.jpg", for: a)
        m.flush()
        #expect(m.record(for: a)?.lastFile == "b.jpg")   // 内存里照记
        #expect(try Data(contentsOf: file) == original)  // 文件一个字节都不变
        // 新版本换了记录的样子、整体读不出：也不覆盖
        let odd = Data(#"{"folders":[1,2,3],"version":3}"#.utf8)
        try odd.write(to: file)
        let n = FolderMemory(fileURL: file)
        #expect(n.readOnly && n.records.isEmpty)
        n.setLastFile("c.jpg", for: a)
        n.flush()
        #expect(try Data(contentsOf: file) == odd)
    }

    @Test("改动 1 秒后合并成一次写盘（不调 flush 也会落盘）")
    func debouncedWrite() async throws {
        let dir = try tempDir("debounce")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(FolderMemory.fileName)
        let m = FolderMemory(fileURL: file)
        m.setLastFile("a.jpg", for: a)
        m.setLastFile("b.jpg", for: a)
        #expect(!FileManager.default.fileExists(atPath: file.path))   // 不是每改一次就写
        #expect(await T5.waitFor { FileManager.default.fileExists(atPath: file.path) })
        try await Task.sleep(for: .milliseconds(100))
        #expect(FolderMemory(fileURL: file).record(for: a)?.lastFile == "b.jpg")
    }

    @Test("原子写：唯一的写调用是 Data.write(to:options: .atomic)；源码里没有别的写文件、删文件的调用")
    func atomicWriteOnly() throws {
        let source = try String(contentsOf: T5.sourceRoot.appendingPathComponent("Model/FolderMemory.swift"), encoding: .utf8)
        let writes = source.components(separatedBy: "\n").filter { $0.contains(".write(to:") }
        #expect(writes.count == 1)
        #expect(writes.first?.contains("data.write(to: url, options: .atomic)") == true)
        for banned in ["removeItem", "moveItem", "copyItem", "createFile", "FileHandle"] {
            #expect(!source.contains(banned), "FolderMemory 里不该出现 \(banned)")
        }
    }

    @Test("写盘过程中目标文件要么是旧的要么是新的：连写 50 次，每次读到的都是完整的 JSON")
    func atomicReplace() throws {
        let dir = try tempDir("atomic")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(FolderMemory.fileName)
        let m = FolderMemory(fileURL: file)
        for i in 0..<50 {
            m.setLastFile("\(i).jpg", for: a)
            m.flush()
            let read = FolderMemory.decode(try Data(contentsOf: file))
            #expect(read.records[FolderMemory.key(a)]?.lastFile == "\(i).jpg")
        }
    }

    @Test("seedIfEmpty：第一次运行用最近打开垫底，只取封面在那个文件夹里的；文件已存在时不垫")
    func seed() throws {
        let dir = try tempDir("seed")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(FolderMemory.fileName)
        let recents = [
            RecentFolder(path: "/tmp/yilan-rm/A", coverPath: "/tmp/yilan-rm/A/IMG_9.jpg", itemCount: 3, openedAt: Date(timeIntervalSince1970: 50)),
            RecentFolder(path: "/tmp/yilan-rm/B", coverPath: "/tmp/elsewhere/x.jpg", itemCount: 3, openedAt: Date()),
            RecentFolder(path: "/tmp/yilan-rm/C", coverPath: nil, itemCount: 0, openedAt: Date()),
        ]
        let m = FolderMemory(fileURL: file)
        #expect(m.fileWasMissing)
        m.seedIfEmpty(from: recents)
        #expect(m.record(for: a) == FolderRecord(sort: nil, lastFile: "IMG_9.jpg", touched: Date(timeIntervalSince1970: 50)))
        #expect(m.record(for: b) == nil)
        #expect(m.records.count == 1)
        m.flush()
        // 第二次运行：文件已经有了，不再垫（哪怕记录被清空过）
        let n = FolderMemory(fileURL: file)
        n.clearPositions()
        n.seedIfEmpty(from: recents)
        #expect(n.records.isEmpty)
    }

    @Test("性能：500 条记录的解码不超过 5 毫秒")
    func decodePerformance() throws {
        let m = FolderMemory(fileURL: nil)
        for i in 0..<FolderMemory.limit {
            m.setLastFile("IMG_\(i).HEIC", for: URL(fileURLWithPath: "/Users/someone/Pictures/2026/旅行 \(i)"))
            if i % 3 == 0 { m.setSort(ItemSortOrder(key: .captureTime, ascending: false), for: URL(fileURLWithPath: "/Users/someone/Pictures/2026/旅行 \(i)")) }
        }
        let data = try FolderMemory.encode(m.records)
        _ = FolderMemory.decode(data)   // 预热
        var best = Duration.seconds(1)
        for _ in 0..<5 {
            let t = ContinuousClock.now
            let decoded = FolderMemory.decode(data)
            best = min(best, .now - t)
            #expect(decoded.records.count == FolderMemory.limit)
        }
        #expect(best < .milliseconds(5), "解码 500 条用了 \(best)")
    }

}

@Suite("记住每个文件夹上次看到哪一张：模型（D2-1，RM1）", .serialized)
@MainActor
struct FolderPositionTests {
    @Test("RM1 第一条：停在第 37 张 → 换文件夹 → 回来停在第 37 张；删掉它后停在第一张，不提示")
    func returnsToRememberedFile() throws {
        let one = try fiftyImages(), two = try folder(["a.jpg", "b.jpg"])
        defer { try? FileManager.default.removeItem(at: one); try? FileManager.default.removeItem(at: two) }
        let before = try T5.snapshot(one)
        let m = makeModel()
        try openFolder(m, one)
        #expect(m.currentIndex == 0)   // RM-07：没记过停在第一张
        m.select(36)
        m.rememberPosition()           // open() 开头做的事
        try openFolder(m, two)
        #expect(m.current?.name == "a.jpg")
        m.rememberPosition()
        try openFolder(m, one)
        #expect(m.current?.name == "IMG_037.jpg")
        #expect(m.currentIndex == 36)
        // RM-19：打开、翻看、离开前后文件夹里的文件数量、内容、修改时间都不变
        #expect(try T5.snapshot(one) == before)
        // RM-08：记住的文件不在了
        m.rememberPosition()
        try FileManager.default.removeItem(at: one.appendingPathComponent("IMG_037.jpg"))
        let toastBefore = m.toast
        try openFolder(m, one)
        #expect(m.currentIndex == 0)
        #expect(m.toast == toastBefore)
    }

    @Test("RM-09：打开一个具体文件时显示的就是它，不管记住的位置；RM-12：不属于当前类型时切回全部")
    func openingFileIgnoresMemory() throws {
        let dir = try folder(["a.jpg", "b.jpg", "c.jpg", "d.mov"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = T5.settings()
        settings.startFilter = .images
        let m = makeModel(settings)
        #expect(m.filter == .images)
        m.folderMemory.setLastFile("c.jpg", for: dir)
        try openFile(m, dir.appendingPathComponent("b.jpg"))
        #expect(m.current?.name == "b.jpg")
        try openFile(m, dir.appendingPathComponent("d.mov"))
        #expect(m.current?.name == "d.mov")
        #expect(m.filter == .all)
    }

    @Test("RM-10、RM-11、RM-31：记住的是视频、启动时只看图片：类型不变、停在第一张；切回全部后当前这一张不变")
    func blockedByType() throws {
        let dir = try folder(["a.jpg", "b.jpg", "c.mov", "d.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = T5.settings()
        settings.startFilter = .images
        let m = makeModel(settings)
        m.folderMemory.setLastFile("c.mov", for: dir)
        try openFolder(m, dir)
        #expect(m.filter == .images)
        #expect(m.currentIndex == 0)
        #expect(m.current?.name == "a.jpg")
        m.setFilter(.all)
        #expect(m.current?.name == "a.jpg")
    }

    @Test("0.6 打开文件夹时第一个文件不属于当前类型会改类型；这一版以文件夹打开不改（RM-11）")
    func folderOpenKeepsType() throws {
        let dir = try folder(["a.mov", "b.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = T5.settings()
        settings.startFilter = .images
        let m = makeModel(settings)
        try openFolder(m, dir)
        #expect(m.filter == .images)
        #expect(m.current?.name == "b.jpg")
    }

    @Test("RM-21：改了排序方式后再打开，仍停在同一个文件（序号跟着变）")
    func independentOfSortOrder() throws {
        let dir = try fiftyImages()
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = makeModel()
        m.folderMemory.setLastFile("IMG_010.jpg", for: dir)
        // 旧记录与共用排序冲突时，仍按共用排序恢复这个目录的位置。
        m.folderMemory.setSort(.nameAscending, for: dir)
        m.settings.sortOverride = ItemSortOrder(key: .name, ascending: false)
        try openFolder(m, dir)
        #expect(m.current?.name == "IMG_010.jpg")
        #expect(m.currentIndex == 40)
    }

    @Test("RM-22、RM-29：记住的是合成一项里藏起来的 RAW，停在那一项；关掉合成后再打开停在显示的那个文件")
    func pairedItem() throws {
        let dir = try folder(["A.JPG", "A.NEF", "B.JPG", "C.HEIC", "C.MOV"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = makeModel(pairSettings())
        m.captureMemo = CaptureMemo()
        m.folderMemory.setLastFile("C.MOV", for: dir)
        try openFolder(m, dir)
        #expect(m.items.map(\.name) == ["A.JPG", "B.JPG", "C.HEIC"])
        #expect(m.current?.name == "C.HEIC")
        m.folderMemory.setLastFile("A.NEF", for: dir)
        try openFolder(m, dir)
        #expect(m.current?.name == "A.JPG")
        // 离开时显示的是合成的项：记下显示的那个文件；关掉合成后再打开仍停在它
        m.select(2)
        m.rememberPosition()
        #expect(m.folderMemory.record(for: dir)?.lastFile == "C.HEIC")
        m.settings.pairRawJPEG = false
        m.settings.pairLivePhoto = false
        let plain = makeModel()
        plain.folderMemory = m.folderMemory
        try openFolder(plain, dir)
        #expect(plain.current?.name == "C.HEIC")
    }

    @Test("RM-02、RM-28、RM-13：图标视图里记有焦点的那一张，没有焦点不改；以图标视图打开时选中并滚到记住的那一张")
    func gridFocus() throws {
        let dir = try fiftyImages()
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = T5.settings()
        settings.openFolderView = .grid
        let m = makeModel(settings)
        m.folderMemory.setLastFile("IMG_020.jpg", for: dir)
        m.prepareView(forFolder: true)
        try openFolder(m, dir)
        #expect(m.isGrid)
        #expect(m.grid.focus?.lastPathComponent == "IMG_020.jpg")
        #expect(m.grid.selection.map(\.lastPathComponent) == ["IMG_020.jpg"])
        #expect(m.gridScrollRequest?.url.lastPathComponent == "IMG_020.jpg")
        m.grid = .single(dir.appendingPathComponent("IMG_030.jpg"))
        m.rememberPosition()
        #expect(m.folderMemory.record(for: dir)?.lastFile == "IMG_030.jpg")
        m.grid = .empty
        m.rememberPosition()
        #expect(m.folderMemory.record(for: dir)?.lastFile == "IMG_030.jpg")
    }

    @Test("RM-24、RM-25：空文件夹不改原来的记录；只有一个文件时停在它上面")
    func emptyAndSingle() throws {
        let dir = try folder([])
        let single = try folder(["only.png"])
        defer { try? FileManager.default.removeItem(at: dir); try? FileManager.default.removeItem(at: single) }
        let m = makeModel()
        m.folderMemory.setLastFile("gone.jpg", for: dir)
        try openFolder(m, dir)
        #expect(m.current == nil)
        m.rememberPosition()
        #expect(m.folderMemory.record(for: dir)?.lastFile == "gone.jpg")
        try openFolder(m, single)
        #expect(m.current?.name == "only.png")
    }

    @Test("RM-27：文件夹打不开、只显示一个文件时不记、不动它的记录")
    func unreadableFolder() throws {
        let m = makeModel()
        let folder = URL(fileURLWithPath: "/tmp/yilan-rm-unreadable")
        m.folderMemory.setLastFile("x.jpg", for: folder, at: Date(timeIntervalSince1970: 7))
        let item = MediaItem(url: folder.appendingPathComponent("y.jpg"), format: .standard, fileSize: 1, modificationDate: .distantPast)
        m.apply(FolderScanner.Result(folder: folder, items: [item], initialIndex: 0, folderUnreadable: true))
        m.rememberPosition()
        #expect(m.folderMemory.record(for: folder) == FolderRecord(sort: nil, lastFile: "x.jpg", touched: Date(timeIntervalSince1970: 7)))
    }

    @Test("RM-15：清除菜单后清掉全部位置、到下一次打开文件夹之前不记（正开着的离开时也不记）；排序留着（RM-16）")
    func clearMenu() throws {
        let one = try fiftyImages(), two = try folder(["a.jpg", "b.jpg"])
        defer { try? FileManager.default.removeItem(at: one); try? FileManager.default.removeItem(at: two) }
        let m = makeModel()
        m.folderMemory.setSort(ItemSortOrder(key: .modified, ascending: true), for: two)
        m.folderMemory.setLastFile("b.jpg", for: two)
        try openFolder(m, one)
        m.select(20)
        m.recents.record(folder: one, cover: m.current?.url, itemCount: 50)
        m.clearRecents()
        #expect(m.recents.folders.isEmpty)
        #expect(m.folderMemory.record(for: two)?.lastFile == nil)
        #expect(m.folderMemory.record(for: two)?.sort == ItemSortOrder(key: .modified, ascending: true))
        // 正开着的文件夹离开时、退出时都不记
        m.rememberPosition()
        m.saveFolderMemory()
        #expect(m.folderMemory.record(for: one) == nil)
        // 打开别的文件夹后恢复记录：停在第一张
        try openFolder(m, two)
        #expect(m.current?.name == "a.jpg")
        m.select(1)
        m.rememberPosition()
        #expect(m.folderMemory.record(for: two)?.lastFile == "b.jpg")
        m.rememberPosition()
        try openFolder(m, one)
        #expect(m.currentIndex == 0)
    }

    @Test("RM-30：只读的文件夹同样记得住（记在一览自己的数据里）")
    func readOnlyFolder() throws {
        let dir = try fiftyImages()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let before = try T5.snapshot(dir)
        let m = makeModel()
        try openFolder(m, dir)
        #expect(!m.folderWritable)
        m.select(9)
        m.rememberPosition()
        try openFolder(m, dir)
        #expect(m.current?.name == "IMG_010.jpg")
        #expect(try T5.snapshot(dir) == before)
    }
}
