import Foundation

/// 快捷键速查表的内容（v0.8 KC-148 至 KC-163，画板 508、509）：从按键数据算出来，改了键马上跟着变。
/// 和“设置 › 快捷键”的表（`ShortcutTable`）读同一份 `Keymap`（KC-134）；这里只管速查表的分组、合并和拆开。
/// 是给人看的说明，不是按键分发的查找表（那张是 `Keymap.resolved`）
enum ShortcutCatalog {
    /// 键帽的样子：速查表里只分普通、改过的（强调色，KC-160）、没设键（虚线框“未设置”，KC-161）
    enum CapStyle: Hashable, Sendable {
        case normal, changed, unset
    }

    /// 一行右边的一项：键帽，或范围里的“–”（评 1–5 星、⌃1–⌃7）
    enum Item: Hashable, Sendable {
        case cap(String, CapStyle)
        case dash
    }

    struct Row: Identifiable, Sendable {
        /// 中文名当 id（测试、分栏按它找）
        let id: String
        let title: String
        let items: [Item]
    }

    struct Section: Identifiable, Sendable {
        /// 组名的中文（`CheatSheetLayout.columns` 按它分栏）
        let id: String
        let title: String
        let rows: [Row]
    }

    /// 当前的按键数据算出来的速查表
    @MainActor
    static var current: [Section] {
        let store = KeymapStore.shared
        return sections(store.keymap, layout: store.layout)
    }

    /// 速查表的全部组，顺序是评星、标签、选择、浏览、文件夹、视频、查看、文件（KC-T41；分栏见 `CheatSheetLayout`）
    static func sections(_ keymap: Keymap, layout: KeyLayout) -> [Section] {
        let b = Builder(keymap: keymap, layout: layout)
        return [
            Section(id: "评星", title: text("cheatSheet.group.rating", "评星"), rows: b.merged(
                [.rate1, .rate2, .rate3, .rate4, .rate5],
                id: "评 1–5 星", title: text("cheatSheet.row.rate", "评 1–5 星"),
                splitTitle: { ShortcutDefaults.name($0) }) + [
                b.row(.rateClear, id: "清除星级", title: text("cheatSheet.row.rateClear", "清除星级")),
            ]),
            Section(id: "标签", title: text("cheatSheet.group.tags", "标签"), rows: b.merged(
                [.tagRed, .tagOrange, .tagYellow, .tagGreen, .tagBlue, .tagPurple, .tagGray],
                id: "添加或移除颜色标签（红、橙、黄、绿、蓝、紫、灰）",
                title: text("cheatSheet.row.tags", "添加或移除颜色标签（红、橙、黄、绿、蓝、紫、灰）"),
                splitTitle: tagTitle) + [
                b.row(.tagClearAll, id: "清除全部标签", title: text("cheatSheet.row.tagClearAll", "清除全部标签")),
            ]),
            Section(id: "选择", title: text("cheatSheet.group.selecting", "选择"), rows: [
                Row(id: "加选或取消一张", title: text("cheatSheet.row.addOne", "加选或取消一张"),
                    items: [.cap("⌘", .normal), .cap(click, .normal)]),
                Row(id: "选中一段", title: text("cheatSheet.row.range", "选中一段"),
                    items: [.cap("⇧", .normal), .cap(click, .normal)]),
                Row(id: "全选 / 取消全选", title: text("cheatSheet.row.selectAll", "全选 / 取消全选"),
                    items: [.cap("⌘A", .normal), .cap("⌥⌘A", .normal)]),
            ]),
            Section(id: "浏览", title: text("cheatSheet.group.browsing", "浏览"), rows: [
                b.multi([.goPrevious, .goNext], id: "上一个 / 下一个", title: text("cheatSheet.row.prevNext", "上一个 / 下一个"), fixedCount: 1),
                b.multi([.goFirst, .goLast], id: "第一个 / 最后一个", title: text("cheatSheet.row.firstLast", "第一个 / 最后一个")),
                [b.row(.viewToggleMode, id: "画廊视图 ↔ 图标视图", title: text("cheatSheet.row.viewMode", "画廊视图 ↔ 图标视图"))],
                b.multi([.typeAll, .typeImages, .typeVideos], id: "全部 / 只看图片 / 只看视频", title: text("cheatSheet.row.types", "全部 / 只看图片 / 只看视频")),
                [b.row(.filterPanel, id: "打开 / 关闭筛选面板", title: text("cheatSheet.row.filterPanel", "打开 / 关闭筛选面板"))],
                [b.row(.filterClear, id: "清除筛选", title: text("cheatSheet.row.filterClear", "清除筛选"))],
                [b.row(.viewStrip, id: "显示或隐藏缩略图栏", title: text("cheatSheet.row.strip", "显示或隐藏缩略图栏"))],
                [b.row(.slideshow, id: "幻灯片播放", title: text("cheatSheet.row.slideshow", "幻灯片播放"))],
            ].flatMap { $0 }),
            Section(id: "文件夹", title: text("cheatSheet.group.folders", "文件夹"), rows: [
                b.optional(.sidebarToggle, id: "显示或隐藏边栏", title: text("cheatSheet.row.sidebar", "显示或隐藏边栏")),
                b.optional(.folderEnclosing, id: "上一级文件夹", title: text("cheatSheet.row.enclosing", "上一级文件夹")),
                // ⌘↓ 是固定键（v0.8 GF-41a、KA-81）：同选择组的 ⌘A，普通键帽
                [Row(id: "进入文件夹", title: text("cheatSheet.row.enterFolder", "进入文件夹"), items: [.cap("⌘↓", .normal)])],
                b.multi([.folderPrevious, .folderNext], id: "上一个 / 下一个文件夹", title: text("cheatSheet.row.folderPrevNext", "上一个 / 下一个文件夹")),
                b.multi([.folderBack, .folderForward], id: "后退 / 前进", title: text("cheatSheet.row.backForward", "后退 / 前进")),
                b.optional(.folderNew, id: "新建文件夹", title: text("cheatSheet.row.newFolder", "新建文件夹")),
                b.optional(.folderNewWithSelection, id: "用所选项新建文件夹", title: text("cheatSheet.row.newFolderWithSelection", "用所选项新建文件夹")),
                b.optional(.folderRefresh, id: "刷新", title: text("cheatSheet.row.refresh", "刷新")),
            ].flatMap { $0 }),
            Section(id: "视频", title: text("cheatSheet.group.video", "视频"), rows: [
                [b.row(.videoPlayPause, id: "播放 / 暂停", title: text("cheatSheet.row.playPause", "播放 / 暂停"))],
                b.multi([.videoBack5, .videoForward5], id: "快退 / 快进 5 秒", title: text("cheatSheet.row.seek", "快退 / 快进 5 秒")),
                b.multi([.videoFrameBack, .videoFrameForward], id: "后退 / 前进一帧", title: text("cheatSheet.row.frame", "后退 / 前进一帧")),
                [b.row(.videoMute, id: "静音", title: text("cheatSheet.row.mute", "静音"))],
            ].flatMap { $0 }),
            Section(id: "查看", title: text("cheatSheet.group.viewing", "查看"), rows: [
                b.multi([.zoomFit, .zoomActual], id: "适应窗口 / 实际大小", title: text("cheatSheet.row.fitActual", "适应窗口 / 实际大小")),
                [b.row(.zoomToggle, id: "适应窗口 ↔ 实际大小", title: text("cheatSheet.row.zoomToggle", "适应窗口 ↔ 实际大小"))],
                b.multi([.zoomIn, .zoomOut], id: "放大 / 缩小", title: text("cheatSheet.row.zoom", "放大 / 缩小")),
                [b.row(.fullScreen, id: "进入 / 退出全屏", title: text("cheatSheet.row.fullScreen", "进入 / 退出全屏"))],
                [b.row(.fillWindow, id: "铺满窗口", title: text("cheatSheet.row.fill", "铺满窗口"))],
                [b.row(.info, id: "显示或隐藏信息面板", title: text("cheatSheet.row.info", "显示或隐藏信息面板"))],
                b.multi([.rotateRight, .rotateLeft], id: "向右 / 向左旋转", title: text("cheatSheet.row.rotate", "向右 / 向左旋转")),
                [b.row(.cheatSheet, id: "快捷键速查", title: text("cheatSheet.row.cheatSheet", "快捷键速查"))],
            ].flatMap { $0 }),
            Section(id: "文件", title: text("cheatSheet.group.files", "文件"), rows: [
                [b.row(.edit, id: "编辑", title: text("cheatSheet.row.edit", "编辑"))],
                [b.row(.exportJPEG, id: "把 RAW 导出为 JPEG", title: text("cheatSheet.row.exportJPEG", "把 RAW 导出为 JPEG"))],
                b.multi([.favorite1, .favorite2, .favorite3], id: "送到第 1 / 2 / 3 个常用文件夹", title: text("cheatSheet.row.favorites", "送到第 1 / 2 / 3 个常用文件夹")),
                [b.row(.trash, id: "移到废纸篓", title: text("cheatSheet.row.trash", "移到废纸篓"))],
                [b.row(.copyPath, id: "拷贝文件路径", title: text("cheatSheet.row.copyPath", "拷贝文件路径"))],
                b.optional(.copyFileNames, id: "拷贝文件名", title: text("cheatSheet.row.copyFileNames", "拷贝文件名")),
                [Row(id: "撤销", title: text("cheatSheet.row.undo", "撤销"), items: [.cap("⌘Z", .normal)])],
            ].flatMap { $0 }),
        ]
    }

    /// 拆开后标签组每行的名字（KC-T43）
    private static func tagTitle(_ a: ShortcutAction) -> String {
        switch a {
        case .tagRed: text("cheatSheet.row.tagRed", "红色标签")
        case .tagOrange: text("cheatSheet.row.tagOrange", "橙色标签")
        case .tagYellow: text("cheatSheet.row.tagYellow", "黄色标签")
        case .tagGreen: text("cheatSheet.row.tagGreen", "绿色标签")
        case .tagBlue: text("cheatSheet.row.tagBlue", "蓝色标签")
        case .tagPurple: text("cheatSheet.row.tagPurple", "紫色标签")
        default: text("cheatSheet.row.tagGray", "灰色标签")
        }
    }

    /// 速查表的文字另用 `cheatSheet.*` 键：英文是句子写法（KC-T41 至 KC-T49），和菜单项、设置表的 Title Case 不同
    private static func text(_ key: String, _ zh: String) -> String {
        Bundle.main.localizedString(forKey: key, value: zh, table: nil)
    }

    private static var click: String {
        text("cheatSheet.key.click", "点按")
    }

    /// 没有键的键帽（KC-T50）
    static var unsetText: String {
        text("cheatSheet.key.unset", "未设置")
    }

    /// 按按键数据拼行
    private struct Builder {
        let keymap: Keymap
        let layout: KeyLayout

        /// 一个键帽：不是这个动作的默认键就是改过的（KC-160）
        func cap(_ k: KeyStroke, of a: ShortcutAction) -> Item {
            .cap(k.label(in: layout), a.defaults.keys.contains(k) ? .normal : .changed)
        }

        /// 只有一个动作的一行：固定键在前，再是看得到的键；都没有写“未设置”（KC-161）
        func row(_ a: ShortcutAction, id: String, title: String) -> Row {
            let fixed = keymap.fixedKeys(for: a).map { Item.cap($0.label(in: layout), .normal) }
            let keys = keymap.keys(for: a).map { cap($0, of: a) }
            let items = fixed + keys
            return Row(id: id, title: title, items: items.isEmpty ? [.cap(ShortcutCatalog.unsetText, .unset)] : items)
        }

        /// 尽量做的动作：没做就没有这一行（KC-154、KC-157）
        func optional(_ a: ShortcutAction, id: String, title: String) -> [Row] {
            a.isBuilt ? [row(a, id: id, title: title)] : []
        }

        /// 一行写几个动作（KC-158）：先写每个动作排在前面的那个键，再写每个动作的第二个键。
        /// fixedCount：固定键只写前几个（“上一个 / 下一个”只写 ← →，不写 ↑ ↓）。
        /// 其中一个动作一个键都没有时拆开成每个动作一行（KC-159）；没做的尽量做整行不出现
        func multi(_ actions: [ShortcutAction], id: String, title: String, fixedCount: Int = .max) -> [Row] {
            guard actions.allSatisfy(\.isBuilt) else { return [] }
            let columns = actions.map { a in
                Array(keymap.fixedKeys(for: a).prefix(fixedCount)).map { Item.cap($0.label(in: layout), .normal) }
                    + keymap.keys(for: a).map { cap($0, of: a) }
            }
            if columns.contains(where: \.isEmpty) {
                return actions.map { row($0, id: ShortcutDefaults.names[$0] ?? $0.rawValue, title: ShortcutDefaults.name($0)) }
            }
            let depth = columns.map(\.count).max() ?? 0
            var items: [Item] = []
            for i in 0..<depth {
                for column in columns where column.indices.contains(i) { items.append(column[i]) }
            }
            return [Row(id: id, title: title, items: items)]
        }

        /// 评星、标签：都是默认键时合成一行“第一个的键 – 最后一个的键”；有一个改过就拆开成每个动作一行（KC-150、KC-151）
        func merged(_ actions: [ShortcutAction], id: String, title: String, splitTitle: (ShortcutAction) -> String) -> [Row] {
            if !actions.contains(where: keymap.isChanged),
               let first = keymap.keys(for: actions[0]).first, let last = keymap.keys(for: actions[actions.count - 1]).first {
                return [Row(id: id, title: title, items: [cap(first, of: actions[0]), .dash, cap(last, of: actions[actions.count - 1])])]
            }
            return actions.map { row($0, id: ShortcutDefaults.names[$0] ?? $0.rawValue, title: splitTitle($0)) }
        }
    }
}
