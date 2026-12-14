import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 SP1 拷贝文件名（spec SP-18 至 SP-27、SP-43、MN-01、MN-17、MN-21；技术方案第三部分 2.12、6.1）。
// 剪贴板用自己建的 NSPasteboard(name:)，不碰系统剪贴板

private let cam = CaptureRecord(wallClock: 1_000, make: "SONY", model: "ILCE-7M4", displayWidth: 60, displayHeight: 40)
private let live = CaptureRecord(livePhotoID: "L")

/// A.ARW + A.JPG（RAW + JPEG）、B.HEIC + B.MOV（实况）、IMG.1.JPG、D.jpg、D.png、d.heic（盘不分大小写，d 和 D 用不同的扩展名）；等后台验明
@MainActor
private func namesModel() async throws -> (BrowserModel, URL) {
    let folder = try CaptureFixtures.folder()
    let names = ["A.ARW", "A.JPG", "B.HEIC", "B.MOV", "IMG.1.JPG", "D.jpg", "D.png", "d.heic"]
    for name in names { try Data(repeating: 1, count: 10).write(to: folder.appendingPathComponent(name)) }
    let table: [String: CaptureRecord] = ["A.ARW": cam, "A.JPG": cam, "B.HEIC": live, "B.MOV": live]
    let m = BrowserModel(settings: pairSettings(), recents: RecentFolders(defaults: T5.suite().defaults))
    m.captureScheduler = CaptureScheduler(reader: NamedCaptureReader(table).reader)
    m.captureMemo = CaptureMemo()
    m.apply(FolderScanner.Result(folder: folder, items: try FolderScanner.scan(folder: folder), initialIndex: 0))
    #expect(await T5.waitFor { m.captureComplete })
    return (m, folder)
}

private func board() -> NSPasteboard { NSPasteboard(name: .init("yilan-test-names-\(UUID().uuidString)")) }

@MainActor
private func click(_ m: BrowserModel, _ name: String, command: Bool = false) {
    m.gridClick(m.items.first { $0.name == name }!.url, command: command, shift: false)
}

@Suite("拷贝文件名（SP1）", .serialized)
@MainActor
struct CopyFileNamesTests {
    @Test("去扩展名只去最后一个“.”；没有扩展名的原样；去掉后完全相同（区分大小写）的只留第一次出现的（SP-23、SP-24、SP-43）")
    func lines() {
        #expect(BrowserModel.fileNameLines(["IMG.1.JPG", "noext", "A.jpg", "A.png", "a.jpg", "😀 全角　名字 1.heic", "IMG.1.cr3"])
                == ["IMG.1", "noext", "A", "a", "😀 全角　名字 1"])
        #expect(BrowserModel.fileNameLines([]) == [])
        // 一千项一次拷完
        let many = (0..<1000).map { "DSC_\($0).ARW" }
        #expect(BrowserModel.fileNameLines(many).count == 1000)
    }

    @Test("开关已打开：菜单栏“文件”里“拷贝文件路径”下面一行“拷贝文件名”，默认没有键；右键菜单、“⋯”里没有（SP-18、SP-27、MN-01、MN-21）")
    func menu() async throws {
        #expect(BuildFeature.copyFileNames.isBuilt)
        let (m, folder) = try await namesModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = m.fileMenu(.menuBarFile)
        let path = try #require(file.firstIndex { $0.action == .copyPath })
        #expect(file[path + 1].action == .copyFileNames)
        #expect(file[path + 1].title == String(localized: "拷贝文件名"))
        #expect(file[path + 1].shortcut == nil)
        for context in [FileMenuContext.single, .more, .gridItem] {
            #expect(!m.fileMenu(context).contains { $0.action == .copyFileNames }, "\(context)")
        }
    }

    @Test("大图视图：拷当前这一张，一行、不带扩展名、末尾没有换行；剪贴板原来的内容被替换；提示“已拷贝 1 个文件名”（SP-19、SP-21、SP-25、SP-43）")
    func gallery() async throws {
        let (m, folder) = try await namesModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        m.select(m.items.firstIndex { $0.name == "IMG.1.JPG" })
        let pb = board()
        pb.clearContents()
        pb.setString("旧的", forType: .string)
        #expect(m.canCopyFileNames)
        m.copyFileNames(pasteboard: pb)
        #expect(pb.string(forType: .string) == "IMG.1")
        #expect(m.toast?.text == String(localized: "已拷贝 \(1) 个文件名"))
    }

    @Test("图标视图：选中的全部，按列表顺序；合成的一项只出一行；同名不同扩展名的只出一行（SP-19、SP-22、SP-24、SP-25）")
    func grid() async throws {
        let (m, folder) = try await namesModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(m.items.count == 6)
        m.setViewMode(.grid, remember: false)
        // 乱序点选：拷出来仍按列表顺序
        click(m, "IMG.1.JPG")
        for name in ["D.png", "A.JPG", "B.HEIC", "D.jpg", "d.heic"] { click(m, name, command: true) }
        let expected = BrowserModel.fileNameLines(m.items.map(\.name))
        let pb = board()
        m.copyFileNames(pasteboard: pb)
        let text = try #require(pb.string(forType: .string))
        #expect(text == expected.joined(separator: "\n"))
        #expect(!text.hasSuffix("\n"))
        // A（RAW + JPEG）、B（实况）各一行，D.jpg 和 D.png 一行，d.heic 另一行（区分大小写）
        #expect(Set(text.split(separator: "\n").map(String.init)) == ["A", "B", "d", "D", "IMG.1"])
        #expect(m.toast?.text == String(localized: "已拷贝 \(5) 个文件名"))
    }

    @Test("文件已经不在原处也照样拷名字，不碰文件（SP-26）")
    func missingFile() async throws {
        let (m, folder) = try await namesModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        m.select(m.items.firstIndex { $0.name == "D.jpg" })
        try FileManager.default.removeItem(at: folder.appendingPathComponent("D.jpg"))
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        let pb = board()
        m.copyFileNames(pasteboard: pb)
        #expect(pb.string(forType: .string) == "D")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == before)
    }

    @Test("灰的、按键没有反应：图标视图没有选中、批量进行中、确认框开着、主窗口不在最前、正在删除确认（SP-20、MN-17）")
    func disabled() async throws {
        let (m, folder) = try await namesModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        func item() -> FileMenuItem? { m.fileMenu(.menuBarFile).first { $0.action == .copyFileNames } }
        func blocked(_ why: String) {
            let pb = board()
            pb.clearContents()
            pb.setString("旧的", forType: .string)
            #expect(!m.canCopyFileNames, "\(why)")
            #expect(item()?.enabled == false, "\(why)")
            #expect(!m.isShortcutEnabled(.copyFileNames), "\(why)")
            m.copyFileNames(pasteboard: pb)
            #expect(pb.string(forType: .string) == "旧的", "\(why)")
        }
        #expect(m.canCopyFileNames && item()?.enabled == true && m.isShortcutEnabled(.copyFileNames))
        m.mainWindowIsKey = false
        blocked("主窗口不在最前")
        m.mainWindowIsKey = true
        m.batchProgress = BatchProgress(kind: .copy, total: 2)
        blocked("批量进行中")
        m.batchProgress = nil
        m.pendingDelete = m.current
        blocked("删除确认框")
        m.pendingDelete = nil
        m.setViewMode(.grid, remember: false)
        m.deselectAllInGrid()
        blocked("图标视图没有选中")
        click(m, "A.JPG")
        #expect(m.canCopyFileNames)
    }

    @Test("没有打开文件夹：灰的（SP-20、MN-17）")
    func welcome() {
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        #expect(!m.canCopyFileNames)
        #expect(m.fileMenu(.menuBarFile).first { $0.action == .copyFileNames }?.enabled == false)
    }
}
