import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 第一部分 K1：键盘布局（技术方案第一部分 3.2、第 7 节 KeyLayoutTests；实验 X4；spec KC-94 至 KC-101、KC-178、KC-202）。
// 按输入源 ID 载入 ABC、法文、德文、俄文布局（不启用、不切换系统输入法），看字符键落在哪、⇧ / ⌥ 才打得出的符号、
// 俄文退回录键时的位置、键帽文字、`digitRowNeedsShift`、法文的死键。

private typealias M = KeyChord.Mods

@MainActor
private func load(_ name: String) throws -> KeyLayout {
    try #require(KeyLayout.load(id: "com.apple.keylayout.\(name)"), "载入不了布局 \(name)")
}

@Suite("键盘布局（v0.8 K1，X4）")
struct KeyLayoutTests {
    @Test("按 ID 载入不切换系统输入法：载入前后当前输入法不变")
    @MainActor
    func loadDoesNotSwitch() throws {
        let before = KeyLayout.current().id
        for name in ["ABC", "US", "French", "French-PC", "German", "Russian"] { _ = try load(name) }
        #expect(KeyLayout.load(id: "com.apple.keylayout.NoSuchLayout") == nil)
        #expect(KeyLayout.current().id == before)
    }

    @Test("当前布局一定是 ASCII 布局（X4：拼音下拿到 ABC，标点不是全角）")
    @MainActor
    func currentIsASCII() {
        let layout = KeyLayout.current()
        #expect(!layout.id.isEmpty)
        #expect(layout.locate("a") != nil && layout.locate("z") != nil)
        // 拼音布局的 [ 键打出“【”、注音布局的 A 键打出“ㄇ”；ASCII 布局不会
        for code: UInt16 in [0, 33, 43, 47] {
            let typed = layout.char(code)
            let ascii = typed.unicodeScalars.allSatisfy { $0.isASCII }
            #expect(ascii, "键码 \(code) 打出 \(typed)")
        }
    }

    @Test("ABC：字符落点，⇧ 才打得出的符号把 ⇧ 算进去（KC-96）；数字行不用 ⇧")
    @MainActor
    func abc() throws {
        let l = try load("ABC")
        #expect(l.locate("a")! == (0, []))
        #expect(l.locate("A")! == (0, []))          // 大小写一样（KC-95）
        #expect(l.locate("/")! == (44, []))
        #expect(l.locate("?")! == (44, [.shift]))
        #expect(l.locate("+")! == (24, [.shift]))    // 不会落到小键盘的 +
        #expect(l.locate("-")! == (27, []))
        #expect(l.locate("[")! == (33, []))
        #expect(l.locate("å")! == (0, [.option]))
        #expect(l.locate("1")! == (18, []))          // 数字键本身按位置认；字符落点里数字行也算（德文的 [ 是 ⌥5）
        #expect(l.locate("!")! == (18, [.shift]))
        #expect(l.locate("") == nil && l.locate("ф") == nil)
        #expect(l.baseChar(18) == "1" && !l.digitRowNeedsShift)
        #expect(l.char(83) == "1" && l.char(69) == "+")   // 小键盘
        #expect(l.char(KeyCode.left).isEmpty && l.char(105).isEmpty)   // 方向键、F13 打不出字
    }

    @Test("法文 AZERTY：A、Q 互换（KC-95）；数字行要按 ⇧（KC-178）；键帽写数字（KC-99、KC-101）；死键当作打不出字")
    @MainActor
    func french() throws {
        let l = try load("French")
        #expect(l.locate("a")! == (12, []))          // 美式 Q 的位置
        #expect(l.locate("q")! == (0, []))
        #expect(l.baseChar(18) == "&")
        #expect(l.digitRowNeedsShift)
        #expect(l.char(18, .shift) == "1")
        // [ 那个位置是 ^ 死键：UCKeyTranslate 返回空字符串，当作打不出字
        #expect(l.char(33).isEmpty)
        if let hit = l.locate("[") {
            // 法文要按 ⌥ / ⇧ 才打得出 [：落下的修饰键里一定有它们，且那个键那一层打出的就是 [
            #expect(!hit.mods.isEmpty)
            let shift: KeyLayout.Shift = switch (hit.mods.contains(.shift), hit.mods.contains(.option)) {
            case (true, true): .optionShift
            case (true, false): .shift
            case (false, true): .option
            case (false, false): .none
            }
            #expect(l.char(hit.code, shift) == "[")
        }
        // 键帽：数字行写数字；录的 A 写 A；评星的键按位置落在主键盘 1
        #expect(KeyStroke.digit(1).label(in: l) == "1")
        #expect(KeyStroke.digit(1, .command).label(in: l) == "⌘1")
        #expect(KeyStroke.char("a", 0).label(in: l) == "A")
        #expect(Keymap.chord(for: .char("a", 0), in: l) == KeyChord(.code(12), []))
        #expect(Keymap.chord(for: .digit(1), in: l) == KeyChord(.code(18), []))
        let table = Keymap.standard.resolved(in: l)
        #expect(table[KeyChord(.code(18), [])]?.action == .rate1)
        #expect(table[KeyChord(.code(12), [])] == nil)          // A 没有默认动作
        #expect(table[KeyChord(.code(3), [])]?.action == .fullScreen)
    }

    @Test("德文 QWERTZ：Y、Z 互换；[ ] 要按 ⌥5 / ⌥6，⌘[ 落在 ⌥⌘5（KC-98），键帽仍写 ⌘[")
    @MainActor
    func german() throws {
        let l = try load("German")
        #expect(l.locate("z")! == (16, []))
        #expect(l.locate("y")! == (6, []))
        #expect(l.locate("[")! == (23, [.option]))
        #expect(l.locate("]")! == (22, [.option]))
        #expect(l.locate("?")! == (27, [.shift]))
        #expect(!l.digitRowNeedsShift)
        let back = ShortcutAction.folderBack.defaults.keys[0]
        #expect(Keymap.chord(for: back, in: l) == KeyChord(.code(23), [.option, .command]))
        #expect(back.label(in: l) == "⌘[")
        #expect(Keymap.chord(for: ShortcutAction.folderForward.defaults.keys[0], in: l) == KeyChord(.code(22), [.option, .command]))
        // 默认的 Z（适应窗口 ↔ 实际大小）落在键帽写着 Z 的键上
        #expect(Keymap.standard.resolved(in: l)[KeyChord(.code(16), [])]?.action == .zoomToggle)
        #expect(KeyStroke.char("z", 6).label(in: l) == "Z")
    }

    @Test("俄文：字母键打不出拉丁字母，退回录键时的位置（KC-202），键帽写那个位置在俄文布局上的字符")
    @MainActor
    func russian() throws {
        let l = try load("Russian")
        #expect(l.locate("p") == nil)
        let p = KeyStroke.char("p", 35)
        #expect(Keymap.chord(for: p, in: l) == KeyChord(.code(35), []))
        #expect(p.label(in: l) == l.baseChar(35).uppercased())
        #expect(!p.label(in: l).isEmpty && p.label(in: l) != "P")
        // 默认键照样能用：T 落在原来的位置，数字按位置
        let table = Keymap.standard.resolved(in: l)
        #expect(table[KeyChord(.code(17), [])]?.action == .viewStrip)
        #expect(table[KeyChord(.code(23), [])]?.action == .rate5)
        // 符号能在俄文布局上打出来的照样按字符认：/ 和 ? 在俄文布局上是别的键（X4：俄文 44 号键打出 /）
        if let hit = l.locate("?") { #expect(table[KeyChord(.code(hit.code), hit.mods)]?.action == .cheatSheet) }
    }

    @Test("换布局后键帽重写（KC-100）：同一个键在不同布局上写这个布局上落到的字符")
    @MainActor
    func relabel() throws {
        let abc = try load("ABC"), de = try load("German"), ru = try load("Russian")
        let y = KeyStroke.char("y", 16)
        #expect(y.label(in: abc) == "Y" && y.label(in: de) == "Y")
        #expect(Keymap.chord(for: y, in: abc) == KeyChord(.code(16), []))
        #expect(Keymap.chord(for: y, in: de) == KeyChord(.code(6), []))
        #expect(y.label(in: ru) != "Y")
        // 按位置认的键各布局一样
        for l in [abc, de, ru] {
            #expect(KeyStroke.code(105).label(in: l) == "F13")
            #expect(KeyStroke.code(KeyCode.up, .command).label(in: l) == "⌘↑")
        }
    }

    @Test("合成按键的键码经布局得到的字符和 0.7 测试里写的系统字符一致（X4 8.8 的前提）")
    @MainActor
    func synthesizedChars() throws {
        let abc = try load("ABC"), fr = try load("French"), de = try load("German")
        // 0.7 KeySymbolMatchTests 里各布局的系统字符（D0-2 在本机读出的）
        #expect(abc.char(43) == "," && abc.char(47) == "." && abc.char(44, .shift) == "?")
        #expect(de.char(27, .shift) == "?" && de.char(27) == "ß" && de.char(43, .shift) == ";")
        #expect(fr.char(43, .shift) == "." && fr.char(46) == "," && fr.char(46, .shift) == "?")
        #expect(fr.char(19) == "é" && fr.char(20) == "\"" && fr.char(29) == "à" && fr.char(25) == "ç")
        #expect(abc.char(3, .option) == "ƒ" && abc.char(0, .option) == "å")
    }

    @Test("RV-05：一个键打出两个字以上（少见的布局）当作打不出字：录成按位置的键，键帽、菜单都不崩")
    @MainActor
    func multiCharacterOutput() {
        var plain = Array(repeating: "", count: 128)
        plain[0] = "ab"          // 两个字
        plain[1] = "e\u{301}"    // 一个字（e 加组合重音）
        plain[2] = "s"
        let empty = Array(repeating: "", count: 128)
        let layout = KeyLayout(id: "test.multi", chars: [plain, empty, empty, empty])
        #expect(layout.char(0) == "" && layout.baseChar(0) == "")
        #expect(layout.char(1) == "e\u{301}" && layout.char(2) == "s")
        #expect(layout.locate("ab") == nil)
        // 录键：打不出字的键按位置录（ShortcutRecorder 用 baseChar 判断）
        let k = KeyStroke.code(0, [.command])
        #expect(k.menuShortcut == nil)          // 键码 0 不是按位置认的键，菜单不写
        #expect(k.label(in: layout) == "⌘?")
    }
}
