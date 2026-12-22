import AppKit

/// 快捷键速查（v0.7 KH1，技术方案第五部分 3.7）：盖在主窗口上的一层，内容就是 `ShortcutCatalog.sections`。
/// 开着时按键在分发的第 2 层被截住（`handleCheatSheetKey`），鼠标和滚轮被浮层自己接住；幻灯片暂停计时（`.cheatSheet`）
extension BrowserModel {
    /// 更新说明开着（盖在主窗口上的一层）
    var updateSheetOpen: Bool { UpdateChecker.shared.sheetRelease != nil }

    /// 能不能叫出来（KH-20）：确认框、提示框、更新说明开着，批量进行中，主窗口不在前时都不能。
    /// 「帮助 › 快捷键」的灰不灰、按 ? 有没有反应都看它
    var canToggleCheatSheet: Bool {
        UpdateChecker.shared.sheetRelease == nil && pendingDelete == nil
            && !batchModalOpen && !batchRunning && mainWindowIsKey
    }

    /// 模态层出现了（表开着时更新说明自己弹出来、外部触发了提示框等）：表要让开，不压在框上面
    var cheatSheetBlocked: Bool {
        UpdateChecker.shared.sheetRelease != nil || pendingDelete != nil
            || batchModalOpen || batchRunning || pairCheckRunning
    }

    /// ?、「帮助 › 快捷键」：开着就关，关着就开（KH-01、KH-12）
    func toggleCheatSheet() {
        if cheatSheetOpen { closeCheatSheet() } else { openCheatSheet() }
    }

    func openCheatSheet() {
        guard !cheatSheetOpen, canToggleCheatSheet else { return }
        cheatSheetOpen = true
        // 幻灯片停住计时，关掉后接着剩下的时间（KH-18、SL-47）；视频照常播（KH-17）
        setSlideshowHold(.cheatSheet, true)
    }

    func closeCheatSheet() {
        guard cheatSheetOpen else { return }
        cheatSheetOpen = false
        setSlideshowHold(.cheatSheet, false)
    }

    /// 菜单栏里选了一项（KH-40）：先关表再执行。「帮助 › 快捷键」自己就是开关，不在这里关，免得关了又开
    func menuItemWillSend(_ item: NSMenuItem) {
        guard cheatSheetOpen, item.menu !== NSApp.helpMenu else { return }
        closeCheatSheet()
    }

    /// 表开着时照常交给系统的组合（KH-15）：⌘Q 退出、⌘W 关窗口、⌘H 隐藏、⌘M 最小化、⌘, 设置
    static let cheatSheetPassThrough: Set<KeyChord> = [
        KeyChord(.char("q"), [.command]), KeyChord(.char("w"), [.command]), KeyChord(.char("h"), [.command]),
        KeyChord(.char("m"), [.command]), KeyChord(.char(","), [.command]),
    ]

    /// 按键分发第 2 层：表开着。只认 Esc 和“快捷键速查”现在的键（默认 ?，改过就认改过的，KC-117、KC-195）；
    /// ⌘Q 等放行；其余全部吞掉、不发提示音（KH-14）。表没开返回 nil
    func handleCheatSheetKey(_ chord: KeyChord, match: Keymap.Match?, isRepeat: Bool) -> Bool? {
        guard cheatSheetOpen else { return nil }
        // Esc 照 Esc 的顺序：「标签…」面板、相机预览气泡仍然最先关，然后才是这张表（KH-13）
        if KeyBindings.command(for: chord, in: .shared)?.command == .escape {
            _ = isGrid ? handleEscapeInGrid() : handleEscapeInGallery()
            return true
        }
        // 再按一次 ? 关掉；按住不放的重复不来回开关（KH-22）
        if match?.action == .cheatSheet {
            if !isRepeat { closeCheatSheet() }
            return true
        }
        if Self.cheatSheetPassThrough.contains(chord) { return false }
        return true
    }
}
