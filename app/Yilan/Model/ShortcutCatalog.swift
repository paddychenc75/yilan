import Foundation

/// 快捷键表的数据（技术方案 v0.7 第五部分 3.3）：只有这一份；「设置 › 快捷键」和快捷键速查（`CheatSheetLayer`）都只画它（KH-06、KH-32）。
/// 这是给用户看的说明，不是按键分发的判定表（那张是 `KeyBindings`）
enum ShortcutCatalog {
    /// 键帽上的内容：文字，或者 SF Symbol（方向键、删除键）
    enum Key: Hashable, Sendable {
        case text(String)
        case symbol(String, label: String)
    }

    struct Shortcut: Identifiable, Sendable {
        let action: LocalizedStringResource
        /// 外层之间用“/”隔开，内层是并排的几个键帽
        let keys: [[Key]]
        /// 键帽之间的分隔：“/”是二选一，“–”是范围（1–5）
        var separator = "/"
        /// 和菜单项中文同形、英文写法不同的那几行另用一个键（`shortcuts.*`），这里留住原来的中文 id，分栏和测试照旧按中文找
        var fixedID: String?
        var id: String { fixedID ?? action.key }
    }

    struct Section: Identifiable, Sendable {
        let title: LocalizedStringResource
        let rows: [Shortcut]
        /// 组下面的小字（一句一行）
        var notes: [LocalizedStringResource] = []
        /// 同 `Shortcut.fixedID`：组名另用键时留住原来的中文 id（`CheatSheetLayout.columns` 按它分栏）
        var fixedID: String?
        var id: String { fixedID ?? title.key }
    }

    /// 快捷键表的全部内容（测试、文案检查也读它）。「评星」后面是「标签」（spec TG8-10、KB-04a）
    /// 英文照设计稿 467、468：组名 Viewing / Selecting / Files / Video，条目用句子写法（负责人 2026-12-07 定照设计稿统一英文）；
    /// 和菜单项、信息面板中文同形的（清除星级、全选、取消全选、拷贝文件路径、文件、视频）另用 `shortcuts.*` 键，菜单仍是 Title Case
    static let sections: [Section] = [
        Section(title: "评星", rows: [
            Shortcut(action: "设置星级", keys: [[.text("1")], [.text("5")]], separator: "–"),
            Shortcut(action: LocalizedStringResource("shortcuts.clearRating", defaultValue: "清除星级"), keys: [[.text("0")]], fixedID: "清除星级"),
        ]),
        Section(title: "标签", rows: [
            Shortcut(action: "添加或移除颜色标签（红、橙、黄、绿、蓝、紫、灰）", keys: [[.text("⌃1")], [.text("⌃7")]], separator: "–"),
            // 和菜单项「清除全部标签」（Clear All Tags）中文同形、英文大小写不同：快捷键页用句首大写，单独一个键
            Shortcut(action: LocalizedStringResource("shortcuts.clearAllTags", defaultValue: "清除全部标签"), keys: [[.text("⌃0")]]),
        ], notes: [
            "⌃1–⌃7 固定对应红、橙、黄、绿、蓝、紫、灰。在访达里调过收藏标签顺序的，访达的 ⌃1–⌃7 会和这里不一样。",
            "如果在系统设置里打开了「切换到桌面」的快捷键，⌃1–⌃7 会先被系统用掉，可以改用右键菜单打标签。",
        ]),
    ] + base

    private static let base: [Section] = [
        Section(title: "浏览", rows: [
            Shortcut(action: "上一个 / 下一个；图标视图里上下左右移动", keys: [[
                .symbol("arrow.left", label: "←"), .symbol("arrow.right", label: "→"),
                .symbol("arrow.up", label: "↑"), .symbol("arrow.down", label: "↓"),
            ]]),
            Shortcut(action: "画廊视图 ↔ 图标视图", keys: [[.text("G")]]),
            Shortcut(action: "图标视图里：看大图（空格再按一次回来）",
                     keys: [[.symbol("return", label: "↩")], [.text(String(localized: "空格", comment: "快捷键列表里的空格键"))]]),
            Shortcut(action: "第一个 / 最后一个", keys: [[.text("Home")], [.text("End")]]),
            Shortcut(action: "全部 / 只看图片 / 只看视频", keys: [[.text("⌘1"), .text("⌘2"), .text("⌘3")]]),
            Shortcut(action: "打开 / 关闭筛选面板", keys: [[.text("⌘F")]]),
            // v0.7 KH-26、FL-84：在「打开 / 关闭筛选面板」下面。和菜单项「清除筛选」（Clear Filters）中文同形、英文大小写不同，单独一个键
            Shortcut(action: LocalizedStringResource("shortcuts.clearFilter", defaultValue: "清除筛选"), keys: [[.text("⌥⌘F")]]),
            Shortcut(action: "显示或隐藏缩略图栏", keys: [[.text("T")]]),
            // v0.7 KH-27、SL-11：「浏览」最后一行
            Shortcut(action: "幻灯片播放（再按一次退出）", keys: [[.text("⇧⌘F")]]),
        ]),
        Section(title: "查看", rows: [
            Shortcut(action: "适应窗口 / 实际大小", keys: [[.text("⌘9")], [.text("⌘0")]]),
            Shortcut(action: "适应窗口 ↔ 实际大小（切换）", keys: [[.text("Z")]]),
            Shortcut(action: "放大 / 缩小", keys: [[.text("⌘+"), .text("⌘−")]]),
            Shortcut(action: "进入 / 退出全屏", keys: [[.text("F")], [.text("Esc")]]),
            // v0.7 KH-28、VX-51：在「进入 / 退出全屏」下面
            Shortcut(action: "铺满窗口（再按一次或按 Esc 退出）", keys: [[.text("⇧F")]]),
            Shortcut(action: "显示或隐藏信息面板", keys: [[.text("I")]]),
            Shortcut(action: "向右 / 向左旋转", keys: [[.text("R")], [.text("⇧R")]]),
            // v0.7 KH-29（D4-2）：「快捷键速查 ?」排在这一组最后
            Shortcut(action: "快捷键速查", keys: [[.text("?")]]),
        ]),
        Section(title: "选择", rows: [
            Shortcut(action: "加选或取消一张", keys: [[.text("⌘"), .text(String(localized: "点按", comment: "快捷键列表里的鼠标点按"))]]),
            Shortcut(action: "选中一段", keys: [[.symbol("shift", label: "⇧"), .text(String(localized: "点按", comment: "快捷键列表里的鼠标点按"))]]),
            Shortcut(action: LocalizedStringResource("shortcuts.selectAll", defaultValue: "全选"), keys: [[.text("⌘A")]], fixedID: "全选"),
            Shortcut(action: LocalizedStringResource("shortcuts.deselectAll", defaultValue: "取消全选"), keys: [[.text("⌥⌘A")], [.text("Esc")]], fixedID: "取消全选"),
        ]),
        Section(title: LocalizedStringResource("shortcuts.section.files", defaultValue: "文件"), rows: [
            Shortcut(action: "拷贝文件（一个或选中的全部）", keys: [[.text("⌘C")]]),
            Shortcut(action: LocalizedStringResource("shortcuts.copyPath", defaultValue: "拷贝文件路径"), keys: [[.text("⌥⌘C")]], fixedID: "拷贝文件路径"),
            Shortcut(action: "编辑", keys: [[.text("E")]]),
            Shortcut(action: "把 RAW 导出为 JPEG", keys: [[.text("⇧⌘E")]]),
            // v0.7 KH-30（D4-1）：「移动到第 1 / 2 / 3 个常用文件夹」排在「移到废纸篓」上面，一行三个键帽
            Shortcut(action: "移动到第 1 / 2 / 3 个常用文件夹", keys: [[.text("⌥1"), .text("⌥2"), .text("⌥3")]]),
            Shortcut(action: "移到废纸篓（一张或选中的全部）", keys: [[.symbol("delete.left", label: "⌫")]]),
            Shortcut(action: "撤销上一次评星 / 删除（批量删除一次全部撤销）", keys: [[.text("⌘Z")]]),
            Shortcut(action: "打开…", keys: [[.text("⌘O")]]),
        ], fixedID: "文件"),
        Section(title: LocalizedStringResource("shortcuts.section.video", defaultValue: "视频"), rows: [
            Shortcut(action: "播放 / 暂停", keys: [[.text(String(localized: "空格", comment: "快捷键列表里的空格键"))]]),
            Shortcut(action: "快退 / 快进 5 秒", keys: [[.text("J")], [.text("L")]]),
            // v0.7 VT-29：逐帧，在「快退 / 快进 5 秒」下面
            Shortcut(action: "后退 / 前进一帧（按住连续走）", keys: [[.text(",")], [.text(".")]]),
            Shortcut(action: "静音", keys: [[.text("M")]]),
        ], fixedID: "视频"),
    ]
}
