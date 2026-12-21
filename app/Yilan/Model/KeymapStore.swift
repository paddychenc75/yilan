import Foundation
import Observation

/// 当前的按键数据（v0.8 技术方案第一部分 2、第零部分 1.1、4.1）：`keymap`、按当前键盘布局算好的查找表 `resolved`、
/// 换布局或改键时加一的 `revision`。菜单、悬停提示、速查表、设置表都读它，`@Observable` 让它们跟着变（KC-135）。
/// 读写 `UserDefaults` 的 `shortcutOverrides` 只在这里（KC-125）；每次改动立即写一次（KC-17、KC-126）；
/// 键盘布局切换后重算（KC-100）
@MainActor
@Observable
final class KeymapStore {
    /// 程序里用的那一份：读写 `AppDefaults.store`、跟着键盘布局变。跑测试时不读本机的设置，用默认数据和美式布局
    static let shared: KeymapStore = {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return KeymapStore(keymap: .standard, layout: KeyLayout.load(id: "com.apple.keylayout.ABC"))
        }
        return KeymapStore(defaults: AppDefaults.store, followsLayout: true)
    }()

    private(set) var keymap: Keymap
    /// 当前键盘布局（不是 ASCII-capable 时是最近用的 ASCII 布局，见 `KeyLayout.current()`）
    private(set) var layout: KeyLayout
    /// 物理按键（`.code(键码)` + 修饰键）→ 动作
    private(set) var resolved: [KeyChord: Keymap.Match]
    /// 换布局、改键时加一
    private(set) var revision = 0

    /// 存在哪；nil = 只在内存里（测试）
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var layoutObserver: (any NSObjectProtocol)?

    /// 只在内存里的一份（测试、预览用）：不读不写存储，不跟布局
    init(keymap: Keymap = .standard, layout: KeyLayout? = nil) {
        let layout = layout ?? KeyLayout.current()
        self.keymap = keymap
        self.layout = layout
        resolved = keymap.resolved(in: layout)
        defaults = nil
    }

    /// 从 `defaults` 读存下的改动（读不出来全部默认，不弹框，KC-132）；改动写回同一处
    init(defaults: UserDefaults, layout: KeyLayout? = nil, followsLayout: Bool = false) {
        let layout = layout ?? KeyLayout.current()
        let keymap = Keymap.decoded(from: defaults.data(forKey: AppSettings.Key.shortcutOverrides), layout: layout)
        self.keymap = keymap
        self.layout = layout
        resolved = keymap.resolved(in: layout)
        self.defaults = defaults
        if followsLayout { followLayout() }
    }

    /// 查一个物理按键
    func match(_ keyCode: UInt16, _ mods: KeyChord.Mods) -> Keymap.Match? {
        resolved[KeyChord(.code(keyCode), mods)]
    }

    /// 换成新的按键数据（录好、删掉、确认冲突、“仍然使用”、恢复默认）：立即生效、立即保存（KC-17、KC-126）。
    /// 写不进去时（`UserDefaults` 不报错）这一次运行里照样生效（KC-203）
    func apply(_ next: Keymap) {
        keymap = next
        resolved = next.resolved(in: layout)
        revision += 1
        save()
    }

    /// 只存和默认不一样的（KC-127）；什么都没改过时去掉这个键
    private func save() {
        guard let defaults else { return }
        if keymap.overrides.isEmpty, keymap.systemOK.isEmpty, keymap.unknown.isEmpty {
            defaults.removeObject(forKey: AppSettings.Key.shortcutOverrides)
        } else {
            defaults.set(keymap.encoded(), forKey: AppSettings.Key.shortcutOverrides)
        }
    }

    /// 键盘布局变了（KC-100）：字符键落到的物理键跟着变，重算查找表
    func layoutChanged(to next: KeyLayout? = nil) {
        let next = next ?? KeyLayout.current()
        guard next != layout else { return }
        layout = next
        resolved = keymap.resolved(in: next)
        revision += 1
    }

    private func followLayout() {
        layoutObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.Carbon.TISNotifySelectedKeyboardInputSourceChanged"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.layoutChanged() }
        }
    }
}
