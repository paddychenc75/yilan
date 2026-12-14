import Foundation
import Observation

/// 当前的按键数据（v0.8 技术方案第一部分 2、第零部分 1.1）：`keymap`、按当前键盘布局算好的查找表 `resolved`、
/// 换布局或改键时加一的 `revision`。菜单、悬停提示、速查表、设置表都读它，`@Observable` 让它们跟着变（KC-135）。
///
/// K1 只有默认数据：不读不写存储。K3 在这里加读写 `UserDefaults` 键 `shortcutOverrides`（只写这一处）、
/// 监听键盘布局切换后重算（KC-100）
@MainActor
@Observable
final class KeymapStore {
    static let shared = KeymapStore()

    private(set) var keymap: Keymap
    /// 当前键盘布局（不是 ASCII-capable 时是最近用的 ASCII 布局，见 `KeyLayout.current()`）
    private(set) var layout: KeyLayout
    /// 物理按键（`.code(键码)` + 修饰键）→ 动作
    private(set) var resolved: [KeyChord: Keymap.Match]
    /// 换布局、改键时加一
    private(set) var revision = 0

    init(keymap: Keymap = .standard, layout: KeyLayout? = nil) {
        let layout = layout ?? KeyLayout.current()
        self.keymap = keymap
        self.layout = layout
        resolved = keymap.resolved(in: layout)
    }

    /// 查一个物理按键
    func match(_ keyCode: UInt16, _ mods: KeyChord.Mods) -> Keymap.Match? {
        resolved[KeyChord(.code(keyCode), mods)]
    }
}
