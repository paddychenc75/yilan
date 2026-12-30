import AppKit
import OSLog
import SwiftUI

enum Log {
    static let app = Logger(subsystem: "com.yilan.viewer", category: "app")
}

@main
struct YilanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // 命令行参数里的文件路径默认会被 AppKit 当作“打开文件”事件，这时 SwiftUI 不创建主窗口；
        // 关掉这个行为，改由 applicationDidFinishLaunching 自己读参数
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO",
                                                  // 系统会往「显示」菜单末尾自动再加一个「进入全屏幕」（toggleFullScreen:），
                                                  // 和我们自己带 F 快捷键的那一项重复（设计稿 470 只有一个）：关掉系统自动加的
                                                  "NSFullScreenMenuItemEverywhere": false])
        // 要在显示任何文字之前：系统语言不是中文也不是英文时改用英文
        LanguageSettings.applyFallbackAtLaunch()
    }

    var body: some Scene {
        Window("一览", id: "main") {
            RootView()
                .tint(YilanColor.control)
                .frame(minWidth: 640, minHeight: 440)
        }
        .windowStyle(.hiddenTitleBar)
        // 单窗口场景默认会“记住”上次被关掉，导致下次启动没有窗口；每次启动都打开主窗口
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.presented)
        .defaultSize(width: 1280, height: 800)
        .windowResizability(.contentMinSize)
        .commands { AppCommands() }

        // 设置（⌘,）：设计稿 05 · 设置

    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// 访达“打开方式”、拖到程序坞图标、`open -a` 打开的文件
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        BrowserModel.shared.open(url)
    }

    func applicationWillTerminate(_ notification: Notification) {
        BrowserModel.shared.saveRecentCover()
        // 退出（关窗口也走这里）：记下停在哪一张并写盘（RM-01）
        BrowserModel.shared.saveFolderMemory()
        UpdateChecker.shared.stopPeriodicChecks()
    }

    /// 失去激活：记一次位置并写盘，一览被强制退出或崩溃时最多丢掉切走之后的那一段（技术方案第五部分 3.5）
    func applicationDidResignActive(_ notification: Notification) {
        BrowserModel.shared.saveFolderMemory()
    }

    /// 还有没写完的星级时先等一等（最多 3 秒，spec S-20）
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let movie = BrowserModel.shared.movieRequest, movie.writing {
            movie.cancelWriting()
            return .terminateCancel
        }
        // 相框已在主窗口内，⌘Q 也必须先处理草稿或中止导出。确认之后由用户再次退出。
        if let session = BrowserModel.shared.frameRequest?.session, session.dirty || session.step == .writing {
            BrowserModel.shared.frameBack()
            return .terminateCancel
        }
        // 批量操作进行中：等这一批做完再退（spec X3-08）
        if BrowserModel.shared.batchRunning {
            BrowserModel.shared.terminateAfterBatch = true
            return .terminateLater
        }
        guard BrowserModel.shared.pendingRatingWrites > 0 else { return .terminateNow }
        Task { @MainActor in
            await BrowserModel.shared.flushRatingWrites()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Perf.mark("didFinishLaunching")
        // 全程序唯一的按键监听（v0.8 第一部分 3.4），比菜单的快捷键和输入法都早
        KeyRouter.shared.install()
        // 设置 › 快捷键的录键框接在 KeyRouter 第 1 步（KC-25）
        ShortcutRecorder.shared.install()
        // 第一次运行（还没有位置记录的文件）：用 0.6 的最近打开垫底，升级后第一次启动仍回到上次那一张
        FolderMemory.shared.seedIfEmpty(from: RecentFolders.shared.folders)
        MemoryPressureMonitor.start()
        // 测试宿主不清理用户的缓存和上次保存旋转留下的副本。
        if !AppDefaults.isTestHost {
            Task.detached(priority: .background) {
                ThumbnailGenerator.prune()
                RotationLeftovers.removeStale()
            }
        }
        // 调试用：命令行参数里的路径（`Yilan.app/Contents/MacOS/Yilan /path/to/file`）
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if let path = args.first, FileManager.default.fileExists(atPath: path), !BrowserModel.shared.hasOpenedFolder {
            BrowserModel.shared.open(URL(fileURLWithPath: path))
        }
        // 从 v0.2 升级后第一次启动：说明快捷键变化（spec K-10）
        BrowserModel.shared.showUpgradeNoticeIfNeeded()
        // 更新检查：启动约 3 秒后在后台（spec U1-01，距上次自动检查不到 1 小时就不联网）；跑测试和截图时不联网
        let updater = UpdateChecker.shared
        updater.toast = { symbol, text, warning in
            BrowserModel.shared.showToast(symbol: symbol, text: text, tone: warning ? .warning : .normal, duration: 4)
        }
        if !AppDefaults.isTestHost && ShotHooks.update == nil && !CommandLine.arguments.contains(where: { $0.hasPrefix("--shot-") }) {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                // 这次启动已经有快捷键变化提示：新版本提醒顺延到下次启动（spec U2-03）
                await updater.launchCheck(deferNotice: BrowserModel.shared.upgradeNoticeShown)
                // 一直开着时每 6 小时在后台再查一次，只出 ⋯ 上的小点（F2-01）
                updater.startPeriodicChecks()
            }
        }
        // 访达“打开方式”的文件在这之前已经送到；稍等一下再决定要不要打开上次的文件夹
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            BrowserModel.shared.reopenLastFolderIfNeeded()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

/// 菜单栏：文件 / 显示 / 前往（设计稿 05 系统界面）
struct AppCommands: Commands {
    private var model: BrowserModel { BrowserModel.shared }
    private var updater: UpdateChecker { UpdateChecker.shared }

    /// 能改的动作现在写在菜单上的键（KC-137 至 KC-147）：读同一份按键数据，改了马上变；没有键不写（KC-136）
    private func key(_ a: ShortcutAction) -> KeyboardShortcut? {
        KeymapStore.shared.keymap.keyboardShortcut(for: a)
    }

    var body: some Commands {
        // 设置窗口由 AppKit 承载（见 SettingsWindow），菜单项自己接
        // 一览菜单：有新版本时第一项（spec U2-04）、关于下面的“检查更新…”（spec U6-01）
        CommandGroup(before: .appInfo) {
            if let release = updater.available, updater.dotVisible || updater.noticeVisible {
                Button(String(localized: "有新版本 v\(release.version)…", comment: "菜单：有新版本；%@ 是版本号")) { updater.showNotes() }
                    .disabled(model.frameRequest != nil)
                Divider()
            }
        }
        CommandGroup(after: .appInfo) {
            if UpdateChecker.isAvailable {
                Button("检查更新…") { Task { await updater.checkNow() } }
                    .disabled(updater.checking || model.frameRequest != nil)
            }
        }
        CommandGroup(replacing: .appSettings) {
            Button("设置…") { SettingsWindow.shared.show() }
                .keyboardShortcut(",", modifiers: .command)
        }
        CommandGroup(replacing: .newItem) {
            // 确认框、对话框开着，删除 / 撤销 / 保存进行中：灰（v0.8 RV-01）
            Button("打开…") { model.showOpenPanel() }
                .keyboardShortcut("o")
                .disabled(!model.canOpenFromOutside)
            Menu("打开最近使用") {
                let recents = model.recents.existing()
                ForEach(recents) { folder in
                    Button(folder.name) { model.open(folder.url) }
                }
                if model.frameRequest == nil {
                    if !recents.isEmpty { Divider() }
                    Button("清除菜单") { model.clearRecents() }
                        .disabled(recents.isEmpty)
                }
            }
            .disabled(!model.canOpenFromOutside)
        }
        // FR1-07：编辑时保留目录入口，撤销、剪切、拷贝、粘贴和全选交给系统文字编辑菜单。
        if model.frameRequest != nil {
            CommandGroup(before: .toolbar) { sidebarToggle }
        } else if model.movieRequest == nil {
            browsingCommands
        }
    }

    private var sidebarToggle: some View {
        Toggle(String(localized: "边栏", comment: "“显示”菜单：边栏的开关（SB-T01）"), isOn: Binding(
            get: { model.sidebarShown },
            set: { _ in model.toggleSidebar() }
        ))
        .keyboardShortcut(key(.sidebarToggle))
        .disabled(!model.canToggleSidebar)
    }

    @CommandsBuilder private var browsingCommands: some Commands {
        // 「文件」里针对文件的那一段（评星、在访达中显示 … 移到废纸篓）和右键菜单出自同一份清单（spec MB-01、MB-04、MB-11）
        CommandGroup(after: .newItem) {
            Divider()
            // 「文件 › 共享…」在窗口中间弹出（spec SH1-02）
            FileMenuCommandItems(items: model.fileMenu(.menuBarFile), openWith: { model.openWithItems(cached: true) }) { action in
                if action == .share { model.shareTargets(from: .windowCenter) } else { model.perform(action) }
            }
        }
        // 编辑 › 撤销“移到废纸篓”（⌘Z）。设置窗口在前时交给输入框自己撤销
        CommandGroup(replacing: .undoRedo) {
            Button(model.canUndo && model.mainWindowIsKey ? model.undoMenuTitle : String(localized: "撤销")) { model.undoFromMenu() }
                .keyboardShortcut("z")
                .disabled(model.mainWindowIsKey && !model.canUndo)
            Button("重做") { model.redoFromMenu() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(model.mainWindowIsKey)
        }
        // 编辑 › 拷贝、全选（spec MB-01、MB-02）：换掉系统默认的剪切 / 拷贝 / 粘贴 / 删除 / 全选一组。
        // 焦点在文字输入框里时照样是文字的拷贝和全选
        CommandGroup(replacing: .pasteboard) {
            Button(model.copyActsOnFiles ? model.menuTitle(.copy) : String(localized: "拷贝", comment: "菜单：把文件拷贝到剪贴板")) { model.copyFromMenu() }
                .keyboardShortcut("c")
                .disabled(model.copyActsOnFiles && model.selectionCount == 0)
            Divider()
            // 画廊视图里全选和取消全选置灰（spec MB-02）；焦点在文字上时交给文字
            Button("全选") { model.selectAllFromMenu() }
                .keyboardShortcut("a")
                .disabled(model.copyActsOnFiles && (!model.isGrid || model.visiblePickCount == 0))
            Button("取消全选") { model.cancelVisibleSelection() }
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(!model.copyActsOnFiles || !model.isGrid || (model.isPicking ? model.pickedVisibleCount == 0 : model.grid.selection.isEmpty))
        }
        CommandGroup(before: .toolbar) {
            // 两种视图：当前的打勾，G 只标在另一项上（spec MB-03）
            viewToggle("画廊视图", .gallery)
            viewToggle("图标视图", .grid)
            Divider()
            filterToggle("全部", .all, action: .typeAll)
            filterToggle("只看图片", .images, action: .typeImages)
            filterToggle("只看视频", .videos, action: .typeVideos)
            Divider()
            // 筛选（spec F-10）
            Button("筛选…") { model.toggleFilterPanel() }
                .keyboardShortcut(key(.filterPanel))
                .disabled(!model.hasOpenedFolder || model.allItems.isEmpty || model.menuViewChangeBlocked)
            // 连暂时不起作用的一起清，出「已清除筛选 · 恢复」（FL-85、FL-126）。⌥⌘F（MN-13）：主窗口里按键分发先认领，
            // 设置窗口在前时由这里执行
            Button("清除筛选") { model.clearFilterWithToast() }
                .keyboardShortcut(key(.filterClear))
                .disabled(!model.canClearFilter || model.menuViewChangeBlocked)
            // 排序方式 ▸（MN-14、ST-14）
            FileMenuCommandItems(items: model.viewMenuSortItems()) { model.perform($0) }
            Divider()
            // 数字键让给评星：⌘9 适应窗口、⌘0 实际大小、Z 切换（spec 4.2）
            // 图标视图里没有缩放图片这回事（spec MB-04）：这几项置灰，放大 / 缩小改成调缩略图大小
            Button("适应窗口") { model.zoom(.fit) }.keyboardShortcut(key(.zoomFit)).disabled(model.isGrid)
            Button("实际大小") { model.zoom(.actualSize) }.keyboardShortcut(key(.zoomActual)).disabled(model.isGrid)
            Button("切换适应窗口 / 实际大小") { model.zoom(.toggle) }.keyboardShortcut(key(.zoomToggle)).disabled(model.isGrid)
            Button(model.isGrid ? "放大缩略图" : "放大") { if model.isGrid { model.stepGridSize(larger: true) } else { model.zoom(.zoomIn) } }
                .keyboardShortcut(key(.zoomIn))
                .disabled(model.isGrid && model.gridSize == GridSize.allCases.last)
            Button(model.isGrid ? "缩小缩略图" : "缩小") { if model.isGrid { model.stepGridSize(larger: false) } else { model.zoom(.zoomOut) } }
                .keyboardShortcut(key(.zoomOut))
                .disabled(model.isGrid && model.gridSize == GridSize.allCases.first)
            // 临时查看 RAW / 回到 JPEG（v0.7 C17，MN-15、PR-226）：缩放一组的最后，不能用时是灰的
            FileMenuCommandItems(items: model.peekMenuItem(.menuBarView).map { [$0] } ?? []) { model.perform($0) }
            Divider()
            // 边栏（v0.8 MN-05、MN-06、SB-22）：带勾的开关，排在这一组第一行；键读“设置 › 快捷键”（GO-03、MN-14）
            sidebarToggle
            Toggle("缩略图栏", isOn: Binding(
                get: { model.effectiveStripVisible },
                set: { model.effectiveStripVisible = $0 }
            ))
            .keyboardShortcut(key(.viewStrip))
            .disabled(model.isGrid || model.menuViewChangeBlocked)
            Toggle("信息面板", isOn: Binding(
                get: { model.infoVisible },
                set: { model.setInfoVisible($0) }
            ))
            .keyboardShortcut(key(.info))
            .disabled(!model.canToggleInfoFromMenu)
            Divider()
            // 刷新（v0.8 MN-07、SB-116）：单独一组
            Button(String(localized: "刷新", comment: "“显示”菜单（SB-T02）")) { model.refresh() }
                .keyboardShortcut(key(.folderRefresh))
                .disabled(!model.canRefresh)
            Divider()
            // 铺满窗口 ⇧F、幻灯片播放 ⇧⌘F，和「进入全屏幕」同一组（MN-16、VX-46、SL-03）
            FileMenuCommandItems(items: model.viewMenuStageItems()) { model.perform($0) }
            Button(model.isFullScreen ? "退出全屏幕" : "进入全屏幕") { model.toggleFullScreen() }
                .keyboardShortcut(key(.fullScreen))
                .disabled(!model.mainWindowIsKey || model.pendingDelete != nil)
            Divider()
        }
        // 「帮助」菜单（MN-19）：系统的搜索框之外只有「快捷键 ?」一项；系统默认的「一览 帮助」换掉（它只会弹「没有帮助」）。
        // 「快捷键」是速查表（KH1）的入口，再选一次关掉（KH-12）。主窗口里按 ? 由按键分发先认领，这里的快捷键只是显示
        CommandGroup(replacing: .help) {
            Button("快捷键") { model.perform(.cheatSheet) }
                .keyboardShortcut(key(.cheatSheet))
                .disabled(!model.canToggleCheatSheet)
        }
        CommandMenu("前往") {
            // 欢迎页没有可切的（v0.8 MN-17）
            Group {
                // 写这四个动作现在的键，默认 ← → Home End，两个视图一样（v0.8 8.37 KO-15）；图标视图里没有选中时置灰（spec MB-06）
                Button("上一个") { model.goPrevious() }.keyboardShortcut(key(.goPrevious))
                    .disabled(model.isGrid && model.grid.selection.isEmpty)
                Button("下一个") { model.goNext() }.keyboardShortcut(key(.goNext))
                    .disabled(model.isGrid && model.grid.selection.isEmpty)
                Button("第一个") { model.goEdge(first: true) }.keyboardShortcut(key(.goFirst))
                Button("最后一个") { model.goEdge(first: false) }.keyboardShortcut(key(.goLast))
            }
            // 确认框、对话框开着，批量进行中：也灰（v0.8 RV-02，同 MN-33）
            .disabled(!model.hasOpenedFolder || model.menuViewChangeBlocked)
            // 换文件夹（v0.8 GO-01、MN-09、MN-10）：上一级、上一个 / 下一个文件夹；后退 / 前进单独一组（FT17）
            Divider()
            Button(String(localized: "上一级文件夹", comment: "“前往”菜单（GO-T01）")) { model.goEnclosingFolder() }
                .keyboardShortcut(key(.folderEnclosing))
                .disabled(!model.canGoEnclosing)
            Button(String(localized: "上一个文件夹", comment: "“前往”菜单（GO-T02）")) { model.goSiblingFolder(forward: false) }
                .keyboardShortcut(key(.folderPrevious))
                .disabled(!model.canGoSibling)
            Button(String(localized: "下一个文件夹", comment: "“前往”菜单（GO-T03）")) { model.goSiblingFolder(forward: true) }
                .keyboardShortcut(key(.folderNext))
                .disabled(!model.canGoSibling)
            // 后退 / 前进（FT17，GO-01、GO-39、MN-09 至 MN-11）：没做时连上面的分隔线都不出（GO-44）
            if BuildFeature.backForward.isBuilt {
                Divider()
                Button(String(localized: "后退", comment: "“前往”菜单（GO-T04）")) { model.goBack() }
                    .keyboardShortcut(key(.folderBack))
                    .disabled(!model.canGoBack)
                Button(String(localized: "前进", comment: "“前往”菜单（GO-T05）")) { model.goForward() }
                    .keyboardShortcut(key(.folderForward))
                    .disabled(!model.canGoForward)
            }
        }
    }

    /// 带勾选标记的类型菜单项（设计稿“菜单 · 显示”）
    @ViewBuilder
    private func viewToggle(_ title: LocalizedStringKey, _ mode: ViewMode) -> some View {
        let toggle = Toggle(title, isOn: Binding(get: { model.viewMode == mode }, set: { _ in model.setViewMode(mode) }))
            .disabled(!model.canSelectViewMode(mode) || !model.mainWindowIsKey)
        // 写的是“画廊视图 ↔ 图标视图”现在的键；没有键时两项都不写（KC-144）
        if model.viewMode == mode { toggle } else { toggle.keyboardShortcut(key(.viewToggleMode)) }
    }

    private func filterToggle(_ title: LocalizedStringKey, _ filter: MediaFilter, action: ShortcutAction) -> some View {
        Toggle(title, isOn: Binding(
            get: { model.filter == filter },
            set: { _ in model.setFilter(filter) }
        ))
        .keyboardShortcut(key(action))
        .disabled(!model.hasOpenedFolder || model.menuViewChangeBlocked)
    }
}

/// 把菜单清单画成菜单栏里的项目：普通项是带真快捷键的按钮，子菜单是 Menu（spec MB-01）
private struct FileMenuCommandItems: View {
    let items: [FileMenuItem]
    var openWith: () -> [FileMenuItem] = { [] }
    let perform: (FileAction) -> Void

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, entry in
            switch entry.kind {
            case .separator:
                Divider()
            case .header:
                // 「打开方式」分两段时的小标题：不能点（PR-172）
                Text(verbatim: entry.title)
            case .action(let action):
                if entry.mark == .all {
                    // 「文件 › 标签」里作用对象都有的打勾（MB-02）
                    Toggle(isOn: Binding(get: { true }, set: { _ in perform(action) })) { label(entry, action) }
                        .keyboardShortcut(entry.shortcut?.keyboardShortcut)
                        .disabled(!entry.enabled)
                } else {
                    Button { perform(action) } label: { label(entry, action) }
                        .keyboardShortcut(entry.shortcut?.keyboardShortcut)
                        .disabled(!entry.enabled)
                        .help(entry.help.map { Text(verbatim: $0) } ?? Text(verbatim: ""))
                }
            case .submenu(let children):
                Menu(entry.title) { FileMenuCommandItems(items: children, openWith: openWith, perform: perform) }
                    .disabled(!entry.enabled)
            case .openWithMenu:
                Menu(entry.title) { FileMenuCommandItems(items: entry.enabled ? openWith() : [], perform: perform) }
                    .disabled(!entry.enabled)
            case .tagRow:
                // 菜单栏里没有色点一排，用「标签」子菜单代替（spec MB-11）
                EmptyView()
            }
        }
    }
}

private extension FileMenuCommandItems {
    /// 菜单项的文字和图标：打开方式里的应用图标；标签子菜单里的色点（一部分有的在名字前加横线，MB-02）
    @ViewBuilder
    func label(_ entry: FileMenuItem, _ action: FileAction) -> some View {
        let title = entry.mark == .some ? "– " + entry.title : entry.title
        if let note = entry.note {
            // 名字后面的小灰字（v0.8 FV-83）：Text + Text，SwiftUI 自己转成 attributedTitle，右边的键照常（实验 X17 退路 ①）。
            // 空用名字最后一个字的字距撑开，和右键菜单一样（名字以”结尾时系统会吞掉后面的空格）
            Text(verbatim: String(title.dropLast())) + Text(verbatim: String(title.suffix(1))).kerning(ContextMenuPresenter.noteGap)
                + Text(verbatim: note).font(.system(size: 10.5)).foregroundColor(Color(nsColor: .tertiaryLabelColor))
        } else if let app = entry.appIcon {
            Label { Text(verbatim: title) } icon: { Image(nsImage: Self.icon(app)) }
        } else if case .tag(.color(let color)) = action {
            Label { Text(verbatim: title) } icon: { Image(nsImage: Self.dot(color)) }
        } else {
            Text(verbatim: title)
        }
    }

    static func dot(_ color: TagColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.nsColor.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }

    static func icon(_ app: URL) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: app.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}

// `MenuShortcut.keyboardShortcut`（换成 SwiftUI 的菜单快捷键）挪到了 Model/KeyStroke.swift，和右键菜单的转换放在一处（v0.8 第一部分 3.12）
