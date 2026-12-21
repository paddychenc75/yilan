import AppKit
import Foundation
import Observation
import Testing
@testable import Yilan

// v0.8 第一部分 K5（技术方案 3.7 至 3.9、3.11，第 7 节 ShortcutRecorderTests；spec KC-21 至 KC-33、KC-45、KC-57 至 KC-70、KC-119 至 KC-123）：
// 录键的状态机喂合成的按键；各种取消回到原样；红字到时消失；黄色“仍然使用”后再弹冲突；单行恢复、全部恢复；
// 设置表每行显示什么（`ShortcutTableModel`）、确认框的文字。用自己的一份按键数据，不动全局那一份。

@MainActor
private func abc() throws -> KeyLayout {
    try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
}

@MainActor
private func recorder(_ keymap: Keymap = .standard) throws -> ShortcutRecorder {
    let r = ShortcutRecorder(store: KeymapStore(keymap: keymap, layout: try abc()))
    r.updateSheetShown = { false }
    return r
}

private let p = KeyStroke.char("p", 35)

/// 合成的按键
private func event(_ keyCode: UInt16, _ chars: String, _ mods: NSEvent.ModifierFlags = [], repeat isRepeat: Bool = false) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0,
                                  context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: isRepeat, keyCode: keyCode))
}

@Observable
@MainActor
private final class Flag {
    var on = false
}

@Suite("快捷键：录键（K5）", .serialized)
@MainActor
struct ShortcutRecorderTests {
    @Test("点键帽开始录，按 P 就录好：立即生效（KC-21、KC-24）；按住不放只记第一下（KC-28）；事件按位置或按字符记（KC-29）")
    func recordOne() throws {
        let r = try recorder()
        r.start(.rate5, slot: .replace(0))
        #expect(r.isRecording && r.activeAction == .rate5)
        r.handle(try event(35, "p", repeat: true))
        #expect(r.store.keymap.keys(for: .rate5) == [.digit(5)])
        r.handle(try event(35, "p"))
        #expect(r.store.keymap.keys(for: .rate5) == [p])
        #expect(!r.isRecording && r.phase == .idle)
        // 事件 → 键：数字行、方向键按位置；字母按这个布局打出的字
        let layout = try abc()
        #expect(ShortcutRecorder.stroke(keyCode: 18, flags: [.control], layout: layout) == .code(18, [.control]))
        #expect(ShortcutRecorder.stroke(keyCode: 35, flags: [.command, .shift], layout: layout) == .char("p", 35, [.command, .shift]))
        #expect(ShortcutRecorder.stroke(keyCode: 83, flags: [], layout: layout) == .code(83))
    }

    @Test("点 + 新加一个键（KC-10）；录到这一行已有的键什么都不变（KC-33）；同一时间只有一个录键框（KC-23）")
    func addAndUnchanged() throws {
        let r = try recorder()
        r.start(.rate5, slot: .add)
        r.handle(stroke: p)
        #expect(r.store.keymap.keys(for: .rate5) == [.digit(5), p])
        r.start(.rate5, slot: .replace(1))
        r.handle(stroke: .digit(5))
        #expect(r.store.keymap.keys(for: .rate5) == [.digit(5), p] && r.phase == .idle)
        r.start(.rate5, slot: .replace(0))
        r.start(.rate4, slot: .replace(0))
        #expect(r.phase == .recording(.rate4, .replace(0)))
    }

    @Test("Esc 是固定键：不让设，红字说明，录键框继续等；下一次按键或 3 秒后红字消失（KC-26、KC-67）；⌘Q 一样（KC-25）")
    func rejected() async throws {
        let r = try recorder()
        r.noticeDuration = .milliseconds(80)
        r.start(.rate5, slot: .replace(0))
        r.handle(stroke: .code(KeyCode.escape))
        #expect(r.phase == .recording(.rate5, .replace(0)))
        #expect(r.notice?.action == .rate5 && r.notice?.message.contains("Esc") == true)
        #expect(r.store.keymap.keys(for: .rate5) == [.digit(5)])
        r.handle(stroke: .char("q", 12, [.command]))
        #expect(r.notice?.message.contains("⌘Q") == true && r.isRecording)
        try await Task.sleep(for: .milliseconds(250))
        #expect(r.notice == nil && r.isRecording)
        r.handle(stroke: .code(KeyCode.escape))
        r.handle(stroke: p)
        #expect(r.notice == nil && r.store.keymap.keys(for: .rate5) == [p])
    }

    @Test("⌘↓ 是固定键（进入文件夹）：录到时不让设，红字照 KC-T12 写“⌘↓ 是固定的键（进入文件夹）……”，录键框继续等（KA-81、GF-41）；⌥⌘↓ 照旧能设")
    func enterFolderRejected() throws {
        let r = try recorder()
        r.start(.rate5, slot: .replace(0))
        let layout = try abc()
        let stroke = ShortcutRecorder.stroke(keyCode: KeyCode.down, flags: [.command, .function, .numericPad], layout: layout)
        #expect(stroke == .code(KeyCode.down, [.command]))
        r.handle(stroke: stroke)
        #expect(r.phase == .recording(.rate5, .replace(0)))
        let purpose = String(localized: "进入文件夹")
        #expect(r.notice?.action == .rate5)
        #expect(r.notice?.message == String(localized: "\("⌘↓") 是固定的键（\(purpose)），不能设成快捷键。"))
        #expect(r.store.keymap.keys(for: .rate5) == [.digit(5)])
        r.cancel()
        // ⌥⌘↓、⇧⌘↓ 不是固定键（KA-79）：⌥⌘↓ 是“下一个文件夹”的默认键，录给别的动作走冲突框
        #expect(SystemShortcuts.check(.code(KeyCode.down, [.option, .command]), in: layout) == nil)
        #expect(SystemShortcuts.check(.code(KeyCode.down, [.shift, .command]), in: layout) == nil)
    }

    @Test("⌫ 能录：是“移到废纸篓”的键，先问；确认后 ⌫ 归评 5 星，废纸篓剩 ⌘⌫（KC-26、KC-57、KC-61）")
    func deleteKey() throws {
        let r = try recorder()
        r.start(.rate5, slot: .replace(0))
        r.handle(stroke: .code(KeyCode.delete))
        guard case .pendingConflict(.rate5, .replace(0), _, let info, false) = r.phase else { Issue.record("\(r.phase)"); return }
        #expect(info.owner == .trash && info.kind == .key(leavesNone: false))
        #expect(r.dialogShown)
        r.confirm()
        #expect(r.store.keymap.keys(for: .rate5) == [.code(KeyCode.delete)])
        #expect(r.store.keymap.keys(for: .trash) == [.code(KeyCode.delete, [.command])])
    }

    @Test("冲突框：Esc、取消什么都不变（KC-60）；回车等于“改用这个键”（KC-58）；别的键不管")
    func conflictKeys() throws {
        let r = try recorder()
        r.start(.rate5, slot: .replace(0))
        r.handle(stroke: .digit(1))      // 1 是评 1 星的
        #expect(r.dialogShown)
        r.handle(stroke: p)
        #expect(r.dialogShown)
        r.handle(stroke: .code(KeyCode.escape))
        #expect(r.phase == .idle && r.store.keymap == .standard)
        r.start(.rate5, slot: .replace(0))
        r.handle(stroke: .digit(1))
        r.handle(stroke: .code(KeyCode.returnKey))
        #expect(r.store.keymap.keys(for: .rate5) == [.digit(1)])
        // 评 1 星剩小键盘那一份（KC-41）
        #expect(r.store.keymap.keys(for: .rate1) == [.code(83)])
    }

    @Test("黄色提示：⌃2 先等“仍然使用”；点了再弹冲突（橙色标签的），确认后设上、记住不再提示（KC-68、KC-69）")
    func systemThenConflict() throws {
        let r = try recorder()
        r.start(.rate5, slot: .replace(0))
        let ctrl2 = KeyStroke.code(19, [.control])
        r.handle(stroke: ctrl2)
        guard case .pendingSystem(.rate5, _, ctrl2, let entry) = r.phase else { Issue.record("\(r.phase)"); return }
        #expect(entry.rule == "KC-75")
        #expect(r.store.keymap == .standard)    // 还没生效
        r.useAnyway()
        guard case .pendingConflict(_, _, _, let info, true) = r.phase else { Issue.record("\(r.phase)"); return }
        #expect(info.owner == .tagOrange)
        r.confirm()
        #expect(r.store.keymap.keys(for: .rate5) == [ctrl2])
        #expect(r.store.keymap.isSystemOK(ctrl2, layout: try abc()))
    }

    @Test("黄色提示还在时又按了别的键：当作重新录（KC-68）；点“取消”回到原来的键（KC-69）")
    func systemRerecord() throws {
        let r = try recorder()
        r.start(.rate5, slot: .replace(0))
        r.handle(stroke: .code(19, [.control]))
        r.handle(stroke: p)
        #expect(r.store.keymap.keys(for: .rate5) == [p] && r.phase == .idle)
        r.start(.rate4, slot: .replace(0))
        r.handle(stroke: .code(19, [.control]))
        r.cancel()
        #expect(r.store.keymap.keys(for: .rate4) == [.digit(4)] && r.phase == .idle)
    }

    @Test("删掉这个键：连同附带的按法一起去掉，后面的往前挪（KC-31）；+ 新加的录键框没有“删掉这个键”（KC-32）")
    func remove() throws {
        let r = try recorder()
        r.start(.trash, slot: .replace(0))
        r.removeKey()
        #expect(r.store.keymap.keys(for: .trash) == [.code(KeyCode.delete, [.command])])
        r.start(.trash, slot: .add)
        r.removeKey()
        #expect(r.store.keymap.keys(for: .trash) == [.code(KeyCode.delete, [.command])])
        r.cancel()
        r.start(.rateClear, slot: .replace(0))
        r.removeKey()
        #expect(r.store.keymap.keys(for: .rateClear).isEmpty)
        #expect(r.store.keymap.resolved(in: try abc())[KeyChord(.code(82), [])] == nil)   // 小键盘 0 也没了（KC-42）
    }

    @Test("取消的几种办法都回到原样（KC-30）：取消、更新说明弹出（实验 X5）；换页、关窗口、退到后台都调 cancel()")
    func cancels() async throws {
        let r = try recorder()
        let flag = Flag()
        r.updateSheetShown = { flag.on }
        r.start(.rate5, slot: .replace(0))
        r.cancel()
        #expect(r.phase == .idle)
        r.start(.rate5, slot: .replace(0))
        flag.on = true
        for _ in 0..<50 where r.isRecording { try await Task.sleep(for: .milliseconds(10)) }
        #expect(r.phase == .idle)
        // 更新说明开着时点键帽：不开始录
        r.start(.rate5, slot: .replace(0))
        #expect(r.phase == .idle)
        #expect(r.store.keymap == .standard)
    }

    @Test("改回默认：没有冲突直接改回；默认键被别的动作用着时逐个先问，取消就不变（KC-119 至 KC-121）")
    func restoreOne() throws {
        let layout = try abc()
        var k = Keymap.standard.assigning(p, to: .rate5, slot: .replace(0), layout: layout)
        let r = try recorder(k)
        r.restore(.rate5)
        #expect(r.store.keymap.keys(for: .rate5) == [.digit(5)] && r.phase == .idle)
        // 5 给了“信息”：恢复评 5 星要先问
        k = k.assigning(.digit(5), to: .info, slot: .replace(0), layout: layout)
        let r2 = try recorder(k)
        r2.restore(.rate5)
        guard case .pendingRestore(.rate5, let steps, 0) = r2.phase else { Issue.record("\(r2.phase)"); return }
        #expect(steps.map(\.info.owner) == [.info])
        r2.cancelDialog()
        #expect(r2.store.keymap.keys(for: .rate5) == [p])
        r2.restore(.rate5)
        r2.confirm()
        #expect(r2.store.keymap.keys(for: .rate5) == [.digit(5)])
        #expect(r2.store.keymap.keys(for: .info).isEmpty)
    }

    @Test("RV-06：小键盘 5 被“送到第 1 个”占走后点评 5 星的小箭头：先问小键盘 5 这一个，确认后小键盘 5 回到评 5 星")
    func restoreKeypadTwin() throws {
        let layout = try abc()
        let kp5 = KeyStroke.code(87)
        let r = try recorder(Keymap.standard.assigning(kp5, to: .favorite1, slot: .add, layout: layout))
        r.restore(.rate5)
        guard case .pendingRestore(.rate5, let steps, 0) = r.phase else { Issue.record("\(r.phase)"); return }
        #expect(steps.map(\.stroke) == [kp5] && steps.map(\.info.owner) == [.favorite1])
        r.confirm()
        #expect(r.store.keymap == .standard && r.store.match(87, [])?.action == .rate5)
    }

    @Test("全部恢复默认：先确认，确认后全部回到默认、“仍然使用”过的也清掉（KC-122、KC-123）；没改过时点不动（KC-15）")
    func restoreAll() throws {
        let r = try recorder()
        r.askRestoreAll()
        #expect(r.phase == .idle)
        r.start(.rate5, slot: .replace(0))
        r.handle(stroke: p)
        r.askRestoreAll()
        #expect(r.phase == .confirmingRestoreAll)
        #expect(ShortcutTableModel.restoreAllText(r.store.keymap).body == String(localized: "你改过的 \(1) 个键都会改回默认。"))
        r.confirm()
        #expect(r.store.keymap == .standard && !r.store.keymap.hasChanges)
    }
}

@Suite("快捷键：设置表每行显示什么、确认框的文字（K5）")
@MainActor
struct ShortcutTableModelTests {
    @Test("分组和行序（KC-02、KC-03）：七组，评星拆成每个动作一行；没做的尽量做不出现（KC-16）；“不能改的”6 行（KC-12、GF-41a）")
    func groups() throws {
        let g = ShortcutTableModel.groups(.standard, layout: try abc())
        #expect(g.map(\.id) == [.rating, .tags, .browsing, .folders, .viewing, .files, .video])
        #expect(g[0].rows.map(\.action) == [.rate1, .rate2, .rate3, .rate4, .rate5, .rateClear])
        let all = g.flatMap(\.rows).map(\.action)
        #expect(all.contains(.folderBack) == BuildFeature.backForward.isBuilt)
        #expect(all.contains(.copyFileNames) == BuildFeature.copyFileNames.isBuilt)
        #expect(ShortcutTableModel.unchangeable.count == 6)
        #expect(ShortcutTableModel.unchangeable.map(\.keys) == [["⌘A", "⌥⌘A"], ["⌘C"], ["⌘Z", "⇧⌘Z"], ["⌘O"], ["⌘↓"], ["Esc"]])
        #expect(ShortcutTableModel.unchangeable[4].name == String(localized: "shortcuts.unchangeable.enterFolder"))
    }

    @Test("键帽的样子：默认、改过的、固定键、未设置、空位（KC-06、KC-07、KC-224）；改过的行有小箭头，提示写默认的键（KC-08、KC-T27）；满两个键动作名有提示（KC-48）")
    func rows() throws {
        let layout = try abc()
        var k = Keymap.standard.assigning(.char("a", 0), to: .goPrevious, slot: .add, layout: layout)
        k.setKeys([], for: .rateClear)
        let prev = ShortcutTableModel.row(for: .goPrevious, keymap: k, layout: layout)
        #expect(prev.caps.map(\.text) == ["←", "↑", "A", ""])
        #expect(prev.caps.map(\.style) == [.fixed, .fixed, .changed, .slot])
        #expect(prev.caps[0].help == ShortcutTableModel.fixedHelp && prev.caps[0].slot == nil)
        #expect(prev.showsRestore && prev.restoreHelp == String(localized: "改回默认（\(ShortcutTableModel.unsetText)）"))
        let clear = ShortcutTableModel.row(for: .rateClear, keymap: k, layout: layout)
        #expect(clear.caps.map(\.style) == [.unset] && clear.caps[0].slot == .add)
        #expect(clear.restoreHelp == String(localized: "改回默认（\("0")）"))
        let trash = ShortcutTableModel.row(for: .trash, keymap: .standard, layout: layout)
        #expect(trash.nameHelp != nil && !trash.showsRestore && !trash.caps.contains { $0.style == .slot })
        #expect(trash.caps.map(\.text) == ["⌫", "⌘⌫"])
    }

    @Test("录键时：键帽换成录键框，后面“取消”“删掉这个键”，下面灰字；+ 新加的只有“取消”；红字、黄字换掉灰字（KC-21、KC-22、KC-32、KC-67、KC-68）")
    func recordingRow() throws {
        let layout = try abc()
        let row = ShortcutTableModel.row(for: .rate5, keymap: .standard, layout: layout, phase: .recording(.rate5, .replace(0)))
        #expect(row.caps.map(\.style) == [.recording] && row.recordButtons == true && row.line == .hint && !row.showsRestore)
        let add = ShortcutTableModel.row(for: .rate5, keymap: .standard, layout: layout, phase: .recording(.rate5, .add))
        #expect(add.caps.map(\.style) == [.normal, .recording] && add.recordButtons == false)
        let notice = ShortcutRecorder.Notice(action: .rate5, message: "x")
        let red = ShortcutTableModel.row(for: .rate5, keymap: .standard, layout: layout, phase: .recording(.rate5, .replace(0)), notice: notice)
        #expect(red.line == .rejected("x"))
        let entry = try #require(SystemShortcuts.check(.code(19, [.control]), in: layout))
        let yellow = ShortcutTableModel.row(for: .rate5, keymap: .standard, layout: layout,
                                            phase: .pendingSystem(.rate5, .replace(0), .code(19, [.control]), entry))
        #expect(yellow.caps.map(\.style) == [.warning] && yellow.caps[0].text == "⌃2" && yellow.recordButtons == nil)
        #expect(yellow.line == .warning(entry.message))
        // 别的行不受影响
        let other = ShortcutTableModel.row(for: .rate4, keymap: .standard, layout: layout, phase: .recording(.rate5, .replace(0)))
        #expect(other.line == nil && other.caps.map(\.style) == [.normal])
    }

    // MARK: - 画板 567：右键一行的菜单、固定键行的空位（spec 8.29 KC-218 至 KC-228）

    @Test("右键菜单的三段：再加一个键（满两个灰、副标题“最多两个键”）、每个能删的键一项、改回默认（默认的键，没改过灰）（KC-221）")
    func contextMenu() throws {
        let layout = try abc()
        let add = ShortcutTableModel.addKeyTitle, full = ShortcutTableModel.maxTwoText
        let menu = { (a: ShortcutAction, k: Keymap) in ShortcutTableModel.menu(for: a, keymap: k, layout: layout) }
        let titles = { (m: [[ShortcutTableModel.MenuItem]]) in m.map { $0.map(\.title) } }
        let enabled = { (m: [[ShortcutTableModel.MenuItem]]) in m.map { $0.map(\.enabled) } }
        var k = Keymap.standard.assigning(p, to: .rate5, slot: .replace(0), layout: layout)
        k = k.assigning(.char("d", 2), to: .goNext, slot: .add, layout: layout)
        k.setKeys([], for: .rateClear)

        // 普通行，改过：“评 5 星”改成 P
        let rate5 = menu(.rate5, k)
        #expect(titles(rate5) == [[add], [String(localized: "删掉“\("P")”")], [String(localized: "改回默认（\("5")）")]])
        #expect(enabled(rate5) == [[true], [true], [true]])
        #expect(rate5[0][0].subtitle == nil && rate5[0][0].command == .add && rate5[1][0].command == .remove(0) && rate5[2][0].command == .restore)
        // 普通行，默认：改回默认是灰的
        let rate1 = menu(.rate1, k)
        #expect(titles(rate1) == [[add], [String(localized: "删掉“\("1")”")], [String(localized: "改回默认（\("1")）")]])
        #expect(enabled(rate1) == [[true], [true], [false]])
        // 满两个、已是默认：“移到废纸篓”
        let trash = menu(.trash, k)
        #expect(titles(trash) == [[add], [String(localized: "删掉“\("⌫")”"), String(localized: "删掉“\("⌘⌫")”")],
                                  [String(localized: "改回默认（\("⌫ ⌘⌫")）")]])
        #expect(enabled(trash) == [[false], [true, true], [false]])
        #expect(trash[0][0].subtitle == full && trash[1].map(\.command) == [.remove(0), .remove(1)])
        // 固定键行：固定键不在“删掉”里；默认没有自己的键，括号写“未设置”
        let next = menu(.goNext, k)
        #expect(titles(next) == [[add], [String(localized: "删掉“\("D")”")], [String(localized: "改回默认（\(ShortcutTableModel.unsetText)）")]])
        #expect(enabled(next) == [[true], [true], [true]])
        // 固定键行没加过键：没有“删掉”这一段
        let prev = menu(.goPrevious, k)
        #expect(titles(prev) == [[add], [String(localized: "改回默认（\(ShortcutTableModel.unsetText)）")]])
        #expect(enabled(prev) == [[true], [false]])
        // 删光了（未设置）：没有“删掉”这一段，改回默认能点
        let clear = menu(.rateClear, k)
        #expect(titles(clear) == [[add], [String(localized: "改回默认（\("0")）")]])
        #expect(enabled(clear) == [[true], [true]])
        // “删掉”项的个数 = 看得到的键的个数（固定键不算）
        for a in ShortcutAction.allCases where a.isBuilt {
            let removes = menu(a, k).joined().filter { if case .remove = $0.command { true } else { false } }
            #expect(removes.count == k.keys(for: a).count)
        }
        // “不能改的”一组不是能改的行，没有菜单（KC-220）
        #expect(!ShortcutTableModel.groups(k, layout: layout).contains { $0.id == .unchangeable })
    }

    @Test("系统菜单：段之间分隔线；满两个时“再加一个键”灰、副标题“最多两个键”；灰的项点不动；菜单项带命令（KC-221）")
    func systemMenu() throws {
        let layout = try abc()
        let trash = RowMenuCatcher.menu(ShortcutTableModel.menu(for: .trash, keymap: .standard, layout: layout), target: nil, action: nil)
        #expect(trash.items.map(\.isSeparatorItem) == [false, true, false, false, true, false])
        #expect(trash.items[0].title == ShortcutTableModel.addKeyTitle && !trash.items[0].isEnabled
                && trash.items[0].subtitle == ShortcutTableModel.maxTwoText)
        #expect(trash.items[2].isEnabled && trash.items[3].isEnabled && !trash.items[5].isEnabled && !trash.autoenablesItems)
        #expect([0, 2, 3, 5].map { RowMenuCatcher.command(of: trash.items[$0]) } == [.add, .remove(0), .remove(1), .restore])
        let prev = RowMenuCatcher.menu(ShortcutTableModel.menu(for: .goPrevious, keymap: .standard, layout: layout), target: nil, action: nil)
        #expect(prev.items.map(\.isSeparatorItem) == [false, true, false])
        #expect(prev.items[0].isEnabled && prev.items[0].subtitle == nil && !prev.items[2].isEnabled)
    }

    @Test("读屏的操作和菜单里能点的项一样：再加一个键、删掉“P”、改回默认（KC-227）")
    func accessibilityActions() throws {
        let layout = try abc()
        let k = Keymap.standard.assigning(p, to: .rate5, slot: .replace(0), layout: layout)
        let addName = String(localized: ShortcutTableModel.addKeySpoken), restoreName = String(localized: ShortcutTableModel.restoreSpoken)
        let rate5 = ShortcutTableModel.row(for: .rate5, keymap: k, layout: layout)
        #expect(rate5.actions == [.init(command: .add, name: addName), .init(command: .remove(0), name: String(localized: "删掉“\("P")”")),
                                  .init(command: .restore, name: restoreName)])
        // 满两个、已是默认：只有两个“删掉”
        let trash = ShortcutTableModel.row(for: .trash, keymap: k, layout: layout)
        #expect(trash.actions.map(\.command) == [.remove(0), .remove(1)])
        let prev = ShortcutTableModel.row(for: .goPrevious, keymap: k, layout: layout)
        #expect(prev.actions.map(\.command) == [.add])
        // 空位读作“再加一个键”
        #expect(prev.caps.last?.spoken == addName)
    }

    @Test("固定键行的空位：0 个、1 个自己的键都有，满两个没有；录键时不显示；别的行没有（KC-224、KC-225）")
    func slots() throws {
        let layout = try abc()
        let styles = { (a: ShortcutAction, k: Keymap, phase: ShortcutRecorder.Phase) in
            ShortcutTableModel.row(for: a, keymap: k, layout: layout, phase: phase).caps.map(\.style)
        }
        var k = Keymap.standard
        // 全默认：只有带固定键的 5 行有空位
        let withSlot = ShortcutTableModel.groups(k, layout: layout).flatMap(\.rows).filter { $0.caps.contains { $0.style == .slot } }.map(\.action)
        #expect(withSlot == [.goPrevious, .goNext, .goFirst, .goLast, .videoPlayPause])
        #expect(withSlot.allSatisfy { !k.fixedKeys(for: $0).isEmpty })
        #expect(styles(.goNext, k, .idle) == [.fixed, .fixed, .slot])
        #expect(styles(.videoPlayPause, k, .idle) == [.fixed, .slot])
        let slot = try #require(ShortcutTableModel.row(for: .goNext, keymap: k, layout: layout).caps.last)
        #expect(slot.text.isEmpty && slot.slot == .add && slot.help == ShortcutTableModel.addKeyTitle && slot.id == 3)
        // 1 个自己的键：键后面还有空位
        k = k.assigning(.char("d", 2), to: .goNext, slot: .add, layout: layout)
        #expect(styles(.goNext, k, .idle) == [.fixed, .fixed, .changed, .slot])
        // 满两个：没有空位
        k = k.assigning(.char("l", 37), to: .goNext, slot: .add, layout: layout)
        #expect(styles(.goNext, k, .idle) == [.fixed, .fixed, .changed, .changed])
        // 录键时这一行没有空位、没有小箭头；别的行照旧
        let rec = ShortcutTableModel.row(for: .goFirst, keymap: k, layout: layout, phase: .recording(.goFirst, .add))
        #expect(rec.caps.map(\.style) == [.fixed, .recording] && rec.recordButtons == false)
        #expect(styles(.goLast, k, .recording(.goFirst, .add)) == [.fixed, .slot])
        // 没有固定键的行：键少于两个也没有空位
        #expect(styles(.rate1, k, .idle) == [.normal])
    }

    @Test("点空位开始录，录好后又出一个空位，满两个没有；菜单删掉一个，空位回来（KC-225、KC-222）")
    func slotRecording() throws {
        let r = try recorder()
        let layout = r.store.layout
        let row = { ShortcutTableModel.row(for: .goNext, keymap: r.store.keymap, layout: layout, phase: r.phase) }
        let slot = try #require(row().caps.last?.slot)
        r.start(.goNext, slot: slot)
        #expect(r.phase == .recording(.goNext, .add))
        #expect(row().caps.map(\.style) == [.fixed, .fixed, .recording] && row().recordButtons == false && row().line == .hint)
        r.handle(stroke: .char("d", 2))
        #expect(r.phase == .idle && r.store.keymap.keys(for: .goNext) == [.char("d", 2)])
        #expect(row().caps.map(\.style) == [.fixed, .fixed, .changed, .slot] && row().showsRestore)
        r.start(.goNext, slot: try #require(row().caps.last?.slot))
        r.handle(stroke: .code(105))   // F13：没分给别的动作（L 是“快进 5 秒”的）
        #expect(row().caps.map(\.style) == [.fixed, .fixed, .changed, .changed])
        // 满两个：菜单里的“再加一个键”点不动
        r.perform(.add, for: .goNext)
        #expect(r.phase == .idle)
        // 删掉 D：L 往前挪，空位回来
        r.perform(.remove(0), for: .goNext)
        #expect(r.store.keymap.keys(for: .goNext) == [.code(105)])
        #expect(row().caps.map(\.style) == [.fixed, .fixed, .changed, .slot])
        // 录到固定键照旧不让设（KC-67）
        r.start(.goNext, slot: .add)
        r.handle(stroke: .code(KeyCode.right))
        #expect(r.phase == .recording(.goNext, .add) && r.notice != nil)
        r.cancel()
        #expect(row().caps.last?.style == .slot)
    }

    @Test("菜单项做的事：再加一个键开始录（只有取消）、删掉不问、改回默认同小箭头；没改过时改回默认什么都不做（KC-222）")
    func menuCommands() throws {
        let layout = try abc()
        let r = try recorder(Keymap.standard.assigning(p, to: .rate5, slot: .replace(0), layout: layout))
        r.perform(.add, for: .rate5)
        #expect(r.phase == .recording(.rate5, .add))
        #expect(ShortcutTableModel.row(for: .rate5, keymap: r.store.keymap, layout: layout, phase: r.phase).recordButtons == false)
        r.cancel()
        r.perform(.remove(0), for: .rate5)
        #expect(r.phase == .idle && r.store.keymap.keys(for: .rate5).isEmpty)
        r.perform(.restore, for: .rate5)
        #expect(r.phase == .idle && r.store.keymap.keys(for: .rate5) == [.digit(5)] && !r.store.keymap.isChanged(.rate5))
        let before = r.store.keymap.overrides
        r.perform(.restore, for: .rate5)
        #expect(r.store.keymap.overrides == before && r.phase == .idle)
    }

    @Test("录键时右键一行：先取消录键（黄字的键不设上），再按取消后的键出菜单；确认框开着时不出菜单（KC-223）")
    func menuCancelsRecording() throws {
        let r = try recorder()
        r.start(.rate5, slot: .replace(0))
        let m = try #require(r.openMenu(for: .rate4))
        #expect(r.phase == .idle && r.activeAction == nil)
        #expect(m.map { $0.map(\.command) } == [[.add], [.remove(0)], [.restore]])
        // 同一行也一样
        r.start(.rate5, slot: .replace(0))
        _ = r.openMenu(for: .rate5)
        #expect(r.phase == .idle)
        // 黄色提示还在：取消，⌃2 不设上
        r.start(.rate5, slot: .replace(0))
        r.handle(stroke: .code(19, [.control]))
        guard case .pendingSystem = r.phase else { Issue.record("应该是黄色提示"); return }
        _ = r.openMenu(for: .rate1)
        #expect(r.phase == .idle && r.store.keymap.keys(for: .rate5) == [.digit(5)])
        // 确认框开着：不出菜单，确认框还在
        r.askRestoreAll()
        let layout = r.store.layout
        r.store.apply(r.store.keymap.assigning(p, to: .rate5, slot: .replace(0), layout: layout))
        r.askRestoreAll()
        #expect(r.phase == .confirmingRestoreAll)
        #expect(r.openMenu(for: .rate1) == nil && r.phase == .confirmingRestoreAll)
        r.perform(.add, for: .rate1)
        #expect(r.phase == .confirmingRestoreAll)
    }

    @Test("页顶说明换成新的一句；新文案中英文都有（KC-218、KC-T54 至 KC-T61）")
    func newCopy() throws {
        let en = try #require(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        let zh = try #require(Bundle.main.path(forResource: "zh-Hans", ofType: "lproj").flatMap(Bundle.init(path:)))
        let header = "点一个键可以换成别的键，右键一行可以再加一个键。改过的键是蓝色的，旁边的箭头可以改回默认。"
        #expect(ShortcutTableModel.headerText == header)
        let pairs: [(String, String)] = [
            (header, "Click a key to change it, or right-click a row to add another. Changed keys are blue; click the arrow next to one to restore its default."),
            ("再加一个键", "Add Another Key"),
            ("最多两个键", "Up to two keys"),
            ("删掉“%@”", "Remove “%@”"),
            ("改回默认（%@）", "Restore Default (%@)"),
        ]
        for (key, english) in pairs {
            #expect(en.localizedString(forKey: key, value: "缺", table: nil) == english)
        }
        #expect(en.localizedString(forKey: "shortcuts.a11y.addKey", value: "缺", table: nil) == "Add another key")
        #expect(en.localizedString(forKey: "shortcuts.a11y.restoreDefault", value: "缺", table: nil) == "Restore default")
        #expect(zh.localizedString(forKey: "shortcuts.a11y.addKey", value: "缺", table: nil) == "再加一个键")
        #expect(zh.localizedString(forKey: "shortcuts.a11y.restoreDefault", value: "缺", table: nil) == "改回默认")
        // 旧的页顶说明和“添加按键”不再有
        #expect(en.localizedString(forKey: "添加按键", value: "缺", table: nil) == "缺")
        #expect(en.localizedString(forKey: "点按一个键可以改成别的键。改过的键是蓝色的，旁边的箭头可以改回默认。", value: "缺", table: nil) == "缺")
    }

    @Test("键帽的悬停提示按 KC-45 连写：小键盘、⇧ 并跳 / ⇧ 也一样 / ⇧K 另算、法文 ⇧⌘；一句都不适用没有提示")
    func capHelp() throws {
        let layout = try abc()
        let k = Keymap.standard
        let table = k.resolved(in: layout)
        let help = { (a: ShortcutAction) in ShortcutTableModel.capHelp(k.keys(for: a)[0], of: a, table: table, keymap: k, layout: layout) }
        var rate1 = [String(localized: "也认小键盘的 \("1")。")]
        if BuildFeature.shiftRateAdvance.isBuilt { rate1.append(String(localized: "按住 ⇧ 是评 \(1) 星并跳到下一张。")) }
        #expect(help(.rate1) == rate1.joined(separator: "\n"))
        #expect(help(.viewStrip) == String(localized: "按住 ⇧ 也一样（\("⇧T")）。"))
        #expect(help(.rotateRight) == String(localized: "按住 ⇧ 是“\(ShortcutDefaults.name(.rotateLeft))”（\("⇧R")），另算一个键。"))
        #expect(help(.typeAll) == String(localized: "也认小键盘的 \("⌘1")。") + "\n" + String(localized: "法文等键盘上按 \("⇧⌘1") 也一样。"))
        #expect(help(.filterPanel) == nil)
        #expect(help(.trash) == nil)      // ⌫ 没有派生键（KC-51）
    }

    @Test("冲突框的文字：还剩键写“少了这个键”（KC-41 小键盘留下）；一个不剩写“没有键了”；⇧R 被分走时加第二句（KC-59、KC-65）")
    func conflictText() throws {
        let layout = try abc()
        let k = Keymap.standard
        let ctrl4 = KeyStroke.code(21, [.control])
        let info = try #require(k.conflict(ctrl4, for: .rate5, layout: layout))
        let t = ShortcutTableModel.conflictText(ctrl4, for: .rate5, info: info, keymap: k, layout: layout)
        let green = ShortcutDefaults.name(.tagGreen), five = ShortcutDefaults.name(.rate5)
        #expect(t.title == String(localized: "\(ShortcutTableModel.mark("⌃4"))已经是“\(green)”的键"))
        #expect(t.body == String(localized: "改给“\(five)”后，“\(green)”就少了这个键。"))
        let r = KeyStroke.char("r", 15)
        let rInfo = try #require(k.conflict(r, for: .rate5, layout: layout))
        let rt = ShortcutTableModel.conflictText(r, for: .rate5, info: rInfo, keymap: k, layout: layout)
        let right = ShortcutDefaults.name(.rotateRight)
        let first = String(localized: "改给“\(five)”后，“\(right)”就没有键了。")
        if BuildFeature.shiftRateAdvance.isBuilt {
            let second = String(localized: "\(ShortcutTableModel.mark("⇧R"))仍是“\(ShortcutDefaults.name(.rotateLeft))”，所以“\(ShortcutTableModel.advanceName(.rate5))”这时没有键。")
            #expect(rt.body == first + "\n" + second)
        } else {
            #expect(rt.body == first)
        }
        // 评星的小键盘那一份（KC-62）
        let kp1 = KeyStroke.code(83)
        let kInfo = try #require(k.conflict(kp1, for: .favorite1, layout: layout))
        let kt = ShortcutTableModel.conflictText(kp1, for: .favorite1, info: kInfo, keymap: k, layout: layout)
        #expect(kt.title == String(localized: "\(ShortcutTableModel.mark(String(localized: "小键盘 \("1")")))现在也能评 \(String(localized: "\(1) 星"))"))
        // 确认框里的键帽记号画成小键帽
        #expect(KeycapText.segments(t.title, open: ShortcutTableModel.capOpen, close: ShortcutTableModel.capClose).first == .key("⌃4"))
    }

    @Test("RV-13：设置窗口关掉时每行的 ⌃ 点按监听卸掉，再打开（窗口成为 key）时装回；行离开窗口也卸掉")
    func rowMonitorFollowsWindow() {
        // 只建窗口、不放到屏幕上；开关窗口用发通知模拟
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled, .closable],
                         backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        let v = RowMenuCatcher.CatcherView(frame: NSRect(x: 0, y: 0, width: 300, height: 32))
        w.contentView?.addSubview(v)
        #expect(!v.hasCtrlClickMonitor)       // 窗口还没打开
        let center = NotificationCenter.default
        center.post(name: NSWindow.didBecomeKeyNotification, object: w)
        #expect(v.hasCtrlClickMonitor)
        center.post(name: NSWindow.didBecomeKeyNotification, object: w)
        #expect(v.hasCtrlClickMonitor)        // 重复成为 key 不重复装
        center.post(name: NSWindow.willCloseNotification, object: w)
        #expect(!v.hasCtrlClickMonitor)
        center.post(name: NSWindow.didBecomeKeyNotification, object: w)
        #expect(v.hasCtrlClickMonitor)
        // 别的窗口的通知不管
        let other = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        center.post(name: NSWindow.willCloseNotification, object: other)
        #expect(v.hasCtrlClickMonitor)
        v.removeFromSuperview()
        #expect(!v.hasCtrlClickMonitor)
        center.post(name: NSWindow.didBecomeKeyNotification, object: w)
        #expect(!v.hasCtrlClickMonitor)
    }
}
