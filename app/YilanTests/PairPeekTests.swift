import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 C17：临时查看 RAW（spec PR-224 至 PR-241、MN-15、MN-23；技术方案第四部分 3.17）。
// 只让大图去解另一个文件，current 不变。写文件、删文件只在 /tmp 下新建的文件夹里做，删除进测试进程的假废纸篓

/// A.JPG（2400 × 1800）+ A.ARW（4032 × 3024，内容是 JPEG，按扩展名算 RAW）、B.jpg；
/// arwBody 不为空时 A.ARW 写这段内容（读不出来的 RAW）
@MainActor
private func peekModel(_ label: String, arwBody: Data? = nil, confirm: Bool = true) async throws -> (BrowserModel, URL) {
    let dir = try pairTmpFolder("peek-\(label)", [])
    let sample = MetaFixtures.sample
    try FileManager.default.copyItem(at: sample.appendingPathComponent("IMG_2034.jpg"), to: dir.appendingPathComponent("A.JPG"))
    if let arwBody {
        try arwBody.write(to: dir.appendingPathComponent("A.ARW"))
    } else {
        try FileManager.default.copyItem(at: sample.appendingPathComponent("aurora.jpg"), to: dir.appendingPathComponent("A.ARW"))
    }
    try FileManager.default.copyItem(at: sample.appendingPathComponent("IMG_2052.jpg"), to: dir.appendingPathComponent("B.jpg"))
    let settings = pairSettings()
    settings.confirmBeforeDelete = confirm
    let m = try pairModel(dir, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]), settings: settings)
    #expect(m.items.map(\.name) == ["A.JPG", "B.jpg"])
    #expect(await T5.waitFor { m.displayedItem?.name == "A.JPG" && m.displayed != nil })
    return (m, dir)
}

@Suite("同名文件：临时查看 RAW（C17）", .serialized)
@MainActor
struct PairPeekTests {
    private var peekTitle: String { String(localized: "临时查看 RAW", comment: "菜单项（PR-225）") }
    private var backTitle: String { String(localized: "回到 JPEG", comment: "菜单项：临时查看 RAW 时回到显示的那个（PR-230）") }

    @Test("PR-228、PR-229、PR-230：点了以后大图要的是 RAW、current 不变；RAW 解出来前画面保持 JPEG（正在载入），解出来后换成 RAW；菜单变「回到 JPEG」")
    func peekShowsRAW() async throws {
        let (m, dir) = try await peekModel("show")
        defer { try? FileManager.default.removeItem(at: dir) }
        let jpeg = try #require(m.current)
        #expect(m.peekMenuItem(.single)?.title == peekTitle && m.peekMenuItem(.menuBarView)?.enabled == true)
        m.perform(.peekOther)
        #expect(m.peekingOther && m.stageItem?.name == "A.ARW" && m.current == jpeg)
        // 还没解出来：画面仍是 JPEG，没有换成占位图
        #expect(m.peekLoading && m.displayedItem == jpeg && m.displayed != nil && m.placeholder == nil)
        #expect(await T5.waitFor { m.displayedItem?.name == "A.ARW" })
        #expect(!m.peekLoading && m.current == jpeg && m.failure == nil)
        #expect(m.displayed?.pixelSize == CGSize(width: 4032, height: 3024))
        #expect(m.peekMenuItem(.single)?.title == backTitle)
        #expect(m.peekMenuItem(.menuBarView)?.title == backTitle)
        // 信息面板那一组下面的话换掉（PR-234）
        #expect(m.currentPair?.note == String(localized: "现在临时显示的是 RAW，切到别的文件后回到 JPEG。",
                                               comment: "信息面板「这一项的两个文件」下面的说明：正在临时查看 RAW（PR-234）"))
        // 右键菜单里排在「显示信息」上面（MN-23）
        let menu = m.fileMenu(.single)
        let peekAt = try #require(menu.firstIndex { $0.action == .peekOther })
        #expect(menu[peekAt + 1].action == .toggleInfo)
    }

    @Test("PR-231：再点一次（小标、「RAW + JPEG」、菜单都是这一个动作）当场回到 JPEG 的画面，菜单变回「临时查看 RAW」")
    func backToJPEG() async throws {
        let (m, dir) = try await peekModel("back")
        defer { try? FileManager.default.removeItem(at: dir) }
        let jpeg = try #require(m.current)
        m.togglePeekOther()
        #expect(await T5.waitFor { m.displayedItem?.name == "A.ARW" })
        m.togglePeekOther()
        #expect(!m.peekingOther && m.stageItem == jpeg && m.displayedItem == jpeg && m.displayed != nil)
        #expect(m.displayed?.pixelSize == CGSize(width: 2400, height: 1800))
        #expect(m.peekMenuItem(.single)?.title == peekTitle)
        #expect(m.currentPair?.note == String(localized: "显示的是 JPEG。删除、移动、复制到文件夹时两个文件一起走。",
                                               comment: "信息面板「这一项的两个文件」下面的说明"))
    }

    @Test("PR-232：next() 再 previous() 后回到 JPEG；进图标视图、进编辑也恢复，编辑的是 JPEG")
    func autoRestore() async throws {
        let (m, dir) = try await peekModel("restore")
        defer { try? FileManager.default.removeItem(at: dir) }
        let jpeg = try #require(m.current)
        m.togglePeekOther()
        #expect(await T5.waitFor { m.displayedItem?.name == "A.ARW" })
        m.next()
        #expect(!m.peekingOther && m.current?.name == "B.jpg")
        m.previous()
        #expect(!m.peekingOther && m.current == jpeg)
        #expect(await T5.waitFor { m.displayedItem == jpeg && m.displayed != nil })
        // 进图标视图
        m.togglePeekOther()
        #expect(await T5.waitFor { m.displayedItem?.name == "A.ARW" })
        m.setViewMode(.grid)
        #expect(!m.peekingOther && m.peekMenuItem(.gridItem) == nil && m.peekMenuItem(.menuBarView)?.enabled == false)
        m.setViewMode(.gallery)
        #expect(await T5.waitFor { m.displayedItem == jpeg && m.displayed != nil })
        // 进编辑：当场回到 JPEG，编辑的是 JPEG 的画面
        m.togglePeekOther()
        #expect(await T5.waitFor { m.displayedItem?.name == "A.ARW" })
        m.enterEdit()
        #expect(!m.peekingOther && m.edit?.item == jpeg)
        #expect(m.edit?.imageSize == PixelSize(CGSize(width: 2400, height: 1800)))
        m.cancelEdit()
    }

    @Test("ZM-42、PR-233：放大着临时看 RAW，RAW 照同样的比例；切到下一张恢复 JPEG，是适应窗口")
    func zoomedPeekThenSwitch() async throws {
        let (m, dir) = try await peekModel("zoom")
        defer { try? FileManager.default.removeItem(at: dir) }
        let view = ImageStageView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
        view.layout()
        m.stageView = view
        // 像 RootView 那样换上模型正在显示的画面，带的是 m.stageCarry
        func feed() throws {
            let d = try #require(m.displayed), item = try #require(m.displayedItem)
            view.setContent(.init(url: item.url, image: d.image, pixelSize: d.pixelSize, frames: [], frameDurations: [],
                                  allowsUpscale: false, identity: ObjectIdentifier(d), keepsZoom: true), carry: m.stageCarry)
        }
        try feed()
        view.apply(.percent200)
        m.togglePeekOther()
        #expect(m.stageCarry?.scale == 2)
        #expect(await T5.waitFor { m.displayedItem?.name == "A.ARW" })
        try feed()
        if case .zoomed(let c) = view.zoomSnapshot { #expect(c.scale == 2) } else { Issue.record("RAW 没有照 200% 摆") }
        m.next()
        #expect(!m.peekingOther && !m.peekToggled && m.stageCarry == nil)
        #expect(await T5.waitFor { m.displayedItem?.name == "B.jpg" && m.displayed != nil })
        try feed()
        #expect(view.zoomSnapshot == .fit)
        // 回到 A：显示 JPEG、适应窗口
        m.previous()
        #expect(await T5.waitFor { m.displayedItem?.name == "A.JPG" && m.displayed != nil })
        try feed()
        #expect(view.zoomSnapshot == .fit && m.stageCarry == nil)
    }

    @Test("PR-235、PR-236：看着 RAW 时删除作用于两个文件；拷贝、共享这些只对 JPEG")
    func operationsUseWholeItem() async throws {
        let (m, dir) = try await peekModel("ops", confirm: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        m.togglePeekOther()
        #expect(await T5.waitFor { m.displayedItem?.name == "A.ARW" })
        #expect(m.handOffTargets.map(\.name) == ["A.JPG"])
        let board = NSPasteboard(name: NSPasteboard.Name("yilan-test-\(UUID().uuidString)"))
        m.copyFiles(m.handOffTargets, pasteboard: board)
        #expect(board.pasteboardItems?.compactMap { $0.string(forType: .string) }.map { ($0 as NSString).lastPathComponent } == ["A.JPG"])
        m.perform(.trash)
        #expect(await T5.waitFor { !m.trashBusy && m.items.map(\.name) == ["B.jpg"] })
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("A.JPG").path))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("A.ARW").path))
        #expect(!m.peekingOther && m.current?.name == "B.jpg")
    }

    @Test("PR-238：RAW 读不出来，画面保持 JPEG、回到 JPEG 的状态，出警告条")
    func unreadableRAW() async throws {
        let (m, dir) = try await peekModel("bad", arwBody: Data("not a raw".utf8))
        defer { try? FileManager.default.removeItem(at: dir) }
        let jpeg = try #require(m.current)
        m.togglePeekOther()
        #expect(await T5.waitFor { !m.peekingOther })
        #expect(m.displayedItem == jpeg && m.displayed != nil && m.failure == nil)
        #expect(m.toast?.text == String(localized: "无法显示 RAW：\("A.ARW") 读不出来",
                                         comment: "警告条：临时查看 RAW 时 RAW 读不出来（PR-238）；%@ 是 RAW 文件名"))
    }

    @Test("PR-224、PR-226：单独的照片没有这一项，「显示」菜单里是灰的；幻灯片开始时回到 JPEG")
    func availability() async throws {
        let (m, dir) = try await peekModel("avail")
        defer { try? FileManager.default.removeItem(at: dir) }
        m.next()
        #expect(m.peekMenuItem(.single) == nil)
        #expect(m.peekMenuItem(.menuBarView).map { $0.title == peekTitle && !$0.enabled } == true)
        m.togglePeekOther()
        #expect(!m.peekingOther)
        m.previous()
        m.togglePeekOther()
        #expect(m.peekingOther)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.toggleSlideshow()
        #expect(m.slideshow != nil && !m.peekingOther && m.stageItem == m.current)
        m.stopSlideshow()
    }
}
