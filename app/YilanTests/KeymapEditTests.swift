import Foundation
import Testing
@testable import Yilan

// v0.8 K3 改键的纯函数（技术方案第一部分 3.8、3.9、第 7 节 KeymapEditTests）：录键各结果、冲突各类、确认后两边的键、
// 小键盘那一份留下 / 去掉 / 一起删、⇧⌘ 那一份跟着走、派生键优先和回来、一个动作一个键、单行和全部恢复、N 的算法。
// 对应 spec KC-24、KC-31 至 KC-66、KC-119 至 KC-124、KC-14、KC-131、KC-196，2026-12-21 晚 8.37 KO-01 至 KO-20

@MainActor
private func abc() throws -> KeyLayout { try #require(KeyLayout.load(id: "com.apple.keylayout.ABC")) }

private let P = KeyStroke.char("p", 35)

@Suite("改键：录键结果、冲突、删除、恢复（v0.8 K3）")
@MainActor
struct KeymapEditTests {
    /// 查找表里这个物理按键归谁
    private func owner(_ k: Keymap, _ code: UInt16, _ mods: KeyChord.Mods = [], _ layout: KeyLayout) -> ShortcutAction? {
        k.resolved(in: layout)[KeyChord(.code(code), mods)]?.action
    }

    private func ready(_ outcome: Keymap.RecordOutcome) throws -> Keymap {
        guard case .ready(let k) = outcome else { Issue.record("不是直接设上：\(outcome)"); throw CancellationError() }
        return k
    }

    @Test("KC-24、KC-34：“评 5 星”换成 P 直接设上；5 不再评星（小键盘的 5 也跟着去掉）；这一行算改过，N = 1")
    func replace() throws {
        let layout = try abc()
        let k = try ready(Keymap.standard.proposal(P, for: .rate5, layout: layout))
        #expect(k.keys(for: .rate5) == [P])
        #expect(owner(k, 35, [], layout) == .rate5)
        #expect(owner(k, 23, [], layout) == nil)
        #expect(owner(k, 87, [], layout) == nil)
        #expect(k.isChanged(.rate5) && k.changedCount == 1 && k.hasChanges)
    }

    @Test("KC-33：录到这一行已有的键（同一个位置或另一个位置）什么都不变")
    func unchanged() throws {
        let layout = try abc()
        #expect(Keymap.standard.proposal(.digit(5), for: .rate5, layout: layout) == .unchanged)
        #expect(Keymap.standard.proposal(.code(KeyCode.delete), for: .trash, layout: layout) == .unchanged)
        #expect(Keymap.standard.proposal(.code(KeyCode.left), for: .goPrevious, layout: layout) == .unchanged)
    }

    @Test("KC-67、KC-70：固定键（Esc、回车、⇥、⌘↓）、系统标准键、清单乙不能设，原来的键不变（8.37 KO-09）")
    func rejected() throws {
        let layout = try abc()
        for s in [KeyStroke.code(KeyCode.escape), .code(KeyCode.returnKey), .code(KeyCode.tab), .code(KeyCode.down, [.command]),
                  .char("q", 12, [.command]), .code(KeyCode.tab, [.command])] {
            guard case .rejected(let e) = Keymap.standard.proposal(s, for: .rate5, layout: layout) else {
                Issue.record("\(s.label(in: layout)) 没有被拒"); continue
            }
            #expect(e.kind.isRejected)
        }
    }

    @Test("KC-68、KC-69：清单甲先黄色提示；点“仍然使用”后再判冲突，确认后记进 systemOK，之后同一个键不再提示")
    func systemWarning() throws {
        let layout = try abc()
        let ctrl2 = KeyStroke.digit(2, [.control])
        guard case .systemWarning(let e) = Keymap.standard.proposal(ctrl2, for: .rate5, layout: layout) else {
            Issue.record("⌃2 没有提示"); return
        }
        #expect(e.rule == "KC-75")
        // 仍然使用 → ⌃2 是橙色标签的键：再弹冲突确认框
        guard case .conflict(let info) = Keymap.standard.proposal(ctrl2, for: .rate5, layout: layout, systemConfirmed: true) else {
            Issue.record("仍然使用后没有判冲突"); return
        }
        #expect(info.owner == .tagOrange)
        let k = Keymap.standard.assigning(ctrl2, to: .rate5, layout: layout, systemConfirmed: true)
        #expect(k.isSystemOK(ctrl2, layout: layout))
        #expect(owner(k, 19, [.control], layout) == .rate5)
        // 之后再给别的动作录 ⌃2：不再提示，直接判冲突
        guard case .conflict(let again) = k.proposal(ctrl2, for: .rate4, layout: layout) else {
            Issue.record("第二次还在提示"); return
        }
        #expect(again.owner == .rate5)
        // F5（没有冲突）：仍然使用后直接设上
        let f5 = KeyStroke.code(96)
        if case .systemWarning = Keymap.standard.proposal(f5, for: .info, layout: layout) {} else { Issue.record("F5 没有提示") }
        let withF5 = try ready(Keymap.standard.proposal(f5, for: .info, layout: layout, systemConfirmed: true))
        #expect(withF5.keys(for: .info).last == f5 && withF5.systemOK == [f5])
    }

    @Test("KC-72、KC-124：默认的 ⌃1–⌃7 不提示，恢复默认不查清单；用户自己再录一次默认的 ⌃2 照样提示")
    func defaultsNotWarned() throws {
        let layout = try abc()
        let removed = Keymap.standard.removingKey(from: .tagOrange)
        #expect(removed.keys(for: .tagOrange).isEmpty)
        #expect(removed.restoreConflicts(for: .tagOrange, layout: layout).isEmpty)
        #expect(removed.restoring(.tagOrange, layout: layout) == .standard)
        if case .systemWarning = removed.proposal(.digit(2, [.control]), for: .tagOrange, layout: layout) {} else {
            Issue.record("再录 ⌃2 没有提示")
        }
    }

    @Test("KC-57、KC-59、KC-65：R 给“评 5 星”：冲突，“向右旋转”一个键都不剩；确认后不互换，原来的 5 不给向右旋转")
    func conflictLeavesNone() throws {
        let layout = try abc()
        let r = KeyStroke.char("r", 15)
        guard case .conflict(let info) = Keymap.standard.proposal(r, for: .rate5, layout: layout) else {
            Issue.record("没有冲突"); return
        }
        #expect(info.owner == .rotateRight && info.kind == .key(leavesNone: true))
        // 没做 KC10 时没有第二句；做了时 ⇧R 仍是向左旋转，第二句说“评 5 星并跳”没有键（KC-65）
        if BuildFeature.shiftRateAdvance.isBuilt {
            #expect(info.shadow?.action == .rotateLeft && info.shadow?.stroke == .char("r", 15, [.shift]))
        } else {
            #expect(info.shadow == nil)
        }
        let k = Keymap.standard.assigning(r, to: .rate5, layout: layout)
        #expect(k.keys(for: .rotateRight).isEmpty)
        #expect(k.keys(for: .rate5) == [r])
        #expect(owner(k, 23, [], layout) == nil)
        // KC-54：⇧R 仍是向左旋转（明确分的优先），R 给了评 5 星后 ⇧R 也不归评 5 星
        #expect(owner(k, 15, [.shift], layout) == .rotateLeft)
        #expect(k.changedCount == 2)
    }

    @Test("KC-41：主键盘的 1 给了“送到第 1 个常用文件夹”：小键盘的 1 留在评 1 星，变成看得到的“小键盘 1”；冲突框写“就少了这个键”")
    func keypadTwinStays() throws {
        let layout = try abc()
        guard case .conflict(let info) = Keymap.standard.proposal(.digit(1), for: .favorite1, layout: layout) else {
            Issue.record("没有冲突"); return
        }
        #expect(info.owner == .rate1 && info.kind == .key(leavesNone: false))
        let k = Keymap.standard.assigning(.digit(1), to: .favorite1, layout: layout)
        #expect(k.keys(for: .rate1) == [.code(83)])
        #expect(k.keys(for: .rate1).first?.keypadTwin == false)
        // 一个动作一个键：1 换掉了 ⌥1（8.37 KO-10）
        #expect(k.keys(for: .favorite1) == [.digit(1)])
        #expect(owner(k, 18, [], layout) == .favorite1)
        #expect(owner(k, 83, [], layout) == .rate1)
        #expect(owner(k, 18, [.option], layout) == nil)
        // N：改过的行数（KO-19）：评 1 星、送到第 1 个
        #expect(k.changedCount == 2)
    }

    @Test("KC-42、KC-62：小键盘的 1 单独给别的动作：问（评星的小键盘那一份），确认后评 1 星的 1 不再带小键盘；看得到的键没变，但这一行算改过（RV-06）")
    func keypadTwinTaken() throws {
        let layout = try abc()
        let kp1 = KeyStroke.code(83)
        guard case .conflict(let info) = Keymap.standard.proposal(kp1, for: .favorite1, layout: layout) else {
            Issue.record("没有冲突"); return
        }
        #expect(info.owner == .rate1 && info.kind == .keypadTwin(base: .digit(1)))
        let k = Keymap.standard.assigning(kp1, to: .favorite1, layout: layout)
        #expect(k.keys(for: .rate1) == [.digit(1)] && k.keys(for: .rate1).first?.keypadTwin == false)
        #expect(owner(k, 83, [], layout) == .favorite1 && owner(k, 18, [], layout) == .rate1)
        // 看得到的键没变，但小键盘那一份没了：算改过（RV-06），“改过 N 个键”里算 1 个（RV-07）
        #expect(k.isChanged(.rate1) && k.hasChanges)
        #expect(k.changedCount == 2)      // 评 1 星少了小键盘那一份 1，送到第 1 个加了小键盘 1
        // 标签的小键盘那一份：KC-63（附带的按法）
        guard case .conflict(let tag) = Keymap.standard.proposal(.code(84, [.control]), for: .rate5, layout: layout) else {
            Issue.record("没有冲突"); return
        }
        #expect(tag.owner == .tagOrange && tag.kind == .attached(base: .digit(2, [.control])))
    }

    @Test("KC-42 后半：删掉带小键盘那一份的键时，小键盘那一份一起去掉")
    func removeWithTwin() throws {
        let layout = try abc()
        let k = Keymap.standard.removingKey(from: .rate1)
        #expect(k.keys(for: .rate1).isEmpty)
        #expect(owner(k, 18, [], layout) == nil && owner(k, 83, [], layout) == nil)
    }

    @Test("KC-43、KC-44：⌘1 给了别的动作，⇧⌘1 跟过去；⇧⌘1 单独给别的动作：问，确认后 ⌘1 不再带它，删掉后也不带回来")
    func shiftCommandTwin() throws {
        let layout = try abc()
        let cmd1 = KeyStroke.digit(1, [.command])
        let moved = Keymap.standard.assigning(cmd1, to: .rate5, layout: layout)
        #expect(owner(moved, 18, [.command], layout) == .rate5)
        #expect(owner(moved, 18, [.command, .shift], layout) == .rate5)
        #expect(owner(moved, 83, [.command], layout) == .typeAll)   // 小键盘那一份留在原动作上（KC-41）
        let shiftCmd1 = KeyStroke.digit(1, [.shift, .command])
        guard case .conflict(let info) = Keymap.standard.proposal(shiftCmd1, for: .rate5, layout: layout) else {
            Issue.record("没有冲突"); return
        }
        #expect(info.owner == .typeAll && info.kind == .attached(base: cmd1))
        let split = Keymap.standard.assigning(shiftCmd1, to: .rate5, layout: layout)
        #expect(owner(split, 18, [.command, .shift], layout) == .rate5)
        #expect(owner(split, 18, [.command], layout) == .typeAll)
        #expect(split.keys(for: .typeAll).first?.shiftCommandTwin == false)
        let removed = split.removingKey(from: .rate5)
        #expect(owner(removed, 18, [.command, .shift], layout) == nil)
        // 只有恢复默认才带回来
        #expect(owner(removed.restoring(.typeAll, layout: layout), 18, [.command, .shift], layout) == .typeAll)
    }

    @Test("KC-53 至 KC-55、KC-63：⇧T 单独给别的动作：问（派生键），确认后 ⇧T 归它（换掉原来的 5），T 照旧；删掉后 ⇧T 回到 T 的派生键，这一行“未设置”")
    func derived() throws {
        let layout = try abc()
        let shiftT = KeyStroke.char("t", 17, [.shift])
        guard case .conflict(let info) = Keymap.standard.proposal(shiftT, for: .rate5, layout: layout) else {
            Issue.record("没有冲突"); return
        }
        #expect(info.owner == .viewStrip && info.kind == .attached(base: .char("t", 17)))
        let k = Keymap.standard.assigning(shiftT, to: .rate5, layout: layout)
        #expect(k.keys(for: .viewStrip) == [.char("t", 17)])   // 原动作不动
        #expect(owner(k, 17, [.shift], layout) == .rate5 && owner(k, 17, [], layout) == .viewStrip)
        let back = k.removingKey(from: .rate5)
        #expect(owner(back, 17, [.shift], layout) == .viewStrip)
        #expect(back.keys(for: .rate5).isEmpty && back.keys(for: .viewStrip) == [.char("t", 17)] && owner(back, 23, [], layout) == nil)
        #expect(back.restoring(.rate5, layout: layout) == .standard)
        // KC-66：录 T（T 和 ⇧T 都是缩略图栏的）只问一次，按看得到的键问；确认后两个都归本动作
        guard case .conflict(let t) = Keymap.standard.proposal(.char("t", 17), for: .rate5, layout: layout) else {
            Issue.record("没有冲突"); return
        }
        #expect(t.owner == .viewStrip && t.kind == .key(leavesNone: true))
        let both = Keymap.standard.assigning(.char("t", 17), to: .rate5, layout: layout)
        #expect(owner(both, 17, [], layout) == .rate5)
    }

    @Test("8.37 KO-03、KC-196：移到废纸篓默认只有 ⌫，⌘⌫ 不删；⌫ 给清除星级后废纸篓“未设置”；⌫ 换成 F13 或 ⌘⌫")
    func trash() throws {
        let layout = try abc()
        #expect(Keymap.standard.keys(for: .trash) == [.code(KeyCode.delete)])
        #expect(owner(.standard, 51, [], layout) == .trash && owner(.standard, 51, [.command], layout) == nil)
        guard case .conflict(let info) = Keymap.standard.proposal(.code(KeyCode.delete), for: .rateClear, layout: layout) else {
            Issue.record("没有冲突"); return
        }
        #expect(info.owner == .trash && info.kind == .key(leavesNone: true))
        let k = Keymap.standard.assigning(.code(KeyCode.delete), to: .rateClear, layout: layout)
        #expect(k.keys(for: .trash).isEmpty && k.isChanged(.trash))
        #expect(owner(k, 51, [], layout) == .rateClear)
        let f13 = try ready(Keymap.standard.proposal(.code(105), for: .trash, layout: layout))
        #expect(f13.keys(for: .trash) == [.code(105)])
        #expect(owner(f13, 51, [], layout) == nil && owner(f13, 105, [], layout) == .trash)
        let cmdDelete = try ready(Keymap.standard.proposal(.code(KeyCode.delete, [.command]), for: .trash, layout: layout))
        #expect(owner(cmdDelete, 51, [.command], layout) == .trash && owner(cmdDelete, 51, [], layout) == nil)
    }

    @Test("KC-31：删掉默认键算改过，N = 1；KC-37：一个键都不剩是空；录新键换掉原来的（8.37 KO-10）")
    func removeAndReplace() throws {
        let layout = try abc()
        let k = Keymap.standard.removingKey(from: .trash)
        #expect(k.isChanged(.trash) && k.changedCount == 1 && k.keys(for: .trash).isEmpty)
        #expect(k.removingKey(from: .trash) == k)
        let replaced = try ready(Keymap.standard.proposal(.code(105), for: .trash, layout: layout))
        #expect(replaced.keys(for: .trash) == [.code(105)])
    }

    @Test("8.37 KO-01：每个动作最多一个键：默认表每行最多一个；不管怎么录、怎么占，每行都不超过一个")
    func oneKeyEach() throws {
        let layout = try abc()
        #expect(ShortcutDefaults.all.allSatisfy { $0.keys.count <= 1 })
        var k = Keymap.standard
        let strokes: [KeyStroke] = [P, .digit(1), .code(83), .code(KeyCode.left), .code(KeyCode.up), .code(KeyCode.space),
                                    .digit(4, [.control]), .char("t", 17, [.shift]), .code(105), .code(KeyCode.delete, [.command])]
        for (i, s) in strokes.enumerated() {
            for a in [ShortcutAction.rate5, .goNext, .tagRed, .viewStrip] {
                k = k.assigning(s, to: a, layout: layout)
                #expect(ShortcutAction.allCases.allSatisfy { k.keys(for: $0).count <= 1 }, "\(i) \(a.rawValue)")
                #expect(k.keys(for: a).count == 1)
            }
        }
    }

    @Test("8.37 KO-04、KO-05：“上一个”换成 D 后 D 往回翻，←、↑、PageUp、⇧←、⇧↑、⇧PageUp 都不再是它的；改回默认全带回来")
    func previousToD() throws {
        let layout = try abc()
        let d = KeyStroke.char("d", 2)
        let std = Keymap.standard
        let none = KeyChord.Mods()
        let prevChords: [(UInt16, KeyChord.Mods)] = [(KeyCode.left, none), (KeyCode.up, none), (KeyCode.pageUp, none),
                                                     (KeyCode.left, .shift), (KeyCode.up, .shift), (KeyCode.pageUp, .shift)]
        let nextChords: [(UInt16, KeyChord.Mods)] = [(KeyCode.right, none), (KeyCode.down, none), (KeyCode.pageDown, none),
                                                     (KeyCode.right, .shift), (KeyCode.down, .shift), (KeyCode.pageDown, .shift)]
        // 默认：← ↑ PageUp 和带 ⇧ 的都是“上一个”；→ ↓ PageDown 是“下一个”；Home、End、空格
        for (code, mods) in prevChords {
            #expect(owner(std, code, mods, layout) == .goPrevious, "\(code) \(mods.rawValue)")
        }
        for (code, mods) in nextChords {
            #expect(owner(std, code, mods, layout) == .goNext, "\(code) \(mods.rawValue)")
        }
        #expect(owner(std, KeyCode.home, [], layout) == .goFirst && owner(std, KeyCode.home, .shift, layout) == .goFirst)
        #expect(owner(std, KeyCode.end, [], layout) == .goLast && owner(std, KeyCode.end, .shift, layout) == .goLast)
        #expect(owner(std, KeyCode.space, [], layout) == .videoPlayPause && owner(std, KeyCode.space, .shift, layout) == .videoPlayPause)
        // 换成 D
        let k = try ready(std.proposal(d, for: .goPrevious, layout: layout))
        #expect(k.keys(for: .goPrevious) == [d] && owner(k, 2, [], layout) == .goPrevious)
        for (code, mods) in prevChords {
            #expect(owner(k, code, mods, layout) == nil, "\(code) \(mods.rawValue)")
        }
        // “下一个”不受影响
        #expect(owner(k, KeyCode.down, [], layout) == .goNext && owner(k, KeyCode.pageDown, [], layout) == .goNext)
        // 改回默认：← 和附带的 ↑ PageUp 都回来；把 ← 录回来也一样
        let back = k.restoring(.goPrevious, layout: layout)
        #expect(back == .standard && owner(back, KeyCode.up, [], layout) == .goPrevious && owner(back, KeyCode.pageUp, .shift, layout) == .goPrevious)
        let rerecorded = try ready(k.proposal(.code(KeyCode.left), for: .goPrevious, layout: layout))
        #expect(rerecorded == .standard)
        // 删掉 ←：↑ 也不再往回翻
        let removed = std.removingKey(from: .goPrevious)
        #expect(owner(removed, KeyCode.left, [], layout) == nil && owner(removed, KeyCode.up, [], layout) == nil)
    }

    @Test("只改了顺序（删掉又加回同一个键）算没改，这一行不存；加回默认键时用默认那一个（带小键盘那一份）")
    func orderOnly() throws {
        let layout = try abc()
        let removed = Keymap.standard.removingKey(from: .trash)
        let back = try ready(removed.proposal(.code(KeyCode.delete), for: .trash, layout: layout))
        #expect(back == .standard && !back.isChanged(.trash))
        let rate1 = try ready(Keymap.standard.removingKey(from: .rate1).proposal(.digit(1), for: .rate1, layout: layout))
        #expect(rate1 == .standard)
        #expect(owner(rate1, 83, [], layout) == .rate1)
    }

    @Test("KC-14：N 按动作算，每个动作取新加和去掉里大的那个：5 换成 P、红色加 6、⌃4 被挤给评 3 星 → 评 5 星 1、红色 1、评 3 星 1、绿色 1")
    func changedCount() throws {
        let layout = try abc()
        var k = Keymap.standard.assigning(P, to: .rate5, layout: layout)
        k = k.assigning(.digit(6), to: .tagRed, layout: layout)
        k = k.assigning(.digit(4, [.control]), to: .rate3, layout: layout)
        #expect(k.keys(for: .tagGreen) == [.code(86, [.control])])   // 小键盘的 ⌃4 留下（KC-41）
        #expect(k.changedCount == 4)
        #expect(k.restoredAll == .standard && !k.restoredAll.hasChanges)
    }

    @Test("KC-119 至 KC-121：单行恢复；默认键正被别的动作用着时先列出来逐个问，恢复后从那个动作拿回来，那个动作“未设置”（8.37 KO-11）；别的行不变")
    func restoreRow() throws {
        let layout = try abc()
        var k = Keymap.standard.assigning(P, to: .rate5, layout: layout)
        k = k.assigning(.digit(5), to: .tagGreen, layout: layout)
        k = k.assigning(.char("x", 7), to: .rotateRight, layout: layout)
        let conflicts = k.restoreConflicts(for: .rate5, layout: layout)
        #expect(conflicts.map(\.info.owner) == [.tagGreen])
        let restored = k.restoring(.rate5, layout: layout)
        #expect(restored.keys(for: .rate5) == [.digit(5)] && restored.keys(for: .rate5).first?.keypadTwin == true)
        #expect(restored.keys(for: .tagGreen).isEmpty && restored.isChanged(.tagGreen))
        #expect(restored.keys(for: .rotateRight) == [.char("x", 7)])
        #expect(owner(restored, 35, [], layout) == nil)
    }

    @Test("KC-131：以后的新默认键撞了用户设给别的动作的键（含附带的按法），让给用户，这个动作没有键；派生键不算（KC-54）")
    func yieldToUser() throws {
        let layout = try abc()
        let user = Keymap(overrides: [.favorite1: [.digit(5)]])
        #expect(user.keys(for: .rate5).isEmpty)
        #expect(user.resolved(in: layout)[KeyChord(.code(23), [])]?.action == .favorite1)
        let direct = Keymap(overrides: [.rate5: [.char("i", 34)]])
        #expect(direct.keys(for: .info).isEmpty)
        // 用户的 ⌘1（带 ⇧⌘1）设给了评 5 星：默认的 ⌘1 让出；⇧⌘1 也算
        #expect(Keymap(overrides: [.rate5: [.digit(1, [.command])]]).keys(for: .typeAll).isEmpty)
        // 派生键不算：R 设给评 5 星，向左旋转的 ⇧R 照旧
        #expect(Keymap(overrides: [.rate5: [.char("r", 15)]]).keys(for: .rotateLeft) == [.char("r", 15, [.shift])])
        #expect(Keymap(overrides: [.favorite1: [.digit(1, [.option])]]).keys(for: .rate5) == [.digit(5, keypad: true)])
    }

    @Test("RV-06：评 5 星的小键盘 5 被别的动作占走：这一行算改过，有小箭头、右键“改回默认”能点；键帽提示不再写“也认小键盘的 5”；单行恢复先问、再把小键盘 5 带回来")
    func keypadTwinStolenIsChanged() throws {
        let layout = try abc()
        let kp5 = KeyStroke.code(87)
        let k = Keymap.standard.assigning(kp5, to: .favorite1, layout: layout)
        #expect(k.keys(for: .rate5) == [.digit(5)] && k.keys(for: .rate5).first?.keypadTwin == false)
        #expect(owner(k, 87, [], layout) == .favorite1)
        #expect(k.isChanged(.rate5))
        let row = ShortcutTableModel.row(for: .rate5, keymap: k, layout: layout)
        #expect(row.showsRestore)
        #expect(ShortcutTableModel.menu(for: .rate5, keymap: k, layout: layout).last?.first?.enabled == true)
        #expect(row.actions.contains { $0.command == .restore })
        let table = k.resolved(in: layout)
        let help = ShortcutTableModel.capHelp(k.keys(for: .rate5)[0], of: .rate5, table: table, keymap: k, layout: layout) ?? ""
        #expect(!help.contains(String(localized: "也认小键盘的 \("5")。")))
        // 单行恢复：小键盘 5 正被“送到第 1 个”用着，先问这一个
        let steps = k.restoreConflicts(for: .rate5, layout: layout)
        #expect(steps.map(\.stroke) == [kp5] && steps.map(\.info.owner) == [.favorite1])
        let restored = k.restoring(.rate5, layout: layout)
        // “送到第 1 个”的键就是小键盘 5，被拿走后“未设置”（8.37 KO-11）
        #expect(restored.keys(for: .favorite1).isEmpty && restored.changedCount == 1)
        #expect(owner(restored, 87, [], layout) == .rate5 && !restored.isChanged(.rate5))
    }

    @Test("RV-06：存下的数据里别的动作用了小键盘 5、评 5 星没有改动行（KC-131 那种）：评 5 星的 5 照留、不再带小键盘那一份，算改过；提示不写小键盘")
    func keypadTwinYieldedIsChanged() throws {
        let layout = try abc()
        let k = Keymap(overrides: [.favorite1: [.code(87)]])
        #expect(k.keys(for: .rate5) == [.digit(5)] && k.keys(for: .rate5).first?.keypadTwin == false)
        #expect(k.isChanged(.rate5) && ShortcutTableModel.row(for: .rate5, keymap: k, layout: layout).showsRestore)
        let help = ShortcutTableModel.capHelp(k.keys(for: .rate5)[0], of: .rate5, table: k.resolved(in: layout), keymap: k, layout: layout) ?? ""
        #expect(!help.contains(String(localized: "也认小键盘的 \("5")。")))
        // 没被占走的评 4 星照旧写
        let help4 = ShortcutTableModel.capHelp(k.keys(for: .rate4)[0], of: .rate4, table: k.resolved(in: layout), keymap: k, layout: layout) ?? ""
        #expect(help4.contains(String(localized: "也认小键盘的 \("4")。")))
        let restored = k.restoring(.rate5, layout: layout)
        #expect(owner(restored, 87, [], layout) == .rate5 && restored.keys(for: .rate5).first?.keypadTwin == true)
        // ⇧⌘ 那一份同样：⇧⌘1 设给了别的动作，“显示全部”的 ⌘1 不再带它，算改过
        let shift1 = Keymap(overrides: [.info: [.code(18, [.command, .shift])]])
        #expect(shift1.keys(for: .typeAll).first?.shiftCommandTwin == false && shift1.isChanged(.typeAll))
    }

    @Test("RV-07：“改过 N 个键”和“全部恢复默认”一致：只少了小键盘那一份的行算 1 个；只有“仍然使用”过的系统键、没有改过的键时按钮灰、N 不出现")
    func changedCountMatchesRestoreAll() throws {
        let layout = try abc()
        let k = Keymap.standard.assigning(.code(87), to: .favorite1, layout: layout)
        #expect(k.changedCount == 2 && k.hasChanges)
        #expect(ShortcutTableModel.restoreAllText(k).body == String(localized: "你改过的 \(2) 个键都会改回默认。"))
        // “仍然使用”过 F5，后来把这一行改回默认：没有改过的键了
        let f5 = KeyStroke.code(96)
        let withF5 = Keymap.standard.assigning(f5, to: .info, layout: layout, systemConfirmed: true)
        #expect(withF5.hasChanges && withF5.changedCount == 1)
        let back = withF5.restoring(.info, layout: layout)
        #expect(back.systemOK == [f5] && back.changedCount == 0 && !back.hasChanges)
        // 每种改法：能点时 N 一定大于 0
        for km in [k, withF5, back, Keymap(overrides: [.favorite1: [.code(87)]]), Keymap.standard.removingKey(from: .trash)] {
            #expect(km.hasChanges == (km.changedCount > 0))
        }
    }
}
