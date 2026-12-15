import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 新建文件夹（技术方案第二部分做法 A13、第 6 节；规格 NF-01 至 NF-27、NF-48 至 NF-51、NF-54；画板 525）。
// 会动磁盘的只在 /tmp 下现建的文件夹里做。每种失败（只读、没有权限、重名竞争、磁盘满）都断言整棵树一点没变：
// 原有的文件逐字节、修改时间不变，什么都没多

enum NF {
    static func shiftCmdN() throws -> NSEvent { try T5.key(45, "N", [.command, .shift]) }
    static func ctrlCmdN() throws -> NSEvent { try T5.key(45, "n", [.command, .control]) }
    static func returnKey() throws -> NSEvent { try T5.key(36, "\r") }
    static func escape() throws -> NSEvent { try T5.key(53, "\u{1b}") }
    static func digit1() throws -> NSEvent { try T5.key(18, "1") }

    /// 等后台探测回来
    @MainActor
    static func probed(_ m: BrowserModel) async -> Bool { await T5.waitFor { m.folderDialog?.probe != nil } }

    /// 等建完（对话框关了，没有在占用、没有在进行）
    @MainActor
    static func created(_ m: BrowserModel) async -> Bool {
        await T5.waitFor { m.folderDialog == nil && !m.trashBusy && !m.batchRunning }
    }

    /// 建好并移完：对话框关了（建文件夹在后台），再等移动做完
    @MainActor
    static func done(_ m: BrowserModel) async -> Bool {
        guard await T5.waitFor({ m.folderDialog == nil }) else { return false }
        return await FV.settle(m)
    }

    /// 打开 dir、开着对话框、探测回来了的模型
    @MainActor
    static func openDialog(_ dir: URL, grid: Bool = false, configure: (BrowserModel) -> Void = { _ in }) async throws -> BrowserModel {
        let m = try FV.model(dir, [], grid: grid)
        configure(m)
        #expect(m.handleKey(try shiftCmdN()))
        #expect(m.folderDialog != nil)
        #expect(await probed(m))
        return m
    }
}

@Suite("新建文件夹：名字检查（纯函数）")
struct NewFolderNameTests {
    private func dialog(_ name: String, folders: Set<String> = [], files: Set<String> = [], caseSensitive: Bool = false) -> FolderDialog {
        var probe = LocationProbe()
        probe.exists = true
        probe.isDirectory = true
        probe.writable = true
        probe.childFolders = folders
        probe.childFiles = files
        probe.caseSensitive = caseSensitive
        var d = FolderDialog(kind: .plain, parent: URL(fileURLWithPath: "/tmp/2026 秋 · 旅行"), serial: 1, placeName: "2026 秋 · 旅行",
                             volumeName: "Macintosh HD", name: name)
        d.probe = probe
        return d
    }

    @Test("说明文字和能不能点：重名（文件夹 / 文件）、“/”“:”、“.”开头、空的、只有空格（NF-10 至 NF-15）")
    func problems() {
        let dup = dialog("精修", folders: ["精修"])
        #expect(dup.message == String(localized: "这里已经有一个叫“\("精修")”的文件夹了。") && dup.nameInvalid && !dup.canCreate)
        let file = dialog("精修", files: ["精修"])
        #expect(file.message == String(localized: "这里已经有一个叫“\("精修")”的文件了。") && !file.canCreate)
        for bad in ["精修/客户A", "a:b"] {
            let d = dialog(bad)
            #expect(d.message == String(localized: "名字里不能有“/”或“:”。") && d.nameInvalid && !d.canCreate, "\(bad)")
        }
        let dot = dialog(".精修")
        #expect(dot.message == String(localized: "以“.”开头的文件夹会被隐藏，换一个名字。") && !dot.canCreate)
        for empty in ["", "   "] {
            let d = dialog(empty)
            // 不说明、不画红框，只是不能点（NF-14）
            #expect(d.message == nil && !d.nameInvalid && !d.canCreate)
        }
        #expect(dialog("精修").canCreate && dialog("精修").message == nil)
    }

    @Test("全角冒号、“\\”、表情允许（NF-48）；255 个字节能建、256 个字节“名字太长了。”（NF-16）")
    func allowedAndLength() {
        for ok in ["精修：客户A", "a\\b", "📷 精选", "精修 · 2026"] { #expect(dialog(ok).canCreate, "\(ok)") }
        let exact = String(repeating: "a", count: 255), over = String(repeating: "a", count: 256)
        #expect(dialog(exact).canCreate)
        #expect(dialog(over).message == String(localized: "名字太长了。") && !dialog(over).canCreate)
        // 三个字节的汉字：85 个 = 255 字节，86 个超
        #expect(dialog(String(repeating: "精", count: 85)).canCreate)
        #expect(!dialog(String(repeating: "精", count: 86)).canCreate)
    }

    @Test("重名按盘的规则：不分大小写的盘上 Picks / picks 算重名；区分大小写的不算（NF-12、NF-49）；NFC / NFD 一律算重名；首尾空格去掉后比（NF-17）")
    func duplicateRules() {
        #expect(dialog("picks", folders: ["Picks"]).nameProblem == .duplicateFolder)
        #expect(dialog("picks", folders: ["Picks"], caseSensitive: true).nameProblem == nil)
        let nfd = "e\u{301}" , nfc = "\u{e9}"
        #expect(dialog(nfc, folders: [nfd]).nameProblem == .duplicateFolder)
        #expect(dialog(nfc, folders: [nfd], caseSensitive: true).nameProblem == .duplicateFolder)
        #expect(dialog("  精修 ", folders: ["精修"]).nameProblem == .duplicateFolder)
    }

    @Test("位置：只读写盘名（NF-T13），没有权限写文件夹名（NF-T14），都不能点；连不上、找不到不在这里说（NF-18、NF-19、NF-26）")
    func location() {
        var ro = dialog("精修")
        ro.probe?.volumeReadOnly = true
        ro.volumeName = "EOS_DIGITAL"
        #expect(ro.message == String(localized: "“\("EOS_DIGITAL")”是只读的，不能在这里新建文件夹。") && !ro.canCreate && !ro.nameInvalid)
        var denied = dialog("精修")
        denied.probe?.writable = false
        #expect(denied.message == String(localized: "没有权限在“\("2026 秋 · 旅行")”里新建文件夹。") && !denied.canCreate)
        var gone = dialog("精修")
        gone.probe?.writable = false
        gone.probe?.problem = .unreachable
        #expect(gone.message == nil && gone.canCreate)
        // 没判断完：不能点（NF-20）
        var pending = dialog("精修")
        pending.probe = nil
        #expect(!pending.canCreate)
    }

    @Test("“建在…”一行：本机磁盘写文件夹名；外接盘、存储卡、网络盘写“盘名 › 文件夹名”；盘的根上只写盘名（NF-07）")
    func placeName() {
        let card = VolumeInfo(mountPoint: "/Volumes/EOS_DIGITAL", name: "EOS_DIGITAL", kind: .removable, readOnly: false, ejectable: true)
        let nas = VolumeInfo(mountPoint: "/Volumes/studio-nas", name: "studio-nas", kind: .network, readOnly: false, ejectable: true)
        let volumes = [card, nas]
        #expect(BrowserModel.placeName(parent: URL(fileURLWithPath: "/Users/t/Pictures/2026 秋 · 旅行"), volumes: volumes) == "2026 秋 · 旅行")
        #expect(BrowserModel.placeName(parent: URL(fileURLWithPath: "/Volumes/EOS_DIGITAL/DCIM"), volumes: volumes) == "EOS_DIGITAL › DCIM")
        #expect(BrowserModel.placeName(parent: URL(fileURLWithPath: "/Volumes/EOS_DIGITAL"), volumes: volumes) == "EOS_DIGITAL")
        #expect(BrowserModel.placeName(parent: URL(fileURLWithPath: "/Volumes/studio-nas/客户/客户A"), volumes: volumes) == "studio-nas › 客户A")
        let d = FolderDialog(kind: .plain, parent: URL(fileURLWithPath: "/Volumes/EOS_DIGITAL/DCIM"), serial: 1, placeName: "EOS_DIGITAL › DCIM",
                             volumeName: "EOS_DIGITAL", name: "x")
        #expect(d.placeLine == String(localized: "建在“\("EOS_DIGITAL › DCIM")”里"))
    }

    @Test("提示框文字：没有权限（NF-T17）、其他原因（NF-T18，系统原因自带的句号不重复）、别人刚建了同名的（NF-50）")
    func failureTexts() {
        let parent = URL(fileURLWithPath: "/Volumes/studio-nas/客户")
        let denied = BrowserModel.createFailure(.failed(.denied), name: "精修", parent: parent)
        #expect(denied.title == String(localized: "没能建立“\("精修")”"))
        #expect(denied.message == String(localized: "没有权限在“\("客户")”里新建文件夹。磁盘上什么都没有改。"))
        let full = BrowserModel.createFailure(.failed(.other("No space left on device.")), name: "精修", parent: parent)
        #expect(full.message == String(localized: "\("No space left on device")。磁盘上什么都没有改。"))
        let race = BrowserModel.createFailure(.alreadyExists(isDirectory: true), name: "精修", parent: parent)
        #expect(race.message == BrowserModel.otherReason(String(localized: "这里已经有一个叫“\("精修")”的文件夹了。")))
        #expect(!race.message.contains("。。"))
    }
}

@Suite("新建文件夹：对话框和磁盘", .serialized)
@MainActor
struct NewFolderTests {
    @Test("⇧⌘N：建在当前文件夹，默认“未命名文件夹”；回车建好、对话框关掉、留在当前文件夹、列表不变、提示条 2 秒；不进撤销记录（NF-02、NF-08、NF-21 至 NF-27）")
    func createHere() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "2026 秋 · 旅行", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let before = try FV.snapshot(here)
        let m = try await NF.openDialog(here)
        let d = try #require(m.folderDialog)
        #expect(d.name == String(localized: "未命名文件夹") && d.kind == .plain && FV.same(d.parent, here))
        #expect(d.placeLine == String(localized: "建在“\("2026 秋 · 旅行")”里"))
        // 菜单两项都灰了，⇧⌘N 再按没有反应（NF-05）
        #expect(!m.canNewFolder && !m.canNewFolderWithSelection)
        m.setFolderDialogName(" 精修 ")
        let items = m.items.map(\.url), current = m.current
        #expect(m.handleKey(try NF.returnKey()))
        #expect(await NF.created(m))
        #expect(FV.listing(here) == ["IMG_2034.jpg", "aurora.jpg", "精修"].sorted())
        #expect(FV.listing(here.appendingPathComponent("精修")).isEmpty)
        #expect(try FV.snapshot(here) == before)
        #expect(m.items.map(\.url) == items && m.current == current && FV.same(m.folderURL!, here))
        #expect(m.toast?.text == String(localized: "已建立文件夹“\("精修")”") && m.toast?.action == nil)
        // 不进撤销记录：⌘Z 不会删掉它（NF-27）
        #expect(!m.undoHistory.canUndo)
        await m.undoLast()
        #expect(FV.exists(here.appendingPathComponent("精修")))
    }

    @Test("这里已经有“未命名文件夹”和“未命名文件夹 2”：默认名字是“未命名文件夹 3”（NF-09）；改过名字之后探测回来不再换")
    func defaultNameNumbering() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let base = String(localized: "未命名文件夹")
        try FV.folder(here, base)
        try Data().write(to: here.appendingPathComponent("\(base) 2"))
        let m = try await NF.openDialog(here)
        #expect(m.folderDialog?.name == "\(base) 3")
        #expect(m.folderDialog?.canCreate == true)
        // 慢的探测：先改名，回来后不盖掉
        let slow = try FV.model(here, [])
        slow.folderProbe = { url in Thread.sleep(forTimeInterval: 0.3); return FolderIO.probeLocation(url) }
        slow.requestNewFolder()
        #expect(slow.folderDialog?.canCreate == false)   // 没判断完不能点（NF-20）
        slow.submitFolderDialog()
        #expect(slow.folderDialog?.creating == false)
        slow.setFolderDialogName("精修")
        #expect(await NF.probed(slow))
        #expect(slow.folderDialog?.name == "精修" && slow.folderDialog?.canCreate == true)
    }

    @Test("对话框开着：1、T、G 不评星不切换（NF-21），Esc 关掉、什么都不建；Esc 之后 ⇧⌘N 又能用")
    func keysGoToField() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let before = try FV.tree(root)
        let m = try await NF.openDialog(here)
        let rating = m.ratings[m.current!.url] ?? 0
        let view = m.viewMode
        _ = m.handleKey(try NF.digit1())
        _ = m.handleKey(try T5.key(5, "g"))
        try? await Task.sleep(for: .milliseconds(200))
        #expect((m.ratings[m.current!.url] ?? 0) == rating && m.viewMode == view)
        #expect(m.folderDialog != nil)
        #expect(m.handleKey(try NF.escape()))
        #expect(m.folderDialog == nil)
        #expect(try FV.tree(root) == before)
        #expect(m.canNewFolder)
    }

    @Test("什么时候灰：欢迎页、确认框开着、编辑中（NF-05、MN-17）；“文件”菜单的两项在“打开最近使用”下面，键 ⇧⌘N、⌃⌘N（NF-01）")
    func availability() async throws {
        let welcome = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        #expect(!welcome.canNewFolder && !welcome.canNewFolderWithSelection)
        welcome.requestNewFolder()
        #expect(welcome.folderDialog == nil)
        // 边栏右键菜单传了文件夹：欢迎页也能开（NF-03）
        welcome.requestNewFolder(in: URL(fileURLWithPath: NSTemporaryDirectory()))
        #expect(welcome.folderDialog != nil)
        welcome.cancelFolderDialog()
        let menu = welcome.fileMenu(.menuBarFile)
        #expect(menu.prefix(3).map(\.action) == [.newFolder, .newFolderWithSelection, nil])
        #expect(menu[0].title == String(localized: "新建文件夹…") && menu[1].title == String(localized: "用所选项新建文件夹…"))
        #expect(menu[0].shortcut == MenuShortcut(key: "n", command: true, shift: true))
        #expect(menu[1].shortcut == MenuShortcut(key: "n", command: true, control: true))
        #expect(!menu[0].enabled && !menu[1].enabled)
        // 右键菜单里没有这两项（MN-21）
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let m = try FV.model(here, [])
        #expect(m.fileMenu(.menuBarFile)[0].enabled)
        #expect(!m.fileMenu(.single).contains { $0.action == .newFolder || $0.action == .newFolderWithSelection })
        m.mainWindowIsKey = false
        #expect(!m.canNewFolder)
        m.mainWindowIsKey = true
        // 边栏右键菜单的入口：建在右键的那个文件夹里（NF-03）
        let other = try FV.folder(root, "李四")
        m.requestNewFolder(in: other)
        #expect(m.folderDialog.map { FV.same($0.parent, other) } == true)
        #expect(m.folderDialog?.placeName == "李四")
    }

    @Test("没有权限（chmod 555 的文件夹）：打开就说明 NF-T14，不能点、回车没有反应；磁盘上什么都没多（NF-19、NF-54）")
    func deniedUpFront() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "客户", [("aurora.jpg", "aurora.jpg")])
        #expect(chmod(here.path, 0o555) == 0)
        let before = try FV.tree(root)
        let m = try await NF.openDialog(here)
        #expect(m.folderDialog?.message == String(localized: "没有权限在“\("客户")”里新建文件夹。"))
        #expect(m.folderDialog?.canCreate == false)
        m.setFolderDialogName("精修")
        _ = m.handleKey(try NF.returnKey())
        try? await Task.sleep(for: .milliseconds(200))
        #expect(m.folderDialog != nil && m.folderCreateFailure == nil)
        #expect(try FV.tree(root) == before)
    }

    @Test("打开时能写、建的时候没有权限了：对话框关掉，提示框 NF-T16 + NF-T17，回车关掉；磁盘上什么都没多（NF-26）")
    func deniedOnCreate() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "客户", [("aurora.jpg", "aurora.jpg")])
        let m = try await NF.openDialog(here)
        m.setFolderDialogName("精修")
        #expect(chmod(here.path, 0o555) == 0)
        let before = try FV.tree(root)
        m.submitFolderDialog()
        #expect(await T5.waitFor { m.folderCreateFailure != nil })
        #expect(m.folderDialog == nil)
        #expect(m.folderCreateFailure?.title == String(localized: "没能建立“\("精修")”"))
        #expect(m.folderCreateFailure?.message == String(localized: "没有权限在“\("客户")”里新建文件夹。磁盘上什么都没有改。"))
        #expect(try FV.tree(root) == before)
        // 提示框开着：菜单灰、按键不起作用；回车、Esc 都是“好”
        #expect(!m.canNewFolder)
        #expect(m.handleKey(try NF.returnKey()))
        #expect(m.folderCreateFailure == nil && m.canNewFolder)
    }

    @Test("打开对话框之后别人建了同名的文件夹 / 文件：建的时候被拒绝，提示框说明，不覆盖、不合并，里面原有的东西不动（NF-50）")
    func raceDuplicate() async throws {
        for asFile in [false, true] {
            let root = try FV.root()
            defer { FV.cleanup(root) }
            let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
            let m = try await NF.openDialog(here)
            m.setFolderDialogName("精修")
            #expect(m.folderDialog?.canCreate == true)
            let theirs = here.appendingPathComponent("精修")
            if asFile {
                try Data("别人的文件".utf8).write(to: theirs)
            } else {
                try FV.folder(here, "精修", [("别人的.jpg", "IMG_2034.jpg")])
            }
            let before = try FV.tree(root)
            m.submitFolderDialog()
            #expect(await T5.waitFor { m.folderCreateFailure != nil })
            let reason = asFile ? String(localized: "这里已经有一个叫“\("精修")”的文件了。") : String(localized: "这里已经有一个叫“\("精修")”的文件夹了。")
            #expect(m.folderCreateFailure?.message == BrowserModel.otherReason(reason))
            #expect(try FV.tree(root) == before, "\(asFile)")
        }
    }

    @Test("磁盘满、网络盘断开（替身）：提示框写系统原因，磁盘上什么都没多（NF-26、NF-51）")
    func diskFull() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let before = try FV.tree(root)
        for (problem, reason) in [(FolderIOProblem.other(FolderIO.posixError(ENOSPC).localizedDescription), FolderIO.posixError(ENOSPC).localizedDescription),
                                  (.unreachable, FolderIO.posixError(ENOTCONN).localizedDescription)] {
            let m = try await NF.openDialog(here) { $0.folderCreator = { _, _ in .failure(.failed(problem)) } }
            m.setFolderDialogName("精修")
            m.submitFolderDialog()
            #expect(await T5.waitFor { m.folderCreateFailure != nil })
            #expect(m.folderCreateFailure?.message == BrowserModel.otherReason(reason))
            #expect(try FV.tree(root) == before)
        }
    }

    @Test("只读（替身）：打开就说明 NF-T13（写盘名），不能点，名字照常能改（NF-18）")
    func readOnlyStub() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "DCIM", [("aurora.jpg", "aurora.jpg")])
        let before = try FV.tree(root)
        let m = try await NF.openDialog(here) { m in
            m.folderProbe = { url in
                var p = FolderIO.probeLocation(url)
                p.volumeReadOnly = true
                p.writable = false
                p.volumeName = "EOS_DIGITAL"
                return p
            }
        }
        #expect(m.folderDialog?.message == String(localized: "“\("EOS_DIGITAL")”是只读的，不能在这里新建文件夹。"))
        m.setFolderDialogName("精修")
        #expect(m.folderDialog?.name == "精修" && m.folderDialog?.canCreate == false)
        m.submitFolderDialog()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(m.folderDialog != nil)
        #expect(try FV.tree(root) == before)
    }

    @Test("只读（真的只读磁盘映像）：探测认出只读，不能建；映像里什么都没多（NF-18）")
    func readOnlyDiskImage() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let image = root.appendingPathComponent("card.dmg")
        let mount = root.appendingPathComponent("mnt")
        func hdiutil(_ args: [String]) -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return -1 }
            p.waitUntilExit()
            return p.terminationStatus
        }
        guard hdiutil(["create", "-size", "2m", "-fs", "HFS+", "-volname", "EOS_DIGITAL", image.path]) == 0 else {
            Issue.record("hdiutil create 不能用，跳过真的只读映像")
            return
        }
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        guard hdiutil(["attach", "-readonly", "-nobrowse", "-mountpoint", mount.path, image.path]) == 0 else {
            Issue.record("hdiutil attach 不能用，跳过真的只读映像")
            return
        }
        defer { _ = hdiutil(["detach", mount.path, "-force"]) }
        let before = try FileManager.default.contentsOfDirectory(atPath: mount.path)
        let probe = FolderIO.probeLocation(mount)
        #expect(probe.volumeReadOnly && !probe.writable)
        let m = try FV.model(try FV.folder(root, "这里", [("aurora.jpg", "aurora.jpg")]), [])
        m.requestNewFolder(in: mount)
        #expect(await NF.probed(m))
        #expect(m.folderDialog?.locationProblem == .readOnly && m.folderDialog?.canCreate == false)
        // 就算绕过对话框直接 mkdir，系统也拒绝，映像里什么都没多
        if case .success = FolderIO.createFolder(named: "精修", in: mount) { Issue.record("只读映像上居然建成了") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: mount.path) == before)
    }

    @Test("建好后边栏：上一级读过就立刻插进去；边栏开着时展开上一级（NF-24）")
    func sidebarReveal() async throws {
        let disk = FakeSidebarDisk()
        disk.listings["/Users/t/Pictures"] = listed("b")
        let (sb, _) = makeSidebar(disk)
        let pictures = NodeID(root: SidebarRootID(kind: .favorite, key: "pictures"), path: "/Users/t/Pictures")
        // 没展开、没读过：展开并读这一层（读到的就有新文件夹）
        #expect(!sb.tree.isExpanded(pictures))
        disk.listings["/Users/t/Pictures"] = listed("a", "b")
        sb.expandParent(of: URL(fileURLWithPath: "/Users/t/Pictures/a"))
        await settle(sb)
        #expect(sb.tree.isExpanded(pictures))
        #expect(sb.tree.state(pictures) == .loaded(["/Users/t/Pictures/a", "/Users/t/Pictures/b"]))
        // 读过、展开着：只插进去，不重读
        let reads = disk.touched.count
        sb.folderCreated(URL(fileURLWithPath: "/Users/t/Pictures/c"))
        sb.expandParent(of: URL(fileURLWithPath: "/Users/t/Pictures/c"))
        await settle(sb)
        #expect(disk.touched.count == reads)
        #expect(sb.tree.state(pictures) == .loaded(["/Users/t/Pictures/a", "/Users/t/Pictures/b", "/Users/t/Pictures/c"]))
        // 新文件夹不高亮
        #expect(!sb.tree.rows().contains { $0.isCurrent && $0.name == "c" })
        // 刚建的文件夹没有子文件夹：当作读过、是空的，不画三角（SB-14，画板 525 ⑧）；没读过的 b 照旧画三角
        let c = NodeID(root: pictures.root, path: "/Users/t/Pictures/c")
        #expect(sb.tree.state(c) == .loaded([]))
        #expect(sb.tree.rows().first { $0.name == "c" }?.disclosure == SidebarRow.Disclosure.none)
        #expect(sb.tree.rows().first { $0.name == "b" }?.disclosure != SidebarRow.Disclosure.none)
    }
}
