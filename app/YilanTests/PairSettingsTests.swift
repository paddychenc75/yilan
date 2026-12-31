import Foundation
import Testing
@testable import Yilan

// v0.7 C6：同名文件的三个开关、格式分区的两个胶囊、筛选按两种格式算、扫描附带文件名、同步时只少了一个文件
// （spec PR-28 至 PR-31、PR-35 至 PR-45、PR-59、PR-91、PR-92、PR-98 至 PR-108）

private let good = CaptureRecord(wallClock: 1_000, make: "SONY", model: "ILCE-7M4", displayWidth: 60, displayHeight: 40)
private let liveRecord = CaptureRecord(livePhotoID: "L")

@MainActor
private func pairModel(_ names: [String], settings: AppSettings = pairSettings(), initial: Int? = 0,
                       records: [String: CaptureRecord]? = nil) async throws -> (BrowserModel, URL) {
    let folder = try CaptureFixtures.folder()
    for name in names { try Data(repeating: 1, count: 10).write(to: folder.appendingPathComponent(name)) }
    var table: [String: CaptureRecord] = [:]
    for name in names { table[name] = ["mov", "heic"].contains((name as NSString).pathExtension.lowercased()) ? liveRecord : good }
    let reader = NamedCaptureReader(records ?? table)
    let m = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
    m.captureScheduler = CaptureScheduler(reader: reader.reader)
    m.captureMemo = CaptureMemo()
    let items = try FolderScanner.scan(folder: folder)
    m.apply(FolderScanner.Result(folder: folder, items: items, initialIndex: initial))
    #expect(await T5.waitFor { m.captureComplete })
    return (m, folder)
}

@Suite("同名文件：开关（C6）", .serialized)
@MainActor
struct PairSettingsTests {
    @Test("PR-36：新用户三个开关默认都开；改了会存下来")
    func defaults() {
        let (d, _) = T5.emptySuite()
        let s = AppSettings(defaults: d)
        #expect(AppSettings.pairingDefaultOn == true)
        #expect(s.pairRawJPEG && s.pairLivePhoto && s.moveCompanions)
        #expect(s.pairing == PairingSettings(rawPlusJPEG: true, livePhoto: true, companions: true))
        s.pairLivePhoto = false
        let again = AppSettings(defaults: d)
        #expect(again.pairRawJPEG && !again.pairLivePhoto && again.moveCompanions)
        #expect(again.pairing == PairingSettings(rawPlusJPEG: true, livePhoto: false, companions: true))
    }

    @Test("PR-36：偏好里已经存过关的（v0.7 开发版用过、或之前关掉过），升级后仍是关；register(defaults:) 不覆盖已存的值")
    func storedOffSurvivesUpgrade() {
        let (d, name) = T5.emptySuite()
        d.set(false, forKey: AppSettings.Key.pairRawJPEG)
        d.set(false, forKey: AppSettings.Key.moveCompanions)
        let s = AppSettings(defaults: d)
        // 存过关的仍是关；没存过的那个按默认值开
        #expect(!s.pairRawJPEG && s.pairLivePhoto && !s.moveCompanions)
        #expect(s.pairing == PairingSettings(rawPlusJPEG: false, livePhoto: true, companions: false))
        // 再建一份（下次启动）也一样，建设置时不把默认值写回偏好
        #expect(AppSettings(defaults: d).pairing == s.pairing)
        // 只看这份存储自己存了什么（object(forKey:) 会读到 register 的默认值）
        #expect(d.persistentDomain(forName: name)?[AppSettings.Key.pairLivePhoto] == nil)
    }

    @Test("PR-37 至 PR-41、PR-45：开关互相独立、立即生效；关掉时当前项停在显示的文件上，重新打开时停在合成的一项上")
    func toggles() async throws {
        let (m, folder) = try await pairModel(["A.ARW", "A.JPG", "B.HEIC", "B.MOV"], initial: 1)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(m.items.map(\.name) == ["A.JPG", "B.HEIC"] && m.current?.name == "A.JPG")
        m.settings.pairRawJPEG = false
        m.pairingSettingsChanged()
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG", "B.HEIC"] && m.current?.name == "A.JPG")
        #expect(m.displayPairBadges.values.contains(.live) && !m.displayPairBadges.values.contains(.rawPlus(heif: false)))
        m.settings.pairLivePhoto = false
        m.pairingSettingsChanged()
        #expect(m.items.count == 4 && m.counts[.videos] == 1 && m.displayPairBadges.isEmpty)
        m.select(0)   // 停在 RAW 上
        #expect(m.current?.name == "A.ARW")
        m.settings.pairRawJPEG = true
        m.settings.pairLivePhoto = true
        m.pairingSettingsChanged()
        #expect(m.items.map(\.name) == ["A.JPG", "B.HEIC"] && m.current?.name == "A.JPG")
        #expect(m.counts[.videos] == 0 && m.counts[.images] == 2)
    }

    @Test("PR-43：关掉开关时对应的胶囊条件一起取消，别的条件不动，不出提示条")
    func offClearsChip() async throws {
        let (m, folder) = try await pairModel(["A.ARW", "A.JPG", "B.HEIC", "B.MOV", "C.png"])
        defer { try? FileManager.default.removeItem(at: folder) }
        m.togglePairKind(.rawPlusJPEG)
        m.toggleFormat(.png)
        m.togglePairKind(.livePhoto)
        #expect(m.chosenFilter.format.pairKinds == [.rawPlusJPEG, .livePhoto])
        m.settings.pairRawJPEG = false
        m.pairingSettingsChanged()
        #expect(m.chosenFilter.format.pairKinds == [.livePhoto] && m.chosenFilter.format.selected == [.png])
        #expect(m.toast == nil)
        #expect(m.pairChipKinds == [.livePhoto])
    }
}

@Suite("同名文件：格式筛选和两个胶囊（C6）", .serialized)
@MainActor
struct PairFilterTests {
    @Test("pairFacts：没有分组是自己的格式；RAW + JPEG 两种（显示的在前）；实况只算照片")
    func pairFacts() async throws {
        let (m, folder) = try await pairModel(["A.ARW", "A.JPG", "B.HEIC", "B.MOV", "C.png"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = try #require(m.items.first { $0.name == "A.JPG" })
        let b = try #require(m.items.first { $0.name == "B.HEIC" })
        let c = try #require(m.items.first { $0.name == "C.png" })
        #expect(m.pairFacts(for: a).formats == [.jpeg, .raw] && m.pairFacts(for: a).pair == .rawPlusJPEG)
        #expect(m.pairFacts(for: b).formats == [.heic] && m.pairFacts(for: b).pair == .livePhoto)
        #expect(m.pairFacts(for: c).formats == [.png] && m.pairFacts(for: c).pair == nil)
    }

    @Test("PR-91、PR-92：选 RAW、选 JPEG 都能筛出 RAW + JPEG，两个胶囊各算一次；选 MOV 不带出实况照片、也不算进 MOV")
    func formats() async throws {
        let (m, folder) = try await pairModel(["A.ARW", "A.JPG", "B.HEIC", "B.MOV", "C.png", "D.mov"])
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(m.items.map(\.name) == ["A.JPG", "B.HEIC", "C.png", "D.mov"])
        let facets = m.filterFacets
        #expect(facets.formatCounts[.raw] == 1 && facets.formatCounts[.jpeg] == 1)
        #expect(facets.formatCounts[.mov] == 1 && facets.formatCounts[.heic] == 1)
        m.toggleFormat(.raw)
        #expect(m.items.map(\.name) == ["A.JPG"])
        m.toggleFormat(.raw)
        m.toggleFormat(.mov)
        #expect(m.items.map(\.name) == ["D.mov"])
    }

    @Test("PR-98 至 PR-102、PR-108：两个胶囊、数量、「实况」在前；选了只剩那一种；和别的格式是「任何一个」；摘要")
    func chips() async throws {
        let (m, folder) = try await pairModel(["A.ARW", "A.JPG", "B.HEIC", "B.MOV", "C.png", "E.ARW", "E.JPG"])
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(m.pairChipKinds == [.livePhoto, .rawPlusJPEG])
        #expect(m.filterFacets.pairCounts == [.rawPlusJPEG: 2, .livePhoto: 1])
        m.togglePairKind(.livePhoto)
        #expect(m.items.map(\.name) == ["B.HEIC"])
        #expect(m.filterSummary.parts == [T5.ui("实况", "Live")])
        m.toggleFormat(.png)
        #expect(m.items.map(\.name) == ["B.HEIC", "C.png"])
        m.togglePairKind(.rawPlusJPEG)
        #expect(m.filterSummary.lines.first?.values == ["PNG", T5.ui("实况、RAW + JPEG", "Live, RAW + JPEG")])
    }

    @Test("PR-104 至 PR-106：「视频」下不出；关掉开关不出；正在生效的保留到取消（数量为 0 也在）")
    func chipVisibility() async throws {
        let (m, folder) = try await pairModel(["A.ARW", "A.JPG", "B.HEIC", "B.MOV", "D.mov"])
        defer { try? FileManager.default.removeItem(at: folder) }
        m.setFilter(.videos)
        #expect(m.pairChipKinds.isEmpty)
        m.setFilter(.all)
        m.togglePairKind(.rawPlusJPEG)
        #expect(m.items.map(\.name) == ["A.JPG"])
        // RAW + JPEG 那一项从文件夹里没了：胶囊还在、仍是选中的样子
        m.replaceFiles(m.allFiles.filter { !$0.name.hasPrefix("A.") }, showing: nil)
        #expect(m.pairChipKinds.contains(.rawPlusJPEG) && m.items.isEmpty)
        #expect(m.filterFacets.pairCounts[.rawPlusJPEG] == nil)
        m.settings.pairLivePhoto = false
        m.pairingSettingsChanged()
        #expect(!m.pairChipKinds.contains(.livePhoto))
    }
}

@Suite("同名文件：扫描和同步（C6）", .serialized)
@MainActor
struct PairSyncTests {
    @Test("扫描顺带记下相机附带文件名（.LRF / .LRV / .THM），打开文件夹时交给分组")
    func companions() throws {
        let folder = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["DJI_0001.MP4", "DJI_0001.LRF", "GX010001.MP4", "GL010001.LRV", "GX010001.THM", "notes.txt", "a.jpg"] {
            try Data([1]).write(to: folder.appendingPathComponent(name))
        }
        let found = try FolderScanner.scanWithCompanions(folder: folder)
        #expect(found.companions == ["DJI_0001.LRF", "GL010001.LRV", "GX010001.THM"])
        #expect(found.items.map(\.name) == (try FolderScanner.scan(folder: folder)).map(\.name))
        let opened = try FolderScanner.open(folder)
        #expect(opened.companions == found.companions)
        let m = BrowserModel(settings: pairSettings(), recents: RecentFolders(defaults: T5.suite().defaults))
        m.apply(opened)
        #expect(m.companionNames == found.companions)
        let video = try #require(m.allFiles.first { $0.name == "DJI_0001.MP4" })
        #expect(m.grouping.companions(ofVideo: video.url).map(\.lastPathComponent) == ["DJI_0001.LRF"])
    }

    @Test("PR-28：一对里显示的那个被外部删掉：剩下的 RAW 恢复成单独一项，停在它上面，不出「已删除」提示")
    func shownGone() async throws {
        let (m, folder) = try await pairModel(["A.ARW", "A.JPG", "B.JPG"])
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(m.current?.name == "A.JPG")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("A.JPG"))
        m.applySync(try FolderScanner.scan(folder: folder))
        #expect(m.current?.name == "A.ARW" && m.items.map(\.name) == ["A.ARW", "B.JPG"])
        #expect(m.toast == nil && m.displayPairBadges.isEmpty)
    }

    @Test("PR-29、PR-30：第三个同名文件出现就拆开，停在原来显示的文件上；它又没了就重新合上")
    func thirdFile() async throws {
        let (m, folder) = try await pairModel(["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data([2]).write(to: folder.appendingPathComponent("A.HEIC"))
        m.applySync(try FolderScanner.scan(folder: folder))
        #expect(m.items.count == 3 && m.current?.name == "A.JPG")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("A.HEIC"))
        m.applySync(try FolderScanner.scan(folder: folder))
        #expect(m.items.map(\.name) == ["A.JPG"] && m.current?.name == "A.JPG")
    }

    @Test("PR-31：给单独的 RAW 拷进来同名 JPEG：合成一项，停在合成的这一项上")
    func partnerArrives() async throws {
        let (m, folder) = try await pairModel(["A.ARW", "B.JPG"], records: ["A.ARW": good, "B.JPG": good, "A.JPG": good])
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(m.current?.name == "A.ARW")
        try Data(repeating: 1, count: 10).write(to: folder.appendingPathComponent("A.JPG"))
        m.applySync(try FolderScanner.scan(folder: folder))
        #expect(m.items.map(\.name) == ["A.JPG", "B.JPG"] && m.current?.name == "A.JPG")
        #expect(m.toast?.text == T5.ui("新增 1 个文件", "1 new file"))   // 0.6 的同步提示照常
    }
}
