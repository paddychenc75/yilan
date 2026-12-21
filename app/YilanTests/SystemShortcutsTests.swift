import Foundation
import Testing
@testable import Yilan

// v0.8 K3 系统键清单（技术方案第一部分 3.8、第 7 节 SystemShortcutsTests；spec KC-67 至 KC-92、KC-208 至 KC-215、KA-61 至 KA-79）。
// 名字和路径照 macOS 26、27 系统设置的写法（实验 X3）。说明文字中文照规格逐字（字符串的键就是中文），英文照字符串目录拼出来再和规格逐字比

private typealias M = KeyChord.Mods

@MainActor
private func abc() throws -> KeyLayout { try #require(KeyLayout.load(id: "com.apple.keylayout.ABC")) }

/// 目录里一句英文模板按位置填参数（%1$@ %2$@ …，或只有一个 %@）
private func english(_ key: String, _ args: [String]) throws -> String {
    let entry = try #require(try Catalog.strings()[key], "目录里没有：\(key)")
    let template = try #require(Catalog.value(entry, "en"), "没有英文：\(key)")
    return String(format: template, arguments: args.map { $0 as NSString })
}

@Suite("系统键清单（v0.8 K3）")
@MainActor
struct SystemShortcutsTests {
    @Test("清单甲：KC-75 至 KC-89、KC-208 至 KC-215 每一条都认出来，是黄色提示（能“仍然使用”）")
    func listA() throws {
        let layout = try abc()
        var rows: [(KeyStroke, String)] = []
        for n in 0...9 { rows.append((.digit(n, [.control]), "KC-75")) }
        rows += [
            (.code(KeyCode.space, [.control]), "KC-76"), (.code(KeyCode.space, [.control, .option]), "KC-77"),
            (.code(KeyCode.space, [.command]), "KC-78"), (.code(KeyCode.space, [.option, .command]), "KC-79"),
            (.code(KeyCode.up, [.control]), "KC-80"), (.code(KeyCode.down, [.control]), "KC-81"),
            (.code(KeyCode.left, [.control]), "KC-82"), (.code(KeyCode.right, [.control]), "KC-82"),
            (.char("`", 50, [.command]), "KC-83"), (.char("f", 3, [.control, .command]), "KC-84"),
            (.digit(3, [.shift, .command]), "KC-85"), (.digit(4, [.shift, .command]), "KC-85"), (.digit(5, [.shift, .command]), "KC-85"),
            (.digit(3, [.control, .shift, .command]), "KC-86"), (.digit(4, [.control, .shift, .command]), "KC-86"),
            (.char("d", 2, [.option, .command]), "KC-87"),
            (.code(KeyCode.escape, [.command]), "KC-208"), (.digit(6, [.shift, .command]), "KC-209"),
            (.code(KeyCode.space, [.shift, .command]), "KC-210"),
            (.digit(7, [.shift, .command]), "KC-211"), (.digit(7, [.control, .shift, .command]), "KC-211"),
            (.code(KeyCode.returnKey, [.control]), "KC-212"), (.code(KeyCode.space, [.control, .command]), "KC-213"),
            (.char("d", 2, [.control, .command]), "KC-214"), (.char("/", 44, [.shift, .command]), "KC-215"),
        ]
        // KC-88：F1–F12 带不带修饰键都算；KC-89：F14、F15
        for f in 0..<12 {
            rows.append((.code(KeyCode.functionKeys[f]), "KC-88"))
            rows.append((.code(KeyCode.functionKeys[f], [.command]), "KC-88"))
        }
        rows += [(.code(107), "KC-89"), (.code(113), "KC-89")]
        for (stroke, rule) in rows {
            let entry = SystemShortcuts.check(stroke, in: layout)
            #expect(entry?.rule == rule, "\(stroke.label(in: layout))")
            #expect(entry?.kind == .mayBeUsed, "\(stroke.label(in: layout))")
        }
    }

    @Test("清单乙 KC-90、KC-91：⌘Tab、⇧⌘Tab、⌥⌘Esc 不能设")
    func listB() throws {
        let layout = try abc()
        for (stroke, rule) in [(KeyStroke.code(KeyCode.tab, [.command]), "KC-90"), (.code(KeyCode.tab, [.shift, .command]), "KC-90"),
                               (.code(KeyCode.escape, [.option, .command]), "KC-91")] {
            let entry = SystemShortcuts.check(stroke, in: layout)
            #expect(entry?.rule == rule && entry?.kind == .takenBySystem)
            #expect(entry?.kind.isRejected == true)
        }
    }

    @Test("系统标准键 KA-61 至 KA-69、KA-76、KA-77 不能设")
    func standard() throws {
        let layout = try abc()
        let rows: [(KeyStroke, String)] = [
            (.char("q", 12, [.command]), "KA-61"), (.char("w", 13, [.command]), "KA-62"), (.char("h", 4, [.command]), "KA-63"),
            (.char("m", 46, [.command]), "KA-64"), (.char(",", 43, [.command]), "KA-65"), (.char("o", 31, [.command]), "KA-66"),
            (.char("z", 6, [.command]), "KA-67"), (.char("z", 6, [.shift, .command]), "KA-67"), (.char("c", 8, [.command]), "KA-68"),
            (.char("a", 0, [.command]), "KA-69"), (.char("a", 0, [.option, .command]), "KA-69"),
            (.char("r", 15, [.shift, .command]), "KA-76"), (.char("q", 12, [.shift, .command]), "KA-77"),
            (.char("q", 12, [.option, .shift, .command]), "KA-77"), (.char("q", 12, [.control, .command]), "KA-77"),
            (.char("h", 4, [.option, .command]), "KA-77"),
        ]
        for (stroke, rule) in rows {
            let entry = SystemShortcuts.check(stroke, in: layout)
            #expect(entry?.rule == rule && entry?.kind == .standard, "\(stroke.label(in: layout))")
        }
    }

    @Test("固定键 Esc、回车、⇥（带不带 ⇧）不能设；⌘↓ 是固定键（KA-81）；方向键、Home、End、PageUp、PageDown、空格能设（8.37 KO-09）；别的 ⌘ / ⌥ / ⌃ 加方向键、Home、End 不是固定键（KA-79）")
    func fixed() throws {
        let layout = try abc()
        let rows: [(UInt16, String)] = [
            (KeyCode.escape, "KA-70"), (KeyCode.returnKey, "KA-71"), (KeyCode.keypadEnter, "KA-71"), (KeyCode.tab, "KA-73"),
        ]
        for (code, rule) in rows {
            for mods in [M(), [.shift]] {
                let entry = SystemShortcuts.check(.code(code, mods), in: layout)
                #expect(entry?.rule == rule && entry?.kind == .fixed, "\(code) \(mods.rawValue)")
            }
        }
        // ⌘↓ 是固定键（KA-81）：只认 ⌘ 加 ↓
        let enter = SystemShortcuts.check(.code(KeyCode.down, [.command]), in: layout)
        #expect(enter?.rule == "KA-81" && enter?.kind == .fixed)
        #expect(enter?.message.contains("⌘↓") == true && enter?.message.contains(String(localized: "进入文件夹")) == true)
        for code in [KeyCode.space, KeyCode.left, KeyCode.right, KeyCode.up, KeyCode.down, KeyCode.home, KeyCode.end, KeyCode.pageUp, KeyCode.pageDown] {
            for mods in [M(), [.shift]] {
                #expect(SystemShortcuts.check(.code(code, mods), in: layout) == nil, "\(code) \(mods.rawValue)")
            }
        }
        for stroke in [KeyStroke.code(KeyCode.up, [.command]), .code(KeyCode.up, [.option, .command]), .code(KeyCode.down, [.option, .command]),
                       .code(KeyCode.down, [.shift, .command]), .code(KeyCode.down, [.control, .command]),
                       .code(KeyCode.left, [.command]), .code(KeyCode.home, [.command]), .code(KeyCode.end, [.option]),
                       .code(KeyCode.pageDown, [.control])] {
            #expect(SystemShortcuts.check(stroke, in: layout) == nil, "\(stroke.label(in: layout))")
        }
    }

    @Test("能直接设的：F13、F16–F19（KC-73）、单键、⌘4、⌃⌥1、小键盘的 ⌃1、⌘[、⌘]、⌃⌘S、⇧⌘N、⌃⌘N、⌘R、⌫、⌦、F13 带修饰键")
    func allowed() throws {
        let layout = try abc()
        let strokes: [KeyStroke] = [
            .code(105), .code(106), .code(64), .code(79), .code(80), .code(105, [.command]),
            .char("p", 35), .char("t", 17, [.shift]), .digit(4, [.command]), .digit(1, [.control, .option]), .code(83, [.control]),
            .char("[", 33, [.command]), .char("]", 30, [.command]), .char("s", 1, [.control, .command]), .char("n", 45, [.shift, .command]),
            .char("n", 45, [.control, .command]), .char("r", 15, [.command]), .code(KeyCode.delete), .code(KeyCode.delete, [.command]),
            .code(KeyCode.forwardDelete), .digit(1), .code(KeyCode.space, [.option]),
        ]
        for s in strokes { #expect(SystemShortcuts.check(s, in: layout) == nil, "\(s.label(in: layout))") }
    }

    @Test("说明文字：红字三种、黄字（有路径、没路径、⌘`、F 键）中文和规格逐字一样，英文目录和规格逐字一样（KC-T11 至 KC-T14、KC-75 至 KC-89）")
    func messages() throws {
        let layout = try abc()
        func msg(_ s: KeyStroke) throws -> String { try #require(SystemShortcuts.check(s, in: layout)).message }
        let rows: [(KeyStroke, zh: String, enKey: String, enArgs: [String], en: String)] = [
            (.digit(2, [.control]),
             "⌃2 可能被系统先用掉（“切换到桌面2”）。要在一览里用，先到“系统设置 › 键盘 › 键盘快捷键… › 调度中心”里关掉那一项。",
             "%@ 可能被系统先用掉（“%@”）。要在一览里用，先到“系统设置 › 键盘 › 键盘快捷键… › %@”里关掉那一项。",
             ["⌃2", "Switch to Desktop 2", "Mission Control"],
             "⌃2 may be used by macOS first (“Switch to Desktop 2”). To use it in Yilan, turn that off in System Settings › Keyboard › Keyboard Shortcuts… › Mission Control."),
            (.char("q", 12, [.command]), "⌘Q 是系统用的（退出一览），不能设成快捷键。",
             "%@ 是系统用的（%@），不能设成快捷键。", ["⌘Q", "Quit Yilan"], "⌘Q is a system shortcut (Quit Yilan) and can’t be used."),
            (.code(KeyCode.tab), "⇥ 是固定的键（进出边栏），不能设成快捷键。",
             "%@ 是固定的键（%@），不能设成快捷键。", ["⇥", "Move In and Out of the Sidebar"],
             "⇥ is a fixed key (Move In and Out of the Sidebar) and can’t be used."),
            (.char("`", 50, [.command]), "⌘` 是系统用来在同一个 App 的窗口之间切换的，设成快捷键后在一览里就不能这样切换了。",
             "%@ 是系统用来在同一个 App 的窗口之间切换的，设成快捷键后在一览里就不能这样切换了。", ["⌘`"],
             "⌘` is what macOS uses to switch between an app’s windows. If you set it as a shortcut, it won’t switch between Yilan’s windows anymore."),
            (.char("f", 3, [.control, .command]), "⌃⌘F 可能被系统先用掉（“进入全屏幕”）。",
             "%@ 可能被系统先用掉（“%@”）。", ["⌃⌘F", "Enter Full Screen"], "⌃⌘F may be used by macOS first (“Enter Full Screen”)."),
            (.code(96), "F5 在多数 Mac 上默认是调亮度、音量这类媒体键，不按住 fn 时可能用不了。",
             "%@ 在多数 Mac 上默认是调亮度、音量这类媒体键，不按住 fn 时可能用不了。", ["F5"],
             "F5 is a media key (brightness, volume and so on) on most Macs and may not work unless you hold fn."),
            (.code(107), "F14 在不少 Mac 上是调屏幕亮度，可能被系统先用掉。",
             "%@ 在不少 Mac 上是调屏幕亮度，可能被系统先用掉。", ["F14"], "F14 adjusts screen brightness on many Macs and may be used by macOS first."),
            (.digit(4, [.shift, .command]),
             "⇧⌘4 可能被系统先用掉（“将所选区域的图片保存为文件”）。要在一览里用，先到“系统设置 › 键盘 › 键盘快捷键… › 截屏”里关掉那一项。",
             "%@ 可能被系统先用掉（“%@”）。要在一览里用，先到“系统设置 › 键盘 › 键盘快捷键… › %@”里关掉那一项。",
             ["⇧⌘4", "Save picture of selected area as a file", "Screenshots"],
             "⇧⌘4 may be used by macOS first (“Save picture of selected area as a file”). To use it in Yilan, turn that off in System Settings › Keyboard › Keyboard Shortcuts… › Screenshots."),
            (.char("d", 2, [.option, .command]),
             "⌥⌘D 可能被系统先用掉（“打开/关闭隐藏程序坞”）。要在一览里用，先到“系统设置 › 键盘 › 键盘快捷键… › 程序坞”里关掉那一项。",
             "%@ 可能被系统先用掉（“%@”）。要在一览里用，先到“系统设置 › 键盘 › 键盘快捷键… › %@”里关掉那一项。",
             ["⌥⌘D", "Turn Dock hiding on/off", "Dock"],
             "⌥⌘D may be used by macOS first (“Turn Dock hiding on/off”). To use it in Yilan, turn that off in System Settings › Keyboard › Keyboard Shortcuts… › Dock."),
            (.char("/", 44, [.shift, .command]),
             "⇧⌘/ 可能被系统先用掉（“显示帮助菜单”）。要在一览里用，先到“系统设置 › 键盘 › 键盘快捷键… › App快捷键”里关掉那一项。",
             "%@ 可能被系统先用掉（“%@”）。要在一览里用，先到“系统设置 › 键盘 › 键盘快捷键… › %@”里关掉那一项。",
             ["⇧⌘/", "Show Help menu", "App Shortcuts"],
             "⇧⌘/ may be used by macOS first (“Show Help menu”). To use it in Yilan, turn that off in System Settings › Keyboard › Keyboard Shortcuts… › App Shortcuts."),
        ]
        for row in rows {
            let m = try msg(row.0)
            let en = try english(row.enKey, row.enArgs)
            #expect(en == row.en)
            #expect(m == row.zh || m == row.en, "\(m)")
        }
        // ⌃0 是“切换到桌面10”
        #expect(try msg(.digit(0, [.control])).contains("10"))
        // 清单乙（KC-T13 的句式）
        #expect(try english("%@ 会被系统先拿走（%@），一览收不到，不能设成快捷键。", ["⌘Tab", "switching apps"])
            == "⌘Tab is taken by macOS first (switching apps), so Yilan never receives it and it can’t be used.")
        let taken = try msg(.code(KeyCode.escape, [.option, .command]))
        #expect(taken == "⌥⌘Esc 会被系统先拿走（强制退出），一览收不到，不能设成快捷键。"
            || taken == "⌥⌘Esc is taken by macOS first (Force Quit), so Yilan never receives it and it can’t be used.")
    }

    @Test("清单甲各条的名字：中文、英文照规格（X3）")
    func names() throws {
        let strings = try Catalog.strings()
        let pairs: [(String, String)] = [
            ("选择上一个输入法", "Select the previous input source"), ("选择“输入法”菜单中的下一个输入法", "Select next source in Input menu"),
            ("显示“聚焦”搜索", "Show Spotlight search"), ("显示“访达”搜索窗口", "Show Finder search window"),
            ("调度中心", "Mission Control"), ("应用程序窗口", "Application windows"), ("向左移动一个空间", "Move left a Space"),
            ("向右移动一个空间", "Move right a Space"), ("将屏幕图片保存为文件", "Save picture of screen as a file"),
            ("截屏和录制选项", "Screenshot and recording options"), ("将屏幕图片拷贝到剪贴板", "Copy picture of screen to the clipboard"),
            ("将所选区域的图片拷贝到剪贴板", "Copy picture of selected area to the clipboard"), ("游戏叠层", "Game Overlay"),
            ("问问Siri有关所选区域的信息", "Ask Siri about selected area"), ("问问Siri有关活跃窗口的信息", "Ask Siri about active window"),
            ("将触控栏的图片保存为文件", "Save picture of the Touch Bar as a file"), ("将触控栏的图片拷贝到剪贴板", "Copy picture of the Touch Bar to the clipboard"),
            ("显示关联菜单", "Show contextual menu"), ("表情与符号", "Emoji & Symbols"), ("查询", "Look Up"),
            ("输入法", "Input Sources"), ("聚焦", "Spotlight"), ("键盘", "Keyboard"), ("切换到桌面%lld", "Switch to Desktop %lld"),
        ]
        for (zh, en) in pairs {
            #expect(Catalog.value(try #require(strings[zh], "\(zh)"), "en") == en, "\(zh)")
        }
    }

    @Test("比较按物理按键：法文键盘上 ⌘Q 是打出 q 的键（美式 A 的位置），美式 Q 的位置是 ⌘A（全选）；⌃ 加数字按位置")
    func frenchLayout() throws {
        let french = try #require(KeyLayout.load(id: "com.apple.keylayout.French"))
        let q = try #require(french.locate("q"))
        #expect(q.code == 0)
        #expect(SystemShortcuts.check(.char("q", 0, [.command]), in: french)?.rule == "KA-61")
        #expect(SystemShortcuts.check(.code(12, [.command]), in: french)?.rule == "KA-69")   // 录到的是按位置的那种写法也一样比
        #expect(SystemShortcuts.check(.digit(2, [.control]), in: french)?.rule == "KC-75")
    }
}
