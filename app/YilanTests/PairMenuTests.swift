import Foundation
import Testing
@testable import Yilan

// v0.7 C15：合成一项的「在访达中显示」「打开方式」和菜单里的「只删除 …」「临时查看 RAW」
// （spec PR-81、PR-170 至 PR-178、PR-188、PR-191、PR-225、PR-226、PR-277；技术方案第四部分 3.23）。
// 系统接口是假的（FakeFileHandOff）：不打开访达、不启动别的应用

private let cam = CaptureRecord(wallClock: 1_000, make: "SONY", model: "ILCE-7M4", displayWidth: 60, displayHeight: 40)
private let live = CaptureRecord(livePhotoID: "L")

/// A.ARW + A.JPG、B.HEIC + B.MOV（实况）、C.ARW + C.HEIC、D.jpg（单独）；等后台验明
@MainActor
private func menuModel() async throws -> (BrowserModel, FakeFileHandOff, URL) {
    let folder = try CaptureFixtures.folder()
    let names = ["A.ARW", "A.JPG", "B.HEIC", "B.MOV", "C.ARW", "C.HEIC", "D.jpg"]
    for name in names { try Data(repeating: 1, count: 10).write(to: folder.appendingPathComponent(name)) }
    let table: [String: CaptureRecord] = ["A.ARW": cam, "A.JPG": cam, "B.HEIC": live, "B.MOV": live,
                                          "C.ARW": cam, "C.HEIC": cam, "D.jpg": cam]
    let m = BrowserModel(settings: pairSettings(), recents: RecentFolders(defaults: T5.suite().defaults))
    m.captureScheduler = CaptureScheduler(reader: NamedCaptureReader(table).reader)
    m.captureMemo = CaptureMemo()
    let fake = FakeFileHandOff()
    m.handOff = fake
    m.apply(FolderScanner.Result(folder: folder, items: try FolderScanner.scan(folder: folder), initialIndex: 0))
    #expect(await T5.waitFor { m.captureComplete })
    #expect(m.items.map(\.name) == ["A.JPG", "B.HEIC", "C.HEIC", "D.jpg"])
    return (m, fake, folder)
}

@MainActor
private func go(_ m: BrowserModel, _ name: String) { m.select(m.items.firstIndex { $0.name == name }) }

/// 一览自己拿到的地址（临时文件夹在 /var 下，一览记的是 /private/var）
@MainActor
private func file(_ m: BrowserModel, _ name: String) -> URL {
    m.allFiles.first { $0.name == name }!.url
}

/// 图标视图里点一下这一张（单选）
@MainActor
private func click(_ m: BrowserModel, _ name: String, command: Bool = false) {
    m.gridClick(m.items.first { $0.name == name }!.url, command: command, shift: false)
}

private func titles(_ items: [FileMenuItem]) -> [String] { items.map { $0.isSeparator ? "—" : $0.title } }

@Suite("同名文件：菜单（C15）", .serialized)
@MainActor
struct PairMenuTests {
    @Test("PR-81、PR-170：在访达中显示，合成的一项两个文件都选中；多选时每一项的文件都选中；单独的照常一个")
    func reveal() async throws {
        let (m, fake, folder) = try await menuModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        go(m, "A.JPG")
        m.perform(.reveal)
        #expect(fake.revealed.last?.map(\.lastPathComponent) == ["A.JPG", "A.ARW"])
        go(m, "B.HEIC")
        m.revealCurrentInFinder()   // 信息面板底部的按钮
        #expect(fake.revealed.last?.map(\.lastPathComponent) == ["B.HEIC", "B.MOV"])
        go(m, "D.jpg")
        m.perform(.reveal)
        #expect(fake.revealed.last?.map(\.lastPathComponent) == ["D.jpg"])
        m.setViewMode(.grid)
        m.selectAllInGrid()
        m.perform(.reveal)
        #expect(fake.revealed.last?.map(\.lastPathComponent) == ["A.JPG", "A.ARW", "B.HEIC", "B.MOV", "C.HEIC", "C.ARW", "D.jpg"])
    }

    @Test("PR-171 至 PR-173：RAW + JPEG 的打开方式分两段，小标题不能点；选 RAW 段里的应用打开的是 RAW，「其他…」也是这一段的文件")
    func openWithTwoSections() async throws {
        let (m, fake, folder) = try await menuModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        go(m, "A.JPG")
        let raw = file(m, "A.ARW"), jpg = file(m, "A.JPG")
        fake.apps[raw] = [FakeFileHandOff.editor]
        let items = m.openWithItems()
        let other = String(localized: "其他…", comment: "打开方式子菜单最后一项（TX-M14）")
        let viewer = String(format: String(localized: "openwith.default %@", defaultValue: "%@（默认）"), "Fake Viewer")
        let editorDefault = String(format: String(localized: "openwith.default %@", defaultValue: "%@（默认）"), "Fake Editor")
        #expect(titles(items) == ["JPEG · A.JPG", viewer, "—", "Fake Editor", "—", other, "—",
                                  "RAW · A.ARW", editorDefault, "—", other])
        let headers = items.filter { $0.kind == .header }
        #expect(headers.count == 2 && headers.allSatisfy { !$0.enabled })
        // RAW 段的应用：带着 RAW 文件
        let rawApp = try #require(items.first { $0.title == editorDefault })
        #expect(rawApp.action == .openWith(app: FakeFileHandOff.editor, file: raw))
        m.perform(try #require(rawApp.action))
        #expect(fake.opened.last?.urls == [raw] && fake.opened.last?.app == FakeFileHandOff.editor)
        // JPEG 段的应用
        let jpgApp = try #require(items.first { $0.title == viewer })
        m.perform(try #require(jpgApp.action))
        #expect(fake.opened.last?.urls == [jpg])
        // RAW 段的「其他…」：选应用面板写的是 RAW 的名字，选了就用它打开 RAW
        let rawOther = try #require(items.last)
        #expect(rawOther.action == .openWith(app: nil, file: raw))
        fake.chosen = FakeFileHandOff.viewer
        m.perform(try #require(rawOther.action))
        #expect(fake.panelMessages.last?.contains("A.ARW") == true)
        #expect(fake.opened.last?.urls == [raw] && fake.opened.last?.app == FakeFileHandOff.viewer)
        // 菜单栏用缓存：钥匙里带着两个文件
        #expect(m.openWithItems(cached: true) == items)
    }

    @Test("PR-171：配 HEIF 时上面一段写「HEIF · 文件名」；PR-174：实况照片不分两段、打开照片；多选、单独的照 0.6")
    func openWithOtherKinds() async throws {
        let (m, fake, folder) = try await menuModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        go(m, "C.HEIC")
        #expect(m.openWithItems().first?.title == "HEIF · C.HEIC")
        go(m, "B.HEIC")
        let liveItems = m.openWithItems()
        #expect(!liveItems.contains { $0.kind == .header })
        m.perform(try #require(liveItems.first?.action))
        #expect(fake.opened.last?.urls.map(\.lastPathComponent) == ["B.HEIC"])
        go(m, "D.jpg")
        #expect(!m.openWithItems().contains { $0.kind == .header })
        m.setViewMode(.grid)
        m.selectAllInGrid()
        #expect(!m.openWithItems().contains { $0.kind == .header })
    }

    @Test("PR-177、PR-178：只删除 RAW / JPEG / HEIF / 视频部分，按当前这一项给；单独的项没有；「⋯」和「显示」菜单里没有")
    func trashOnlyItems() async throws {
        let (m, _, folder) = try await menuModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        go(m, "A.JPG")
        let a = m.trashOnlyMenuItems(.single)
        #expect(titles(a) == [String(localized: "只删除 RAW"), String(localized: "只删除 JPEG")])
        #expect(a.map(\.action) == [.trashOnly(.raw), .trashOnly(.shownImage)] && a.allSatisfy(\.enabled))
        #expect(m.trashOnlyMenuItems(.menuBarFile) == a)
        #expect(m.trashOnlyMenuItems(.more).isEmpty && m.trashOnlyMenuItems(.menuBarView).isEmpty)
        go(m, "C.HEIC")
        #expect(titles(m.trashOnlyMenuItems(.single)) == [String(localized: "只删除 RAW"), String(localized: "只删除 HEIF")])
        go(m, "B.HEIC")
        let b = m.trashOnlyMenuItems(.single)
        #expect(titles(b) == [String(localized: "只删除视频部分")] && b.first?.action == .trashOnly(.video))
        go(m, "D.jpg")
        #expect(m.trashOnlyMenuItems(.single).isEmpty)
        // 图标视图单张：按右键的那一项
        m.setViewMode(.grid)
        click(m, "A.JPG")
        #expect(titles(m.trashOnlyMenuItems(.gridItem)) == titles(a))
    }

    @Test("PR-188：受保护时「只删除 …」是灰的，悬停说明写明哪个文件锁定；正在当场验明时也是灰的")
    func trashOnlyProtected() async throws {
        let (m, _, folder) = try await menuModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        go(m, "A.JPG")
        m.protectedURLs = [file(m, "A.ARW")]
        let items = m.trashOnlyMenuItems(.single)
        #expect(items.count == 2 && items.allSatisfy { !$0.enabled })
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(items.allSatisfy {
            $0.help == String(localized: "这一项受保护（\("A.ARW") 已锁定），先在访达的“显示简介”里取消“已锁定”。")
        })
        m.protectedURLs = [file(m, "A.ARW"), file(m, "A.JPG")]
        // v0.7 CW-31 文案统一，负责人 2026-12-08 同意
        #expect(m.trashOnlyMenuItems(.single).first?.help
                == String(localized: "这一项受保护（两个文件都已锁定），先在访达的“显示简介”里取消“已锁定”。"))
        m.protectedURLs = []
        #expect(m.trashOnlyMenuItems(.single).allSatisfy { $0.enabled && $0.help == nil })
        // 正在当场验明：一律是灰的（「临时查看 RAW」也是）
        m.pairCheckTask = Task { @Sendable in (Set<PairKey>(), Set<PairKey>()) }
        #expect(m.trashOnlyMenuItems(.single).allSatisfy { !$0.enabled })
        #expect(m.peekMenuItem(.single)?.enabled == false)
        m.pairCheckTask = nil
    }

    @Test("PR-191：多选里有 RAW + JPEG：「只删除 RAW（N 个）」，N 含受保护的；没有 RAW + JPEG 时没有")
    func trashOnlyBatch() async throws {
        let (m, _, folder) = try await menuModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        m.setViewMode(.grid)
        m.selectAllInGrid()
        m.protectedURLs = [file(m, "C.ARW")]
        let items = m.trashOnlyMenuItems(.gridItem)
        #expect(titles(items) == [String(localized: "只删除 RAW（\(2) 个）")])
        #expect(items.first?.action == .trashOnlyRAWBatch && items.first?.enabled == true)
        #expect(m.trashOnlyMenuItems(.menuBarFile) == items)
        // 只选实况和单独的
        click(m, "B.HEIC")
        click(m, "D.jpg", command: true)
        #expect(m.selectedItems.count == 2)
        #expect(m.trashOnlyMenuItems(.gridItem).isEmpty)
    }

    @Test("MN-07、MN-23、MN-24、MN-26 至 MN-28、MN-31、PR-276：「只删除 …」接在大图右键、图标视图单选 / 多选、菜单栏「文件」的「移到废纸篓」下面；「⋯」里没有；普通文件没有")
    func trashOnlyWired() async throws {
        let (m, _, folder) = try await menuModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        let trashOnly: (FileMenuItem) -> Bool = {
            switch $0.action {
            case .trashOnly?, .trashOnlyRAWBatch?: return true
            default: return false
            }
        }
        /// 菜单最后几行：「移到废纸篓」之后接着 tail（中间没有分隔线）
        func ends(_ menu: [FileMenuItem], with tail: [FileAction]) -> Bool {
            let n = tail.count
            guard menu.count > n else { return false }
            return menu[menu.count - n - 1].action == .trash && menu.suffix(n).map(\.action) == tail
        }
        go(m, "A.JPG")
        #expect(ends(m.fileMenu(.single), with: [.trashOnly(.raw), .trashOnly(.shownImage)]))
        #expect(ends(m.fileMenu(.menuBarFile), with: [.trashOnly(.raw), .trashOnly(.shownImage)]))
        #expect(!m.fileMenu(.more).contains(where: trashOnly))
        // 两处文字、可用与否一致（MN-32）
        #expect(m.fileMenu(.single).filter(trashOnly) == m.fileMenu(.menuBarFile).filter(trashOnly))
        go(m, "B.HEIC")
        #expect(ends(m.fileMenu(.single), with: [.trashOnly(.video)]))
        go(m, "D.jpg")
        #expect(ends(m.fileMenu(.single), with: []) && ends(m.fileMenu(.menuBarFile), with: []))
        #expect(!m.fileMenu(.single).contains(where: trashOnly))
        // 图标视图单选、多选
        m.setViewMode(.grid)
        click(m, "C.HEIC")
        #expect(ends(m.fileMenu(.gridItem), with: [.trashOnly(.raw), .trashOnly(.shownImage)]))
        #expect(ends(m.fileMenu(.menuBarFile), with: [.trashOnly(.raw), .trashOnly(.shownImage)]))
        m.selectAllInGrid()
        #expect(ends(m.fileMenu(.gridItem), with: [.trashOnlyRAWBatch]))
        #expect(ends(m.fileMenu(.menuBarFile), with: [.trashOnlyRAWBatch]))
        #expect(m.fileMenu(.gridItem).last?.title == String(localized: "只删除 RAW（\(2) 个）"))
        #expect(!m.fileMenu(.more).contains(where: trashOnly))
        click(m, "B.HEIC")
        click(m, "D.jpg", command: true)
        #expect(ends(m.fileMenu(.gridItem), with: []))
    }

    @Test("MN-33：确认框开着、批量进行中、正在编辑、主窗口不在前时「只删除 …」是灰的，和「移到废纸篓」一致")
    func trashOnlyDisabledWhenBusy() async throws {
        let (m, _, folder) = try await menuModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        go(m, "A.JPG")
        #expect(m.trashOnlyMenuItems(.single).allSatisfy { $0.enabled })
        m.mainWindowIsKey = false
        #expect(m.trashOnlyMenuItems(.menuBarFile).allSatisfy { !$0.enabled })
        m.mainWindowIsKey = true
        m.pendingDelete = m.current
        #expect(m.trashOnlyMenuItems(.single).allSatisfy { !$0.enabled })
        m.pendingDelete = nil
        m.batchProgress = BatchProgress(kind: .copy, total: 2)
        #expect(m.trashOnlyMenuItems(.single).allSatisfy { !$0.enabled })
        m.batchProgress = nil
        m.setViewMode(.grid)
        m.selectAllInGrid()
        #expect(m.trashOnlyMenuItems(.gridItem).first?.enabled == true)
        m.mainWindowIsKey = false
        #expect(m.trashOnlyMenuItems(.gridItem).first?.enabled == false)
        m.mainWindowIsKey = true
    }

    @Test("PR-180、PR-193：菜单里点「只删除 …」转到 trashOnly / trashOnlyRAWBatch：单张按「删除前确认」弹单张确认框，名字是要删的那个；多选一定弹确认框")
    func trashOnlyPerform() async throws {
        let (m, _, folder) = try await menuModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        m.settings.confirmBeforeDelete = true
        go(m, "A.JPG")
        let raw = try #require(m.fileMenu(.single).first { $0.action == .trashOnly(.raw) }?.action)
        m.perform(raw)
        #expect(await T5.waitFor { m.pendingDelete != nil })
        #expect(m.pendingDelete?.name == "A.ARW")
        m.cancelDelete()
        #expect(FileManager.default.fileExists(atPath: file(m, "A.ARW").path))
        m.setViewMode(.grid)
        m.selectAllInGrid()
        let batch = try #require(m.fileMenu(.gridItem).last?.action)
        #expect(batch == .trashOnlyRAWBatch)
        m.perform(batch)
        #expect(await T5.waitFor { m.pendingBatchDelete != nil })
        m.cancelBatchDelete()
        #expect(FileManager.default.fileExists(atPath: file(m, "A.ARW").path))
        #expect(FileManager.default.fileExists(atPath: file(m, "C.ARW").path))
    }

    @Test("PR-225、PR-226、PR-277：「临时查看 RAW」大图右键只对 RAW + JPEG 有；图标视图右键没有；「显示」菜单一直有、不能用时是灰的")
    func peekItem() async throws {
        let (m, _, folder) = try await menuModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        let peek = String(localized: "临时查看 RAW")
        go(m, "A.JPG")
        #expect(m.peekMenuItem(.single)?.title == peek && m.peekMenuItem(.single)?.action == .peekOther)
        #expect(m.peekMenuItem(.menuBarView)?.enabled == true)
        #expect(m.peekMenuItem(.more) == nil && m.peekMenuItem(.menuBarFile) == nil)
        go(m, "B.HEIC")
        #expect(m.peekMenuItem(.single) == nil)
        #expect(m.peekMenuItem(.menuBarView).map { $0.title == peek && !$0.enabled } == true)
        m.setViewMode(.grid)
        click(m, "A.JPG")
        #expect(m.peekMenuItem(.gridItem) == nil)
        #expect(m.peekMenuItem(.menuBarView)?.enabled == false)
        // 「显示」菜单不在文件操作那份清单里
        #expect(m.fileMenu(.menuBarView).isEmpty)
    }
}
