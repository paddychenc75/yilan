import AppKit

/// 按截图参数（见 ShotHooks）在启动后摆出要截的状态。Release 版里什么都不做
@MainActor
enum ShotRunner {
    #if DEBUG
    /// 在图标视图里打开一张，量几个时间点（毫秒），再回到图标视图
    private static func measureGridOpen(_ item: MediaItem, model: BrowserModel) async {
        model.requestGridScroll(to: item.url)
        try? await Task.sleep(for: .milliseconds(500))
        // 主线程停顿：每 2 毫秒在主队列上打一个点，记最长的间隔
        var last = CACurrentMediaTime(), worstGap = 0.0, worstAnimGap = 0.0, began = Double.infinity
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(2))
        timer.setEventHandler {
            let now = CACurrentMediaTime()
            worstGap = max(worstGap, now - last)
            // 过渡动画那一段（打开后 0.45 秒内）的停顿单独记
            if now >= began, last - began < 0.45 { worstAnimGap = max(worstAnimGap, now - last) }
            last = now
        }
        timer.resume()
        let start = CACurrentMediaTime()
        began = start
        model.openFromGrid(item.url)
        let sync = (CACurrentMediaTime() - start) * 1000
        let animated = model.viewSwitch != nil
        var first: Double?, full: Double?, switched: Double?
        while CACurrentMediaTime() - start < 4 {
            let ms = (CACurrentMediaTime() - start) * 1000
            let mine = model.displayedItem == item
            if first == nil, mine, model.displayed != nil || model.failure != nil { first = ms }
            if full == nil, mine, model.failure != nil || (model.displayed.map { !$0.isPreview } ?? false) { full = ms }
            if switched == nil, model.viewSwitch == nil { switched = ms }
            if first != nil, full != nil, switched != nil { break }
            try? await Task.sleep(for: .milliseconds(1))
        }
        try? await Task.sleep(for: .milliseconds(300))
        timer.cancel()
        func f(_ v: Double?) -> String { v.map { String(format: "%.0f", $0) } ?? "-" }
        print("[perf] grid-open \(item.name): sync=\(f(sync)) first=\(f(first)) full=\(f(full)) overlayGone=\(f(switched)) animated=\(animated) worstMainGap=\(f(worstGap * 1000)) animGap=\(f(worstAnimGap * 1000))")
        fflush(stdout)
        model.returnToGrid()
        try? await Task.sleep(for: .milliseconds(700))
    }
    #endif

    static func run(model: BrowserModel) {
        #if DEBUG
        guard ShotHooks.openInfo || ShotHooks.deleteState != nil || ShotHooks.fullScreenState != nil || ShotHooks.fillState != nil
                || ShotHooks.dumpMenus
                || ShotHooks.windowSize != nil || ShotHooks.anyRatingShot || ShotHooks.view != nil || ShotHooks.contextMenu != nil
                || ShotHooks.folderSearch != nil || ShotHooks.round2Shot || ShotHooks.folderShot
        else { return }
        Task { @MainActor in
            // 等文件夹打开、当前文件显示出来（最多 40 秒：几万个文件的文件夹扫描要十几秒）
            for _ in 0..<400 where !model.hasOpenedFolder || (!model.isGrid && (model.current == nil || model.displayed == nil)) {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if let size = ShotHooks.windowSize, let window = model.window {
                window.setContentSize(size)
                try? await Task.sleep(for: .milliseconds(300))
            }
            if ShotHooks.fullScreenState != nil, let window = model.window, !window.styleMask.contains(.fullScreen) {
                window.toggleFullScreen(nil)
                try? await Task.sleep(for: .seconds(1.2))
            }
            if ShotHooks.stripHidden { model.stripVisible = false }
            // 铺满窗口和它的两种提示（v0.7 VX-36、VX-40）
            if let fill = ShotHooks.fillState {
                if !model.fillWindow { model.toggleFillWindow() }
                model.dismissFillHint()
                if fill == "first" { model.showFillHint(.first) }
                if fill == "restored" { model.showFillHint(.restored) }
            }
            if ShotHooks.view == "grid" {
                if let raw = ShotHooks.gridSize, let size = GridSize(rawValue: raw) { model.setGridSize(size) }
                model.setViewMode(.grid, remember: false)
                if ShotHooks.select == "all" {
                    model.selectAllInGrid()
                } else if ShotHooks.select == "none" {
                    model.deselectAllInGrid()
                } else if let picks = ShotHooks.select?.split(separator: ",").compactMap({ Int($0) }), !picks.isEmpty {
                    for (n, index) in picks.enumerated() where model.items.indices.contains(index) {
                        model.gridClick(model.items[index].url, command: n > 0, shift: false)
                    }
                    if let focus = model.grid.focus { model.requestGridScroll(to: focus) }
                    if ShotHooks.deleteState == "batch" { model.requestBatchDelete() }
                }
                // 量「停止」用：直接确认，3 秒后停止，打印从点停止到真正停下又多移走了多少
                if ShotHooks.deleteState == "batchstop" {
                    // 直接开始：程序在后台启动时不是当前窗口，走确认框那条路会被挡住
                    let targets = model.selectedItems
                    Task { await model.performBatchDelete(targets) }
                    try? await Task.sleep(for: .seconds(3))
                    let folder = model.folderURL!
                    func left() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: folder.path).count) ?? -1 }
                    let before = left(), t0 = Date()
                    model.stopBatch()
                    while model.batchRunning { try? await Task.sleep(for: .milliseconds(20)) }
                    print("[perf] stop: left before=\(before) after=\(left()) took=\(Int(Date().timeIntervalSince(t0) * 1000))ms")
                    fflush(stdout)
                }
                // 量「图标视图里双击打开」（v0.5.1 P1）：逐张打开再回去，打印到第一帧、到高清、过渡图拿掉、主线程最长停顿
                if CommandLine.arguments.contains("--perf-grid-open") {
                    try? await Task.sleep(for: .seconds(3))   // 等缩略图
                    for item in model.items {
                        await measureGridOpen(item, model: model)
                    }
                    print("[perf] grid open done")
                    fflush(stdout)
                    NSApp.terminate(nil)
                }
                // 量内存用：从头滚到尾，每 0.12 秒滚一行
                if CommandLine.arguments.contains("--perf-grid-scroll") {
                    for index in stride(from: 0, to: model.items.count, by: max(model.gridColumns, 1)) {
                        model.requestGridScroll(to: model.items[index].url)
                        try? await Task.sleep(for: .milliseconds(120))
                    }
                    try? await Task.sleep(for: .seconds(2))
                    print("[perf] grid scroll done")
                    fflush(stdout)
                }
            }
            if ShotHooks.openInfo { model.setInfoVisible(true) }
            // 截图时一览不在最前面，主窗口不是 key：直接摆出开着的样子
            if ShotHooks.cheatSheet { model.cheatSheetOpen = true }
            if let favorite = ShotHooks.favorite { await showFavorite(favorite, model: model) }
            // 右键菜单（v0.8 画板 534、536）：菜单弹出后会一直开着（系统的菜单循环），截完图按 Esc 关掉
            if let which = ShotHooks.contextMenu, let window = model.window {
                try? await Task.sleep(for: .milliseconds(800))
                // 边栏行的右键菜单（sidebar、sidebar:名字、slots）在文件末尾“第六部分 乙”一段里排（v0.8 第六部分第 0 步挪过去）；
                // 文件夹格子的（folder:名字）由“第六部分 甲”一段自己弹，这里不弹
                let menu: NSMenu? = switch which {
                case _ where isSidebarContextMenu(which): sidebarContextMenu(which, model: model)
                case _ where ShotHooks.contextMenuFolder != nil: nil
                // 画板 538：图标视图里选中几项的右键菜单；大图右键菜单里“评星 ›”的子菜单
                case "grid": ContextMenuPresenter.make(model.fileMenu(.gridItem), perform: { _ in })
                case "rating": ContextMenuPresenter.make(model.fileMenu(.single), perform: { _ in }).items.first { $0.submenu != nil && $0.title == String(localized: "评星") }?.submenu
                default: ContextMenuPresenter.make(model.fileMenu(.single), perform: { _ in })
                }
                if let menu {
                    let frame = window.frame
                    menu.popUp(positioning: nil, at: NSPoint(x: frame.minX + 300, y: frame.maxY - 120), in: nil)
                }
            }
            // 送到常用文件夹之后的提示条（v0.8 画板 535）、边栏设为常用文件夹之后的提示条（画板 536）：走真的流程
            if let sends = ShotHooks.favoriteSend { await sendFavorites(sends, model: model) }
            if let slot = ShotHooks.favoriteSet, let folder = model.folderURL, isTemporary(folder) {
                model.setFavoriteSlot(slot, folder: folder, knownWritable: nil)
            }
            // 拷贝文件名的提示条（v0.8 画板 529）：主窗口不是 key、菜单项是灰的，直接摆出提示条
            if let count = ShotHooks.copyNames { model.showCopiedNamesToast(count) }
            // 正在找上一个 / 下一个文件夹的提示（v0.8 画板 523）：真的找太快，直接摆出来
            if let way = ShotHooks.folderSearch { model.folderSearchChip = way != "prev" }
            // 边栏的键盘焦点（v0.8 画板 518、539 ④）：在文件末尾“第六部分 乙”一段里按（第 0 步挪过去）
            if let keys = ShotHooks.sidebarKeys { await pressSidebarKeys(keys, model: model) }
            // 新建文件夹的对话框（v0.8 画板 525、526）：主窗口不是 key、菜单项是灰的，直接摆出来
            if let state = ShotHooks.newFolder { await showNewFolder(state, model: model) }
            // 实况播放中（v0.7 C13）：等后台验明出标记，播到约 1.2 秒停住，标记停在「1.2 / 总长」
            if ShotHooks.live == "play" {
                for _ in 0..<100 where !model.showsLiveBadge { try? await Task.sleep(for: .milliseconds(100)) }
                model.toggleLivePhoto()
                for _ in 0..<100 where model.livePlayer.elapsed < 1.15 { try? await Task.sleep(for: .milliseconds(20)) }
                model.livePlayer.player?.pause()
            }
            // 临时查看 RAW（v0.7 C17）：等后台验明出「RAW + JPEG」，再切到 RAW
            if let peek = ShotHooks.peek, peek != "hover" {
                for _ in 0..<100 where !model.canPeekOther || model.displayed == nil { try? await Task.sleep(for: .milliseconds(100)) }
                if peek == "zoom" {
                    model.zoom(.actualSize)
                    try? await Task.sleep(for: .milliseconds(500))
                }
                model.togglePeekOther()
            }
            // 评星截图：只对 /tmp 下的测试副本写盘
            if let n = ShotHooks.rating, let item = model.current, isTemporary(item.url) {
                for _ in 0..<50 where !model.ratingsLoaded { try? await Task.sleep(for: .milliseconds(100)) }
                model.rateCurrent(n, fromKeyboard: true, invertAdvance: ShotHooks.shiftRate)
            }
            if ShotHooks.seedRatings, let first = model.current, isTemporary(first.url) {
                for _ in 0..<50 where !model.ratingsLoaded { try? await Task.sleep(for: .milliseconds(100)) }
                let pattern = [5, 4, 0, 3, 4, 2, 0, 5, 4, 3]
                for (i, item) in model.allItems.enumerated() where item.kind == .image {
                    model.setRating(pattern[i % pattern.count], for: item, old: model.ratings[item.url] ?? 0, recordUndo: false)
                }
                await model.ratingWriter.waitUntilIdle()
            }
            if let spec = ShotHooks.filterSpec {
                var f = BrowseFilter()
                for token in spec.split(separator: ",") {
                    if token.hasPrefix("t:"), let t = MediaFilter(rawValue: String(token.dropFirst(2))) { model.setFilter(t) }
                    if token == "ru" { f.rating.mode = .unrated }
                    if token.hasPrefix("r"), let n = Int(token.dropFirst()) { f.rating.mode = .stars(n) }
                    if token.hasPrefix("e"), let n = Int(token.dropFirst()) { f.rating.mode = .stars(n); f.rating.comparison = .exactly }
                    if token.hasPrefix("f:") {
                        f.format.selected = Set(token.dropFirst(2).split(separator: "+").compactMap { FormatGroup(rawValue: String($0)) })
                    }
                    let list = token.dropFirst(2).split(separator: "+").map(String.init)
                    if token.hasPrefix("b:") { f.focal.bands = Set(list.compactMap { Int($0).flatMap(FocalBand.init) }) }
                    if token.hasPrefix("o:") { f.orientation.selected = Set(list.compactMap { Int($0).flatMap(Orientation.init) }) }
                    if token.hasPrefix("c:") { f.camera.names = Set(list.map(CaptureName.key)) }
                    if token == "dn" { f.captureDay.none = true }
                    if token == "cn" { f.camera.none = true }
                    if token == "ln" { f.lens.none = true }
                    if token == "bn" { f.focal.none = true }
                    if token == "tn" { f.tags.noColorTag = true }   // v0.8 SP7「没有颜色标签」（画板 528）
                }
                model.setBrowseFilter(f)
                if spec.split(separator: ",").contains("dall") {
                    for _ in 0..<50 where !model.captureComplete { try? await Task.sleep(for: .milliseconds(100)) }
                    for day in (model.factsTable().available[.all]?.days ?? []) { model.toggleCaptureValue(.day(day)) }
                }
            }
            if ShotHooks.filterPanel { model.filterPanelOpen = true }
            if ShotHooks.filterClear {
                for _ in 0..<50 where !model.captureComplete { try? await Task.sleep(for: .milliseconds(100)) }
                model.clearFilterWithToast()
            }
            if ShotHooks.showStars { model.flash(nil) }
            if let state = ShotHooks.update { showUpdate(state, model: model) }
            switch ShotHooks.hint {
            case "shortcuts": model.enqueueHint(.shortcutsChanged)
            case "whatsnew": model.enqueueHint(.whatsNew)
            case "xmp": model.enqueueHint(.sidecarCreated("DSC_0812.xmp", isRaw: true))
            case "xmp-video": model.enqueueHint(.videoSidecarCreated("IMG_2036.mov.xmp"))
            default: break
            }
            switch ShotHooks.deleteState {
            case "confirm":
                model.settings.confirmBeforeDelete = true
                model.requestDelete()
            case "after":
                // 真的会移到废纸篓：只对 /tmp 下的测试副本生效
                if let item = model.current, isTemporary(item.url) {
                    await model.performDelete(item)
                }
            case "stranded", "strandedmove", "strandedlist", "leftovers":
                // v0.7 C8：放不回去的提示框、多项提示框。只摆出提示框，不动任何文件
                await showOpReport(ShotHooks.deleteState ?? "", model: model)
            default:
                break
            }
            if let state = ShotHooks.edit { await showEdit(state, model: model) }
            // v0.8 第二轮界面：三包各自在文件末尾自己那一段里摆（技术方案第五部分 8.1 第 5 条）
            await arrangeJia(model: model)
            await arrangeYi(model: model)
            await arrangeBing(model: model)
            // v0.8 第六部分：三包各自在文件末尾“第六部分”自己那一段里摆（技术方案 8.3、10.1 第 6 条）
            await arrangeGridFolders(model: model)
            await arrangeFlatSidebar(model: model)
            await arrangeVideoPager(model: model)
            if ShotHooks.dumpMenus {
                try? await Task.sleep(for: .milliseconds(300))
                // SwiftUI 的菜单在要打开时才按最新状态（改过的键等）更新：打印前先让每一层都更新一次，和用户点开时看到的一样
                if let menu = NSApp.mainMenu { refresh(menu) }
                if let menu = NSApp.mainMenu { print(describe(menu, depth: 0), terminator: "") }
                fflush(stdout)
            }
        }
        #endif
    }

    #if DEBUG
    /// 截图用：让菜单和所有子菜单按最新状态更新（相当于用户点开过）
    private static func refresh(_ menu: NSMenu) {
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
        for item in menu.items { if let sub = item.submenu { refresh(sub) } }
    }

    /// 截图用：按当前这一项摆出 C8 的提示框（文件都不动）
    private static func showOpReport(_ state: String, model: BrowserModel) async {
        guard let item = model.current ?? model.items.first else { return }
        let plan = await model.planUnits(for: [item], action: .trash)
        let files = plan.units.first?.files.map(\.item.url) ?? [item.url]
        let other = files.count > 1 ? files[1] : item.url
        let folder = item.url.deletingLastPathComponent()
        let target = folder.deletingLastPathComponent().appendingPathComponent("待修")
        switch state {
        case "stranded", "strandedmove":
            let away: StrandedUnit.Place = state == "stranded"
                ? .inTrash(URL(fileURLWithPath: "/tmp/trash").appendingPathComponent(item.name))
                : .inFolder(target.appendingPathComponent(item.name))
            let unit = StrandedUnit(shown: item, failedFile: other, reason: "",
                                    locations: [.init(file: item.url, place: away), .init(file: other, place: .inPlace)], problem: .noPermission)
            model.presentReports(model.strandedReports(state == "stranded" ? .trash : .move, [unit], plan: plan, folder: target))
        case "strandedlist":
            let units = model.items.prefix(7).map { shown in
                StrandedUnit(shown: shown, failedFile: shown.url, reason: "",
                             locations: [.init(file: shown.url, place: .inTrash(URL(fileURLWithPath: "/tmp/trash").appendingPathComponent(shown.name)))],
                             problem: .noPermission)
            }
            model.presentReports([.list(OpSummary.strandedList(.trash, Array(units)))])
        default:
            let copies = model.items.prefix(3).map { target.appendingPathComponent($0.name) }
            model.presentReports([.list(OpSummary.leftoverList(Array(copies)))])
        }
    }

    /// 截图用的假更新数据（格式和 docs/release-notes-template.md 一致）
    private static func showUpdate(_ state: String, model: BrowserModel) {
        let updater = UpdateChecker.shared
        let short = """
        ## 中文

        ### 改进

        - **大文件夹读星级更快**：文件夹里有 2000 张以上 RAW 时，星级在后台读取，首张图出现的时间不再受影响。

        ### 修复

        - **RAW 打星偶尔没有生成 `.xmp`**：以前在个别情况下评星后旁边没有出现同名小文件，现在每次评星都会写入。
        - **筛选时序号不对**：以前在筛选状态下删除当前照片，右上角的序号会错一位，现在序号和总数同步更新。

        ### 升级须知

        - **无需操作**：直接替换应用即可，设置和星级都会保留。
        - **遇到问题**：欢迎到 [GitHub 问题页](https://github.com/paddychenc75/yilan/issues) 告诉我们。

        ## English

        ### Improved

        - **Faster ratings in big folders**: with 2,000+ RAW files, ratings are now read in the background, so the first photo appears as quickly as before.

        ### Fixed

        - **RAW rating sometimes did not create an `.xmp`**: in rare cases no sidecar file appeared next to the photo; it is now written every time.
        - **Wrong counter while filtering**: deleting the current photo with a filter on left the counter off by one; position and total now update together.

        ### Upgrade notes

        - **Nothing to do**: just replace the app; settings and ratings are kept.
        - **Found a problem?** Tell us on the [GitHub issues page](https://github.com/paddychenc75/yilan/issues).

        ## 安装 / Install

        **系统要求**：macOS 26（Tahoe）或更高版本。
        """
        let long = short.replacingOccurrences(of: "### 改进", with: "### 新功能\n\n- **裁切**：按 C 进入裁切，拖动边框选出要保留的部分。\n- **保存旋转**：旋转后可以把方向写回文件。\n- **调整尺寸导出**：导出时可以选长边像素。\n\n### 改进\n\n- **筛选面板**：格式数量随星级实时变化。\n- **大文件夹**：切换筛选的结果在 0.3 秒内出现。\n- **信息面板**：RAW 的星级保存位置显示 `.xmp` 文件名。")
        let release = ReleaseInfo(version: state == "long" ? "0.4.0" : "0.3.1", tag: "v0.3.1", notes: state == "long" ? long : short,
                                  pageURL: URL(string: "https://github.com/paddychenc75/yilan/releases")!,
                                  published: ISO8601DateFormatter().date(from: "2026-11-24T08:00:00Z"))
        switch state {
        case "uptodate": model.showToast(symbol: "checkmark", text: String(localized: "已是最新版本（\(updater.current.display)）", comment: "手动检查更新：%@ 是当前版本号"), duration: 60)
        case "failed": model.showToast(symbol: "exclamationmark.triangle", text: String(localized: "无法检查更新，请检查网络。"), tone: .warning, duration: 60)
        case "long": updater.applyForShots(release: release, state: "sheet")
        default: updater.applyForShots(release: release, state: state)
        }
    }
    #endif

    #if DEBUG
    /// 编辑模式截图（设计稿 edit 02–10）
    private static func showEdit(_ state: String, model: BrowserModel) async {
        if state == "rotation" {
            model.rotate(1)
            try? await Task.sleep(for: .milliseconds(400))
            model.rotationMenuOpen = true
            return
        }
        // 等大图显示出来（RAW 不能编辑，spec C6-01）
        for _ in 0..<50 where !model.canEditCurrent { try? await Task.sleep(for: .milliseconds(100)) }
        model.enterEdit()
        guard let s = model.edit else { return }
        try? await Task.sleep(for: .milliseconds(400))
        if state == "rotated" { model.rotate(1) }
        if let name = ShotHooks.editRatio, let r = CropRatio(rawValue: name) { s.setRatio(r) }
        else if state == "ratio" { s.setRatio(.square) }
        if let c = ShotHooks.editCrop, c.count == 4 {
            let size = s.editedSize
            var rect = PixelRect(x: Int(c[0] * Double(size.width)), y: Int(c[1] * Double(size.height)),
                                 width: Int(c[2] * Double(size.width)), height: Int(c[3] * Double(size.height)))
            if let r = s.ratioValue { rect.height = Int((Double(rect.width) / r).rounded()) }
            s.crop = CropMath.clamp(rect, bounds: size)
        }
        if let p = ShotHooks.editResize, let scale = ResizeMath.scale(forPercent: p) { s.scale = scale }
        if let angle = ShotHooks.editAngle {
            s.straightenOpen = true
            s.straightening = ShotHooks.editAngleDragging
            s.setAngle(angle)
        }
        try? await Task.sleep(for: .milliseconds(300))
        switch state {
        case "ratio": s.ratioMenuOpen = true
        case "resize": s.resizeOpen = true
        case "savemenu": s.saveMenuOpen = true
        case "replace": s.confirmReplace = true
        case "failed": s.failure = .notWritable(folder: s.item.url.deletingLastPathComponent().lastPathComponent)
        case "saved":
            // 真的另存副本：只对 /tmp 下的测试副本
            if isTemporary(s.item.url) { model.saveEdit() }
        default: break
        }
    }

    /// 常用文件夹的确认框和提示条（v0.7 D4-1）。截图时主窗口不是 key、菜单项是灰的：直接摆出样子，文字走的是同一份代码
    private static func showFavorite(_ state: String, model: BrowserModel) async {
        let list = model.settings.favoriteFolders
        guard let first = list.first else { return }
        switch state {
        case "confirm", "copy":
            let mode: BatchTransfer.Mode = state == "copy" ? .copy : .move
            let targets = model.transferTargets
            let plan = await model.planUnits(for: targets, action: mode == .move ? .move : .copy)
            Task { _ = await model.askFavoriteConfirm(mode, folder: first, plan: plan, selectedCount: targets.count) }
        case "missing":
            model.showFavoriteMissingToast(list[list.count - 1], mode: .move)
        case "unset":
            model.showFavoriteUnsetToast(list.count)
        case "moved":
            guard let item = model.current, let target = first.url, isTemporary(item.url), isTemporary(target) else { return }
            await model.performTransfer(.move, [item], to: target, origin: .favorite)
        default: break
        }
    }
    #endif

    /// 按顺序按几次常用文件夹的键（画板 535）：和按 ⌥1–⌥3 走同一个入口，每次等上一次送完（含数「那里现在有 N 项」的半秒）。
    /// 只在当前文件夹是 /tmp 下的测试副本时做，免得在真的文件夹里建出“精修”
    private static func sendFavorites(_ indices: [Int], model: BrowserModel) async {
        guard let folder = model.folderURL, isTemporary(folder) else { return }
        if ShotHooks.favoriteNoCount { model.favoriteCounter = { _, _ in nil } }
        for index in indices {
            for _ in 0..<100 where model.favoriteSending || model.batchRunning { try? await Task.sleep(for: .milliseconds(50)) }
            model.sendToFavorite(index, source: .key)
            try? await Task.sleep(for: .milliseconds(200))
            for _ in 0..<200 where model.favoriteSending || model.batchRunning { try? await Task.sleep(for: .milliseconds(50)) }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    /// 新建文件夹对话框的各个状态（画板 525、526）
    private static func showNewFolder(_ state: String, model: BrowserModel) async {
        guard let folder = model.folderURL else { return }
        func waitProbe() async {
            for _ in 0..<100 where model.folderDialog?.probe == nil { try? await Task.sleep(for: .milliseconds(50)) }
        }
        switch state {
        case "failed":
            model.folderCreateFailure = BrowserModel.createFailure(
                .failed(.denied), name: "精修", parent: folder.deletingLastPathComponent().appendingPathComponent("客户"))
            return
        case "sel":
            let targets = model.transferTargets
            let plan = await model.planUnits(for: targets, action: .move)
            model.openFolderDialog(.withSelection(plan: plan, selectedCount: targets.count, targets: targets), parent: folder)
            return
        case "dup":
            if isTemporary(folder) { try? FileManager.default.createDirectory(at: folder.appendingPathComponent("精修"), withIntermediateDirectories: true) }
        default:
            break
        }
        model.openFolderDialog(.plain, parent: folder)
        await waitProbe()
        switch state {
        case "dup": model.setFolderDialogName("精修")
        case "slash": model.setFolderDialogName("精修/客户A")
        case "empty": model.setFolderDialogName("")
        case "readonly":
            // 只读的存储卡（设计稿 525 ⑤）：只换看到的结果，不碰磁盘
            model.folderDialog?.probe?.volumeReadOnly = true
            model.folderDialog?.volumeName = "EOS_DIGITAL"
            model.folderDialog?.placeName = "EOS_DIGITAL › DCIM"
        case "after":
            guard isTemporary(folder) else { return }
            model.setFolderDialogName("精修")
            model.submitFolderDialog()
        default:
            break
        }
    }

    private static func isTemporary(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        return path.hasPrefix("/tmp/") || path.hasPrefix("/private/tmp/")
    }

    private static func describe(_ menu: NSMenu, depth: Int) -> String {
        var out = ""
        for item in menu.items {
            let pad = String(repeating: "  ", count: depth)
            if item.isSeparatorItem {
                out += "\(pad)---\n"
                continue
            }
            var key = item.keyEquivalent
            if key == "\u{8}" || key == "\u{7F}" { key = "⌫" }
            let mods = item.keyEquivalentModifierMask
            var prefix = ""
            if !key.isEmpty {
                if mods.contains(.control) { prefix += "⌃" }
                if mods.contains(.option) { prefix += "⌥" }
                if mods.contains(.shift) { prefix += "⇧" }
                if mods.contains(.command) { prefix += "⌘" }
            }
            let shortcut = key.isEmpty ? "" : "  [\(prefix)\(key)]"
            out += "\(pad)\(item.title)\(shortcut)\(item.isEnabled ? "" : "  (disabled)")\(item.isHidden ? "  (hidden)" : "")\n"
            if let sub = item.submenu { out += describe(sub, depth: depth + 1) }
        }
        return out
    }

    /// `--shot-favorites-seed=` 启动时就换成这几个常用文件夹（v0.8 画板 534、536 的菜单和边栏子菜单要用；设置页另有一处在打开时换）。
    /// 只在给了单独的设置域时才写，免得写进本机的设置
    static func seedFavorites(model: BrowserModel) {
        #if DEBUG
        guard let seeded = ShotHooks.seededFavorites(),
              CommandLine.arguments.contains(where: { $0.hasPrefix("--defaults-suite=") }),
              seeded != model.settings.favoriteFolders else { return }
        model.settings.favoriteFolders = seeded
        #endif
    }

    /// 快捷键设置页的截图状态（`--shot-keys=`，v0.8 K5）。只在给了单独的设置域时才改按键数据，免得写进本机的设置
    static func keys() {
        #if DEBUG
        guard let state = ShotHooks.keys,
              CommandLine.arguments.contains(where: { $0.hasPrefix("--defaults-suite=") }) else { return }
        let store = KeymapStore.shared, layout = store.layout, recorder = ShortcutRecorder.shared
        var k = Keymap.standard
        if state == "conflict4" {
            // 画板 504 左：绿色标签之前加过 8（改过 1 个键），录“评 5 星”时按 ⌃4、点“仍然使用”
            k = k.assigning(.digit(8), to: .tagGreen, slot: .add, layout: layout)
        } else if state != "unset" {
            // 设计稿画板 502：小周改过 7 个键
            k = k.assigning(.char("p", 35), to: .rate5, slot: .replace(0), layout: layout)
            for (a, d) in [(ShortcutAction.tagRed, 6), (.tagYellow, 7), (.tagGreen, 8), (.tagBlue, 9)] {
                k = k.assigning(.digit(d), to: a, slot: .add, layout: layout)
            }
            k = k.assigning(.char("a", 0), to: .goPrevious, slot: .add, layout: layout)
            k = k.assigning(.char("d", 2), to: .goNext, slot: .add, layout: layout)
        } else {
            // 画板 509：快进 5 秒、拷贝路径没有键
            k.setKeys([], for: .videoForward5)
            k.setKeys([], for: .rateClear)
        }
        if state == "recording" || state == "rejected" || state == "warning" || state == "conflict" || state == "add" {
            k = k.restoring(.rate5, layout: layout)
        }
        store.apply(k)
        Task { @MainActor in
            // 等主窗口也出来、焦点定下来再录：设置窗口失去焦点会取消录键（KC-30），600 毫秒时偶尔还没定
            try? await Task.sleep(for: .milliseconds(2000))
            switch state {
            case "recording": recorder.start(.rate5, slot: .replace(0))
            case "add": recorder.start(.rate5, slot: .add)
            case "rejected":
                recorder.noticeDuration = .seconds(600)
                recorder.start(.rate5, slot: .replace(0))
                recorder.handle(stroke: .code(KeyCode.escape))
            case "warning":
                recorder.start(.rate5, slot: .replace(0))
                recorder.handle(stroke: .code(19, [.control]))
            case "conflict":
                recorder.start(.rate5, slot: .replace(0))
                recorder.handle(stroke: .char("r", 15))
            case "conflict4":
                recorder.start(.rate5, slot: .replace(0))
                recorder.handle(stroke: .code(21, [.control]))
                // ⌃4 在系统清单甲里，先出黄字；点“仍然使用”后才弹冲突框（KC-69）
                recorder.useAnyway()
            case "restore":
                var more = store.keymap
                more = more.assigning(.digit(5), to: .info, slot: .replace(0), layout: layout)
                store.apply(more)
                recorder.restore(.rate5)
            case "restoreall": recorder.askRestoreAll()
            default: break
            }
        }
        #endif
    }
}

// v0.8 第二轮界面的截图参数（ShotHooks 里“第二轮界面”一段）怎么摆。三包只在自己那一段里写，不改 run() 和别的包的那一段
#if DEBUG
// MARK: - 甲

extension ShotRunner {
    /// 甲：`--shot-sidebar-pref`、`--shot-sidebar=docked` 在 SidebarModel 建的时候就摆好（不写设置）；
    /// `--shot-sidebar-drop` 在边栏的行出现时摆（SidebarOutline）。这里摆 `--shot-sort`、`--shot-path-menu`
    static func arrangeJia(model: BrowserModel) async {
        // 排序改过（画板 548）：name-desc、name-asc、captureTime-desc、modified-asc 一类
        if let text = ShotHooks.sort {
            let parts = text.split(separator: "-").map(String.init)
            let key: SortKey = switch parts.first {
            case "captureTime", "taken": .captureTime
            case "modified": .modified
            default: .name
            }
            model.applySort(ItemSortOrder(key: key, ascending: parts.last != "desc"))
            try? await Task.sleep(for: .milliseconds(300))
        }
        // 路径菜单（画板 541）：dump 只打印菜单项和键；show 弹出来（系统菜单会一直开着，截完图按 Esc 关掉）
        if let mode = ShotHooks.pathMenu, let content = model.pathMenuContent {
            if mode == "dump" {
                print("[path-menu]\n" + PathMenu.describe(content))
                fflush(stdout)
            } else {
                try? await Task.sleep(for: .milliseconds(800))
                NotificationCenter.default.post(name: FolderTitleButton.shotOpenMenu, object: nil)
            }
        }
    }
}

// MARK: - 乙

extension ShotRunner {
    /// 乙：`--shot-zoom=1` 等当前图片出来后放大到 100%（画板 555）；`--shot-ambient=off` 不用摆，界面上直接读 ShotHooks.ambientOff
    static func arrangeYi(model: BrowserModel) async {
        guard ShotHooks.zoom != nil || ShotHooks.zoomInSteps != nil else { return }
        for _ in 0..<100 where model.displayed == nil { try? await Task.sleep(for: .milliseconds(100)) }
        if let steps = ShotHooks.zoomInSteps {
            for _ in 0..<steps {
                model.zoom(.zoomIn)
                try? await Task.sleep(for: .milliseconds(400))
            }
            return
        }
        // 现在只有 100% 一档（数值留给以后别的倍数）
        model.zoom(.actualSize)
        try? await Task.sleep(for: .milliseconds(500))
    }
}

// MARK: - 丙

extension ShotRunner {
    /// 丙：`--shot-error=unreadable`（画板 553）：跳到文件夹里第一个打不开的文件（0 字节、或名字里带 broken / unreadable 的
    /// 测试副本），让它真的解码失败，卡片和信息行都是程序自己的结果；找不到这样的文件时什么都不做
    static func arrangeBing(model: BrowserModel) async {
        guard ShotHooks.error == "unreadable", !model.isGrid else { return }
        let index = model.items.firstIndex { item in
            let name = item.name.lowercased()
            return item.fileSize == 0 || name.contains("broken") || name.contains("unreadable")
        }
        guard let index else { return }
        model.select(index)
        for _ in 0..<50 where model.failure == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }
}

// v0.8 第六部分（图标视图里的文件夹、边栏只有一层）的截图参数（ShotHooks 里“第六部分”一段）怎么摆。
// 甲、乙、丙只在下面自己那一段里写，不改 run() 和别人的那一段（技术方案 10.1 第 6 条、10.5）

// MARK: - 甲（第六部分：数据模型和图标视图）

extension ShotRunner {
    /// 甲：`--shot-grid-folders`、`--shot-select=folder:…`、`--shot-context-menu=folder:名字`、`--shot-drop=tile:名字`
    /// （画板 556 至 559、561、562、563）。要打开的文件夹照常写在参数里（带子文件夹的测试副本自己建在 /tmp 下）；
    /// `--shot-grid-folders=任意名字` 表示打开后用图标视图（不写设置）。只有子文件夹时本来就是图标视图（GF-65）
    static func arrangeGridFolders(model: BrowserModel) async {
        #if DEBUG
        guard ShotHooks.gridFolders != nil || ShotHooks.selectEntries != nil || ShotHooks.contextMenuFolder != nil
                || ShotHooks.dropTile != nil else { return }
        if !model.isGrid {
            if let raw = ShotHooks.gridSize, let size = GridSize(rawValue: raw) { model.setGridSize(size) }
            model.setViewMode(.grid, remember: false)
        }
        guard model.isGrid else { return }
        // 照片格子、文件夹格子按各自的序号选（画板 558）；第一项单选，后面的按 ⌘ 加上。没写时什么都不选（画板 556、557）
        if ShotHooks.selectEntries == nil, ShotHooks.select == nil { model.deselectAllInGrid() }
        if let picks = ShotHooks.selectEntries {
            for (n, pick) in picks.enumerated() {
                let url: URL? = switch pick {
                case .folder(let i): model.subfolders.indices.contains(i) ? model.subfolders[i].url : nil
                case .item(let i): model.items.indices.contains(i) ? model.items[i].url : nil
                }
                if let url { model.gridClick(url, command: n > 0, shift: false) }
            }
            if let focus = model.grid.focus { model.requestGridScroll(to: focus) }
        }
        func folder(named name: String) -> Subfolder? {
            model.subfolders.first { FolderDisplayName.name(of: $0.url) == name || $0.name == name }
        }
        // 照片拖到文件夹格子上停住（画板 561）：被拖的照片变淡、那一格高亮。鼠标带着的缩略图摆不出来
        if let name = ShotHooks.dropTile, let target = folder(named: name) {
            try? await Task.sleep(for: .milliseconds(600))
            model.gridDragging = Set(model.selectedItems.map(\.url))
            model.gridGeometry?.setDropTarget(target.url)
        }
        // 文件夹格子的右键菜单（画板 559）：菜单弹出后一直开着，截完图按 Esc 关掉
        if let name = ShotHooks.contextMenuFolder, let target = folder(named: name), let window = model.window {
            try? await Task.sleep(for: .milliseconds(800))
            model.prepareFolderContextMenu(target)
            let menu = GridCollection.Coordinator.folderMenu(model, target)
            let frame = window.frame
            menu.popUp(positioning: nil, at: NSPoint(x: frame.minX + 420, y: frame.maxY - 220), in: nil)
        }
        #endif
    }
}

// MARK: - 乙（第六部分：边栏一层）

extension ShotRunner {
    /// 乙：`--shot-sidebar-drop=folder-between:N` / `folder-below`（画板 560）：摆成有一个文件夹格子拖到个人收藏的这个落点，
    /// 边栏画出插入线（VP-54）。拖动图和旁边“1 初选 · 加入个人收藏”的说明归拖动源（甲的文件夹格子），这里不画
    static func arrangeFlatSidebar(model: BrowserModel) async {
        guard let drop = ShotHooks.sidebarFolderDrop else { return }
        try? await Task.sleep(for: .milliseconds(300))
        let count = model.sidebar.favorites.count
        model.sidebar.previewFavoriteInsertion = switch drop {
        case .between(let n): min(n, count)
        case .below: count
        }
    }

    /// `--shot-context-menu=sidebar|sidebar:名字|slots` 是不是边栏行的右键菜单（画板 534、536、521）
    static func isSidebarContextMenu(_ which: String) -> Bool {
        which == "sidebar" || which == "slots" || which.hasPrefix("sidebar:")
    }

    /// 边栏行的右键菜单（第 0 步从 run() 原样挪过来）：`sidebar:名字` 弹名字是这个的那一行（个人收藏里的项、存储卡，画板 521）；
    /// 不写名字是当前文件夹那一行；slots 是它的“设为常用文件夹 ›”子菜单
    static func sidebarContextMenu(_ which: String, model: BrowserModel) -> NSMenu? {
        let named = which.hasPrefix("sidebar:") ? String(which.dropFirst("sidebar:".count)) : nil
        let id = model.sidebar.list.rows().first { row in row.nodeID != nil && (named.map { row.name == $0 } ?? row.isCurrent) }?.nodeID
        // 右键的那一行外面一圈强调色细线（VP-55，画板 559 边栏行菜单）：菜单是直接弹的，不经过边栏，这里摆出来
        model.sidebar.menuTarget = id
        return switch which {
        case "slots": id.flatMap { SidebarPanel.contextMenu(model, $0).items.last?.submenu }
        default: id.map { SidebarPanel.contextMenu(model, $0) }
        }
    }

    /// `--shot-sidebar-keys=tab,down,down`（画板 518，第 0 步从 run() 原样挪过来）：后台截图收不到真按键，直接按这几个键；
    /// 停下后不自动打开。left / right 在一层边栏里什么都不做（SB-233）
    static func pressSidebarKeys(_ keys: [String], model: BrowserModel) async {
        model.sidebar.keyOpenDelay = .seconds(3600)
        try? await Task.sleep(for: .milliseconds(600))
        for key in keys {
            switch key {
            case "tab": _ = model.enterSidebarKeyboardFocus()
            case "up": _ = model.handleSidebarKey(KeyChord(.code(KeyCode.up)), isRepeat: false)
            case "down": _ = model.handleSidebarKey(KeyChord(.code(KeyCode.down)), isRepeat: false)
            case "left": _ = model.handleSidebarKey(KeyChord(.code(KeyCode.left)), isRepeat: false)
            case "right": _ = model.handleSidebarKey(KeyChord(.code(KeyCode.right)), isRepeat: false)
            case "return": _ = model.handleSidebarKey(KeyChord(.code(KeyCode.returnKey)), isRepeat: false)
            default: break
            }
        }
    }
}

// MARK: - 丙（第六部分：视频翻页键和评审小改）

extension ShotRunner {
    /// 丙：`--shot-video-pager=shown|hidden`（画板 552 和两个变体）：当前是视频时摆出翻页键和控制条一起显示 / 一起淡出的样子。
    /// shown：控制条和翻页键一直显示（相当于鼠标刚动过，截图时不让它到点淡出）；
    /// hidden：静音播放，等 2.5 秒没动、控制条和翻页键一起淡出（画板 552-video-docked-idle）。
    /// 停靠边栏用 `--shot-sidebar=docked`、收起缩略图栏用 `--shot-strip=hidden`。
    /// 另有 `--shot-path-menu-keys=cmd-up,ctrl-cmd-s`：路径菜单（`--shot-path-menu`）弹出来以后，往一览自己的事件队列里依次放这几个键
    /// （不动真的键盘），把每一步前后的文件夹、边栏、菜单开没开打印到标准输出（GO-92，画板 541）
    static func arrangeVideoPager(model: BrowserModel) async {
        if let keys = pathMenuKeys { await pressPathMenuKeys(keys, model: model) }
        guard let state = ShotHooks.videoPager, model.current?.kind == .video else { return }
        for _ in 0..<50 where !model.video.isActive { try? await Task.sleep(for: .milliseconds(100)) }
        switch state {
        case "hidden":
            if !model.video.isMuted { model.video.setMuted(true) }
            model.video.play()
            model.noteFloatingBarActivity()
            for _ in 0..<60 where model.floatingBarVisible { try? await Task.sleep(for: .milliseconds(100)) }
            // 同时开着信息面板（--shot-info）时截图钩子不让控制条到点淡出，这里直接收起，摆出画板 566-recommend-info-video-idle 的样子
            if model.floatingBarVisible && ShotHooks.keepsChrome {
                model.floatingBarVisible = false
            }
        default:
            model.noteFloatingBarActivity()
            // 截图要停在“刚动过”的样子：按住不让到点淡出
            model.setFloatingBarHold(.menu, true)
        }
    }

    /// `--shot-path-menu-keys=…` 的键（逗号分开）
    static let pathMenuKeys: [String]? = CommandLine.arguments.first { $0.hasPrefix("--shot-path-menu-keys=") }
        .map { $0.dropFirst("--shot-path-menu-keys=".count).split(separator: ",").map(String.init) }

    /// 等路径菜单弹出来，逐个放键，每个键后等 0.8 秒再打印状态。最后一个键之后菜单还开着就留着（截图用）。
    /// 菜单开着时系统在菜单的跟踪循环里，主线程上的 Task 不跑，所以用加在“所有模式”里的计时器一步一步做
    private static func pressPathMenuKeys(_ keys: [String], model: BrowserModel) async {
        PathMenuKeyDriver.shared = PathMenuKeyDriver(keys: keys, model: model)
    }

    /// `--shot-path-menu-keys` 的计时器和菜单开关的通知
    @MainActor final class PathMenuKeyDriver: NSObject {
        static var shared: PathMenuKeyDriver?
        let keys: [String]
        weak var model: BrowserModel?
        var menuOpen = false
        var index = -1
        var timer: Timer?

        init(keys: [String], model: BrowserModel) {
            self.keys = keys
            self.model = model
            super.init()
            NotificationCenter.default.addObserver(self, selector: #selector(began), name: NSMenu.didBeginTrackingNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(ended), name: NSMenu.didEndTrackingNotification, object: nil)
            let timer = Timer(timeInterval: 0.8, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }

        @objc private func began() { menuOpen = true }
        @objc private func ended() { menuOpen = false }

        private func report(_ step: String) {
            print("[path-menu-keys] \(step): menuOpen=\(menuOpen) folder=\(model?.folderURL?.lastPathComponent ?? "-") sidebarShown=\(model?.sidebarShown ?? false) "
                  + "rating=\(model?.currentRating ?? -1) strip=\(model?.stripVisible ?? false)")
            fflush(stdout)
        }

        @objc private func tick() {
            if index < 0 {
                guard menuOpen else { return }
                report("opened")
                index = 0
                return
            }
            if index > 0 { report(keys[index - 1]) }
            guard index < keys.count else {
                timer?.invalidate()
                NotificationCenter.default.removeObserver(self)
                return
            }
            if let window = model?.window, let (code, chars, flags) = ShotRunner.shotKey(keys[index]) {
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                    context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                                    isARepeat: false, keyCode: code) {
                        NSApp.postEvent(event, atStart: false)
                    }
                }
            }
            index += 1
        }
    }

    /// 键名 → 键码、字符、修饰键
    static func shotKey(_ name: String) -> (UInt16, String, NSEvent.ModifierFlags)? {
        let up = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!)), down = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        let arrow: NSEvent.ModifierFlags = [.numericPad, .function]
        return switch name {
        case "up": (126, up, arrow)
        case "down": (125, down, arrow)
        case "cmd-up": (126, up, arrow.union(.command))
        case "opt-cmd-up": (126, up, arrow.union([.option, .command]))
        case "opt-cmd-down": (125, down, arrow.union([.option, .command]))
        case "ctrl-cmd-s": (1, "s", [.control, .command])
        case "escape": (53, "\u{1b}", [])
        case "3": (20, "3", [])
        case "t": (17, "t", [])
        default: nil
        }
    }
}
#endif
