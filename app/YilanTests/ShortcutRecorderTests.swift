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
        r.start(.rate5)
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

    @Test("一个动作一个键：录好的键换掉原来的（8.37 KO-01、KO-10）；录到这一行的键什么都不变（KC-33）；同一时间只有一个录键框（KC-23）")
    func replaceAndUnchanged() throws {
        let r = try recorder()
        r.start(.rate5)
        r.handle(stroke: p)
        #expect(r.store.keymap.keys(for: .rate5) == [p])
        r.start(.rate5)
        r.handle(stroke: p)
        #expect(r.store.keymap.keys(for: .rate5) == [p] && r.phase == .idle)
        // 再录一次 F13：还是只有一个键
        r.start(.rate5)
        r.handle(stroke: .code(105))
        #expect(r.store.keymap.keys(for: .rate5) == [.code(105)])
        r.start(.rate5)
        r.start(.rate4)
        #expect(r.phase == .recording(.rate4))
    }

    @Test("Esc 是固定键：不让设，红字说明，录键框继续等；下一次按键或 3 秒后红字消失（KC-26、KC-67）；⌘Q 一样（KC-25）")
    func rejected() async throws {
        let r = try recorder()
        r.noticeDuration = .milliseconds(80)
        r.start(.rate5)
        r.handle(stroke: .code(KeyCode.escape))
        #expect(r.phase == .recording(.rate5))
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
        r.start(.rate5)
        let layout = try abc()
        let stroke = ShortcutRecorder.stroke(keyCode: KeyCode.down, flags: [.command, .function, .numericPad], layout: layout)
        #expect(stroke == .code(KeyCode.down, [.command]))
        r.handle(stroke: stroke)
        #expect(r.phase == .recording(.rate5))
        let purpose = String(localized: "进入文件夹")
        #expect(r.notice?.action == .rate5)
        #expect(r.notice?.message == String(localized: "\("⌘↓") 是固定的键（\(purpose)），不能设成快捷键。"))
        #expect(r.store.keymap.keys(for: .rate5) == [.digit(5)])
        r.cancel()
        // ⌥⌘↓、⇧⌘↓ 不是固定键（KA-79）：⌥⌘↓ 是“下一个文件夹”的默认键，录给别的动作走冲突框
        #expect(SystemShortcuts.check(.code(KeyCode.down, [.option, .command]), in: layout) == nil)
        #expect(SystemShortcuts.check(.code(KeyCode.down, [.shift, .command]), in: layout) == nil)
    }

    @Test("⌫ 能录：是“移到废纸篓”的键，先问；确认后 ⌫ 归评 5 星，废纸篓变“未设置”（KC-26、KC-57、8.37 KO-03、KO-11）")
    func deleteKey() throws {
        let r = try recorder()
        r.start(.rate5)
        r.handle(stroke: .code(KeyCode.delete))
        guard case .pendingConflict(.rate5, _, let info, false) = r.phase else { Issue.record("\(r.phase)"); return }
        #expect(info.owner == .trash && info.kind == .key(leavesNone: true))
        #expect(r.dialogShown)
        r.confirm()
        #expect(r.store.keymap.keys(for: .rate5) == [.code(KeyCode.delete)])
        #expect(r.store.keymap.keys(for: .trash).isEmpty && r.store.keymap.isChanged(.trash))
        let row = ShortcutTableModel.row(for: .trash, keymap: r.store.keymap, layout: try abc())
        #expect(row.caps.map(\.style) == [.unset] && row.showsRestore)
    }

    @Test("8.37 KO-02、KO-09：“上一个”的 ← 能换成 D；方向键、Home、End、PageUp、空格能录给别的动作（先问），回车、Esc、⇥ 照旧不让设")
    func arrowsRecordable() throws {
        let r = try recorder()
        r.start(.goPrevious)
        r.handle(stroke: .char("d", 2))
        #expect(r.store.keymap.keys(for: .goPrevious) == [.char("d", 2)] && r.phase == .idle)
        // ← 现在没人用：录给评 5 星直接设上
        r.start(.rate5)
        r.handle(stroke: .code(KeyCode.left))
        #expect(r.store.keymap.keys(for: .rate5) == [.code(KeyCode.left)])
        // 空格是“播放 / 暂停”的：先问，确认后“播放 / 暂停”没有键
        r.start(.rate4)
        r.handle(stroke: .code(KeyCode.space))
        guard case .pendingConflict(.rate4, _, let info, false) = r.phase else { Issue.record("\(r.phase)"); return }
        #expect(info.owner == .videoPlayPause && info.kind == .key(leavesNone: true))
        r.confirm()
        #expect(r.store.keymap.keys(for: .videoPlayPause).isEmpty)
        // ↑ 是 ← 附带的按法：照 KC-63 先问，确认后 ↑ 归评 3 星，← 不动
        let r2 = try recorder()
        r2.start(.rate3)
        r2.handle(stroke: .code(KeyCode.up))
        guard case .pendingConflict(.rate3, _, let info2, false) = r2.phase else { Issue.record("\(r2.phase)"); return }
        #expect(info2.owner == .goPrevious && info2.kind == .attached(base: .code(KeyCode.left)))
        r2.confirm()
        #expect(r2.store.keymap.keys(for: .goPrevious) == [.code(KeyCode.left)] && r2.store.match(KeyCode.up, [])?.action == .rate3)
        // Home、PageDown 不再是固定键；回车、Esc、⇥ 还是
        let layout = try abc()
        for code in [KeyCode.home, KeyCode.end, KeyCode.pageUp, KeyCode.pageDown, KeyCode.space, KeyCode.left, KeyCode.down] {
            #expect(SystemShortcuts.check(.code(code), in: layout) == nil, "\(code)")
            #expect(SystemShortcuts.check(.code(code, .shift), in: layout) == nil, "⇧\(code)")
        }
        for code in [KeyCode.returnKey, KeyCode.escape, KeyCode.tab] {
            #expect(SystemShortcuts.check(.code(code), in: layout)?.kind == .fixed, "\(code)")
        }
    }

    @Test("冲突框：Esc、取消什么都不变（KC-60）；回车等于“改用这个键”（KC-58）；别的键不管")
    func conflictKeys() throws {
        let r = try recorder()
        r.start(.rate5)
        r.handle(stroke: .digit(1))      // 1 是评 1 星的
        #expect(r.dialogShown)
        r.handle(stroke: p)
        #expect(r.dialogShown)
        r.handle(stroke: .code(KeyCode.escape))
        #expect(r.phase == .idle && r.store.keymap == .standard)
        r.start(.rate5)
        r.handle(stroke: .digit(1))
        r.handle(stroke: .code(KeyCode.returnKey))
        #expect(r.store.keymap.keys(for: .rate5) == [.digit(1)])
        // 评 1 星剩小键盘那一份（KC-41）
        #expect(r.store.keymap.keys(for: .rate1) == [.code(83)])
    }

    @Test("黄色提示：⌃2 先等“仍然使用”；点了再弹冲突（橙色标签的），确认后设上、记住不再提示（KC-68、KC-69）")
    func systemThenConflict() throws {
        let r = try recorder()
        r.start(.rate5)
        let ctrl2 = KeyStroke.code(19, [.control])
        r.handle(stroke: ctrl2)
        guard case .pendingSystem(.rate5, ctrl2, let entry) = r.phase else { Issue.record("\(r.phase)"); return }
        #expect(entry.rule == "KC-75")
        #expect(r.store.keymap == .standard)    // 还没生效
        r.useAnyway()
        guard case .pendingConflict(_, _, let info, true) = r.phase else { Issue.record("\(r.phase)"); return }
        #expect(info.owner == .tagOrange)
        r.confirm()
        #expect(r.store.keymap.keys(for: .rate5) == [ctrl2])
        #expect(r.store.keymap.isSystemOK(ctrl2, layout: try abc()))
    }

    @Test("黄色提示还在时又按了别的键：当作重新录（KC-68）；点“取消”回到原来的键（KC-69）")
    func systemRerecord() throws {
        let r = try recorder()
        r.start(.rate5)
        r.handle(stroke: .code(19, [.control]))
        r.handle(stroke: p)
        #expect(r.store.keymap.keys(for: .rate5) == [p] && r.phase == .idle)
        r.start(.rate4)
        r.handle(stroke: .code(19, [.control]))
        r.cancel()
        #expect(r.store.keymap.keys(for: .rate4) == [.digit(4)] && r.phase == .idle)
    }

    @Test("删掉这个键：连同附带的按法一起去掉，这一行变“未设置”（KC-31）；“未设置”的行录键时没有“删掉这个键”（8.37 KO-10）")
    func remove() throws {
        let r = try recorder()
        r.start(.trash)
        r.removeKey()
        #expect(r.store.keymap.keys(for: .trash).isEmpty && r.phase == .idle)
        r.start(.trash)
        #expect(ShortcutTableModel.row(for: .trash, keymap: r.store.keymap, layout: try abc(), phase: r.phase).recordButtons == false)
        r.removeKey()
        #expect(r.store.keymap.keys(for: .trash).isEmpty && r.isRecording)
        r.cancel()
        r.start(.rateClear)
        r.removeKey()
        #expect(r.store.keymap.keys(for: .rateClear).isEmpty)
        #expect(r.store.keymap.resolved(in: try abc())[KeyChord(.code(82), [])] == nil)   // 小键盘 0 也没了（KC-42）
    }

    @Test("取消的几种办法都回到原样（KC-30）：取消、更新说明弹出（实验 X5）；换页、关窗口、退到后台都调 cancel()")
    func cancels() async throws {
        let r = try recorder()
        let flag = Flag()
        r.updateSheetShown = { flag.on }
        r.start(.rate5)
        r.cancel()
        #expect(r.phase == .idle)
        r.start(.rate5)
        flag.on = true
        for _ in 0..<50 where r.isRecording { try await Task.sleep(for: .milliseconds(10)) }
        #expect(r.phase == .idle)
        // 更新说明开着时点键帽：不开始录
        r.start(.rate5)
        #expect(r.phase == .idle)
        #expect(r.store.keymap == .standard)
    }

    @Test("改回默认：没有冲突直接改回；默认键被别的动作用着时逐个先问，取消就不变（KC-119 至 KC-121）")
    func restoreOne() throws {
        let layout = try abc()
        var k = Keymap.standard.assigning(p, to: .rate5, layout: layout)
        let r = try recorder(k)
        r.restore(.rate5)
        #expect(r.store.keymap.keys(for: .rate5) == [.digit(5)] && r.phase == .idle)
        // 5 给了“信息”：恢复评 5 星要先问
        k = k.assigning(.digit(5), to: .info, layout: layout)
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

    @Test("RV-06：小键盘 5 被“送到第 1 个”占走后点评 5 星的小箭头：先问小键盘 5 这一个，确认后小键盘 5 回到评 5 星，“送到第 1 个”未设置")
    func restoreKeypadTwin() throws {
        let layout = try abc()
        let kp5 = KeyStroke.code(87)
        let r = try recorder(Keymap.standard.assigning(kp5, to: .favorite1, layout: layout))
        r.restore(.rate5)
        guard case .pendingRestore(.rate5, let steps, 0) = r.phase else { Issue.record("\(r.phase)"); return }
        #expect(steps.map(\.stroke) == [kp5] && steps.map(\.info.owner) == [.favorite1])
        r.confirm()
        #expect(!r.store.keymap.isChanged(.rate5) && r.store.match(87, [])?.action == .rate5)
        #expect(r.store.keymap.keys(for: .favorite1).isEmpty)
    }

    @Test("全部恢复默认：先确认，确认后全部回到默认、“仍然使用”过的也清掉（KC-122、KC-123）；没改过时点不动（KC-15）")
    func restoreAll() throws {
        let r = try recorder()
        r.askRestoreAll()
        #expect(r.phase == .idle)
        r.start(.rate5)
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

    @Test("键帽的样子：默认、改过的、未设置（KC-06）；一行只有一个键帽，没有固定键、没有空位（8.37 KO-01、KO-02、KO-12）；改过的行有小箭头，提示写默认的键（KC-08、KC-T27）")
    func rows() throws {
        let layout = try abc()
        var k = Keymap.standard.assigning(.char("a", 0), to: .goPrevious, layout: layout)
        k.setKeys([], for: .rateClear)
        let prev = ShortcutTableModel.row(for: .goPrevious, keymap: k, layout: layout)
        #expect(prev.caps.map(\.text) == ["A"] && prev.caps.map(\.style) == [.changed] && prev.caps[0].recordable)
        #expect(prev.showsRestore && prev.restoreHelp == String(localized: "改回默认（\("←")）"))
        let clear = ShortcutTableModel.row(for: .rateClear, keymap: k, layout: layout)
        #expect(clear.caps.map(\.style) == [.unset] && clear.caps[0].recordable)
        #expect(clear.restoreHelp == String(localized: "改回默认（\("0")）"))
        let trash = ShortcutTableModel.row(for: .trash, keymap: .standard, layout: layout)
        #expect(!trash.showsRestore && trash.caps.map(\.text) == ["⌫"] && trash.caps.map(\.style) == [.normal])
        #expect(trash.restoreHelp == String(localized: "改回默认（\("⌫")）"))
        // 全默认：原来固定键的 5 行都是普通键帽，点了能录
        let label = { (a: ShortcutAction) in ShortcutTableModel.row(for: a, keymap: .standard, layout: layout).caps }
        #expect([ShortcutAction.goPrevious, .goNext, .goFirst, .goLast, .videoPlayPause].map { label($0).map(\.text) }
                == [["←"], ["→"], ["Home"], ["End"], [String(localized: "空格")]])
        for row in ShortcutTableModel.groups(.standard, layout: layout).flatMap(\.rows) {
            #expect(row.caps.count == 1 && row.caps.allSatisfy { $0.recordable && $0.style != .fixed }, "\(row.action.rawValue)")
        }
    }

    @Test("录键时：键帽换成录键框，后面“取消”“删掉这个键”，下面灰字；“未设置”的行只有“取消”；红字、黄字换掉灰字（KC-21、KC-22、KC-67、KC-68、8.37 KO-10）")
    func recordingRow() throws {
        let layout = try abc()
        let row = ShortcutTableModel.row(for: .rate5, keymap: .standard, layout: layout, phase: .recording(.rate5))
        #expect(row.caps.map(\.style) == [.recording] && row.recordButtons == true && row.line == .hint && !row.showsRestore)
        var unset = Keymap.standard
        unset.setKeys([], for: .rate5)
        let fresh = ShortcutTableModel.row(for: .rate5, keymap: unset, layout: layout, phase: .recording(.rate5))
        #expect(fresh.caps.map(\.style) == [.recording] && fresh.recordButtons == false)
        let notice = ShortcutRecorder.Notice(action: .rate5, message: "x")
        let red = ShortcutTableModel.row(for: .rate5, keymap: .standard, layout: layout, phase: .recording(.rate5), notice: notice)
        #expect(red.line == .rejected("x"))
        let entry = try #require(SystemShortcuts.check(.code(19, [.control]), in: layout))
        let yellow = ShortcutTableModel.row(for: .rate5, keymap: .standard, layout: layout,
                                            phase: .pendingSystem(.rate5, .code(19, [.control]), entry))
        #expect(yellow.caps.map(\.style) == [.warning] && yellow.caps[0].text == "⌃2" && yellow.recordButtons == nil)
        #expect(yellow.line == .warning(entry.message))
        // 别的行不受影响
        let other = ShortcutTableModel.row(for: .rate4, keymap: .standard, layout: layout, phase: .recording(.rate5))
        #expect(other.line == nil && other.caps.map(\.style) == [.normal])
    }

    // MARK: - 右键一行的菜单（spec 8.29 KC-220 至 KC-223，2026-12-21 晚 8.37 KO-12）

    @Test("右键菜单两段：有键时“删掉“P””、改回默认（默认的键，没改过灰）；没有“再加一个键”（8.37 KO-12）")
    func contextMenu() throws {
        let layout = try abc()
        let menu = { (a: ShortcutAction, k: Keymap) in ShortcutTableModel.menu(for: a, keymap: k, layout: layout) }
        let titles = { (m: [[ShortcutTableModel.MenuItem]]) in m.map { $0.map(\.title) } }
        let enabled = { (m: [[ShortcutTableModel.MenuItem]]) in m.map { $0.map(\.enabled) } }
        var k = Keymap.standard.assigning(p, to: .rate5, layout: layout)
        k = k.assigning(.char("d", 2), to: .goNext, layout: layout)
        k.setKeys([], for: .rateClear)

        // 改过：“评 5 星”改成 P
        let rate5 = menu(.rate5, k)
        #expect(titles(rate5) == [[String(localized: "删掉“\("P")”")], [String(localized: "改回默认（\("5")）")]])
        #expect(enabled(rate5) == [[true], [true]])
        #expect(rate5[0][0].command == .remove && rate5[1][0].command == .restore)
        // 默认：改回默认是灰的
        let rate1 = menu(.rate1, k)
        #expect(titles(rate1) == [[String(localized: "删掉“\("1")”")], [String(localized: "改回默认（\("1")）")]])
        #expect(enabled(rate1) == [[true], [false]])
        // “移到废纸篓”默认只有 ⌫（KO-03）
        let trash = menu(.trash, k)
        #expect(titles(trash) == [[String(localized: "删掉“\("⌫")”")], [String(localized: "改回默认（\("⌫")）")]])
        // 原来的固定键行：→ 换成 D，和别的行一样；← 也能删
        let next = menu(.goNext, k)
        #expect(titles(next) == [[String(localized: "删掉“\("D")”")], [String(localized: "改回默认（\("→")）")]])
        #expect(enabled(next) == [[true], [true]])
        #expect(titles(menu(.goPrevious, k)) == [[String(localized: "删掉“\("←")”")], [String(localized: "改回默认（\("←")）")]])
        // 删掉了（未设置）：没有“删掉”这一段，改回默认能点
        let clear = menu(.rateClear, k)
        #expect(titles(clear) == [[String(localized: "改回默认（\("0")）")]])
        #expect(enabled(clear) == [[true]])
        // 每一行最多一项“删掉”
        for a in ShortcutAction.allCases where a.isBuilt {
            let removes = menu(a, k).joined().filter { $0.command == .remove }
            #expect(removes.count == k.keys(for: a).count && removes.count <= 1)
        }
        // “不能改的”一组不是能改的行，没有菜单（KC-220）
        #expect(!ShortcutTableModel.groups(k, layout: layout).contains { $0.id == .unchangeable })
    }

    @Test("系统菜单：段之间分隔线；灰的项点不动；菜单项带命令（8.37 KO-12）")
    func systemMenu() throws {
        let layout = try abc()
        let trash = RowMenuCatcher.menu(ShortcutTableModel.menu(for: .trash, keymap: .standard, layout: layout), target: nil, action: nil)
        #expect(trash.items.map(\.isSeparatorItem) == [false, true, false])
        #expect(trash.items[0].isEnabled && !trash.items[2].isEnabled && !trash.autoenablesItems)
        #expect([0, 2].map { RowMenuCatcher.command(of: trash.items[$0]) } == [.remove, .restore])
        var k = Keymap.standard
        k.setKeys([], for: .goPrevious)
        let prev = RowMenuCatcher.menu(ShortcutTableModel.menu(for: .goPrevious, keymap: k, layout: layout), target: nil, action: nil)
        #expect(prev.items.map(\.isSeparatorItem) == [false] && prev.items[0].isEnabled)
        #expect(!prev.items.contains { $0.title == "再加一个键" || $0.title == "Add Another Key" })
    }

    @Test("读屏的操作和菜单里能点的项一样：删掉“P”、改回默认（KC-227、8.37 KO-T02）")
    func accessibilityActions() throws {
        let layout = try abc()
        let k = Keymap.standard.assigning(p, to: .rate5, layout: layout)
        let restoreName = String(localized: ShortcutTableModel.restoreSpoken)
        let rate5 = ShortcutTableModel.row(for: .rate5, keymap: k, layout: layout)
        #expect(rate5.actions == [.init(command: .remove, name: String(localized: "删掉“\("P")”")), .init(command: .restore, name: restoreName)])
        // 默认：只有“删掉”
        #expect(ShortcutTableModel.row(for: .trash, keymap: k, layout: layout).actions.map(\.command) == [.remove])
        var unset = k
        unset.setKeys([], for: .goPrevious)
        #expect(ShortcutTableModel.row(for: .goPrevious, keymap: unset, layout: layout).actions.map(\.command) == [.restore])
    }

    @Test("菜单项做的事：删掉不问、改回默认同小箭头；没改过时改回默认什么都不做（KC-222）")
    func menuCommands() throws {
        let layout = try abc()
        let r = try recorder(Keymap.standard.assigning(p, to: .rate5, layout: layout))
        r.perform(.remove, for: .rate5)
        #expect(r.phase == .idle && r.store.keymap.keys(for: .rate5).isEmpty)
        r.perform(.restore, for: .rate5)
        #expect(r.phase == .idle && r.store.keymap.keys(for: .rate5) == [.digit(5)] && !r.store.keymap.isChanged(.rate5))
        let before = r.store.keymap.overrides
        r.perform(.restore, for: .rate5)
        #expect(r.store.keymap.overrides == before && r.phase == .idle)
        // 原来的固定键行一样能删：“上一个”删掉后 ← 不再是它的键
        r.perform(.remove, for: .goPrevious)
        #expect(r.store.keymap.keys(for: .goPrevious).isEmpty && r.store.match(KeyCode.left, []) == nil)
    }

    @Test("录键时右键一行：先取消录键（黄字的键不设上），再按取消后的键出菜单；确认框开着时不出菜单（KC-223）")
    func menuCancelsRecording() throws {
        let r = try recorder()
        r.start(.rate5)
        let m = try #require(r.openMenu(for: .rate4))
        #expect(r.phase == .idle && r.activeAction == nil)
        #expect(m.map { $0.map(\.command) } == [[.remove], [.restore]])
        // 同一行也一样
        r.start(.rate5)
        _ = r.openMenu(for: .rate5)
        #expect(r.phase == .idle)
        // 黄色提示还在：取消，⌃2 不设上
        r.start(.rate5)
        r.handle(stroke: .code(19, [.control]))
        guard case .pendingSystem = r.phase else { Issue.record("应该是黄色提示"); return }
        _ = r.openMenu(for: .rate1)
        #expect(r.phase == .idle && r.store.keymap.keys(for: .rate5) == [.digit(5)])
        // 确认框开着：不出菜单，确认框还在
        r.askRestoreAll()
        let layout = r.store.layout
        r.store.apply(r.store.keymap.assigning(p, to: .rate5, layout: layout))
        r.askRestoreAll()
        #expect(r.phase == .confirmingRestoreAll)
        #expect(r.openMenu(for: .rate1) == nil && r.phase == .confirmingRestoreAll)
        r.perform(.remove, for: .rate1)
        #expect(r.phase == .confirmingRestoreAll && r.store.keymap.keys(for: .rate1) == [.digit(1)])
    }

    @Test("页顶说明换成新的一句；“再加一个键”“最多两个键”这些字不再有（8.37 KO-13、KO-T01）")
    func newCopy() throws {
        let en = try #require(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        let zh = try #require(Bundle.main.path(forResource: "zh-Hans", ofType: "lproj").flatMap(Bundle.init(path:)))
        let header = "点一个键可以换成别的键。改过的键是绿色的，旁边的箭头可以改回默认。"
        #expect(ShortcutTableModel.headerText == String(localized: String.LocalizationValue(header)))
        let pairs: [(String, String)] = [
            (header, "Click a key to change it. Changed keys are green; click the arrow next to one to restore its default."),
            ("删掉“%@”", "Remove “%@”"),
            ("改回默认（%@）", "Restore Default (%@)"),
        ]
        for (key, english) in pairs {
            #expect(en.localizedString(forKey: key, value: "缺", table: nil) == english)
        }
        #expect(en.localizedString(forKey: "shortcuts.a11y.restoreDefault", value: "缺", table: nil) == "Restore default")
        #expect(zh.localizedString(forKey: "shortcuts.a11y.restoreDefault", value: "缺", table: nil) == "改回默认")
        // 不再用的字从字符串表里删掉了
        for gone in ["再加一个键", "最多两个键", "最多两个键。要换，点其中一个键重新录。", "shortcuts.a11y.addKey",
                     "点一个键可以换成别的键，右键一行可以再加一个键。改过的键是蓝色的，旁边的箭头可以改回默认。", "添加按键",
                     "点按一个键可以改成别的键。改过的键是蓝色的，旁边的箭头可以改回默认。", "上一个（← ↑）", "下一个（→ ↓）"] {
            #expect(en.localizedString(forKey: gone, value: "缺", table: nil) == "缺", "\(gone)")
        }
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

    @Test("冲突框的文字：小键盘那一份留下时写“少了这个键”（KC-41）；别的情况写“没有键了”；⇧R 被分走时加第二句（KC-59、KC-65、8.37 KO-11）")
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
