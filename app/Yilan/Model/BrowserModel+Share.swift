import AppKit
import UniformTypeIdentifiers

// 共享…（v0.6 SH1）和打开方式（OW1），技术方案 3.5。
// 弹共享选择器、问系统有哪些应用、用应用打开、选应用的面板都包在 FileHandOff 后面：
// 测试进程里自动换成假的，不会真的弹出共享面板或启动别的应用

/// 能打开某些文件的一个应用
struct AppChoice: Equatable, Sendable {
    let url: URL
    let name: String
    let isDefault: Bool
}

/// 共享选择器从哪里弹出（spec SH1-02）
enum ShareAnchor: Equatable {
    /// 右键菜单：在鼠标的位置
    case mouse
    /// 「文件」菜单：在窗口中间
    case windowCenter
}

/// 把文件交给系统或别的应用的几件事
@MainActor
protocol FileHandOff: AnyObject {
    /// 能打开这个文件的全部应用（系统给的顺序）
    func applications(toOpen url: URL) -> [URL]
    /// 这个文件的默认应用
    func defaultApplication(toOpen url: URL) -> URL?
    func displayName(ofApplication app: URL) -> String
    func icon(ofApplication app: URL) -> NSImage?
    /// 用这个应用打开（多选时一起交给它）；失败时回调错误
    func open(_ urls: [URL], with app: URL, completion: @escaping @MainActor (Error?) -> Void)
    /// 弹系统的共享选择器
    func share(_ urls: [URL], anchor: ShareAnchor, in window: NSWindow?)
    /// 选应用的面板：停在「应用程序」文件夹；取消时 nil
    func chooseApplication(message: String) -> URL?
    /// 在访达里选中这些文件（v0.7：合成的一项两个文件都选中，PR-81、PR-170）
    func reveal(_ urls: [URL])
}

/// 正式实现：系统接口
@MainActor
final class SystemFileHandOff: FileHandOff {
    func applications(toOpen url: URL) -> [URL] { NSWorkspace.shared.urlsForApplications(toOpen: url) }
    func defaultApplication(toOpen url: URL) -> URL? { NSWorkspace.shared.urlForApplication(toOpen: url) }

    func displayName(ofApplication app: URL) -> String {
        FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    func icon(ofApplication app: URL) -> NSImage? {
        let image = NSWorkspace.shared.icon(forFile: app.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }

    func open(_ urls: [URL], with app: URL, completion: @escaping @MainActor (Error?) -> Void) {
        // 不改这种文件的默认应用（spec OW1-05）
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            Task { @MainActor in completion(error) }
        }
    }

    /// 定位（实验 S1 待实机确认）：右键菜单关掉之后，在鼠标所在的点上放一个 1 × 1 的矩形，选择器从它下方弹出；
    /// 鼠标不在窗口里或「文件」菜单里点的，用窗口内容区的中心
    func share(_ urls: [URL], anchor: ShareAnchor, in window: NSWindow?) {
        guard let window, let view = window.contentView else { return }
        let picker = NSSharingServicePicker(items: urls)
        var point = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if anchor == .mouse {
            let inWindow = window.mouseLocationOutsideOfEventStream
            let local = view.convert(inWindow, from: nil)
            if view.bounds.contains(local) { point = local }
        }
        picker.show(relativeTo: NSRect(x: point.x, y: point.y, width: 1, height: 1), of: view, preferredEdge: .minY)
    }

    func chooseApplication(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = message
        panel.prompt = String(localized: "打开")
        return panel.runModal() == .OK ? panel.url : nil
    }

    func reveal(_ urls: [URL]) { NSWorkspace.shared.activateFileViewerSelecting(urls) }
}

/// 假实现：给固定的两个「应用」，记下调用，不弹任何东西、不启动任何应用
@MainActor
final class FakeFileHandOff: FileHandOff {
    nonisolated static let viewer = URL(fileURLWithPath: "/Applications/Fake Viewer.app")
    nonisolated static let editor = URL(fileURLWithPath: "/Applications/Fake Editor.app")

    /// 每个文件能用哪些应用；没写的文件用 [viewer, editor]
    var apps: [URL: [URL]] = [:]
    var defaults: [URL: URL] = [:]
    private(set) var shared: [(urls: [URL], anchor: ShareAnchor)] = []
    private(set) var opened: [(urls: [URL], app: URL)] = []
    var openError: Error?
    var chosen: URL?
    private(set) var panelMessages: [String] = []
    /// 每次「在访达中显示」选中的地址
    private(set) var revealed: [[URL]] = []

    func applications(toOpen url: URL) -> [URL] { apps[url] ?? [Self.viewer, Self.editor] }
    func defaultApplication(toOpen url: URL) -> URL? { defaults[url] ?? applications(toOpen: url).first }
    func displayName(ofApplication app: URL) -> String { app.deletingPathExtension().lastPathComponent }
    func icon(ofApplication app: URL) -> NSImage? { nil }

    func open(_ urls: [URL], with app: URL, completion: @escaping @MainActor (Error?) -> Void) {
        opened.append((urls, app))
        completion(openError)
    }

    func share(_ urls: [URL], anchor: ShareAnchor, in window: NSWindow?) { shared.append((urls, anchor)) }

    func chooseApplication(message: String) -> URL? {
        panelMessages.append(message)
        return chosen
    }

    func reveal(_ urls: [URL]) { revealed.append(urls) }

    static func makeDefault() -> FileHandOff {
        WallpaperService.underTests ? FakeFileHandOff() : SystemFileHandOff()
    }
}

/// 打开方式子菜单的应用列表（spec OW1-02、OW1-03）：
/// 多选时只列能打开全部文件的应用（顺序按第一个文件的）；全部文件的默认应用相同时才标默认，默认的排第一；不列一览自己
enum OpenWithList {
    static func make(perFile: [[URL]], defaults: [URL?], excluding own: URL?) -> [(url: URL, isDefault: Bool)] {
        guard let first = perFile.first else { return [] }
        let key = { (u: URL) in u.standardizedFileURL.path }
        let others = perFile.dropFirst().map { Set($0.map(key)) }
        var seen = Set<String>()
        let common = first.filter { app in
            let k = key(app)
            guard others.allSatisfy({ $0.contains(k) }), k != own.map(key), seen.insert(k).inserted else { return false }
            return true
        }
        let defaultKeys = Set(defaults.map { $0.map(key) ?? "" })
        let sharedDefault = defaultKeys.count == 1 && !(defaultKeys.first ?? "").isEmpty ? defaultKeys.first : nil
        let list = common.map { (url: $0, isDefault: key($0) == sharedDefault) }
        return list.filter(\.isDefault) + list.filter { !$0.isDefault }
    }
}

extension BrowserModel {
    /// 共享、打开方式作用于哪些文件：图标视图多选时全部选中的，否则当前这一张
    var handOffTargets: [MediaItem] {
        if isMultiSelection { return selectedItems }
        return current.map { [$0] } ?? []
    }

    /// 能不能共享 / 打开方式（spec SH1-04、OW1-08、MB-09）：有文件、文件都还在原处；没有确认框和批量操作
    var canShareOrOpen: Bool {
        let targets = handOffTargets
        guard !targets.isEmpty, pendingDelete == nil, !batchRunning, !batchModalOpen else { return false }
        return targets.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    /// 「打开方式」子菜单的内容（子菜单打开时才调用，spec OW1-02 至 OW1-04、设计稿 307）
    /// cached：菜单栏用，作用对象没变时用上次的结果；右键菜单每次打开子菜单都现查，顺便更新缓存
    func openWithItems(cached: Bool = false) -> [FileMenuItem] {
        let targets = handOffTargets
        // 单选一个 RAW + JPEG 的项：分两段（PR-171）；缓存的钥匙带上两个文件的地址
        let pair = targets.count == 1 ? grouping.group(for: targets[0]).flatMap { $0.kind == .rawPlusJPEG ? $0 : nil } : nil
        let urls = pair.map { [$0.shown.url, $0.other.url] } ?? targets.map(\.url)
        if cached, let hit = openWithCache, hit.urls == urls { return hit.items }
        let items = pair.map(makePairOpenWithItems) ?? makeOpenWithItems(urls)
        openWithCache = (urls, items)
        return items
    }

    /// RAW + JPEG 的「打开方式」（PR-171 至 PR-173）：上面一段「JPEG · 文件名」（配 HEIF 时写 HEIF），下面一段「RAW · 文件名」，
    /// 中间一条分隔线；每段各列能打开那个文件的应用，默认的排第一写「（默认）」，最后「其他…」；小标题不能点。
    /// 段里的应用带着这一段的文件（FileAction.openWith），选 RAW 段打开的就是 RAW
    private func makePairOpenWithItems(_ group: ItemGroup) -> [FileMenuItem] {
        let shownLabel = PairSummary.isHEIF(group.shown) ? "HEIF" : "JPEG"
        var items: [FileMenuItem] = []
        for (label, file) in [(shownLabel, group.shown), ("RAW", group.other)] {
            if !items.isEmpty { items.append(.separator) }
            items.append(FileMenuItem(kind: .header, title: "\(label) · \(file.name)", enabled: false))
            items += makeOpenWithItems([file.url]).map { item in
                var item = item
                switch item.action {
                case .openWithApp(let app): item.kind = .action(.openWith(app: app, file: file.url))
                case .openWithOther: item.kind = .action(.openWith(app: nil, file: file.url))
                default: break
                }
                return item
            }
        }
        return items
    }

    private func makeOpenWithItems(_ urls: [URL]) -> [FileMenuItem] {
        let handOff = self.handOff
        // 不列一览自己：按程序标识认（装在别处的一览、正在运行的这一份都算），再按位置认
        let own = Bundle.main.bundleIdentifier
        let choices = OpenWithList.make(perFile: urls.map { handOff.applications(toOpen: $0).filter { Bundle(url: $0)?.bundleIdentifier != own || own == nil } },
                                        defaults: urls.map { handOff.defaultApplication(toOpen: $0) },
                                        excluding: Bundle.main.bundleURL)
        var items: [FileMenuItem] = []
        if choices.isEmpty {
            items.append(FileMenuItem(kind: .action(.openWithOther), title: String(localized: "没有可用的应用", comment: "打开方式子菜单（TX-M15）"),
                                      enabled: false))
        }
        for choice in choices {
            let name = handOff.displayName(ofApplication: choice.url)
            // 右键菜单和菜单栏同一句：中文全角括号、英文半角（单独的键，免得被别处的同形字符串影响）
            let title = choice.isDefault
                ? String(format: String(localized: "openwith.default %@", defaultValue: "%@（默认）",
                                        comment: "打开方式子菜单里的默认应用（TX-M13）；%@ 是应用名"), name)
                : name
            items.append(FileMenuItem(kind: .action(.openWithApp(choice.url)), title: title, enabled: !urls.isEmpty, appIcon: choice.url))
            // 默认的那个和其余的之间一条分隔线（设计稿 307）
            if choice.isDefault, choices.count > 1 { items.append(.separator) }
        }
        items.append(.separator)
        items.append(FileMenuItem(kind: .action(.openWithOther), title: String(localized: "其他…", comment: "打开方式子菜单最后一项（TX-M14）"),
                                  enabled: !urls.isEmpty))
        return Self.tidy(items)
    }

    /// 共享（spec SH1-02、SH1-03、SH1-05）：原文件，不带 .xmp；不改文件、不出提示、不进撤销
    func shareTargets(from anchor: ShareAnchor) {
        guard canShareOrOpen else { return }
        handOff.share(handOffTargets.map(\.url), anchor: anchor, in: window)
    }

    /// 用选中的应用打开（spec OW1-05、OW1-07）
    func openTargets(with app: URL) {
        let urls = handOffTargets.map(\.url)
        guard !urls.isEmpty else { return }
        guard urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            openWithFailed(String(localized: "文件已经不在原处"))
            return
        }
        handOff.open(urls, with: app) { [weak self] error in
            guard let error else { return }
            self?.openWithFailed(error.localizedDescription)
        }
    }

    /// 「打开方式」分两段时某一段里选的应用（PR-173）：只打开这一段的那个文件；app 为 nil 是这一段的「其他…」
    func openFile(_ file: URL, with app: URL?) {
        guard FileManager.default.fileExists(atPath: file.path) else {
            openWithFailed(String(localized: "文件已经不在原处"))
            return
        }
        let chosen = app ?? handOff.chooseApplication(
            message: String(localized: "选择用来打开“\(file.lastPathComponent)”的应用", comment: "选择应用面板（TX-M16）；%@ 是文件名"))
        guard let chosen else { return }
        handOff.open([file], with: chosen) { [weak self] error in
            guard let error else { return }
            self?.openWithFailed(error.localizedDescription)
        }
    }

    /// 「在访达中显示」（右键菜单、「文件」菜单、信息面板底部、多选）：合成的一项两个文件都选中（PR-81、PR-170）。只读
    func revealInFinder(_ items: [MediaItem]) {
        let urls = items.flatMap { grouping.files(of: $0) }.map(\.url)
        guard !urls.isEmpty else { return }
        handOff.reveal(urls)
    }

    /// 当前这一项（大图视图、信息面板底部）
    func revealCurrentInFinder() {
        guard let current else { return }
        revealInFinder([current])
    }

    /// 「其他…」：选应用的面板，选了就用它打开，取消什么都不做（spec OW1-06）
    func chooseAppAndOpenTargets() {
        let targets = handOffTargets
        guard !targets.isEmpty else { return }
        let message = targets.count == 1
            ? String(localized: "选择用来打开“\(targets[0].name)”的应用", comment: "选择应用面板（TX-M16）；%@ 是文件名")
            : String(localized: "选择用来打开这 \(targets.count) 项的应用", comment: "选择应用面板，多选（TX-M17）；%lld 是数量")
        guard let app = handOff.chooseApplication(message: message) else { return }
        openTargets(with: app)
    }

    private func openWithFailed(_ reason: String) {
        showToast(symbol: "exclamationmark.triangle",
                  text: String(localized: "无法打开：\(reason)", comment: "%@ 是系统给出的错误说明"),
                  tone: .warning, solid: true, duration: 4)
    }
}
