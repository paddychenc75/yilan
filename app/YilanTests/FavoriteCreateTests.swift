import Foundation
import Testing
@testable import Yilan

// v0.8 常用文件夹：送出、自动新建、删空文件夹、撤销（技术方案第三部分 2.3、2.5、第 4 节、第 6 节；
// spec FV-48 至 FV-69、FV-110、FV-113、FV-115；PRD 第 5 节 SP4 第 1 至 3 条）。
// 每种失败（只读、断线、磁盘满、中途停止、同名冲突）都要证明：原文件不被损坏、目标里原有的东西不被覆盖、
// 一项都没进去时这次建的空文件夹被删掉

/// 磁盘那一层的替身：复制时第 failFrom 次起一律失败（errno）；跨盘
private func failingDisk(_ code: Int32, failFrom: Int = 1, counter: FVCounter = FVCounter(),
                         before: (@Sendable () -> Void)? = nil) -> BatchTransfer.Disk {
    var disk = BatchTransfer.Disk()
    disk.sameVolume = { _, _ in false }
    disk.copy = { src, dst in
        counter.add()
        before?()
        if counter.count >= failFrom { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        try FileManager.default.copyItem(at: src, to: dst)
    }
    return disk
}

@Suite("常用文件夹：送出、自动新建、删空文件夹、撤销", .serialized)
@MainActor
struct FavoriteCreateTests {
    @Test("SP4 第 1 条：“当前文件夹里的‘精修’、复制”，在“张三”里按 ⌥1 → 建好、复制、提示条带“（新建）”；换到“李四”再按 → 李四 / 精修；设置没动过（FV-36、FV-51、FV-60、FV-70、FV-71）")
    func insideCopyAcrossFolders() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let zhang = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let li = try FV.folder(root, "李四", [("harbor_night.png", "harbor_night.png"), ("IMG_2052.jpg", "IMG_2052.jpg")])
        let zhangBefore = try FV.snapshot(zhang), liBefore = try FV.snapshot(li)
        let m = try FV.model(zhang, [FV.inside("精修", .copy)])
        let slots = m.settings.favoriteFolders
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        let jx = zhang.appendingPathComponent("精修")
        #expect(FV.listing(jx) == ["aurora.jpg"])
        // 复制：原件逐字节、修改时间都不变，停在这一张（FV-70）
        #expect(try FV.snapshot(zhang).filter { $0.key != "精修" } == zhangBefore)
        #expect(try FV.snapshot(jx)["aurora.jpg"] == zhangBefore["aurora.jpg"])
        #expect(m.current?.name == "aurora.jpg")
        let copied = OpSummary.copied(units: 1, files: 1, folder: "精修", renamed: 0, newFolder: true)
        #expect(copied == String(localized: "已复制 \(1) 项到“\("精修")”（新建）"))
        #expect(m.toast?.text == copied && m.toast?.note == OpSummary.countNote(1))
        #expect(m.toast?.action == .reveal([jx.appendingPathComponent("aurora.jpg")]))
        // 换到李四
        m.open(li, asFolder: true)
        #expect(await T5.waitFor { m.folderURL.map { FV.same($0, li) } == true && m.current != nil })
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(FV.listing(li.appendingPathComponent("精修")).count == 1)
        #expect(try FV.snapshot(li).filter { $0.key != "精修" } == liBefore)
        #expect(FV.listing(jx) == ["aurora.jpg"])
        #expect(m.settings.favoriteFolders == slots)
    }

    @Test("自动建好的文件夹：一层边栏不展开、不多出行，当前文件夹那一项照样高亮（第六部分 SB-224、SB-236 改 FV-65）")
    func sidebarRevealsCreated() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let zhang = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let m = try FV.model(zhang, [FV.inside("精修", .copy)])
        m.sidebar.userWantsVisible = true
        m.sidebar.windowWidth = 1280
        #expect(m.sidebarShown)
        let here = VolumeTable.normalized(zhang.standardizedFileURL.path)
        func row(_ path: String) -> SidebarRow? {
            m.sidebar.list.rows().first { if case .folder(let id) = $0.kind { id.path == path } else { false } }
        }
        // 当前文件夹加进了个人收藏：它那一行高亮
        _ = m.sidebar.addFavorites([URL(fileURLWithPath: zhang.path, isDirectory: true)])
        #expect(row(here)?.isCurrent == true)
        let before = m.sidebar.list.rows()
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        let jx = here + "/精修"
        #expect(FileManager.default.fileExists(atPath: jx))
        #expect(row(jx) == nil)
        #expect(m.sidebar.list.rows() == before)
        #expect(row(here)?.isCurrent == true)
    }

    @Test("SP4 第 2 条：“当前文件夹旁边的‘精修’、移动”，在“张三 / 底片”里按键 → 张三 / 精修；提示条“已移动 1 项到“精修”（新建）· 那里现在有 1 项”、显示下一张；⌘Z 回原处、空了的“精修”被删掉（FV-51、FV-66、FV-67、FV-68、FV-110）")
    func besideMoveAndUndo() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let zhang = try FV.folder(root, "张三")
        let film = try FV.folder(root, "张三/底片", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let before = try FV.tree(root)
        let m = try FV.model(film, [FV.beside("精修")])
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        let jx = zhang.appendingPathComponent("精修")
        #expect(FV.listing(jx) == ["aurora.jpg"] && FV.listing(film) == ["IMG_2034.jpg"])
        #expect(m.current?.name == "IMG_2034.jpg")
        #expect(m.toast?.text == String(localized: "已移动 \(1) 项到“\("精修")”（新建）"))
        #expect(m.toast?.note == OpSummary.countNote(1) && m.toast?.action == .undo)
        guard case .moveBatch(_, let info) = m.undoHistory.last else { Issue.record("没有撤销记录"); return }
        #expect(info.createdFolder?.url.lastPathComponent == "精修")
        await m.undoLast()
        #expect(!FV.exists(jx))
        // 整棵树回到送之前（照片逐字节、修改时间相同；“张三”里不多东西）
        var after = try FV.tree(root)
        var expected = before
        // 张三、底片自己的修改时间会因为进出变（不是用户文件的内容），只比文件
        for key in [".", "张三", "张三/底片"] { after[key] = nil; expected[key] = nil }
        #expect(after == expected)
    }

    @Test("RV-09：撤销带自动新建文件夹的移动：文件放回、列表更新、提示条出来之后才删那个空文件夹；删的时候撤销还占着（不能再撤销），删完才放开")
    func undoRemovesFolderLast() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let before = try FV.snapshot(here)
        let m = try FV.model(here, [FV.inside("精修")])
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        let jx = here.appendingPathComponent("精修")
        #expect(FV.listing(jx) == ["aurora.jpg"])
        // 删空文件夹那一刻回主线程看一眼
        struct Seen: Sendable { var busy = false, listed = false, toast: String?, fileBack = false, undoable = true }
        let seen = FVBox<Seen?>(nil)
        m.emptyFolderRemover = { created in
            let now = DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    Seen(busy: m.trashBusy, listed: m.allItems.contains { $0.name == "aurora.jpg" }, toast: m.toast?.text,
                         fileBack: FV.exists(here.appendingPathComponent("aurora.jpg")), undoable: m.canUndo)
                }
            }
            seen.value = now
            return FolderIO.removeIfEmpty(created)
        }
        await m.undoLast()
        let at = try #require(seen.value)
        #expect(at.busy, "删空文件夹时撤销还没结束")
        #expect(at.fileBack && at.listed, "文件已经放回、列表已经更新")
        #expect(at.toast == String(localized: "已放回 \(1) 项", comment: "撤销批量删除后的提示条；%lld 是数量"))
        #expect(!at.undoable)
        // 删完才放开；文件夹删掉了，原件逐字节回到原样
        #expect(!m.trashBusy && !FV.exists(jx))
        #expect(try FV.snapshot(here) == before)
        #expect(m.activeTransferVolumes.isEmpty)
    }

    @Test("文件夹里只有一张、送进自动新建的：列表变空，⌘Z 它回来、新建的被删掉（FV-110）")
    func onlyOne() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let m = try FV.model(here, [FV.inside("不要")])
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(m.items.isEmpty && FV.listing(here.appendingPathComponent("不要")) == ["aurora.jpg"])
        await m.undoLast()
        #expect(m.current?.name == "aurora.jpg" && !FV.exists(here.appendingPathComponent("不要")))
    }

    @Test("撤销前往新建的文件夹里另放了东西：撤销后文件夹和那个东西都留着（FV-68）；送进已有的文件夹后撤销，文件夹留着（FV-69）")
    func undoKeepsNonEmptyAndExisting() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let m = try FV.model(here, [FV.inside("精修"), FV.inside("不要")])
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        let jx = here.appendingPathComponent("精修")
        try Data("用户自己的".utf8).write(to: jx.appendingPathComponent("说明.txt"))
        await m.undoLast()
        #expect(FV.listing(jx) == ["说明.txt"] && FV.exists(here.appendingPathComponent("aurora.jpg")))
        // 已有的文件夹（不是这次建的）
        let no = try FV.folder(root, "张三/不要")
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(1)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == OpSummary.moved(units: 1, files: 1, folder: "不要", origin: .favorite))
        #expect(m.toast?.text.contains(String(localized: "（新建）")) == false)
        await m.undoLast()
        #expect(FV.exists(no) && FV.listing(no).isEmpty)
    }

    @Test("SP4 第 3 条：已经打开了“张三 / 精修”，再按“当前文件夹里的‘精修’” → “已经在“精修”里了”，信息图标，磁盘上没有“精修 / 精修”；复制、旁边的也一样（FV-53）")
    func alreadyHereOnKey() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let jx = try FV.folder(root, "张三/精修", [("aurora.jpg", "aurora.jpg")])
        let before = try FV.tree(root)
        let m = try FV.model(jx, [FV.inside("精修"), FV.inside("精修", .copy), FV.beside("精修")])
        for n in 0..<3 {
            m.hideToast()
            #expect(m.handleKey(try FV.optionDigit(n)))
            #expect(m.toast?.text == String(localized: "已经在“\("精修")”里了"))
            #expect(m.toast?.symbol == "info.circle" && m.toast?.tone == .normal && !m.favoriteSending)
        }
        await FV.idle()
        #expect(try FV.tree(root) == before && m.current?.name == "aurora.jpg")
    }

    @Test("复制到当前目录里的“喜欢”要防止嵌套，另一路径下同名的固定目标仍可复制（FV-53）")
    func copyToDifferentFavoriteWithSameName() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "旅行/喜欢", [("aurora.jpg", "aurora.jpg")])
        let destination = try FV.folder(root, "归档/喜欢")
        let m = try FV.model(here, [FV.inside("喜欢", .copy), FV.fixed(destination, .copy)])
        let before = try FV.tree(root)
        m.perform(.copyToFavorite(0))
        #expect(m.toast?.text == String(localized: "已经在“\("喜欢")”里了"))
        #expect(!m.favoriteSending)
        #expect(try FV.tree(root) == before)
        m.hideToast()
        m.perform(.copyToFavorite(1))
        #expect(await FV.settle(m))
        #expect(FV.listing(here) == ["aurora.jpg"])
        #expect(FV.listing(destination) == ["aurora.jpg"])
    }

    @Test("检查之后、建之前权限变了：“没能建立“精修”：没有权限。什么都没动。”，什么都不送（FV-61）")
    func createFailsAfterCheck() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        let before = try FV.snapshot(here)
        let m = try FV.model(here, [FV.inside("精修", .copy)])
        let dest = here.appendingPathComponent("精修")
        // 看目标那一下之后把当前文件夹改成不能写（检查已经看过当前文件夹能写了）
        m.favoriteLook = FavoriteFolders.Look(facts: { url in
            let facts = FavoriteFolders.liveFacts(url)
            if FV.same(url, dest) { _ = chmod(here.path, 0o555) }
            return facts
        })
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == String(localized: "没能建立“\("精修")”：\(String(localized: "没有权限"))。什么都没动。"))
        #expect(m.toast?.tone == .warning && m.toast?.solid == true)
        _ = chmod(here.path, 0o755)
        let now = try FV.snapshot(here)
        #expect(!FV.exists(dest) && now == before && m.current?.name == "aurora.jpg")
    }

    @Test("检查之后、建之前别人建了同名的文件夹：直接用它，提示条不写“（新建）”，撤销后它留着（FV-64、FV-69）；同名的是文件：FV-T30，文件原样（FV-56 ②）")
    func someoneElseCreated() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let dest = here.appendingPathComponent("精修")
        let m = try FV.model(here, [FV.inside("精修")])
        m.favoriteLook = FavoriteFolders.Look(facts: { url in
            let facts = FavoriteFolders.liveFacts(url)
            if FV.same(url, dest) { try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: false) }
            return facts
        })
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == OpSummary.moved(units: 1, files: 1, folder: "精修", origin: .favorite))
        #expect(FV.listing(dest) == ["aurora.jpg"])
        await m.undoLast()
        #expect(FV.exists(dest) && FV.listing(dest).isEmpty)
        try FileManager.default.removeItem(at: dest)
        // 这一次别人放的是一个文件
        m.favoriteLook = FavoriteFolders.Look(facts: { url in
            let facts = FavoriteFolders.liveFacts(url)
            if FV.same(url, dest) { try? Data("别人的".utf8).write(to: dest) }
            return facts
        })
        m.hideToast()
        let before = try FV.snapshot(here)
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == String(localized: "“\("张三")”里已经有一个叫“\("精修")”的文件，不是文件夹，什么都没动。"))
        #expect(try FV.snapshot(here).filter { $0.key != "精修" } == before)
        #expect(try String(contentsOf: dest, encoding: .utf8) == "别人的")
    }

    @Test("一项都没送进去（源文件读不了）：这次建的“精修”被删掉，原件不动，失败照 0.7 提示（FV-62、FV-115）")
    func nothingPlacedRemovesFolder() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let m = try FV.model(here, [FV.inside("精修", .copy)])
        let source = here.appendingPathComponent("aurora.jpg")
        let data = try Data(contentsOf: source)
        #expect(chmod(source.path, 0o000) == 0)
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        // 失败照 0.7：出提示框（或警告条），没有“那里现在有”
        #expect(m.batchReport != nil || m.itemListReport != nil || m.toast?.tone == .warning)
        #expect(m.toast?.note == nil)
        #expect(!FV.exists(here.appendingPathComponent("精修")))
        _ = chmod(source.path, 0o644)
        #expect(try Data(contentsOf: source) == data)
    }

    @Test("送的时候磁盘满了、网络盘断了、盘变成只读：每种都是原件逐字节不变；一项都没进去时新建的被删掉；部分进去的留着，⌘Z 后空了再删（FV-62、FV-113、FV-115）")
    func diskFailures() async throws {
        for code in [ENOSPC, ENOTCONN, EROFS] {
            for mode in [BatchTransfer.Mode.copy, .move] {
                let root = try FV.root()
                defer { FV.cleanup(root) }
                let here = try FV.folder(root, "张三", FV.jpegs(3))
                let before = try FV.snapshot(here)
                let m = try FV.model(here, [], grid: true)
                m.selectAllInGrid()
                let dest = here.appendingPathComponent("精修")
                let label = "\(code) \(mode)"
                // 全部失败
                await m.performTransfer(mode, m.transferTargets, to: dest, origin: .favorite,
                                        prepare: TransferPrepare(createIfMissing: true, skipExisting: mode == .copy, countAfter: true),
                                        disk: failingDisk(code))
                #expect(!FV.exists(dest), "\(label)：新建的应当被删掉")
                #expect(try FV.snapshot(here) == before, "\(label)：原件不变")
                FV.dismissReports(m)
                // 第 2 项起失败：第 1 项进去了，文件夹留着
                await m.performTransfer(mode, m.transferTargets, to: dest, origin: .favorite,
                                        prepare: TransferPrepare(createIfMissing: true, skipExisting: mode == .copy, countAfter: true),
                                        disk: failingDisk(code, failFrom: 2))
                #expect(FV.listing(dest) == ["p01.jpg"], "\(label)")
                #expect(try FV.snapshot(dest)["p01.jpg"] == before["p01.jpg"], "\(label)")
                let now = try FV.snapshot(here).filter { $0.key != "精修" }
                #expect(now["p02.jpg"] == before["p02.jpg"] && now["p03.jpg"] == before["p03.jpg"], "\(label)")
                FV.dismissReports(m)
                if mode == .move {
                    await m.undoLast()
                    let undone = try FV.snapshot(here)
                    #expect(!FV.exists(dest) && undone == before, "\(label)：撤销后回到原样")
                }
            }
        }
    }

    @Test("中途点了停止、一项都没进去：新建的被删掉，原件不动（FV-62）")
    func stoppedBeforeFirst() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", FV.jpegs(3))
        let before = try FV.snapshot(here)
        let m = try FV.model(here, [], grid: true)
        m.selectAllInGrid()
        let dest = here.appendingPathComponent("精修")
        // 第一项复制时用户点了停止，这一项也失败了
        let disk = failingDisk(EINTR, before: { DispatchQueue.main.sync { MainActor.assumeIsolated { m.stopBatch() } } })
        await m.performTransfer(.copy, m.transferTargets, to: dest, origin: .favorite,
                                prepare: TransferPrepare(createIfMissing: true, skipExisting: true, countAfter: true), disk: disk)
        #expect(!FV.exists(dest))
        #expect(try FV.snapshot(here) == before)
        #expect(m.toast?.note == nil)
    }

    @Test("送进相对位置已有的文件夹、里面有同名的不同照片：加序号，原有的逐字节不变（FV-66、0.7 TF-80）")
    func renamedNeverOverwrites() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let dest = try FV.folder(root, "张三/精修", [("aurora.jpg", "harbor_night.png")])
        let theirs = try FV.snapshot(dest)
        let m = try FV.model(here, [FV.inside("精修")])
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(FV.listing(dest) == ["aurora 2.jpg", "aurora.jpg"])
        #expect(try FV.snapshot(dest)["aurora.jpg"] == theirs["aurora.jpg"])
        // 重名的半句以句号结尾：先去掉再接「那里现在有」（FV-103）
        let moved = OpSummary.moved(units: 1, files: 1, folder: "精修", renamed: 1, origin: .favorite)
        #expect(moved.hasSuffix(OpSummary.sentenceEnd))
        #expect(m.toast?.text == OpSummary.withCount(moved, count: 2).text && m.toast?.note == OpSummary.countNote(2))
    }

    @Test("超过 20 项、目标要新建：确认框路径后面有“（新建）”；点取消什么都不建；点“移动”才建（FV-59）")
    func confirmBeforeCreate() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", FV.jpegs(21))
        let before = try FV.tree(root)
        let m = try FV.model(here, [FV.inside("精修")], grid: true)
        m.selectAllInGrid()
        m.perform(.moveToFavorite(0))
        #expect(await T5.waitFor { m.pendingFavoriteTransfer != nil })
        let request = try #require(m.pendingFavoriteTransfer)
        #expect(request.isNew && request.count == 21)
        #expect(FV.same(request.destination, here.appendingPathComponent("精修")))
        #expect(request.title == String(localized: "将 \(21) 项移动到“\("精修")”？"))
        #expect(!FV.exists(here.appendingPathComponent("精修")))
        m.answerFavoriteConfirm(false)
        #expect(await T5.waitFor { !m.trashBusy && m.pendingFavoriteTransfer == nil })
        await FV.idle()
        #expect(try FV.tree(root) == before)
        m.perform(.moveToFavorite(0))
        #expect(await T5.waitFor { m.pendingFavoriteTransfer != nil })
        m.answerFavoriteConfirm(true)
        #expect(await FV.settle(m))
        #expect(FV.listing(here.appendingPathComponent("精修")).count == 21 && FV.listing(here).count == 1)
        #expect(m.toast?.text == String(localized: "已移动 \(21) 项到“\("精修")”（新建）"))
    }

    @Test("确认框开着期间当前文件夹变成不能写：确认后再查一次，出 ④ 的警告条，什么都不建（FV-56 ④、D4-1 审查修正第 2 条）")
    func recheckAfterConfirm() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", FV.jpegs(21))
        let before = try FV.snapshot(here)
        let m = try FV.model(here, [FV.inside("精修", .copy)], grid: true)
        m.selectAllInGrid()
        m.perform(.copyToFavorite(0))
        #expect(await T5.waitFor { m.pendingFavoriteTransfer != nil })
        #expect(chmod(here.path, 0o555) == 0)
        m.answerFavoriteConfirm(true)
        #expect(await FV.settle(m))
        #expect(m.toast?.text == String(localized: "没有权限在“\("张三")”里建“\("精修")”，什么都没动。"))
        _ = chmod(here.path, 0o755)
        let now = try FV.snapshot(here)
        #expect(!FV.exists(here.appendingPathComponent("精修")) && now == before)
    }

    @Test("固定的文件夹：不在时不新建（TF-98、FV-55）；菜单项按它自己写的方式送，按键按这一块选的方式（FV-49）")
    func fixedAndModes() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let here = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg"), ("harbor_night.png", "harbor_night.png")])
        let fixed = try FV.folder(root, "交付")
        let gone = root.appendingPathComponent("没接上/收件箱")
        let m = try FV.model(here, [FV.fixed(fixed, .copy), FV.fixed(gone)])
        // ⌥1：这一块是复制 → 原件留着、停在这一张
        #expect(m.handleKey(try FV.optionDigit(0)))
        #expect(await FV.settle(m))
        #expect(FV.listing(fixed) == ["aurora.jpg"] && FV.exists(here.appendingPathComponent("aurora.jpg")) && m.current?.name == "aurora.jpg")
        // 菜单“移动到“交付””：移动，不管这一块选的是复制
        m.hideToast()
        m.perform(.moveToFavorite(0))
        #expect(await FV.settle(m))
        #expect(m.toast?.action == .undo && !FV.exists(here.appendingPathComponent("aurora.jpg")))
        // ⌥2：固定的不在，和 0.7 一样提示、不建
        m.hideToast()
        #expect(m.handleKey(try FV.optionDigit(1)))
        #expect(await FV.settle(m))
        #expect(m.toast?.text == String(localized: "找不到常用文件夹“\("收件箱")”，文件没有移动。它所在的磁盘可能没有接上。"))
        #expect(!FV.exists(gone) && !FV.exists(gone.deletingLastPathComponent()))
    }

    @Test("只在按键、点菜单时建：打开文件夹、换文件夹 20 次、翻看、改设置都不建任何文件夹（FV-63）")
    func onlyKeysCreate() async throws {
        let root = try FV.root()
        defer { FV.cleanup(root) }
        let a = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg"), ("IMG_2034.jpg", "IMG_2034.jpg")])
        let b = try FV.folder(root, "李四", [("harbor_night.png", "harbor_night.png")])
        let before = try FV.tree(root)
        let m = try FV.model(a, [FV.inside("精修"), FV.beside("精修", .copy)])
        for i in 0..<20 {
            try FV.switchTo(m, i.isMultiple(of: 2) ? b : a)
            m.next()
            _ = m.fileMenu(.single)
        }
        m.settings.favoriteFolders = [FV.inside("交付"), FV.beside("不要")]
        await FV.idle()
        #expect(try FV.tree(root) == before)
    }

    @Test("源码扫描：建文件夹只在 performTransfer（和第二部分的新建文件夹）里；mkdir、rmdir、createDirectory 不出现在常用文件夹的代码里（FV-63、第 4 节）")
    func sourceScan() throws {
        let sources = try T5.sources()
        var hits: [String] = []
        let createAllowed: Set<String> = ["Model/FolderIO.swift", "Model/BrowserModel+Transfer.swift", "Model/BrowserModel+NewFolder.swift"]
        let favoriteFiles: Set<String> = ["Model/BrowserModel+Favorites.swift", "Model/FavoriteFolders.swift", "Views/FavoriteFoldersSettings.swift",
                                          "Model/BrowserModel+Transfer.swift"]
        let rawCalls = try Regex(#"\b(mkdir|rmdir)\(|createDirectory"#).wordBoundaryKind(.simple)
        // 默认的单词边界把 Darwin.mkdir 当成一个词，会漏数
        #expect("Darwin.mkdir(path, 0o777)".contains(rawCalls) && "FileManager.default.createDirectory(at: url)".contains(rawCalls))
        for file in sources {
            for (i, line) in file.lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                if line.contains("FolderIO.createFolder(") && !createAllowed.contains(file.path) {
                    hits.append("\(file.path):\(i + 1): \(line)")
                }
                if favoriteFiles.contains(file.path) && line.contains(rawCalls) {
                    hits.append("\(file.path):\(i + 1): \(line)")
                }
            }
        }
        #expect(hits.isEmpty, "\(hits.joined(separator: "\n"))")
        #expect(sources.first { $0.path == "Model/BrowserModel+Favorites.swift" }?.lines.contains { $0.contains("FolderIO.createFolder(") } == false)
    }
}
