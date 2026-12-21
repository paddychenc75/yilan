import AppKit
import SwiftUI

// “设置 › 快捷键”能改的表（v0.8 技术方案第一部分 3.11，spec KC-01 至 KC-20、KC-45、KC-57 至 KC-70、KC-119 至 KC-123，画板 502–507、512）。
// 2026-12-20 画板 567（spec 8.29 KC-218 至 KC-228）：悬停不冒按钮，右键一行出菜单。
// 2026-12-21 晚（spec 8.37）：一个动作一个键，没有固定键行、空位和“再加一个键”；右键菜单只剩删键、改回默认。
// `ShortcutTableModel` 算每一行显示什么、右键菜单有哪些项（纯函数，测试读它）；下面的视图只画。

/// 每一行显示什么
enum ShortcutTableModel {
    struct Cap: Identifiable, Equatable {
        /// 这一行的键（或“未设置”）是 0，录键框是 2
        let id: Int
        let text: String
        let style: KeyCap.Style
        /// 鼠标停上去的提示（KC-45）；nil 没有
        let help: String?
        /// 读屏（KC-20）
        let spoken: String
        /// 点了开始录（键帽和“未设置”）；录键框、黄色的新键点不动
        let recordable: Bool
    }

    /// 行下面的一行说明
    enum Line: Equatable {
        /// 录键框下面一直显示的灰字（KC-22）
        case hint
        /// 红字（KC-67、KC-70）
        case rejected(String)
        /// 黄字，右边“仍然使用”“取消”（KC-68）
        case warning(String)
    }

    struct Row: Identifiable, Equatable {
        var id: ShortcutAction { action }
        let action: ShortcutAction
        let name: String
        let caps: [Cap]
        /// 改过：键帽前面有“改回默认”小箭头（KC-08）；录键期间不显示
        let showsRestore: Bool
        let restoreHelp: String
        /// 读屏的操作（KC-227）：和右键菜单里能点的项一样
        let actions: [RowAction]
        /// 录键框后面的小按钮：nil 不显示；false 只有“取消”（这一行原来是“未设置”）；true 还有“删掉这个键”（KC-21、8.37 KO-10）
        let recordButtons: Bool?
        let line: Line?
    }

    struct Group: Identifiable, Equatable {
        let id: ShortcutGroup
        let title: String
        let rows: [Row]
    }

    /// 全部能改的组（KC-02）：不含没做的尽量做的行；“不能改的”一组另画（`unchangeable`）
    static func groups(_ keymap: Keymap, layout: KeyLayout, phase: ShortcutRecorder.Phase = .idle,
                       notice: ShortcutRecorder.Notice? = nil) -> [Group] {
        ShortcutGroup.allCases.filter { $0 != .unchangeable }.map { g in
            Group(id: g, title: String(localized: g.title),
                  rows: g.actions.map { row(for: $0, keymap: keymap, layout: layout, phase: phase, notice: notice) })
        }
    }

    /// “不能改的”一组的 6 行（KC-12、GF-41a）
    static var unchangeable: [(name: String, keys: [String])] {
        ShortcutDefaults.unchangeable.map { (String(localized: $0.name), $0.keys) }
    }

    static func row(for a: ShortcutAction, keymap: Keymap, layout: KeyLayout, phase: ShortcutRecorder.Phase = .idle,
                    notice: ShortcutRecorder.Notice? = nil) -> Row {
        let table = keymap.resolved(in: layout)
        // 一个动作一个键（8.37 KO-01）：一个键帽，没有键时是“未设置”
        let key = keymap.keys(for: a).first
        var cap: Cap
        if let k = key {
            let label = k.label(in: layout)
            let changed = !a.defaults.keys.contains(k)
            cap = Cap(id: 0, text: label, style: changed ? .changed : .normal, help: capHelp(k, of: a, table: table, keymap: keymap, layout: layout),
                      spoken: changed ? String(localized: "按键 \(label)，已改过", comment: "读屏：改过的键帽（KC-T32）")
                                      : String(localized: "按键 \(label)", comment: "读屏：键帽（KC-T31）"),
                      recordable: true)
        } else {
            cap = Cap(id: 0, text: unsetText, style: .unset, help: nil,
                      spoken: String(localized: LocalizedStringResource("shortcuts.a11y.unset", defaultValue: "未设置", comment: "读屏：没有键（KC-T34）")),
                      recordable: true)
        }

        // 这一行在录：键帽换成录键框（或黄色的新键）
        var recording = false
        var pendingStroke: KeyStroke?
        var line: Line?
        switch phase {
        case .recording(let x) where x == a:
            recording = true
            line = .hint
        case .pendingConflict(let x, _, _, _) where x == a:
            recording = true
            line = .hint
        case .pendingSystem(let x, let stroke, let entry) where x == a:
            recording = true
            pendingStroke = stroke
            line = .warning(entry.message)
        default:
            break
        }
        if let n = notice, n.action == a { line = .rejected(n.message) }
        if recording {
            if let pendingStroke {
                let label = pendingStroke.label(in: layout)
                cap = Cap(id: 2, text: label, style: .warning, help: nil, spoken: String(localized: "按键 \(label)", comment: "读屏：键帽（KC-T31）"),
                          recordable: false)
            } else {
                cap = Cap(id: 2, text: String(localized: "请按新按键", comment: "录键框（KC-T08）"), style: .recording, help: nil,
                          spoken: String(localized: LocalizedStringResource("shortcuts.a11y.recording", defaultValue: "请按新按键", comment: "读屏：录键框（KC-T37）")),
                          recordable: false)
            }
        }
        let buttons: Bool? = recording && pendingStroke == nil ? key != nil : nil
        return Row(action: a, name: ShortcutDefaults.name(a), caps: [cap],
                   showsRestore: keymap.isChanged(a) && !recording, restoreHelp: restoreHelp(a, layout: layout),
                   actions: accessibilityActions(for: a, keymap: keymap, layout: layout),
                   recordButtons: buttons, line: line)
    }

    /// 设置表里没有键的键帽（KC-T07）
    static var unsetText: String {
        String(localized: LocalizedStringResource("shortcuts.unset", defaultValue: "未设置", comment: "设置 › 快捷键：没有键的键帽（KC-T07）"))
    }

    // MARK: - 右键菜单、读屏操作（KC-220 至 KC-223、KC-227）

    /// 菜单项、读屏操作要做的事
    enum Command: Equatable, Sendable {
        /// 删掉这一行的键（KC-31）
        case remove
        /// 改回默认（KC-119 至 KC-121）
        case restore
    }

    struct MenuItem: Equatable {
        let command: Command
        let title: String
        let enabled: Bool
    }

    struct RowAction: Equatable {
        let command: Command
        let name: String
    }

    /// 右键一行的菜单（8.37 KO-12）：两段，中间一条分隔线。
    /// ①有键时一项“删掉“P””，没有键时整段不出现；②“改回默认（默认的键）”，同小箭头的悬停提示（KC-T27），没改过时灰
    static func menu(for a: ShortcutAction, keymap: Keymap, layout: KeyLayout) -> [[MenuItem]] {
        let removes = keymap.keys(for: a).map { k in
            MenuItem(command: .remove, title: removeTitle(k.label(in: layout)), enabled: true)
        }
        let restore = MenuItem(command: .restore, title: restoreHelp(a, layout: layout), enabled: keymap.isChanged(a))
        return [removes, [restore]].filter { !$0.isEmpty }
    }

    /// 读屏的操作（KC-227、KO-T02）：菜单里能点的项；名字用读屏的写法
    static func accessibilityActions(for a: ShortcutAction, keymap: Keymap, layout: KeyLayout) -> [RowAction] {
        menu(for: a, keymap: keymap, layout: layout).joined().filter(\.enabled).map { item in
            switch item.command {
            case .remove: RowAction(command: .remove, name: item.title)
            case .restore: RowAction(command: .restore, name: String(localized: restoreSpoken))
            }
        }
    }

    /// “删掉“P””（KC-T57）
    static func removeTitle(_ label: String) -> String {
        String(localized: "删掉“\(label)”", comment: "设置 › 快捷键：右键菜单、读屏操作，删掉这一行的一个键（KC-T57、KC-T61）；%@ 是键")
    }

    /// 读屏：一行的操作“改回默认”（KC-T61）
    static let restoreSpoken = LocalizedStringResource("shortcuts.a11y.restoreDefault", defaultValue: "改回默认",
                                                       comment: "读屏：一行的操作（KC-T61）")

    /// 页标题下的小字（8.37 KO-T01）
    static var headerText: String {
        String(localized: "点一个键可以换成别的键。改过的键是蓝色的，旁边的箭头可以改回默认。",
               comment: "设置 › 快捷键页标题下的小字（v0.8 8.37 KO-T01）")
    }

    /// “不能改的”一组键帽的悬停提示（KC-T25）
    static var fixedHelp: String {
        String(localized: "固定键，不能改", comment: "设置 › 快捷键：固定键的悬停提示（KC-T25）")
    }

    /// “改回默认（5）”：括号里写默认的键；默认没有键写“未设置”（KC-T27、KO-T03）
    static func restoreHelp(_ a: ShortcutAction, layout: KeyLayout) -> String {
        let keys = a.defaults.keys.first?.label(in: layout) ?? unsetText
        return String(localized: "改回默认（\(keys)）", comment: "改回默认小箭头的悬停提示（KC-T27）；%@ 是默认的键")
    }

    /// 键帽的悬停提示（KC-45）：按顺序把适用的几句连起来；一句都不适用返回 nil
    static func capHelp(_ k: KeyStroke, of a: ShortcutAction, table: [KeyChord: Keymap.Match], keymap: Keymap, layout: KeyLayout) -> String? {
        var out: [String] = []
        // ① 小键盘那一份：只在它确实还归这个动作时写（RV-06：被别的动作占走了就不写）
        if let twin = k.keypadTwinCode, table[KeyChord(.code(twin), k.mods)]?.action == a {
            let name = k.mods.symbols + (KeyCode.keypadDigits.firstIndex(of: twin).map(String.init) ?? KeyCode.keypadOthers[twin] ?? "")
            out.append(String(localized: "也认小键盘的 \(name)。", comment: "键帽悬停提示（KC-T24 第一句）；%@ 是小键盘的键"))
        }
        // ② ③ 派生键：不带修饰键的键（⌫ 没有，KC-51）
        if k.mods.isEmpty, k.key != .code(KeyCode.delete) {
            var shifted = k
            shifted.mods = [.shift]
            let label = shifted.label(in: layout)
            if let m = table[Keymap.chord(for: shifted, in: layout)] {
                if m.action == a, m.via == .derived {
                    if a.group == .rating {
                        out.append(a == .rateClear
                            ? String(localized: "按住 ⇧ 是清除星级并跳到下一张。", comment: "键帽悬停提示（KC-T24 第二句，清除星级）")
                            : String(localized: "按住 ⇧ 是评 \(stars(a)) 星并跳到下一张。", comment: "键帽悬停提示（KC-T24 第二句）；%lld 是星级"))
                    } else {
                        out.append(String(localized: "按住 ⇧ 也一样（\(label)）。", comment: "键帽悬停提示（KC-T24 第三句）；%@ 是带 ⇧ 的键"))
                    }
                } else if m.action != a, case .key = m.via {
                    let other = ShortcutDefaults.name(m.action)
                    out.append(String(localized: "按住 ⇧ 是“\(other)”（\(label)），另算一个键。", comment: "键帽悬停提示（KC-T24 第四句）；第一个是动作名，第二个是带 ⇧ 的键"))
                }
            }
        }
        // ④ 法文等键盘的 ⇧⌘ 那一份：同样只在它还归这个动作时写
        if k.hasShiftCommandTwin, table[KeyChord(.code(k.code), [.command, .shift])]?.action == a {
            var twin = k
            twin.mods = [.command, .shift]
            let label = twin.label(in: layout)
            out.append(String(localized: "法文等键盘上按 \(label) 也一样。", comment: "键帽悬停提示（KC-T24 第五句）；%@ 是 ⇧⌘ 加数字"))
        }
        return out.isEmpty ? nil : out.joined(separator: "\n")
    }

    /// 评星动作的星级：rate.1 → 1；清除星级 → 0
    static func stars(_ a: ShortcutAction) -> Int {
        [ShortcutAction.rateClear, .rate1, .rate2, .rate3, .rate4, .rate5].firstIndex(of: a) ?? 0
    }

    // MARK: - 确认框的文字（KC-58 至 KC-66、KC-120、KC-122）

    /// 键帽在确认框文字里的记号：用私用区的两个字符包起来（不用方括号，⌘] 这类键会打乱）
    static let capOpen: Character = "\u{E000}", capClose: Character = "\u{E001}"

    static func mark(_ label: String) -> String { "\(capOpen)\(label)\(capClose)" }

    struct DialogText: Equatable {
        let title: String
        let body: String
        let confirm: String
    }

    /// “评 5 星并跳到下一张”（KC-T52）
    static func advanceName(_ a: ShortcutAction) -> String {
        a == .rateClear
            ? String(localized: "清除星级并跳到下一张", comment: "冲突确认框里的动作名（KC-T52，清除星级）")
            : String(localized: "评 \(stars(a)) 星并跳到下一张", comment: "冲突确认框里的动作名（KC-T52）；%lld 是星级")
    }

    /// 录键 `stroke` 给 `action`、和 `info.owner` 冲突时的确认框（KC-59 至 KC-66）
    static func conflictText(_ stroke: KeyStroke, for action: ShortcutAction, info: Keymap.ConflictInfo, keymap: Keymap, layout: KeyLayout) -> DialogText {
        let label = stroke.label(in: layout)
        let name = ShortcutDefaults.name(action)
        let owner = ShortcutDefaults.name(info.owner)
        let title: String
        var body: String
        switch info.kind {
        case .key(let leavesNone):
            title = String(localized: "\(mark(label))已经是“\(owner)”的键", comment: "冲突确认框标题（KC-T16）；第一个是键，第二个是原动作")
            body = leavesNone
                ? String(localized: "改给“\(name)”后，“\(owner)”就没有键了。", comment: "冲突确认框正文：原动作一个键都不剩（KC-T18）")
                : String(localized: "改给“\(name)”后，“\(owner)”就少了这个键。", comment: "冲突确认框正文：原动作还剩别的键（KC-T17）")
        case .keypadTwin(let base):
            let digit = base.label(in: layout)
            if info.owner == .rateClear {
                title = String(localized: "\(mark(label))现在也能清除星级", comment: "冲突确认框标题：清除星级的小键盘那一份（KC-62）")
                body = String(localized: "改给“\(name)”后，小键盘的 \(digit) 不再清除星级；主键盘的 \(digit) 照旧清除星级。", comment: "冲突确认框正文：清除星级的小键盘那一份（KC-62）")
            } else {
                let stars = String(localized: "\(stars(info.owner)) 星")
                title = String(localized: "\(mark(label))现在也能评 \(stars)", comment: "冲突确认框标题：评星的小键盘那一份（KC-T20）；第二个是“1 星”")
                body = String(localized: "改给“\(name)”后，小键盘的 \(digit) 不再评星；主键盘的 \(digit) 照旧评 \(stars)。", comment: "冲突确认框正文：评星的小键盘那一份（KC-T20）")
            }
        case .attached(let base):
            title = String(localized: "\(mark(label))现在也是“\(owner)”的键", comment: "冲突确认框标题：附带的按法（KC-T21）")
            body = String(localized: "改给“\(name)”后，\(label) 不再是“\(owner)”的键；\(base.label(in: layout)) 照旧。", comment: "冲突确认框正文：附带的按法（KC-T21）；第一个是本动作，第二个是键，第三个是原动作，第四个是原来的键")
        case .ratingDerived(let base):
            let advance = advanceName(info.owner)
            let baseLabel = base.label(in: layout)
            title = String(localized: "\(mark(label))已经是“\(advance)”的键", comment: "冲突确认框标题（KC-T16）；第一个是键，第二个是原动作")
            body = info.owner == .rateClear
                ? String(localized: "改给“\(name)”后，“\(advance)”就没有键了；\(baseLabel) 照旧清除星级。", comment: "冲突确认框正文：清除星级的派生键（KC-64）")
                : String(localized: "改给“\(name)”后，“\(advance)”就没有键了；\(baseLabel) 照旧评 \(String(localized: "\(stars(info.owner)) 星"))。", comment: "冲突确认框正文：评星的派生键（KC-T22）；最后一个是“5 星”")
        }
        if let shadow = info.shadow {
            let other = ShortcutDefaults.name(shadow.action)
            body += "\n" + String(localized: "\(mark(shadow.stroke.label(in: layout)))仍是“\(other)”，所以“\(advanceName(action))”这时没有键。", comment: "冲突确认框正文第二句（KC-T19）")
        }
        return DialogText(title: title, body: body, confirm: String(localized: "改用这个键", comment: "冲突确认框按钮（KC-T23）"))
    }

    /// 全部恢复的确认框（KC-T30）
    static func restoreAllText(_ keymap: Keymap) -> DialogText {
        let n = keymap.changedCount
        return DialogText(title: String(localized: "把全部快捷键恢复成默认？", comment: "全部恢复确认框标题（KC-T30）"),
                          body: String(localized: "你改过的 \(n) 个键都会改回默认。", comment: "全部恢复确认框正文（KC-T30）"),
                          confirm: String(localized: "全部恢复", comment: "全部恢复确认框按钮（KC-T30）"))
    }

    /// 录键框下面的灰字（KC-T10）
    static var hintText: String {
        String(localized: "有些键会被系统先拿走，按了这里不会有反应，例如 ⌘Tab、⌘空格。F1–F12 要先在“系统设置 › 键盘 › 键盘快捷键… › 功能键”里打开“将F1、F2等键用作标准功能键”，或按住 fn 再按。",
               comment: "录键框下面的灰字（KC-T10）")
    }
}

// MARK: - 一行

/// 一行（画板 502、503、505、567）：左边动作名 13pt，右边小箭头、一个键帽或录键的小按钮；下面可能有一行说明。
/// 鼠标停在行上不冒任何按钮（KC-219）；右键一行出菜单（KC-220、8.37 KO-12）
struct ShortcutRowView: View {
    let row: ShortcutTableModel.Row
    let recorder: ShortcutRecorder
    /// 上边画分隔线（不是一组的第一行，上一行下面也没有说明行）
    var separated = false
    @State private var hoveredCap: Int?
    @State private var hoveringRestore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text(verbatim: row.name)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .rowActions(row, recorder: recorder)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if row.showsRestore {
                    Button { recorder.restore(row.action) } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(hoveringRestore ? Color.white : Theme.accent)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(hoveringRestore ? 0.12 : 0)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringRestore = $0 }
                    .help(Text(verbatim: row.restoreHelp))
                    .accessibilityLabel(Text("改回默认", comment: "读屏：改回默认小箭头（KC-T36）"))
                }
                ForEach(row.caps) { cap in capView(cap) }
                if row.recordButtons != nil {
                    Button { recorder.cancel() } label: { Text("取消") }
                        .buttonStyle(MiniButtonStyle())
                    if row.recordButtons == true {
                        Button { recorder.removeKey() } label: { Text("删掉这个键", comment: "录键时的按钮（KC-T09）") }
                            .buttonStyle(MiniButtonStyle(red: true))
                    }
                }
            }
            .padding(EdgeInsets(top: separated ? 4 : 3, leading: 14, bottom: 3, trailing: 10))
            .frame(minHeight: 32)
            // 右键一行（动作名、空白处、键帽上都一样，按住 ⌃ 点也一样）出菜单（KC-220）；别的鼠标事件穿过去
            .overlay { RowMenuCatcher(action: row.action, recorder: recorder) }
            .overlay(alignment: .top) { if separated { Self.separator } }
            if let line = row.line { lineView(line) }
        }
    }

    /// 行之间的分隔线（设计稿 .row+.row：白 7%）
    static var separator: some View { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }

    @ViewBuilder private func capView(_ cap: ShortcutTableModel.Cap) -> some View {
        let key = KeyCap(text: cap.text, style: cap.style, hovering: hoveredCap == cap.id && cap.recordable, minWidth: 24)
        if cap.recordable {
            Button { recorder.start(row.action) } label: { key }
                .buttonStyle(.plain)
                .onHover { hoveredCap = $0 ? cap.id : (hoveredCap == cap.id ? nil : hoveredCap) }
                .help(cap.help.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
                .accessibilityLabel(Text(verbatim: cap.spoken))
                .rowActions(row, recorder: recorder)
        } else {
            key
                .help(cap.help.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: cap.spoken))
        }
    }

    /// 行下面的一行说明（设计稿 .k8inl：上 6 左右 14 下 10，11.5pt，图标 14）
    @ViewBuilder private func lineView(_ line: ShortcutTableModel.Line) -> some View {
        HStack(alignment: .top, spacing: 8) {
            switch line {
            case .hint:
                Image(systemName: "keyboard").font(.system(size: 11)).foregroundStyle(Theme.text3).frame(width: 14, height: 16)
                Text(verbatim: ShortcutTableModel.hintText)
            case .rejected(let message):
                Image(systemName: "nosign").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(hex: 0xFF6961)).frame(width: 14, height: 16)
                Text(verbatim: message)
            case .warning(let message):
                Image(systemName: "exclamationmark.triangle").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(hex: 0xFFD60A)).frame(width: 14, height: 16)
                Text(verbatim: message)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Button { recorder.useAnyway() } label: { Text("仍然使用", comment: "系统键提示的按钮（KC-T15）") }
                        .buttonStyle(MiniButtonStyle())
                    Button { recorder.cancel() } label: { Text("取消") }
                        .buttonStyle(MiniButtonStyle())
                }
            }
        }
        .font(.system(size: 11.5))
        .lineSpacing(11.5 * 0.5 - 2)
        .foregroundStyle(Theme.text2)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 6, leading: 14, bottom: 10, trailing: 14))
    }
}

/// 读屏的操作（KC-227）：和右键菜单里能点的项一样，读屏用户不用右键也能删键、改回默认
private extension View {
    func rowActions(_ row: ShortcutTableModel.Row, recorder: ShortcutRecorder) -> some View {
        accessibilityActions {
            ForEach(Array(row.actions.enumerated()), id: \.offset) { _, act in
                Button { recorder.perform(act.command, for: row.action) } label: { Text(verbatim: act.name) }
            }
        }
    }
}

// MARK: - 右键菜单（KC-220 至 KC-223）

extension ShortcutRecorder {
    /// 右键一行时调：有确认框时不出菜单（nil）；正在录就先取消（KC-223），再按取消后的键算菜单（KC-221）
    func openMenu(for a: ShortcutAction) -> [[ShortcutTableModel.MenuItem]]? {
        guard !dialogShown else { return nil }
        cancel()
        return ShortcutTableModel.menu(for: a, keymap: store.keymap, layout: store.layout)
    }

    /// 选了菜单项或读屏操作（KC-222、KC-227）
    func perform(_ command: ShortcutTableModel.Command, for a: ShortcutAction) {
        guard !dialogShown else { return }
        switch command {
        case .remove:
            cancel()
            store.apply(store.keymap.removingKey(from: a))
        case .restore:
            guard store.keymap.isChanged(a) else { return }
            restore(a)
        }
    }
}

/// 盖在一行上的一层 AppKit 视图：只接右键和按住 ⌃ 的点按，弹出系统菜单（NSMenu）；
/// 别的鼠标事件（点按、悬停、悬停提示）在 hitTest 里放过去，给下面的 SwiftUI
struct RowMenuCatcher: NSViewRepresentable {
    let action: ShortcutAction
    let recorder: ShortcutRecorder

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.action = action
        v.recorder = recorder
        return v
    }

    func updateNSView(_ v: CatcherView, context: Context) {
        v.action = action
        v.recorder = recorder
    }

    final class CatcherView: NSView {
        var action: ShortcutAction?
        var recorder: ShortcutRecorder?

        /// 按住 ⌃ 点按：SwiftUI 的宿主视图自己接左键，到不了这里的 mouseDown，所以在窗口的事件里先截下来
        private var ctrlClickMonitor: Any?
        /// 设置窗口关掉时视图还留在窗口里（`isReleasedWhenClosed = false`），监听要跟着窗口关、开卸掉和装回（v0.8 RV-13）
        private var windowObservers: [any NSObjectProtocol] = []

        /// 现在装着按住 ⌃ 点按的监听（测试读它）
        var hasCtrlClickMonitor: Bool { ctrlClickMonitor != nil }

        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .rightMouseDown ? super.hitTest(point) : nil
        }

        override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }

        override func rightMouseDown(with event: NSEvent) {
            guard let menu = makeMenu() else { return }
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeCtrlClickMonitor()
            windowObservers.forEach(NotificationCenter.default.removeObserver)
            windowObservers.removeAll()
            guard let window else { return }
            // 关窗卸掉（RV-13）；再打开时窗口成为 key，装回来
            let center = NotificationCenter.default
            windowObservers = [
                center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.removeCtrlClickMonitor() }
                },
                center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.installCtrlClickMonitor() }
                },
            ]
            if window.isVisible { installCtrlClickMonitor() }
        }

        private func removeCtrlClickMonitor() {
            if let m = ctrlClickMonitor { NSEvent.removeMonitor(m); ctrlClickMonitor = nil }
        }

        private func installCtrlClickMonitor() {
            guard ctrlClickMonitor == nil, window != nil else { return }
            ctrlClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self, event.modifierFlags.contains(.control), event.window === self.window,
                      let recorder = self.recorder, !recorder.dialogShown else { return event }
                let point = self.convert(event.locationInWindow, from: nil)
                guard self.visibleRect.contains(point) else { return event }
                // 等这次点按的事件走完再弹（菜单是模态的）；用 RunLoop 不用主队列，事件循环一转就弹
                RunLoop.main.perform(inModes: [.common]) {
                    MainActor.assumeIsolated {
                        guard let menu = self.makeMenu() else { return }
                        menu.popUp(positioning: nil, at: point, in: self)
                    }
                }
                return nil
            }
        }

        private func makeMenu() -> NSMenu? {
            guard let action, let recorder, let sections = recorder.openMenu(for: action) else { return nil }
            return RowMenuCatcher.menu(sections, target: self, action: #selector(choose(_:)))
        }

        @objc private func choose(_ item: NSMenuItem) {
            guard let action, let command = RowMenuCatcher.command(of: item) else { return }
            recorder?.perform(command, for: action)
        }
    }

    /// 系统菜单（8.37 KO-12）：段之间一条分隔线；灰的项点不动
    @MainActor
    static func menu(_ sections: [[ShortcutTableModel.MenuItem]], target: AnyObject?, action: Selector?) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (i, section) in sections.enumerated() {
            if i > 0 { menu.addItem(.separator()) }
            for item in section {
                let m = NSMenuItem(title: item.title, action: action, keyEquivalent: "")
                m.target = target
                m.isEnabled = item.enabled
                m.representedObject = MenuCommand(item.command)
                menu.addItem(m)
            }
        }
        return menu
    }

    /// 菜单项上带的命令（测试读它）
    static func command(of item: NSMenuItem) -> ShortcutTableModel.Command? {
        (item.representedObject as? MenuCommand)?.command
    }

    /// 放进 NSMenuItem.representedObject 的命令
    private final class MenuCommand: NSObject {
        let command: ShortcutTableModel.Command
        init(_ command: ShortcutTableModel.Command) { self.command = command }
    }
}

/// 录键时的小按钮（设计稿 .k8mini：高 22，圆角 6，左右 9，11.5pt 中等，白 12% 底；“删掉这个键”红字 #ff8a80）
struct MiniButtonStyle: ButtonStyle {
    var red = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(red ? Color(hex: 0xFF8A80) : Color.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(configuration.isPressed ? 0.2 : 0.12)))
            .contentShape(Rectangle())
    }
}

// MARK: - 确认框

/// 冲突、单行恢复、全部恢复的确认框（KC-58，画板 504、506）：宽 340，上面一览图标，标题 13.5pt，正文居中，
/// 标题和正文里的键画成小键帽（高 18，11pt）。“取消”玻璃，确认蓝色；回车、Esc 由 `ShortcutRecorder.handle` 接
struct ShortcutDialog: View {
    let text: ShortcutTableModel.DialogText
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        // 设计稿 .alert.k8a：图标和标题之间 8 + 6，标题行高 13.5 × 1.4，正文行高 12 × 1.55。
        // 带键帽的那一行被 18 高的键帽撑高约 4 点，正文里有键帽时行距相应减掉，行与行的间隔仍和设计稿一样
        let bodyHasCap = text.body.contains(ShortcutTableModel.capOpen)
        VStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                .resizable()
                .frame(width: 56, height: 56)
                .padding(.bottom, 6)
            MarkedKeycapText(source: text.title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 1.5)
            MarkedKeycapText(source: text.body)
                .font(.system(size: 12))
                .lineSpacing(bodyHasCap ? 0 : 12 * 0.55 - 2.3)
                .padding(.vertical, 2)
                .foregroundStyle(Theme.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(action: onCancel) { Text("取消") }
                    .buttonStyle(AlertButtonStyle(destructive: false))
                Button(action: onConfirm) { Text(verbatim: text.confirm) }
                    .buttonStyle(AlertButtonStyle(destructive: false, accent: true))
            }
            .padding(.top, 12)
        }
        .padding(EdgeInsets(top: 22, leading: 20, bottom: 18, trailing: 20))
        .frame(width: 340)
        .thickGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// 带键帽记号（`ShortcutTableModel.mark`）的文字：记号里的画成小键帽
struct MarkedKeycapText: View {
    let source: String

    var body: some View {
        KeycapText(source, open: ShortcutTableModel.capOpen, close: ShortcutTableModel.capClose)
    }
}
