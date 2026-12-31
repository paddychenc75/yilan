import AppKit

/// 针对文件的操作（spec 第 2 节）。右键菜单、「⋯」菜单、菜单栏「文件」里同名的项目都从这里出，
/// 文字、先后顺序、可用与否只写一份（v0.5 spec M4-03、v0.6 spec MB-11）
enum FileAction: Hashable, Sendable {
    case reveal, copy, copyPath
    /// 拷贝文件名（v0.8 SP1）：只在菜单栏「文件」里「拷贝文件路径」下面（SP-18、MN-21），没做时不出现（SP-27）
    case copyFileNames
    case rotateLeft, rotateRight, toggleInfo
    /// RAW 导出为 JPEG（spec C6-03）
    case exportJPEG
    /// 复制到文件夹… / 移动到文件夹…（spec R9）
    case copyTo, moveTo
    case trash
    case open
    /// 「评星 ›」子菜单里的一项：1–5 星，0 = 清除星级（0.7 MN-02；v0.8 SP-36 右键菜单也有）
    case rate(Int)
    /// 设为桌面壁纸（WP1）
    case setWallpaper
    /// 共享…（SH1）
    case share
    /// 打开方式子菜单里的一个应用（OW1-05）
    case openWithApp(URL)
    /// 打开方式子菜单最后的「其他…」（OW1-06）
    case openWithOther
    /// 打上 / 去掉一个标签（TG2、TG8、TG9）：颜色按颜色号，无色按名字
    case tag(TagKey)
    /// 清除全部标签（TG8）
    case clearTags
    /// 「标签…」小面板（TG9）
    case tagsPanel
    /// 排序方式子菜单里的一项（v0.7 ST-13 至 ST-15）：改成这个排序
    case sort(ItemSortOrder)
    /// 改回默认排序方式（v0.7 ST-42）
    case resetSort
    /// 幻灯片播放 / 退出幻灯片（v0.7 SL-03 至 SL-08）
    case toggleSlideshow
    /// 铺满窗口 / 退出铺满窗口（v0.7 VX-46、VX-47）
    case toggleFill
    /// 「打开方式」分两段时某一段里的应用（v0.7 PR-171 至 PR-173）：用 app 打开 file；app 为 nil 是这一段的「其他…」
    case openWith(app: URL?, file: URL)
    /// 「只删除 RAW ／ JPEG ／ HEIF ／ 视频部分」（v0.7 PR-177、PR-178；执行在 C16）
    case trashOnly(PairPart)
    /// 多选的「只删除 RAW（N 个）」（v0.7 PR-191；执行在 C16）
    case trashOnlyRAWBatch
    /// 「临时查看 RAW ／ 回到 JPEG」（v0.7 PR-225；执行在 C17）
    case peekOther
    /// 保存、拷贝视频当前画面，默认 ⇧⌘S、⇧⌘C。保留大图右键和「⋯」入口。
    case saveFrame, copyFrame
    /// 相框编辑器按命中范围新建副本，视频先选帧。和直接存、拷当前画面是三个独立动作。
    case addFrame
    /// 「帮助 › 快捷键」：开 / 关快捷键速查（v0.7 KH-01、KH-12）
    case cheatSheet
    /// 移动到 / 复制到第几个常用文件夹（v0.7 TF1，从 0 数；MN-03）
    case moveToFavorite(Int), copyToFavorite(Int)
    /// 边栏右键菜单“设为常用文件夹 ›”里的第几个（从 0 数）设成这个文件夹（v0.8 SP9、FV-91）
    case setFavoriteSlot(Int, URL)
    /// “文件 › 新建文件夹…”“用所选项新建文件夹…”（v0.8 NF-01、MN-01、FT21、FT23）：只在菜单栏「文件」里，右键菜单里没有（MN-21）
    case newFolder, newFolderWithSelection
}

/// 合成的一项里的哪一个文件（「只删除 …」用）
enum PairPart: Hashable, Sendable {
    /// RAW + JPEG 的 RAW
    case raw
    /// RAW + JPEG 的 JPEG / HEIF（显示的那个）
    case shownImage
    /// 实况照片的小视频
    case video
}

/// 色点一排里的一个点（TG2）：颜色号 1–7、作用对象有没有这个标签
struct TagDotState: Equatable, Sendable {
    enum Mark: Equatable, Sendable { case none, all, some }
    var color: TagColor
    var mark: Mark = .none
    var enabled = true
    /// 显示名（悬停时下一行写「添加标签“红色”」用）
    var name = ""
}

/// 菜单里的一行
struct FileMenuItem: Equatable, Sendable {
    indirect enum Kind: Equatable, Sendable {
        case action(FileAction)
        case separator
        /// 子菜单：「打开方式」、菜单栏的「评星」「标签」（spec MB-01、MB-02）
        case submenu([FileMenuItem])
        /// 一排七个色点（只在右键菜单里，TG2；菜单栏用「标签」子菜单）
        case tagRow([TagDotState])
        /// 「打开方式」子菜单：内容在子菜单打开时才问系统（OW1，技术方案 5.3），见 BrowserModel.openWithItems()
        case openWithMenu
        /// 不能点的小标题（v0.7「打开方式」分两段时每段上面那一行，PR-171、PR-172）
        case header
    }

    /// 按住 ⌥ 时替换成的那一项（spec CM-02：「拷贝」变「拷贝文件路径」）
    struct Alternate: Equatable, Sendable {
        var action: FileAction
        var title: String
        var shortcut: MenuShortcut?
    }

    var kind: Kind
    var title = ""
    /// 右边显示的快捷键。右键菜单里只是文字，不通过菜单注册，免得按一次执行两次；菜单栏里是真的快捷键
    var shortcut: MenuShortcut? = nil
    var enabled = true
    /// 打勾（全都有）、横线（一部分有）：菜单栏「文件 › 标签」子菜单（MB-02）
    var mark: TagDotState.Mark? = nil
    /// 悬停提示（置灰的原因，例如受保护）
    var help: String? = nil
    /// 菜单项前面画这个应用的图标（打开方式子菜单）
    var appIcon: URL? = nil
    var alternate: Alternate? = nil
    /// 名字后面的小灰字（v0.8 FV-83、FV-89）：常用文件夹一组的“当前文件夹里”、边栏子菜单的“现在是……”。
    /// 右键菜单用 attributedTitle 画（10.5 号、tertiaryLabel 色），菜单栏用 Text + Text（实验 X17）
    var note: String? = nil

    static let separator = FileMenuItem(kind: .separator)

    var action: FileAction? {
        if case .action(let a) = kind { return a }
        return nil
    }

    var isSeparator: Bool { kind == .separator }

    var submenu: [FileMenuItem]? {
        if case .submenu(let items) = kind { return items }
        return nil
    }
}

/// 菜单项右边显示的快捷键
struct MenuShortcut: Equatable, Sendable {
    var key: String
    var command = false
    var shift = false
    var option = false
    var control = false

    static let delete = MenuShortcut(key: "\u{8}")

    var modifierMask: NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if command { m.insert(.command) }
        if shift { m.insert(.shift) }
        if option { m.insert(.option) }
        if control { m.insert(.control) }
        return m
    }
}

/// 菜单出现在哪里
enum FileMenuContext: Equatable, Sendable {
    /// 画廊视图里对着当前这一张：大图上、缩略图栏里点右键（spec CM-01）
    case single
    /// 右上角「⋯」（spec CM-17：这一版不变）
    case more
    /// 图标视图里对着选中的文件点右键：一张时是「图标视图单张菜单」，多张时是「多选菜单」（spec CM-08、CM-09）
    case gridItem
    /// 菜单栏「文件」里针对文件的那一段（「打开…」「打开最近使用」之后，spec MB-01、MB-04）
    case menuBarFile
    /// 菜单栏「显示」（v0.7 D3-1 拼菜单总表时用；C15 先给「临时查看 RAW」一项，PR-225、PR-226）
    case menuBarView
}

extension BrowserModel {
    /// FR1：单张核片遵从实际查看的配对资源，网格按可见顺序保留混选中的待跳过项。
    var frameTargets: [MediaItem] {
        isGrid ? selectedItems : stageItem.map { [$0] } ?? []
    }

    var frameActionTitle: String? { frameActionTitle(for: frameTargets) }

    func frameActionTitle(for targets: [MediaItem]) -> String? {
        guard frameRequest == nil, canSwitchView, slideshow == nil,
              isGrid || (failure == nil && !peekLoading) else { return nil }
        if targets.contains(where: { $0.format == .standard || $0.format == .raw }) {
            return String(localized: "加相框")
        }
        return targets.contains(where: { $0.kind == .video }) ? String(localized: "选帧加框") : nil
    }

    private var addFrameItems: [FileMenuItem] {
        guard let title = frameActionTitle else { return [] }
        let label = isMultiSelection ? String(localized: "\(title) · \(selectionCount) 项") : title
        return [FileMenuItem(kind: .action(.addFrame), title: label)]
    }

    /// 菜单展示期间文件可能被移动、替换或隐藏。早先的动作不能落到后来才选中的文件上。
    func performGridContextAction(_ action: FileAction, target: MediaItem, selection: Set<URL>) {
        guard isGrid, canShowGridMenu, frameRequest == nil, grid.selection == selection, items.contains(target) else { return }
        // 右键指定起点，保留启动前的真实勾选、滚动位置和焦点供退出放映时还原。
        if action == .toggleSlideshow {
            startPresentation(photosOnly: false, gridTarget: target)
            return
        }
        // 此处来自明确的网格右键，边栏若仍有键盘焦点也不能截走「在访达中显示」。
        if action == .reveal {
            if selection.contains(target.url) { revealGridSelection() } else { revealInFinder([target]) }
            return
        }
        if action == .toggleInfo {
            if !selection.contains(target.url) {
                if infoVisible && gridInfoTarget == target { setInfoVisible(false) }
                else { showGridInfo(for: target) }
            } else if gridInfoTarget != nil {
                gridInfoTarget = nil
                refreshInfo()
            } else {
                toggleInfo()
            }
            return
        }
        if !selection.contains(target.url) {
            if action == .addFrame {
                requestFrames([target])
                return
            }
            if action == .tagsPanel {
                openGridTagsPanel(for: target)
                return
            }
            // 其余命令在同步分发时就能确定作用对象。不能用普通单击替换原勾选，
            // 否则取消系统选择器也会丢失整批选片。
            withGridMenuTarget(target) { perform(action) }
            return
        }
        perform(action)
    }

    /// 菜单、右键菜单上写的键：这个动作排在前面的键，小键盘的跳过，没有返回 nil（KC-137 至 KC-142）。
    /// 读这个模型的按键数据（程序里就是 `KeymapStore.shared`，和 `MenuShortcut.for` 一样）
    func menuShortcut(_ a: ShortcutAction) -> MenuShortcut? {
        keymapStore.keymap.menuKey(for: a)?.menuShortcut
    }

    /// 这个场合的菜单清单：写出全部项目，再统一整理分隔线（spec CM-16）
    func fileMenu(_ context: FileMenuContext) -> [FileMenuItem] {
        guard context == .menuBarFile else { return Self.tidy(fileMenuDescription(context)) }
        // 「用所选项新建文件夹…」写明了是所选项，不跟信息卡
        let folders = newFolderMenuItems()
        return Self.tidy(folders + [.separator] + describingMenuBar { fileMenuDescription(context) })
    }

    /// 菜单栏「打开方式」子菜单的内容，作用对象和那一项一样
    func menuBarOpenWithItems() -> [FileMenuItem] {
        describingMenuBar { openWithItems(cached: true) }
    }

    /// 去掉多余的分隔线：不连续出现、不在首尾（spec CM-16）；子菜单里同样处理
    static func tidy(_ items: [FileMenuItem]) -> [FileMenuItem] {
        var result: [FileMenuItem] = []
        for var item in items {
            if case .submenu(let children) = item.kind { item.kind = .submenu(tidy(children)) }
            if item.isSeparator, result.isEmpty || result.last?.isSeparator == true { continue }
            result.append(item)
        }
        while result.last?.isSeparator == true { result.removeLast() }
        return result
    }

    /// 全部项目的清单（还没整理分隔线，spec CM-01、CM-08、CM-09、MB-01）
    func fileMenuDescription(_ context: FileMenuContext) -> [FileMenuItem] {
        // 「显示」菜单由 YilanApp 单独构建，不依赖选中项。
        guard context != .menuBarView else { return [] }
        // 图标视图里作用于选中的文件（spec M4-02）：多选时文字带数量，没有选中时置灰
        // 只数选中的照片，文件夹格子不算（GF-64）
        let count = selectionCount
        let multi = count > 1
        let hasFile = multi || current != nil
        // “在访达中显示”：选中里有文件夹格子时也能用，文件夹和照片一起显示（GF-61）
        let canReveal = hasFile || selectedFolderCount > 0
        let copyTitle = multi ? String(localized: "拷贝 \(count) 项", comment: "菜单：拷贝多个文件；%lld 是数量") : String(localized: "拷贝", comment: "菜单：把文件拷贝到剪贴板")
        let pathTitle = multi ? String(localized: "拷贝 \(count) 个文件路径", comment: "菜单；%lld 是数量") : String(localized: "拷贝文件路径")
        let trashTitle = multi ? String(localized: "将 \(count) 项移到废纸篓", comment: "菜单；%lld 是数量") : String(localized: "移到废纸篓")
        let canTrash = multi ? canBatchDelete : canDelete
        let item = { (action: FileAction, title: String, shortcut: MenuShortcut?, enabled: Bool) in
            FileMenuItem(kind: .action(action), title: title, shortcut: shortcut, enabled: enabled)
        }
        // 当前是 RAW（完整解码的和相机预览图状态的都算）：有「导出为 JPEG」（spec CM-03）
        let rawTarget = !multi && current?.format == .raw

        // 顶栏会随浏览状态刷新。「⋯」不含共享、移动或标记，避免为它逐项查文件和标签。
        if context == .more {
            // 这一版不变（spec CM-17）：「拷贝文件路径」仍单独一行，不显示快捷键；导出在「移到废纸篓」之前
            var items = [
                item(.reveal, String(localized: "在访达中显示"), nil, canReveal),
                item(.copy, copyTitle, nil, hasFile),
                item(.copyPath, pathTitle, nil, hasFile),
                .separator,
            ]
            if rawTarget { items.append(item(.exportJPEG, String(localized: "导出为 JPEG"), nil, canExportCurrent)) }
            // v0.7 VT-32：视频时这两项单独一组，排在「移到废纸篓」上面；其余各项和 0.6 相同
            let frame = frameMenuItems(.more)
            if !frame.isEmpty { items += [.separator] + frame + [.separator] }
            return items + [
                item(.trash, trashTitle, nil, canTrash),
                .separator,
                item(.open, String(localized: "打开…"), nil, true),
                // v0.8.1 KE2：一直都有；窗口窄、标题栏放不下键盘按钮时从这里打开
                item(.cheatSheet, String(localized: "快捷键"), nil, true),
            ]
        }

        let revealKey = MenuShortcut(key: "r", command: true, shift: true)
        // 能改的动作写现在的键（KC-137、KC-139）；⇧⌘R、⌘C 不能改，照写
        let pathKey = menuShortcut(.copyPath)
        // ② 拿去用：设为桌面壁纸、共享…、打开方式（spec CM-01、WP1、SH1、OW1）
        let canHandOff = canShareOrOpen
        let useGroup: [FileMenuItem] = [
            // 置灰：多选、没有选中、视频、出错卡片、正在设这一张（spec WP1-03）
            item(.setWallpaper, String(localized: "设为桌面壁纸"), nil, canSetWallpaper),
            // 置灰：没有文件、图标视图没有选中、文件已经不在原处（spec SH1-04、OW1-08）
            item(.share, String(localized: "共享…"), nil, canHandOff),
            FileMenuItem(kind: .openWithMenu, title: String(localized: "打开方式"), enabled: canHandOff),
            .separator,
        ]
        // 复制 / 移动到文件夹（spec R9-01、CM-01）
        // 「移动到文件夹…」：只选了受保护的时置灰，悬停写原因（LK8-02）；复制照常（LK8-03）
        let copyEnabled = canTransfer
        let moveEnabled = canMove
        let transferGroup: [FileMenuItem] = [
            item(.copyTo, String(localized: "复制到文件夹…"), nil, copyEnabled),
            FileMenuItem(kind: .action(.moveTo), title: String(localized: "移动到文件夹…"), enabled: moveEnabled,
                         help: copyEnabled && !moveEnabled ? moveProtectedHint : nil),
            .separator,
        ]
        if context == .menuBarFile {
            return menuBarFileItems(hasFile: hasFile, canReveal: canReveal, pathTitle: pathTitle, trashTitle: trashTitle, canTrash: canTrash,
                                    revealKey: revealKey, pathKey: pathKey, useGroup: useGroup, transferGroup: transferGroup)
        }

        // 标记：评星 ›、色点一排、标签…（spec CM-01、TG2、TG9；v0.8 SP-36、MN-19、MN-20：评星在色点一排上面）
        let tagEnabled = canEditTags
        let tagHelp = tagTargetsAllProtected ? Self.protectedTagHint : nil
        let markGroup: [FileMenuItem] = [
            ratingMenuItem(context),
            FileMenuItem(kind: .tagRow(tagDotStates), enabled: tagEnabled,
                         help: tagHelp),
            FileMenuItem(kind: .action(.tagsPanel), title: String(localized: "标签…"), enabled: tagEnabled,
                         help: tagHelp),
            .separator,
        ]

        let showingTarget = infoVisible && (context != .gridItem || temporaryGridMenuTarget == gridInfoTarget)
        let infoTitle = showingTarget ? String(localized: "隐藏信息") : String(localized: "显示信息")
        var exportItem: FileMenuItem { item(.exportJPEG, String(localized: "导出为 JPEG"), menuShortcut(.exportJPEG), canExportCurrent) }

        // ① 拷贝组：按住 ⌥ 时「拷贝」变「拷贝文件路径」（spec CM-02）
        var copy = item(.copy, copyTitle, MenuShortcut(key: "c", command: true), hasFile)
        copy.alternate = .init(action: .copyPath, title: pathTitle, shortcut: pathKey)
        if context == .single {
            // 出错卡片上不能旋转（spec CM-06）；视频、GIF 可以旋转（spec CM-04、CM-05）
            let canRotate = hasFile && failure == nil
            return [item(.reveal, String(localized: "在访达中显示"), revealKey, hasFile), copy, .separator]
                + useGroup
                + [
                    item(.rotateLeft, String(localized: "向左旋转"), menuShortcut(.rotateLeft), canRotate),
                    item(.rotateRight, String(localized: "向右旋转"), menuShortcut(.rotateRight), canRotate),
                ]
                + addFrameItems
                + (rawTarget ? [exportItem] : [])
                // v0.7 C17：RAW + JPEG 的一项在「显示信息」上面多「临时查看 RAW / 回到 JPEG」（MN-23、PR-225）；别的项没有（MN-39）
                + (peekMenuItem(.single).map { [$0] } ?? [])
                + [item(.toggleInfo, infoTitle, menuShortcut(.info), hasFile)]
                // v0.7 MN-20、VX-47、SL-05：「显示信息」下面是「铺满窗口 ⇧F」「幻灯片播放 ⇧⌘F」，和旋转同一组
                + fillMenuItems(.single) + [slideshowMenuItem(), .separator]
                // v0.7 VT-31、MN-22：视频时「把当前画面存为图片」「拷贝当前画面」单独一组（缩略图栏里别的视频上没有，VT-33）
                + frameMenuItems(.single) + [.separator]
                + transferGroup
                // v0.7 D4-1：常用文件夹一组单独成组，在色点一排上面（MN-03、MN-20）；没设时没有这一组（MN-04）
                + favoriteMenuItems(.single) + [.separator]
                + markGroup
                + [item(.trash, String(localized: "移到废纸篓"), menuShortcut(.trash), canDelete)]
                // 「移到废纸篓」下面紧接「只删除 …」，中间没有分隔线；不是合成的项时没有（MN-23、MN-24、MN-39，PR-276）
                + trashOnlyMenuItems(.single)
        }

        // 图标视图的右键菜单
        var items = [item(.reveal, String(localized: "在访达中显示"), revealKey, canReveal), copy, .separator] + useGroup
        items += addFrameItems
        if multi { items.append(.separator) }
        // 没有旋转（spec V4a）；多选菜单也没有「显示信息」。RAW 时「导出为 JPEG」在「显示信息」之前（spec CM-08、CM-09）
        // v0.7 MN-26、SL-06：单张时「显示信息」下面是「幻灯片播放 ⇧⌘F」（没有铺满窗口）；多选没有（SL-07、MN-27）
        if !multi {
            if rawTarget { items.append(exportItem) }
            items += [item(.toggleInfo, infoTitle, menuShortcut(.info), hasFile), slideshowMenuItem(), .separator]
        }
        // transferGroup 后面是常用文件夹一组（D4-1，MN-26、MN-27；多选时写法不变，MN-29）。
        // 最后是「只删除 …」：单张同大图（MN-26），多选是「只删除 RAW（N 个）」（MN-27、MN-28）
        return items + transferGroup + favoriteMenuItems(.gridItem) + [.separator] + markGroup + [item(.trash, trashTitle, menuShortcut(.trash), canTrash)]
            + trashOnlyMenuItems(.gridItem)
    }

    /// 菜单栏「文件」里「打开最近使用」之后的部分（spec MB-01、MB-04）。这里的快捷键是真的菜单快捷键，
    /// 可用与否沿用 v0.5 菜单栏的条件（主窗口不在前、图标视图里等情况）
    private func menuBarFileItems(hasFile: Bool, canReveal: Bool, pathTitle: String, trashTitle: String, canTrash: Bool,
                                  revealKey: MenuShortcut, pathKey: MenuShortcut?,
                                  useGroup: [FileMenuItem], transferGroup: [FileMenuItem]) -> [FileMenuItem] {
        let item = { (action: FileAction, title: String, shortcut: MenuShortcut?, enabled: Bool) in
            FileMenuItem(kind: .action(action), title: title, shortcut: shortcut, enabled: enabled)
        }
        let noneSelected = isGrid && selectionCount == 0
        // 评星（spec MN-02）：和右键菜单的「评星 ›」是同一份（v0.8 MN-22）
        let rating = ratingMenuItem(.menuBarFile)
        // 标签子菜单（spec MB-02）：七种颜色 ⌃1–⌃7（红、橙、黄、绿、蓝、紫、灰）、清除全部标签 ⌃0、标签…；
        // 都有的打勾，一部分有的横线
        let canTag = canEditTags && mainWindowIsKey
        let colorRows = TagColor.displayOrder.enumerated().map { i, color -> FileMenuItem in
            var row = item(.tag(.color(color)), colorTagName(color), menuShortcut(.tag(i + 1)), canTag)
            row.mark = tagMark(.color(color))
            return row
        }
        let tags = FileMenuItem(
            kind: .submenu(colorRows
                + [.separator, item(.clearTags, String(localized: "清除全部标签"), menuShortcut(.tagClearAll), canTag),
                   .separator, item(.tagsPanel, String(localized: "标签…"), nil, canTag)]),
            title: String(localized: "标签"), enabled: hasFile)
        let gallery = current != nil && !isGrid
        // 「打开最近使用」后面的分隔线由菜单栏自己加。v0.8 MN-01、MN-02：最前面单独一组「新建文件夹…」「用所选项新建文件夹…」，由 fileMenu 加
        return [
            rating,
            tags,
            .separator,
            // 欢迎页、空文件夹没有作用对象：灰（v0.8 MN-17）
            item(.reveal, String(localized: "在访达中显示"), revealKey, (hasFile && !noneSelected) || (isGrid && selectedFolderCount > 0)),
            item(.copyPath, pathTitle, pathKey, hasFile && !noneSelected),
        ]
            // v0.8 SP1：「拷贝文件路径」下面一行「拷贝文件名」，默认没有键（SP-18、MN-01）；没做时没有这一项（SP-27、MN-15）
            + (BuildFeature.copyFileNames.isBuilt
                ? [item(.copyFileNames, String(localized: "拷贝文件名", comment: "“文件”菜单（SP-T02）"),
                        menuShortcut(.copyFileNames), canCopyFileNames)]
                : [])
            + [.separator] + useGroup + [
            item(.rotateRight, String(localized: "向右旋转"), menuShortcut(.rotateRight), gallery),
            item(.rotateLeft, String(localized: "向左旋转"), menuShortcut(.rotateLeft), gallery),
            // 导出为 JPEG 一直列出，不能用时置灰（spec C6-03）
            item(.exportJPEG, String(localized: "导出为 JPEG"), menuShortcut(.exportJPEG), canExportCurrent && mainWindowIsKey),
            .separator,
        ] + transferGroup
            // transferGroup 后面是常用文件夹一组（D4-1，MN-01、MN-03），和右键菜单出自同一个函数（MN-32）
            + favoriteMenuItems(.menuBarFile) + [.separator] + [
            item(.trash, trashTitle, menuShortcut(.trash), canTrash),
        ]
            // 「移到废纸篓」下面紧接「只删除 …」，和右键菜单出自同一份（MN-07、MN-32，PR-276）
            + trashOnlyMenuItems(.menuBarFile)
    }

    /// 「文件」菜单最前面的「新建文件夹… ⇧⌘N」「用所选项新建文件夹… ⌃⌘N」（v0.8 MN-01 至 MN-03、MN-16、MN-17、MN-28）。
    /// 键读按键数据（MN-14）。对话框由第二部分做（FT21、FT23）：接上时 enabled 换成 `canNewFolder`、`canNewFolderWithSelection`
    /// （它们自己带上批量、确认框、欢迎页、主窗口不在前的判断），perform 里转调 `requestNewFolder()`、
    /// `requestNewFolderWithSelection()`。现在先挂上、置灰
    func newFolderMenuItems() -> [FileMenuItem] {
        // 用所选项新建全是受保护的时灰着，悬停写原因（NF-31，同「移动到文件夹…」）
        [
            FileMenuItem(kind: .action(.newFolder), title: String(localized: "新建文件夹…", comment: "“文件”菜单（NF-T01）"),
                         shortcut: menuShortcut(.folderNew), enabled: canNewFolder),
            FileMenuItem(kind: .action(.newFolderWithSelection),
                         title: String(localized: "用所选项新建文件夹…", comment: "“文件”菜单（NF-T02）"),
                         shortcut: menuShortcut(.folderNewWithSelection), enabled: canNewFolderWithSelection,
                         help: newFolderWithSelectionAllProtected ? moveProtectedHint : nil),
        ]
    }

    // MARK: - 「显示」菜单里从各家函数出的项（v0.7 MN-12 至 MN-18，技术方案第五部分 3.8）

    /// 「清除筛选」下面的「排序方式 ▸」（MN-14、ST-14）：子菜单和筛选面板底部、空白处右键是同一份（ST-17）。
    /// 没打开文件夹是灰的（ST-18）；确认框、提示框开着或批量进行中也是灰的（MN-33）
    func viewMenuSortItems() -> [FileMenuItem] {
        [FileMenuItem(kind: .submenu(sortMenuItems()), title: Self.sortMenuTitle,
                      enabled: canChangeSort && pendingDelete == nil && !batchModalOpen && !batchRunning)]
    }

    /// 最后一组里「进入全屏幕」上面的「铺满窗口 ⇧F」「幻灯片播放 ⇧⌘F」（MN-16 至 MN-18、VX-46、SL-03）。
    /// 菜单栏的快捷键是真的：主窗口不在前（设置窗口在前）时置灰，和「进入全屏幕」一样，免得在设置里按 ⇧F 动了主窗口
    func viewMenuStageItems() -> [FileMenuItem] {
        var slideshow = slideshowMenuItem()
        slideshow.enabled = slideshow.enabled && mainWindowIsKey
        return fillMenuItems(.menuBarView) + [slideshow]
    }

    /// 「评星 ›」子菜单（v0.8 SP-36、MN-22）：菜单栏「文件 › 评星」和大图、图标视图的右键菜单共用这一份。
    /// 「1 星」到「5 星」、分隔线、「清除星级」，右边写评星现在的键（`menuShortcut(.rate(n))`，KC-137）
    func ratingMenuItem(_ context: FileMenuContext) -> FileMenuItem {
        let rows = (1...5).map { n in
            FileMenuItem(kind: .action(.rate(n)), title: String(localized: "\(n) 星", comment: "文件 › 评星 子菜单"),
                         shortcut: menuShortcut(.rate(n)))
        } + [.separator, FileMenuItem(kind: .action(.rate(0)), title: String(localized: "清除星级"), shortcut: menuShortcut(.rateClear))]
        // 菜单栏的键是真的快捷键：设置窗口在前时是灰的（0.7 MN-02）
        let enabled = canRateTargets && (context != .menuBarFile || mainWindowIsKey)
        return FileMenuItem(kind: .submenu(rows), title: String(localized: "评星"), enabled: enabled)
    }

    /// 「评星 ›」能不能用（SP-36）：和按数字键「没有反应」的情况对齐。
    /// 图标视图多选：作用于选中的全部，至少一项能评星、没有批量进行中和确认框；否则作用于当前这一张。
    /// 出错卡片、位置不可写时按数字键会出提示，所以这里是亮的，点了出同样的提示
    var canRateTargets: Bool {
        guard pendingDelete == nil, !batchRunning else { return false }
        if isMultiSelection {
            return !batchModalOpen && !pairCheckRunning && selectedItems.contains(where: RatingFileIO.isRatable)
        }
        return currentIsRatable
    }

    /// 菜单栏里同名项目的文字（多选时带数量，spec MB-05）
    func menuTitle(_ action: FileAction) -> String {
        fileMenu(.more).first { $0.action == action }?.title ?? ""
    }

    func perform(_ action: FileAction) {
        // 速查表开着时选了菜单栏里的任何一项：先关表再执行（KH-40）。「帮助 › 快捷键」自己就是开关，只关表（KH-12）
        if action == .cheatSheet { toggleCheatSheet(); return }
        closeCheatSheet()
        switch action {
        // 「评星 ›」（菜单栏和右键菜单）：作用对象和按数字键一样，图标视图多选时是选中的全部（v0.8 SP-36、第四部分第 3 条）。
        // 菜单是明确的评星动作，不走筛选面板的「数字选星级」
        case .rate(let n):
            if isMultiSelection { rateSelection(n) } else { rateCurrent(n, fromKeyboard: false) }
            return
        // 设壁纸只作用于一张（多选时菜单项是灰的）
        case .setWallpaper: setCurrentAsWallpaper(); return
        // 共享、打开方式：多选时作用于全部选中的文件
        case .share: shareTargets(from: .mouse); return
        case .openWithApp(let app): openTargets(with: app); return
        case .openWithOther: chooseAppAndOpenTargets(); return
        // 标签：多选时作用于全部选中的文件
        case .tag(let key): toggleTag(key, source: .menu); return
        case .clearTags: clearTags(source: .menu); return
        case .tagsPanel: openTagsPanel(); return
        // 排序：不针对文件，多选时也一样（v0.7 B8）
        case .sort(let order): applySort(order); return
        case .resetSort: resetSortToDefault(); return
        // 幻灯片：从当前这一张（图标视图里按 SL-12 定起点）开始，或退出
        case .toggleSlideshow: togglePresentation(); return
        // 铺满窗口：不能用时没有反应（VX-49）
        case .toggleFill: toggleFillWindow(); return
        // 合成的一项（v0.7 C15、C16）：打开方式里某一段的应用、只删其中一个；临时查看 RAW 的执行在 C17
        case .openWith(let app, let file): openFile(file, with: app); return
        case .trashOnly(let part): trashOnly(part); return
        case .trashOnlyRAWBatch: trashOnlyRAWBatch(); return
        case .peekOther: togglePeekOther(); return
        // 存当前画面（v0.7 VT3）：作用于当前这一段视频，不能用时没有反应（VT-34）
        case .saveFrame: saveCurrentFrame(); return
        case .copyFrame: copyCurrentFrame(); return
        case .addFrame:
            if frameActionTitle != nil { requestFrames(frameTargets, skipping: isGrid ? selectedFolders : []) }
            return
        // 常用文件夹（v0.7 D4-1）：作用于 transferTargets（大图是当前这一张，图标视图是选中的，TF-23）
        case .moveToFavorite(let index): sendToFavorite(index, source: .menu, mode: .move); return
        case .copyToFavorite(let index): sendToFavorite(index, source: .menu, mode: .copy); return
        // 拷贝文件名（v0.8 SP1）：作用于 transferTargets，多选、单张一样（SP-19）
        case .copyFileNames: copyFileNames(); return
        // 新建文件夹（v0.8 NF-02、NF-28）：灰的时候没有反应
        case .newFolder: requestNewFolder(); return
        case .newFolderWithSelection: requestNewFolderWithSelection(); return
        // 边栏右键菜单“设为常用文件夹 ›”（FV-91 至 FV-93）：不针对文件，多选时也一样。
        // 能不能写用摆出子菜单时边栏已经知道的（favoriteSlotFacts）；不知道的在后台查（FV-96）
        case .setFavoriteSlot(let index, let url):
            let facts = favoriteSlotFacts.flatMap { $0.url.standardizedFileURL == url.standardizedFileURL ? $0 : nil }
            setFavoriteSlot(index, folder: url, knownWritable: facts?.writable)
            return
        // 焦点在边栏时“在访达中显示”（⇧⌘R）显示的是边栏里选中的文件夹（SB-142）
        case .reveal where sidebarHasKeyboardFocus: revealSidebarSelection(); return
        // 图标视图里选中有文件夹格子：文件夹和照片一起在访达里选中显示（GF-61，只读）
        case .reveal where isGrid && selectedFolderCount > 0: revealGridSelection(); return
        default: break
        }
        // 多选：作用于全部选中的文件（spec X4）
        if isMultiSelection {
            switch action {
            case .reveal: revealInFinder(selectedItems)
            case .copy: copySelection()
            case .copyPath: copySelectedPaths()
            case .trash: requestBatchDelete()
            case .copyTo: requestTransfer(.copy)
            case .moveTo: requestTransfer(.move)
            case .open: showOpenPanel()
            case .toggleInfo: toggleInfo()
            case .rotateLeft, .rotateRight, .exportJPEG: break   // 一次只导出一张（spec C6-12）
            case .rate, .setWallpaper, .share, .openWithApp, .openWithOther, .tag, .clearTags, .tagsPanel, .sort, .resetSort,
                 .openWith, .trashOnly, .trashOnlyRAWBatch, .peekOther, .toggleSlideshow, .toggleFill, .saveFrame, .copyFrame, .addFrame, .cheatSheet,
                 .moveToFavorite, .copyToFavorite, .copyFileNames, .setFavoriteSlot, .newFolder, .newFolderWithSelection: break
            }
            return
        }
        switch action {
        case .reveal: revealCurrentInFinder()
        case .copy: copyCurrentFile()
        case .copyPath: copyCurrentPath()
        case .rotateLeft: rotate(-1)
        case .rotateRight: rotate(1)
        case .exportJPEG: exportCurrentAsJPEG()
        case .toggleInfo: toggleInfo()
        case .trash: requestDelete()
        case .copyTo: requestTransfer(.copy)
        case .moveTo: requestTransfer(.move)
        case .open: showOpenPanel()
        case .rate, .setWallpaper, .share, .openWithApp, .openWithOther, .tag, .clearTags, .tagsPanel, .sort, .resetSort,
                 .openWith, .trashOnly, .trashOnlyRAWBatch, .peekOther, .toggleSlideshow, .toggleFill, .saveFrame, .copyFrame, .addFrame, .cheatSheet,
                 .moveToFavorite, .copyToFavorite, .copyFileNames, .setFavoriteSlot, .newFolder, .newFolderWithSelection: break
        }
    }

    // MARK: - 拷贝（spec M3）

    /// ⌘C、菜单「拷贝」：把当前文件作为文件放进剪贴板
    func copyCurrentFile() {
        guard let item = current else { return }
        copyFiles([item])
    }

    /// 把文件放进剪贴板：粘贴到访达得到文件，粘贴到文字框得到路径。只读，不带 .xmp 小文件（spec M3-01、M3-02）
    func copyFiles(_ items: [MediaItem], pasteboard: NSPasteboard = AppPasteboard.shared) {
        let existing = items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        guard !existing.isEmpty else {
            showToast(symbol: "exclamationmark.triangle", text: String(localized: "无法拷贝：文件已经不在原处"), tone: .warning, duration: 3)
            return
        }
        pasteboard.clearContents()
        pasteboard.writeObjects(existing.map { item -> NSPasteboardItem in
            let entry = NSPasteboardItem()
            entry.setString(item.url.absoluteString, forType: .fileURL)
            entry.setString(item.url.path, forType: .string)
            return entry
        })
        let missing = items.count - existing.count
        if existing.count == 1, missing == 0 {
            showToast(symbol: "doc.on.doc", text: String(localized: "已拷贝“\(existing[0].name)”", comment: "拷贝一个文件后的提示；%@ 是文件名"), duration: 2)
        } else if missing == 0 {
            showToast(symbol: "doc.on.doc", text: String(localized: "已拷贝 \(existing.count) 项，可以粘贴到访达或其他应用。"), duration: 2)
        } else {
            showToast(symbol: "doc.on.doc", text: String(localized: "已拷贝 \(existing.count) 项，另有 \(missing) 项已经不在原处。"), duration: 3)
        }
    }

    /// 键盘焦点在文字输入框里（设置里的搜索框）：这时 ⌘C、⌘A 是文字的拷贝和全选（spec K-21）
    var textFieldHasFocus: Bool { NSApp.keyWindow?.firstResponder is NSText }

    /// 输入法正在组字（候选窗开着）
    var isComposingText: Bool { ((NSApp.keyWindow ?? window)?.firstResponder as? NSTextView)?.hasMarkedText() == true }

    /// 边栏的「查找文件夹」不再占着键盘：点了框外、进了大图。文字和结果不清，只让出焦点；
    /// 不让出的话评星、翻页、⌫ 都会打进搜索框。clickedAt 是窗口坐标，点在框里（含清除键）时不动
    func endSidebarSearch(clickedAt point: NSPoint? = nil, in host: NSWindow? = nil) {
        guard sidebar.explorer.editing else { return }
        let host = host ?? window
        let editor = host?.firstResponder as? NSTextView
        if let point, let field = editor?.delegate as? NSView,
           field.convert(field.bounds, to: nil).insetBy(dx: -28, dy: -8).contains(point) { return }
        sidebar.explorer.editing = false
        if editor != nil { host?.makeFirstResponder(nil) }
    }

    /// 菜单栏「编辑 › 拷贝」（spec MB-02）：主窗口在前且焦点不在文字上时拷贝文件，否则交给文字
    func copyFromMenu() {
        if mainWindowIsKey, !textFieldHasFocus {
            if isGrid { actingOnInspectedItem { copySelection() } } else { copyCurrentFile() }
        } else {
            NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        }
    }

    /// 菜单栏「文件」里的各项。凡是作用于照片的都跟着信息卡走（VA5-17），只有写明“所选项”的新建文件夹例外
    func performFromMenuBar(_ action: FileAction) {
        switch action {
        case .newFolder, .newFolderWithSelection: perform(action)
        // 「文件 › 共享…」在窗口中间弹出（SH1-02）
        case .share: actingOnInspectedItem { shareTargets(from: .windowCenter) }
        case .rate(let value):
            guard let item = inspectedItem else { perform(action); return }
            closeCheatSheet()
            rateInfoItem(item, value: value)
        case .tagsPanel:
            guard let item = inspectedItem else { perform(action); return }
            closeCheatSheet()
            openGridTagsPanel(for: item)
        default: actingOnInspectedItem { perform(action) }
        }
    }

    /// 编辑 › 拷贝 的文字和能不能用
    var copyMenuTitle: String {
        guard copyActsOnFiles, inspectedItem == nil else { return String(localized: "拷贝", comment: "菜单：把文件拷贝到剪贴板") }
        return menuTitle(.copy)
    }
    var canCopyFromMenu: Bool { !copyActsOnFiles || selectionCount > 0 || inspectedItem != nil }

    func selectAllFromMenu() {
        if copyActsOnFiles {
            pickAllVisibleMedia()
            return
        }
        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
    }

    /// 「拷贝」菜单项现在作用于文件（否则是文字的拷贝，交给系统判断）
    var copyActsOnFiles: Bool { mainWindowIsKey && !textFieldHasFocus }

    /// 多选时「拷贝 N 个文件路径」：每行一个完整路径，按列表顺序（spec X4-04）
    func copySelectedPaths(pasteboard: NSPasteboard = AppPasteboard.shared) {
        let paths = selectedItems.map(\.url.path)
        guard !paths.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(paths.joined(separator: "\n"), forType: .string)
    }

    // MARK: - 拷贝文件名（v0.8 SP1，技术方案第三部分 2.12）

    /// 「拷贝文件名」能不能用（SP-20、MN-17）：有作用对象（打开了文件夹、列表不空，图标视图里选中了），
    /// 没有确认框、提示框，没有批量操作，主窗口在最前。按键能不能用读的也是它（第零部分 1.1 `isShortcutEnabled`）
    var canCopyFileNames: Bool {
        BuildFeature.copyFileNames.isBuilt && !transferTargets.isEmpty && pendingDelete == nil
            && !batchModalOpen && !batchRunning && mainWindowIsKey
    }

    /// 把作用对象的文件名（不带扩展名）拷成纯文字（SP-19 至 SP-26）：每项一行，按列表顺序；合成的一项只出一行（它的显示文件）；
    /// 去掉扩展名后完全相同的只留第一次出现的那一行；最后一行后面不加换行。只读名字，不碰文件本身（SP-26）。
    /// 拷完出提示条「已拷贝 N 个文件名」，2 秒（SP-25）
    func copyFileNames(pasteboard: NSPasteboard = AppPasteboard.shared) {
        guard canCopyFileNames else { return }
        let lines = Self.fileNameLines(transferTargets.map(\.name))
        guard !lines.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(lines.joined(separator: "\n"), forType: .string)
        showCopiedNamesToast(lines.count)
    }

    /// 「已拷贝 N 个文件名」，2 秒（SP-25）
    func showCopiedNamesToast(_ count: Int) {
        showToast(symbol: "doc", text: String(localized: "已拷贝 \(count) 个文件名", comment: "拷贝文件名之后的提示条（SP-T03）；%lld 是行数"),
                  duration: 2)
    }

    /// 文件名 → 拷出来的行（纯函数）：只去最后一个「.」和它后面的部分（「IMG.1.JPG」→「IMG.1」，SP-23）；
    /// 去掉后完全相同（区分大小写）的只留第一次出现的（SP-24）
    nonisolated static func fileNameLines(_ names: [String]) -> [String] {
        var seen: Set<String> = []
        var lines: [String] = []
        for name in names {
            let base = (name as NSString).deletingPathExtension
            if seen.insert(base).inserted { lines.append(base) }
        }
        return lines
    }

    /// 图标视图里能不能弹右键菜单
    var canShowGridMenu: Bool {
        isGrid && pendingDelete == nil && !batchRunning && !batchModalOpen && UpdateChecker.shared.sheetRelease == nil
            && !cheatSheetOpen   // 速查表开着时点表外只关表（KH-16）
    }

    /// 能不能弹右键菜单（spec M1-05、M1-08）：有当前文件，没有确认框和更新说明
    var canShowContextMenu: Bool {
        !isGrid && current != nil && pendingDelete == nil && UpdateChecker.shared.sheetRelease == nil
            && !cheatSheetOpen   // 速查表开着时点表外只关表（KH-16）
    }
}
