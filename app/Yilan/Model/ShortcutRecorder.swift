import AppKit
import Observation

/// 录键的状态机（v0.8 技术方案第一部分 3.7，spec KC-21 至 KC-33、KC-57 至 KC-70、KC-119 至 KC-123）。
/// 设置窗口在前、正在录或有确认框时，`KeyRouter` 第 1 步把按键全部交给 `handle(_:)`，菜单和主窗口都收不到（KC-25）。
/// 判断用 `Keymap.proposal` 等纯函数，结果用 `KeymapStore.apply` 写回：立即生效、立即保存（KC-17）
@MainActor
@Observable
final class ShortcutRecorder: KeyRecording {
    static let shared = ShortcutRecorder(store: .shared)

    /// 单行恢复时要逐个问的一个冲突：默认键 `stroke` 现在被 `info.owner` 用着（KC-120）
    struct RestoreStep: Equatable, Sendable {
        let stroke: KeyStroke
        let info: Keymap.ConflictInfo
    }

    enum Phase: Equatable {
        case idle
        /// 录着：替换这一行第几个键，或点 + 新加的
        case recording(ShortcutAction, Keymap.Slot)
        /// 黄色提示，等“仍然使用 / 取消”（KC-68）
        case pendingSystem(ShortcutAction, Keymap.Slot, KeyStroke, SystemShortcuts.Entry)
        /// 冲突确认框（KC-57）；systemConfirmed：已经点过“仍然使用”（KC-69）
        case pendingConflict(ShortcutAction, Keymap.Slot, KeyStroke, Keymap.ConflictInfo, systemConfirmed: Bool)
        /// 单行恢复：第 index 个冲突的确认框（KC-120）
        case pendingRestore(ShortcutAction, [RestoreStep], index: Int)
        /// 全部恢复的确认框（KC-122）
        case confirmingRestoreAll
    }

    /// 行下面的红字说明（KC-67、KC-70）：3 秒或下一次按键后消失
    struct Notice: Equatable {
        let action: ShortcutAction
        let message: String
    }

    private(set) var phase: Phase = .idle
    private(set) var notice: Notice?

    @ObservationIgnored let store: KeymapStore
    /// 红字留多久（测试可以改短）
    @ObservationIgnored var noticeDuration: Duration = .seconds(3)
    /// 更新说明有没有弹出（实验 X5：它是主窗口里的覆盖层，弹出时设置窗口仍是 key，收不到失去焦点的通知）；测试可以换掉
    @ObservationIgnored var updateSheetShown: @MainActor () -> Bool = { UpdateChecker.shared.sheetRelease != nil }
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var watchingUpdateSheet = false
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    init(store: KeymapStore) {
        self.store = store
    }

    /// 程序启动时调一次：接到 `KeyRouter`，一览退到后台时取消（KC-30）
    func install() {
        KeyRouter.shared.recorder = self
        guard observers.isEmpty else { return }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        })
    }

    // MARK: - 状态

    /// `KeyRouter` 第 1 步看它：录着、等黄色提示、有确认框时按键都给这里
    var isRecording: Bool { phase != .idle }

    /// 正在录的是哪一行（录着、黄色提示、冲突确认框时）
    var activeAction: ShortcutAction? {
        switch phase {
        case .recording(let a, _), .pendingSystem(let a, _, _, _), .pendingConflict(let a, _, _, _, _): a
        default: nil
        }
    }

    /// 正在录的位置
    var activeSlot: Keymap.Slot? {
        switch phase {
        case .recording(_, let s), .pendingSystem(_, let s, _, _), .pendingConflict(_, let s, _, _, _): s
        default: nil
        }
    }

    /// 有确认框（设置窗口其余部分变暗、点不动，KC-58）
    var dialogShown: Bool {
        switch phase {
        case .pendingConflict, .pendingRestore, .confirmingRestoreAll: true
        default: false
        }
    }

    // MARK: - 开始、取消

    /// 点一个能点的键帽（包括“未设置”）或 +：开始录（KC-21、KC-10）。另一行正在录就先取消它（KC-23）
    func start(_ action: ShortcutAction, slot: Keymap.Slot) {
        guard !dialogShown else { return }
        clearNotice()
        phase = .recording(action, slot)
        watchUpdateSheet()
    }

    /// 取消：点“取消”、点表外、关窗口、换页、退到后台、更新说明弹出（KC-30、KC-60、KC-69）。什么都不变
    func cancel() {
        guard phase != .idle || notice != nil else { return }
        clearNotice()
        phase = .idle
    }

    /// 点“删掉这个键”（KC-31）：连同附带的按法一起去掉，后面的往前挪
    func removeKey() {
        guard case .recording(let a, .replace(let i)) = phase else { return }
        store.apply(store.keymap.removingKey(at: i, from: a))
        cancel()
    }

    // MARK: - 按键

    func handle(_ event: NSEvent) {
        // 按住不放只记第一下（KC-28）
        guard !event.isARepeat else { return }
        handle(stroke: Self.stroke(keyCode: event.keyCode, flags: event.modifierFlags, layout: store.layout))
    }

    /// 录到一个键（测试直接喂）
    func handle(stroke: KeyStroke) {
        switch phase {
        case .idle:
            return
        case .pendingConflict, .pendingRestore, .confirmingRestoreAll:
            // 确认框：回车等于确认，Esc 等于取消，别的键不管（KC-58）
            if case .code(let c) = stroke.key, stroke.mods.isEmpty || c == KeyCode.keypadEnter {
                if c == KeyCode.returnKey || c == KeyCode.keypadEnter { confirm() }
                if c == KeyCode.escape { cancelDialog() }
            }
        case .recording(let a, let slot), .pendingSystem(let a, let slot, _, _):
            // 下一次按键时红字消失（KC-67）；黄色提示还在时又按了别的键，当作重新录（KC-68）
            clearNotice()
            record(stroke, for: a, slot: slot)
        }
    }

    /// 事件 → 键：按位置认的键（数字行、方向键、F 键、小键盘等）记键码；别的记这个布局上不按修饰键打出的字（KC-29、KC-95）
    static func stroke(keyCode: UInt16, flags: NSEvent.ModifierFlags, layout: KeyLayout) -> KeyStroke {
        let mods = KeyChord.Mods(flags)
        if KeyCode.isPositional(keyCode) { return .code(keyCode, mods) }
        let c = layout.baseChar(keyCode)
        return c.isEmpty ? .code(keyCode, mods) : .char(c, keyCode, mods)
    }

    private func record(_ stroke: KeyStroke, for a: ShortcutAction, slot: Keymap.Slot, systemConfirmed: Bool = false) {
        switch store.keymap.proposal(stroke, for: a, slot: slot, layout: store.layout, systemConfirmed: systemConfirmed) {
        case .ready(let next):
            store.apply(next)
            phase = .idle
        case .unchanged:
            phase = .idle
        case .rejected(let entry):
            phase = .recording(a, slot)
            showNotice(Notice(action: a, message: entry.message))
        case .systemWarning(let entry):
            phase = .pendingSystem(a, slot, stroke, entry)
        case .conflict(let info):
            phase = .pendingConflict(a, slot, stroke, info, systemConfirmed: systemConfirmed)
        }
    }

    // MARK: - 黄色提示（KC-68、KC-69）

    /// 点“仍然使用”：设上；还和一览自己的键冲突时再弹确认框
    func useAnyway() {
        guard case .pendingSystem(let a, let slot, let stroke, _) = phase else { return }
        record(stroke, for: a, slot: slot, systemConfirmed: true)
    }

    // MARK: - 确认框

    /// “改用这个键”“全部恢复”（回车同样）
    func confirm() {
        switch phase {
        case .pendingConflict(let a, let slot, let stroke, _, let systemConfirmed):
            store.apply(store.keymap.assigning(stroke, to: a, slot: slot, layout: store.layout, systemConfirmed: systemConfirmed))
            phase = .idle
        case .pendingRestore(let a, let steps, let index):
            if index + 1 < steps.count {
                phase = .pendingRestore(a, steps, index: index + 1)
            } else {
                store.apply(store.keymap.restoring(a, layout: store.layout))
                phase = .idle
            }
        case .confirmingRestoreAll:
            store.apply(store.keymap.restoredAll)
            phase = .idle
        default:
            break
        }
    }

    /// 确认框里的“取消”（Esc 同样）：什么都不变，录键结束（KC-60）
    func cancelDialog() {
        guard dialogShown else { return }
        phase = .idle
    }

    // MARK: - 恢复默认（KC-119 至 KC-123）

    /// 点一行的小箭头：默认键没被别的动作用着就直接改回；被用着就逐个先问
    func restore(_ a: ShortcutAction) {
        cancel()
        let keymap = store.keymap, layout = store.layout
        // 默认键和它附带的小键盘那一份、⇧⌘ 那一份都算（RV-06）
        let steps = keymap.restoreConflicts(for: a, layout: layout).map { RestoreStep(stroke: $0.stroke, info: $0.info) }
        if steps.isEmpty {
            store.apply(keymap.restoring(a, layout: layout))
        } else {
            phase = .pendingRestore(a, steps, index: 0)
        }
    }

    /// 点“全部恢复默认…”：先确认（KC-122）
    func askRestoreAll() {
        guard store.keymap.hasChanges else { return }
        cancel()
        phase = .confirmingRestoreAll
    }

    // MARK: - 红字

    private func showNotice(_ n: Notice) {
        notice = n
        noticeTask?.cancel()
        let duration = noticeDuration
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    private func clearNotice() {
        noticeTask?.cancel()
        noticeTask = nil
        notice = nil
    }

    // MARK: - 更新说明弹出时取消（实验 X5）

    private func watchUpdateSheet() {
        guard !watchingUpdateSheet else { return }
        if updateSheetShown() { cancel(); return }
        watchingUpdateSheet = true
        withObservationTracking { _ = updateSheetShown() } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.watchingUpdateSheet = false
                guard self.phase != .idle else { return }
                if self.updateSheetShown() { self.cancel() } else { self.watchUpdateSheet() }
            }
        }
    }
}
