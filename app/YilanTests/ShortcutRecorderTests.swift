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

    @Test("键帽的样子：默认、改过的、固定键、未设置（KC-06、KC-07）；改过的行有小箭头，提示写默认的键（KC-08、KC-T27）；满两个键不出 +（KC-48）")
    func rows() throws {
        let layout = try abc()
        var k = Keymap.standard.assigning(.char("a", 0), to: .goPrevious, slot: .add, layout: layout)
        k.setKeys([], for: .rateClear)
        let prev = ShortcutTableModel.row(for: .goPrevious, keymap: k, layout: layout)
        #expect(prev.caps.map(\.text) == ["←", "↑", "A"])
        #expect(prev.caps.map(\.style) == [.fixed, .fixed, .changed])
        #expect(prev.caps[0].help == ShortcutTableModel.fixedHelp && prev.caps[0].slot == nil)
        #expect(prev.showsRestore && prev.restoreHelp == String(localized: "改回默认（\(ShortcutTableModel.unsetText)）"))
        #expect(prev.canAdd)
        let clear = ShortcutTableModel.row(for: .rateClear, keymap: k, layout: layout)
        #expect(clear.caps.map(\.style) == [.unset] && clear.caps[0].slot == .add)
        #expect(clear.restoreHelp == String(localized: "改回默认（\("0")）"))
        let trash = ShortcutTableModel.row(for: .trash, keymap: .standard, layout: layout)
        #expect(!trash.canAdd && trash.nameHelp != nil && !trash.showsRestore)
        #expect(trash.caps.map(\.text) == ["⌫", "⌘⌫"])
    }

    @Test("录键时：键帽换成录键框，后面“取消”“删掉这个键”，下面灰字；+ 新加的只有“取消”；红字、黄字换掉灰字（KC-21、KC-22、KC-32、KC-67、KC-68）")
    func recordingRow() throws {
        let layout = try abc()
        let row = ShortcutTableModel.row(for: .rate5, keymap: .standard, layout: layout, phase: .recording(.rate5, .replace(0)))
        #expect(row.caps.map(\.style) == [.recording] && row.recordButtons == true && row.line == .hint && !row.showsRestore && !row.canAdd)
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
}
