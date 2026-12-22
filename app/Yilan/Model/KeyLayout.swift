import Carbon
import Foundation

// 当前键盘布局（v0.8 技术方案第一部分 3.2；实验 X4 的结论）：用 UCKeyTranslate 算每个键码不按修饰键 / 按 ⇧ / 按 ⌥ / 按 ⌥⇧
// 打出的字符，缓存成 128 × 4 的表。和输入法无关、和大写锁定无关（KC-27、KC-29、KC-95、KC-103）。
//
// X4 实测：拼音、注音等输入法下 `TISCopyCurrentKeyboardLayoutInputSource` 返回的是它们自己的布局（标点是全角的“【”，
// 注音布局连字母都不是拉丁字母），所以当前布局不是 ASCII-capable 时改用 `TISCopyCurrentASCIICapableKeyboardLayoutInputSource`
// （拼音下拿到 ABC）；俄文布局也不是 ASCII-capable，同样退到最近用的 ASCII 布局。
// 法文的 [ 等位置是死键，UCKeyTranslate（不进死键状态）返回空字符串，这里一律当作“这个键打不出字”。
// 测试用 `load(id:)` 按 ID 载入法文、德文、俄文布局，不切换系统输入法。

struct KeyLayout: Sendable, Equatable {
    /// 输入源 ID，例如 com.apple.keylayout.ABC
    let id: String
    /// chars[修饰键组合][键码]：组合按 `Shift` 的顺序（不按、⇧、⌥、⌥⇧）；打不出字（死键、功能键、一个键打出好几个字）是空字符串
    private let chars: [[String]]
    /// 死键（法文的 ^ 等）键帽上印的字，只用来显示（v0.8.1 BF6）；认键照旧按位置
    private let deadLabels: [UInt16: String]

    /// 修饰键组合（UCKeyTranslate 只关心 ⇧ 和 ⌥）
    enum Shift: Int, CaseIterable, Sendable {
        case none, shift, option, optionShift

        var mods: KeyChord.Mods {
            switch self {
            case .none: []
            case .shift: [.shift]
            case .option: [.option]
            case .optionShift: [.option, .shift]
            }
        }

        fileprivate var carbon: UInt32 {
            switch self {
            case .none: 0
            case .shift: UInt32(shiftKey)
            case .option: UInt32(optionKey)
            case .optionShift: UInt32(optionKey | shiftKey)
            }
        }
    }

    init(id: String, chars: [[String]], deadLabels: [UInt16: String] = [:]) {
        precondition(chars.count == Shift.allCases.count && chars.allSatisfy { $0.count == 128 })
        self.id = id
        self.deadLabels = deadLabels
        // 打出两个字以上的键（少见的布局一个键打出一串，v0.8 RV-05）当作打不出字：录不成字符键，也不会写到菜单上
        self.chars = chars.map { row in row.map { $0.count == 1 ? $0 : "" } }
    }

    /// 一个键码在某个修饰键组合下打出的字符；打不出返回空字符串
    func char(_ code: UInt16, _ shift: Shift = .none) -> String {
        code < 128 ? chars[shift.rawValue][Int(code)] : ""
    }

    /// 不按修饰键打出的字符，小写（运行时认字符键、键帽写字）
    func baseChar(_ code: UInt16) -> String { char(code).lowercased() }

    /// 键帽上写的字：不按修饰键打出的字符；死键写它印的字
    func keyCap(_ code: UInt16) -> String {
        let c = baseChar(code)
        return c.isEmpty ? deadLabels[code] ?? "" : c
    }

    /// 要按 ⇧ 才打得出数字的布局（法文 AZERTY 等）：主键盘 1 这个键不按修饰键打出的不是“1”（KC-178）
    var digitRowNeedsShift: Bool { char(18) != "1" }

    /// 一个字符落在当前布局的哪个键（技术方案 3.2）：
    /// ① 有键不按修饰键就打出它 → 就是它（法文键盘上“a”落在美式 Q 的位置，KC-95）；
    /// ② 没有，但按 ⇧ 或 ⌥（或两个）能打出 → 落在那个键，并返回为打出它要按的 ⇧ / ⌥（KC-96；德文 ⌥5 打出“[”，KC-98）；
    /// ③ 都打不出 → nil，由调用方退回录键时的位置（KC-202）。
    /// 小键盘、空格、方向键这些键不算（小键盘的 + 不会抢走 ⇧= 的“+”）；数字行算（德文的 [ 是 ⌥5）
    func locate(_ c: String) -> (code: UInt16, mods: KeyChord.Mods)? {
        let target = c.lowercased()
        guard !target.isEmpty else { return nil }
        for shift in Shift.allCases {
            for code in UInt16(0)..<128 where KeyCode.digitRow.contains(code) || !KeyCode.isPositional(code) {
                let typed = char(code, shift)
                // 不按修饰键时比小写（大写锁定、字母的大小写都算同一个键）；按 ⇧ / ⌥ 打出的照原样比
                if !typed.isEmpty, (shift == .none ? typed.lowercased() : typed) == target { return (code, shift.mods) }
            }
        }
        return nil
    }
}

// MARK: - 从系统读布局

extension KeyLayout {
    /// 当前键盘布局。不是 ASCII-capable（拼音、注音、俄文等）时改用最近用的 ASCII 布局（X4）；都拿不到时退回 ABC / US
    @MainActor
    static func current() -> KeyLayout {
        if let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
           isASCIICapable(source), let layout = make(source) {
            return layout
        }
        if let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(), let layout = make(source) {
            return layout
        }
        return load(id: "com.apple.keylayout.ABC") ?? load(id: "com.apple.keylayout.US") ?? .empty
    }

    /// 按输入源 ID 载入一个布局（不启用、不切换系统输入法；测试用法文、德文、俄文）。没有这个布局或它没有 uchr 数据返回 nil
    @MainActor
    static func load(id: String) -> KeyLayout? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
              let source = list.first else { return nil }
        return make(source)
    }

    /// 什么都打不出的布局：字符键全部退回录键时的位置
    static let empty = KeyLayout(id: "", chars: Array(repeating: Array(repeating: "", count: 128), count: Shift.allCases.count))

    private static func property<T>(_ source: TISInputSource, _ key: CFString) -> T? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue() as? T
    }

    private static func isASCIICapable(_ source: TISInputSource) -> Bool {
        (property(source, kTISPropertyInputSourceIsASCIICapable) as NSNumber?)?.boolValue ?? false
    }

    private static func make(_ source: TISInputSource) -> KeyLayout? {
        guard let data: CFData = property(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let id: String = property(source, kTISPropertyInputSourceID) ?? ""
        let keyboardType = UInt32(LMGetKbdType())
        // 最后一行：不按修饰键、把死键当成普通键时打出的字
        let table: [[String]] = (data as Data).withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return [] }
            return (Shift.allCases.map { ($0, OptionBits(0)) } + [(Shift.none, OptionBits(kUCKeyTranslateNoDeadKeysMask))]).map { shift, options in
                (UInt16(0)..<128).map { code in
                    var dead: UInt32 = 0
                    var length = 0
                    var buffer = [UniChar](repeating: 0, count: 8)
                    let status = UCKeyTranslate(base, code, UInt16(kUCKeyActionDown), (shift.carbon >> 8) & 0xFF, keyboardType,
                                                options, &dead, buffer.count, &length, &buffer)
                    guard status == noErr, length > 0 else { return "" }
                    let s = String(utf16CodeUnits: buffer, count: length)
                    // 控制字符、功能键的私有区字符（方向键、F 键等）不算打出了字
                    return s.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F || (0xF700...0xF8FF).contains($0.value) } ? "" : s
                }
            }
        }
        guard table.count == Shift.allCases.count + 1 else { return nil }
        let plain = table[table.count - 1]
        var deadLabels: [UInt16: String] = [:]
        for code in UInt16(0)..<128 where table[0][Int(code)].isEmpty && plain[Int(code)].count == 1 { deadLabels[code] = plain[Int(code)] }
        return KeyLayout(id: id, chars: Array(table.dropLast()), deadLabels: deadLabels)
    }
}
