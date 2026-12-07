import Foundation

/// 常用文件夹（v0.7 TF1，技术方案第五部分 3.6）：设置里最多 3 个，菜单项和 ⌥1–⌥3 把文件直接送过去。
/// 存的是路径，不是书签：文件夹被改名、挪走后要算「找不到」（TF-15、TF-77），书签会跟过去。
/// 存成对象（`[{"path": …, "volume": …}]`），以后开沙盒要加书签字段时不用迁移。
/// **常用文件夹对磁盘的探测（在不在、能不能写、在哪块卷上）只在这个文件里**；别处只拿 `FavoriteFolder.url`
struct FavoriteFolder: Codable, Equatable, Sendable, Identifiable {
    /// 标准化后的路径（standardizedFileURL.path）
    var path: String
    /// 添加 / 更改时它所在卷的标识（volumeUUIDString，D4-1 审查修正第 1 条）。两块卷名相同的盘挂载顺序变了，
    /// 「/Volumes/Photos 1/精选」会指到另一块盘上，路径对得上也要算找不到。
    /// 可选：取不到（某些网络盘）或旧数据没有这个字段时为 nil，只比路径；nil 时 JSON 里不写这个键
    var volume: String?

    init(path: String, volume: String? = nil) {
        self.path = path
        self.volume = volume
    }

    /// 只记路径，不碰磁盘。卷标识由 FavoriteFolders.setting 在添加 / 更改时经 Probe 取
    init(url: URL, volume: String?) {
        path = url.standardizedFileURL.path
        self.volume = volume
    }

    init(url: URL) {
        self.init(url: url, volume: nil)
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

    /// 能不能写、是不是同一个文件夹、在哪块卷上：测试里换成假的
    struct Probe: Sendable {
        var isWritable: @Sendable (URL) -> Bool
        var same: @Sendable (URL, URL) -> Bool
        /// 所在卷的标识，取不到为 nil（D4-1 审查修正第 1 条）。默认不取，旧的测试探针照旧只比路径
        var volume: @Sendable (URL) -> String? = { _ in nil }

        /// 只看不写（TF-99）：卷的只读标志 + access(W_OK)，不在文件夹里新建任何东西
        static let live = Probe(isWritable: { SafeReplace.isWritable(folder: $0) },
                                same: { BrowserModel.sameFolder($0, $1) },
                                volume: { FavoriteFolders.liveVolume($0) })
    }

    /// 文件夹所在卷的标识（URLResourceKey.volumeUUIDStringKey）。不在、取不到、是空串时为 nil
    nonisolated static func liveVolume(_ url: URL) -> String? {
        let id = (try? url.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString
        return id?.isEmpty == false ? id : nil
    }

    /// 校验并返回新列表（纯函数，不改设置）。index 为 nil 是「添加文件夹…」，加在最后（TF-10）；
    /// 否则是「更改…」第几个，位置和键帽不变（TF-11）
    static func setting(_ url: URL, at index: Int?, in list: [FavoriteFolder], probe: Probe = .live) -> AddResult {
        var folder = FavoriteFolder(url: url)
        // 记下此刻所在的卷：用户亲手选的这一刻是唯一可信的时机（D4-1 审查修正第 1 条）
        folder.volume = probe.volume(folder.url)
        if let index, list.indices.contains(index), probe.same(list[index].url, folder.url),
           list[index].volume == nil || folder.volume == nil || list[index].volume == folder.volume {
            // 「更改…」选到它自己原来那个：没变（现在取不到卷标识时保留原来记的）。原来记的卷和现在的不同
            // （同名的另一块盘挂到了这个路径），用户在「找不到」的这一行重新选它，就是要改指这块盘：不进这里，往下走，换成新记的卷
            if list[index].volume == nil, folder.volume != nil {
                // 旧数据没记卷：用户刚亲手选过它，顺便补上（只在这里补，见 decode 的说明）
                var next = list
                next[index] = folder
                return .added(next)
            }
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

    /// 在不在、能不能写。碰磁盘的只有这一个函数，要在后台调用（盘断开时可能慢）。
    /// 记了卷标识的，路径上现在那块卷的标识对不上（同名的另一块盘）也算找不到，走 TF-77 的警告条和设置里「找不到」的样子；
    /// 现在取不到标识（某些网络盘）或没记过的，只比路径（D4-1 审查修正第 1 条）。volume 在测试里换成假的
    nonisolated static func state(of folder: FavoriteFolder,
                                  volume: @Sendable (URL) -> String? = { FavoriteFolders.liveVolume($0) }) -> State {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else { return .missing }
        if let expected = folder.volume, let now = volume(folder.url), now != expected { return .missing }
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
        // 键按字母排（path 在 volume 前），每次存出来的字节一样
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return try? encoder.encode(Array(list.prefix(limit)))
    }

    /// 读不出来（没存过、不是 JSON）当成一个都没设；多于 3 个只取前 3 个。
    /// 坏的路径丢掉（D4-1 审查修正第 3 条）：不以「/」开头的（相对路径会跟着当前目录变）；含「.」「..」这一段的
    /// （自己存的都是标准化后的，不会有，有就是被改过，「/Volumes/x/..」实际指到上一层）；标准化后名字是「.」「..」的。
    /// 卷标识是空串的当没记。旧数据没有卷标识的不在这里补：此刻挂在这个路径上的未必是当初那块盘，
    /// 补上反而把错的盘认成对的；只在用户「更改…」亲手重选时补（setting）
    static func decode(_ data: Data?) -> [FavoriteFolder] {
        guard let data, let list = try? JSONDecoder().decode([FavoriteFolder].self, from: data) else { return [] }
        let valid = list.compactMap { folder -> FavoriteFolder? in
            guard folder.path.hasPrefix("/") else { return nil }
            let parts = folder.path.split(separator: "/")
            guard !parts.contains(".") && !parts.contains("..") else { return nil }
            let name = URL(fileURLWithPath: folder.path).standardizedFileURL.lastPathComponent
            guard name != "." && name != ".." else { return nil }
            return FavoriteFolder(path: folder.path, volume: folder.volume?.isEmpty == false ? folder.volume : nil)
        }
        return Array(valid.prefix(limit))
    }
}
