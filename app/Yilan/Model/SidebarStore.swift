import Foundation

// 边栏设置的读写（技术方案第二部分做法 A15 和第 3 节，SB-171 至 SB-174）。
// 全部存在一览自己的设置里（AppDefaults.store，和其他设置同一个域），不往用户的任何文件夹里写东西。
// 读法照 0.7 FavoriteFolders.decode 的规矩：读不出来当成默认，不弹报错，一览照常打开。

/// “个人收藏”的一项（SB-51 至 SB-62、SB-149、SB-189）
struct SidebarFavorite: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case home, desktop, downloads, pictures, folder }
    /// UUID 字符串（默认四项用固定的 id，移除后再拖进来是普通文件夹）
    var id: String
    var kind: Kind
    /// 最后一次知道的路径；home 等四种不用，运行时按系统给的路径算
    var path: String
    /// 自己加的：最后一次知道的名字
    var name: String?
    /// 自己加的、并且读成功过之后才有（不在受保护位置里的，加入时就建）
    var bookmark: Data?
    /// 在网络盘上：smb://server/share（SB-149）
    var server: String?

    init(id: String = UUID().uuidString, kind: Kind, path: String = "", name: String? = nil, bookmark: Data? = nil, server: String? = nil) {
        self.id = id
        self.kind = kind
        self.path = path
        self.name = name
        self.bookmark = bookmark
        self.server = server
    }

    /// 默认四项（SB-51）：个人文件夹、桌面、下载、图片；“文稿”不在默认里
    static let defaults: [SidebarFavorite] = [
        SidebarFavorite(id: "home", kind: .home),
        SidebarFavorite(id: "desktop", kind: .desktop),
        SidebarFavorite(id: "downloads", kind: .downloads),
        SidebarFavorite(id: "pictures", kind: .pictures),
    ]

    /// 这一项现在的路径：默认四项按个人文件夹拼（只拼路径，不碰盘）
    func resolvedPath(home: String) -> String {
        let h = VolumeTable.normalized(home)
        switch kind {
        case .home: return h
        case .desktop: return h + "/Desktop"
        case .downloads: return h + "/Downloads"
        case .pictures: return h + "/Pictures"
        case .folder: return VolumeTable.normalized(path)
        }
    }

    /// 显示的名字（SB-52、SB-T09 至 SB-T12）：个人文件夹显示账户的个人文件夹名，英文界面也一样；不取 FileManager.displayName（要碰盘）
    func displayName(home: String) -> String {
        switch kind {
        case .home: return (VolumeTable.normalized(home) as NSString).lastPathComponent
        case .desktop: return String(localized: "sidebar.favorite.desktop", defaultValue: "桌面", comment: "边栏默认收藏（SB-T09）")
        case .downloads: return String(localized: "sidebar.favorite.downloads", defaultValue: "下载", comment: "边栏默认收藏（SB-T10）")
        case .pictures: return String(localized: "sidebar.favorite.pictures", defaultValue: "图片", comment: "边栏默认收藏（SB-T11）")
        case .folder:
            // 存的名字就是文件夹名（加入时、改名后记的）时按显示的名字写：拖进来的“文稿”写“文稿”，盘的根写卷名（SB-221、SB-222）；
            // 存的是卷名（盘本身拖进来，SB-189）照写
            let p = VolumeTable.normalized(path)
            let last = p == "/" ? "/" : (p as NSString).lastPathComponent
            if let name, !name.isEmpty, name != last { return name }
            return FolderDisplayName.name(ofPath: p, home: home)
        }
    }

    /// 图标（SF Symbols；不读盘取图标）
    var symbol: String {
        switch kind {
        case .home: "house"
        case .desktop: "desktopcomputer"
        case .downloads: "arrow.down.circle"
        case .pictures: "photo"
        case .folder: "folder"
        }
    }
}

/// 用户展开过的一层（SB-79）：按“根 + 路径”记，同一个文件夹在两棵树里的展开状态不串
struct SidebarExpandedRecord: Codable, Hashable, Sendable {
    /// "fav:<收藏的 id>" 或 "vol:<卷的 UUID，没有就是挂载点>"
    var root: String
    var path: String
}

/// 读写边栏的五个设置键（AppSettings.Key.sidebar*）
@MainActor
struct SidebarStore {
    let defaults: UserDefaults

    // MARK: 开关、宽度

    /// 用户的选择：没有这个键（新装、从 0.7 升级）当作收起（v0.8 第二轮 UI-01，改 SB-27；存过的照用）
    var visible: Bool {
        get { defaults.object(forKey: AppSettings.Key.sidebarVisible) as? Bool ?? false }
        nonmutating set { defaults.set(newValue, forKey: AppSettings.Key.sidebarVisible) }
    }

    /// 没有或越界 → 232（SB-173）
    var width: CGFloat {
        get { SidebarLayout.storedWidth(defaults.object(forKey: AppSettings.Key.sidebarWidth) as? Double) }
        nonmutating set { defaults.set(Double(SidebarLayout.clampWidth(newValue)), forKey: AppSettings.Key.sidebarWidth) }
    }

    // MARK: 个人收藏

    /// 没有 → 默认四项；整份坏了 → 默认四项（SB-173）；某一项坏了只丢那一项；空数组 = 用户全移除了（SB-59）
    func favorites() -> [SidebarFavorite] {
        guard let data = defaults.data(forKey: AppSettings.Key.sidebarFavorites) else { return SidebarFavorite.defaults }
        return Self.decodeFavorites(data) ?? SidebarFavorite.defaults
    }

    func saveFavorites(_ list: [SidebarFavorite]) {
        defaults.set(Self.encode(list), forKey: AppSettings.Key.sidebarFavorites)
    }

    /// nil = 整份读不出来
    nonisolated static func decodeFavorites(_ data: Data) -> [SidebarFavorite]? {
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
        var seen = Set<String>()
        return raw.compactMap { element in
            guard let one = try? JSONSerialization.data(withJSONObject: element),
                  let fav = try? JSONDecoder().decode(SidebarFavorite.self, from: one),
                  !fav.id.isEmpty, fav.kind != .folder || !fav.path.isEmpty, seen.insert(fav.id).inserted
            else { return nil }
            return fav
        }
    }

    // MARK: 展开过的层

    /// 没有或坏了 → 都不展开（SB-173）
    func expanded() -> [SidebarExpandedRecord] {
        guard let data = defaults.data(forKey: AppSettings.Key.sidebarExpanded),
              let list = try? JSONDecoder().decode([SidebarExpandedRecord].self, from: data) else { return [] }
        return list
    }

    func saveExpanded(_ list: [SidebarExpandedRecord]) {
        let sorted = list.sorted { ($0.root, $0.path) < ($1.root, $1.path) }
        defaults.set(Self.encode(sorted), forKey: AppSettings.Key.sidebarExpanded)
    }

    // MARK: 授权记录

    func grants() -> ProtectionGrants { ProtectionGrants.decode(defaults.data(forKey: AppSettings.Key.sidebarGrants)) }

    func saveGrants(_ grants: ProtectionGrants) { defaults.set(grants.encoded(), forKey: AppSettings.Key.sidebarGrants) }

    /// JSON 一律键排序输出（同样内容字节一样）
    nonisolated static func encode<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(value)) ?? Data()
    }
}
