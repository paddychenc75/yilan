import Foundation

/// 常用文件夹（v0.7 TF1，技术方案第五部分 3.6；v0.8 FV，技术方案第三部分 2.2）：设置里最多 3 个，菜单项和 ⌥1–⌥3 把文件直接送过去。
/// 固定的文件夹存的是路径，不是书签：文件夹被改名、挪走后要算「找不到」（TF-15、TF-77），书签会跟过去。
/// v0.8 起每一个多记三样：放在哪（固定的 / 当前文件夹里的 / 当前文件夹旁边的）、相对位置的名字、移动还是复制（FV-106）。
/// 固定的路径和相对位置的名字同时记着，来回换种类时另一样不丢（FV-21）。
/// **常用文件夹对磁盘的探测（在不在、能不能写、在哪块卷上）只在这个文件里**；别处只拿 `FavoriteFolder.url`
struct FavoriteFolder: Codable, Equatable, Sendable {
    /// 位置的种类（FV-15、FV-16）
    enum Place: String, Codable, Sendable, CaseIterable {
        /// 固定的文件夹（0.7 的用法）
        case fixed
        /// 当前文件夹里的「名字」
        case inside
        /// 当前文件夹旁边的「名字」（当前文件夹的上一级里）
        case beside
    }

    /// 移动还是复制（FV-33）
    enum Mode: String, Codable, Sendable, CaseIterable {
        case move, copy
        var transfer: BatchTransfer.Mode { self == .move ? .move : .copy }
    }

    var place: Place
    /// 固定的文件夹：标准化后的路径（standardizedFileURL.path）。place 不是 .fixed 时也留着（FV-21）；从没选过是 nil
    var path: String?
    /// 添加 / 更改时它所在卷的标识（volumeUUIDString，D4-1 审查修正第 1 条）。两块卷名相同的盘挂载顺序变了，
    /// 「/Volumes/Photos 1/精选」会指到另一块盘上，路径对得上也要算找不到。
    /// 可选：取不到（某些网络盘）或旧数据没有这个字段时为 nil，只比路径；nil 时 JSON 里不写这个键
    var volume: String?
    /// 相对位置的名字（JSON 里的键是 `name`）。place 是 .fixed 时也留着（FV-21）；从没填过是 nil。
    /// 存进设置的一律是去掉首尾空格后的（NF-17）
    var relativeName: String?
    var mode: Mode

    enum CodingKeys: String, CodingKey {
        case place, path, volume, mode
        case relativeName = "name"
    }

    /// 0.7 的用法：固定的文件夹、移动
    init(path: String, volume: String? = nil) {
        place = .fixed
        self.path = path
        self.volume = volume
        mode = .move
    }

    /// 只记路径，不碰磁盘。卷标识由 FavoriteFolders.setting 在添加 / 更改时经 Probe 取
    init(url: URL, volume: String?) {
        self.init(path: url.standardizedFileURL.path, volume: volume)
    }

    init(url: URL) {
        self.init(url: url, volume: nil)
    }

    /// 相对位置的一块（FV-10、FV-16）
    init(place: Place, name: String, mode: Mode = .move) {
        self.place = place
        relativeName = name
        self.mode = mode
    }

    /// 固定的文件夹（不管现在是不是这一种，FV-21 记着的那个）
    var fixedURL: URL? { path.map { URL(fileURLWithPath: $0, isDirectory: true) } }
    /// 送去的固定文件夹：只对 .fixed 有意义，相对位置的目标要按当前文件夹算（FavoriteTarget，技术方案第三部分 2.3）
    var url: URL? { place == .fixed ? fixedURL : nil }
    /// 菜单、提示条、确认框里用的名字：固定的是文件夹自己的名字，不能另起（TF-06、FV-17）；相对位置是填的名字
    var displayName: String {
        switch place {
        case .fixed: fixedURL?.lastPathComponent ?? ""
        case .inside, .beside: relativeName ?? ""
        }
    }
    /// 同 displayName（0.7 的名字，菜单、提示条照旧用）
    var name: String { displayName }
    /// 固定文件夹的路径，主目录写成「~」（TF-07），同 RecentFolder.displayPath；没记过固定的文件夹时是空串
    var displayPath: String { path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "" }
}

/// 常用文件夹的名字哪里不对（FV-27 至 FV-30）
enum FavoriteNameProblem: Equatable, Sendable {
    /// 和新建文件夹的名字规则相同（第二部分 FT21 的同一个检查）
    case rule(FolderName.Problem)
    /// 和第几个（从 0 数）种类相同、名字也相同（FV-30）
    case duplicate(of: Int)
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
    /// 否则是「更改…」第几个（或从相对位置换成固定的、要先选文件夹，FV-19），位置和键帽不变（TF-11）。
    /// 更改时这一块的方式、记着的相对位置的名字不变（FV-21、FV-23），种类变成固定的
    static func setting(_ url: URL, at index: Int?, in list: [FavoriteFolder], probe: Probe = .live) -> AddResult {
        var folder = FavoriteFolder(url: url)
        let picked = URL(fileURLWithPath: url.standardizedFileURL.path, isDirectory: true)
        // 记下此刻所在的卷：用户亲手选的这一刻是唯一可信的时机（D4-1 审查修正第 1 条）
        folder.volume = probe.volume(picked)
        // 更改第 index 个：只换固定的文件夹，其余记着的照旧
        func replaced(_ old: FavoriteFolder) -> FavoriteFolder {
            var next = old
            next.place = .fixed
            next.path = folder.path
            next.volume = folder.volume
            return next
        }
        if let index, list.indices.contains(index), list[index].place == .fixed, let old = list[index].url, probe.same(old, picked),
           list[index].volume == nil || folder.volume == nil || list[index].volume == folder.volume {
            // 「更改…」选到它自己原来那个：没变（现在取不到卷标识时保留原来记的）。原来记的卷和现在的不同
            // （同名的另一块盘挂到了这个路径），用户在「找不到」的这一行重新选它，就是要改指这块盘：不进这里，往下走，换成新记的卷
            if list[index].volume == nil, folder.volume != nil {
                // 旧数据没记卷：用户刚亲手选过它，顺便补上（只在这里补，见 decode 的说明）
                var next = list
                next[index] = replaced(list[index])
                return .added(next)
            }
            return .added(list)
        }
        // 同一个文件夹不能加两次：末尾有没有「/」、是不是经过替身都算同一个（TF-12）。只和固定的比，种类不同不算重复（FV-121）
        if list.enumerated().contains(where: { entry in
            entry.offset != index && entry.element.url.map { probe.same($0, picked) } == true
        }) { return .duplicate }
        if index == nil, list.count >= limit { return .full }
        guard probe.isWritable(picked) else { return .readOnly(name: folder.name) }
        var next = list
        if let index, next.indices.contains(index) {
            next[index] = replaced(next[index])
        } else {
            next.append(folder)
        }
        return .added(next)
    }

    // MARK: - 换种类、名字、重复（v0.8 FV-19 至 FV-22、FV-27 至 FV-30，纯函数）

    enum SwitchResult: Equatable, Sendable {
        /// 直接换好了
        case switched(FavoriteFolder)
        /// 换成固定的、而这一块从没记过固定的文件夹：先开选择文件夹面板（FV-19），选好后走 setting(_:at:in:)
        case needsFolder
    }

    /// 换种类只改 place，另一样不动（FV-21）：
    /// 换成固定的、没记过路径 → 要先选文件夹（FV-19）；
    /// 从固定的换成相对位置、没记过名字 → 预填固定文件夹自己的名字（FV-20）；「里的」「旁边的」互换名字不变（FV-22）
    static func switching(_ folder: FavoriteFolder, to place: FavoriteFolder.Place) -> SwitchResult {
        var next = folder
        switch place {
        case .fixed:
            guard folder.path != nil else { return .needsFolder }
        case .inside, .beside:
            if next.relativeName == nil, let fixed = folder.fixedURL { next.relativeName = fixed.lastPathComponent }
        }
        next.place = place
        return .switched(next)
    }

    /// 名字的比较：Unicode 规范化后不分大小写（FV-30，APFS 不分 NFC / NFD）
    static func sameName(_ a: String, _ b: String) -> Bool {
        a.precomposedStringWithCanonicalMapping.lowercased() == b.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// 第 index 块和前后哪一块重复（FV-30、FV-121），没有是 nil。种类不同一律不算。
    /// 两块都是相对位置、种类相同：名字按 sameName 比。两块都是固定的：按 same 比（默认只比标准化后的路径；
    /// 要认替身时传 Probe.live.same，会碰磁盘，要在后台调）
    static func duplicate(of index: Int, in list: [FavoriteFolder],
                          same: (URL, URL) -> Bool = { $0.standardizedFileURL.path == $1.standardizedFileURL.path }) -> Int? {
        guard list.indices.contains(index) else { return nil }
        let me = list[index]
        return list.indices.first { other in
            guard other != index, list[other].place == me.place else { return false }
            switch me.place {
            case .fixed:
                guard let a = me.url, let b = list[other].url else { return false }
                return same(a, b)
            case .inside, .beside:
                guard let a = me.relativeName, let b = list[other].relativeName else { return false }
                return sameName(a, b)
            }
        }
    }

    /// 第 index 块的名字改成 raw 合不合法（FV-27 至 FV-30）：先按新建文件夹的规则（同一个检查），再看和别的块重复没有。
    /// index 不在列表里（还没加进去的草稿块）时把它当成放在最后的一块
    static func nameProblem(_ raw: String, place: FavoriteFolder.Place, at index: Int, in list: [FavoriteFolder]) -> FavoriteNameProblem? {
        if let rule = FolderName.problem(raw) { return .rule(rule) }
        var trial = list
        let candidate = FavoriteFolder(place: place, name: trimmedName(raw))
        let at: Int
        if trial.indices.contains(index) {
            var block = trial[index]
            block.place = place
            block.relativeName = candidate.relativeName
            trial[index] = block
            at = index
        } else {
            trial.append(candidate)
            at = trial.count - 1
        }
        return duplicate(of: at, in: trial).map { .duplicate(of: $0) }
    }

    /// 存进设置的名字：去掉首尾空格（NF-17）
    static func trimmedName(_ raw: String) -> String { raw.trimmingCharacters(in: .whitespaces) }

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
    /// 查的是这一块记着的固定文件夹（相对位置的检查在送出时按当前文件夹算）；没记过固定的文件夹算找不到
    nonisolated static func state(of folder: FavoriteFolder,
                                  volume: @Sendable (URL) -> String? = { FavoriteFolders.liveVolume($0) }) -> State {
        guard let path = folder.path, let url = folder.fixedURL else { return .missing }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return .missing }
        if let expected = folder.volume, let now = volume(url), now != expected { return .missing }
        return SafeReplace.isWritable(folder: url) ? .ok : .readOnly
    }

    /// 菜单里的名字：超过 16 个字符时从中间省略（TF-21），省略后仍是 16 个字符（前 8 个 + … + 后 7 个）。
    /// 按 Character 数，表情、组合字符不会被切开
    static func menuName(_ name: String) -> String {
        let chars = Array(name)
        guard chars.count > 16 else { return name }
        return String(chars.prefix(8)) + "…" + String(chars.suffix(7))
    }

    // MARK: - 存储（v0.8 起 UserDefaults 新键 favoriteFolders2；0.7 的键 favoriteFolders 只读不写，技术方案第三部分第 3 节）

    /// 新格式：`{"folders":[{"mode":"copy","name":"精修","place":"inside"},…],"version":2}`。
    /// 键按字母排、斜杠不转义，每次存出来的字节一样；没有的字段不写
    static func encode(_ list: [FavoriteFolder]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return try? encoder.encode(Stored(version: 2, folders: Array(list.prefix(limit))))
    }

    private struct Stored: Encodable {
        let version: Int
        let folders: [FavoriteFolder]
    }

    /// 读新键时的宽松结构：每个字段都可选，逐条检查（FV-108）
    private struct LooseStored: Decodable {
        let folders: [LooseEntry]
    }

    private struct LooseEntry: Decodable {
        var place: String?
        var path: String?
        var volume: String?
        var name: String?
        var mode: String?
    }

    /// 读新键（FV-108）：不是 JSON、没有 folders 当一个都没设（不回头读旧键）。
    /// 坏的只丢那一条：种类、方式不认识（不猜是移动还是复制）；固定的路径过不了 0.7 的检查；相对位置的名字不合法。
    /// 附带记着的另一样不合法时只去掉那个字段。坏的、重复的（后面那条丢）去掉后再取前 3 个
    static func decodeV2(_ data: Data?) -> [FavoriteFolder] {
        guard let data, let stored = try? JSONDecoder().decode(LooseStored.self, from: data) else { return [] }
        var result: [FavoriteFolder] = []
        for entry in stored.folders {
            guard let place = entry.place.flatMap(FavoriteFolder.Place.init(rawValue:)),
                  let mode = entry.mode.flatMap(FavoriteFolder.Mode.init(rawValue:)) else { continue }
            let path = entry.path.flatMap(validPath)
            let name = entry.name.map(trimmedName).flatMap { FolderName.problem($0) == nil ? $0 : nil }
            switch place {
            case .fixed: guard path != nil else { continue }
            case .inside, .beside: guard name != nil else { continue }
            }
            var folder = FavoriteFolder(place: place, name: name ?? "", mode: mode)
            folder.relativeName = name
            folder.path = path
            folder.volume = path == nil || entry.volume?.isEmpty != false ? nil : entry.volume
            result.append(folder)
            if duplicate(of: result.count - 1, in: result) != nil { result.removeLast() }
        }
        return Array(result.prefix(limit))
    }

    /// 0.7 的读法（旧键 favoriteFolders，`[{"path": …, "volume": …}]`）：升级时用，每个都是固定的、移动（FV-107）。
    /// 读不出来（没存过、不是 JSON）当成一个都没设；多于 3 个只取前 3 个。
    /// 坏的路径丢掉（D4-1 审查修正第 3 条）：不以「/」开头的（相对路径会跟着当前目录变）；含「.」「..」这一段的
    /// （自己存的都是标准化后的，不会有，有就是被改过，「/Volumes/x/..」实际指到上一层）；标准化后名字是「.」「..」的。
    /// 卷标识是空串的当没记。旧数据没有卷标识的不在这里补：此刻挂在这个路径上的未必是当初那块盘，
    /// 补上反而把错的盘认成对的；只在用户「更改…」亲手重选时补（setting）
    static func decode(_ data: Data?) -> [FavoriteFolder] {
        guard let data, let list = try? JSONDecoder().decode([LegacyEntry].self, from: data) else { return [] }
        let valid = list.compactMap { entry -> FavoriteFolder? in
            guard let path = validPath(entry.path) else { return nil }
            return FavoriteFolder(path: path, volume: entry.volume?.isEmpty == false ? entry.volume : nil)
        }
        return Array(valid.prefix(limit))
    }

    /// 0.7 存的一条：path 必须有（0.7 整个数组一起解，有一条没有 path 就全部读不出来，照旧）
    private struct LegacyEntry: Decodable {
        let path: String
        let volume: String?
    }

    /// 固定文件夹的路径过不过得了 0.7 的检查（D4-1 审查修正第 3 条，见 decode 的说明）
    private static func validPath(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let parts = path.split(separator: "/")
        guard !parts.contains(".") && !parts.contains("..") else { return nil }
        let name = URL(fileURLWithPath: path).standardizedFileURL.lastPathComponent
        guard name != "." && name != ".." else { return nil }
        return path
    }
}
