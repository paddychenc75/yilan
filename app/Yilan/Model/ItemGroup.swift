import Foundation

// 同名文件合成一项（v0.7 PR1–PR16，技术方案第四部分 3.1、3.2、3.15）：谁和谁合成一项、附带文件归哪段视频，
// 都由这里的纯值类型算出来。只看文件名和扩展名，不读磁盘、不读时钟、不读 UserDefaults，合上、拆开只是重算这张表，
// 不碰任何用户文件。列表里的一项仍然是「显示的那个文件」的 MediaItem；这里按显示文件的地址查它的另一半。

/// 合成的种类
enum GroupKind: Sendable, Hashable {
    /// RAW + JPEG / HEIF（显示 JPEG / HEIF）
    case rawPlusJPEG
    /// 实况照片：照片 + .MOV（显示照片）
    case livePhoto
}

/// 先合后验（PR-14）：扫描完按文件名先合成一项（候选），后台读完拍摄信息验明后才是 verified
enum PairState: Sendable, Hashable {
    case candidate, verified
}

/// 合成一项的两个文件
struct ItemGroup: Sendable, Equatable {
    let kind: GroupKind
    /// 显示的那个：JPEG / HEIF；实况照片的照片（可以是 RAW，PR-298）
    let shown: MediaItem
    /// 藏起来的那个：RAW；实况照片的 .MOV
    let other: MediaItem
    var state: PairState
    var key: PairKey { PairKey(shown: shown, other: other) }
}

/// 一对的身份：从 MediaItem 里现成的路径、大小、修改时间拼，**不读磁盘**。
/// 两边都只用 `FileStamp.init(item:)`（不解析符号链接），不和读磁盘、解析符号链接的 `FileStamp.init(url:)` 混比。
/// 别的程序改了文件 → 扫描出的大小或修改时间变了 → PairKey 变了 → 旧的验明结论自然对不上（PR-32）；
/// 一览自己写星级时 `ownWrites.consume` 沿用旧 MediaItem，PairKey 不变，打星不会让一对回到「没验明」
struct PairKey: Hashable, Sendable {
    let shown: FileStamp
    let other: FileStamp

    init(shown: MediaItem, other: MediaItem) {
        self.shown = FileStamp(item: shown)
        self.other = FileStamp(item: other)
    }
}

/// 设置里「同名文件」一组的三个开关
struct PairingSettings: Sendable, Equatable {
    var rawPlusJPEG: Bool
    var livePhoto: Bool
    var companions: Bool

    /// 三个都关：和 0.6 等价
    static let off = PairingSettings(rawPlusJPEG: false, livePhoto: false, companions: false)
}

/// 一个文件夹里谁和谁合成一项、附带文件归哪段视频。纯函数算出，不读磁盘、不读时钟、不读 UserDefaults。
///
/// 不变式（`ItemGroupTests` 用随机文件名做性质测试）：
/// - G1 同样的输入给出相等的输出。
/// - G2 一个文件最多属于一个分组；`shown`、`other` 一定都在 `files` 里、在同一个文件夹。
/// - G3 `visible(files)` 的个数 = `files.count` − 分组数，保持 `files` 的原顺序。
/// - G4 `settings == .off` 时结果等于 `.empty`。
/// - G5 `rejected` 里的一对永远不成组；`verified` 里的一对 `state == .verified`；其余是 `.candidate`。
/// - G6 同一个「去掉扩展名的名字」（小写）下支持的文件不是正好两个的，一个分组都不产生（PR-03、PR-04），不看开关。
/// - G7 一个附带文件最多属于一段视频；能对上两段视频的谁都不属于（PR-247）。
struct FileGrouping: Sendable, Equatable {
    /// 显示文件的地址 → 分组
    private var groupsByShown: [URL: ItemGroup] = [:]
    /// 藏起来的那个文件的地址 → 显示文件的地址
    private var shownByOther: [URL: URL] = [:]
    /// 显示文件的地址，按 `files` 的原顺序（`candidates` 的顺序要确定）
    private var groupOrder: [URL] = []
    /// 视频的地址 → 归它的附带文件（按文件名排好）
    private var companionsByVideo: [URL: [URL]] = [:]

    static let empty = FileGrouping()

    /// 实况照片的视频：只认 .MOV（PR-09）
    static let liveVideoExtensions: Set<String> = ["mov"]
    /// 能和 RAW 合成一项的显示文件（PR-05、PR-295、PR-296）
    static let rawPartnerExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "hif"]
    /// 相机附带文件（PR-243）
    static let companionExtensions: Set<String> = ["lrf", "lrv", "thm"]
    /// 能认领附带文件的视频
    static let companionVideoExtensions: Set<String> = ["mp4", "mov"]

    /// - Parameters:
    ///   - files: 磁盘上的全部支持的文件（同一个文件夹）
    ///   - companionNames: 同一个文件夹里扫描时顺带记下的附带文件名（.LRF / .LRV / .THM，只是文件名）
    static func make(files: [MediaItem], companionNames: [String], settings: PairingSettings,
                     verified: Set<PairKey>, rejected: Set<PairKey>) -> FileGrouping {
        guard settings != .off else { return .empty }
        var result = FileGrouping()

        // 1. 按「文件夹 + 去掉扩展名的名字（小写）」分桶（PR-01、PR-02）。每个文件的桶名、扩展名只算一次（一万个文件时这是大头）
        var folders: [Substring: String] = [:]
        let names = files.map { nameParts($0.url, folders: &folders) }
        var buckets: [String: [Int]] = [:]
        buckets.reserveCapacity(files.count)
        result.groupsByShown.reserveCapacity(files.count / 2)
        result.shownByOther.reserveCapacity(files.count / 2)
        for (i, part) in names.enumerated() { buckets[part.key, default: []].append(i) }

        // 2–4. 桶里正好两个才看（G6）；先中先得：实况 → RAW + JPEG
        var shownIndices: [Int] = []
        for i in files.indices {
            guard let bucket = buckets[names[i].key], bucket.count == 2, bucket[0] == i else { continue }
            let (a, b) = (bucket[0], bucket[1])
            guard let (kind, shownFirst) = classify(files[a], ext: names[a].ext, files[b], ext: names[b].ext) else { continue }
            switch kind {
            case .livePhoto: guard settings.livePhoto else { continue }
            case .rawPlusJPEG: guard settings.rawPlusJPEG else { continue }
            }
            let (shownIndex, otherIndex) = shownFirst ? (a, b) : (b, a)
            let shown = files[shownIndex], other = files[otherIndex]
            let key = PairKey(shown: shown, other: other)
            guard !rejected.contains(key) else { continue }
            let group = ItemGroup(kind: kind, shown: shown, other: other, state: verified.contains(key) ? .verified : .candidate)
            result.groupsByShown[shown.url] = group
            result.shownByOther[other.url] = shown.url
            shownIndices.append(shownIndex)
        }
        // 按 files 的顺序记下显示文件
        result.groupOrder = shownIndices.sorted().map { files[$0].url }

        // 附带文件（PR-243 至 PR-247）
        if settings.companions {
            result.companionsByVideo = assignCompanions(companionNames, files: files, hidden: result.shownByOther)
        }
        return result
    }

    // MARK: - 查询

    /// 按显示文件查（列表里的一项）
    func group(for item: MediaItem) -> ItemGroup? { groupsByShown[item.url] }

    /// 按任何一个文件查（显示的或藏起来的）
    func group(forFile url: URL) -> ItemGroup? {
        groupsByShown[url] ?? shownByOther[url].flatMap { groupsByShown[$0] }
    }

    /// 合成着、不在列表里单独出现的那个文件（RAW、实况照片的 .MOV）
    func isHidden(_ url: URL) -> Bool { shownByOther[url] != nil }

    /// 这个文件所在的那一项的显示文件；不在任何分组里的就是它自己
    func shownURL(forFile url: URL) -> URL { shownByOther[url] ?? url }

    /// 这一项的全部文件：合成的是 [shown, other]，否则 [item]
    func files(of item: MediaItem) -> [MediaItem] {
        guard let group = groupsByShown[item.url] else { return [item] }
        return [group.shown, group.other]
    }

    /// 归这段视频的附带文件（PR-245 至 PR-247）；开关关着、没有归它的都是空
    func companions(ofVideo url: URL) -> [URL] { companionsByVideo[url] ?? [] }

    /// 去掉藏起来的文件，保持原顺序
    func visible(_ files: [MediaItem]) -> [MediaItem] {
        shownByOther.isEmpty ? files : files.filter { shownByOther[$0.url] == nil }
    }

    /// 一个分组都没有（开关全关时恒为真）：列表、display* 直接用按文件的结果，不做任何合并
    var isEmpty: Bool { groupsByShown.isEmpty }

    /// 全部分组，按 files 的顺序
    var groups: [ItemGroup] { groupOrder.compactMap { groupsByShown[$0] } }

    /// 逐个看全部分组，不排顺序（display* 合并星级、标签、锁定时用，一万个文件时省一趟查表）
    func forEachGroup(_ body: (ItemGroup) -> Void) { groupsByShown.values.forEach(body) }

    /// 还没验明的分组（后台验明时遍历），按 files 的顺序
    var candidates: [ItemGroup] {
        groupOrder.compactMap { groupsByShown[$0] }.filter { $0.state == .candidate }
    }

    /// 每种分组各有几个（第一次提示、胶囊用）；没有的种类不在字典里
    var counts: [GroupKind: Int] {
        groupsByShown.values.reduce(into: [:]) { $0[$1.kind, default: 0] += 1 }
    }

    /// 后台验明了这几对：只改 state，不重算分组（界面没有任何依赖 state 的画法，PR-15）。不在表里的钥匙不管
    mutating func markVerified(_ keys: Set<PairKey>) {
        guard !keys.isEmpty else { return }
        for (url, group) in groupsByShown where group.state == .candidate && keys.contains(group.key) {
            groupsByShown[url]?.state = .verified
        }
    }

    // MARK: - 内部

    /// 一个文件的桶名「规整后的文件夹路径/去掉扩展名的名字（小写）」和小写的扩展名。
    /// 名字部分和 `SidecarIndex.base(of:)`、扩展名和 `URL.pathExtension` 对有扩展名的文件一样（按最后一个「.」切），
    /// 只是直接在路径字符串上切、不走 URL 的方法（一万个文件时 URL 的方法要几十毫秒）。
    /// folders：文件夹路径 → 规整后的路径，同一个文件夹只规整一次
    private static func nameParts(_ url: URL, folders: inout [Substring: String]) -> (key: String, ext: String) {
        let path = url.path
        guard let slash = path.lastIndex(of: "/") else { return (SidecarIndex.base(of: url), url.pathExtension.lowercased()) }
        let raw = path[..<slash]
        let folder: String
        if let known = folders[raw] { folder = known } else {
            folder = url.deletingLastPathComponent().standardizedFileURL.path
            folders[raw] = folder
        }
        let name = path[path.index(after: slash)...]
        // 「.jpg」这种只有扩展名的名字：URL 不把它当扩展名，整个都是名字
        guard let dot = name.lastIndex(of: "."), dot > name.startIndex else { return (folder + "/" + name.lowercased(), "") }
        return (folder + "/" + name[..<dot].lowercased(), name[name.index(after: dot)...].lowercased())
    }

    /// 两个同名文件能不能合成、合成哪种、a 是不是显示的那个（技术方案第四部分 3.2 第 3 步，先中先得）。
    /// aExt、bExt：小写的扩展名
    private static func classify(_ a: MediaItem, ext aExt: String, _ b: MediaItem, ext bExt: String) -> (GroupKind, aShown: Bool)? {
        // 照片（.standard 或 .raw；GIF、SVG 不算，PR-297）+ .MOV（MP4、M4V 不算，PR-09）→ 实况候选，显示照片
        func isPhoto(_ item: MediaItem) -> Bool { item.format == .standard || item.format == .raw }
        if isPhoto(a), liveVideoExtensions.contains(bExt) { return (.livePhoto, true) }
        if isPhoto(b), liveVideoExtensions.contains(aExt) { return (.livePhoto, false) }
        // RAW + JPEG / HEIF → 显示 JPEG / HEIF
        if a.format == .raw, rawPartnerExtensions.contains(bExt) { return (.rawPlusJPEG, false) }
        if b.format == .raw, rawPartnerExtensions.contains(aExt) { return (.rawPlusJPEG, true) }
        // 两个 RAW、JPEG + HEIF、PNG + RAW、MP4 + MOV……：不成组
        return nil
    }

    /// 附带文件归哪段视频：能认领它的视频正好一个、并且是列表里单独的一项视频（不是实况照片里藏起来的小视频）才归它（PR-244、PR-247）
    private static func assignCompanions(_ names: [String], files: [MediaItem], hidden: [URL: URL]) -> [URL: [URL]] {
        // 去掉扩展名的名字（小写）→ 能认领附带文件的视频
        var videosByBase: [String: [MediaItem]] = [:]
        for item in files where companionVideoExtensions.contains(item.url.pathExtension.lowercased()) {
            videosByBase[SidecarIndex.base(of: item.url), default: []].append(item)
        }
        var result: [URL: [URL]] = [:]
        for name in Set(names).sorted() {
            let ext = (name as NSString).pathExtension.lowercased()
            guard companionExtensions.contains(ext) else { continue }
            let base = (name as NSString).deletingPathExtension.lowercased()
            var claimants = videosByBase[base] ?? []
            // GoPro：GL010001.LRV 归 GH010001 / GX010001（同样 6 位数字）
            if ext == "lrv", let digits = goProDigits(base) {
                claimants += (videosByBase["gh" + digits] ?? []) + (videosByBase["gx" + digits] ?? [])
            }
            guard claimants.count == 1, let video = claimants.first, hidden[video.url] == nil else { continue }
            result[video.url, default: []].append(video.url.deletingLastPathComponent().appendingPathComponent(name))
        }
        return result
    }

    /// 「gl」+ 6 位数字 → 这 6 位数字
    private static func goProDigits(_ base: String) -> String? {
        guard base.count == 8, base.hasPrefix("gl") else { return nil }
        let digits = String(base.dropFirst(2))
        return digits.allSatisfy { $0.isASCII && $0.isNumber } ? digits : nil
    }
}
