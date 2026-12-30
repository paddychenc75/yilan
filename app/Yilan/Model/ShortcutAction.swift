import Foundation

// 能改键的动作（v0.8 技术方案第一部分 3.1、第零部分 1.1；spec KA-01 至 KA-60）。
// 原始值是稳定 ID：存储（`shortcutOverrides`）、测试、日志都认它，永不改名、永不复用。
// case 名是 ID 去掉点后的驼峰：rate.5 → .rate5、folder.enclosing → .folderEnclosing、sidebar.toggle → .sidebarToggle。
// 声明顺序就是“设置 › 快捷键”表的行序（KC-02）。
//
// 以后再加一个能改的动作：
// ① 加一个 case，原始值用新的稳定 ID（小写英文点分，表示“做什么”不表示“哪个键”），永不复用旧 ID；
// ② `ShortcutDefaults` 加一行（组、默认键、按住重复、尽量做开关、`KeyCommand`）；
// ③ `KeyCommand` 加 case 并在 `run(_:)` 里转调；④ `isShortcutEnabled` 加一行；
// ⑤ 菜单项用 `MenuShortcut.for` / `keyboardShortcut(for:)`；⑥ `Localizable.xcstrings` 加中英文名（`shortcuts.action.<ID>`）；
// ⑦ `ShortcutDefaultsTests` 里的 ID 快照加一行。新默认键撞了老用户自己设的键时自动让给用户（KC-131），不用写迁移。

enum ShortcutAction: String, CaseIterable, Codable, Sendable {
    // 评星
    case rate1 = "rate.1", rate2 = "rate.2", rate3 = "rate.3", rate4 = "rate.4", rate5 = "rate.5", rateClear = "rate.clear"
    // 标签
    case tagRed = "tag.red", tagOrange = "tag.orange", tagYellow = "tag.yellow", tagGreen = "tag.green"
    case tagBlue = "tag.blue", tagPurple = "tag.purple", tagGray = "tag.gray", tagClearAll = "tag.clearAll"
    // 浏览
    case goPrevious = "go.previous", goNext = "go.next", goFirst = "go.first", goLast = "go.last"
    case viewToggleMode = "view.toggleMode"
    case typeAll = "type.all", typeImages = "type.images", typeVideos = "type.videos"
    case filterPanel = "filter.panel", filterClear = "filter.clear"
    case viewStrip = "view.strip", slideshow = "slideshow"
    // 文件夹（这一版新增，第二部分做）
    case sidebarToggle = "sidebar.toggle", folderEnclosing = "folder.enclosing"
    case folderPrevious = "folder.previous", folderNext = "folder.next"
    case folderBack = "folder.back", folderForward = "folder.forward"
    case folderNew = "folder.new", folderNewWithSelection = "folder.newWithSelection", folderRefresh = "folder.refresh"
    // 查看
    case zoomFit = "zoom.fit", zoomActual = "zoom.actual", zoomToggle = "zoom.toggle", zoomIn = "zoom.in", zoomOut = "zoom.out"
    case fullScreen = "fullScreen", fillWindow = "fillWindow", info = "info"
    case rotateRight = "rotate.right", rotateLeft = "rotate.left", cheatSheet = "cheatSheet"
    // 文件
    case exportJPEG = "exportJPEG"
    case favorite1 = "favorite.1", favorite2 = "favorite.2", favorite3 = "favorite.3"
    case trash = "trash", copyPath = "copyPath", copyFileNames = "copyFileNames"
    // 视频（“播放 / 暂停”排第一行，照画板 507 和速查表 KC-155）
    case videoPlayPause = "video.playPause"
    case videoBack5 = "video.back5", videoForward5 = "video.forward5"
    case videoFrameBack = "video.frameBack", videoFrameForward = "video.frameForward"
    case videoMute = "video.mute"
    case videoSaveFrame = "video.saveFrame", videoCopyFrame = "video.copyFrame"

    /// 按星级取：1–5 是评 N 星，0 是清除星级（同 `FileAction.rate`）
    static func rate(_ stars: Int) -> ShortcutAction {
        switch stars {
        case 1: .rate1
        case 2: .rate2
        case 3: .rate3
        case 4: .rate4
        case 5: .rate5
        default: .rateClear
        }
    }

    /// 第几个常用文件夹，从 0 数（同 `KeyCommand.favorite`）：favorite(0) = favorite.1
    static func favorite(_ index: Int) -> ShortcutAction {
        switch index {
        case 0: .favorite1
        case 1: .favorite2
        default: .favorite3
        }
    }

    /// 标签：1–7 是红、橙、黄、绿、蓝、紫、灰，0 是清除全部标签（同 `KeyCommand.tag`）
    static func tag(_ n: Int) -> ShortcutAction {
        switch n {
        case 1: .tagRed
        case 2: .tagOrange
        case 3: .tagYellow
        case 4: .tagGreen
        case 5: .tagBlue
        case 6: .tagPurple
        case 7: .tagGray
        default: .tagClearAll
        }
    }

    /// 默认表里这个动作的一行
    var defaults: ShortcutDefault { ShortcutDefaults.row(self) }

    var group: ShortcutGroup { defaults.group }

    /// 做没做：尽量做的没做时不进表、不进查找表、不进速查表（KC-16）
    var isBuilt: Bool { defaults.feature?.isBuilt ?? true }

    /// 动作名（设置表、冲突确认框；中英文照 KA 表），跟着界面语言
    var name: String { ShortcutDefaults.name(self) }
}

/// 设置表的分组（KC-02）：评星、标签、浏览、文件夹、查看、文件、视频，最后是“不能改的”（只给设置表画 5 行灰字，没有动作）
enum ShortcutGroup: CaseIterable, Sendable {
    case rating, tags, browsing, folders, viewing, files, video, unchangeable

    /// 组名（KC-T03）
    var title: LocalizedStringResource {
        switch self {
        case .rating: LocalizedStringResource("shortcuts.group.rating", defaultValue: "评星", comment: "设置 › 快捷键的组名")
        case .tags: LocalizedStringResource("shortcuts.group.tags", defaultValue: "标签", comment: "设置 › 快捷键的组名")
        case .browsing: LocalizedStringResource("shortcuts.group.browsing", defaultValue: "浏览", comment: "设置 › 快捷键的组名")
        case .folders: LocalizedStringResource("shortcuts.group.folders", defaultValue: "文件夹", comment: "设置 › 快捷键的组名")
        case .viewing: LocalizedStringResource("shortcuts.group.viewing", defaultValue: "查看", comment: "设置 › 快捷键的组名")
        case .files: LocalizedStringResource("shortcuts.group.files", defaultValue: "文件", comment: "设置 › 快捷键的组名")
        case .video: LocalizedStringResource("shortcuts.group.video", defaultValue: "视频", comment: "设置 › 快捷键的组名")
        case .unchangeable: LocalizedStringResource("shortcuts.group.unchangeable", defaultValue: "不能改的", comment: "设置 › 快捷键的组名")
        }
    }

    /// 这一组做了的动作，按行序
    var actions: [ShortcutAction] { ShortcutAction.allCases.filter { $0.group == self && $0.isBuilt } }
}

/// 默认表的一行（技术方案第一部分 3.1）
struct ShortcutDefault: Sendable {
    let action: ShortcutAction
    let group: ShortcutGroup
    /// 默认的“键”：最多一个（v0.8 8.37 KO-01）；空数组 = 默认没有键
    let keys: [KeyStroke]
    /// 按住不放时连续执行（KC-112，沿用 0.7 判定表各行的 allowsRepeat）
    let repeats: Bool
    /// 尽量做的开关；nil = 必须做的
    let feature: BuildFeature?
    /// 由哪个执行函数做。nil：不走 `run(_:)`，由自己那一层认（快捷键速查在分发第 2、6 层，视频的几个在视频那一层）
    let command: KeyCommand?
    /// 0.7 的同义键（`via: .legacy`）：只挂在默认键上，用户换掉或删掉那个默认键就一起没了（技术方案 3.3）。
    /// 按字符的照 0.7 的认法落键（`Keymap.legacyChords`），不走 `KeyLayout.locate`。
    /// “上一个 / 下一个”的 ↑ ↓、PageUp / PageDown 和带 ⇧ 的也放在这里，是 ← → 附带的按法（8.37 KO-04）
    var legacy: [KeyStroke] = []
}

/// 默认的按键数据：0.7 的按键（KA 表“附带的按法”一列都是 0.7 已经认的），加上这一版的新默认键（4.7，KA-27 至 KA-35）
enum ShortcutDefaults {
    private typealias S = KeyStroke

    static func row(_ a: ShortcutAction) -> ShortcutDefault { table[a]! }

    /// 按 `ShortcutAction.allCases` 的顺序
    static var all: [ShortcutDefault] { ShortcutAction.allCases.map(row) }

    private static let table: [ShortcutAction: ShortcutDefault] = Dictionary(uniqueKeysWithValues: rows.map { ($0.action, $0) })

    // swiftlint:disable:next function_body_length
    private static let rows: [ShortcutDefault] = {
        func r(_ a: ShortcutAction, _ g: ShortcutGroup, _ keys: [KeyStroke], repeats: Bool = true,
               feature: BuildFeature? = nil, _ command: KeyCommand?, legacy: [KeyStroke] = []) -> ShortcutDefault {
            precondition(keys.count <= 1, "一个动作最多一个默认键（8.37 KO-01）")
            return ShortcutDefault(action: a, group: g, keys: keys, repeats: repeats, feature: feature, command: command, legacy: legacy)
        }
        // ← → 附带的按法（8.37 KO-04，0.7 的固定键）：↑ ↓、PageUp / PageDown，和它们带 ⇧ 的；⇧← ⇧→ 是派生键，不用写
        func arrowTwins(_ codes: [UInt16]) -> [S] { codes.flatMap { [S.code($0), S.code($0, .shift)] } }
        var rows: [ShortcutDefault] = []
        // 评星：1–5、0，带小键盘那一份；按住只评一次（KA-01 至 KA-06）
        for n in 1...5 { rows.append(r(.rate(n), .rating, [.digit(n, keypad: true)], repeats: false, .rate(n))) }
        rows.append(r(.rateClear, .rating, [.digit(0, keypad: true)], repeats: false, .rate(0)))
        // 标签：⌃1–⌃7、⌃0，带小键盘那一份（KA-07 至 KA-14）
        let tags: [ShortcutAction] = [.tagRed, .tagOrange, .tagYellow, .tagGreen, .tagBlue, .tagPurple, .tagGray]
        for (i, a) in tags.enumerated() { rows.append(r(a, .tags, [.digit(i + 1, .control, keypad: true)], repeats: false, .tag(i + 1))) }
        rows.append(r(.tagClearAll, .tags, [.digit(0, .control, keypad: true)], repeats: false, .tag(0)))
        rows += [
            // 浏览（KA-15 至 KA-26）。上一个 / 下一个 / 第一个 / 最后一个的 ← → Home End 是普通的键，能换能删（8.37 KO-02）；
            // ↑ ↓、PageUp / PageDown 跟着 ← → 走（KO-04）。⇧← ⇧→ ⇧Home ⇧End 是派生键
            r(.goPrevious, .browsing, [.code(KeyCode.left)], .previous, legacy: arrowTwins([KeyCode.up, KeyCode.pageUp])),
            r(.goNext, .browsing, [.code(KeyCode.right)], .next, legacy: arrowTwins([KeyCode.down, KeyCode.pageDown])),
            r(.goFirst, .browsing, [.code(KeyCode.home)], .first),
            r(.goLast, .browsing, [.code(KeyCode.end)], .last),
            r(.viewToggleMode, .browsing, [.char("g", 5)], .viewMode),
            r(.typeAll, .browsing, [.digit(1, .command, keypad: true)], .type(.all)),
            r(.typeImages, .browsing, [.digit(2, .command, keypad: true)], .type(.images)),
            r(.typeVideos, .browsing, [.digit(3, .command, keypad: true)], .type(.videos)),
            r(.filterPanel, .browsing, [.char("f", 3, .command)], .filterPanel),
            r(.filterClear, .browsing, [.char("f", 3, [.command, .option])], repeats: false, .clearFilter),
            r(.viewStrip, .browsing, [.char("t", 17)], .strip),
            r(.slideshow, .browsing, [.char("f", 3, [.command, .shift])], repeats: false, .slideshow),
            // 文件夹（这一版新增的默认键，KA-27 至 KA-35）
            r(.sidebarToggle, .folders, [.char("s", 1, [.control, .command])], repeats: false, .sidebar),
            r(.folderEnclosing, .folders, [.code(KeyCode.up, .command)], .enclosingFolder),
            r(.folderPrevious, .folders, [.code(KeyCode.up, [.option, .command])], .siblingFolder(forward: false)),
            r(.folderNext, .folders, [.code(KeyCode.down, [.option, .command])], .siblingFolder(forward: true)),
            r(.folderBack, .folders, [.char("[", 33, .command)], feature: .backForward, .history(back: true)),
            r(.folderForward, .folders, [.char("]", 30, .command)], feature: .backForward, .history(back: false)),
            r(.folderNew, .folders, [.char("n", 45, [.shift, .command])], repeats: false, .newFolder),
            r(.folderNewWithSelection, .folders, [.char("n", 45, [.control, .command])], repeats: false, .newFolderWithSelection),
            r(.folderRefresh, .folders, [.char("r", 15, .command)], repeats: false, .refresh),
            // 查看（KA-36 至 KA-46）
            r(.zoomFit, .viewing, [.digit(9, .command, keypad: true)], .zoomFit),
            r(.zoomActual, .viewing, [.digit(0, .command, keypad: true)], .zoomActual),
            r(.zoomToggle, .viewing, [.char("z", 6)], .zoomToggle),
            // ⌘+：美式键盘上是 ⇧⌘=；小键盘那一份是小键盘的 +（KA-39）。0.7 同义键照 0.7 判定表的三行：⌘=、⌘+、⇧⌘+
            // （按 0.7 的认法，小键盘的 =、+ 也在里面）
            r(.zoomIn, .viewing, [.char("+", 24, .command, keypad: true)], .zoomIn,
              legacy: [.char("=", 24, .command), .char("+", 24, .command), .char("+", 24, [.shift, .command])]),
            // ⌘−：键帽写减号，按的是 - 键；小键盘那一份是小键盘的 −（KA-40）。0.7 同义键：⌘-、⌘−（减号字符）
            r(.zoomOut, .viewing, [.char("-", 27, .command, keypad: true)], .zoomOut,
              legacy: [.char("-", 27, .command), .char("−", 27, .command)]),
            r(.fullScreen, .viewing, [.char("f", 3)], .fullScreen),
            r(.fillWindow, .viewing, [.char("f", 3, .shift)], repeats: false, .fillWindow),
            r(.info, .viewing, [.char("i", 34)], .info),
            r(.rotateRight, .viewing, [.char("r", 15)], .rotate(1)),
            r(.rotateLeft, .viewing, [.char("r", 15, .shift)], .rotate(-1)),
            // ?：美式键盘上是 ⇧ 加 /；0.7 的认法“键位对或打出的字符对”（KC-97）都是同义键：键位 ⇧ 加 44 号键；
            // 不按或按着 ⇧ 打出“?”的键（拼音下的“？”按 ASCII 布局认）。按住只开关一次（KH-22）
            r(.cheatSheet, .viewing, [.char("?", 44)], repeats: false, nil,
              legacy: [.code(44, .shift), .char("?", 44), .char("?", 44, .shift)]),
            // 文件（KA-47 至 KA-54）
            r(.exportJPEG, .files, [.char("e", 14, [.shift, .command])], repeats: false, .exportJPEG),
            r(.favorite1, .files, [.digit(1, .option, keypad: true)], repeats: false, .favorite(0)),
            r(.favorite2, .files, [.digit(2, .option, keypad: true)], repeats: false, .favorite(1)),
            r(.favorite3, .files, [.digit(3, .option, keypad: true)], repeats: false, .favorite(2)),
            // 默认只有 ⌫，⌘⌫ 不再删照片（8.37 KO-03）；⌫ 没有派生键（KC-51）
            r(.trash, .files, [.code(KeyCode.delete)], .trash),
            r(.copyPath, .files, [.char("c", 8, [.option, .command])], repeats: false, .copyPath),
            r(.copyFileNames, .files, [], repeats: false, feature: .copyFileNames, .copyFileNames),
            // 视频（KA-55 至 KA-60）：由视频那一层按动作认，0.7 那一层不管按住。“播放 / 暂停”在设置表里排第一行（画板 507）。
            // 空格是普通的键（8.37 KO-02），⇧空格是派生键；大图里回图标视图、幻灯片暂停也跟着这个键（KO-06）
            r(.videoPlayPause, .video, [.code(KeyCode.space)], nil),
            r(.videoBack5, .video, [.char("j", 38)], nil),
            r(.videoForward5, .video, [.char("l", 37)], nil),
            // 逗号、句号：0.7 的认法（KC-97）同 ?：键位 43 / 47 号键；不按或按着 ⇧ 打出这个字符的键（含小键盘的 .）
            r(.videoFrameBack, .video, [.char(",", 43)], nil, legacy: [.code(43), .char(",", 43), .char(",", 43, .shift)]),
            r(.videoFrameForward, .video, [.char(".", 47)], nil, legacy: [.code(47), .char(".", 47), .char(".", 47, .shift)]),
            r(.videoMute, .video, [.char("m", 46)], nil),
            r(.videoSaveFrame, .video, [.char("s", 1, [.shift, .command])], repeats: false, .saveFrame),
            r(.videoCopyFrame, .video, [.char("c", 8, [.shift, .command])], repeats: false, .copyFrame),
        ]
        precondition(rows.map(\.action) == ShortcutAction.allCases, "默认表的行序要和 ShortcutAction 的声明顺序一致")
        return rows
    }()

    /// “不能改的”一组（KC-12、KC-T04）：只给设置表画 6 行灰字，不是动作；“进入文件夹 ⌘↓”是 v0.8 GF-41a 加的
    /// Esc 的用途（“不能改的”一组那一行；录到 Esc 时红字括号里也写它，KA-79）
    static let escapePurpose = LocalizedStringResource("shortcuts.unchangeable.escape", defaultValue: "关闭速查表、退出全屏等", comment: "设置 › 快捷键“不能改的”一组")

    static let unchangeable: [(name: LocalizedStringResource, keys: [String])] = [
        (LocalizedStringResource("shortcuts.unchangeable.selectAll", defaultValue: "全选 / 取消全选", comment: "设置 › 快捷键“不能改的”一组"), ["⌘A", "⌥⌘A"]),
        (LocalizedStringResource("shortcuts.unchangeable.copy", defaultValue: "拷贝文件", comment: "设置 › 快捷键“不能改的”一组"), ["⌘C"]),
        (LocalizedStringResource("shortcuts.unchangeable.undo", defaultValue: "撤销 / 重做", comment: "设置 › 快捷键“不能改的”一组"), ["⌘Z", "⇧⌘Z"]),
        (LocalizedStringResource("shortcuts.unchangeable.open", defaultValue: "打开…", comment: "设置 › 快捷键“不能改的”一组"), ["⌘O"]),
        (LocalizedStringResource("shortcuts.unchangeable.enterFolder", defaultValue: "进入文件夹", comment: "设置 › 快捷键“不能改的”一组（v0.8 KC-T04、GF-T13）"), ["⌘↓"]),
        (escapePurpose, ["Esc"]),
    ]

    /// 动作名（KA 表两列）。键是 `shortcuts.action.<ID>`，和菜单项同形的中文也另起一个键（英文是 Title Case 的动作名）
    static func name(_ a: ShortcutAction) -> String {
        Bundle.main.localizedString(forKey: nameKey(a), value: names[a], table: nil)
    }

    /// 动作名在 Localizable.xcstrings 里的键
    static func nameKey(_ a: ShortcutAction) -> String { "shortcuts.action." + a.rawValue }

    /// 动作的中文名（`name` 的 defaultValue；英文在 Localizable.xcstrings）
    static let names: [ShortcutAction: String] = [
        .rate1: "评 1 星", .rate2: "评 2 星", .rate3: "评 3 星", .rate4: "评 4 星", .rate5: "评 5 星", .rateClear: "清除星级",
        .tagRed: "添加或移除红色标签", .tagOrange: "添加或移除橙色标签", .tagYellow: "添加或移除黄色标签", .tagGreen: "添加或移除绿色标签",
        .tagBlue: "添加或移除蓝色标签", .tagPurple: "添加或移除紫色标签", .tagGray: "添加或移除灰色标签", .tagClearAll: "清除全部标签",
        .goPrevious: "上一个", .goNext: "下一个", .goFirst: "第一个", .goLast: "最后一个",
        .viewToggleMode: "画廊视图 ↔ 图标视图", .typeAll: "全部", .typeImages: "只看图片", .typeVideos: "只看视频",
        .filterPanel: "打开 / 关闭筛选面板", .filterClear: "清除筛选", .viewStrip: "显示或隐藏缩略图栏", .slideshow: "幻灯片播放",
        .sidebarToggle: "显示或隐藏边栏", .folderEnclosing: "上一级文件夹", .folderPrevious: "上一个文件夹", .folderNext: "下一个文件夹",
        .folderBack: "后退", .folderForward: "前进", .folderNew: "新建文件夹", .folderNewWithSelection: "用所选项新建文件夹", .folderRefresh: "刷新",
        .zoomFit: "适应窗口", .zoomActual: "实际大小", .zoomToggle: "适应窗口 ↔ 实际大小", .zoomIn: "放大", .zoomOut: "缩小",
        .fullScreen: "进入 / 退出全屏", .fillWindow: "铺满窗口", .info: "显示或隐藏信息面板",
        .rotateRight: "向右旋转", .rotateLeft: "向左旋转", .cheatSheet: "快捷键速查",
        .exportJPEG: "把 RAW 导出为 JPEG",
        .favorite1: "送到第 1 个常用文件夹", .favorite2: "送到第 2 个常用文件夹", .favorite3: "送到第 3 个常用文件夹",
        .trash: "移到废纸篓", .copyPath: "拷贝文件路径", .copyFileNames: "拷贝文件名",
        .videoBack5: "快退 5 秒", .videoForward5: "快进 5 秒", .videoFrameBack: "后退一帧", .videoFrameForward: "前进一帧",
        .videoMute: "静音", .videoPlayPause: "播放 / 暂停",
        .videoSaveFrame: "把当前画面存为图片", .videoCopyFrame: "拷贝当前画面",
    ]

    /// 动作的英文名（KA 表 English 列；写进 Localizable.xcstrings，测试核对两边一致）
    static let englishNames: [ShortcutAction: String] = [
        .rate1: "Rate 1 Star", .rate2: "Rate 2 Stars", .rate3: "Rate 3 Stars", .rate4: "Rate 4 Stars", .rate5: "Rate 5 Stars", .rateClear: "Clear Rating",
        .tagRed: "Add or Remove Red Tag", .tagOrange: "Add or Remove Orange Tag", .tagYellow: "Add or Remove Yellow Tag", .tagGreen: "Add or Remove Green Tag",
        .tagBlue: "Add or Remove Blue Tag", .tagPurple: "Add or Remove Purple Tag", .tagGray: "Add or Remove Gray Tag", .tagClearAll: "Clear All Tags",
        .goPrevious: "Previous", .goNext: "Next", .goFirst: "First", .goLast: "Last",
        .viewToggleMode: "Gallery View ↔ Icon View", .typeAll: "All", .typeImages: "Photos Only", .typeVideos: "Videos Only",
        .filterPanel: "Show / Hide Filter Panel", .filterClear: "Clear Filters", .viewStrip: "Show or Hide Thumbnail Strip", .slideshow: "Play Slideshow",
        .sidebarToggle: "Show or Hide Sidebar", .folderEnclosing: "Enclosing Folder", .folderPrevious: "Previous Folder", .folderNext: "Next Folder",
        .folderBack: "Back", .folderForward: "Forward", .folderNew: "New Folder", .folderNewWithSelection: "New Folder with Selection", .folderRefresh: "Refresh",
        .zoomFit: "Zoom to Fit", .zoomActual: "Actual Size", .zoomToggle: "Toggle Zoom to Fit ↔ Actual Size", .zoomIn: "Zoom In", .zoomOut: "Zoom Out",
        .fullScreen: "Enter / Exit Full Screen", .fillWindow: "Fill Window", .info: "Show or Hide Info Panel",
        .rotateRight: "Rotate Right", .rotateLeft: "Rotate Left", .cheatSheet: "Keyboard Shortcuts",
        .exportJPEG: "Export RAW as JPEG",
        .favorite1: "Send to Quick Folder 1", .favorite2: "Send to Quick Folder 2", .favorite3: "Send to Quick Folder 3",
        .trash: "Move to Trash", .copyPath: "Copy File Path", .copyFileNames: "Copy File Names",
        .videoBack5: "Back 5 Seconds", .videoForward5: "Forward 5 Seconds", .videoFrameBack: "Back One Frame", .videoFrameForward: "Forward One Frame",
        .videoMute: "Mute", .videoPlayPause: "Play / Pause",
        .videoSaveFrame: "Save Current Frame as Image", .videoCopyFrame: "Copy Current Frame",
    ]
}
