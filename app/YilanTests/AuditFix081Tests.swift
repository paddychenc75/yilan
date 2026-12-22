import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8.1 修复 BF1 至 BF23（PRD 4.5）。能直接看行为的看行为；只在界面接线里的（BF5、BF18、BF19）核对源码那一行。

@Suite("0.8.1 修复：看图、文件操作、前往", .serialized)
@MainActor
struct AuditFixModelTests {
    private let release = ReleaseInfo(version: "9.9.9", tag: "v9.9.9", notes: "", pageURL: URL(string: "https://example.com")!, published: nil)

    private func model(_ names: [String] = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"]) throws -> (BrowserModel, URL) {
        let dir = try MetaFixtures.copy(names)
        return (try T5.model(dir), dir)
    }

    private func tempFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("yilan-bf-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("BF1：更新说明开着时，带 ⌘ 的键也不动后面的文件；⌘Q 等照常放行；菜单里删除、标签是灰的")
    func updateSheetBlocksCommands() throws {
        let (m, dir) = try model()
        defer { try? FileManager.default.removeItem(at: dir) }
        let before = UpdateChecker.shared.sheetRelease
        defer { UpdateChecker.shared.sheetRelease = before }
        UpdateChecker.shared.sheetRelease = release
        #expect(m.handleKey(try T5.key(51, "\u{7F}", .command)))
        #expect(m.handleKey(try T5.key(18, "1", .control)))
        #expect(m.handleKey(try T5.key(124)))
        #expect(m.currentIndex == 0 && m.items.count == 4)
        #expect(!m.handleKey(try T5.key(12, "q", .command)))
        #expect(!m.handleKey(try T5.key(13, "w", .command)))
        #expect(!m.canDelete && !m.canTransfer && !m.canEditTags)
    }

    @Test("RE1：画廊视图里按 E、⇧E 没有反应也不响提示音；录给“显示信息”以后就是它的键")
    func eKey() throws {
        let (m, dir) = try model()
        defer { try? FileManager.default.removeItem(at: dir) }
        let abc = try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
        m.keymapStore = KeymapStore(keymap: .standard, layout: abc)
        let before = m.infoVisible
        #expect(m.handleKey(try T5.key(14, "e")))
        #expect(m.handleKey(try T5.key(14, "E", .shift)))
        #expect(m.infoVisible == before && m.currentIndex == 0 && m.rotation == 0)
        m.keymapStore = KeymapStore(keymap: Keymap.standard.assigning(.char("e", 14), to: .info, layout: abc), layout: abc)
        #expect(m.handleKey(try T5.key(14, "e")))
        #expect(m.infoVisible != before)
    }

    @Test("BF2：撤销一开始就拿掉记录：做的期间新记下的那一条不会被误删")
    func undoPopsFirst() async throws {
        let (m, dir) = try model()
        let dest = try tempFolder()
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dest)
        }
        await m.performTransfer(.move, [m.items[0]], to: dest, origin: .drag)
        let entry = try #require(m.undoHistory.last)
        guard case .moveBatch(let placed, let info) = entry else { Issue.record("没有撤销记录"); return }
        let undo = Task { await m.undoMoveBatch(placed, info: info) }
        for _ in 0..<10_000 where !m.trashBusy { await Task.yield() }
        #expect(m.trashBusy)
        let newer = UndoHistory.Entry.moveBatch([], .init())
        m.undoHistory.push(newer)   // 撤销做到一半时又记下一条
        await undo.value
        #expect(m.undoHistory.entries == [newer])
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("aurora.jpg").path))
    }

    @Test("BF3：读文件夹的期间弹出了删除确认框：不换文件夹，框留在原来的文件夹上")
    func openWaitsForDialogs() async throws {
        let (m, dir) = try model()
        let other = try MetaFixtures.copy(["IMG_2052.jpg"])
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: other)
        }
        let folder = m.folderURL
        m.open(other, asFolder: true)
        m.pendingDelete = m.current
        await m.scanTask?.value
        #expect(m.folderURL == folder && m.items.count == 4)
        m.pendingDelete = nil
        m.open(other, asFolder: true)
        await m.scanTask?.value
        #expect(m.items.map(\.name) == ["IMG_2052.jpg"])
    }

    @Test("BF4：这个文件的星级还在写时，移动、删除先等它写完；打星自己不等")
    func plansWaitForRatings() async throws {
        let (m, dir) = try model()
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = m.items[0]
        m.inFlightRatingWrites[item.url] = 1
        var done = false
        let plan = Task { _ = await m.planUnits(for: [item], action: .trash); done = true }
        try await Task.sleep(for: .milliseconds(150))
        #expect(!done)
        m.inFlightRatingWrites[item.url] = 0
        await plan.value
        #expect(done)
    }

    @Test("BF9：图标视图里“播放 / 暂停”的键被吞掉，不发提示音")
    func gridSwallowsPlayPause() {
        #expect(gridSwallowedActions.contains(.videoPlayPause))
    }

    @Test("BF12：连按两次“上一级”，第二次从正在打开的那个接着往上")
    func enclosingTwice() async throws {
        let root = try tempFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let deep = root.appendingPathComponent("a/b", isDirectory: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent("aurora.jpg"), to: deep.appendingPathComponent("aurora.jpg"))
        let m = try T5.model(deep)
        m.goEnclosingFolder()
        m.goEnclosingFolder()
        await m.scanTask?.value
        #expect(m.folderURL?.standardizedFileURL.lastPathComponent == root.lastPathComponent)
        #expect(m.openingFolder == nil)
    }

    @Test("BF16：打开、拖进指向文件夹的符号链接：按它指向的文件夹打开")
    func symlinkToFolder() throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("yilan-link-\(UUID().uuidString)")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir)
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: dir)
        }
        let r = try FolderScanner.open(link)
        #expect(r.openedFolder && r.items.count == 2)
        let drop = DropSummary.describe(link)
        #expect(drop.acceptable && drop.detail == DropSummary.countText(images: 2, videos: 0))
    }

    @Test("BF22：幻灯片里“上一张 / 下一张”的可用状态按循环播放算，只看不动这一轮的顺序")
    func slideshowSteps() throws {
        for shuffle in [false, true] {
            let settings = T5.settings()
            settings.slideshowShuffle = shuffle
            settings.slideshowLoop = false
            let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
            defer { try? FileManager.default.removeItem(at: dir) }
            let m = try T5.model(dir, settings: settings)
            m.slideshowRuntime.clock.manual = 0
            m.toggleSlideshow()
            #expect(m.slideshow != nil)
            #expect(!m.canGoPrevious && m.canGoNext)
            let deck = m.slideshow?.deck
            _ = m.canGoNext
            #expect(m.slideshow?.deck == deck)
            m.next()
            #expect(m.canGoPrevious && !m.canGoNext)
            settings.slideshowLoop = true
            #expect(m.canGoNext)
            m.stopSlideshow(.auto)
        }
    }

    @Test("BF20、BF23：SVG 先按窗口大小画，放大时能再要一张清楚的；到了最大尺寸就不再要")
    func svgSharpness() throws {
        let item = try #require(try FolderScanner.scan(folder: MetaFixtures.sample).first { $0.format == .svg })
        let small = try ImageDecoder.decodeSVG(item, maxPixel: 1000)
        #expect(small.isDownsampled)
        let full = try ImageDecoder.decodeSVG(item, maxPixel: ImageDecoder.maxSVGPixel)
        #expect(max(full.image.width, full.image.height) >= ImageDecoder.maxSVGPixel - 1)
    }

    @Test("BF14：后台重读文件夹走这个盘自己的读盘队")
    func syncUsesDiskQueue() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(await BrowserModel.scanForSync(dir)?.0.count == 1)
        let file = try #require(try T5.sources().first { $0.path == "Model/BrowserModel+Sync.swift" })
        #expect(file.lines.contains { $0.contains("DiskQueues.shared.run(for: folder") })
        #expect(!file.lines.contains { $0.contains("Task.detached(priority: priority)") })
    }

    @Test("BF15：缩略图上次没读出来，文件修好后重新打开或刷新会再取")
    func failedThumbnailsRetry() async throws {
        let dir = try MetaFixtures.copy(["broken.jpg", "aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let items = try FolderScanner.scan(folder: dir)
        let broken = try #require(items.first { $0.name == "broken.jpg" }), good = try #require(items.first { $0.name == "aurora.jpg" })
        let store = ThumbnailStore.shared
        #expect(await store.thumbnail(for: broken)?.failed == true)
        #expect(await store.thumbnail(for: good)?.failed == false)
        store.retryFailed()
        #expect(store.cached(broken) == nil && store.cached(good) != nil)
    }

    @Test("BF5、BF17、BF18、BF19：界面接线")
    func wiring() throws {
        let sources = Dictionary(uniqueKeysWithValues: try T5.sources().map { ($0.path, $0.lines) })
        func has(_ path: String, _ text: String) -> Bool { sources[path]?.contains { $0.contains(text) } == true }
        #expect(has("Views/SettingsView.swift", "if on { ShortcutRecorder.shared.cancel() }"))
        #expect(has("Model/BrowserModel.swift", "if item.kind == .video { video.stop() }"))
        #expect(has("Views/RootView+Stage.swift", "blocked: model.floatingBarOverlayOpen"))
        #expect(has("Views/RootView+Stage.swift", "$0 > 0 ? model.next() : model.previous()"))
    }
}

@Suite("0.8.1 修复：拍摄信息、快捷键、边栏、更新", .serialized)
@MainActor
struct AuditFixDataTests {
    /// 头几次读卡住的假读取
    private final class Flaky: @unchecked Sendable {
        private let lock = NSLock()
        private var stuck = true
        func recover() { lock.withLock { stuck = false } }
        var reader: CaptureScheduler.Reader {
            { [self] item, _ in
                if lock.withLock({ stuck }), item.name == "b.jpg" { try? await Task.sleep(for: .seconds(30)) }
                return CaptureRecord(camera: "Cam")
            }
        }
    }

    @Test("BF13：读拍摄信息超时的那张不当成“没有信息”记住，重新打开文件夹会再读")
    func captureTimeoutRetried() async throws {
        let dir = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let flaky = Flaky()
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        m.captureScheduler = CaptureScheduler(fileTimeout: .milliseconds(150), reader: flaky.reader)
        m.captureMemo = CaptureMemo()
        let items = ["a.jpg", "b.jpg", "c.jpg"].map {
            MediaItem(url: dir.appendingPathComponent($0), format: .standard, fileSize: 1, modificationDate: Date(timeIntervalSince1970: 1))
        }
        m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: 0))
        #expect(await T5.waitFor { m.captureComplete && m.captureLoadTask == nil })
        #expect(m.captureRecords[items[1].url] == CaptureRecord())
        #expect(m.captureMemo.lookup(items[1]) == nil && m.captureMemo.lookup(items[0]) != nil)
        flaky.recover()
        m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: 0))
        #expect(await T5.waitFor { m.captureRecords[items[1].url]?.camera == "Cam" })
    }

    @Test("BF6：法文键盘上死键 ^ 的键帽写“^”，不写“?”；认键照旧当作打不出字")
    func deadKeyCap() throws {
        let fr = try #require(KeyLayout.load(id: "com.apple.keylayout.French"))
        #expect(fr.char(33) == "" && fr.keyCap(33) == "^")
        #expect(KeyStroke.code(33).label(in: fr) == "^")
        let abc = try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
        #expect(abc.keyCap(33) == "[")
    }

    @Test("BF7：存的数据里 systemOK 混进了不是对象的值：不崩，认得出的照样读")
    func malformedSystemOK() throws {
        let abc = try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
        let data = Data(#"{"version":1,"actions":{"info":[{"code":96}]},"systemOK":["x",3,null,{"code":96}]}"#.utf8)
        let k = Keymap.decoded(from: data, layout: abc)
        #expect(k.systemOK == [.code(96)] && k.keys(for: .info) == [.code(96)])
    }

    @Test("BF8：恢复默认时，默认键只是撞上评星自动附带的 ⇧ 组合：直接恢复，不弹确认")
    func restoreIgnoresDerived() throws {
        let abc = try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
        let k = Keymap.standard.assigning(.char("p", 35), to: .cheatSheet, layout: abc)
            .assigning(.char("/", 44), to: .rate5, layout: abc)
        #expect(k.resolved(in: abc)[Keymap.chord(for: .char("?", 44), in: abc)]?.via == .derived)
        #expect(k.restoreConflicts(for: .cheatSheet, layout: abc).isEmpty)
        let restored = k.restoring(.cheatSheet, layout: abc)
        #expect(restored.keys(for: .cheatSheet) == [.char("?", 44)] && restored.keys(for: .rate5) == [.char("/", 44)])
    }

    @Test("BF21：上次检查的时刻按系统的 12 / 24 小时制写全")
    func lastCheckedTime() {
        let now = Date()
        let noon = Calendar.current.date(bySettingHour: 15, minute: 5, second: 0, of: now)!
        let twelve = UpdateDateText.lastChecked(noon, now: noon, locale: Locale(identifier: "en_US"))
        #expect(twelve.contains("3:05") && twelve.contains("PM"))
        #expect(UpdateDateText.lastChecked(noon, now: noon, locale: Locale(identifier: "en_GB")).contains("15:05"))
    }

    @Test("BF10：自动播放的说明不写死空格")
    func autoplayNote() throws {
        let lines = try #require(try T5.sources().first { $0.path == "Views/SettingsView.swift" }).lines
        #expect(!lines.contains { $0.contains("按空格播放") })
        #expect(lines.contains { $0.contains("primaryKey(for: .videoPlayPause)") })
    }
}
