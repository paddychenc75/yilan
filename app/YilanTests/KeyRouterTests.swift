import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 K2 KeyRouter（技术方案第一部分 3.4、第 7 节 KeyRouterTests）：`decide` 是纯函数，按情况表逐行对。
// 对应 spec KC-19、KC-25、KC-26、KC-104 至 KC-107、KC-118；实验 X1（⌘X ⌘C ⌘V ⌘A ⌘Z ⇧⌘Z 改发动作）。

private typealias Ctx = KeyRouter.Context

private func chord(_ c: String, _ mods: KeyChord.Mods = []) -> KeyChord { KeyChord(.char(c), mods) }
private func code(_ c: UInt16, _ mods: KeyChord.Mods = []) -> KeyChord { KeyChord(.code(c), mods) }

@Suite("KeyRouter 的判断（v0.8 K2）")
struct KeyRouterTests {
    @Test("1 录键：设置窗口里正在录键时一切键都给录键框，⌘Q ⌘W ⌘, Esc ⌫ 也是（KC-25、KC-26）")
    func recording() {
        let ctx = Ctx(recording: true, window: .settings)
        for c in [chord("q", .command), chord("w", .command), chord(",", .command), code(KeyCode.escape), code(KeyCode.delete), chord("t")] {
            #expect(KeyRouter.decide(c, context: ctx) == .recorder)
        }
        // 输入框有焦点、键在查找表里也一样先给录键框
        #expect(KeyRouter.decide(chord("t"), context: Ctx(recording: true, window: .settings, textFieldFocused: true, inKeymap: true)) == .recorder)
        // 录键时按键发生在主窗口（例如点了别处）：不给录键框
        #expect(KeyRouter.decide(chord("t"), context: Ctx(recording: true, window: .main(hasSheet: false), inKeymap: true)) == .main)
    }

    @Test("2 输入框：查找表里的单键、⌦、PageUp、F13、⌘← → ↑ ↓、⌘⌫ 直接交给输入框（KC-104 至 KC-107）")
    func textFieldSendEvent() {
        for window in [KeyRouter.WindowKind.main(hasSheet: false), .settings, .other] {
            let ctx = Ctx(window: window, textFieldFocused: true, inKeymap: true)
            for c in [chord("t"), chord("t", .shift), code(KeyCode.forwardDelete), code(KeyCode.pageUp), code(105),
                      code(123, .command), code(124, .command), code(125, .command), code(126, .command), code(KeyCode.delete, .command),
                      code(18), code(KeyCode.delete), code(KeyCode.delete, .option)] {
                #expect(KeyRouter.decide(c, context: ctx) == .textField(.sendEvent), "\(c)")
            }
        }
    }

    @Test("2 输入框：⌘X ⌘C ⌘V ⌘A ⌘Z ⇧⌘Z 改发剪切、拷贝、粘贴、全选、撤销、重做（实验 X1：sendEvent 后输入框什么都不做）")
    func textFieldActions() {
        let ctx = Ctx(window: .main(hasSheet: false), textFieldFocused: true, inKeymap: true)
        let rows: [(KeyChord, KeyRouter.TextAction)] = [
            (chord("x", .command), .cut), (chord("c", .command), .copy), (chord("v", .command), .paste),
            (chord("a", .command), .selectAll), (chord("z", .command), .undo), (chord("z", [.command, .shift]), .redo),
        ]
        for (c, action) in rows {
            #expect(KeyRouter.decide(c, context: ctx) == .textField(.action(action)))
        }
        #expect(KeyRouter.TextAction.cut.selector == #selector(NSText.cut(_:)))
        #expect(KeyRouter.TextAction.copy.selector == #selector(NSText.copy(_:)))
        #expect(KeyRouter.TextAction.paste.selector == #selector(NSText.paste(_:)))
        #expect(KeyRouter.TextAction.selectAll.selector == #selector(NSText.selectAll(_:)))
        #expect(KeyRouter.TextAction.undo.selector == NSSelectorFromString("undo:"))
        #expect(KeyRouter.TextAction.redo.selector == NSSelectorFromString("redo:"))
    }

    @Test("RV-04：输入框里 ⌘X ⌘C ⌘V ⌘A ⌘Z ⇧⌘Z 不在查找表里也改发给输入框（主窗口、设置窗口、其他窗口、主窗口带 sheet 都一样）")
    func textFieldActionsNotInKeymap() {
        let rows: [(KeyChord, KeyRouter.TextAction)] = [
            (chord("x", .command), .cut), (chord("c", .command), .copy), (chord("v", .command), .paste),
            (chord("a", .command), .selectAll), (chord("z", .command), .undo), (chord("z", [.command, .shift]), .redo),
        ]
        for window in [KeyRouter.WindowKind.main(hasSheet: false), .main(hasSheet: true), .settings, .other] {
            for inKeymap in [false, true] {
                let ctx = Ctx(window: window, textFieldFocused: true, inKeymap: inKeymap)
                for (c, action) in rows {
                    #expect(KeyRouter.decide(c, context: ctx) == .textField(.action(action)), "\(window) \(inKeymap) \(c)")
                }
            }
        }
        // 焦点不在输入框里：照旧（主窗口的 ⌘C 是拷贝文件、⌘Z 是撤销，交给分发）
        #expect(KeyRouter.decide(chord("c", .command), context: Ctx(window: .main(hasSheet: false))) == .main)
        #expect(KeyRouter.decide(chord("z", .command), context: Ctx(window: .main(hasSheet: false))) == .main)
        #expect(KeyRouter.decide(chord("v", .command), context: Ctx(window: .settings)) == .pass)
        // 录键时照旧先给录键框
        #expect(KeyRouter.decide(chord("v", .command), context: Ctx(recording: true, window: .settings, textFieldFocused: true)) == .recorder)
    }

    @Test("2 输入框：别的 ⌘ 键（⌘R、⇧⌘N、⌥⌘C）、不在查找表里的键（回车、Esc、⌘Q）不绕道，照常走窗口")
    func textFieldOtherKeys() {
        let inMain = Ctx(window: .main(hasSheet: false), textFieldFocused: true, inKeymap: true)
        for c in [chord("r", .command), chord("n", [.command, .shift]), chord("c", [.command, .option])] {
            #expect(KeyRouter.decide(c, context: inMain) == .main, "\(c)")
        }
        let notInKeymap = Ctx(window: .main(hasSheet: false), textFieldFocused: true, inKeymap: false)
        for c in [code(KeyCode.returnKey), code(KeyCode.escape), chord("q", .command)] {
            #expect(KeyRouter.decide(c, context: notInKeymap) == .main)
        }
        // 设置窗口：不在查找表的放行，查找表里的 ⌘ 键吞掉
        #expect(KeyRouter.decide(chord("q", .command), context: Ctx(window: .settings, textFieldFocused: true)) == .pass)
        #expect(KeyRouter.decide(chord("r", .command), context: Ctx(window: .settings, textFieldFocused: true, inKeymap: true)) == .swallow)
    }

    @Test("3 主窗口：没有 sheet 时交给分发；有 sheet 时放行（sheet 自己处理）")
    func mainWindow() {
        #expect(KeyRouter.decide(chord("t"), context: Ctx(window: .main(hasSheet: false), inKeymap: true)) == .main)
        #expect(KeyRouter.decide(chord("q", .command), context: Ctx(window: .main(hasSheet: false))) == .main)
        #expect(KeyRouter.decide(chord("t"), context: Ctx(window: .main(hasSheet: true), inKeymap: true)) == .pass)
    }

    @Test("4 设置窗口（不在录键）：查找表里的键吞掉、不动主窗口（KC-19）；⌘W ⌘Q ⌘, 放行")
    func settingsWindow() {
        #expect(KeyRouter.decide(chord("t"), context: Ctx(window: .settings, inKeymap: true)) == .swallow)
        #expect(KeyRouter.decide(code(KeyCode.delete), context: Ctx(window: .settings, inKeymap: true)) == .swallow)
        for c in [chord("w", .command), chord("q", .command), chord(",", .command), code(KeyCode.escape), code(KeyCode.tab)] {
            #expect(KeyRouter.decide(c, context: Ctx(window: .settings)) == .pass)
        }
    }

    @Test("4 设置窗口：方向键、Home、End、PageUp、PageDown、空格（带不带 ⇧）是“上一个”等的键，也交给窗口里的控件，不吞、不走菜单（8.37 KO-08）")
    func settingsNavigation() {
        let nav = [KeyCode.left, KeyCode.right, KeyCode.up, KeyCode.down, KeyCode.home, KeyCode.end, KeyCode.pageUp, KeyCode.pageDown, KeyCode.space]
        for k in nav {
            for mods in [KeyChord.Mods(), .shift] {
                #expect(KeyRouter.decide(code(k, mods), context: Ctx(window: .settings, inKeymap: true)) == .window, "\(k) \(mods.rawValue)")
                #expect(KeyRouter.decide(code(k, mods), context: Ctx(window: .settings, inKeymap: false)) == .pass)
            }
            #expect(!KeyRouter.isNavigation(KeyChord(.code(k), .command)))
        }
        // 主窗口里照常交给分发
        #expect(KeyRouter.decide(code(KeyCode.left), context: Ctx(window: .main(hasSheet: false), inKeymap: true)) == .main)
        // 录键时交给录键
        #expect(KeyRouter.decide(code(KeyCode.left), context: Ctx(recording: true, window: .settings, inKeymap: true)) == .recorder)
    }

    @Test("5 其他窗口、没有窗口：放行")
    func otherWindows() {
        #expect(KeyRouter.decide(chord("t"), context: Ctx(window: .other, inKeymap: true)) == .pass)
        #expect(KeyRouter.decide(chord("t"), context: Ctx(window: nil, inKeymap: true)) == .pass)
    }

    @Test("文字编辑用的 ⌘ 键按布局打出的字母认：只认这六个组合，⌥⌘A、⌘B 不算")
    func textActionTable() {
        #expect(KeyRouter.textAction(chord("a", [.command, .option])) == nil)
        #expect(KeyRouter.textAction(chord("b", .command)) == nil)
        #expect(KeyRouter.textAction(chord("x", [.command, .shift])) == nil)
        #expect(KeyRouter.textAction(code(0, .command)) == nil)
    }

    @Test("大图区不是文字输入对象：焦点在大图时不会被当成输入框（实验 X1 的核对）")
    @MainActor
    func stageIsNotText() {
        let view = ImageStageView(frame: .zero)
        #expect(!((view as NSResponder) is NSText))
        #expect(!((view as NSResponder) is NSTextInputClient))
    }

    @Test("源码：整个程序只有 KeyRouter 一处装 keyDown 的本地监听（技术方案 3.4）")
    func singleMonitor() throws {
        let hits = try T5.sources().filter { file in
            file.lines.contains { $0.contains("addLocalMonitorForEvents") && $0.contains("keyDown") }
        }
        #expect(hits.map { ($0.path as NSString).lastPathComponent } == ["KeyRouter.swift"])
    }
}
