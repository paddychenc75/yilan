import Foundation
import Testing
@testable import Yilan

// v0.8 常用文件夹：目标怎么算、动手之前的后台检查（技术方案第三部分 2.3、第 4 节「检查只看不写」；
// spec FV-48 至 FV-58、FV-116 至 FV-118、FV-120、FV-127）。
// 能真造出来的情况（文件占名、符号链接、替身、没有权限、不能写、当前文件夹不见了）在 /tmp 下真造；
// 卷只读、盘的最上层、网络盘连不上用注入的探针（FV.look）。每种检查前后整棵树（含文件夹自己的修改时间）不变

@Suite("常用文件夹：目标和后台检查", .serialized)
@MainActor
struct FavoriteCheckTests {
    // MARK: 目标（纯函数）

    @Test("目标按按键那一刻的当前文件夹算：里的是“当前 / 名字”，旁边的是“上一级 / 名字”，只算一层；固定的照旧（FV-50、FV-51）")
    func resolve() {
        let here = URL(fileURLWithPath: "/Volumes/卡/张三/底片", isDirectory: true)
        let zhang = URL(fileURLWithPath: "/Volumes/卡/张三", isDirectory: true)
        #expect(FavoriteTarget.resolve(FV.inside("精修"), current: here)
                == .relative(destination: here.appendingPathComponent("精修", isDirectory: true), parent: here.standardizedFileURL,
                             place: .inside, name: "精修"))
        let beside = FavoriteTarget.resolve(FV.beside("精修"), current: here)
        #expect(beside?.destination?.path == "/Volumes/卡/张三/精修")
        #expect(beside == .relative(destination: zhang.standardizedFileURL.appendingPathComponent("精修", isDirectory: true),
                                    parent: zhang.standardizedFileURL, place: .beside, name: "精修"))
        let fixed = URL(fileURLWithPath: "/Volumes/studio-nas/交付", isDirectory: true)
        #expect(FavoriteTarget.resolve(FV.fixed(fixed), current: here) == .fixed(fixed))
        #expect(FavoriteTarget.resolve(FV.fixed(fixed), current: nil) == .fixed(fixed))
        // 没有打开文件夹、相对位置没有名字：不送
        #expect(FavoriteTarget.resolve(FV.inside("精修"), current: nil) == nil)
        var unnamed = FV.inside("精修")
        unnamed.relativeName = nil
        #expect(FavoriteTarget.resolve(unnamed, current: here) == nil)
    }

    @Test("正在看的就是目标：里的、旁边的都算；名字按 Unicode 规范化后、不分大小写比（FV-53、FV-120）")
    func alreadyHere() {
        let jingxiu = URL(fileURLWithPath: "/Users/x/张三/精修", isDirectory: true)
        #expect(FavoriteTarget.resolve(FV.inside("精修"), current: jingxiu) == .alreadyHere(name: "精修"))
        #expect(FavoriteTarget.resolve(FV.beside("精修"), current: jingxiu) == .alreadyHere(name: "精修"))
        #expect(FavoriteTarget.resolve(FV.inside("retouch"), current: URL(fileURLWithPath: "/a/Retouch")) == .alreadyHere(name: "retouch"))
        // 文件夹名是 NFD 写法（访达、相机常见），设置里是 NFC
        #expect(FavoriteTarget.resolve(FV.inside("Café"), current: URL(fileURLWithPath: "/a/Cafe\u{301}")) == .alreadyHere(name: "Café"))
        #expect(FavoriteTarget.resolve(FV.inside("精修"), current: URL(fileURLWithPath: "/a/精修 2"))?.destination?.path == "/a/精修 2/精修")
    }

    // MARK: 检查（真造的情况）

    private func checked(_ slot: FavoriteFolder, at here: URL, look: FavoriteFolders.Look = .live) throws -> FavoriteCheck {
        let target = try #require(FavoriteTarget.resolve(slot, current: here))
        return FavoriteFolders.check(slot, target: target, current: here, look: look)
    }

    @Test("只看不写：可以建、①已有能写、⑤已有不能写、②文件 / 符号链接 / 访达替身占着名字、④没有权限；每种检查前后整棵树不变（FV-56、第 4 节）")
    func realCases() throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let other = try FV.folder(root, "别处")
        let dest = here.appendingPathComponent("精修", isDirectory: true)
        func expectUnchanged(_ slot: FavoriteFolder, _ expected: FavoriteCheck, _ label: String) throws {
            let before = try FV.tree(root)
            #expect(try checked(slot, at: here) == expected, "\(label)")
            #expect(try FV.tree(root) == before, "\(label)：检查不能留下任何东西")
        }
        try expectUnchanged(FV.inside("精修"), .willCreate, "没有、能建")
        try expectUnchanged(FV.beside("精修"), .willCreate, "旁边的没有、能建")
        // ① 已有、是文件夹、能写
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
        try expectUnchanged(FV.inside("精修"), .ready, "已有能写")
        // ⑤ 已有不能写
        #expect(chmod(dest.path, 0o555) == 0)
        try expectUnchanged(FV.inside("精修"), .notWritable, "已有不能写")
        _ = chmod(dest.path, 0o755)
        try FileManager.default.removeItem(at: dest)
        // ② 普通文件占着名字
        try Data("不是文件夹".utf8).write(to: dest)
        try expectUnchanged(FV.inside("精修"), .occupied(parent: "张三"), "文件占名")
        try FileManager.default.removeItem(at: dest)
        // ② 指向文件夹的符号链接也算文件，不跟进去（FV-56 ②、S21）
        try FileManager.default.createSymbolicLink(at: dest, withDestinationURL: other)
        try expectUnchanged(FV.inside("精修"), .occupied(parent: "张三"), "符号链接")
        try FileManager.default.removeItem(at: dest)
        // ② 访达替身（实验 X21：用 writeBookmarkData 造）
        let bookmark = try other.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
        try URL.writeBookmarkData(bookmark, to: dest)
        try expectUnchanged(FV.inside("精修"), .occupied(parent: "张三"), "访达替身")
        try FileManager.default.removeItem(at: dest)
        // ④ 要建的地方没有写入权限：里的看当前文件夹，旁边的看上一级
        #expect(chmod(here.path, 0o555) == 0)
        try expectUnchanged(FV.inside("精修"), .noPermission(parent: "张三"), "当前文件夹不能写")
        _ = chmod(here.path, 0o755)
        #expect(chmod(root.path, 0o555) == 0)
        try expectUnchanged(FV.beside("精修"), .noPermission(parent: root.lastPathComponent), "上一级不能写")
        _ = chmod(root.path, 0o755)
        #expect(!FV.exists(dest) && !FV.exists(root.appendingPathComponent("精修")))
    }

    @Test("在个人文件夹（~）用“当前文件夹旁边的”：要建在 /Users 里，没有权限，什么都不建（FV-116）")
    func besideHome() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let name = "yilan-fv-\(UUID().uuidString)"
        let result = try checked(FV.beside(name), at: home)
        // 提示里写显示的名字（中文界面“/Users”写“用户”，SB-221）
        #expect(result == .noPermission(parent: FolderDisplayName.name(of: home.deletingLastPathComponent())))
        #expect(!FV.exists(home.deletingLastPathComponent().appendingPathComponent(name)))
    }

    @Test("旁边的、当前文件夹是盘的最上层：启动盘的“/”和存储卡（注入）都不送；里的照常（FV-52）")
    func topLevel() throws {
        guard case .topLevel = try checked(FV.beside("精修"), at: URL(fileURLWithPath: "/")) else {
            Issue.record("“/”旁边应当不送")
            return
        }
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let card = try FV.folder(root, "EOS_DIGITAL")
        let look = FV.look { url, facts in
            if FV.same(url, card) { facts.isVolumeRoot = true; facts.volumeName = "EOS_DIGITAL" }
        }
        let before = try FV.tree(root)
        #expect(try checked(FV.beside("精修"), at: card, look: look) == .topLevel(volume: "EOS_DIGITAL"))
        #expect(try checked(FV.inside("精修"), at: card, look: look) == .willCreate)
        #expect(try FV.tree(root) == before)
    }

    @Test("要建的地方所在的盘只读（写保护的卡，注入）：③，写盘名；已有的文件夹在只读盘上是 ⑤（FV-56 ③）")
    func readOnlyVolume() throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "DCIM")
        let look = FV.look { url, facts in
            if url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path) {
                facts.volumeReadOnly = true
                facts.writable = false
                facts.volumeName = "EOS_DIGITAL"
            }
        }
        let before = try FV.tree(root)
        #expect(try checked(FV.inside("精修"), at: here, look: look) == .readOnlyVolume(volume: "EOS_DIGITAL"))
        #expect(try checked(FV.beside("精修"), at: here, look: look) == .readOnlyVolume(volume: "EOS_DIGITAL"))
        #expect(try FV.tree(root) == before)
        try FileManager.default.createDirectory(at: here.appendingPathComponent("精修"), withIntermediateDirectories: false)
        let withFolder = try FV.tree(root)
        #expect(try checked(FV.inside("精修"), at: here, look: look) == .notWritable)
        #expect(try FV.tree(root) == withFolder)
    }

    @Test("当前文件夹不见了（FV-118）；当前文件夹所在的网络盘连不上（注入，FV-58）")
    func missingAndUnreachable() throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let gone = root.appendingPathComponent("挪走了", isDirectory: true)
        #expect(try checked(FV.inside("精修"), at: gone) == .currentMissing)
        #expect(try checked(FV.beside("精修"), at: gone) == .currentMissing)
        let here = try FV.folder(root, "交付")
        let look = FV.look { url, facts in
            if FV.same(url, here) { facts = FavoritePathFacts(kind: .absent(.unreachable), volumeName: "studio-nas") }
        }
        #expect(try checked(FV.inside("精修"), at: here, look: look) == .unreachable(volume: "studio-nas"))
        #expect(!FV.exists(gone))
    }

    @Test("固定的文件夹：在 → 能送（只读的也往下走，FV-122）；不在 → 和 0.7 一样（FV-55）")
    func fixedFolder() throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "src")
        let fixed = try FV.folder(root, "交付")
        #expect(try checked(FV.fixed(fixed), at: here) == .ready)
        #expect(try checked(FV.fixed(root.appendingPathComponent("不在")), at: here) == .fixedMissing)
        #expect(!FV.exists(root.appendingPathComponent("不在")))
    }

    // MARK: 按键时（模型）

    @Test("按 ⌥1 检查不过：深色警告条，文字逐字照规格，4 秒；什么都不建、照片不动、当前这一张不变（FV-52、FV-56、FV-58、FV-118）")
    func toasts() async throws {
        struct Case {
            let label: String
            let slot: FavoriteFolder
            let prepare: (URL, URL) throws -> Void
            let look: (URL) -> FavoriteFolders.Look
            let text: String
        }
        let cases: [Case] = [
            Case(label: "只读的卡", slot: FV.inside("精修"), prepare: { _, _ in },
                 look: { root in FV.look { url, f in
                     if url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path) { f.volumeReadOnly = true; f.writable = false; f.volumeName = "EOS_DIGITAL" }
                 } },
                 text: String(localized: "“\("EOS_DIGITAL")”是只读的，没有建“\("精修")”，什么都没动。")),
            Case(label: "盘的最上层", slot: FV.beside("精修"), prepare: { _, _ in },
                 look: { root in FV.look { url, f in
                     if FV.same(url, root.appendingPathComponent("张三")) { f.isVolumeRoot = true; f.volumeName = "EOS_DIGITAL" }
                 } },
                 text: String(localized: "“\("EOS_DIGITAL")”已经是盘的最上层，旁边没有地方放“\("精修")”，什么都没动。")),
            Case(label: "连不上", slot: FV.inside("精修"), prepare: { _, _ in },
                 look: { root in FV.look { url, f in
                     if FV.same(url, root.appendingPathComponent("张三")) { f = FavoritePathFacts(kind: .absent(.unreachable), volumeName: "studio-nas") }
                 } },
                 text: String(localized: "“\("studio-nas")”现在连不上，什么都没动。")),
            Case(label: "文件占名", slot: FV.inside("精修"), prepare: { _, here in try Data("x".utf8).write(to: here.appendingPathComponent("精修")) },
                 look: { _ in .live },
                 text: String(localized: "“\("张三")”里已经有一个叫“\("精修")”的文件，不是文件夹，什么都没动。")),
            Case(label: "没有权限建", slot: FV.beside("精修"), prepare: { root, _ in #expect(chmod(root.path, 0o555) == 0) },
                 look: { _ in .live },
                 text: String(localized: "没有权限在“\("ROOT")”里建“\("精修")”，什么都没动。")),
            Case(label: "已有不能写", slot: FV.inside("精修"), prepare: { _, here in
                     let dest = here.appendingPathComponent("精修")
                     try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false)
                     #expect(chmod(dest.path, 0o555) == 0)
                 },
                 look: { _ in .live },
                 text: String(localized: "没有权限写入“\("精修")”，什么都没动。")),
        ]
        for c in cases {
            let root = try FV.root()
            defer { FV.cleanup(root) }
            let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
            let m = try FV.model(here, [c.slot])
            try c.prepare(root, here)
            m.favoriteLook = c.look(root)
            let before = try FV.tree(root)
            #expect(m.handleKey(try FV.optionDigit(0)), "\(c.label)")
            #expect(await FV.settle(m), "\(c.label)")
            #expect(m.toast?.text == c.text.replacingOccurrences(of: "ROOT", with: root.lastPathComponent), "\(c.label)")
            #expect(m.toast?.tone == .warning && m.toast?.solid == true && m.toast?.note == nil, "\(c.label)")
            #expect(try FV.tree(root) == before, "\(c.label)：什么都不能动")
            #expect(m.current?.name == "aurora.jpg", "\(c.label)")
            _ = chmod(root.path, 0o755)
        }
    }

    @Test("当前文件夹在按键之前被删了：“找不到当前文件夹，什么都没动。”，什么都不建（FV-118）")
    func currentGoneOnKey() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let m = try FV.model(here, [FV.inside("精修"), FV.beside("精修")])
        let away = root.appendingPathComponent("挪走了")
        try FileManager.default.moveItem(at: here, to: away)
        let before = try FV.tree(root)
        for n in 0..<2 {
            m.hideToast()
            #expect(m.handleKey(try FV.optionDigit(n)))
            #expect(await FV.settle(m))
            #expect(m.toast?.text == String(localized: "找不到当前文件夹，什么都没动。"))
        }
        #expect(try FV.tree(root) == before && !FV.exists(here))
    }

    @Test("检查在后台、不占 trashBusy：期间再按没有反应（不叠出第二次），能 ⌘Z 上一次移动；检查完照常送按键那一刻的那一张（FV-50、FV-57、FV-124）")
    func checkDoesNotBlock() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("harbor_night.png", "harbor_night.png"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let fixed = try FV.folder(root, "不要")
        let m = try FV.model(here, [FV.inside("精修"), FV.fixed(fixed)])
        // 先 ⌥2 移走第一张（快）
        #expect(m.handleKey(try FV.optionDigit(1)))
        #expect(await FV.settle(m))
        #expect(FV.listing(fixed) == ["aurora.jpg"] && m.current?.name == "harbor_night.png")
        m.hideToast()
        // ⌥1 的检查慢 1 秒
        let calls = FVCounter()
        m.favoriteLook = FavoriteFolders.Look(facts: { url in
            if FV.same(url, here) { calls.add(); Thread.sleep(forTimeInterval: 1) }
            return FavoriteFolders.liveFacts(url)
        })
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(m.favoriteSending && !m.trashBusy && m.canTransfer)
        // 期间再按：没有反应
        #expect(m.handleKey(try FV.optionDigit(0)))
        // 期间翻到别的照片：送的仍是按键那一刻的
        m.next()
        #expect(m.current?.name == "IMG_2034.jpg")
        // 期间 ⌘Z：上一次的移动照常撤回
        await m.undoLast()
        #expect(FV.listing(fixed).isEmpty && FV.exists(here.appendingPathComponent("aurora.jpg")))
        #expect(await FV.settle(m))
        #expect(calls.count == 1)
        #expect(FV.listing(here.appendingPathComponent("精修")) == ["harbor_night.png"])
    }

    @Test("检查期间主窗口换了文件夹：这一次什么都不做，不建、不送、不提示（FV-127）")
    func switchedDuringCheck() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let zhang = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let li = try FV.folder(root, "李四", [("IMG_2034.jpg", "IMG_2034.jpg")])
        let m = try FV.model(zhang, [FV.inside("精修"), FV.beside("精修")])
        m.favoriteLook = FavoriteFolders.Look(facts: { url in
            if FV.same(url, zhang) { Thread.sleep(forTimeInterval: 0.6) }
            return FavoriteFolders.liveFacts(url)
        })
        let before = try FV.tree(root)
        for n in 0..<2 {
            if m.folderURL.map({ FV.same($0, li) }) == true { try FV.switchTo(m, zhang) }
            #expect(m.handleKey(try FV.optionDigit(n)))
            #expect(m.favoriteSending)
            try FV.switchTo(m, li)
            #expect(await T5.waitFor { !m.favoriteSending })
            await FV.idle()
            #expect(m.toast == nil && !m.trashBusy)
            #expect(try FV.tree(root) == before)
        }
    }

    // MARK: v0.8 RV-08：检查回来时再判断一次

    /// 检查要慢一点：期间测试改状态
    private func slowLook(_ here: URL, seconds: Double = 0.6) -> FavoriteFolders.Look {
        FavoriteFolders.Look(facts: { url in
            if FV.same(url, here) { Thread.sleep(forTimeInterval: seconds) }
            return FavoriteFolders.liveFacts(url)
        })
    }

    enum Opened: String, CaseIterable, CustomTestStringConvertible {
        case deleteConfirm, newFolderDialog, edit
        var testDescription: String { rawValue }
    }

    @Test("RV-08：检查期间开了删除确认框、新建文件夹对话框、进了编辑：检查回来这一次不送，什么都不动、不提示（同 FV-127）",
          arguments: Opened.allCases)
    func openedDuringCheck(_ opened: Opened) async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let m = try FV.model(here, [FV.inside("精修")])
        if opened == .edit {
            for _ in 0..<500 where !(m.canEditCurrent && m.displayed != nil) { try await Task.sleep(for: .milliseconds(10)) }
        }
        m.favoriteLook = slowLook(here)
        let before = try FV.tree(root)
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(m.favoriteSending)
        switch opened {
        case .deleteConfirm: m.pendingDelete = m.current
        case .newFolderDialog: m.openFolderDialog(.plain, parent: here)
        case .edit:
            m.enterEdit()
            try #require(m.edit != nil)
        }
        #expect(await T5.waitFor { !m.favoriteSending })
        await FV.idle()
        #expect(m.toast == nil && !m.trashBusy && !m.batchRunning && m.pendingFavoriteTransfer == nil)
        #expect(try FV.tree(root) == before)
        switch opened {
        case .deleteConfirm: #expect(m.pendingDelete != nil)
        case .newFolderDialog: #expect(m.folderDialog != nil)
        case .edit: #expect(m.edit != nil); m.cancelEdit()
        }
    }

    @Test("RV-08：检查回来时正好有删除在进行：等它做完再送，不悄悄作废；等的期间常用文件夹项一直是灰的、再按没有反应；送的是按键那一刻那一张，原件逐字节进去")
    func waitsForDelete() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let original = try FV.snapshot(here)
        let m = try FV.model(here, [FV.inside("精修")])
        m.favoriteLook = slowLook(here, seconds: 0.3)
        let sent = try #require(m.current)
        #expect(m.handleKey(try FV.optionDigit(0)))
        // 删除（或撤销、保存）在检查回来之前开始、回来之后还没完
        m.trashBusy = true
        try await Task.sleep(for: .milliseconds(700))
        #expect(m.favoriteSending, "等删除做完期间一直占着")
        #expect(!m.favoriteMenuItems(.menuBarFile).contains { $0.enabled })
        #expect(FV.listing(here.appendingPathComponent("精修")).isEmpty && !FV.exists(here.appendingPathComponent("精修")))
        m.trashBusy = false
        #expect(await FV.settle(m))
        let jx = here.appendingPathComponent("精修")
        #expect(FV.listing(jx) == [sent.name])
        #expect(try FV.snapshot(jx)[sent.name] == original[sent.name])
        // 撤销照常：回到原处、空了的“精修”删掉
        await m.undoLast()
        #expect(try FV.snapshot(here) == original && !FV.exists(jx))
    }

    @Test("RV-08：等删除的期间那一张被删掉了：不送它，什么都不建")
    func deletedWhileWaiting() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let m = try FV.model(here, [FV.inside("精修")])
        m.favoriteLook = slowLook(here, seconds: 0.3)
        let sent = try #require(m.current)
        #expect(m.handleKey(try FV.optionDigit(0)))
        m.trashBusy = true
        try await Task.sleep(for: .milliseconds(500))
        // 模拟删除做完：列表里没有它了
        m.replaceFiles(m.allItems.filter { $0.url != sent.url }, showing: nil)
        m.trashBusy = false
        #expect(await T5.waitFor { !m.favoriteSending })
        await FV.idle()
        #expect(!FV.exists(here.appendingPathComponent("精修")))
        #expect(FV.exists(sent.url))
    }

    @Test("RV-08：favoriteSending 是被观察的（菜单项跟着变灰、变亮，FV-85）")
    func sendingIsObserved() throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let m = try FV.model(here, [FV.inside("精修")])
        let changed = FVFlag()
        withObservationTracking { _ = m.favoriteSending } onChange: { changed.set() }
        m.favoriteSending = true
        #expect(changed.isSet)
        m.favoriteSending = false
    }

    // MARK: v0.8 RV-10：当前文件夹的最后一级是符号链接

    /// 当前文件夹的路径是链接本身（从访达、最近使用打开链接时就是这样），里面的照片按链接指向的文件夹列
    private func openThroughLink(_ m: BrowserModel, link: URL, real: URL) throws {
        let items = try FolderScanner.scan(folder: real)
        m.apply(FolderScanner.Result(folder: link, items: items, initialIndex: items.isEmpty ? nil : 0,
                                     sidecars: SidecarIndex.scan(folder: real, media: items)))
        #expect(FV.same(try #require(m.folderURL), link))
    }

    @Test("RV-10：当前文件夹是指向文件夹的符号链接：“里的”能找到、能建、送进链接指向的那个文件夹；“旁边的”上一级是链接也照样；目标本身是链接仍算占着（FV-56 ②）")
    func currentFolderIsSymlink() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let real = try FV.folder(root, "真的", [("aurora.jpg", "aurora.jpg")])
        let link = root.appendingPathComponent("链接", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let inside = FavoriteTarget.resolve(FV.inside("精修"), current: link)!
        #expect(FavoriteFolders.check(FV.inside("精修"), target: inside, current: link) == .willCreate)
        // 上一级是链接：“旁边的”要建在链接指向的那个文件夹里
        let sub = try FV.folder(root, "真的/底片", [("IMG_2034.jpg", "IMG_2034.jpg")])
        _ = sub
        let viaLink = link.appendingPathComponent("底片", isDirectory: true)
        let beside = FavoriteTarget.resolve(FV.beside("精修"), current: viaLink)!
        #expect(FavoriteFolders.check(FV.beside("精修"), target: beside, current: viaLink) == .willCreate)
        // 目标本身是指向文件夹的链接：照旧算文件占着
        try FileManager.default.createSymbolicLink(at: real.appendingPathComponent("精修"), withDestinationURL: sub)
        #expect(FavoriteFolders.check(FV.inside("精修"), target: inside, current: link) == .occupied(parent: FavoriteFolders.displayName(link.standardizedFileURL)))
        try FileManager.default.removeItem(at: real.appendingPathComponent("精修"))
        // 链接断了：找不到当前文件夹
        let broken = root.appendingPathComponent("断了", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: broken, withDestinationURL: root.appendingPathComponent("没有"))
        let brokenTarget = FavoriteTarget.resolve(FV.inside("精修"), current: broken)!
        #expect(FavoriteFolders.check(FV.inside("精修"), target: brokenTarget, current: broken) == .currentMissing)
        // 整个送一次：当前文件夹记的是链接的路径，按 ⌥1 复制进“真的 / 精修”，原件不动
        let m = try FV.model(real, [FV.inside("精修", .copy)])
        try openThroughLink(m, link: link, real: real)
        let original = try FV.snapshot(real)
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(FV.listing(real.appendingPathComponent("精修")) == ["aurora.jpg"])
        #expect(try FV.snapshot(real) == original)
    }

    @Test("RV-10：新建文件夹对话框建在符号链接指向的文件夹里：能查重名、能写（不再当成“不是文件夹”跳过检查）")
    func newFolderProbeFollowsLink() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let real = try FV.folder(root, "真的", [("aurora.jpg", "aurora.jpg")])
        _ = try FV.folder(root, "真的/\(FolderName.baseName)")
        let link = root.appendingPathComponent("链接", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let probe = FolderIO.probeLocation(link, followLink: true)
        #expect(probe.exists && probe.isDirectory && probe.writable)
        #expect(probe.childFolders == [FolderName.baseName] && probe.childFiles == ["aurora.jpg"])
        // 不跟随时照旧（实验 X21：链接本身不是文件夹）
        #expect(!FolderIO.probeLocation(link).isDirectory)
        let m = try FV.model(real, [])
        try openThroughLink(m, link: link, real: real)
        m.openFolderDialog(.plain, parent: link)
        #expect(await T5.waitFor { m.folderDialog?.probe != nil })
        #expect(m.folderDialog?.probe?.childFolders == [FolderName.baseName])
        #expect(m.folderDialog?.name != FolderName.baseName)
        m.cancelFolderDialog()
    }
}
