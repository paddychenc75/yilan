import Foundation

/// 截图用的启动参数（只在 Debug 版里生效，Release 里全部为空）。
/// 自动截图时一览不在最前面，收不到鼠标悬停，所以用参数直接摆出要截的状态：
/// `--shot-hover=0.62` 进度条固定在 62% 处显示时间气泡，并且控件不自动隐藏；
/// `--shot-drop=路径` 显示拖入遮罩（内容按这个路径算）；
/// `--shot-settings` 启动后打开设置窗口（`--shot-settings=general` 打开指定的页面）；
/// `--shot-info` 打开信息面板；
/// `--shot-delete=confirm` 显示删除确认框；`--shot-delete=after` 真的删除当前文件
///   （只对 /tmp 下的测试副本生效，移到 /tmp 下的假废纸篓，不进用户的废纸篓）；
/// `--shot-fullscreen=idle|top|bottom` 启动后进入全屏，并固定成静止 / 顶部 / 底部出现控件的样子；
/// `--shot-fill=on|first|restored` 启动后进入铺满窗口（first / restored 再摆出对应的提示并一直留着）；
/// `--shot-menus` 启动后把菜单栏的内容打印到标准输出（检查菜单项和快捷键）；
/// `--shot-window=1000x760` 启动后把窗口内容区改成这个大小（截窄窗口、中等宽度）；
/// `--shot-rating=4` 启动后给当前文件评 4 星（会写进 /tmp 下的测试副本）；`--shot-stars` 一直显示画面五星；
/// `--shot-hint=shortcuts|xmp` 显示提示卡片；`--shot-strip=hidden` 隐藏缩略图栏；
/// `--shot-seed-ratings` 给 /tmp 下的副本按固定规律评星；`--shot-filter=t:videos,r4,ru,f:jpeg+heic` 设筛选
/// （t: 类型，r4 不低于 4 星，e3 等于 3 星，ru 未评星，f: 格式；v0.7 加 b:3+4 焦段序号、o:0+1 方向序号、
/// c:名字+名字 相机、dn / cn / ln / bn 各分区的「无记录」、dall 选上全部拍摄日期；v0.8 加 tn 没有颜色标签）；`--shot-filter-panel` 打开筛选面板；
/// `--shot-capture-open=1` 筛选面板里展开拍摄信息的第几个分区（0 拍摄日期 … 4 方向）；
/// `--shot-filter-hover` 摆成鼠标停在筛选按钮上（出条件列表）；`--shot-filter-clear` 启动后点一次小叉（出「已清除筛选 · 恢复」）。
/// 编辑模式（spec 21）：`--shot-edit=default|ratio|rotated|resize|savemenu|replace|saved|rotation|failed`，
/// 配合 `--shot-crop=0.3,0.16,0.46,0.62`（裁切框占图片的比例 x,y,w,h）、`--shot-ratio=square|r4x3|r3x2|r16x9|original`、
/// `--shot-resize=40`（缩小到 40%）。v0.8 `--shot-sidebar=overlay|hidden` 边栏临时浮出 / 收起。saved 会真的另存副本（只对 /tmp 下的测试副本生效）。
/// v0.8 第二轮界面加的参数（`--shot-sidebar-pref`、`--shot-sidebar=docked`、`--shot-path-menu`、`--shot-zoom`、`--shot-ambient`、
/// `--shot-sidebar-drop`、`--shot-sort`、`--shot-error`）见下面“第二轮界面”一段；
/// v0.8 第六部分加的（`--shot-grid-folders`、`--shot-select=folder:…`、`--shot-context-menu=folder:…`、
/// `--shot-sidebar-drop=folder-…`、`--shot-drop=tile:…`、`--shot-video-pager`）见“第六部分”一段。
enum ShotHooks {
    #if DEBUG
    private static func value(_ name: String) -> String? {
        CommandLine.arguments.first { $0.hasPrefix("--\(name)=") }
            .map { String($0.dropFirst(name.count + 3)) }
    }
    static let hoverFraction: Double? = value("shot-hover").flatMap(Double.init)
    /// `--shot-drop=tile:名字` 是第六部分的另一种用法（照片拖到文件夹格子上，见 dropTile），不当成路径
    static let dropPath: String? = value("shot-drop").flatMap { $0.hasPrefix("tile:") ? nil : $0 }
    static let settingsPane: String? = value("shot-settings")
    static let openSettings = CommandLine.arguments.contains("--shot-settings") || settingsPane != nil
    static let openInfo = CommandLine.arguments.contains("--shot-info")
    static let deleteState: String? = value("shot-delete")
    static let fullScreenState: String? = value("shot-fullscreen")
    static let fillState: String? = value("shot-fill")
    static let dumpMenus = CommandLine.arguments.contains("--shot-menus")
    static let rating: Int? = value("shot-rating").flatMap(Int.init)
    /// v0.8 KC10（画板 511）：`--shot-shift-rate` 配合 `--shot-rating=5`，当作按住 ⇧ 再按评星键（这一次和“评星后自动跳到下一张”反过来）
    static let shiftRate = CommandLine.arguments.contains("--shot-shift-rate")
    static let showStars = CommandLine.arguments.contains("--shot-stars")
    static let hint: String? = value("shot-hint")
    static let stripHidden = value("shot-strip") == "hidden"
    static let seedRatings = CommandLine.arguments.contains("--shot-seed-ratings")
    /// `--shot-hold-flash` 闪现的胶囊一直显示
    static let holdFlash = CommandLine.arguments.contains("--shot-hold-flash")
    /// `--shot-update=notice|dot|sheet|long|checking|uptodate|failed` 用内置的假数据摆出更新提醒的样子（不联网）
    static let update: String? = value("shot-update")
    /// `--shot-formats=fresh|some|group|mixed|justset|restored|declined|confirm|progress|restoreall`
    /// 文件格式页用假的系统接口摆出各个状态（绝不改真实的默认打开方式）
    static let formats: String? = value("shot-formats")
    static let filterSpec: String? = value("shot-filter")
    static let filterPanel = CommandLine.arguments.contains("--shot-filter-panel")
    static let captureOpen: Int? = value("shot-capture-open").flatMap(Int.init)
    static let filterHover = CommandLine.arguments.contains("--shot-filter-hover")
    static let filterClear = CommandLine.arguments.contains("--shot-filter-clear")
    /// 实况标记（v0.7 C13）：`--shot-live=hover` 摆成鼠标停在标记上；`--shot-live=play` 播放到约 1.2 秒时停住
    static let live: String? = value("shot-live")
    /// 临时查看 RAW（v0.7 C17）：`view` 切到 RAW；`zoom` 先 100% 再切；`hover` 鼠标停在「RAW + JPEG」上；`chip` 切到 RAW、鼠标停在小标上
    static let peek: String? = value("shot-peek")
    /// 信息面板小漏斗（v0.7 FL11）：`--shot-funnel=lens|camera|day` 摆成鼠标停在那一行的漏斗上；`focal` 停在焦距格的漏斗上（出玻璃提示）
    static let funnel: String? = value("shot-funnel")
    /// `--shot-cheatsheet` 启动后打开快捷键速查（v0.7 KH1）
    static let cheatSheet = CommandLine.arguments.contains("--shot-cheatsheet")
    /// 快捷键设置页（v0.8 K5）：`--shot-keys=changed|recording|add|rejected|warning|conflict|conflict4|restore|restoreall|unset`
    /// 摆出改过 7 个键、录键、红字、黄字、冲突框（R 一个不剩 / ⌃4 原动作还剩 8）、恢复框、全部恢复框、有动作没键（配合 `--shot-settings=shortcuts`）。
    /// 会改按键数据：一定要同时给 `--defaults-suite=` 用单独的设置域
    static let keys: String? = value("shot-keys")
    /// `--shot-keys-scroll=folders` 快捷键设置页的表滚到这一组（rating / tags / browsing / folders / viewing / files / video / unchangeable，画板 507）；
    /// 配合 `--shot-settings=browsing` 时写 `pairs`，浏览页滚到“同名文件”一组（画板 511）
    static let keysScroll: String? = value("shot-keys-scroll")
    /// `--shot-screen-height=600` 设置窗口当作屏幕可用高度只有这么多（看矮屏幕上设置窗口缩小后的样子，K5）
    static let screenHeight: CGFloat? = value("shot-screen-height").flatMap(Double.init).map { CGFloat($0) }
    /// 常用文件夹（v0.7 D4-1）：`confirm` / `copy` 对着当前选中的弹确认框；`missing` 最后一个常用文件夹不在的警告条；
    /// `unset` 没设下一个的提示条；`moved` 真的把当前这一张移到第一个常用文件夹（只对 /tmp 下的测试副本）
    static let favorite: String? = value("shot-favorite")
    /// v0.8 常用文件夹设置页（画板 533、534）：`--shot-favorites-seed=精修:inside:copy,不要:inside:move,/tmp/…:fixed:copy`
    /// 截图前换成这几个常用文件夹（只写进 `--defaults-suite` 指定的套件，不碰真实设置）；
    /// `--shot-favorites-edit=0:交付/精修` 在第 1 块的名字框里打这些字（名字不合法的样子），光标放进去
    static let favoritesSeed: String? = value("shot-favorites-seed")
    static let favoritesEdit: String? = value("shot-favorites-edit")
    /// v0.8 SP1（画板 529）：`--shot-copy-names=3` 摆出「已拷贝 3 个文件名」提示条
    static let copyNames: Int? = value("shot-copy-names").flatMap(Int.init)
    /// v0.8 新建文件夹（画板 525、526）：`--shot-new-folder=plain|dup|slash|empty|readonly|failed|after|sel`
    /// 摆出对话框的各个状态；dup 会在 /tmp 下的测试副本里先建一个“精修”，after 真的建“精修”（都只对 /tmp 下的测试副本）
    static let newFolder: String? = value("shot-new-folder")
    static let edit: String? = value("shot-edit")
    /// `--shot-angle=20`：拉直到这个角度，刻度尺开着；加 `--shot-angle-drag` 是正在拖刻度尺的样子
    static let editAngle: Double? = value("shot-angle").flatMap(Double.init)
    static let editAngleDragging = CommandLine.arguments.contains("--shot-angle-drag")
    static let editCrop: [Double]? = value("shot-crop").map { $0.split(separator: ",").compactMap { Double($0) } }
    static let editRatio: String? = value("shot-ratio")
    static let editResize: Int? = value("shot-resize").flatMap(Int.init)
    /// `--shot-view=grid`：切到图标视图；`--shot-select=2,5,7`：选中这几个（从 0 数）；`--shot-select=none`：不选；`--shot-grid-size=196`
    static let view: String? = value("shot-view")
    static let select: String? = value("shot-select")
    static let gridSize: Int? = value("shot-grid-size").flatMap(Int.init)
    static let windowSize: CGSize? = value("shot-window").flatMap { text in
        let parts = text.split(separator: "x").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
    }
    /// v0.8 `--shot-sidebar=overlay` 窗口窄、边栏自动收起时摆出临时浮出的样子（等窗口按 --shot-window 改好大小之后）
    static let sidebar: String? = value("shot-sidebar")
    /// v0.8 `--shot-context-menu=single|sidebar|slots|grid|rating` 启动后弹出右键菜单（画板 534、536、538）：大图的右键菜单、
    /// 边栏当前文件夹那一行的右键菜单（`sidebar:名字` 换成名字是这个的那一行）、它的“设为常用文件夹 ›”子菜单、图标视图选中项的右键菜单、大图右键菜单的“评星 ›”子菜单。截图时程序不在前，合成的右键点不出菜单，所以直接弹
    static let contextMenu: String? = value("shot-context-menu")
    /// v0.8 `--shot-eject-hover` 边栏里推出按钮摆成鼠标停在上面的样子（画板 517 ⑨）
    static let sidebarEjectHover = CommandLine.arguments.contains("--shot-eject-hover")
    /// v0.8 通栏（画板 517）：`--shot-sidebar-hover=名字` 摆成鼠标在边栏玻璃里、停在名字是这个的行上（那一行白 6%）；
    /// 写空（`--shot-sidebar-hover=`）只是鼠标在玻璃里
    static let sidebarHover: String? = value("shot-sidebar-hover")
    /// v0.8 通栏（画板 518、539 ④）：`--shot-sidebar-keys=tab,down,down` 启动后按这几个键（tab 进边栏、up / down / left / right / return），
    /// 键盘停下后不自动打开（等 0.5 秒打开的那一步不做）
    static let sidebarKeys: [String]? = value("shot-sidebar-keys").map { $0.split(separator: ",").map(String.init) }
    /// v0.8 送到常用文件夹之后的提示条（画板 535）：`--shot-fav-send=0` 启动后按一次第 1 个常用文件夹的键（从 0 数），
    /// `--shot-fav-send=0,0` 按两次（第二次出「已经有这张了」）。走真的送出流程，只对 /tmp 下的测试副本生效；
    /// 配合 `--shot-hold-flash` 让提示条一直留着。`--shot-fav-nocount` 摆成「那里现在有 N 项」半秒内没数完（网络盘慢）
    static let favoriteSend: [Int]? = value("shot-fav-send").map { $0.split(separator: ",").compactMap { Int($0) } }
    static let favoriteNoCount = CommandLine.arguments.contains("--shot-fav-nocount")
    /// v0.8 边栏“设为常用文件夹 ›”选了之后的提示条（画板 536）：`--shot-fav-set=2` 把当前文件夹设成第 3 个（从 0 数），走真的流程
    static let favoriteSet: Int? = value("shot-fav-set").flatMap(Int.init)
    /// v0.8 `--shot-folder-search=next|prev` 摆出底部“正在找下一个 / 上一个文件夹…”（画板 523，GO-19）
    static let folderSearch: String? = value("shot-folder-search")

    // MARK: v0.8 第二轮界面（技术方案第五部分 7.2）：准备提交里先只解析，各包在 ShotRunner 末尾自己那一段里摆

    /// `--shot-sidebar-pref=none|shown|hidden` 当作边栏偏好是“没存过 / 显示 / 收起”，不写进设置（画板 540、547）。
    /// `--shot-sidebar=docked`（上面 `sidebar` 的第三种值，画板 542 起）当作偏好是“显示”，也不写设置。都在 SidebarModel 建的时候摆
    static let sidebarPref: String? = value("shot-sidebar-pref")
    /// `--shot-path-menu` 启动后弹出路径菜单（画板 541）；`--shot-path-menu=dump` 把菜单项和键打印到标准输出
    static let pathMenu: String? = value("shot-path-menu") ?? (CommandLine.arguments.contains("--shot-path-menu") ? "show" : nil)
    /// `--shot-sidebar-drop=3` 摆成拖放目标指在边栏第 3 行（UI-44，画板 543；行号从 0 数，组标题也算一行）
    static let sidebarDrop: Int? = value("shot-sidebar-drop").flatMap(Int.init)
    /// `--shot-sort=name-desc` 摆成排序改过（画板 548，计数的排序标记）：方式 name / captureTime / modified，方向 asc / desc
    static let sort: String? = value("shot-sort")
    /// `--shot-zoom=1` 启动后放大到 100%（画板 555；数值是倍数）。TODO(乙)：还没有效果
    static let zoom: Double? = value("shot-zoom").flatMap(Double.init)
    /// `--shot-zoom-in=2` 启动后按两次“放大”（2026-12-20 画板 565：极光图放大到占满照片区时看氛围）
    static let zoomInSteps: Int? = value("shot-zoom-in").flatMap(Int.init)
    /// `--shot-ambient=off` 当作“环境光背景”关，不写进设置（UI-50）。TODO(乙)：还没有效果
    static let ambientOff = value("shot-ambient") == "off"
    /// `--shot-error=unreadable` 跳到文件夹里第一个打不开的文件（画板 553，也可以直接打开坏文件）
    static let error: String? = value("shot-error")

    // MARK: v0.8 第六部分（技术方案 8.3）：第 0 步先只解析，各包在 ShotRunner 末尾“第六部分”自己那一段里摆

    /// `--shot-grid-folders=夹具名` 打开带子文件夹的测试文件夹（画板 556、557、562、563）。TODO(甲)：还没有效果
    static let gridFolders: String? = value("shot-grid-folders")
    /// `--shot-select=folder:1,folder:2,item:3,item:4,item:5` 选中这几个文件夹格子和照片格子（各自从 0 数，画板 558）。
    /// 带了 folder: / item: 前缀才是这一种；不带前缀的老写法（2,5,7、all、none）照旧走 select。TODO(甲)：还没有效果
    static let selectEntries: [ShotGridPick]? = ShotGridPick.parse(select)
    /// `--shot-context-menu=folder:名字` 弹名字是这个的文件夹格子的右键菜单（画板 559）。TODO(甲)：还没有效果
    static let contextMenuFolder: String? = contextMenu.flatMap { $0.hasPrefix("folder:") ? String($0.dropFirst("folder:".count)) : nil }
    /// `--shot-sidebar-drop=folder-between:2`（文件夹格子拖到个人收藏第 2 行上面的行间，行号从 0 数，只数个人收藏里的项）、
    /// `--shot-sidebar-drop=folder-below`（拖到这一组下面的空白处）：摆出插入线（画板 560）。
    /// 老写法 `--shot-sidebar-drop=3` 照旧走 sidebarDrop
    static let sidebarFolderDrop: ShotFolderDrop? = ShotFolderDrop.parse(value("shot-sidebar-drop"))
    /// `--shot-drop=tile:名字` 摆成照片拖到名字是这个的文件夹格子上停住（画板 561）。TODO(甲)：还没有效果
    static let dropTile: String? = value("shot-drop").flatMap { $0.hasPrefix("tile:") ? String($0.dropFirst("tile:".count)) : nil }
    /// `--shot-video-pager=shown|hidden` 看视频、留白不够时翻页键跟控制条一起显示 / 一起淡出的两种样子（画板 552）。
    /// 画板 553 的灰色缩放用已有的 `--shot-error`。路径菜单开着时放键的 `--shot-path-menu-keys` 见 ShotRunner“第六部分 丙”
    static let videoPager: String? = value("shot-video-pager")
    #else
    static let gridFolders: String? = nil
    static let selectEntries: [ShotGridPick]? = nil
    static let contextMenuFolder: String? = nil
    static let sidebarFolderDrop: ShotFolderDrop? = nil
    static let dropTile: String? = nil
    static let videoPager: String? = nil
    static let sidebarPref: String? = nil
    static let pathMenu: String? = nil
    static let sidebarDrop: Int? = nil
    static let sort: String? = nil
    static let zoom: Double? = nil
    static let zoomInSteps: Int? = nil
    static let ambientOff = false
    static let error: String? = nil
    static let favoriteSend: [Int]? = nil
    static let favoriteNoCount = false
    static let favoriteSet: Int? = nil
    static let sidebar: String? = nil
    static let contextMenu: String? = nil
    static let sidebarEjectHover = false
    static let sidebarHover: String? = nil
    static let sidebarKeys: [String]? = nil
    static let folderSearch: String? = nil
    static let view: String? = nil
    static let select: String? = nil
    static let gridSize: Int? = nil
    static let settingsPane: String? = nil
    static let hoverFraction: Double? = nil
    static let dropPath: String? = nil
    static let openSettings = false
    static let openInfo = false
    static let deleteState: String? = nil
    static let fullScreenState: String? = nil
    static let fillState: String? = nil
    static let dumpMenus = false
    static let windowSize: CGSize? = nil
    static let rating: Int? = nil
    static let showStars = false
    static let hint: String? = nil
    static let stripHidden = false
    static let seedRatings = false
    static let holdFlash = false
    static let update: String? = nil
    static let formats: String? = nil
    static let filterSpec: String? = nil
    static let filterPanel = false
    static let captureOpen: Int? = nil
    static let filterHover = false
    static let filterClear = false
    static let live: String? = nil
    static let peek: String? = nil
    static let funnel: String? = nil
    static let cheatSheet = false
    static let keys: String? = nil
    static let shiftRate = false
    static let keysScroll: String? = nil
    static let screenHeight: CGFloat? = nil
    static let favorite: String? = nil
    static let favoritesSeed: String? = nil
    static let favoritesEdit: String? = nil
    static let copyNames: Int? = nil
    static let newFolder: String? = nil
    static let edit: String? = nil
    static let editAngle: Double? = nil
    static let editAngleDragging = false
    static let editCrop: [Double]? = nil
    static let editRatio: String? = nil
    static let editResize: Int? = nil
    #endif

    /// 调试顶部栏收缩：环境变量 YILAN_LOG_TOPBAR=1 时把宽度和选中的档位打到标准输出
    static func logTopBar(width: CGFloat, widths: TopBarWidths, tier: TopBarTier) {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["YILAN_LOG_TOPBAR"] != nil else { return }
        print("topbar w=\(width) \(widths) -> \(tier)")
        #endif
    }

    /// v0.8 第二轮界面的截图参数有没有给（ShotRunner.run 看到它才去等文件夹打开、再交给各包摆）
    static var round2Shot: Bool {
        sidebarPref != nil || sidebar == "docked" || pathMenu != nil || sidebarDrop != nil || sort != nil || zoom != nil
            || ambientOff || error != nil
    }

    /// v0.8 第六部分的截图参数有没有给（ShotRunner.run 看到它才去等文件夹打开、再交给各包摆）
    static var folderShot: Bool {
        gridFolders != nil || selectEntries != nil || contextMenuFolder != nil || sidebarFolderDrop != nil || dropTile != nil
            || videoPager != nil
    }

    /// 截图时不让控件自动隐藏
    static var keepsChrome: Bool { hoverFraction != nil || openInfo || deleteState != nil || showStars || edit != nil || peek != nil }
    static var anyRatingShot: Bool {
        rating != nil || showStars || hint != nil || stripHidden || seedRatings || filterSpec != nil || filterPanel || update != nil
            || edit != nil || live != nil || peek != nil || cheatSheet || favorite != nil || copyNames != nil || newFolder != nil
            || favoriteSend != nil || favoriteSet != nil
    }
}

/// `--shot-select=folder:1,item:3` 里的一项（v0.8 第六部分）：第几个文件夹格子、第几张照片（各自从 0 数）
enum ShotGridPick: Equatable, Sendable {
    case folder(Int)
    case item(Int)

    /// 没有 folder: / item: 前缀（老写法）返回 nil；认不出的项跳过
    static func parse(_ text: String?) -> [ShotGridPick]? {
        guard let text, text.contains(":") else { return nil }
        let picks = text.split(separator: ",").compactMap { token -> ShotGridPick? in
            let parts = token.split(separator: ":")
            guard parts.count == 2, let n = Int(parts[1]), n >= 0 else { return nil }
            switch parts[0] {
            case "folder": return .folder(n)
            case "item": return .item(n)
            default: return nil
            }
        }
        return picks.isEmpty ? nil : picks
    }
}

/// `--shot-sidebar-drop=folder-between:2` / `folder-below`（v0.8 第六部分，画板 560）：文件夹格子拖到个人收藏的哪个落点
enum ShotFolderDrop: Equatable, Sendable {
    /// 第 n 行上面的行间（只数个人收藏里的项，从 0 数）
    case between(Int)
    /// 这一组下面的空白处（插到最后）
    case below

    /// 老写法（数字）和别的写法返回 nil
    static func parse(_ text: String?) -> ShotFolderDrop? {
        guard let text else { return nil }
        if text == "folder-below" { return .below }
        let prefix = "folder-between:"
        if text.hasPrefix(prefix), let n = Int(text.dropFirst(prefix.count)), n >= 0 { return .between(n) }
        return nil
    }
}

extension ShotHooks {
    /// `--shot-favorites-seed` 写的常用文件夹（技术方案第三部分 6.4）；没有这个参数返回 nil。
    /// 每一项“名字或路径:种类:方式”，种类 fixed / inside / beside，方式 move / copy；路径以“/”开头
    static func seededFavorites() -> [FavoriteFolder]? {
        guard let seed = favoritesSeed else { return nil }
        return seed.split(separator: ",").compactMap { entry -> FavoriteFolder? in
            let parts = entry.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3, let place = FavoriteFolder.Place(rawValue: parts[1]),
                  let mode = FavoriteFolder.Mode(rawValue: parts[2]) else { return nil }
            var folder = place == .fixed ? FavoriteFolder(url: URL(fileURLWithPath: parts[0])) : FavoriteFolder(place: place, name: parts[0])
            folder.mode = mode
            return folder
        }
    }

    /// 截图时换成假的系统接口；平时返回 nil
    @MainActor
    static func formatsModel() -> DefaultHandlers? {
        #if DEBUG
        guard let state = formats else { return nil }
        return FormatsShot.make(state)
        #else
        return nil
        #endif
    }
}

#if DEBUG
/// 文件格式页截图用的假数据
@MainActor
enum FormatsShot {
    static func app(_ id: String, _ path: String) -> AppRef {
        AppRef(bundleID: id, path: path, name: FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: ""))
    }
    static let preview = app("com.apple.Preview", "/System/Applications/Preview.app")
    static let quickTime = app("com.apple.QuickTimePlayerX", "/System/Applications/QuickTime Player.app")
    static let safari = app("com.apple.Safari", "/Applications/Safari.app")
    static let captureOne = app("com.captureone.captureone16", "/Applications/Capture One.app")
    static let iina = app("com.colliderli.iina", "/Applications/IINA.app")

    static func make(_ state: String) -> DefaultHandlers {
        let me = WorkspaceHandlerSystem.ref(for: Bundle.main.bundleURL)
            ?? AppRef(bundleID: "com.yilan.viewer", path: Bundle.main.bundlePath, name: "Yilan")
        // 全新安装的样子：图片和 RAW 由预览打开，WebP、SVG 由 Safari，视频由 QuickTime
        var base: [HandlerFormat: AppRef] = [:]
        for f in HandlerFormat.allCases {
            base[f] = f.group == .videos ? quickTime : (f == .webp || f == .svg ? safari : preview)
        }
        if state != "fresh" {
            base[.png] = captureOne; base[.cr3] = captureOne; base[.dng] = captureOne; base[.mp4] = iina
        }
        var on: Set<HandlerFormat> = []
        switch state {
        case "fresh": break
        case "group": on = Set(HandlerFormat.Group.images.formats)
        case "mixed": on = [.jpeg, .heic, .heif, .arw, .mov]
        case "restored": on = [.jpeg, .heic, .mov, .png]
        case "restoreall": on = Set(HandlerFormat.allCases)
        default: on = [.jpeg, .heic, .mov]
        }
        var handlers: [String: AppRef] = [:]
        for f in HandlerFormat.allCases { handlers[f.typeIdentifier] = on.contains(f) ? me : base[f] }
        let system = FakeHandlerSystem(handlers: handlers, installed: [preview, quickTime, safari, captureOne, iina, me])
        let store = UserDefaults(suiteName: "yilan-shot-formats")!
        store.removePersistentDomain(forName: "yilan-shot-formats")
        // 之前记下的应用：PNG 原来是 Capture One；全部还原时有几种不知道原来是谁
        var previous: [String: AppRef] = [HandlerFormat.png.typeIdentifier: captureOne]
        if state == "restoreall" {
            for f in HandlerFormat.allCases where ![.heif, .bmp, .rw2, .m4v].contains(f) { previous[f.typeIdentifier] = base[f] }
        }
        store.set(try? JSONEncoder().encode(previous), forKey: DefaultHandlers.previousKey)
        let model = DefaultHandlers(system: system, store: store, selfApp: me)
        model.noteSeconds = 3600
        model.bannerSeconds = 3600
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            switch state {
            case "justset": await model.setSwitch(.png, on: true)
            case "restored": await model.setSwitch(.png, on: false)
            case "declined":
                system.declines = [HandlerFormat.png.typeIdentifier]
                await model.setSwitch(.png, on: true)
            case "confirm": model.requestAll(on: true)
            case "restoreall":
                model.requestAll(on: false)
                await model.runPlan()
            case "progress":
                let plan: [HandlerFormat] = HandlerFormat.allCases.filter { !model.isYilan($0) }
                var notes: [HandlerFormat: DefaultHandlers.Note] = [:]
                for (i, f) in plan.enumerated() { notes[f] = i < 3 ? nil : (i == 3 ? .busy : .waiting) }
                for f in plan.prefix(3) { system.handlers[f.typeIdentifier] = me }
                model.refresh()
                model.shotSet(banner: .init(kind: .progress, text: String(localized: "正在设置 \(4) / \(plan.count)（\(plan[3].name)）· 请在 macOS 弹出的对话框里选择")),
                              notes: notes, busy: true)
            default: break
            }
        }
        return model
    }
}
#endif
