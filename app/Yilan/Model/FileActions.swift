import AppKit

/// 针对文件的操作（spec 第 2 节）。右键菜单、「⋯」菜单、菜单栏「文件」里同名的项目都从这里出，
/// 文字、先后顺序、可用与否只写一份（v0.5 spec M4-03、v0.6 spec MB-11）
enum FileAction: Hashable, Sendable {
    case reveal, copy, copyPath
    case rotateLeft, rotateRight, edit, toggleInfo
    /// RAW 导出为 JPEG（spec C6-03）
    case exportJPEG
    /// 复制到文件夹… / 移动到文件夹…（spec R9）
    case copyTo, moveTo
    case trash
    case open
    /// 菜单栏「文件 › 评星」：1–5 星，0 = 清除星级（spec MN-02）
    case rate(Int)
    // v0.6：菜单里留了位置，功能做出来之前不出现（见 AppFeature.isBuilt）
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
    /// 保护 / 取消保护（LK5）
    case protect, unprotect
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
    /// 属于哪个功能：功能没做出来或在简洁模式里收起时，这一项整项消失（spec CM-16、SM-22）
    var feature: AppFeature? = nil
    var alternate: Alternate? = nil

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
}

extension BrowserModel {
    /// 这个场合的菜单清单。先按完整功能写出全部项目，再由一个出口统一去掉没做出来的、简洁模式里收起的项（spec CM-16）
    func fileMenu(_ context: FileMenuContext) -> [FileMenuItem] {
        Self.tidy(fileMenuDescription(context).filter(showsMenuItem))
    }

    /// 这一项出不出现：只看它登记的功能
    func showsMenuItem(_ item: FileMenuItem) -> Bool {
        guard let feature = item.feature else { return true }
        return feature.isBuilt && has(feature)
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

    /// 完整功能、全部功能都做出来时的清单（还没过滤）。v0.6 的新项目在这里已经占好位置（spec CM-01、CM-08、CM-09、MB-01）
    func fileMenuDescription(_ context: FileMenuContext) -> [FileMenuItem] {
        // 图标视图里作用于选中的文件（spec M4-02）：多选时文字带数量，没有选中时置灰
        let multi = isMultiSelection
        let count = grid.selection.count
        let hasFile = multi || current != nil
        let copyTitle = multi ? String(localized: "拷贝 \(count) 项", comment: "菜单：拷贝多个文件；%lld 是数量") : String(localized: "拷贝", comment: "菜单：把文件拷贝到剪贴板")
        let pathTitle = multi ? String(localized: "拷贝 \(count) 个文件路径", comment: "菜单；%lld 是数量") : String(localized: "拷贝文件路径")
        let trashTitle = multi ? String(localized: "将 \(count) 项移到废纸篓", comment: "菜单；%lld 是数量") : String(localized: "移到废纸篓")
        let canTrash = multi ? canBatchDelete : canDelete
        let item = { (action: FileAction, title: String, shortcut: MenuShortcut?, enabled: Bool, feature: AppFeature?) in
            FileMenuItem(kind: .action(action), title: title, shortcut: shortcut, enabled: enabled, feature: feature)
        }
        let revealKey = MenuShortcut(key: "r", command: true, shift: true)
        let copyKey = MenuShortcut(key: "c", command: true)
        let pathKey = MenuShortcut(key: "c", command: true, option: true)
        let infoTitle = infoVisible ? String(localized: "隐藏信息") : String(localized: "显示信息")
        // 当前是 RAW（完整解码的和相机预览图状态的都算）：「编辑」的位置换成「导出为 JPEG」（spec CM-03）
        let rawTarget = !multi && current?.format == .raw
        let exportItem = item(.exportJPEG, String(localized: "导出为 JPEG"), MenuShortcut(key: "e", command: true, shift: true), canExportCurrent, .edit)
        let editItem = item(.edit, String(localized: "编辑"), MenuShortcut(key: "e"), canEditCurrent, .edit)

        // ② 拿去用：设为桌面壁纸、共享…、打开方式（spec CM-01、WP1、SH1、OW1）
        let useGroup: [FileMenuItem] = [
            // 置灰：多选、没有选中、视频、出错卡片、正在编辑、正在设这一张（spec WP1-03）
            item(.setWallpaper, String(localized: "设为桌面壁纸"), nil, canSetWallpaper, .wallpaper),
            // 置灰：没有文件、图标视图没有选中、文件已经不在原处（spec SH1-04、OW1-08）
            item(.share, String(localized: "共享…"), nil, canShareOrOpen, .share),
            FileMenuItem(kind: .openWithMenu, title: String(localized: "打开方式"), enabled: canShareOrOpen, feature: .openWith),
            .separator,
        ]
        // 复制 / 移动到文件夹（spec R9-01、CM-01）
        // 「移动到文件夹…」：只选了受保护的时置灰，悬停写原因（LK8-02）；复制照常（LK8-03）
        let transferGroup: [FileMenuItem] = [
            item(.copyTo, String(localized: "复制到文件夹…"), nil, canTransfer, .transfer),
            FileMenuItem(kind: .action(.moveTo), title: String(localized: "移动到文件夹…"), enabled: canMove,
                         help: canTransfer && !canMove ? Self.protectedMoveHint : nil, feature: .transfer),
            .separator,
        ]
        // 标记：色点一排、标签…、保护（spec CM-01、TG2、TG9、LK5）
        let protectTitle = multi ? String(localized: "保护 \(count) 项", comment: "菜单：保护多个文件；%lld 是数量") : String(localized: "保护")
        let markGroup: [FileMenuItem] = [
            FileMenuItem(kind: .tagRow(tagDotStates), enabled: canEditTags,
                         help: tagTargetsAllProtected ? Self.protectedTagHint : nil, feature: .finderTagEditing),
            FileMenuItem(kind: .action(.tagsPanel), title: String(localized: "标签…"), enabled: canEditTags,
                         help: tagTargetsAllProtected ? Self.protectedTagHint : nil, feature: .finderTagEditing),
            item(.protect, protectTitle, nil, hasFile, .protectionToggle),
            .separator,
        ]

        switch context {
        case .single:
            // ① 拷贝组：按住 ⌥ 时「拷贝」变「拷贝文件路径」（spec CM-02）
            var copy = item(.copy, copyTitle, copyKey, hasFile, nil)
            copy.alternate = .init(action: .copyPath, title: pathTitle, shortcut: pathKey)
            // 出错卡片上不能旋转和编辑（spec CM-06）；视频、GIF 可以旋转，不能编辑（spec CM-04、CM-05）
            let canRotate = hasFile && failure == nil
            return [item(.reveal, String(localized: "在访达中显示"), revealKey, hasFile, nil), copy, .separator]
                + useGroup
                + [
                    item(.rotateLeft, String(localized: "向左旋转"), MenuShortcut(key: "r", shift: true), canRotate, nil),
                    item(.rotateRight, String(localized: "向右旋转"), MenuShortcut(key: "r"), canRotate, nil),
                    rawTarget ? exportItem : editItem,
                    item(.toggleInfo, infoTitle, MenuShortcut(key: "i"), hasFile, nil),
                    .separator,
                ]
                + transferGroup + markGroup
                + [item(.trash, String(localized: "移到废纸篓"), .delete, canDelete, nil)]
        case .gridItem:
            var copy = item(.copy, copyTitle, copyKey, hasFile, nil)
            copy.alternate = .init(action: .copyPath, title: pathTitle, shortcut: pathKey)
            var items = [item(.reveal, String(localized: "在访达中显示"), revealKey, hasFile, nil), copy, .separator] + useGroup
            // 没有旋转和编辑（spec V4a）；多选菜单也没有「显示信息」。RAW 时「导出为 JPEG」在「显示信息」之前（spec CM-08、CM-09）
            if !multi {
                if rawTarget { items.append(exportItem) }
                items += [item(.toggleInfo, infoTitle, MenuShortcut(key: "i"), hasFile, nil), .separator]
            }
            return items + transferGroup + markGroup + [item(.trash, trashTitle, .delete, canTrash, nil)]
        case .more:
            // 这一版不变（spec CM-17）：「拷贝文件路径」仍单独一行，不显示快捷键；导出在「移到废纸篓」之前
            var items = [
                item(.reveal, String(localized: "在访达中显示"), nil, hasFile, nil),
                item(.copy, copyTitle, nil, hasFile, nil),
                item(.copyPath, pathTitle, nil, hasFile, nil),
                .separator,
            ]
            if rawTarget { items.append(item(.exportJPEG, String(localized: "导出为 JPEG"), nil, canExportCurrent, .edit)) }
            return items + [
                item(.trash, trashTitle, nil, canTrash, nil),
                .separator,
                item(.open, String(localized: "打开…"), nil, true, nil),
            ]
        case .menuBarFile:
            return menuBarFileItems(hasFile: hasFile, pathTitle: pathTitle, trashTitle: trashTitle, canTrash: canTrash,
                                    revealKey: revealKey, pathKey: pathKey, useGroup: useGroup, transferGroup: transferGroup)
        }
    }

    /// 菜单栏「文件」里「打开最近使用」之后的部分（spec MB-01、MB-04）。这里的快捷键是真的菜单快捷键，
    /// 可用与否沿用 v0.5 菜单栏的条件（主窗口不在前、图标视图里等情况）
    private func menuBarFileItems(hasFile: Bool, pathTitle: String, trashTitle: String, canTrash: Bool,
                                  revealKey: MenuShortcut, pathKey: MenuShortcut,
                                  useGroup: [FileMenuItem], transferGroup: [FileMenuItem]) -> [FileMenuItem] {
        let item = { (action: FileAction, title: String, shortcut: MenuShortcut?, enabled: Bool, feature: AppFeature?) in
            FileMenuItem(kind: .action(action), title: title, shortcut: shortcut, enabled: enabled, feature: feature)
        }
        let noneSelected = isGrid && selectionCount == 0
        // 评星（spec MN-02）：快捷键 1–5、0
        let rating = FileMenuItem(
            kind: .submenu((1...5).map { n in
                item(.rate(n), String(localized: "\(n) 星", comment: "文件 › 评星 子菜单"), MenuShortcut(key: "\(n)"), true, nil)
            } + [.separator, item(.rate(0), String(localized: "清除星级"), MenuShortcut(key: "0"), true, nil)]),
            title: String(localized: "评星"),
            enabled: currentIsRatable && mainWindowIsKey && pendingDelete == nil && !isEditing && !batchRunning,
            feature: .rating)
        // 标签子菜单（spec MB-02）：七种颜色 ⌃1–⌃7（红、橙、黄、绿、蓝、紫、灰）、清除全部标签 ⌃0、标签…；
        // 都有的打勾，一部分有的横线
        let canTag = canEditTags && mainWindowIsKey
        let colorRows = TagColor.displayOrder.enumerated().map { i, color -> FileMenuItem in
            var row = item(.tag(.color(color)), colorTagName(color), MenuShortcut(key: "\(i + 1)", control: true), canTag, nil)
            row.mark = tagMark(.color(color))
            return row
        }
        let tags = FileMenuItem(
            kind: .submenu(colorRows
                + [.separator, item(.clearTags, String(localized: "清除全部标签"), MenuShortcut(key: "0", control: true), canTag, nil),
                   .separator, item(.tagsPanel, String(localized: "标签…"), nil, canTag, nil)]),
            title: String(localized: "标签"), enabled: hasFile && !isEditing, feature: .finderTagEditing)
        let protectTitle = isMultiSelection ? String(localized: "保护 \(grid.selection.count) 项", comment: "菜单：保护多个文件；%lld 是数量") : String(localized: "保护")
        let gallery = current != nil && !isGrid
        // 「打开最近使用」后面的分隔线由菜单栏自己加（这一段的第一项可能整项消失）
        return [
            rating,
            tags,
            item(.protect, protectTitle, nil, hasFile && !isEditing, .protectionToggle),
            .separator,
            item(.reveal, String(localized: "在访达中显示"), revealKey, !noneSelected, nil),
            item(.copyPath, pathTitle, pathKey, !noneSelected, nil),
            .separator,
        ] + useGroup + [
            item(.rotateRight, String(localized: "向右旋转"), MenuShortcut(key: "r"), gallery, nil),
            item(.rotateLeft, String(localized: "向左旋转"), MenuShortcut(key: "r", shift: true), gallery, nil),
            // 编辑、导出为 JPEG 一直列出，不能用时置灰（spec ED-03、C6-03）
            item(.edit, String(localized: "编辑"), MenuShortcut(key: "e"), canEditCurrent && !isEditing && mainWindowIsKey && !isGrid, .edit),
            item(.exportJPEG, String(localized: "导出为 JPEG"), MenuShortcut(key: "e", command: true, shift: true), canExportCurrent && mainWindowIsKey, .edit),
            .separator,
        ] + transferGroup + [
            item(.trash, trashTitle, .delete, canTrash, nil),
        ]
    }

    /// 菜单栏里同名项目的文字（多选时带数量，spec MB-05）
    func menuTitle(_ action: FileAction) -> String {
        fileMenu(.more).first { $0.action == action }?.title ?? ""
    }

    func perform(_ action: FileAction) {
        switch action {
        // 菜单栏「文件 › 评星」：和 v0.5 一样只作用于当前这一张
        case .rate(let n): rateCurrent(n, fromKeyboard: false); return
        // 设壁纸只作用于一张（多选时菜单项是灰的）
        case .setWallpaper: setCurrentAsWallpaper(); return
        // v0.6 还没做出来的功能：菜单里不出现，这里不会被调用
        // 共享、打开方式：多选时作用于全部选中的文件
        case .share: shareTargets(from: .mouse); return
        case .openWithApp(let app): openTargets(with: app); return
        case .openWithOther: chooseAppAndOpenTargets(); return
        // 标签：多选时作用于全部选中的文件
        case .tag(let key): toggleTag(key, source: .menu); return
        case .clearTags: clearTags(source: .menu); return
        case .tagsPanel: openTagsPanel(); return
        // 保护标记等真机验证后再做
        case .protect, .unprotect: return
        default: break
        }
        // 多选：作用于全部选中的文件（spec X4）
        if isMultiSelection {
            switch action {
            case .reveal: NSWorkspace.shared.activateFileViewerSelecting(selectedItems.map(\.url))
            case .copy: copySelection()
            case .copyPath: copySelectedPaths()
            case .trash: requestBatchDelete()
            case .copyTo: requestTransfer(.copy)
            case .moveTo: requestTransfer(.move)
            case .open: showOpenPanel()
            case .toggleInfo: toggleInfo()
            case .rotateLeft, .rotateRight, .edit, .exportJPEG: break   // 一次只导出一张（spec C6-12）
            case .rate, .setWallpaper, .share, .openWithApp, .openWithOther, .tag, .clearTags, .tagsPanel, .protect, .unprotect: break
            }
            return
        }
        switch action {
        case .reveal: revealCurrentInFinder()
        case .copy: copyCurrentFile()
        case .copyPath: copyCurrentPath()
        case .rotateLeft: rotate(-1)
        case .rotateRight: rotate(1)
        case .edit: enterEdit()
        case .exportJPEG: exportCurrentAsJPEG()
        case .toggleInfo: toggleInfo()
        case .trash: requestDelete()
        case .copyTo: requestTransfer(.copy)
        case .moveTo: requestTransfer(.move)
        case .open: showOpenPanel()
        case .rate, .setWallpaper, .share, .openWithApp, .openWithOther, .tag, .clearTags, .tagsPanel, .protect, .unprotect: break
        }
    }

    // MARK: - 拷贝（spec M3）

    /// ⌘C、菜单「拷贝」：把当前文件作为文件放进剪贴板
    func copyCurrentFile() {
        guard let item = current else { return }
        copyFiles([item])
    }

    /// 把文件放进剪贴板：粘贴到访达得到文件，粘贴到文字框得到路径。只读，不带 .xmp 小文件（spec M3-01、M3-02）
    func copyFiles(_ items: [MediaItem], pasteboard: NSPasteboard = .general) {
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
            showToast(symbol: "doc.on.doc", text: String(localized: "已拷贝 \(existing.count) 项，可以粘贴到访达或其他应用"), duration: 2)
        } else {
            showToast(symbol: "doc.on.doc", text: String(localized: "已拷贝 \(existing.count) 项，另有 \(missing) 项已经不在原处"), duration: 3)
        }
    }

    /// 键盘焦点在文字输入框里（编辑的尺寸输入框、设置里的搜索框）：这时 ⌘C、⌘A 是文字的拷贝和全选（spec K-21）
    var textFieldHasFocus: Bool { NSApp.keyWindow?.firstResponder is NSText }

    /// 菜单栏「编辑 › 拷贝」（spec MB-02）：主窗口在前且焦点不在文字上时拷贝文件，否则交给文字
    func copyFromMenu() {
        if mainWindowIsKey, !textFieldHasFocus, edit == nil {
            if isGrid { copySelection() } else { copyCurrentFile() }
        } else {
            NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        }
    }

    func selectAllFromMenu() {
        if copyActsOnFiles {
            selectAllInGrid()
            return
        }
        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
    }

    /// 「拷贝」菜单项现在作用于文件（否则是文字的拷贝，交给系统判断）
    var copyActsOnFiles: Bool { mainWindowIsKey && !textFieldHasFocus && edit == nil }

    /// 多选时「拷贝 N 个文件路径」：每行一个完整路径，按列表顺序（spec X4-04）
    func copySelectedPaths(pasteboard: NSPasteboard = .general) {
        let paths = selectedItems.map(\.url.path)
        guard !paths.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(paths.joined(separator: "\n"), forType: .string)
    }

    /// 图标视图里能不能弹右键菜单
    var canShowGridMenu: Bool {
        isGrid && edit == nil && pendingDelete == nil && !batchRunning && !batchModalOpen && UpdateChecker.shared.sheetRelease == nil
    }

    /// 能不能弹右键菜单（spec M1-05、M1-08）：有当前文件，没有在编辑，没有确认框和更新说明
    var canShowContextMenu: Bool {
        !isGrid && current != nil && edit == nil && pendingDelete == nil && UpdateChecker.shared.sheetRelease == nil
    }
}
