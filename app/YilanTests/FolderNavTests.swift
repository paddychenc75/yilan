import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 上一级、上一个 / 下一个文件夹（技术方案第二部分做法 A10）：真实临时目录里现造同级文件夹（照片用样张复制），
// 按键或直接调执行函数，等找完、打开完再看。对应 spec GO-11 至 GO-35、GO-68、GO-70 至 GO-76、SB-116 至 SB-122。

/// 在临时目录里造一个上一级，按表建子文件夹：值是里面放的文件名（样张里有的复制样张，没有的写空文件）
@MainActor
private func makeParent(_ layout: [String: [String]]) throws -> URL {
    let parent = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-nav-\(UUID().uuidString)")
    let fm = FileManager.default
    for (folder, files) in layout {
        let dir = parent.appendingPathComponent(folder, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in files {
            let sample = MetaFixtures.sample.appendingPathComponent(name)
            if fm.fileExists(atPath: sample.path) {
                try fm.copyItem(at: sample, to: dir.appendingPathComponent(name))
            } else if name.hasSuffix("/") {
                try fm.createDirectory(at: dir.appendingPathComponent(name), withIntermediateDirectories: true)
            } else {
                try Data().write(to: dir.appendingPathComponent(name))
            }
        }
    }
    return parent
}

/// 2026-01（有照片）、2026-02（有照片，从这里开始）、2026-03（空的）、2026-04、2026-10（有照片）
@MainActor
private func months() throws -> URL {
    try makeParent(["2026-01": ["aurora.jpg"], "2026-02": ["IMG_2034.jpg", "IMG_2052.jpg"], "2026-03": [],
                    "2026-04": ["harbor_night.png"], "2026-10": ["IMG_2052.jpg"]])
}

/// 打开 parent 下的 name 的模型（直接 apply，不走扫描）。找的时候不等：连按的“停一下”和提示都改短
@MainActor
private func model(_ parent: URL, _ name: String) throws -> BrowserModel {
    let m = try T5.model(parent.appendingPathComponent(name, isDirectory: true))
    m.siblingSettle = .milliseconds(30)
    m.folderSearchChipDelay = .milliseconds(50)
    return m
}

/// 等这一轮找完、找到的那个打开完
@MainActor
private func settle(_ m: BrowserModel) async {
    for _ in 0..<1000 where m.folderSearch != nil { try? await Task.sleep(for: .milliseconds(5)) }
    await m.scanTask?.value
}

private func name(_ url: URL?) -> String? { url?.standardizedFileURL.lastPathComponent }

@MainActor
private func key(_ code: UInt16, _ mods: NSEvent.ModifierFlags) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods.union(.function), timestamp: 0, windowNumber: 0,
                                  context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
}

@Suite("上一级、上一个 / 下一个文件夹", .serialized)
@MainActor
struct FolderNavTests {
    @Test("GO-16：在 02 按 ⌥⌘↓ 跳过空的 03 到 04；⌥⌘↑ 回到 01（GO-11、GO-14）")
    func skipsEmpty() async throws {
        let parent = try months()
        let m = try model(parent, "2026-02")
        #expect(m.handleKey(try key(KeyCode.down, [.option, .command])))
        await settle(m)
        #expect(name(m.folderURL) == "2026-04")
        #expect(m.current != nil)
        m.goSiblingFolder(forward: false)
        await settle(m)
        #expect(name(m.folderURL) == "2026-02")
        m.goSiblingFolder(forward: false)
        await settle(m)
        #expect(name(m.folderURL) == "2026-01")
    }

    @Test("GO-12：同级按名字排，数字按大小（2 在 10 前面），不分大小写；不受照片排序影响")
    func naturalOrder() async throws {
        let parent = try makeParent(["2": ["aurora.jpg"], "10": ["aurora.jpg"], "9": ["aurora.jpg"], "b": ["aurora.jpg"], "A": ["aurora.jpg"]])
        let m = try model(parent, "2")
        var seen: [String] = []
        for _ in 0..<4 {
            m.goSiblingFolder(forward: true)
            await settle(m)
            seen.append(name(m.folderURL) ?? "")
        }
        #expect(seen == ["9", "10", "A", "b"])
        #expect(BrowserModel.nextSiblingName(after: "2", in: ["2", "9", "10"], forward: true) == "9")
        #expect(BrowserModel.nextSiblingName(after: "10", in: ["2", "9", "10"], forward: false) == "9")
    }

    @Test("GO-17、GO-18：到头不换、不绕回，提示 GO-T08 / GO-T09，和“到头循环”设置无关")
    func endOfList() async throws {
        let parent = try months()
        let m = try model(parent, "2026-10")
        m.settings.wrapAround = true
        m.goSiblingFolder(forward: true)
        await settle(m)
        #expect(name(m.folderURL) == "2026-10")
        #expect(m.toast?.text == String(localized: "已经是最后一个文件夹"))
        let first = try model(parent, "2026-01")
        first.goSiblingFolder(forward: false)
        await settle(first)
        #expect(name(first.folderURL) == "2026-01")
        #expect(first.toast?.text == String(localized: "已经是第一个文件夹"))
    }

    @Test("GO-70：同一层里只有自己：⌥⌘↓ 提示最后一个，⌥⌘↑ 提示第一个")
    func alone() async throws {
        let parent = try makeParent(["only": ["aurora.jpg"]])
        let m = try model(parent, "only")
        m.goSiblingFolder(forward: true)
        await settle(m)
        #expect(m.toast?.text == String(localized: "已经是最后一个文件夹"))
        m.goSiblingFolder(forward: false)
        await settle(m)
        #expect(m.toast?.text == String(localized: "已经是第一个文件夹"))
        #expect(name(m.folderURL) == "only")
    }

    @Test("GO-15、GO-71：只有 RAW、视频、GIF、SVG 的算有照片；只有打不开的文件、隐藏文件、子文件夹的不算")
    func whatCountsAsMedia() throws {
        let parent = try makeParent([
            "raw": ["a.dng"], "video": ["river.mp4"], "gif": ["gears.gif"], "svg": ["mountains.svg"], "pair": ["a.CR3", "a.JPG"],
            "txt": ["notes.txt", "x.psd"], "hidden": [".secret.jpg"], "nested": ["sub/"], "empty": [],
        ])
        for yes in ["raw", "video", "gif", "svg", "pair"] {
            #expect(FolderIO.containsMedia(parent.appendingPathComponent(yes)) == .yes, "\(yes)")
        }
        for no in ["txt", "hidden", "nested", "empty"] {
            #expect(FolderIO.containsMedia(parent.appendingPathComponent(no)) == .no, "\(no)")
        }
        // 子文件夹叫“x.jpg”也不算
        try FileManager.default.createDirectory(at: parent.appendingPathComponent("nested/x.jpg"), withIntermediateDirectories: true)
        #expect(FolderIO.containsMedia(parent.appendingPathComponent("nested")) == .no)
    }

    @Test("GO-14：隐藏文件夹、包跳过；GO-25：没有权限读的跳过")
    func skipsHiddenPackagesDenied() async throws {
        let parent = try makeParent(["a": ["aurora.jpg"], ".b": ["aurora.jpg"], "c.app": ["aurora.jpg"], "d": ["aurora.jpg"], "e": ["aurora.jpg"]])
        let m = try model(parent, "a")
        let io = FolderNavIO.live
        m.folderNavIO = FolderNavIO(listSubfolders: io.listSubfolders,
                                    containsMedia: { $0.lastPathComponent == "d" ? .denied : io.containsMedia($0) },
                                    modified: io.modified)
        m.goSiblingFolder(forward: true)
        await settle(m)
        #expect(name(m.folderURL) == "e")
    }

    @Test("GO-22、GO-68：连按三次只打开最后停下的那一个，中间经过的不打开（不记进最近打开）")
    func rapidPresses() async throws {
        let parent = try makeParent(["01": ["aurora.jpg"], "02": ["aurora.jpg"], "03": ["aurora.jpg"], "04": ["aurora.jpg"], "05": ["aurora.jpg"]])
        let m = try model(parent, "01")
        m.siblingSettle = .milliseconds(150)
        for _ in 0..<3 {
            #expect(m.handleKey(try key(KeyCode.down, [.option, .command])))
            try await Task.sleep(for: .milliseconds(20))
        }
        await settle(m)
        #expect(name(m.folderURL) == "04")
        let recents = m.recents.folders.map { ($0.path as NSString).lastPathComponent }
        #expect(recents.contains("04"))
        #expect(!recents.contains("02") && !recents.contains("03"))
    }

    @Test("GO-19、GO-20：找得慢时 0.5 秒后出“正在找下一个文件夹…”；按 Esc 停止找，留在原处，不出别的提示")
    func slowSearchAndEscape() async throws {
        let parent = try months()
        let m = try model(parent, "2026-02")
        let io = FolderNavIO.live
        m.folderNavIO = FolderNavIO(listSubfolders: io.listSubfolders,
                                    containsMedia: { url in Thread.sleep(forTimeInterval: 0.4); return io.containsMedia(url) },
                                    modified: { _ in nil })
        m.goSiblingFolder(forward: true)
        try await Task.sleep(for: .milliseconds(150))
        #expect(m.folderSearchChip == true)
        #expect(m.handleKey(try key(KeyCode.escape, [])))
        #expect(m.folderSearch == nil && m.folderSearchChip == nil)
        try await Task.sleep(for: .milliseconds(900))
        #expect(name(m.folderURL) == "2026-02")
        #expect(m.toast == nil)
    }

    @Test("GO-23：找的期间用别的方式换了文件夹，这次找取消")
    func otherOpenCancels() async throws {
        let parent = try months()
        let m = try model(parent, "2026-02")
        let io = FolderNavIO.live
        m.folderNavIO = FolderNavIO(listSubfolders: io.listSubfolders,
                                    containsMedia: { url in Thread.sleep(forTimeInterval: 0.2); return io.containsMedia(url) },
                                    modified: { _ in nil })
        m.goSiblingFolder(forward: true)
        try await Task.sleep(for: .milliseconds(50))
        m.open(parent.appendingPathComponent("2026-10"), asFolder: true, via: .sidebar)
        #expect(m.folderSearch == nil)
        await m.scanTask?.value
        try await Task.sleep(for: .milliseconds(500))
        #expect(name(m.folderURL) == "2026-10")
    }

    @Test("GO-27：找到后上一级列出全部同级（用找的时候读过的，不再读一次）")
    func parentListedInSidebar() async throws {
        let parent = try months()
        let m = try model(parent, "2026-02")
        m.goSiblingFolder(forward: true)
        await settle(m)
        let path = VolumeTable.normalized(parent.standardizedFileURL.path)
        let root = try #require(m.sidebar.tree.currentRoot)
        guard case .loaded(let children) = m.sidebar.tree.state(NodeID(root: root, path: path)) else {
            Issue.record("上一级没有列全")
            return
        }
        #expect(children.map { ($0 as NSString).lastPathComponent } == ["2026-01", "2026-02", "2026-03", "2026-04", "2026-10"])
    }

    @Test("GO-72：当前文件夹已经被删了，按原来的名字在上一级里找下一个")
    func currentDeleted() async throws {
        let parent = try months()
        let m = try model(parent, "2026-02")
        try FileManager.default.removeItem(at: parent.appendingPathComponent("2026-02"))
        m.goSiblingFolder(forward: true)
        await settle(m)
        #expect(name(m.folderURL) == "2026-04")
    }

    @Test("GO-76：上一级没有权限读：不换，深色警告条 GO-T13；连不上：SB-T15")
    func parentUnreadable() async throws {
        let parent = try months()
        for (problem, text) in [(FolderIOProblem.denied, String(localized: "没有权限读取“\(parent.lastPathComponent)”")),
                                (.unreachable, String(localized: "sidebar.note.unreachable", defaultValue: "这个位置现在连不上"))] {
            let m = try model(parent, "2026-02")
            m.folderNavIO = FolderNavIO(listSubfolders: { _ in .failed(problem) })
            m.goSiblingFolder(forward: true)
            await settle(m)
            #expect(name(m.folderURL) == "2026-02")
            #expect(m.toast?.text == text && m.toast?.solid == true && m.toast?.tone == .warning)
        }
    }

    @Test("GO-24、GO-33：当前文件夹是盘的根或“/”时，上一级、上一个 / 下一个是灰的，按键没有反应")
    func volumeRoot() throws {
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        for root in ["/", "/Volumes/EOS_DIGITAL"] {
            m.apply(FolderScanner.Result(folder: URL(fileURLWithPath: root, isDirectory: true), items: [], initialIndex: nil,
                                         sidecars: .empty, writable: false))
            #expect(!m.canGoEnclosing && !m.canGoSibling, "\(root)")
            #expect(!m.isShortcutEnabled(.folderEnclosing) && !m.isShortcutEnabled(.folderNext))
        }
    }

    @Test("GO-05、GO-63、GO-65：欢迎页、批量确认框开着、删除确认框开着时是灰的")
    func grayWhenBlocked() throws {
        let welcome = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        #expect(!welcome.canGoEnclosing && !welcome.canGoSibling)
        let parent = try months()
        let m = try model(parent, "2026-02")
        #expect(m.canGoEnclosing && m.canGoSibling)
        m.pendingDelete = m.current
        #expect(!m.canGoEnclosing && !m.canGoSibling && !m.canRefresh)
        m.pendingDelete = nil
        // PRD 第 5 节 4.4：批量删除进行中“下一个文件夹”是灰的，按键不换
        m.batchProgress = BatchProgress(kind: .trash, total: 3)
        #expect(!m.canGoEnclosing && !m.canGoSibling)
        _ = m.handleKey(try key(KeyCode.down, [.command, .option]))
        #expect(m.folderSearch == nil && name(m.folderURL) == "2026-02")
        m.batchProgress = nil
        m.mainWindowIsKey = false
        #expect(!m.canGoEnclosing && !m.canRefresh)
    }

    @Test("GO-06：编辑中按 ⌘↑、⌥⌘↓：不换文件夹，深色警告条 GO-T12")
    func whileEditing() async throws {
        let parent = try months()
        let m = try model(parent, "2026-02")
        for _ in 0..<500 where !(m.canEditCurrent && m.displayed != nil) { try await Task.sleep(for: .milliseconds(10)) }
        m.enterEdit()
        try #require(m.edit != nil)
        defer { m.cancelEdit() }
        #expect(m.handleKey(try key(KeyCode.up, .command)))
        #expect(m.toast?.text == String(localized: "还有没保存的编辑，先完成或取消编辑"))
        #expect(m.folderSearch == nil)
        #expect(name(m.folderURL) == "2026-02")
    }

    @Test("GO-29 至 GO-31：⌘↑ 打开上一级（没有照片也打开），边栏里上一级展开、刚才的子文件夹列在下面")
    func enclosing() async throws {
        let parent = try months()
        let m = try model(parent, "2026-02")
        #expect(m.handleKey(try key(KeyCode.up, .command)))
        await m.scanTask?.value
        #expect(m.folderURL?.standardizedFileURL.path == parent.standardizedFileURL.path)
        #expect(m.items.isEmpty)
        let path = VolumeTable.normalized(parent.standardizedFileURL.path)
        let root = try #require(m.sidebar.tree.currentRoot)
        let id = NodeID(root: root, path: path)
        #expect(m.sidebar.tree.isExpanded(id))
        for _ in 0..<200 where m.sidebar.pendingReads > 0 { try await Task.sleep(for: .milliseconds(5)) }
        let rows = m.sidebar.tree.rows()
        let current = try #require(rows.first { $0.isCurrent })
        #expect(current.nodeID?.path == path)
        #expect(rows.contains { $0.name == "2026-02" && !$0.isCurrent })
    }
}

// MARK: - 后退 / 前进（FT17，GO-36 至 GO-44）

/// 依次打开 names（走 open，和用户从边栏、⌘O 打开一样），每次等打开完
@MainActor
private func visit(_ m: BrowserModel, _ parent: URL, _ names: [String], via: OpenRoute = .sidebar) async {
    for n in names {
        m.open(parent.appendingPathComponent(n, isDirectory: true), asFolder: true, via: via)
        await m.scanTask?.value
    }
}

/// 等后退 / 前进打开完（取出的不在了会接着再开一次）
@MainActor
private func settleHistory(_ m: BrowserModel) async {
    for _ in 0..<20 {
        await m.scanTask?.value
        if m.historyCursor == nil { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
}

@Suite("后退 / 前进", .serialized)
@MainActor
struct FolderHistoryTests {
    @Test("FolderHistory：新打开进后退记录、清掉能前进的（GO-38）；最多 50 个，丢最早的（GO-40）；同一个文件夹不重复记")
    func historyValue() {
        func u(_ n: Int) -> URL { URL(fileURLWithPath: "/tmp/h/\(n)", isDirectory: true) }
        var h = FolderHistory()
        h.visit(nil, to: u(0))
        #expect(h.back.isEmpty)
        h.visit(u(0), to: u(0))
        #expect(h.back.isEmpty)
        for i in 0..<60 { h.visit(u(i), to: u(i + 1)) }
        #expect(h.back.count == FolderHistory.limit)
        #expect(h.back.first == u(10) && h.back.last == u(59))
        #expect(h.goBack(current: u(60)) == u(59))
        #expect(h.forward == [u(60)])
        h.visit(u(59), to: u(100))
        #expect(h.forward.isEmpty)
        h.remove(u(59))
        #expect(!h.back.contains(u(59)))
    }

    @Test("GO-37：依次打开 A、B、C，⌘[ 两次回到 A，⌘] 到 B；GO-42：停在上次看的那一张")
    func backAndForward() async throws {
        let parent = try makeParent(["A": ["aurora.jpg", "IMG_2034.jpg"], "B": ["aurora.jpg"], "C": ["IMG_2052.jpg"]])
        let m = try model(parent, "A")
        m.select(1)
        let stayA = try #require(m.current?.url.lastPathComponent)
        await visit(m, parent, ["B", "C"])
        #expect(name(m.folderURL) == "C")
        #expect(m.canGoBack && !m.canGoForward)
        #expect(m.handleKey(try T5.key(33, "[", .command)))
        await settleHistory(m)
        #expect(name(m.folderURL) == "B")
        #expect(m.canGoBack && m.canGoForward)
        m.goBack()
        await settleHistory(m)
        #expect(name(m.folderURL) == "A")
        #expect(m.current?.url.lastPathComponent == stayA)
        #expect(!m.canGoBack && m.canGoForward)
        #expect(m.handleKey(try T5.key(30, "]", .command)))
        await settleHistory(m)
        #expect(name(m.folderURL) == "B")
        #expect(m.canGoBack && m.canGoForward)
    }

    @Test("GO-38：后退之后用别的方式打开了新文件夹，能前进的清掉；后退 / 前进打开的不记新的后退记录（GO-36）")
    func newOpenClearsForward() async throws {
        let parent = try makeParent(["A": ["aurora.jpg"], "B": ["aurora.jpg"], "C": ["aurora.jpg"], "D": ["aurora.jpg"]])
        let m = try model(parent, "A")
        await visit(m, parent, ["B", "C"])
        m.goBack()
        await settleHistory(m)
        #expect(m.folderHistory.back.map(\.lastPathComponent) == ["A"])
        #expect(m.folderHistory.forward.map(\.lastPathComponent) == ["C"])
        await visit(m, parent, ["D"], via: .other)
        #expect(!m.canGoForward)
        #expect(m.folderHistory.back.map(\.lastPathComponent) == ["A", "B"])
    }

    @Test("GO-39：刚打开一览时两项都是灰的、按键没有反应；确认框开着时灰")
    func grayAtStart() async throws {
        let welcome = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        #expect(!welcome.canGoBack && !welcome.canGoForward)
        #expect(!welcome.isShortcutEnabled(.folderBack) && !welcome.isShortcutEnabled(.folderForward))
        let parent = try makeParent(["A": ["aurora.jpg"], "B": ["aurora.jpg"]])
        let m = try model(parent, "A")
        #expect(!m.canGoBack && !m.canGoForward)
        #expect(m.handleKey(try T5.key(33, "[", .command)))
        await m.scanTask?.value
        #expect(name(m.folderURL) == "A")
        await visit(m, parent, ["B"])
        #expect(m.isShortcutEnabled(.folderBack))
        m.pendingDelete = m.current
        #expect(!m.canGoBack && !m.isShortcutEnabled(.folderBack))
        m.pendingDelete = nil
    }

    @Test("GO-41：记录里的文件夹已经不在了，跳过它到再前一个；都不在时不换，这一项变灰，不出“无法打开”")
    func skipsMissing() async throws {
        let parent = try makeParent(["A": ["aurora.jpg"], "B": ["aurora.jpg"], "C": ["aurora.jpg"], "D": ["aurora.jpg"]])
        let m = try model(parent, "A")
        await visit(m, parent, ["B", "C", "D"])
        try FileManager.default.removeItem(at: parent.appendingPathComponent("C"))
        m.goBack()
        await settleHistory(m)
        #expect(name(m.folderURL) == "B")
        #expect(m.openError == nil)
        #expect(m.folderHistory.forward.map(\.lastPathComponent) == ["D"])
        // 前进：D 在，回到 D；前一个都不在了：不换、变灰
        try FileManager.default.removeItem(at: parent.appendingPathComponent("A"))
        m.goBack()
        await settleHistory(m)
        #expect(name(m.folderURL) == "B")
        #expect(!m.canGoBack)
        #expect(m.openError == nil)
        m.goForward()
        await settleHistory(m)
        #expect(name(m.folderURL) == "D")
    }

    @Test("连按 ⌘[ 两次：从还没打开完的那个接着退，只停在最后一个")
    func rapidBack() async throws {
        let parent = try makeParent(["A": ["aurora.jpg"], "B": ["aurora.jpg"], "C": ["aurora.jpg"]])
        let m = try model(parent, "A")
        await visit(m, parent, ["B", "C"])
        m.goBack()
        m.goBack()
        await settleHistory(m)
        #expect(name(m.folderURL) == "A")
        #expect(m.folderHistory.forward.map(\.lastPathComponent) == ["C", "B"])
        m.goForward()
        await settleHistory(m)
        #expect(name(m.folderURL) == "B")
    }

    @Test("GO-44 反面：做了 FT17，“前往”菜单、设置、速查表有后退 / 前进，键是 ⌘[ ⌘]")
    func built() {
        #expect(BuildFeature.backForward.isBuilt)
        #expect(ShortcutGroup.folders.actions.contains(.folderBack) && ShortcutGroup.folders.actions.contains(.folderForward))
        #expect(KeymapStore.shared.keymap.keyboardShortcut(for: .folderBack) != nil)
    }
}

// MARK: - 刷新（SB-116 至 SB-122）

@Suite("刷新", .serialized)
@MainActor
struct RefreshTests {
    @Test("SB-118：刷新把当前文件夹的变化合进来，停在的那一张、筛选不变；SB-122：确认框开着时灰")
    func refreshCurrent() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        let m = try T5.model(folder)
        m.select(1)
        let stay = try #require(m.current?.url)
        try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent("harbor_night.png"),
                                         to: folder.appendingPathComponent("harbor_night.png"))
        #expect(m.handleKey(try T5.key(15, "r", .command)))
        for _ in 0..<200 where m.allItems.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(m.allItems.count == 3)
        #expect(m.current?.url == stay)
        // 刷新自己不出提示条（SB-119）；新增的文件照 0.7 同步的规则提示“新增 1 个文件”
        #expect(m.toast == nil || m.toast?.text == String(localized: "新增 \(1) 个文件"))
        m.pendingDelete = m.current
        #expect(!m.canRefresh)
        m.pendingDelete = nil
    }

    @Test("SB-120：欢迎页上刷新只刷边栏，能用")
    func refreshWelcome() {
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        #expect(m.canRefresh)
        m.refresh()
        #expect(!m.hasOpenedFolder)
    }
}
