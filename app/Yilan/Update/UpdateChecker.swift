import AppKit
import Observation

/// 更新提醒的策略（spec 第 13 节）：什么时候联网、提醒、小点、稍后、跳过、手动检查
@MainActor
@Observable
final class UpdateChecker {
    static let shared = UpdateChecker(settings: .shared, defaults: AppDefaults.store, transport: URLSessionTransport())

    /// 以后上架 App Store 时关掉：菜单项和设置组一起隐藏
    static let isAvailable = true

    enum Key {
        static let lastCheck = "update.lastCheck"
        static let skipped = "update.skippedVersion"
        static let cached = "update.cachedRelease"
    }

    /// 两次自动检查之间至少隔多久（spec U1-01；v0.3.2 F2-01 从 24 小时改为 1 小时）
    static let interval: TimeInterval = 60 * 60
    /// 应用一直开着时，多久在后台再检查一次（F2-01）
    static let periodicInterval: TimeInterval = 6 * 60 * 60

    // MARK: 界面状态

    /// 有新版本、没被跳过（提示卡片、小点、菜单项、表单都用它）
    private(set) var available: ReleaseInfo?
    /// 顶部提示卡片
    var noticeVisible = false
    /// ⋯ 按钮上的小点和菜单第一项（关掉卡片后，spec U2-04）
    private(set) var dotVisible = false
    /// 正在显示的更新说明表单
    var sheetRelease: ReleaseInfo?
    /// 手动检查进行中
    private(set) var checking = false
    /// 上次成功检查的时间（设置 › 通用里显示）
    private(set) var lastCheck: Date?

    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var transport: ReleaseTransport
    @ObservationIgnored var current: AppVersion
    @ObservationIgnored var now: () -> Date = Date.init
    /// 打开发布页（测试里换掉）
    @ObservationIgnored var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// 这次运行里点过「稍后」的版本：后台再查到同一个版本时不再出小点（F2-01，和 later() 的“这次不再打扰”一致）
    @ObservationIgnored private var snoozedVersion: String?
    /// 这次运行里最近一次自动联网的时间（成功或失败都算）：失败后不会每次计时器到点都重试
    @ObservationIgnored private var lastAttempt: Date?
    /// 只有仍然有效的自动请求可以更新缓存和界面。手动检查、查看说明和关闭偏好都会使它失效。
    @ObservationIgnored private var automaticRequest: UUID?
    /// 后台周期检查的任务（应用开着、自动检查打开时才有）
    @ObservationIgnored private var periodicTask: Task<Void, Never>?
    /// 从睡眠醒来的通知
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    /// 应用要求过周期检查（关掉设置再打开时据此恢复）
    @ObservationIgnored private(set) var periodicWanted = false
    /// 周期检查多久看一次“到没到时间”。到没到按墙上时间和上次检查的时间算，
    /// 所以睡眠醒来后最多再过这么久就会补上一次，不会因为睡眠错过，也不会连发
    @ObservationIgnored var tickInterval: Duration = .seconds(10 * 60)
    /// 显示提示条（由 BrowserModel 接上）
    @ObservationIgnored var toast: (_ symbol: String, _ text: String, _ warning: Bool) -> Void = { _, _, _ in }

    init(settings: AppSettings, defaults: UserDefaults, transport: ReleaseTransport, current: AppVersion = .current) {
        self.settings = settings
        self.defaults = defaults
        self.transport = transport
        self.current = current
        let t = defaults.double(forKey: Key.lastCheck)
        lastCheck = t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    private var skippedVersion: String? {
        get { defaults.string(forKey: Key.skipped) }
        set { defaults.set(newValue, forKey: Key.skipped) }
    }

    private var cachedRelease: ReleaseInfo? {
        get { defaults.data(forKey: Key.cached).flatMap { try? JSONDecoder().decode(ReleaseInfo.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.cached) }
    }

    /// 保存的新版本仍然有效：比当前版本新、没被跳过
    private func remindable(_ release: ReleaseInfo?) -> ReleaseInfo? {
        guard let release, let v = release.appVersion, v > current, release.version != skippedVersion else { return nil }
        return release
    }

    private var canCheckAutomatically: Bool {
        Self.isAvailable && settings.autoCheckUpdates && !checking && sheetRelease == nil && automaticRequest == nil
    }

    private func beginAutomaticRequest(at date: Date) -> UUID {
        let id = UUID()
        automaticRequest = id
        lastAttempt = date
        return id
    }

    private func finishAutomaticRequest(_ id: UUID, result: ReleaseCheckResult) -> Bool {
        guard automaticRequest == id else { return false }
        automaticRequest = nil
        guard canCheckAutomatically else { return false }
        record(result)
        return true
    }

    // MARK: - 启动时

    /// 启动后自动检查（spec U1-01、U1-02、U2-03、U2-06）。
    /// deferNotice：这次启动已经显示了快捷键变化提示，新版本提醒顺延到下次启动
    func launchCheck(deferNotice: Bool) async {
        guard canCheckAutomatically else { return }
        let started = now()
        let due = lastCheck.map { now().timeIntervalSince($0) >= Self.interval } ?? true
        if due {
            let id = beginAutomaticRequest(at: started)
            let result = await ReleaseClient.check(current: current, transport: transport)
            guard finishAutomaticRequest(id, result: result) else { return }
        }
        guard let release = remindable(cachedRelease), release.version != snoozedVersion else { return }
        available = release
        // 只在启动时出提示：联网太慢、结果来时已经在看照片了，就只留 ⋯ 上的小点，不打断浏览
        if deferNotice { return }
        if now().timeIntervalSince(started) > Self.launchWindow {
            dotVisible = true
            return
        }
        noticeVisible = true
        // 用户什么都不做：约 8 秒后自己收成 ⋯ 上的小点（同点 ×）
        let seconds = noticeSeconds
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, self.noticeVisible else { return }
            self.dismissNotice()
        }
    }

    // MARK: - 常开时的后台检查（F2-01）

    /// 开始周期检查（应用启动后调用一次；关掉自动检查时停，重新打开时恢复）
    func startPeriodicChecks() {
        periodicWanted = true
        guard Self.isAvailable, settings.autoCheckUpdates, periodicTask == nil else { return }
        let tick = tickInterval
        periodicTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: tick)
                guard !Task.isCancelled, let self else { return }
                await self.periodicCheck()
            }
        }
        // 醒来后网络要过一会儿才通：等 1 分钟再看要不要检查（计时器本身也会在醒来后补上）
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(60))
                guard let self, self.periodicTask != nil else { return }
                await self.periodicCheck()
            }
        }
    }

    /// 停掉周期检查（应用退出、关掉自动检查）
    func stopPeriodicChecks() {
        periodicTask?.cancel()
        periodicTask = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    var periodicRunning: Bool { periodicTask != nil }

    /// 后台检查一次（计时器到点、从睡眠醒来时调用）：距上次成功检查满 6 小时才联网，
    /// 这次运行里离上次自动联网不到 1 小时也不联网（失败后别一直重试）。
    /// 发现新版本只出 ⋯ 上的小点和菜单项，不弹卡片、不弹表单
    func periodicCheck() async {
        guard canCheckAutomatically else { return }
        let t = now()
        if let lastCheck, t.timeIntervalSince(lastCheck) < Self.periodicInterval { return }
        if let lastAttempt, t.timeIntervalSince(lastAttempt) < Self.interval { return }
        let id = beginAutomaticRequest(at: t)
        let result = await ReleaseClient.check(current: current, transport: transport)
        guard finishAutomaticRequest(id, result: result) else { return }
        guard case .newer(let release) = result else { return }
        guard remindable(release) != nil else {
            clearReminder()
            return
        }
        available = release
        if noticeVisible { return }
        // 「稍后」过的同一个版本：这次运行不再出小点
        if release.version == snoozedVersion { return }
        dotVisible = true
    }

    /// 启动后多久之内拿到结果才弹提示
    static let launchWindow: TimeInterval = 10
    /// 提示停留多久自动收起；测试可以改短
    var noticeSeconds: Double = 8

    /// 记下一次成功的检查；失败什么都不改（下次启动再试）
    private func record(_ result: ReleaseCheckResult) {
        switch result {
        case .newer(let release):
            cachedRelease = release
            markChecked()
        case .upToDate:
            cachedRelease = nil
            clearReminder()
            markChecked()
        case .failed:
            break
        }
    }

    private func clearReminder() {
        available = nil
        sheetRelease = nil
        noticeVisible = false
        dotVisible = false
    }

    private func markChecked() {
        lastCheck = now()
        defaults.set(lastCheck!.timeIntervalSince1970, forKey: Key.lastCheck)
    }

    // MARK: - 手动检查（spec U6）

    func checkNow() async {
        guard !checking else { return }
        automaticRequest = nil
        checking = true
        let result = await ReleaseClient.check(current: current, transport: transport)
        checking = false
        record(result)
        switch result {
        case .newer(let release):
            // 手动检查不受“跳过”影响（PD-10）
            available = release
            showNotes()
        case .upToDate:
            toast("checkmark", String(localized: "已是最新版本（\(current.display)）", comment: "手动检查更新：%@ 是当前版本号"), false)
        case .failed:
            toast("exclamationmark.triangle", String(localized: "无法检查更新，请检查网络。"), true)
        }
    }

    // MARK: - 用户操作

    /// 提示卡片上的 ×：留下小点和菜单项（spec U2-04）
    func dismissNotice() {
        noticeVisible = false
        dotVisible = available != nil
    }

    /// 打开更新说明（卡片按钮、⋯ 菜单、一览菜单）
    func showNotes() {
        guard let available else { return }
        automaticRequest = nil
        noticeVisible = false
        dotVisible = false
        sheetRelease = available
    }

    /// 稍后（或 Esc）：这次不再打扰，下次启动再提醒（spec U5-01）
    func later() {
        if let v = sheetRelease?.version ?? available?.version { snoozedVersion = v }
        sheetRelease = nil
        noticeVisible = false
        dotVisible = false
    }

    /// 前往下载：打开发布页，视同稍后（spec U4-01、PD-16）
    func openDownload() {
        if let url = sheetRelease?.pageURL ?? available?.pageURL { openURL(url) }
        later()
    }

    /// 跳过这个版本（spec U5-02）
    func skip() {
        if let v = sheetRelease?.version ?? available?.version { skippedVersion = v }
        available = nil
        later()
    }

    /// 关掉自动检查：已保存的新版本也不再主动提醒（spec U7-03）
    func autoCheckChanged() {
        guard !settings.autoCheckUpdates else {
            // 重新打开：恢复周期检查（应用启动时要过的才恢复；测试里不会自己跑起来）
            if periodicWanted { startPeriodicChecks() }
            return
        }
        stopPeriodicChecks()
        automaticRequest = nil
        noticeVisible = false
        dotVisible = false
    }

    #if DEBUG
    /// 截图用：直接摆出某个状态，不联网
    func applyForShots(release: ReleaseInfo, state: String) {
        available = release
        switch state {
        case "notice": noticeVisible = true
        case "dot": dotVisible = true
        case "sheet": sheetRelease = release
        case "checking": checking = true
        default: break
        }
    }
    #endif
}

/// 设置 › 通用里“上次检查”的写法（spec U7-02）：今天 / 昨天 + 时间，更早写日期
enum UpdateDateText {
    static func lastChecked(_ date: Date?, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let date else { return String(localized: "尚未检查") }
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar))   // 12 小时制带上、下午（v0.8.1 BF21）
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "今天 \(time)", comment: "上次检查时间；%@ 是时刻") }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) {
            return String(localized: "昨天 \(time)", comment: "上次检查时间；%@ 是时刻")
        }
        return day(date)
    }

    /// 发布日期（spec U3-07）：yyyy-MM-dd，中英文相同
    static func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
}
