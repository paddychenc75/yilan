import Foundation

/// 常用文件夹（v0.7 TF1，技术方案第五部分 3.6）：设置里最多 3 个，菜单项和 ⌥1–⌥3 把文件直接送过去。
/// 存的是路径，不是书签：文件夹被改名、挪走后要算「找不到」（TF-15、TF-77），书签会跟过去。
/// 存成对象（`[{"path": …}]`），以后开沙盒要加书签字段时不用迁移。
/// **常用文件夹对磁盘的探测（在不在、能不能写）只在这个文件里**；别处只拿 `FavoriteFolder.url`
struct FavoriteFolder: Codable, Equatable, Sendable, Identifiable {
    /// 标准化后的路径（standardizedFileURL.path）
    var path: String

    init(path: String) {
        self.path = path
    }

    init(url: URL) {
        path = url.standardizedFileURL.path
    }

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    /// 文件夹自己的名字，不能另外起名（TF-06）
    var name: String { url.lastPathComponent }
    /// 主目录写成「~」（TF-07），同 RecentFolder.displayPath
    var displayPath: String { (path as NSString).abbreviatingWithTildeInPath }
}

enum FavoriteFolders {
    /// 最多几个（TF-01）
    static let limit = 3

    enum AddResult: Equatable, Sendable {
        /// 新的列表（「更改…」选到它自己原来那个时，列表不变也算这一种）
        case added([FavoriteFolder])
        /// 已经在列表里（TF-12）：列表不变，不提示
        case duplicate
        /// 不能写（TF-99）：列表不变，那一行下面出黄字
        case readOnly(name: String)
        /// 已经满 3 个，不能再添加
        case full
    }

    enum State: Sendable, Equatable { case ok, missing, readOnly }

    /// 能不能写、是不是同一个文件夹：测试里换成假的
    struct Probe: Sendable {
        var isWritable: @Sendable (URL) -> Bool
        var same: @Sendable (URL, URL) -> Bool

        /// 只看不写（TF-99）：卷的只读标志 + access(W_OK)，不在文件夹里新建任何东西
        static let live = Probe(isWritable: { SafeReplace.isWritable(folder: $0) },
                                same: { BrowserModel.sameFolder($0, $1) })
    }

    /// 校验并返回新列表（纯函数，不改设置）。index 为 nil 是「添加文件夹…」，加在最后（TF-10）；
    /// 否则是「更改…」第几个，位置和键帽不变（TF-11）
    static func setting(_ url: URL, at index: Int?, in list: [FavoriteFolder], probe: Probe = .live) -> AddResult {
        let folder = FavoriteFolder(url: url)
        if let index, list.indices.contains(index), probe.same(list[index].url, folder.url) {
            // 「更改…」选到它自己原来那个：没变
            return .added(list)
        }
        // 同一个文件夹不能加两次：末尾有没有「/」、是不是经过替身都算同一个（TF-12）
        if list.enumerated().contains(where: { $0.offset != index && probe.same($0.element.url, folder.url) }) { return .duplicate }
        if index == nil, list.count >= limit { return .full }
        guard probe.isWritable(folder.url) else { return .readOnly(name: folder.name) }
        var next = list
        if let index, next.indices.contains(index) {
            next[index] = folder
        } else {
            next.append(folder)
        }
        return .added(next)
    }

    /// 「移除」：后面的往前补，键帽跟着新位置变（TF-13）。磁盘上什么都不动
    static func removing(_ index: Int, from list: [FavoriteFolder]) -> [FavoriteFolder] {
        guard list.indices.contains(index) else { return list }
        var next = list
        next.remove(at: index)
        return next
    }

    /// 在不在、能不能写。碰磁盘的只有这一个函数，要在后台调用（盘断开时可能慢）
    nonisolated static func state(of folder: FavoriteFolder) -> State {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { return .missing }
        return SafeReplace.isWritable(folder: folder.url) ? .ok : .readOnly
    }

    /// 菜单里的名字：超过 16 个字符时从中间省略（TF-21），省略后仍是 16 个字符（前 8 个 + … + 后 7 个）。
    /// 按 Character 数，表情、组合字符不会被切开
    static func menuName(_ name: String) -> String {
        let chars = Array(name)
        guard chars.count > 16 else { return name }
        return String(chars.prefix(8)) + "…" + String(chars.suffix(7))
    }

    // MARK: - 存储（UserDefaults 键 favoriteFolders，JSON Data）

    static func encode(_ list: [FavoriteFolder]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try? encoder.encode(Array(list.prefix(limit)))
    }

    /// 读不出来（没存过、不是 JSON）当成一个都没设；多于 3 个只取前 3 个
    static func decode(_ data: Data?) -> [FavoriteFolder] {
        guard let data, let list = try? JSONDecoder().decode([FavoriteFolder].self, from: data) else { return [] }
        return Array(list.filter { !$0.path.isEmpty }.prefix(limit))
    }
}
