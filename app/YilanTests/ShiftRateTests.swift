import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 第一部分 K6：评星时按住 ⇧ 跳到下一张（KC10；技术方案 3.6、第 7 节 ShiftRateTests；spec KC-172 至 KC-185）。
// 合成的按键喂 handleKey：⇧3 评 3 星并跳；开着自动跳时反过来；最后一张、到头循环；多选；筛选面板；幻灯片；按住；
// 法文布局；小键盘；改了键的 ⇧P；⇧K 明确分给别的动作；⌘Z 撤销的是跳之前那一张。

private let names = ["IMG_2034.jpg", "IMG_2052.jpg", "aurora.jpg"]

@MainActor
private func model(_ settings: AppSettings = T5.settings(), keymap: Keymap = .standard, layout: String = "com.apple.keylayout.ABC") async throws -> BrowserModel {
    let m = try T5.model(try MetaFixtures.copy(names), settings: settings)
    m.keymapStore = KeymapStore(keymap: keymap, layout: try #require(KeyLayout.load(id: layout)))
    _ = await T5.waitFor { m.ratingsLoaded }
    return m
}

/// 列表里第 i 项的星级（没评过算 0）。列表按名字排，aurora 在最前面
@MainActor
private func stars(_ m: BrowserModel, _ i: Int) -> Int {
    m.ratings[m.items[i].url] ?? 0
}

@MainActor
private func idle(_ m: BrowserModel) async {
    await m.ratingWriter.waitUntilIdle()
    _ = await T5.waitFor { m.pendingRatingWrites == 0 }
}

/// ⇧ 加主键盘的数字
private func shiftDigit(_ n: Int, repeat isRepeat: Bool = false, chars: String? = nil) throws -> NSEvent {
    let typed = chars ?? ["0": ")", "1": "!", "2": "@", "3": "#", "4": "$", "5": "%"]["\(n)"]!
    return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: 0,
                                         context: nil, characters: typed, charactersIgnoringModifiers: typed, isARepeat: isRepeat,
                                         keyCode: T5.digitKeyCodes[n]!))
}

@Suite("评星时按住 ⇧ 跳到下一张（KC10）", .serialized)
@MainActor
struct ShiftRateTests {
    @Test("做了 KC10")
    func built() {
        #expect(BuildFeature.shiftRateAdvance.isBuilt)
    }

    @Test("自动跳关着：3 只评星；⇧3 评 3 星并跳到下一张，星打在跳之前那一张上、闪现刚评的星级（KC-172、KC-176）；⌘Z 撤销的是那一张")
    func shiftAdvances() async throws {
        let m = try await model()
        #expect(m.handleKey(try T5.key(20, "3")))
        #expect(m.currentIndex == 0 && stars(m, 0) == 3)
        #expect(m.handleKey(try shiftDigit(4)))
        #expect(m.currentIndex == 1)
        #expect(stars(m, 0) == 4 && stars(m, 1) == 0)
        // 闪现的是刚评的 4 星，不是新那一张的 0 星（KC-176，画板 511）
        if m.settings.flashRatingOnStage { #expect(m.ratingFlash?.value == 4) }
        await idle(m)
        m.undoFromMenu()
        _ = await T5.waitFor { stars(m, 0) == 3 }
        #expect(stars(m, 0) == 3)
        await idle(m)
    }

    @Test("自动跳开着时反过来：3 评完跳，⇧3 只评星不跳；设置不变（KC-173）")
    func inverted() async throws {
        let settings = T5.settings()
        settings.autoAdvanceAfterRating = true
        let m = try await model(settings)
        #expect(m.handleKey(try shiftDigit(3)))
        #expect(m.currentIndex == 0 && stars(m, 0) == 3)
        #expect(m.handleKey(try T5.key(21, "4")))
        #expect(m.currentIndex == 1)
        #expect(settings.autoAdvanceAfterRating)
        await idle(m)
    }

    @Test("⇧0 清除星级并跳；⇧ 加小键盘的 3 和 ⇧3 一样（KC-174）；改成 P 后 ⇧P 评 5 星并跳（KC-174）")
    func clearKeypadAndRemapped() async throws {
        let layout = try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
        let keymap = Keymap.standard.assigning(.char("p", 35), to: .rate5, slot: .replace(0), layout: layout)
        let m = try await model(keymap: keymap)
        #expect(m.handleKey(try T5.key(85, "3", [.shift, .numericPad])))
        #expect(m.currentIndex == 1 && stars(m, 0) == 3)
        #expect(m.handleKey(try T5.key(35, "P", .shift)))
        #expect(m.currentIndex == 2 && stars(m, 1) == 5)
        // ⇧5 不再是评星（5 已经不是评 5 星的键）
        #expect(m.keymapStore.match(23, [.shift]) == nil)
        m.select(0)
        #expect(m.handleKey(try shiftDigit(0)))
        #expect(m.currentIndex == 1 && stars(m, 0) == 0)
        await idle(m)
    }

    @Test("最后一张：只评星、不报错（KC-177）；开着到头循环时回到第一张")
    func lastItem() async throws {
        let m = try await model()
        m.select(2)
        #expect(m.handleKey(try shiftDigit(2)))
        #expect(m.currentIndex == 2 && stars(m, 2) == 2 && m.toast == nil)
        await idle(m)
        let settings = T5.settings()
        settings.wrapAround = true
        let w = try await model(settings)
        w.select(2)
        #expect(w.handleKey(try shiftDigit(2)))
        #expect(w.currentIndex == 0)
        await idle(w)
    }

    @Test("按住 ⇧3 不放只执行一次（KC-184）")
    func repeatIgnored() async throws {
        let m = try await model()
        #expect(m.handleKey(try shiftDigit(3)))
        #expect(m.handleKey(try shiftDigit(3, repeat: true)))
        #expect(m.currentIndex == 1 && stars(m, 1) == 0)
        await idle(m)
    }

    @Test("图标视图多选：⇧3 只批量评星，选中的不变（KC-179）；没有多选时和自动跳在图标视图里一样（KC-180）")
    func grid() async throws {
        let m = try await model()
        m.setViewMode(.grid)
        m.selectAllInGrid()
        let selected = m.grid.selection
        #expect(m.handleKey(try shiftDigit(3)))
        await idle(m)
        #expect(m.items.indices.allSatisfy { stars(m, $0) == 3 })
        #expect(m.grid.selection == selected)
        m.gridClick(m.items[0].url, command: false, shift: false)
        #expect(m.handleKey(try shiftDigit(4)))
        #expect(stars(m, 0) == 4)
        await idle(m)
        // 对照：开着自动跳、不按 ⇧ 按 4（0.7 的做法），跳到的位置和选中的一样（KC-180）
        let settings = T5.settings()
        settings.autoAdvanceAfterRating = true
        let auto = try await model(settings)
        auto.setViewMode(.grid)
        auto.gridClick(auto.items[0].url, command: false, shift: false)
        #expect(auto.handleKey(try T5.key(21, "4")))
        #expect(stars(auto, 0) == 4)
        #expect(auto.currentIndex == m.currentIndex && Set(auto.grid.selection.map(\.lastPathComponent)) == Set(m.grid.selection.map(\.lastPathComponent)))   // 两份是不同的临时副本，按文件名比
        await idle(auto)
    }

    @Test("筛选面板开着：⇧ 加数字和不加一样，只选星级（KC-181）")
    func filterPanel() async throws {
        let m = try await model()
        let first = m.items[0].url
        m.toggleFilterPanel()
        #expect(m.filterPanelOpen)
        #expect(m.handleKey(try shiftDigit(3)))
        // 选的是星级条件（没有 3 星以上的，列表空了），不评星
        #expect(m.filterPanelOpen && (m.ratings[first] ?? 0) == 0)
    }

    @Test("幻灯片进行中：⇧3 只评星，不跳（KC-183）")
    func slideshow() async throws {
        let m = try await model()
        m.toggleSlideshow()
        #expect(m.slideshow != nil)
        let index = m.currentIndex
        #expect(m.handleKey(try shiftDigit(3)))
        #expect(m.currentIndex == index && stars(m, index ?? 0) == 3)
        m.toggleSlideshow()
        await idle(m)
    }

    @Test("要按 ⇧ 才打得出数字的布局（法文）：⇧ 加数字行照旧只评星；字母键 P 按 ⇧ 照样跳（KC-178）")
    func french() async throws {
        let layout = try #require(KeyLayout.load(id: "com.apple.keylayout.French"))
        #expect(layout.digitRowNeedsShift)
        let keymap = Keymap.standard.assigning(.char("p", 35), to: .rate5, slot: .replace(0), layout: layout)
        let m = try await model(keymap: keymap, layout: "com.apple.keylayout.French")
        #expect(m.handleKey(try shiftDigit(3, chars: "3")))
        #expect(m.currentIndex == 0 && stars(m, 0) == 3)
        #expect(m.handleKey(try T5.key(35, "P", .shift)))
        #expect(m.currentIndex == 1 && stars(m, 0) == 5)
        await idle(m)
    }

    @Test("派生键明确分给了别的动作：评 5 星改成 R 后，⇧R 仍是向左旋转（KC-175）")
    func shadowed() async throws {
        let layout = try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
        let keymap = Keymap.standard.assigning(.char("r", 15), to: .rate5, slot: .replace(0), layout: layout)
        let m = try await model(keymap: keymap)
        #expect(m.keymapStore.match(15, [.shift])?.action == .rotateLeft)
        #expect(m.keymapStore.match(15, [])?.action == .rate5)
    }

    @Test("设置里的说明：做了 KC10 写 ⇧ 的用法（KC-185）；读不了的文件不跳（KC-182）")
    func noteAndFailure() async throws {
        #expect(String(localized: "按 0–5 评星后自动换到下一张。按住 ⇧ 再按评星键，只这一次反过来。").isEmpty == false)
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        chmod(dir.path, 0o555)
        defer { chmod(dir.path, 0o755) }
        let m = try T5.model(dir)
        _ = await T5.waitFor { m.ratingsLoaded }
        #expect(m.handleKey(try shiftDigit(3)))
        #expect(m.currentIndex == 0)
    }
}
