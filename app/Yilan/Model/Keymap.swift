import Foundation
import SwiftUI

// 一份按键数据（v0.8 技术方案第一部分 3.1、3.3、3.10）：默认表 + 用户的改动 → 每个动作的键；再加上当前键盘布局，
// 算成一张查找表（物理按键 → 动作）。菜单、右键菜单、速查表、设置表、悬停提示都从这里读（KC-134）。
// 全是值类型上的纯函数，不碰界面、不碰存储（存取在 `KeymapStore`）。
//
// 录键结果、冲突、删除、恢复、“改过 N 个键”在下面的“改键”一节（3.8、3.9）；存储格式在“存储”一节（4.2、4.3）。

struct Keymap: Sendable {
    /// 和默认不一样的动作：有这一行就整行替换这个动作看得到的键（有序，最多两个；空数组 = 删光了 / 被挤光了，KC-127、KC-128）
    var overrides: [ShortcutAction: [KeyStroke]] = [:]
    /// 点过“仍然使用”的系统键（KC-69）；全部恢复时清掉（KC-123）
    var systemOK: [KeyStroke] = []
    /// 读到但不生效的行：以后版本的动作、没做的尽量做、有不认识的键、两个动作存了同一个键（KC-132、KC-193）。
    /// 动作 ID → 那一行原样的 JSON，保存时原样写回
    var unknown: [String: Data] = [:]

    /// 全部默认（0.7 的键加上这一版的新默认键，KC-123、KC-129）
    static let standard = Keymap()

    /// 这个动作看得到的键（设置表里的键帽，不含固定键），按显示顺序；没做的尽量做返回空。
    /// 没有改动行的动作用默认键，但默认键撞了用户设给别的动作的键（含附带的按法）时让给用户，不生效（KC-131；算出来的，不存）；
    /// 只是默认键的小键盘那一份、⇧⌘ 那一份被用户设给了别的动作时，键照留，不再带那一份（RV-06：这一行算改过）
    func keys(for a: ShortcutAction) -> [KeyStroke] {
        guard a.isBuilt else { return [] }
        if let own = overrides[a] { return own }
        guard !overrides.isEmpty else { return a.defaults.keys }
        let taken = userOccupied
        return a.defaults.keys.filter { !taken.contains($0) }.map { k in
            var k = k
            if let twin = k.keypadTwinCode, taken.contains(.code(twin, k.mods)) { k.keypadTwin = false }
            if k.hasShiftCommandTwin, taken.contains(.code(k.code, [.command, .shift])) { k.shiftCommandTwin = false }
            return k
        }
    }

    /// 有改动行的动作占着的键：看得到的键、小键盘那一份、⇧⌘ 那一份（KC-131）。
    /// 派生键不算：明确设的键本来就比派生键优先（KC-54），默认的 ⇧R 不会因为用户把 R 设给了别的动作就让出来
    private var userOccupied: Set<KeyStroke> {
        var out: Set<KeyStroke> = []
        for (a, ks) in overrides where a.isBuilt {
            for k in ks {
                out.insert(k)
                if let twin = k.keypadTwinCode { out.insert(.code(twin, k.mods)) }
                if k.hasShiftCommandTwin { out.insert(.code(k.code, [.command, .shift])) }
            }
        }
        return out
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

// MARK: - 比较

extension KeyStroke {
    /// 连附带的按法标记一起比（`==` 只比键和修饰键）：存储时判断“和默认是不是完全一样”用
    func isIdentical(to o: KeyStroke) -> Bool {
        self == o && keypadTwin == o.keypadTwin && shiftCommandTwin == o.shiftCommandTwin
    }
}

extension Keymap: Equatable {
    /// 严格比较：键的标记也算（小键盘那一份被拿走后，按键数据就不一样了）
    static func == (a: Keymap, b: Keymap) -> Bool {
        guard a.overrides.count == b.overrides.count, a.systemOK == b.systemOK, a.unknown == b.unknown else { return false }
        return a.overrides.allSatisfy { action, ks in
            guard let other = b.overrides[action], other.count == ks.count else { return false }
            return zip(ks, other).allSatisfy { $0.isIdentical(to: $1) }
        }
    }

    /// 两组键是不是完全一样（不看顺序，标记也算）。只改了顺序算没改（技术方案 3.9）
    static func sameKeys(_ a: [KeyStroke], _ b: [KeyStroke]) -> Bool {
        a.count == b.count && a.allSatisfy { x in b.contains { $0.isIdentical(to: x) } }
            && b.allSatisfy { x in a.contains { $0.isIdentical(to: x) } }
    }
}

// MARK: - 改键：录键结果、冲突、删除、恢复、“改过 N 个键”（技术方案第一部分 3.8、3.9）

extension Keymap {
    /// 录的是这一行的哪个位置：替换第几个键，或点 + 新加的
    enum Slot: Equatable, Sendable {
        case replace(Int)
        case add
    }

    /// 给评星动作录 K 时，⇧K 已经明确分给了别的动作（KC-65，做了 KC10 才有）
    struct Shadow: Equatable, Sendable {
        let action: ShortcutAction
        let stroke: KeyStroke
    }

    /// 冲突确认框要用的（KC-57 至 KC-66）
    struct ConflictInfo: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            /// 原动作看得到的键；leavesNone：拿走后原动作一个键都不剩（KC-59 两种正文）
            case key(leavesNone: Bool)
            /// 评星的小键盘那一份（KC-62）；base 是它附在哪个键上
            case keypadTwin(base: KeyStroke)
            /// 别的附带按法：别的动作的小键盘那一份、⇧⌘ 那一份、0.7 同义键、派生键（KC-63）；base 是它附在哪个键上
            case attached(base: KeyStroke)
            /// 评星键的派生键（做了 KC10，KC-64）
            case ratingDerived(base: KeyStroke)
        }

        /// 原来是谁的
        let owner: ShortcutAction
        let kind: Kind
        /// KC-65 的第二句
        let shadow: Shadow?
    }

    /// 录到一个键之后怎么办（KC-24、KC-33、KC-57、KC-67 至 KC-70）
    enum RecordOutcome: Equatable, Sendable {
        /// 直接设上：新的按键数据，立即生效、保存
        case ready(Keymap)
        /// 就是这一行已有的键，什么都不变
        case unchanged
        /// 不能设：固定键、系统标准键、清单乙（红字）
        case rejected(SystemShortcuts.Entry)
        /// 清单甲：黄色提示，等“仍然使用 / 取消”；点“仍然使用”后带 `systemConfirmed: true` 再问一次
        case systemWarning(SystemShortcuts.Entry)
        /// 是别的动作的键：先弹确认框，确认后调 `assigning`
        case conflict(ConflictInfo)
    }

    /// 录键的判断（技术方案 3.8 的顺序）：不能设 → 没变化 → 清单甲 → 和一览自己的键冲突 → 设上
    func proposal(_ stroke: KeyStroke, for action: ShortcutAction, slot: Slot, layout: KeyLayout,
                  systemConfirmed: Bool = false) -> RecordOutcome {
        let entry = SystemShortcuts.check(stroke, in: layout)
        if let entry, entry.kind.isRejected { return .rejected(entry) }
        let chord = Self.chord(for: stroke, in: layout)
        // KC-33：这一行已有的键（同一个位置或另一个位置）
        if keys(for: action).contains(where: { Self.chord(for: $0, in: layout) == chord }) { return .unchanged }
        // KC-68、KC-69：清单甲，点过“仍然使用”的不再提示
        if let entry, !systemConfirmed, !isSystemOK(stroke, layout: layout) { return .systemWarning(entry) }
        if let info = conflict(stroke, for: action, layout: layout) { return .conflict(info) }
        return .ready(assigning(stroke, to: action, slot: slot, layout: layout, systemConfirmed: systemConfirmed))
    }

    /// 这个键是不是别的动作的（它的键、附带的按法、派生键都算，KC-56、KC-57）；不是返回 nil
    func conflict(_ stroke: KeyStroke, for action: ShortcutAction, layout: KeyLayout) -> ConflictInfo? {
        let table = resolved(in: layout)
        let chord = Self.chord(for: stroke, in: layout)
        guard let match = table[chord], match.action != action else { return nil }
        let owner = match.action
        let ownerKeys = keys(for: owner)
        let kind: ConflictInfo.Kind
        switch match.via {
        case .key(let i):
            // 拿走后还剩：别的键、留下变成看得到的小键盘那一份（KC-41）、固定键
            let stays = (ownerKeys[i].keypadTwinCode != nil ? 1 : 0) + ownerKeys.count - 1 + fixedKeys(for: owner).count
            kind = .key(leavesNone: stays == 0)
        case .keypadTwin:
            let base = ownerKeys.first { k in k.keypadTwinCode.map { KeyChord(.code($0), k.mods) } == chord } ?? stroke
            kind = owner.group == .rating ? .keypadTwin(base: base) : .attached(base: base)
        case .shiftCommandTwin:
            let base = ownerKeys.first { $0.hasShiftCommandTwin && KeyChord(.code($0.code), [.command, .shift]) == chord } ?? stroke
            kind = .attached(base: base)
        case .legacy:
            kind = .attached(base: owner.defaults.keys.first ?? stroke)
        case .derived:
            let base = ownerKeys.first { k in
                guard k.mods.isEmpty else { return false }
                var shifted = k
                shifted.mods = [.shift]
                return Self.chord(for: shifted, in: layout) == chord || k.keypadTwinCode.map { KeyChord(.code($0), [.shift]) } == chord
            } ?? stroke
            kind = owner.group == .rating ? .ratingDerived(base: base) : .attached(base: base)
        }
        return ConflictInfo(owner: owner, kind: kind, shadow: shadow(stroke, for: action, layout: layout, table: table))
    }

    /// KC-65：给评星动作录不带修饰键的 K，⇧K 已经明确分给了别的动作（做了 KC10 才有，否则 ⇧ 加评星键没有特别的意思）
    private func shadow(_ stroke: KeyStroke, for action: ShortcutAction, layout: KeyLayout, table: [KeyChord: Match]) -> Shadow? {
        guard BuildFeature.shiftRateAdvance.isBuilt, action.group == .rating, stroke.mods.isEmpty else { return nil }
        var shifted = stroke
        shifted.mods = [.shift]
        guard let m = table[Self.chord(for: shifted, in: layout)], m.action != action, case .key(let i) = m.via else { return nil }
        return Shadow(action: m.action, stroke: keys(for: m.action)[i])
    }

    /// 这个系统键点过“仍然使用”没有
    func isSystemOK(_ stroke: KeyStroke, layout: KeyLayout) -> Bool {
        let chord = Self.chord(for: stroke, in: layout)
        return systemOK.contains { Self.chord(for: $0, in: layout) == chord }
    }

    /// 设上（KC-24、KC-61）：新键归本动作、从原动作去掉，不自动互换。
    /// 原动作看得到的键被拿走：带小键盘那一份的，小键盘那一份留下变成看得到的键（KC-41），⇧⌘ 那一份跟着键走（KC-44）；
    /// 拿走的是小键盘那一份、⇧⌘ 那一份：原动作那个键不再带它（KC-42、KC-44）；同义键、派生键不用动原动作（明确的键优先）。
    /// 录到的键就是本动作的某个默认键时，用默认那一个（带它的附带按法）
    func assigning(_ stroke: KeyStroke, to action: ShortcutAction, slot: Slot, layout: KeyLayout,
                   systemConfirmed: Bool = false) -> Keymap {
        var next = self
        let chord = Self.chord(for: stroke, in: layout)
        if systemConfirmed, !isSystemOK(stroke, layout: layout) { next.systemOK.append(stroke) }
        if let match = resolved(in: layout)[chord], match.action != action { next.strip(chord, match, layout: layout) }
        let stored = action.defaults.keys.first { Self.chord(for: $0, in: layout) == chord } ?? stroke
        var ks = next.keys(for: action)
        switch slot {
        case .replace(let i) where ks.indices.contains(i): ks[i] = stored
        default:
            if ks.count < 2 { ks.append(stored) } else { ks[ks.count - 1] = stored }   // 一行最多两个（KC-36）
        }
        next.setKeys(ks, for: action)
        return next
    }

    /// 从原动作上拿走一个物理按键（见 `assigning`）
    private mutating func strip(_ chord: KeyChord, _ match: Match, layout: KeyLayout) {
        var ks = keys(for: match.action)
        switch match.via {
        case .key(let i):
            let k = ks[i]
            if let twin = k.keypadTwinCode { ks[i] = .code(twin, k.mods) } else { ks.remove(at: i) }
        case .keypadTwin:
            guard let i = ks.firstIndex(where: { k in k.keypadTwinCode.map { KeyChord(.code($0), k.mods) } == chord }) else { return }
            ks[i].keypadTwin = false
        case .shiftCommandTwin:
            guard let i = ks.firstIndex(where: { $0.hasShiftCommandTwin && KeyChord(.code($0.code), [.command, .shift]) == chord }) else { return }
            ks[i].shiftCommandTwin = false
        case .legacy, .derived:
            return
        }
        setKeys(ks, for: match.action)
    }

    /// 写一个动作的键：和默认完全一样（不看顺序）就去掉这一行（KC-127）
    mutating func setKeys(_ ks: [KeyStroke], for a: ShortcutAction) {
        overrides[a] = Self.sameKeys(ks, a.defaults.keys) ? nil : ks
    }

    /// 删掉这个键（KC-31）：连同它附带的按法一起去掉，后面的往前挪
    func removingKey(at index: Int, from a: ShortcutAction) -> Keymap {
        var ks = keys(for: a)
        guard ks.indices.contains(index) else { return self }
        ks.remove(at: index)
        var next = self
        next.setKeys(ks, for: a)
        return next
    }

    /// 单行恢复要拿回来的物理按键：每个默认键，和它附带的小键盘那一份、⇧⌘ 那一份（RV-06、KC-44），按默认键的顺序
    func restoreStrokes(for a: ShortcutAction) -> [KeyStroke] {
        a.defaults.keys.flatMap { k -> [KeyStroke] in
            var out = [k]
            if let twin = k.keypadTwinCode { out.append(.code(twin, k.mods)) }
            if k.hasShiftCommandTwin { out.append(.code(k.code, [.command, .shift])) }
            return out
        }
    }

    /// 单行恢复前要逐个问的冲突（KC-120）：默认的键（含附带的那一份，RV-06）里正被别的动作用着的，按默认键的顺序
    func restoreConflicts(for a: ShortcutAction, layout: KeyLayout) -> [(stroke: KeyStroke, info: ConflictInfo)] {
        restoreStrokes(for: a).compactMap { k in conflict(k, for: a, layout: layout).map { (k, $0) } }
    }

    /// 单行恢复（KC-119 至 KC-121）：这一行回到默认键（包括附带的按法）；被别的动作用着的默认键从那个动作上拿回来
    /// （`restoreConflicts` 逐个确认过之后才调）。不查系统清单（KC-124）
    func restoring(_ a: ShortcutAction, layout: KeyLayout) -> Keymap {
        var next = self
        for k in restoreStrokes(for: a) {
            let chord = Self.chord(for: k, in: layout)
            if let match = next.resolved(in: layout)[chord], match.action != a { next.strip(chord, match, layout: layout) }
        }
        next.overrides[a] = nil
        return next
    }

    /// 全部恢复（KC-123）：存下的改动、“仍然使用”过的系统键全部清掉
    var restoredAll: Keymap { Keymap() }

    /// 这一行改过没有（KC-08）：看得到的键当作集合和默认比，附带的按法也算——小键盘那一份、⇧⌘ 那一份被别的动作拿走了也算改过
    /// （RV-06，这样才有小箭头、能单行恢复把那一份带回来）。只改了顺序不算
    func isChanged(_ a: ShortcutAction) -> Bool {
        a.isBuilt && !Self.sameKeys(keys(for: a), a.defaults.keys)
    }

    /// “改过 N 个键”（KC-14）：每个改过的动作取“新加的键数”和“去掉的默认键数”里大的那个，再加起来；
    /// 看得到的键没变、只少了附带的那一份的动作算 1 个（RV-07：改过的行至少算 1，不会出现“改过的 0 个键”）
    var changedCount: Int {
        ShortcutAction.allCases.filter(isChanged).reduce(0) { sum, a in
            let now = keys(for: a), d = a.defaults.keys
            return sum + max(1, now.filter { !d.contains($0) }.count, d.filter { !now.contains($0) }.count)
        }
    }

    /// “全部恢复默认…”能不能点（KC-15、RV-07）：有改过的键。只剩“仍然使用”过的系统键、没有改过的键时是灰的
    var hasChanges: Bool { changedCount > 0 }
}

// MARK: - 存储（技术方案第一部分 4.2、4.3）

extension Keymap {
    static let storageVersion = 1

    /// `{"version":1,"actions":{"rate.5":[{"char":"p","code":35}]},"systemOK":[…]}`；`.sortedKeys`，同样的内容存出来字节一样
    func encoded() -> Data {
        let encoder = JSONEncoder()
        func json<T: Encodable>(_ value: T) -> Any? {
            (try? encoder.encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0, options: [.fragmentsAllowed]) }
        }
        var actions: [String: Any] = [:]
        for (raw, data) in unknown {
            if let row = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) { actions[raw] = row }
        }
        for (a, ks) in overrides { actions[a.rawValue] = json(ks) }
        var root: [String: Any] = ["version": Self.storageVersion, "actions": actions]
        if !systemOK.isEmpty { root["systemOK"] = json(systemOK) }
        return (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])) ?? Data()
    }

    /// 读存下的数据（4.3）：读不出来全部默认（KC-132）；认不出的行原样留着不生效；两个动作存了同一个键，这几行用默认（KC-193）；
    /// 以后的新默认键撞了用户的键让给用户（KC-131，在 `keys(for:)` 里算）。
    /// 一行里录键时不能设的键（固定键、系统标准键、一定被系统拿走的键，按 `layout` 认）和同一个键的第二份读出来时去掉（v0.8 RV-05）
    static func decoded(from data: Data?, layout: KeyLayout) -> Keymap {
        guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let actions = root["actions"] as? [String: Any] else { return Keymap() }
        let decoder = JSONDecoder()
        var keymap = Keymap()
        var rows: [ShortcutAction: Data] = [:]
        for (raw, value) in actions {
            guard let row = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) else { continue }
            if let a = ShortcutAction(rawValue: raw), a.isBuilt, let ks = try? decoder.decode([KeyStroke].self, from: row), ks.count <= 2 {
                // ⌘↓ 在 v0.8 成了固定键（KA-81）：以前录给这个动作的，去掉这一键，其他键不变，不提示；只有这一个键的就成了“未设置”。
                // 手改出来的 ⌘Q、⌘W、⌘, 这类和重复的键同样去掉（RV-05）
                keymap.overrides[a] = usable(ks, layout: layout)
                rows[a] = row
            } else {
                keymap.unknown[raw] = row
            }
        }
        // KC-193：两行有同一个看得到的键，这几行都当作认不出
        var owners: [KeyStroke: Set<ShortcutAction>] = [:]
        for (a, ks) in keymap.overrides {
            for k in ks { owners[k, default: []].insert(a) }
        }
        for a in owners.values.filter({ $0.count > 1 }).reduce(Set(), { $0.union($1) }) {
            keymap.overrides[a] = nil
            keymap.unknown[a.rawValue] = rows[a]
        }
        // 和默认完全一样的行不算改动
        for (a, ks) in keymap.overrides where sameKeys(ks, a.defaults.keys) { keymap.overrides[a] = nil }
        if let list = root["systemOK"] as? [Any] {
            keymap.systemOK = list.compactMap { item in
                (try? JSONSerialization.data(withJSONObject: item)).flatMap { try? decoder.decode(KeyStroke.self, from: $0) }
            }
        }
        return keymap
    }

    /// 存下的一行里能用的键：去掉录键时不能设的（⌘↓ KA-81，固定键、系统标准键、清单乙，RV-05）和同一个键的第二份（落在同一个物理按键上，RV-05）。
    /// 清单甲的键（可能被系统先用掉）照留，点过“仍然使用”才录得进来
    private static func usable(_ ks: [KeyStroke], layout: KeyLayout) -> [KeyStroke] {
        var out: [KeyStroke] = []
        var chords: Set<KeyChord> = []
        for k in ks where !(SystemShortcuts.check(k, in: layout)?.kind.isRejected ?? false) {
            // 同一个键：落在同一个物理按键上（字符相同、或按位置存的和按字符存的是同一个键）
            guard chords.insert(chord(for: k, in: layout)).inserted else { continue }
            out.append(k)
        }
        return out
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
