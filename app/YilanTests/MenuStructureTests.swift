import AppKit
import Foundation
import Testing
@testable import Yilan

// 菜单结构（v0.6 spec CM、MB；设计稿 302 方案 A、303–308）。
// 菜单描述里 v0.6 新项目已经占好位置；功能做出来之前由 AppFeature.isBuilt 挡住，不出现（CM-16）。
// 这里核对两件事：描述本身的分组和顺序（假设全部功能都做出来了）；现在用户真正看到的菜单（新项目都不出现）

/// 一项的简写：分隔线「—」，操作写操作名，子菜单写「▸标题」，色点一排写「色点」；按住 ⌥ 的备用项写成「copy/⌥copyPath」
@MainActor
private func tokens(_ items: [FileMenuItem]) -> [String] {
    items.map { item in
        switch item.kind {
        case .separator: "—"
        case .action(let a): item.alternate.map { "\(a)/⌥\($0.action)" } ?? "\(a)"
        case .submenu, .openWithMenu: "▸" + item.title
        case .tagRow: "色点"
        }
    }
}

/// 全部功能都做出来时，某种模式下的菜单（只按简洁模式过滤）
@MainActor
private func designed(_ m: BrowserModel, _ context: FileMenuContext) -> [FileMenuItem] {
    BrowserModel.tidy(m.fileMenuDescription(context).filter { $0.feature.map(m.has) ?? true })
}

private let openWith = "▸" + String(localized: "打开方式")

@MainActor
private func galleryModel(_ name: String) async throws -> BrowserModel {
    let dir = try MetaFixtures.copy(["aurora.jpg", "river.mp4", "IMG_2034.jpg"])
    let jpeg = try Data(contentsOf: MetaFixtures.sample.appendingPathComponent("aurora.jpg"))
    try (Data(repeating: 7, count: 4096) + jpeg + Data(repeating: 7, count: 8192)).write(to: dir.appendingPathComponent("DSC_0001.x3f"))
    let m = try T5.model(dir)
    m.select(m.items.firstIndex { $0.name == name })
    _ = await T5.waitFor { m.displayedItem == m.current }
    return m
}

@Suite("菜单结构：方案 A 的分组和顺序")
struct MenuStructureTests {
    @Test("画廊 · 图片（CM-01）：拷贝组 → 拿去用 → 旋转 / 编辑 / 信息 → 复制 / 移动 → 标记 → 移到废纸篓")
    @MainActor
    func galleryImage() async throws {
        let m = try await galleryModel("aurora.jpg")
        #expect(tokens(designed(m, .single)) == [
            "reveal", "copy/⌥copyPath", "—",
            "setWallpaper", "share", openWith, "—",
            "rotateLeft", "rotateRight", "edit", "toggleInfo", "—",
            "copyTo", "moveTo", "—",
            "色点", "tagsPanel", "protect", "—",
            "trash",
        ])
        // 快捷键只是显示（CM-18）：新项目没有快捷键
        let items = designed(m, .single)
        for action in [FileAction.setWallpaper, .share, .tagsPanel, .protect] {
            #expect(items.first { $0.action == action }?.shortcut == nil)
        }
        #expect(items.first { $0.title == String(localized: "打开方式") }?.shortcut == nil)
    }

    @Test("画廊 · RAW（CM-03）：「编辑」的位置换成「导出为 JPEG ⇧⌘E」，不再有灰掉的「编辑」")
    @MainActor
    func galleryRaw() async throws {
        let m = try await galleryModel("DSC_0001.x3f")
        _ = await T5.waitFor { m.showingCameraPreview }
        let items = designed(m, .single)
        #expect(tokens(items) == [
            "reveal", "copy/⌥copyPath", "—",
            "setWallpaper", "share", openWith, "—",
            "rotateLeft", "rotateRight", "exportJPEG", "toggleInfo", "—",
            "copyTo", "moveTo", "—",
            "色点", "tagsPanel", "protect", "—",
            "trash",
        ])
        #expect(items.first { $0.action == .exportJPEG }?.shortcut == MenuShortcut(key: "e", command: true, shift: true))
        // 现在用户看到的菜单同样没有「编辑」
        #expect(!m.fileMenu(.single).contains { $0.action == .edit })
    }

    @Test("画廊 · 视频（CM-04）：条目同图片；设为桌面壁纸、编辑置灰")
    @MainActor
    func galleryVideo() async throws {
        let m = try await galleryModel("river.mp4")
        let items = designed(m, .single)
        #expect(tokens(items) == tokens(designed(try await galleryModel("aurora.jpg"), .single)))
        #expect(items.first { $0.action == .setWallpaper }?.enabled == false)
        #expect(items.first { $0.action == .edit }?.enabled == false)
        #expect(items.first { $0.action == .share }?.enabled == true)
        #expect(items.first { $0.action == .rotateLeft }?.enabled == true)
    }

    @Test("图标视图 · 选中一张（CM-08）和多选（CM-09）")
    @MainActor
    func grid() async throws {
        let m = try await galleryModel("aurora.jpg")
        m.setViewMode(.grid)
        m.gridClick(try #require(m.items.first { $0.name == "aurora.jpg" }).url, command: false, shift: false)
        #expect(tokens(designed(m, .gridItem)) == [
            "reveal", "copy/⌥copyPath", "—",
            "setWallpaper", "share", openWith, "—",
            "toggleInfo", "—",
            "copyTo", "moveTo", "—",
            "色点", "tagsPanel", "protect", "—",
            "trash",
        ])
        m.gridClick(try #require(m.items.first { $0.name == "DSC_0001.x3f" }).url, command: false, shift: false)
        #expect(tokens(designed(m, .gridItem)).prefix(9) == [
            "reveal", "copy/⌥copyPath", "—", "setWallpaper", "share", openWith, "—", "exportJPEG", "toggleInfo",
        ])
        m.selectAllInGrid()
        let multi = designed(m, .gridItem)
        #expect(tokens(multi) == [
            "reveal", "copy/⌥copyPath", "—",
            "setWallpaper", "share", openWith, "—",
            "copyTo", "moveTo", "—",
            "色点", "tagsPanel", "protect", "—",
            "trash",
        ])
        let n = m.grid.selection.count
        #expect(multi.first { $0.action == .setWallpaper }?.enabled == false)
        #expect(multi.first { $0.action == .copy }?.alternate?.title == String(localized: "拷贝 \(n) 个文件路径"))
        #expect(multi.first { $0.action == .protect }?.title == String(localized: "保护 \(n) 项", comment: "菜单：保护多个文件；%lld 是数量"))
    }

    @Test("简洁模式（CM-12 至 CM-14）：只剩拷贝组、拿去用、旋转 / 信息、移到废纸篓")
    @MainActor
    func simple() async throws {
        for name in ["aurora.jpg", "DSC_0001.x3f", "river.mp4"] {
            let m = try await galleryModel(name)
            m.setSimpleMode(true)
            let items = designed(m, .single)
            #expect(tokens(items) == [
                "reveal", "copy/⌥copyPath", "—",
                "setWallpaper", "share", openWith, "—",
                "rotateLeft", "rotateRight", "toggleInfo", "—",
                "trash",
            ], "\(name)")
            #expect(items.first { $0.action == .setWallpaper }?.enabled == (name != "river.mp4"))
        }
        let m = try await galleryModel("aurora.jpg")
        m.setSimpleMode(true)
        m.setViewMode(.grid)
        m.gridClick(try #require(m.items.first { $0.name == "aurora.jpg" }).url, command: false, shift: false)
        #expect(tokens(designed(m, .gridItem)) == [
            "reveal", "copy/⌥copyPath", "—", "setWallpaper", "share", openWith, "—", "toggleInfo", "—", "trash",
        ])
        m.selectAllInGrid()
        #expect(tokens(designed(m, .gridItem)) == [
            "reveal", "copy/⌥copyPath", "—", "setWallpaper", "share", openWith, "—", "trash",
        ])
    }

    @Test("「⋯」菜单这一版不变（CM-17）：「拷贝文件路径」仍单独一行，没有新项目")
    @MainActor
    func more() async throws {
        let m = try await galleryModel("aurora.jpg")
        #expect(tokens(designed(m, .more)) == ["reveal", "copy", "copyPath", "—", "trash", "—", "open"])
        let raw = try await galleryModel("DSC_0001.x3f")
        _ = await T5.waitFor { raw.showingCameraPreview }
        #expect(tokens(designed(raw, .more)) == ["reveal", "copy", "copyPath", "—", "exportJPEG", "trash", "—", "open"])
    }

    @Test("菜单栏「文件」（MB-01、MB-04）：评星、标签、保护一组；拷贝文件路径仍单独一行 ⌥⌘C；编辑和导出为 JPEG 都列出")
    @MainActor
    func menuBarFile() async throws {
        let m = try await galleryModel("aurora.jpg")
        let items = designed(m, .menuBarFile)
        #expect(tokens(items) == [
            "▸" + String(localized: "评星"), "▸" + String(localized: "标签"), "protect", "—",
            "reveal", "copyPath", "—",
            "setWallpaper", "share", openWith, "—",
            "rotateRight", "rotateLeft", "edit", "exportJPEG", "—",
            "copyTo", "moveTo", "—",
            "trash",
        ])
        #expect(items.first { $0.action == .copyPath }?.shortcut == MenuShortcut(key: "c", command: true, option: true))
        // 标签子菜单：⌃1–⌃7、清除全部标签 ⌃0、标签…（MB-02）
        let tags = try #require(items.first { $0.title == String(localized: "标签") }?.submenu)
        #expect(tokens(tags) == TagColor.displayOrder.map { "\(FileAction.tag(.color($0)))" } + ["—", "clearTags", "—", "tagsPanel"])
        #expect(tags.prefix(7).map(\.title) == TagColor.displayOrder.map(m.colorTagName))
        #expect(tags.first?.shortcut == MenuShortcut(key: "1", control: true))
        #expect(tags.first { $0.action == .clearTags }?.shortcut == MenuShortcut(key: "0", control: true))
        m.setSimpleMode(true)
        #expect(tokens(designed(m, .menuBarFile)) == [
            "reveal", "copyPath", "—", "setWallpaper", "share", openWith, "—", "rotateRight", "rotateLeft", "—", "trash",
        ])
    }

    @Test("这一版用户看到的菜单：新项目都不出现，分隔线不连续、不在首尾（CM-16）")
    @MainActor
    func builtOnly() async throws {
        let m = try await galleryModel("aurora.jpg")
        #expect(tokens(m.fileMenu(.single)) == [
            "reveal", "copy/⌥copyPath", "—", "setWallpaper", "share", openWith, "—",
            "rotateLeft", "rotateRight", "edit", "toggleInfo", "—", "copyTo", "moveTo", "—", "色点", "tagsPanel", "—", "trash",
        ])
        for simple in [false, true] {
            m.setSimpleMode(simple)
            for context in [FileMenuContext.single, .more, .gridItem, .menuBarFile] {
                let t = tokens(m.fileMenu(context))
                #expect(t.first != "—" && t.last != "—")
                #expect(!zip(t, t.dropFirst()).contains { $0 == "—" && $1 == "—" })
                #expect(!m.fileMenu(context).contains { $0.feature.map { !$0.isBuilt } ?? false })
            }
        }
    }

    @Test("分隔线整理：去掉开头、结尾和连续的分隔线，子菜单里同样")
    @MainActor
    func tidy() {
        let a = FileMenuItem(kind: .action(.reveal), title: "a")
        let sub = FileMenuItem(kind: .submenu([.separator, a, .separator, .separator]), title: "s")
        let result = BrowserModel.tidy([.separator, a, .separator, .separator, sub, .separator])
        #expect(tokens(result) == ["reveal", "—", "▸s"])
        #expect(result.last?.submenu.map(tokens) == ["reveal"])
    }
}
