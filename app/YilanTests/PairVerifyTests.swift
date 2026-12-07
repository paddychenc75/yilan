import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 C4：同名文件的后台验明、拆开、补验、合上时换选中（技术方案第四部分 3.3、3.4、3.5；spec PR-06 至 PR-18、PR-31、PR-45）。
// 测试显式打开合成开关（默认是开，PR-36；但测试共用的 T5.suite() 把它们关着，技术方案第四部分 3.20）

private let cam = CaptureRecord(wallClock: 1_000.4, make: "SONY", model: "ILCE-7M4", displayWidth: 6000, displayHeight: 4000)

private func rec(time: Double? = 1_000.4, make: String? = "SONY", model: String? = "ILCE-7M4",
                 w: Int? = 6000, live: String? = nil) -> CaptureRecord {
    CaptureRecord(wallClock: time, make: make, model: model, displayWidth: w, displayHeight: w.map { $0 * 2 / 3 }, livePhotoID: live)
}

private func pairItem(_ dir: URL, _ name: String, size: Int64 = 100) -> MediaItem {
    let url = dir.appendingPathComponent(name)
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: size,
                     modificationDate: Date(timeIntervalSince1970: 1_000))
}

@MainActor
/// hintSeen：第一次遇到的提示（C14）当作已经出过，免得它占着提示条；PairHintTests 传 false
func pairSettings(raw: Bool = true, live: Bool = true, companions: Bool = true, hintSeen: Bool = true) -> AppSettings {
    let s = T5.settings()
    s.pairRawJPEG = raw
    s.pairLivePhoto = live
    s.moveCompanions = companions
    s.didShowPairHintRaw = hintSeen
    s.didShowPairHintLive = hintSeen
    return s
}

@Suite("验明一对：纯函数（C4）")
struct PairVerifierTests {
    private let jpg = pairItem(URL(fileURLWithPath: "/tmp/p"), "A.JPG")
    private let raw = pairItem(URL(fileURLWithPath: "/tmp/p"), "A.ARW")

    @Test("PR-06：时间比到秒、厂商型号规整后比；都相同算一对，任何一项不同不合")
    func compareBoth() {
        #expect(PairVerifier.verdict(shown: cam, other: rec(time: 1_000.9), kind: .rawPlusJPEG))       // 亚秒不同、同一秒
        #expect(PairVerifier.verdict(shown: cam, other: rec(make: " sony\0\0", model: "ilce-7m4  "), kind: .rawPlusJPEG))
        #expect(!PairVerifier.verdict(shown: cam, other: rec(time: 1_001.0), kind: .rawPlusJPEG))
        #expect(!PairVerifier.verdict(shown: cam, other: rec(model: "ILCE-7RM5"), kind: .rawPlusJPEG))
        #expect(!PairVerifier.verdict(shown: cam, other: rec(make: "Canon"), kind: .rawPlusJPEG))
    }

    @Test("PR-07、PR-08：RAW 一边读不出的那一项不比；JPEG 一边读不出不合；RAW 两项都读不出仍按一对")
    func relaxedRAW() {
        #expect(PairVerifier.verdict(shown: cam, other: rec(time: nil), kind: .rawPlusJPEG))
        #expect(PairVerifier.verdict(shown: cam, other: rec(make: nil), kind: .rawPlusJPEG))
        #expect(PairVerifier.verdict(shown: cam, other: rec(time: nil, make: nil, model: nil), kind: .rawPlusJPEG))
        #expect(!PairVerifier.verdict(shown: rec(time: nil), other: cam, kind: .rawPlusJPEG))
        #expect(!PairVerifier.verdict(shown: rec(model: nil), other: cam, kind: .rawPlusJPEG))
        #expect(!PairVerifier.verdict(shown: rec(make: "  "), other: cam, kind: .rawPlusJPEG))
        // .strict 只留给对照：RAW 读不出也不合
        #expect(!PairVerifier.verdict(shown: cam, other: rec(time: nil), kind: .rawPlusJPEG, leniency: .strict))
        #expect(PairVerifier.leniency == .relaxedRAW)
    }

    @Test("PR-08、PR-285：RAW 打不开（空记录、0 字节）不合")
    func rawUnreadable() {
        #expect(!PairVerifier.verdict(shown: cam, other: CaptureRecord(), kind: .rawPlusJPEG))
        let group = ItemGroup(kind: .rawPlusJPEG, shown: jpg, other: pairItem(URL(fileURLWithPath: "/tmp/p"), "A.ARW", size: 0), state: .candidate)
        #expect(!PairVerifier.verdict(group, shown: cam, other: cam))
        #expect(PairVerifier.verdict(ItemGroup(kind: .rawPlusJPEG, shown: jpg, other: raw, state: .candidate), shown: cam, other: cam))
    }

    @Test("PR-10：实况照片只看两边的实况标记，都有且相同才算；不看时间和相机")
    func livePhoto() {
        #expect(PairVerifier.verdict(shown: rec(live: "X"), other: rec(time: 5, make: nil, live: "X"), kind: .livePhoto))
        #expect(!PairVerifier.verdict(shown: rec(live: "X"), other: rec(live: "Y"), kind: .livePhoto))
        #expect(!PairVerifier.verdict(shown: rec(live: nil), other: rec(live: "X"), kind: .livePhoto))
        #expect(!PairVerifier.verdict(shown: rec(live: "X"), other: rec(live: nil), kind: .livePhoto))
    }

    @Test("PR-17：拆合重排后锚点离顶端的距离不变，夹在内容范围内")
    func anchoredOffset() {
        // 锚点从 300 挪到 500（前面多出一行）：滚动位置跟着加 200
        #expect(GridMetrics.anchoredOffset(anchorBefore: 300, anchorAfter: 500, current: 250, viewportHeight: 600, contentHeight: 3000) == 450)
        #expect(GridMetrics.anchoredOffset(anchorBefore: 300, anchorAfter: 300, current: 250, viewportHeight: 600, contentHeight: 3000) == 250)
        #expect(GridMetrics.anchoredOffset(anchorBefore: 300, anchorAfter: 100, current: 50, viewportHeight: 600, contentHeight: 3000) == 0)
        #expect(GridMetrics.anchoredOffset(anchorBefore: 0, anchorAfter: 900, current: 2300, viewportHeight: 600, contentHeight: 3000) == 2400)
    }
}

@Suite("后台验明、拆开、补验（C4）", .serialized)
@MainActor
struct PairBackgroundTests {
    private func model(_ names: [String], _ reader: NamedCaptureReader, settings: AppSettings = pairSettings(),
                       initial: Int? = 0, wait: Bool = true) async throws -> (BrowserModel, URL) {
        let dir = try CaptureFixtures.folder()
        let m = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
        m.captureScheduler = CaptureScheduler(reader: reader.reader)
        m.captureMemo = CaptureMemo()
        let items = names.map { pairItem(dir, $0) }
        m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: initial))
        if wait { #expect(await T5.waitFor { m.captureComplete }) }
        return (m, dir)
    }

    @Test("PR-14、PR-15：打开就合成一项；验明后仍是一项、只改 state")
    func verifiedStays() async throws {
        let reader = NamedCaptureReader(["A.JPG": cam, "A.ARW": rec(time: nil), "B.HEIC": rec(live: "L"), "B.MOV": rec(live: "L")])
        let (m, dir) = try await model(["A.ARW", "A.JPG", "B.HEIC", "B.MOV"], reader)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(m.items.map(\.name) == ["A.JPG", "B.HEIC"])
        #expect(m.grouping.groups.allSatisfy { $0.state == .verified })
        #expect(m.pairVerified.count == 2 && m.pairRejected.isEmpty)
    }

    @Test("PR-16、PR-18：验不过拆回两项；当前项不变、计数只增不减；不出提示条")
    func rejectedSplits() async throws {
        let reader = NamedCaptureReader(["A.JPG": cam, "A.ARW": rec(model: "ILCE-1"), "B.JPG": cam, "B.NEF": cam,
                                         "C.HEIC": rec(live: "X"), "C.MOV": rec(live: "Y")])
        let (m, dir) = try await model(["A.ARW", "A.JPG", "B.JPG", "B.NEF", "C.HEIC", "C.MOV"], reader, wait: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(m.items.count == 3)
        let first = try #require(m.current)
        #expect(first.name == "A.JPG")
        var counts = [m.items.count]
        #expect(await T5.waitFor {
            counts.append(m.items.count)
            return m.captureComplete
        })
        counts.append(m.items.count)
        #expect(zip(counts, counts.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG", "B.JPG", "C.HEIC", "C.MOV"])
        #expect(m.current == first)
        #expect(m.toast == nil)
        #expect(m.pairRejected.count == 2 && m.pairVerified.count == 1)
    }

    @Test("补验：关掉再打开开关，早就验不过的那一对不会先合上；记录早就有、没人再叫 pairsDidLoad 的也当场判")
    func recheckOnRebuild() async throws {
        let reader = NamedCaptureReader(["A.JPG": cam, "A.ARW": rec(model: "X"), "B.JPG": cam, "B.ARW": cam])
        let settings = pairSettings(raw: false)
        let (m, dir) = try await model(["A.ARW", "A.JPG", "B.ARW", "B.JPG"], reader, settings: settings)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(m.items.count == 4 && m.grouping.isEmpty)
        settings.pairRawJPEG = true
        m.rebuildList()
        #expect(m.items.map(\.name) == ["A.ARW", "A.JPG", "B.JPG"])
        #expect(m.grouping.groups.map(\.state) == [.verified])
    }

    @Test("文件变了（同步）：新内容按新记录重新验；第三个同名文件没了，剩下两个当场判")
    func recheckOnReplace() async throws {
        let reader = NamedCaptureReader(["A.JPG": cam, "A.ARW": cam, "A.HEIC": cam])
        let (m, dir) = try await model(["A.ARW", "A.HEIC", "A.JPG"], reader)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(m.items.count == 3)                         // 三个同名：各自一项（PR-04）
        m.replaceFiles(m.allFiles.filter { $0.name != "A.HEIC" }, showing: m.current)
        #expect(m.items.map(\.name) == ["A.JPG"])
        #expect(m.grouping.groups.first?.state == .verified)
        // RAW 被换成另一台相机拍的（内容变了、记录要重读）：读回来以后拆开
        reader.set("A.ARW", rec(model: "Other"))
        let changed = pairItem(dir, "A.ARW", size: 222)
        m.replaceFiles(m.allFiles.map { $0.name == "A.ARW" ? changed : $0 }, showing: m.current)
        #expect(await T5.waitFor { m.items.count == 2 })
        #expect(m.current?.name == "A.JPG")
    }

    @Test("PR-31、PR-45：合上时停在 RAW 上换成 JPEG；图标视图的选中、焦点换成显示文件，两个都选中的并成一个")
    func mergeCarriesSelection() async throws {
        let reader = NamedCaptureReader(["A.JPG": cam, "A.ARW": cam, "B.JPG": cam])
        let settings = pairSettings(raw: false)
        let (m, dir) = try await model(["A.ARW", "A.JPG", "B.JPG"], reader, settings: settings)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(m.current?.name == "A.ARW")
        settings.pairRawJPEG = true
        m.rebuildList()
        #expect(m.current?.name == "A.JPG" && m.items.count == 2)

        settings.pairRawJPEG = false
        m.rebuildList()
        m.setViewMode(.grid)
        let raw = try #require(m.items.first { $0.name == "A.ARW" })
        let jpg = try #require(m.items.first { $0.name == "A.JPG" })
        m.grid = GridSelectionState(selection: [raw.url, jpg.url], focus: raw.url, anchor: raw.url, lastClicked: raw.url)
        settings.pairRawJPEG = true
        m.rebuildList()
        #expect(m.grid.selection == [jpg.url] && m.grid.focus == jpg.url && m.grid.anchor == jpg.url)
    }

    @Test("PR-17：后台拆开时置一次性的锚点标记，对上的是拆开后的那一版列表")
    func splitMarksGridAnchor() async throws {
        let reader = NamedCaptureReader(["A.JPG": cam, "A.ARW": rec(model: "X")])
        let (m, dir) = try await model(["A.ARW", "A.JPG"], reader)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(m.items.count == 2)
        #expect(m.gridKeepAnchor == m.itemsVersion)
        m.rebuildList()
        #expect(m.gridKeepAnchor == nil)
    }
}
