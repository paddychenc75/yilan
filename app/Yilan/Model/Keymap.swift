import Foundation
import SwiftUI

// 一份按键数据（v0.8 技术方案第一部分 3.1、3.3、3.10）：默认表 + 用户的改动 → 每个动作的键；再加上当前键盘布局，
// 算成一张查找表（物理按键 → 动作）。菜单、右键菜单、速查表、设置表、悬停提示都从这里读（KC-134）。
// 全是值类型上的纯函数，不碰界面、不碰存储（存取在 `KeymapStore`）。
//
// K1 只做到“默认数据 + 解析成查找表 + 显示用的几个接口”；录键结果、冲突、删除、恢复、“改过 N 个键”、
// 读存储时的 KC-131 / KC-193 规则在 K3 加。

struct Keymap: Equatable, Sendable {
    /// 和默认不一样的动作：有这一行就整行替换这个动作看得到的键（有序，最多两个；空数组 = 删光了 / 被挤光了，KC-127、KC-128）
    var overrides: [ShortcutAction: [KeyStroke]] = [:]

    /// 全部默认（0.7 的键加上这一版的新默认键，KC-123、KC-129）
    static let standard = Keymap()

    /// 这个动作看得到的键（设置表里的键帽，不含固定键），按显示顺序；没做的尽量做返回空
    func keys(for a: ShortcutAction) -> [KeyStroke] {
        guard a.isBuilt else { return [] }
        return overrides[a] ?? a.defaults.keys
    }

    /// 固定键（只显示，不能改；不进查找表）
    func fixedKeys(for a: ShortcutAction) -> [KeyStroke] {
        a.isBuilt ? a.defaults.fixed : []
    }

    /// 看得到的第一个键（第三部分常用文件夹设置页的键帽，FV-06；悬停提示，KC-165）
    func primaryKey(for a: ShortcutAction) -> KeyStroke? {
        keys(for: a).first
    }

    /// 菜单上写的键：排在前面的那个，小键盘的键写不出来就跳到下一个（KC-140、KC-142）
    func menuKey(for a: ShortcutAction) -> KeyStroke? {
        keys(for: a).first { $0.menuShortcut != nil }
    }

    /// SwiftUI 菜单项的快捷键（`App/YilanApp.swift` 的菜单栏用）；没有键返回 nil（KC-136）
    func keyboardShortcut(for a: ShortcutAction) -> KeyboardShortcut? {
        menuKey(for: a)?.menuShortcut?.keyboardShortcut
    }

    /// 0.7 的同义键：只在这个动作的第一个默认键还在时才有（技术方案 3.3）
    func legacyKeys(for a: ShortcutAction) -> [KeyStroke] {
        let d = a.defaults
        guard let first = d.keys.first, keys(for: a).contains(first) else { return [] }
        return d.legacy
    }
}

// MARK: - 查找表（技术方案第一部分 3.3）

extension Keymap {
    /// 一个物理按键从哪来
    enum Via: Hashable, Sendable {
        /// 用户看得到的第几个键
        case key(Int)
        /// 小键盘那一份（KC-39）
        case keypadTwin
        /// ⌘ 加数字行的 ⇧⌘ 那一份（KC-43）
        case shiftCommandTwin
        /// 0.7 的同义键（⌘=、⇧ 加 44 号键、逗号句号的键位）
        case legacy
        /// 派生键 ⇧K（KC-50）
        case derived
    }

    struct Match: Hashable, Sendable {
        let action: ShortcutAction
        let via: Via
    }

    /// 一个键在这个布局上落在哪个物理按键。查找表的键一律是 `.code(键码)` + 修饰键：
    /// 字符键先在布局里找打出这个字符的键（为打出它要按的 ⇧ / ⌥ 算进修饰键），找不到退回录键时的位置（KC-95、KC-96、KC-202）
    static func chord(for s: KeyStroke, in layout: KeyLayout) -> KeyChord {
        switch s.key {
        case .code(let c):
            return KeyChord(.code(c), s.mods)
        case .char(let ch, let recorded):
            if let hit = layout.locate(ch) { return KeyChord(.code(hit.code), s.mods.union(hit.mods)) }
            return KeyChord(.code(recorded), s.mods)
        }
    }

    /// 0.7 同义键落在哪些物理按键。按位置的就是它；按字符的照 0.7 的认法（0.7 `KeyChord` 认 `charactersIgnoringModifiers`，
    /// `KeyChord.matches` 认打出的字符）：这个布局上打出这个字符的所有键，带 ⇧ 的看 ⇧ 那一层，修饰键照写，小键盘也算
    /// （0.7 里小键盘的 = 加 ⌘ 是放大、小键盘的 . 是前进一帧）
    static func legacyChords(for s: KeyStroke, in layout: KeyLayout) -> [KeyChord] {
        switch s.key {
        case .code(let c):
            return [KeyChord(.code(c), s.mods)]
        case .char(let ch, _):
            let shift: KeyLayout.Shift = s.mods.contains(.shift) ? .shift : .none
            return (UInt16(0)..<128).filter { code in
                let typed = layout.char(code, shift)
                return !typed.isEmpty && typed.lowercased() == ch
            }.map { KeyChord(.code($0), s.mods) }
        }
    }

    /// 解析成查找表：物理按键（`.code(键码)` + 修饰键）→ 动作。三档优先，低档不会盖掉高档；同一档里先到先得：
    /// ① 看得到的键；② 附带的按法（小键盘那一份、⇧⌘ 那一份、0.7 同义键，按这个顺序）；③ 派生键 ⇧K。
    /// 固定键不进表（仍由 `KeyBindings` 认）；没做的尽量做不进表；评星的派生键只在做了 KC10 时才有（KC-52）
    func resolved(in layout: KeyLayout) -> [KeyChord: Match] {
        var table: [KeyChord: Match] = [:]
        func put(_ chord: KeyChord, _ match: Match) {
            if table[chord] == nil { table[chord] = match }
        }
        let actions = ShortcutAction.allCases.filter(\.isBuilt)
        // ① 看得到的键
        for a in actions {
            for (i, s) in keys(for: a).enumerated() { put(Self.chord(for: s, in: layout), Match(action: a, via: .key(i))) }
        }
        // ② 附带的按法
        for a in actions {
            for s in keys(for: a) {
                if let twin = s.keypadTwinCode { put(KeyChord(.code(twin), s.mods), Match(action: a, via: .keypadTwin)) }
            }
        }
        for a in actions {
            for s in keys(for: a) where s.hasShiftCommandTwin {
                put(KeyChord(.code(s.code), [.command, .shift]), Match(action: a, via: .shiftCommandTwin))
            }
        }
        for a in actions {
            for s in legacyKeys(for: a) {
                for chord in Self.legacyChords(for: s, in: layout) { put(chord, Match(action: a, via: .legacy)) }
            }
        }
        // ③ 派生键：不带修饰键的键 K 的 ⇧K（⌫ 没有，KC-51）；小键盘那一份的 ⇧ 也算（KC-174）
        for a in actions where BuildFeature.shiftRateAdvance.isBuilt || a.group != .rating {
            for s in keys(for: a) where s.mods.isEmpty && s.key != .code(KeyCode.delete) {
                var shifted = s
                shifted.mods = [.shift]
                put(Self.chord(for: shifted, in: layout), Match(action: a, via: .derived))
                if let twin = s.keypadTwinCode { put(KeyChord(.code(twin), [.shift]), Match(action: a, via: .derived)) }
            }
        }
        return table
    }
}

// MARK: - 悬停提示（KC-165）

enum Shortcuts {
    /// 按钮的悬停提示：动作有键写“名字（键）”（英文“Name (Key)”），写排在前面的那个键；没键只写名字，不带括号
    @MainActor
    static func help(_ name: String, _ a: ShortcutAction) -> String {
        let store = KeymapStore.shared
        return help(name, a, keymap: store.keymap, layout: store.layout)
    }

    /// 同上，给定按键数据和布局（测试用）
    static func help(_ name: String, _ a: ShortcutAction, keymap: Keymap, layout: KeyLayout) -> String {
        guard let key = keymap.primaryKey(for: a) else { return name }
        let label = key.label(in: layout)
        return String(localized: "\(name)（\(label)）", comment: "悬停提示：按钮的名字（快捷键）")
    }
}
