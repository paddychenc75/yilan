import Foundation
import Testing
@testable import Yilan

/// 按文件名给拍摄信息的假读取器
final class NamedCaptureReader: @unchecked Sendable {
    private let lock = NSLock()
    private var records: [String: CaptureRecord]
    init(_ records: [String: CaptureRecord]) { self.records = records }
    func set(_ name: String, _ record: CaptureRecord) { lock.withLock { records[name] = record } }
    var reader: CaptureScheduler.Reader {
        { [self] item, _ in lock.withLock { records[item.name] ?? CaptureRecord() } }
    }
}

// v0.7 B5：走模型的筛选（切类型不删条件、拍摄信息读回来后结果跟着变、保存旋转后暂留）
@Suite("拍摄信息筛选：模型（B5）", .serialized)
@MainActor
struct CaptureFilterModelTests {
    private func model(_ names: [String], _ reader: NamedCaptureReader) async throws -> (BrowserModel, URL) {
        let dir = try CaptureFixtures.folder()
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        m.captureScheduler = CaptureScheduler(reader: reader.reader)
        m.captureMemo = CaptureMemo()
        let items = names.map { name -> MediaItem in
            let url = dir.appendingPathComponent(name)
            return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: 1,
                             modificationDate: Date(timeIntervalSince1970: 1_000))
        }
        m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: 0))
        #expect(await T5.waitFor { m.captureComplete })
        return (m, dir)
    }

    @Test("FL-121、FL-125、FL-129：选长焦和 MOV → 切到视频暂时不起作用 → 切回全部恢复；清除一起清")
    func dormantAcrossTypeSwitch() async throws {
        let reader = NamedCaptureReader(["a.jpg": cfRecord(focal: 300), "b.jpg": cfRecord(focal: 50),
                                         "c.mov": cfRecord(), "d.mov": cfRecord()])
        let (m, dir) = try await model(["a.jpg", "b.jpg", "c.mov", "d.mov"], reader)
        defer { try? FileManager.default.removeItem(at: dir) }
        m.toggleCaptureValue(.band(.superTele))
        #expect(m.items.map(\.name) == ["a.jpg"])
        m.setFilter(.videos)
        #expect(m.filter == .videos)
        #expect(m.chosenFilter.focal.bands == [.superTele])          // 原样留着
        #expect(m.browseFilter.focal.bands.isEmpty)               // 视频下暂时不起作用
        #expect(m.items.map(\.name) == ["c.mov", "d.mov"])
        #expect(m.filteredCounts == [.all: 1, .images: 1, .videos: 2])   // 每个类型按自己的 effective 数
        m.setFilter(.all)
        #expect(m.browseFilter.focal.bands == [.superTele] && m.items.map(\.name) == ["a.jpg"])
        // 0.6 的格式胶囊（FL-129）：选 MOV → 切到图片不起作用、不删 → 切回全部仍生效
        m.clearBrowseFilter()
        m.toggleFormat(.mov)
        #expect(m.items.map(\.name) == ["c.mov", "d.mov"])
        m.setFilter(.images)
        #expect(m.chosenFilter.format.selected == [.mov] && m.browseFilter.format.selected.isEmpty)
        #expect(m.items.map(\.name) == ["a.jpg", "b.jpg"])
        // 在图片下又选了同一分区的 JPEG：切回全部后两边选的都在（FL-125）
        m.toggleFormat(.jpeg)
        #expect(m.chosenFilter.format.selected == [.mov, .jpeg] && m.browseFilter.format.selected == [.jpeg])
        m.setFilter(.all)
        #expect(m.items.count == 4)
        m.toggleFormat(.jpeg)
        #expect(m.items.map(\.name) == ["c.mov", "d.mov"])
        // 清除把暂时不起作用的一起清掉（FL-126）
        m.setFilter(.images)
        m.clearBrowseFilter()
        m.setFilter(.all)
        #expect(!m.chosenFilter.isActive && m.items.count == 4)
    }

    @Test("FL-19、FL-20：筛选生效时新来的文件先按无记录，读完后按自己的拍摄信息进结果")
    func newFilesJoinResultsAfterRead() async throws {
        let reader = NamedCaptureReader(["a.jpg": cfRecord(camera: "A"), "b.jpg": cfRecord(camera: "B")])
        let (m, dir) = try await model(["a.jpg", "b.jpg"], reader)
        defer { try? FileManager.default.removeItem(at: dir) }
        m.toggleCaptureValue(.camera("A"))
        #expect(m.items.map(\.name) == ["a.jpg"])
        reader.set("c.jpg", cfRecord(camera: "a "))
        let fresh = MediaItem(url: dir.appendingPathComponent("c.jpg"), format: .standard, fileSize: 1,
                              modificationDate: Date(timeIntervalSince1970: 1_000))
        m.replaceFiles(m.allFiles + [fresh], showing: m.current)
        #expect(await T5.waitFor { m.items.map(\.name) == ["a.jpg", "c.jpg"] })
        #expect(m.current?.name == "a.jpg")
    }

    @Test("FL-117：一览自己保存旋转后不再符合方向条件，先留在原位，切走才消失")
    func rotateKeepsCurrentUntilLeave() async throws {
        let reader = NamedCaptureReader(["a.jpg": cfRecord(w: 30, h: 20), "b.jpg": cfRecord(w: 30, h: 20)])
        let (m, dir) = try await model(["a.jpg", "b.jpg"], reader)
        defer { try? FileManager.default.removeItem(at: dir) }
        m.toggleCaptureValue(.orientation(.landscape))
        #expect(m.items.count == 2 && m.current?.name == "a.jpg")
        // 模拟保存旋转：文件内容变了（修改时间不同），重读出来是竖的
        reader.set("a.jpg", cfRecord(w: 20, h: 30))
        let a = m.allFiles[0]
        let rotated = MediaItem(url: a.url, format: a.format, fileSize: 2, modificationDate: Date(timeIntervalSince1970: 2_000))
        m.holdAfterOwnRewrite(a.url)
        m.replaceFiles([rotated, m.allFiles[1]], showing: rotated)
        #expect(await T5.waitFor { m.captureRecords[a.url]?.displayHeight == 30 })
        #expect(m.items.map(\.name) == ["a.jpg", "b.jpg"] && m.current?.name == "a.jpg")
        m.next()
        #expect(m.current?.name == "b.jpg")
        #expect(m.items.map(\.name) == ["b.jpg"])
    }
}

// v0.7 B7：清除和恢复（FL-80、FL-85 至 FL-90、FL-126）
@Suite("清除筛选和恢复（B7）", .serialized)
@MainActor
struct FilterClearTests {
    private func model() async throws -> (BrowserModel, URL) {
        let dir = try CaptureFixtures.folder()
        let reader = NamedCaptureReader(["a.jpg": cfRecord(focal: 300), "b.jpg": cfRecord(focal: 50), "c.mov": cfRecord()])
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        m.captureScheduler = CaptureScheduler(reader: reader.reader)
        m.captureMemo = CaptureMemo()
        let items = ["a.jpg", "b.jpg", "c.mov"].map { name -> MediaItem in
            let url = dir.appendingPathComponent(name)
            return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: 1,
                             modificationDate: Date(timeIntervalSince1970: 1_000))
        }
        m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: 0))
        #expect(await T5.waitFor { m.captureComplete })
        return (m, dir)
    }

    @Test("FL-85 至 FL-88：清除出提示条、恢复换回清除前那一组（期间又选了也一样）、不进撤销记录")
    func clearAndRestore() async throws {
        let (m, dir) = try await model()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(!m.canClearFilter)
        m.toggleCaptureValue(.band(.superTele))
        m.toggleFormat(.jpeg)
        let before = m.chosenFilter
        let undo = m.undoHistory
        m.clearFilterWithToast()
        #expect(!m.chosenFilter.isActive && m.items.count == 3)
        #expect(m.toast?.action == .restoreFilter && m.undoHistory == undo)
        m.toggleCaptureValue(.band(.normal))                      // 提示条还在时又选了新的（FL-88）
        m.performToastAction(.restoreFilter)
        #expect(m.chosenFilter == before && m.items.map(\.name) == ["a.jpg"] && m.toast == nil)
    }

    @Test("FL-126：只有暂时不起作用的条件时也能清，切回原类型不再有筛选")
    func dormantOnly() async throws {
        let (m, dir) = try await model()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.toggleCaptureValue(.band(.superTele))
        m.setFilter(.videos)
        #expect(!m.browseFilter.isActive && !m.filterSummary.isActive && m.canClearFilter)
        m.clearFilterWithToast()
        m.setFilter(.all)
        #expect(!m.browseFilter.isActive && m.items.count == 3)
    }

    @Test("FL-89、FL-90：换文件夹后不能恢复，提示条收起")
    func folderChangeDropsRestore() async throws {
        let (m, dir) = try await model()
        defer { try? FileManager.default.removeItem(at: dir) }
        m.toggleFormat(.jpeg)
        m.clearFilterWithToast()
        m.resetBrowseFilter()
        #expect(m.clearedFilter == nil && m.toast == nil)
        m.restoreClearedFilter()
        #expect(!m.chosenFilter.isActive)
    }
}
