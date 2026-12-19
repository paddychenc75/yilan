import Foundation

// 路径菜单的数据（v0.8 FT18，技术方案第五部分 3.2，规格 GO-77 至 GO-91）。
// 菜单内容只按当前文件夹的路径文字算（GO-81）：名字用启动时读好的显示名表（FolderDisplayName），盘根看卷表，
// 图标用 SF Symbols 的名字。不列目录、不读文件、不碰盘；选了某一项以后才走现有的 open、goEnclosingFolder、goSiblingFolder。

/// 路径菜单里有什么（纯数据，PathMenuContentTests 直接核对）
struct PathMenuContent: Equatable {
    /// 一层文件夹：路径、显示名、图标（SF Symbols 的名字）
    struct Folder: Equatable {
        let url: URL
        let name: String
        let symbol: String
    }

    /// 菜单里写的键（从“设置 › 快捷键”读，GO-80）；没有键的是 nil
    struct Keys: Equatable {
        var parent: MenuShortcut?
        var previous: MenuShortcut?
        var next: MenuShortcut?
        var sidebar: MenuShortcut?
    }

    /// ① 当前文件夹（打勾）
    let current: Folder
    /// ④ 上层文件夹：从上一级起一层层往上到这个盘的根；当前就是盘根时为空（GO-82）
    let ancestors: [Folder]
    /// ③ 上一个 / 下一个文件夹能不能选（盘根、批量中是灰的，GO-82、GO-88 ①）
    let siblingEnabled: Bool
    /// ④ 上层各项能不能选（批量中是灰的，GO-88 ①）
    let ancestorsEnabled: Bool
    /// ⑤ “显示文件夹边栏”：只有边栏没显示时才有（GO-78 ⑤）
    let showsSidebarItem: Bool
    /// 铺满、全屏时“显示文件夹边栏”是灰的（GO-89）
    let sidebarItemEnabled: Bool
    let keys: Keys

    /// 按路径文字算菜单（GO-78、GO-81、GO-82）。
    /// - folder：当前文件夹
    /// - volumes：卷表（挂载点、卷名、图标）；“/”的名字也从 names 里取
    /// - names：挂载点 → 卷名（nil 用 FolderDisplayName 记着的那一份）
    /// - sidebarShown：边栏此刻显示着（停靠或浮出）
    /// - canSwitch：现在能换文件夹（批量中、编辑中为 false）
    /// - canToggleSidebar：边栏开关此刻能用（铺满、全屏时为 false）
    static func make(folder: URL, volumes: [VolumeInfo], names: [String: String]? = nil, home: String = NSHomeDirectory(),
                     keymap: Keymap, sidebarShown: Bool, canSwitch: Bool, canToggleSidebar: Bool) -> PathMenuContent {
        let mountPoints = volumes.map { VolumeTable.normalized($0.mountPoint) }
        func isRoot(_ p: String) -> Bool { isVolumeRoot(p, mountPoints: mountPoints) }
        func folderInfo(_ p: String) -> Folder {
            Folder(url: URL(fileURLWithPath: p, isDirectory: true),
                   name: FolderDisplayName.name(ofPath: p, home: home, volumes: names),
                   symbol: symbol(p, home: home, volumes: volumes))
        }
        let path = VolumeTable.normalized(folder.standardizedFileURL.path)
        var ancestors: [Folder] = []
        var p = path
        while !isRoot(p) {
            let parent = (p as NSString).deletingLastPathComponent
            // 到了“/”还没碰到盘根（不该发生）也停
            guard !parent.isEmpty, parent != p else { break }
            ancestors.append(folderInfo(parent))
            p = parent
        }
        let atRoot = isRoot(path)
        func key(_ a: ShortcutAction) -> MenuShortcut? { keymap.menuKey(for: a)?.menuShortcut }
        return PathMenuContent(
            current: folderInfo(path), ancestors: ancestors,
            siblingEnabled: canSwitch && !atRoot, ancestorsEnabled: canSwitch,
            showsSidebarItem: !sidebarShown, sidebarItemEnabled: canToggleSidebar,
            keys: Keys(parent: key(.folderEnclosing), previous: key(.folderPrevious), next: key(.folderNext), sidebar: key(.sidebarToggle)))
    }

    /// 盘根（GO-24、GO-33）：“/”、/Volumes 下的一层、卷表里的挂载点。只看路径文字
    static func isVolumeRoot(_ normalizedPath: String, mountPoints: [String]) -> Bool {
        let p = normalizedPath
        if p == "/" || (p as NSString).deletingLastPathComponent == "/Volumes" { return true }
        return mountPoints.contains(p)
    }

    /// 图标：盘根用卷的图标，个人文件夹、桌面、下载、图片用边栏收藏的同一个图标，其余是文件夹（不读盘取图标）
    static func symbol(_ p: String, home: String, volumes: [VolumeInfo]) -> String {
        if p == "/" { return "internaldrive" }
        if let volume = volumes.first(where: { VolumeTable.normalized($0.mountPoint) == p }) { return volume.symbol }
        if (p as NSString).deletingLastPathComponent == "/Volumes" { return "externaldrive" }
        let h = VolumeTable.normalized(home)
        switch p {
        case h: return "house"
        case h + "/Desktop": return "desktopcomputer"
        case h + "/Downloads": return "arrow.down.circle"
        case h + "/Pictures": return "photo"
        default: return "folder"
        }
    }
}

/// 在路径菜单里选了什么
enum PathMenuChoice: Equatable {
    /// 当前文件夹：什么都不变（GO-85）
    case current
    /// 上层文件夹里的一项（GO-83）
    case ancestor(URL)
    /// 上一个 / 下一个文件夹（GO-84）
    case sibling(forward: Bool)
    /// 显示文件夹边栏（GO-86）
    case showSidebar
}

extension BrowserModel {
    /// 此刻的路径菜单；没有打开文件夹（欢迎页）时没有（GO-89）
    var pathMenuContent: PathMenuContent? {
        guard hasOpenedFolder, let folder = folderURL else { return nil }
        return PathMenuContent.make(folder: folder, volumes: sidebar.volumes, keymap: keymapStore.keymap,
                                    sidebarShown: sidebarPresentation.visible, canSwitch: canSwitchFolder,
                                    canToggleSidebar: canToggleSidebar)
    }

    /// 点了文件夹名按钮（GO-77、GO-88 ②、GO-90）：编辑中不打开菜单，出警告条；能打开时先关掉别的弹出层。返回 false = 不弹
    func pathMenuWillOpen() -> Bool {
        if edit != nil {
            warnUnsavedEditOnFolderSwitch()
            return false
        }
        guard pathMenuContent != nil else { return false }
        if filterPanelOpen { closeFilterPanel() }
        rotationMenuOpen = false
        return true
    }

    /// 选了路径菜单里的一项（GO-83 至 GO-86）。规则和 ⌘↑、⌥⌘↑ ⌥⌘↓、⌃⌘S 完全一样
    func choosePathMenuItem(_ choice: PathMenuChoice) {
        switch choice {
        case .current:
            break
        case .ancestor(let url):
            guard let folder = folderURL else { return }
            let parent = folder.standardizedFileURL.deletingLastPathComponent()
            if VolumeTable.normalized(url.standardizedFileURL.path) == VolumeTable.normalized(parent.path) {
                goEnclosingFolder()   // 上一级：就是 ⌘↑（GO-83 ①）
                return
            }
            // 更上面的某一层：直接打开，边栏展开到它，刚才的路径列在它下面（GO-83 ②）；读不了照 GO-35，和 ⌘↑ 同一条路
            guard canGoEnclosing else { return }
            sidebar.expandWhenOpened(url)
            open(url, asFolder: true, via: .enclosing)
        case .sibling(let forward):
            goSiblingFolder(forward: forward)
        case .showSidebar:
            showSidebarFromCard()
        }
    }
}
