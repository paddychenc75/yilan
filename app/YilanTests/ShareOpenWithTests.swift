import AppKit
import Foundation
import Testing
@testable import Yilan

// 共享…（v0.6 SH1）和打开方式（OW1）。测试进程里系统接口是假的：不弹共享面板、不启动别的应用

@MainActor
private func model(_ names: [String] = ["aurora.jpg", "IMG_2034.jpg", "river.mp4"]) throws -> (BrowserModel, FakeFileHandOff, URL) {
    let dir = try MetaFixtures.copy(names)
    let m = try T5.model(dir)
    let fake = FakeFileHandOff()
    m.handOff = fake
    return (m, fake, dir)
}

private let viewer = URL(fileURLWithPath: "/Applications/Fake Viewer.app"), editor = URL(fileURLWithPath: "/Applications/Fake Editor.app")

@Suite("共享和打开方式", .serialized)
struct ShareOpenWithTests {
    @Test("测试进程里默认就是假实现")
    @MainActor
    func fakeByDefault() throws {
        let m = try T5.model(try MetaFixtures.copy(["aurora.jpg"]))
        #expect(m.handOff is FakeFileHandOff)
    }

    @Test("应用列表：默认的排第一；不列一览自己；多选只列都能打开的、默认相同才标默认；没有就是空（OW1-02、OW1-03）")
    func list() {
        let own = URL(fileURLWithPath: "/Applications/Yilan.app")
        let a = URL(fileURLWithPath: "/A.app"), b = URL(fileURLWithPath: "/B.app"), c = URL(fileURLWithPath: "/C.app")
        let one = OpenWithList.make(perFile: [[a, own, b, c]], defaults: [b], excluding: own)
        #expect(one.map(\.url) == [b, a, c] && one.map(\.isDefault) == [true, false, false])
        let two = OpenWithList.make(perFile: [[a, b, c], [c, a]], defaults: [a, a], excluding: own)
        #expect(two.map(\.url) == [a, c] && two.first?.isDefault == true)
        let differ = OpenWithList.make(perFile: [[a, b], [a, b]], defaults: [a, b], excluding: own)
        #expect(differ.map(\.url) == [a, b] && !differ.contains { $0.isDefault })
        #expect(OpenWithList.make(perFile: [[a], [b]], defaults: [a, b], excluding: own).isEmpty)
        #expect(OpenWithList.make(perFile: [], defaults: [], excluding: own).isEmpty)
    }

    @Test("子菜单：默认的写「（默认）」、和其余之间一条分隔线，最后「其他…」；没有可用的应用时第一行置灰（OW1-02、OW1-04、设计稿 307）")
    @MainActor
    func submenu() throws {
        let (m, fake, _) = try model()
        let items = m.openWithItems()
        #expect(items.map { $0.isSeparator ? "—" : $0.title } == [
            String(format: String(localized: "openwith.default %@", defaultValue: "%@（默认）"), "Fake Viewer"), "—", "Fake Editor", "—",
            String(localized: "其他…", comment: "打开方式子菜单最后一项（TX-M14）"),
        ])
        #expect(items.first?.appIcon == viewer)
        fake.apps[try #require(m.current).url] = []
        let none = m.openWithItems()
        #expect(none.count == 3 && none[0].enabled == false
                && none[0].title == String(localized: "没有可用的应用", comment: "打开方式子菜单（TX-M15）") && none[2].enabled)
        // 菜单栏用缓存：作用对象没变时不再去问
        fake.apps = [:]
        #expect(m.openWithItems(cached: true) == none)
    }

    @Test("选一个应用：交给它打开作用对象（多选一起）；失败时顶部警告条（OW1-05、OW1-07）")
    @MainActor
    func open() async throws {
        let (m, fake, dir) = try model()
        m.perform(.openWithApp(editor))
        #expect(fake.opened.count == 1 && fake.opened[0].app == editor && fake.opened[0].urls.map(\.lastPathComponent) == ["aurora.jpg"])
        fake.openError = NSError(domain: "t", code: 1, userInfo: [NSLocalizedDescriptionKey: "打不开"])
        m.perform(.openWithApp(viewer))
        #expect(m.toast?.text == String(localized: "无法打开：\("打不开")", comment: "%@ 是系统给出的错误说明") && m.toast?.tone == .warning)
        // 多选
        m.setViewMode(.grid)
        m.selectAllInGrid()
        fake.openError = nil
        m.perform(.openWithApp(viewer))
        #expect(fake.opened.last?.urls.count == 3)
        // 文件不在原处：不交给应用，直接提示
        try FileManager.default.removeItem(at: dir.appendingPathComponent("river.mp4"))
        let before = fake.opened.count
        m.perform(.openWithApp(viewer))
        #expect(fake.opened.count == before)
    }

    @Test("「其他…」：面板说明文字单张 / 多选；取消什么都不做；选了就用它打开（OW1-06）")
    @MainActor
    func other() throws {
        let (m, fake, _) = try model()
        m.perform(.openWithOther)
        #expect(fake.panelMessages == [String(localized: "选择用来打开“\("aurora.jpg")”的应用", comment: "选择应用面板（TX-M16）；%@ 是文件名")])
        #expect(fake.opened.isEmpty)
        fake.chosen = editor
        m.setViewMode(.grid)
        m.selectAllInGrid()
        m.perform(.openWithOther)
        #expect(fake.panelMessages.last == String(localized: "选择用来打开这 \(3) 项的应用", comment: "选择应用面板，多选（TX-M17）；%lld 是数量"))
        #expect(fake.opened.last?.app == editor && fake.opened.last?.urls.count == 3)
    }

    @Test("共享：右键菜单在鼠标处、菜单栏在窗口中间；多选共享全部；不带 .xmp、不改文件、不出提示、不进撤销（SH1-02、SH1-03、SH1-05）")
    @MainActor
    func share() throws {
        let (m, fake, dir) = try model(["aurora.jpg", "IMG_2034.jpg", "river.mp4"])
        try Data("<x:xmpmeta/>".utf8).write(to: dir.appendingPathComponent("aurora.jpg.xmp"))
        let before = try T5.snapshot(dir)
        m.perform(.share)
        #expect(fake.shared.count == 1 && fake.shared[0].anchor == .mouse && fake.shared[0].urls.map(\.lastPathComponent) == ["aurora.jpg"])
        m.shareTargets(from: .windowCenter)
        #expect(fake.shared.last?.anchor == .windowCenter)
        m.setViewMode(.grid)
        m.selectAllInGrid()
        m.perform(.share)
        #expect(Set(fake.shared.last?.urls.map(\.lastPathComponent) ?? []) == ["aurora.jpg", "IMG_2034.jpg", "river.mp4"])
        #expect(m.toast == nil && m.undoHistory.entries.isEmpty)
        #expect(try T5.snapshot(dir) == before)
    }

    @Test("置灰：没有选中、文件不在原处；简洁模式里两项都在（SH1-04、SH1-06、OW1-08、OW1-09）")
    @MainActor
    func availability() throws {
        let (m, _, dir) = try model()
        func states(_ c: FileMenuContext) -> [Bool] {
            m.fileMenu(c).filter { $0.action == .share || $0.kind == .openWithMenu }.map(\.enabled)
        }
        #expect(states(.single) == [true, true] && states(.menuBarFile) == [true, true])
        m.setSimpleMode(true)
        #expect(states(.single) == [true, true] && states(.menuBarFile) == [true, true])
        m.setSimpleMode(false)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("aurora.jpg"))
        #expect(states(.single) == [false, false])
        m.setViewMode(.grid)
        m.deselectAllInGrid()
        #expect(states(.gridItem) == [false, false])
    }
}
