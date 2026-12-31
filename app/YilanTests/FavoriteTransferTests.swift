import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 D4-1 送到常用文件夹（技术方案第五部分 3.6、第 5 节、第 7 节 FavoriteTransferTests；spec TF-20 至 TF-98、KB-07、KB-26、MN-03 至 MN-06）：
// ⌥1–⌥3 和菜单项走 performTransfer（origin: .favorite）；动手之前的几道检查；超过 20 项的确认框；菜单项。
// 会动文件的测试只在 /tmp 下新建的文件夹（样例的副本）里做；每条都比较内容和修改时间（T5.snapshot）

/// /tmp 下的一个新文件夹（名字就是 label，放在 /tmp/yilan-fav-UUID/ 里），里面放样例的副本：[(新名字, 样例名)]
private func tmpFolder(_ label: String, _ files: [(String, String)] = []) throws -> URL {
    let dir = URL(fileURLWithPath: "/tmp/yilan-fav-\(UUID().uuidString)/\(label)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (name, source) in files {
        try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(source), to: dir.appendingPathComponent(name))
    }
    return dir
}

/// n 个 JPEG（aurora.jpg 的副本，名字 p01.jpg …）
private func jpegs(_ n: Int, prefix: String = "p") -> [(String, String)] {
    (1...n).map { (String(format: "\(prefix)%02d.jpg", $0), "aurora.jpg") }
}

private func listing(_ folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { !$0.hasPrefix(".") }.sorted()
}

private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

private func cleanup(_ dirs: URL...) {
    for dir in dirs {
        unlockAll(dir)
        try? FileManager.default.removeItem(at: dir)
        let parent = dir.deletingLastPathComponent()
        if parent.lastPathComponent.hasPrefix("yilan-fav-") { try? FileManager.default.removeItem(at: parent) }
    }
}

/// ⌥1、⌥2、⌥3（n 从 0 数）；keypad 是小键盘的 1、2、3（KB-26）
private func optionDigit(_ n: Int, keypad: Bool = false, isRepeat: Bool = false) throws -> NSEvent {
    var flags: NSEvent.ModifierFlags = [.option]
    if keypad { flags.insert(.numericPad) }
    return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                         characters: keypad ? "\(n + 1)" : ["¡", "™", "£"][n], charactersIgnoringModifiers: "\(n + 1)",
                                         isARepeat: isRepeat, keyCode: (keypad ? [83, 84, 85] : [18, 19, 20])[n]))
}

@MainActor
private func model(_ dir: URL, favorites: [URL], settings: AppSettings = T5.settings(), grid: Bool = false) throws -> BrowserModel {
    settings.favoriteFolders = favorites.map(FavoriteFolder.init(url:))
    let m = try T5.model(dir, settings: settings)
    if grid { m.setViewMode(.grid) }
    return m
}

/// 等这一次送走做完（出了提示条，没有在占用、没有在进行）
@MainActor
@discardableResult
private func settle(_ m: BrowserModel) async -> Bool {
    await T5.waitFor { m.toast != nil && !m.trashBusy && !m.batchRunning }
}

/// 不该有反应的情况：等一会儿，什么都没发生
@MainActor
private func idle() async { try? await Task.sleep(for: .milliseconds(300)) }

/// 选文件夹的面板有没有被叫出来
@MainActor
private final class ChooserSpy {
    var called = false
}

@Suite("送到常用文件夹：⌥1–⌥3 和菜单（D4-1）", .serialized)
@MainActor
struct FavoriteTransferTests {
    @Test("大图里按 ⌥1：当前这一张移到第一个常用文件夹、显示下一张、不弹面板、不改「上次的文件夹」；⌘Z 回原位、逐字节相同（TF1 验收第一条，TF-22、TF-25、TF-37、TF-40、TF-41、TF-92）")
    func optionOneMovesAndUndo() async throws {
        let dir = try tmpFolder("src", [("aurora.jpg", "aurora.jpg"), ("harbor_night.png", "harbor_night.png"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let dest = try tmpFolder("精选")
        defer { cleanup(dir, dest) }
        let before = try T5.snapshot(dir)
        let m = try model(dir, favorites: [dest])
        let spy = ChooserSpy()
        m.transferFolderChooser = { _, _ in spy.called = true; return nil }
        #expect(m.current?.name == "aurora.jpg")
        #expect(m.handleKey(try optionDigit(0)))
        #expect(await settle(m))
        #expect(try listing(dest) == ["aurora.jpg"])
        #expect(!exists(dir.appendingPathComponent("aurora.jpg")))
        #expect(m.current?.name == "harbor_night.png")
        #expect(!spy.called && m.settings.lastTransferFolder == nil)
        #expect(m.toast?.text == OpSummary.moved(units: 1, files: 1, folder: dest.lastPathComponent, origin: .favorite))
        #expect(m.toast?.action == .undo && m.pendingFavoriteTransfer == nil)
        await m.undoLast()
        #expect(try T5.snapshot(dir) == before)
        #expect(try listing(dest).isEmpty)
        #expect(m.current?.name == "aurora.jpg")
    }

    @Test("小键盘的 ⌥1、⌥2 也算（KB-26）；按住不放的重复不再送（TF-33）")
    func keypadAndRepeat() async throws {
        let dir = try tmpFolder("src", [("aurora.jpg", "aurora.jpg"), ("harbor_night.png", "harbor_night.png"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let a = try tmpFolder("a"), b = try tmpFolder("b")
        defer { cleanup(dir, a, b) }
        let m = try model(dir, favorites: [a, b])
        // 重复：吞掉、不动
        #expect(m.handleKey(try optionDigit(0, isRepeat: true)))
        await idle()
        #expect(try listing(a).isEmpty && m.toast == nil)
        #expect(m.handleKey(try optionDigit(1, keypad: true)))
        #expect(await settle(m))
        #expect(try listing(b) == ["aurora.jpg"])
    }

    @Test("没设第 N 个：提示条「还没有设第 2 个常用文件夹 · 打开设置」，文件不动（TF-30、TF-31）；一个都没设时也一样")
    func unset() async throws {
        let dir = try tmpFolder("src", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let a = try tmpFolder("a")
        defer { cleanup(dir, a) }
        let before = try T5.snapshot(dir)
        let m = try model(dir, favorites: [a])
        #expect(m.handleKey(try optionDigit(1)))
        #expect(m.toast?.text == String(localized: "还没有设第 \(2) 个常用文件夹"))
        #expect(m.toast?.action == .openSettings && m.toast?.detail == String(localized: "打开设置"))
        let none = try model(dir, favorites: [])
        #expect(none.handleKey(try optionDigit(2)))
        #expect(none.toast?.text == String(localized: "还没有设第 \(3) 个常用文件夹"))
        await idle()
        #expect(try T5.snapshot(dir) == before && listing(a).isEmpty)
    }

    @Test("常用文件夹不在：深色警告条 +「打开设置」；源目录逐字节不变，目标路径没有被建出来；复制时说「没有复制」（TF1 验收第二条，TF-77、TF-78、TF-98）")
    func missingFolder() async throws {
        let dir = try tmpFolder("src", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let gone = URL(fileURLWithPath: "/tmp/yilan-fav-gone-\(UUID().uuidString)/待修", isDirectory: true)
        defer { cleanup(dir) }
        let before = try T5.snapshot(dir)
        let m = try model(dir, favorites: [gone])
        #expect(m.handleKey(try optionDigit(0)))
        #expect(await settle(m))
        // v0.7 CW-65 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "找不到常用文件夹“\("待修")”，文件没有移动。它所在的磁盘可能没有接上。"))
        #expect(m.toast?.tone == .warning && m.toast?.solid == true && m.toast?.action == .openSettings)
        #expect(!exists(gone) && !exists(gone.deletingLastPathComponent()))
        #expect(m.current?.name == "aurora.jpg")
        m.hideToast()
        m.perform(.copyToFavorite(0))
        #expect(await settle(m))
        // v0.7 CW-65 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "找不到常用文件夹“\("待修")”，文件没有复制。它所在的磁盘可能没有接上。"))
        #expect(try T5.snapshot(dir) == before && !exists(gone))
    }

    @Test("同名的另一块盘：路径在、但卷标识和添加时记的不同，按 ⌥1 出 TF-77 警告条，文件不动（D4-1 审查修正第 1 条）")
    func otherVolumeSamePath() async throws {
        let dir = try tmpFolder("src", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let a = try tmpFolder("精选")
        defer { cleanup(dir, a) }
        let before = try T5.snapshot(dir)
        // 设置里存的是「这个路径，在另一块卷上」：路径现在指到的是 /tmp 所在的卷
        let (defaults, _) = T5.suite()
        defaults.set(Data(#"[{"path":"\#(a.path)","volume":"00000000-0000-0000-0000-0000000000AA"}]"#.utf8), forKey: AppSettings.Key.favoriteFolders)
        let m = try T5.model(dir, settings: AppSettings(defaults: defaults))
        #expect(m.handleKey(try optionDigit(0)))
        #expect(await settle(m))
        // v0.7 CW-65 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "找不到常用文件夹“\("精选")”，文件没有移动。它所在的磁盘可能没有接上。"))
        #expect(try T5.snapshot(dir) == before && listing(a).isEmpty)
    }

    @Test("超过 20 项的确认框开着时常用文件夹不见了（拔了盘）：点「移动」后再查一次，出 TF-77 警告条，什么都不动（D4-1 审查修正第 2 条）")
    func goneWhileConfirming() async throws {
        let dir = try tmpFolder("src", jpegs(21))
        let a = try tmpFolder("精选")
        let away = a.deletingLastPathComponent().appendingPathComponent("挪走了", isDirectory: true)
        defer { cleanup(dir, a, away) }
        let before = try T5.snapshot(dir)
        let m = try model(dir, favorites: [a], grid: true)
        m.selectAllInGrid()
        m.perform(.moveToFavorite(0))
        #expect(await T5.waitFor { m.pendingFavoriteTransfer != nil })
        // 框开着时文件夹被挪走（相当于盘被拔掉）
        try FileManager.default.moveItem(at: a, to: away)
        m.answerFavoriteConfirm(true)
        #expect(await settle(m))
        // v0.7 CW-65 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "找不到常用文件夹“\("精选")”，文件没有移动。它所在的磁盘可能没有接上。"))
        #expect(m.toast?.tone == .warning && m.toast?.action == .openSettings)
        #expect(try T5.snapshot(dir) == before && listing(away).isEmpty && !exists(a))
        #expect(m.grid.selection.count == 21)
        // 复制也一样，说「没有复制」
        m.hideToast()
        m.perform(.copyToFavorite(0))
        #expect(await settle(m))
        // v0.7 CW-65 文案统一，负责人 2026-12-08 同意
        #expect(m.toast?.text == String(localized: "找不到常用文件夹“\("精选")”，文件没有复制。它所在的磁盘可能没有接上。"))
        #expect(m.pendingFavoriteTransfer == nil)
    }

    @Test("受保护的：按 ⌥1 出小锁警告条、不移动（TF-28）；菜单里「移动到」是灰的、悬停写原因，「复制到」照常（TF-27、MN-05）")
    func protectedItem() async throws {
        let dir = try tmpFolder("src", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let a = try tmpFolder("a")
        defer { cleanup(dir, a) }
        try lockFile(dir.appendingPathComponent("aurora.jpg"))
        let m = try model(dir, favorites: [a])
        #expect(await T5.waitFor { m.protectedURLs.count == 1 })
        #expect(m.handleKey(try optionDigit(0)))
        #expect(m.toast?.symbol == "lock" && m.toast?.text == m.moveProtectedHint && m.toast?.tone == .warning)
        await idle()
        #expect(try listing(a).isEmpty)
        let items = m.favoriteMenuItems(.single)
        #expect(items.map(\.enabled) == [false, true])
        #expect(items[0].help == m.moveProtectedHint && items[1].help == nil)
    }

    @Test("筛选面板开着、速查表开着时按 ⌥1 没有反应（TF-35、KH-14）；移到它本来就在的文件夹：提示「已经在这个文件夹里」（TF-51）")
    func blockedAndSameFolder() async throws {
        let dir = try tmpFolder("src", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let a = try tmpFolder("a")
        defer { cleanup(dir, a) }
        let before = try T5.snapshot(dir)
        let m = try model(dir, favorites: [a, dir])
        m.toggleFilterPanel()
        #expect(m.filterPanelOpen)
        #expect(m.handleKey(try optionDigit(0)))
        m.toggleFilterPanel()
        m.toggleCheatSheet()
        #expect(m.cheatSheetOpen)
        #expect(m.handleKey(try optionDigit(0)))
        m.closeCheatSheet()
        await idle()
        #expect(try listing(a).isEmpty && m.toast == nil)
        #expect(m.handleKey(try optionDigit(1)))
        #expect(await settle(m))
        #expect(m.toast?.text == String(localized: "这些文件已经在这个文件夹里"))
        #expect(try T5.snapshot(dir) == before && m.pendingFavoriteTransfer == nil)
    }

    @Test("重名：绝不覆盖、加序号，移动的提示条多半句「其中 1 项重名，已加序号」（TF-80、TF-82）；括号接在整句最后")
    func renamed() async throws {
        let dir = try tmpFolder("src", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let a = try tmpFolder("a", [("aurora.jpg", "harbor_night.png")])
        defer { cleanup(dir, a) }
        let theirs = try T5.snapshot(a)
        let m = try model(dir, favorites: [a])
        #expect(m.handleKey(try optionDigit(0)))
        #expect(await settle(m))
        #expect(try listing(a) == ["aurora 2.jpg", "aurora.jpg"])
        #expect(try T5.snapshot(a)["aurora.jpg"] == theirs["aurora.jpg"])
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意。v0.8 FV-103：后面接“· 那里现在有 N 项”，先去掉句号
        #expect(m.toast?.text == String(localized: "已移动 \(1) 项到“\(a.lastPathComponent)”") + T5.ui("，其中 1 项重名，已加序号", ". 1 was renamed to avoid duplicates"))
        #expect(m.toast?.note == OpSummary.countNote(2))
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意
        #expect(OpSummary.moved(units: 1, files: 2, folder: "F", renamed: 1, origin: .favorite)
                == T5.ui("已移动 1 项到“F”，其中 1 项重名，已加序号（2 个文件）。",
                         "Moved 1 item to “F” (2 files). 1 was renamed to avoid duplicates."))
    }

    @Test("图标视图：筛出 12 张、全选、选「复制到“精选”」：那边多 12 个，原文件逐字节不变，选中不变（TF1 验收第一条，TF-23、TF-43、TF-97）")
    func copyFilteredSelection() async throws {
        let dir = try tmpFolder("src", jpegs(12) + [("harbor_night.png", "harbor_night.png"), ("x.png", "harbor_night.png")])
        let a = try tmpFolder("精选")
        defer { cleanup(dir, a) }
        let before = try T5.snapshot(dir)
        let m = try model(dir, favorites: [a], grid: true)
        m.toggleFormat(.jpeg)
        #expect(m.items.count == 12)
        m.selectAllInGrid()
        let selected = m.grid.selection
        m.perform(.copyToFavorite(0))
        #expect(await settle(m))
        #expect(try listing(a) == jpegs(12).map(\.0))
        #expect(try T5.snapshot(dir) == before)
        #expect(m.grid.selection == selected)
        #expect(m.toast?.text == OpSummary.copied(units: 12, files: 12, folder: "精选", renamed: 0))
        // 副本逐字节相同、修改时间保留（TF-97）
        let copies = try T5.snapshot(a)
        for (name, _) in jpegs(12) { #expect(copies[name] == before[name]) }
    }

    @Test("超过 20 项先确认：21 项弹蓝色确认框，取消后一个文件都没动、选中不变；再来一次点「移动」全部移走（TF-53、TF-59 至 TF-61、TF-63、TF-64）")
    func confirmOver20() async throws {
        let dir = try tmpFolder("src", jpegs(21))
        let a = try tmpFolder("精选")
        defer { cleanup(dir, a) }
        let before = try T5.snapshot(dir)
        let m = try model(dir, favorites: [a], grid: true)
        m.selectAllInGrid()
        m.perform(.moveToFavorite(0))
        #expect(await T5.waitFor { m.pendingFavoriteTransfer != nil })
        let request = try #require(m.pendingFavoriteTransfer)
        #expect(request.count == 21 && request.mode == .move && request.preview.map(\.name) == ["p01.jpg", "p02.jpg", "p03.jpg"])
        #expect(request.title == String(localized: "将 \(21) 项移动到“\("精选")”？"))
        #expect(request.countLine == String(localized: "\(21) 项"))
        #expect(request.footLine == String(localized: "移动后按 ⌘Z 可以一次全部撤销。") && request.protectedNote == nil)
        // 框开着：别的键不起作用（⌫ 不删），回车、Esc 交给框里的按钮；右键菜单、菜单项置灰（MN-33）
        #expect(m.batchModalOpen && !m.canTransfer && !m.canShowGridMenu)
        #expect(m.handleKey(try T5.key(51, "\u{7F}")))
        let enter = try T5.key(36, "\r"), escape = try T5.key(53)
        #expect(!m.handleKey(enter) && !m.handleKey(escape))
        m.answerFavoriteConfirm(false)
        #expect(await T5.waitFor { !m.trashBusy && m.pendingFavoriteTransfer == nil })
        await idle()
        #expect(try T5.snapshot(dir) == before && listing(a).isEmpty)
        #expect(m.grid.selection.count == 21)
        m.perform(.moveToFavorite(0))
        #expect(await T5.waitFor { m.pendingFavoriteTransfer != nil })
        m.answerFavoriteConfirm(true)
        #expect(await settle(m))
        #expect(try listing(a).count == 21 && listing(dir).isEmpty)
        #expect(m.toast?.text == OpSummary.moved(units: 21, files: 21, folder: "精选", origin: .favorite))
    }

    @Test("20 项不问、直接做；复制超过 20 项同样问（TF-53、TF-54）")
    func twentyNoConfirmCopyAsks() async throws {
        let dir = try tmpFolder("src", jpegs(20))
        let a = try tmpFolder("a"), b = try tmpFolder("废片")
        defer { cleanup(dir, a, b) }
        let m = try model(dir, favorites: [a, b], grid: true)
        m.selectAllInGrid()
        m.perform(.copyToFavorite(0))
        #expect(await settle(m))
        #expect(try listing(a).count == 20 && m.pendingFavoriteTransfer == nil)
        // 再加一张，复制 21 张：问；框里第三行是「原文件不动。」
        try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent("IMG_2034.jpg"), to: dir.appendingPathComponent("z.jpg"))
        let m2 = try model(dir, favorites: [a, b], grid: true)
        m2.selectAllInGrid()
        m2.perform(.copyToFavorite(1))
        #expect(await T5.waitFor { m2.pendingFavoriteTransfer != nil })
        let request = try #require(m2.pendingFavoriteTransfer)
        #expect(request.title == String(localized: "将 \(21) 项复制到“\("废片")”？"))
        #expect(request.footLine == String(localized: "原文件不动。") && request.confirmTitle == String(localized: "复制"))
        m2.answerFavoriteConfirm(true)
        #expect(await settle(m2))
        #expect(try listing(b).count == 21)
    }

    @Test("移动时先去掉受保护的再数：22 项里 2 项锁定，剩 20 项不问、提示条写明跳过；23 项里 2 项锁定，问 21 项、框里写「选中了 23 项，其中 2 项受保护」（TF-56、TF-62、TF-66）")
    func protectedCount() async throws {
        let dir = try tmpFolder("src", jpegs(22))
        let a = try tmpFolder("a")
        defer { cleanup(dir, a) }
        try lockFile(dir.appendingPathComponent("p01.jpg"))
        try lockFile(dir.appendingPathComponent("p02.jpg"))
        let m = try model(dir, favorites: [a], grid: true)
        #expect(await T5.waitFor { m.protectedURLs.count == 2 })
        m.selectAllInGrid()
        m.perform(.moveToFavorite(0))
        #expect(await settle(m))
        #expect(try listing(a).count == 20 && m.pendingFavoriteTransfer == nil)
        // v0.7 CW-33 文案统一，负责人 2026-12-08 同意。v0.8 FV-103：后面接“· 那里现在有 N 项”，先去掉句号
        #expect(m.toast?.text.hasSuffix(T5.ui("，2 张受保护的没有移动", ". 2 protected photos were not moved")) == true)
        #expect(m.toast?.note == OpSummary.countNote(20))
        // 受保护的留在原处、仍然选中
        #expect(Set(m.grid.selection.map(\.lastPathComponent)) == ["p01.jpg", "p02.jpg"])

        let dir2 = try tmpFolder("src2", jpegs(23))
        let b = try tmpFolder("b")
        defer { cleanup(dir2, b) }
        try lockFile(dir2.appendingPathComponent("p01.jpg"))
        try lockFile(dir2.appendingPathComponent("p02.jpg"))
        let m2 = try model(dir2, favorites: [b], grid: true)
        #expect(await T5.waitFor { m2.protectedURLs.count == 2 })
        m2.selectAllInGrid()
        m2.perform(.moveToFavorite(0))
        #expect(await T5.waitFor { m2.pendingFavoriteTransfer != nil })
        let request = try #require(m2.pendingFavoriteTransfer)
        #expect(request.count == 21)
        #expect(request.protectedNote == String(localized: "选中了 \(23) 项，其中 \(2) 项受保护，不会移动。"))
        m2.answerFavoriteConfirm(true)
        #expect(await settle(m2))
        // 确认框里的数字就是实际移走的项数
        #expect(try listing(b).count == request.count)
    }

    @Test("RAW + JPEG 的一项按 ⌥1：两个文件都到；⌘Z 两个都回来、逐字节相同（TF1 验收第二条，TF-44、TF-45、TF-76、TF-92）")
    func pairBothFiles() async throws {
        let dir = try pairTmpFolder("fav", ["A.ARW", "A.JPG", "B.JPG"])
        let a = try tmpFolder("精选")
        defer { cleanup(dir, a) }
        let before = try T5.snapshot(dir)
        let settings = pairSettings()
        settings.favoriteFolders = [FavoriteFolder(url: a)]
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]), settings: settings)
        #expect(m.current?.name == "A.JPG")
        #expect(m.handleKey(try optionDigit(0)))
        #expect(await settle(m))
        #expect(try listing(a) == ["A.ARW", "A.JPG"])
        #expect(try listing(dir) == ["B.JPG"])
        #expect(m.toast?.text == OpSummary.moved(units: 1, files: 2, folder: "精选", origin: .favorite))
        await m.undoLast()
        #expect(try T5.snapshot(dir) == before && listing(a).isEmpty)
    }

    @Test("超过 20 项、其中有合成的项：确认框数量行「21 项（22 个文件）」，确认后实际移走的文件数相同（TF-55、TF-60）")
    func confirmWithPair() async throws {
        let names = ["A.ARW", "A.JPG"] + (1...20).map { String(format: "p%02d.jpg", $0) }
        let dir = try pairTmpFolder("fav21", names)
        let a = try tmpFolder("a")
        defer { cleanup(dir, a) }
        let settings = pairSettings()
        settings.favoriteFolders = [FavoriteFolder(url: a)]
        let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]), settings: settings, grid: true)
        m.selectAllInGrid()
        #expect(m.grid.selection.count == 21)
        m.perform(.moveToFavorite(0))
        #expect(await T5.waitFor { m.pendingFavoriteTransfer != nil })
        let request = try #require(m.pendingFavoriteTransfer)
        #expect(request.count == 21 && request.plan.mediaFileCount == 22)
        #expect(request.countLine == String(localized: "\(21) 项") + OpSummary.parenthetical(units: 21, files: 22))
        m.answerFavoriteConfirm(true)
        #expect(await settle(m))
        #expect(try listing(a).count == 22 && listing(dir).isEmpty)
    }

    @Test("实况照片的一项按 ⌥1：照片和视频都到；⌘Z 都回来、逐字节相同（TF1 验收第二条，TF-76）")
    func livePhotoBothFiles() async throws {
        let dir = try tmpFolder("live")
        let a = try tmpFolder("精选")
        defer { cleanup(dir, a) }
        let pair = try await LivePhotoFixtures.make(in: dir)
        let before = try T5.snapshot(dir)
        let settings = pairSettings(raw: false, live: true)
        settings.favoriteFolders = [FavoriteFolder(url: a)]
        let m = BrowserModel(settings: settings, recents: RecentFolders(defaults: T5.suite().defaults))
        m.captureMemo = CaptureMemo()
        let items = try FolderScanner.scan(folder: dir)
        m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: items.firstIndex { $0.name == pair.photo.lastPathComponent }))
        #expect(await T5.waitFor { m.captureComplete })
        #expect(await T5.waitFor { m.current.flatMap { m.grouping.group(for: $0) }?.state == .verified })
        #expect(m.handleKey(try optionDigit(0)))
        #expect(await settle(m))
        #expect(try listing(a) == [pair.photo.lastPathComponent, pair.video.lastPathComponent].sorted())
        await m.undoLast()
        #expect(try T5.snapshot(dir) == before && listing(a).isEmpty)
    }

    @Test("菜单项：设 0 / 1 / 2 / 3 个分别多 0 / 2 / 4 / 6 行，先全部「移动到」带 ⌥1–⌥3，再全部「复制到」；名字超过 16 个字符从中间省略；不在的文件夹不变灰（MN-03、MN-04、MN-06、TF-21、TF-29）")
    func menuItems() throws {
        let dir = try tmpFolder("src", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        defer { cleanup(dir) }
        let paths = ["/tmp/fav-menu/精选", "/tmp/fav-menu/没接上的盘/废片", "/tmp/fav-menu/2026 云南大理丽江之行 精选集"].map { URL(fileURLWithPath: $0) }
        for n in 0...3 {
            let m = try model(dir, favorites: Array(paths.prefix(n)))
            let items = m.favoriteMenuItems(.single)
            #expect(items.count == n * 2)
            #expect(items.map(\.action) == (0..<n).map { FileAction.moveToFavorite($0) } + (0..<n).map { FileAction.copyToFavorite($0) })
            #expect(items.prefix(n).map { $0.shortcut } == (0..<n).map { MenuShortcut(key: "\($0 + 1)", option: true) })
            #expect(items.suffix(n).allSatisfy { $0.shortcut == nil })
            #expect(items.allSatisfy { $0.enabled })
            #expect(m.favoriteMenuItems(.more).isEmpty && m.favoriteMenuItems(.menuBarView).isEmpty)
            if n == 3 {
                #expect(items.map(\.title) == [
                    String(localized: "移动到“\("精选")”"), String(localized: "移动到“\("废片")”"), String(localized: "移动到“\("2026 云南大…江之行 精选集")”"),
                    String(localized: "复制到“\("精选")”"), String(localized: "复制到“\("废片")”"), String(localized: "复制到“\("2026 云南大…江之行 精选集")”"),
                ])
            }
        }
    }

    @Test("菜单里的位置：右键菜单和「文件」菜单都在「移动到文件夹…」那一组下面单独成组，右键菜单里在色点一排上面、「文件」菜单里在「移到废纸篓」上面；多选写法不变（MN-01、MN-03、MN-20、MN-27、MN-29、MN-32）")
    func menuPosition() throws {
        let dir = try tmpFolder("src", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        defer { cleanup(dir) }
        let m = try model(dir, favorites: [URL(fileURLWithPath: "/tmp/fav-menu/精选"), URL(fileURLWithPath: "/tmp/fav-menu/废片")])
        func check(_ menu: [FileMenuItem], after: FileAction, next: (FileMenuItem) -> Bool, _ label: String) {
            guard let start = menu.firstIndex(where: { $0.action == after }) else { Issue.record("\(label)：没有 \(after)"); return }
            let group = Array(menu[(start + 1)...].prefix(6))
            #expect(group.first?.isSeparator == true, "\(label)")
            #expect(group.dropFirst().prefix(4).map(\.action) == [.moveToFavorite(0), .moveToFavorite(1), .copyToFavorite(0), .copyToFavorite(1)], "\(label)")
            #expect(group.count == 6 && group[5].isSeparator, "\(label)")
            if let after = menu[(start + 7)...].first { #expect(next(after), "\(label)") }
        }
        // v0.8 SP-36、MN-19、MN-20：右键菜单的色点一排上面多了「评星 ›」，常用文件夹一组下面先是它（负责人 2026-12-14 定）
        let isTagRow: (FileMenuItem) -> Bool = { $0.title == String(localized: "评星") && $0.submenu != nil }
        check(m.fileMenu(.single), after: .moveTo, next: isTagRow, "大图")
        check(m.fileMenu(.menuBarFile), after: .moveTo, next: { $0.action == .trash }, "文件菜单")
        m.setViewMode(.grid)
        m.gridClick(try #require(m.items.first).url, command: false, shift: false)
        check(m.fileMenu(.gridItem), after: .moveTo, next: isTagRow, "图标单张")
        m.selectAllInGrid()
        let multi = m.fileMenu(.gridItem)
        check(multi, after: .moveTo, next: isTagRow, "多选")
        #expect(multi.first { $0.action == .moveToFavorite(0) }?.title == String(localized: "移动到“\("精选")”"))
        // 「⋯」菜单里没有（CM-17）
        #expect(!m.fileMenu(.more).contains { if case .moveToFavorite = $0.action { return true } else { return false } })
        // 图标视图一张都没选中：灰的（TF-24）；按 ⌥1 没有反应
        m.deselectAllInGrid()
        #expect(m.favoriteMenuItems(.gridItem).allSatisfy { !$0.enabled })
    }

    // 阶段 5 设计稿对照（画板 464）：送到常用文件夹之后的提示条“撤销 ⌘Z”前面没有圆点；0.6 的「移动到文件夹…」照旧带圆点
    @Test("设计稿 464：常用文件夹的移动、复制提示条不画圆点；选文件夹面板那条路（0.6）仍画")
    func favoriteToastHasNoDot() async throws {
        let dir = try tmpFolder("src", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg"), ("harbor_night.png", "harbor_night.png")])
        let fav = try tmpFolder("精选")
        let other = try tmpFolder("别处")
        defer { cleanup(dir, fav, other) }
        let m = try model(dir, favorites: [fav])
        #expect(m.handleKey(try optionDigit(0)))
        #expect(await settle(m))
        #expect(m.toast?.action == .undo && m.toast?.dotless == true)
        m.hideToast()
        m.perform(.copyToFavorite(0))
        #expect(await settle(m))
        #expect(m.toast?.dotless == true)
        m.hideToast()
        let target = try #require(m.current)
        await m.performTransfer(.move, [target], to: other)
        #expect(await settle(m))
        #expect(m.toast?.action == .undo && m.toast?.dotless == false)
    }
}
