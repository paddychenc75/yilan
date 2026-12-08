import Foundation
import Testing
@testable import Yilan

// v0.7 C14：第一次遇到合成一项的提示（spec PR-263 至 PR-272，技术方案第四部分 3.19）

private let cam = CaptureRecord(wallClock: 1_000, make: "SONY", model: "ILCE-7M4", displayWidth: 60, displayHeight: 40)
private let live = CaptureRecord(livePhotoID: "L")

/// 临时文件夹里放这些空文件，按名字给拍摄信息
@MainActor
private func hintModel(_ names: [String], records: [String: CaptureRecord] = [:], settings: AppSettings = pairSettings(hintSeen: false),
                       wait: Bool = true) async throws -> (BrowserModel, URL) {
    let folder = try CaptureFixtures.folder()
    for name in names { try Data(repeating: 1, count: 10).write(to: folder.appendingPathComponent(name)) }
    let table = namedRecords(names, records)
    let m = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
    m.captureScheduler = CaptureScheduler(reader: NamedCaptureReader(table).reader)
    m.captureMemo = CaptureMemo()
    let items = try FolderScanner.scan(folder: folder)
    m.apply(FolderScanner.Result(folder: folder, items: items, initialIndex: items.isEmpty ? nil : 0))
    if wait { #expect(await T5.waitFor { m.captureComplete }) }
    return (m, folder)
}

/// 按名字给的拍摄信息：照片 + 视频是同一个实况标记，其余是同一台相机同一秒
private func namedRecords(_ names: [String], _ overrides: [String: CaptureRecord] = [:]) -> [String: CaptureRecord] {
    var table: [String: CaptureRecord] = [:]
    for name in names {
        table[name] = overrides[name] ?? (["mov", "heic"].contains((name as NSString).pathExtension.lowercased()) ? live : cam)
    }
    return table
}

/// 同一个模型换到另一个文件夹
@MainActor
private func reopen(_ m: BrowserModel, _ names: [String]) async throws -> URL {
    let folder = try CaptureFixtures.folder()
    for name in names { try Data(repeating: 1, count: 10).write(to: folder.appendingPathComponent(name)) }
    m.captureScheduler = CaptureScheduler(reader: NamedCaptureReader(namedRecords(names)).reader)
    m.apply(FolderScanner.Result(folder: folder, items: try FolderScanner.scan(folder: folder), initialIndex: 0))
    #expect(await T5.waitFor { m.captureComplete })
    return folder
}

// v0.7 CW-31 文案统一，负责人 2026-12-08 同意
private let rawText = String(localized: "同名的 RAW 和 JPEG 已合成一项，删除、移动时两个文件一起走。")
// v0.7 CW-11、CW-31 文案统一，负责人 2026-12-08 同意
private let liveText = String(localized: "实况照片的照片和视频已合成一项，点“实况”标记可以播放。")

@Suite("同名文件：第一次遇到的提示（C14）", .serialized)
@MainActor
struct PairHintTests {
    @Test("PR-263、PR-267、PR-268：验明一对后出 RAW + JPEG 的提示，8 秒、带「设置…」打开同名文件设置、移开重新计时；记下不再出")
    func rawOnce() async throws {
        let (d, _) = T5.suite()
        let settings = AppSettings(defaults: d)
        settings.pairRawJPEG = true
        settings.pairLivePhoto = true
        let (m, folder) = try await hintModel(["A.ARW", "A.JPG"], settings: settings)
        defer { try? FileManager.default.removeItem(at: folder) }
        let toast = try #require(m.toast)
        #expect(toast.text == rawText && toast.symbol == "doc")
        #expect(toast.action == .openPairSettings && toast.detail == String(localized: "设置…"))
        #expect(BrowserModel.pairHintDuration == 8)
        #expect(m.settings.didShowPairHintRaw && !m.settings.didShowPairHintLive)
        // 换一个也有 RAW + JPEG 的文件夹：不再出（PR-265）
        m.hideToast()
        let other = try await reopen(m, ["B.ARW", "B.JPG"])
        defer { try? FileManager.default.removeItem(at: other) }
        #expect(m.toast == nil)
        // 退出重开（新模型、同一份设置）也不出
        let again = AppSettings(defaults: d)
        #expect(again.didShowPairHintRaw)
    }

    @Test("PR-264：实况照片的提示，图标是实况图标；两种各提示一次")
    func liveOnce() async throws {
        let (m, folder) = try await hintModel(["B.HEIC", "B.MOV"])
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(m.toast?.text == liveText && m.toast?.symbol == "livephoto")
        #expect(m.settings.didShowPairHintLive && !m.settings.didShowPairHintRaw)
        m.hideToast()
        let other = try await reopen(m, ["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: other) }
        #expect(m.toast?.text == rawText)
    }

    @Test("PR-266：一个文件夹两种都有：这次只出 RAW + JPEG 的（实况的照片先验明也等着），实况的留到下一次打开有实况照片的文件夹")
    func rawFirst() async throws {
        // 实况先验明时也不先出实况的：还有没验完的 RAW + JPEG 就等着
        let (m, folder) = try await hintModel(["A.ARW", "A.JPG", "B.HEIC", "B.MOV"], wait: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await T5.waitFor { m.captureComplete })
        #expect(m.toast?.text == rawText)
        #expect(m.settings.didShowPairHintRaw && !m.settings.didShowPairHintLive)
        m.hideToast()
        let other = try await reopen(m, ["C.HEIC", "C.MOV"])
        defer { try? FileManager.default.removeItem(at: other) }
        #expect(m.toast?.text == liveText && m.settings.didShowPairHintLive)
    }

    @Test("PR-263、PR-266：RAW + JPEG 都验不过（拆开）时，同一个文件夹里的实况照片照常提示；只看名字没验明的不出")
    func rejectedRawLetsLiveShow() async throws {
        let (m, folder) = try await hintModel(["A.ARW", "A.JPG", "B.HEIC", "B.MOV"],
                                              records: ["A.ARW": CaptureRecord(wallClock: 5_000, make: "SONY", model: "ILCE-7M4",
                                                                               displayWidth: 60, displayHeight: 40)])
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(m.toast?.text == liveText)
        #expect(!m.settings.didShowPairHintRaw && m.settings.didShowPairHintLive)

        // 碰巧同名、实况标记不同：不提示也不记
        let (n, f2) = try await hintModel(["C.HEIC", "C.MOV"], records: ["C.MOV": CaptureRecord(livePhotoID: "other")])
        defer { try? FileManager.default.removeItem(at: f2) }
        #expect(n.toast == nil && !n.settings.didShowPairHintLive)
    }

    @Test("PR-270：对应的开关关着：不出也不记；打开后在下一个文件夹照常出")
    func switchOff() async throws {
        let (m, folder) = try await hintModel(["A.ARW", "A.JPG"], settings: pairSettings(raw: false, hintSeen: false))
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(m.toast == nil && !m.settings.didShowPairHintRaw)
        m.settings.pairRawJPEG = true
        let other = try await reopen(m, ["B.ARW", "B.JPG"])
        defer { try? FileManager.default.removeItem(at: other) }
        #expect(m.toast?.text == rawText)
    }

    @Test("PR-271：幻灯片进行中不出、不记；退出后再调 showPairHintIfDue 补出（仍在这个文件夹里）")
    func slideshowDefers() async throws {
        let (m, folder) = try await hintModel(["A.ARW", "A.JPG"], wait: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        m.slideshow = SlideshowSession()
        #expect(await T5.waitFor { m.captureComplete })
        #expect(m.toast == nil && !m.settings.didShowPairHintRaw)
        m.slideshow = nil
        m.showPairHintIfDue()
        #expect(m.toast?.text == rawText && m.settings.didShowPairHintRaw)
    }

    @Test("PR-271（接 B9）：真的开始幻灯片时不出；按 Esc 退出马上补出；放完退出时等「幻灯片放完了」显示完再补")
    func slideshowStopShowsHint() async throws {
        let (m, folder) = try await hintModel(["A.ARW", "A.JPG", "B.ARW", "B.JPG"], wait: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.toggleSlideshow()
        #expect(m.slideshow != nil)
        #expect(await T5.waitFor { m.captureComplete })
        #expect(m.toast == nil && !m.settings.didShowPairHintRaw)
        m.stopSlideshow()
        #expect(m.toast?.text == rawText && m.settings.didShowPairHintRaw)

        // 放完退出：先是「幻灯片放完了」，2 秒后补出（换个文件夹、当它还没出过）
        let other = try await reopen(m, ["C.ARW", "C.JPG"])
        defer { try? FileManager.default.removeItem(at: other) }
        #expect(!m.pairHintShownInFolder)
        m.settings.didShowPairHintRaw = false
        m.hideToast()
        m.toggleSlideshow()
        #expect(m.slideshow != nil)
        #expect(await T5.waitFor { m.slideshow?.phase == .timing || m.slideshow?.phase == .failed })
        m.slideshowRuntime.clock.manual = 60
        m.slideshowTick()
        #expect(m.slideshow == nil)
        #expect(m.toast?.text == String(localized: "幻灯片放完了"))
        #expect(await T5.waitFor { m.toast?.text == rawText })
    }

    @Test("PR-269：显示的那一刻就记下，被别的提示条顶掉也不补；PR-278：空文件夹不出")
    func replacedNotRepeated() async throws {
        let (m, folder) = try await hintModel(["A.ARW", "A.JPG"])
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(m.toast?.text == rawText)
        m.showToast(symbol: "star", text: "别的提示")
        m.showPairHintIfDue()
        #expect(m.toast?.text == "别的提示")
        let (e, f2) = try await hintModel([])
        defer { try? FileManager.default.removeItem(at: f2) }
        #expect(e.toast == nil && e.duePairHint() == nil)
    }
}
