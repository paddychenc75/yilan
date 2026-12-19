import Foundation

/// 录键时不能设、要提示的键（v0.8 技术方案第一部分 3.8；spec KC-67 至 KC-92、KC-208 至 KC-215、KA-61 至 KA-79）。
/// 一张固定的表，不读用户在系统设置里改过的键（KC-71）；只在录键时查，恢复默认不查（KC-72、KC-124）。
/// 比较用物理按键：字符键按当前布局落到的键（法文键盘上 ⌘Q 是打出 q 的那个键）。
/// 名字、路径照 macOS 26、27 系统设置的写法（实验 X3）
enum SystemShortcuts {
    enum Kind: Equatable, Sendable {
        /// 固定键（KA-70 至 KA-75）：不能设，红字
        case fixed
        /// 系统标准键（KA-61 至 KA-69、KA-76、KA-77）：不能设，红字
        case standard
        /// 清单乙（KC-90、KC-91）：一定被系统拦走，万一收到也不能设，红字
        case takenBySystem
        /// 清单甲（KC-75 至 KC-89、KC-208 至 KC-215）：可能被系统先用掉，黄色提示，可以“仍然使用”
        case mayBeUsed

        /// 不能设（红字）
        var isRejected: Bool { self != .mayBeUsed }
    }

    struct Entry: Equatable, Sendable {
        /// 规格编号（KC-75、KA-61……），测试和排查用
        let rule: String
        let kind: Kind
        /// 录键框下面那一行说明（已经填好键）
        let message: String
    }

    /// 这个键要不要拦、要不要提示；nil = 直接能设（F13、F16–F19 这类，KC-73）
    static func check(_ stroke: KeyStroke, in layout: KeyLayout) -> Entry? {
        let p = Keymap.chord(for: stroke, in: layout)
        guard case .code(let code) = p.key else { return nil }
        let m = p.mods
        let x = stroke.label(in: layout)
        if let purpose = fixedPurpose(code, m) {
            return Entry(rule: fixedRule(code, m), kind: .fixed,
                         message: String(localized: "\(x) 是固定的键（\(purpose)），不能设成快捷键。", comment: "录键：录到固定键（KC-T12），第一个是键，第二个是它的用途"))
        }
        for s in standard where Keymap.chord(for: .char(s.char, s.code, s.mods), in: layout) == p {
            let purpose = String(localized: s.purpose)
            return Entry(rule: s.rule, kind: .standard,
                         message: String(localized: "\(x) 是系统用的（\(purpose)），不能设成快捷键。", comment: "录键：录到系统标准键（KC-T11），第一个是键，第二个是它原来的作用"))
        }
        if let taken = takenBySystem(code, m) {
            return Entry(rule: taken.rule, kind: .takenBySystem,
                         message: String(localized: "\(x) 会被系统先拿走（\(taken.purpose)），一览收不到，不能设成快捷键。", comment: "录键：录到一定被系统拦走的键（KC-T13），第一个是键，第二个是系统拿它做什么"))
        }
        return mayBeUsed(code, m, label: x, layout: layout)
    }

    // MARK: - 固定键（KA-70 至 KA-75）：不带修饰键或只带 ⇧；另加 ⌘↓（KA-81）

    /// ⌘↓ 是固定键（v0.8 KA-81、GF-41）：图标视图里进入焦点所在的文件夹。只认 ⌘ 加 ↓，⌥⌘↓、⇧⌘↓ 照旧能设
    static func isEnterFolder(_ code: UInt16, _ m: KeyChord.Mods) -> Bool {
        code == KeyCode.down && m == [.command]
    }

    private static func fixedPurpose(_ code: UInt16, _ m: KeyChord.Mods) -> String? {
        if isEnterFolder(code, m) { return String(localized: "进入文件夹", comment: "v0.8 GF-T13：录键时 ⌘↓ 是固定的键，括号里写的用途") }
        guard m.subtracting(.shift).isEmpty else { return nil }   // 除了 ⌘↓，⌘ / ⌥ / ⌃ 加方向键、Home、End 不是固定键（KA-79）
        switch code {
        case KeyCode.escape: return String(localized: ShortcutDefaults.escapePurpose)
        case KeyCode.returnKey, KeyCode.keypadEnter: return String(localized: "看大图、确认", comment: "录键：回车是固定的键，括号里写的用途")
        case KeyCode.space: return String(localized: "播放 / 暂停")
        case KeyCode.tab: return String(localized: "进出边栏", comment: "录键：⇥ 是固定的键，括号里写的用途")
        case KeyCode.left, KeyCode.up, KeyCode.pageUp: return String(localized: "上一个")
        case KeyCode.right, KeyCode.down, KeyCode.pageDown: return String(localized: "下一个")
        case KeyCode.home: return String(localized: "第一个")
        case KeyCode.end: return String(localized: "最后一个")
        default: return nil
        }
    }

    private static func fixedRule(_ code: UInt16, _ m: KeyChord.Mods) -> String {
        if isEnterFolder(code, m) { return "KA-81" }
        return switch code {
        case KeyCode.escape: "KA-70"
        case KeyCode.returnKey, KeyCode.keypadEnter: "KA-71"
        case KeyCode.space: "KA-72"
        case KeyCode.tab: "KA-73"
        case KeyCode.left, KeyCode.right, KeyCode.up, KeyCode.down: "KA-74"
        default: "KA-75"
        }
    }

    // MARK: - 系统标准键（KA-61 至 KA-69、KA-76、KA-77）：按字符认，美式键位只在布局打不出时用

    private struct Standard: Sendable {
        let rule: String
        let char: String
        let code: UInt16
        let mods: KeyChord.Mods
        let purpose: LocalizedStringResource
    }

    private static let standard: [Standard] = [
        Standard(rule: "KA-61", char: "q", code: 12, mods: [.command], purpose: LocalizedStringResource("退出一览", comment: "录键：⌘Q 原来的作用")),
        Standard(rule: "KA-62", char: "w", code: 13, mods: [.command], purpose: LocalizedStringResource("关闭窗口", comment: "录键：⌘W 原来的作用")),
        Standard(rule: "KA-63", char: "h", code: 4, mods: [.command], purpose: LocalizedStringResource("隐藏一览", comment: "录键：⌘H 原来的作用")),
        Standard(rule: "KA-64", char: "m", code: 46, mods: [.command], purpose: LocalizedStringResource("最小化", comment: "录键：⌘M 原来的作用")),
        Standard(rule: "KA-65", char: ",", code: 43, mods: [.command], purpose: LocalizedStringResource("打开设置")),
        Standard(rule: "KA-66", char: "o", code: 31, mods: [.command], purpose: LocalizedStringResource("打开…")),
        Standard(rule: "KA-67", char: "z", code: 6, mods: [.command], purpose: LocalizedStringResource("撤销")),
        Standard(rule: "KA-67", char: "z", code: 6, mods: [.shift, .command], purpose: LocalizedStringResource("重做")),
        Standard(rule: "KA-68", char: "c", code: 8, mods: [.command], purpose: LocalizedStringResource("拷贝文件", comment: "录键：⌘C 原来的作用")),
        Standard(rule: "KA-69", char: "a", code: 0, mods: [.command], purpose: LocalizedStringResource("全选")),
        Standard(rule: "KA-69", char: "a", code: 0, mods: [.option, .command], purpose: LocalizedStringResource("取消全选")),
        Standard(rule: "KA-76", char: "r", code: 15, mods: [.shift, .command], purpose: LocalizedStringResource("在访达中显示")),
        Standard(rule: "KA-77", char: "q", code: 12, mods: [.shift, .command], purpose: LocalizedStringResource("退出登录", comment: "录键：⇧⌘Q 原来的作用（系统菜单）")),
        Standard(rule: "KA-77", char: "q", code: 12, mods: [.option, .shift, .command], purpose: LocalizedStringResource("立即退出登录", comment: "录键：⌥⇧⌘Q 原来的作用（系统菜单）")),
        Standard(rule: "KA-77", char: "q", code: 12, mods: [.control, .command], purpose: LocalizedStringResource("锁定屏幕", comment: "录键：⌃⌘Q 原来的作用（系统菜单）")),
        Standard(rule: "KA-77", char: "h", code: 4, mods: [.option, .command], purpose: LocalizedStringResource("隐藏其他 App", comment: "录键：⌥⌘H 原来的作用")),
    ]

    // MARK: - 清单乙（KC-90、KC-91）

    private static func takenBySystem(_ code: UInt16, _ m: KeyChord.Mods) -> (rule: String, purpose: String)? {
        if code == KeyCode.tab, m == [.command] || m == [.shift, .command] {
            return ("KC-90", String(localized: "切换 App", comment: "录键：⌘Tab 被系统拿去做什么"))
        }
        if code == KeyCode.escape, m == [.option, .command] {
            return ("KC-91", String(localized: "强制退出", comment: "录键：⌥⌘Esc 被系统拿去做什么"))
        }
        return nil
    }

    // MARK: - 清单甲（KC-75 至 KC-89、KC-208 至 KC-215）

    /// 系统设置 › 键盘 › 键盘快捷键… 里的分组
    private enum Group {
        case missionControl, inputSources, spotlight, screenshots, dock, keyboard, appShortcuts

        var name: String {
            switch self {
            case .missionControl: String(localized: "调度中心", comment: "系统设置 › 键盘 › 键盘快捷键…里的分组名")
            case .inputSources: String(localized: "输入法", comment: "系统设置 › 键盘 › 键盘快捷键…里的分组名")
            case .spotlight: String(localized: "聚焦", comment: "系统设置 › 键盘 › 键盘快捷键…里的分组名（Spotlight）")
            case .screenshots: String(localized: "截屏", comment: "系统设置 › 键盘 › 键盘快捷键…里的分组名")
            case .dock: String(localized: "程序坞", comment: "系统设置 › 键盘 › 键盘快捷键…里的分组名")
            case .keyboard: String(localized: "键盘", comment: "系统设置 › 键盘 › 键盘快捷键…里的分组名")
            case .appShortcuts: String(localized: "App快捷键", comment: "系统设置 › 键盘 › 键盘快捷键…里的分组名")
            }
        }
    }

    /// 标准的一句：“X 可能被系统先用掉（“名字”）。要在一览里用，先到“系统设置 › … › 分组”里关掉那一项。”（KC-T14）
    private static func warning(_ rule: String, _ x: String, _ name: String, _ group: Group?) -> Entry {
        let message: String
        if let group {
            let g = group.name
            message = String(localized: "\(x) 可能被系统先用掉（“\(name)”）。要在一览里用，先到“系统设置 › 键盘 › 键盘快捷键… › \(g)”里关掉那一项。",
                             comment: "录键：可能被系统先用掉的键（KC-T14），依次是键、系统里这一项的名字、系统设置里的分组")
        } else {
            // 系统设置里关不掉的（KC-84、KC-213、KC-214）只写一句
            message = String(localized: "\(x) 可能被系统先用掉（“\(name)”）。", comment: "录键：可能被系统先用掉、系统设置里关不掉的键，依次是键、系统里这一项的名字")
        }
        return Entry(rule: rule, kind: .mayBeUsed, message: message)
    }

    private static func mayBeUsed(_ code: UInt16, _ m: KeyChord.Mods, label x: String, layout: KeyLayout) -> Entry? {
        let space = code == KeyCode.space
        // KC-75：⌃1–⌃9、⌃0（主键盘；小键盘的不在内）
        if m == [.control], let n = KeyCode.digitRow.firstIndex(of: code) {
            let desktop = n == 0 ? 10 : n
            return warning("KC-75", x, String(localized: "切换到桌面\(desktop)", comment: "系统设置里的项目名，数字和“桌面”中间没有空格"), .missionControl)
        }
        if space, m == [.control] { return warning("KC-76", x, String(localized: "选择上一个输入法", comment: "系统设置里的项目名"), .inputSources) }
        if space, m == [.control, .option] {
            return warning("KC-77", x, String(localized: "选择“输入法”菜单中的下一个输入法", comment: "系统设置里的项目名"), .inputSources)
        }
        if space, m == [.command] { return warning("KC-78", x, String(localized: "显示“聚焦”搜索", comment: "系统设置里的项目名"), .spotlight) }
        if space, m == [.option, .command] { return warning("KC-79", x, String(localized: "显示“访达”搜索窗口", comment: "系统设置里的项目名"), .spotlight) }
        if m == [.control] {
            switch code {
            case KeyCode.up: return warning("KC-80", x, String(localized: "调度中心", comment: "系统设置里的项目名"), .missionControl)
            case KeyCode.down: return warning("KC-81", x, String(localized: "应用程序窗口", comment: "系统设置里的项目名"), .missionControl)
            case KeyCode.left: return warning("KC-82", x, String(localized: "向左移动一个空间", comment: "系统设置里的项目名"), .missionControl)
            case KeyCode.right: return warning("KC-82", x, String(localized: "向右移动一个空间", comment: "系统设置里的项目名"), .missionControl)
            case KeyCode.returnKey: return warning("KC-212", x, String(localized: "显示关联菜单", comment: "系统设置里的项目名"), .keyboard)
            default: break
            }
        }
        // KC-83：⌘`（一览收得到，提示文字不一样，X3）
        if m == [.command], matches(code, "`", 50, layout) {
            return Entry(rule: "KC-83", kind: .mayBeUsed,
                         message: String(localized: "\(x) 是系统用来在同一个 App 的窗口之间切换的，设成快捷键后在一览里就不能这样切换了。", comment: "录键：⌘`（KC-83）"))
        }
        if m == [.control, .command], matches(code, "f", 3, layout) {
            return warning("KC-84", x, String(localized: "进入全屏幕", comment: "系统菜单里的项目名（⌃⌘F）"), nil)
        }
        if m == [.shift, .command] {
            switch code {
            case 20: return warning("KC-85", x, String(localized: "将屏幕图片保存为文件", comment: "系统设置里的项目名"), .screenshots)
            case 21: return warning("KC-85", x, String(localized: "将所选区域的图片保存为文件", comment: "系统设置里的项目名"), .screenshots)
            case 23: return warning("KC-85", x, String(localized: "截屏和录制选项", comment: "系统设置里的项目名"), .screenshots)
            case 22: return warning("KC-209", x, String(localized: "问问Siri有关所选区域的信息", comment: "系统设置里的项目名"), .screenshots)
            case 26: return warning("KC-211", x, String(localized: "将触控栏的图片保存为文件", comment: "系统设置里的项目名"), .screenshots)
            default: break
            }
        }
        if m == [.control, .shift, .command] {
            switch code {
            case 20: return warning("KC-86", x, String(localized: "将屏幕图片拷贝到剪贴板", comment: "系统设置里的项目名"), .screenshots)
            case 21: return warning("KC-86", x, String(localized: "将所选区域的图片拷贝到剪贴板", comment: "系统设置里的项目名"), .screenshots)
            case 26: return warning("KC-211", x, String(localized: "将触控栏的图片拷贝到剪贴板", comment: "系统设置里的项目名"), .screenshots)
            default: break
            }
        }
        if m == [.option, .command], matches(code, "d", 2, layout) {
            return warning("KC-87", x, String(localized: "打开/关闭隐藏程序坞", comment: "系统设置里的项目名"), .dock)
        }
        // KC-88：F1–F12，带不带修饰键都算
        if let f = KeyCode.functionKeys.firstIndex(of: code), f < 12 {
            return Entry(rule: "KC-88", kind: .mayBeUsed,
                         message: String(localized: "\(x) 在多数 Mac 上默认是调亮度、音量这类媒体键，不按住 fn 时可能用不了。", comment: "录键：F1–F12（KC-88）"))
        }
        // KC-89：F14、F15（调屏幕亮度，带修饰键也一样被系统拿走）
        if code == 107 || code == 113 {
            return Entry(rule: "KC-89", kind: .mayBeUsed,
                         message: String(localized: "\(x) 在不少 Mac 上是调屏幕亮度，可能被系统先用掉。", comment: "录键：F14、F15（KC-89）"))
        }
        if code == KeyCode.escape, m == [.command] { return warning("KC-208", x, String(localized: "游戏叠层", comment: "系统设置里的项目名"), .missionControl) }
        if space, m == [.shift, .command] {
            return warning("KC-210", x, String(localized: "问问Siri有关活跃窗口的信息", comment: "系统设置里的项目名"), .screenshots)
        }
        if space, m == [.control, .command] { return warning("KC-213", x, String(localized: "表情与符号", comment: "系统里的项目名（⌃⌘空格）"), nil) }
        if m == [.control, .command], matches(code, "d", 2, layout) {
            return warning("KC-214", x, String(localized: "查询", comment: "系统里的项目名（⌃⌘D）"), nil)
        }
        if m == [.shift, .command], matches(code, "/", 44, layout) {
            return warning("KC-215", x, String(localized: "显示帮助菜单", comment: "系统设置里的项目名"), .appShortcuts)
        }
        return nil
    }

    /// 物理键 `code` 是不是这个布局上打出 `char` 的那个键（不按修饰键打得出时）；打不出时按美式键位 `usCode`
    private static func matches(_ code: UInt16, _ char: String, _ usCode: UInt16, _ layout: KeyLayout) -> Bool {
        if let hit = layout.locate(char) { return hit.mods.isEmpty && hit.code == code }
        return code == usCode
    }
}
