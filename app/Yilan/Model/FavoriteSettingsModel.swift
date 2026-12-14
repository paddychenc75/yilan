import Foundation

/// 「设置 › 通用 › 常用文件夹」背后的纯逻辑（v0.8 技术方案第三部分 2.8；spec FV-10 至 FV-12、FV-19 至 FV-22、FV-26 至 FV-32）。
/// 不碰界面、不碰磁盘：视图把设置里的列表（`inout`）交进来，这里决定改不改、改成什么；测试直接测这一层
struct FavoriteSettingsEditor: Equatable, Sendable {
    /// 这一趟在名字框里打过的字（下标 → 框里原样的文字，含首尾空格）。合法的同时已经写进设置（FV-26）；
    /// 不合法的只留在这里，设置里仍是最后一个合法的名字（FV-31）。离开这一页时清掉（FV-32）
    private(set) var editing: [Int: String] = [:]
    /// 草稿块：点了「添加…」、名字还没填成合法的（FV-10）。不在设置里：按它的键是「还没有设」，菜单里没有它
    private(set) var draft: FavoriteFolder?
    /// 草稿名字框里的文字
    private(set) var draftText = ""
    /// 草稿打过字没有：刚添加还没打字时不变红（FV-29）
    private(set) var draftTouched = false

    enum AddOutcome: Equatable, Sendable {
        /// 在最后加了一块草稿，光标进它的名字框（FV-10）
        case newDraft
        /// 已经有一块草稿：不再加，光标回到它的名字框（FV-11）
        case focusDraft
        /// 已经 3 个了（FV-47）
        case full
    }

    /// 点「添加…」（FV-10、FV-11、FV-47）
    mutating func add(savedCount: Int) -> AddOutcome {
        if draft != nil { return .focusDraft }
        guard savedCount < FavoriteFolders.limit else { return .full }
        var block = FavoriteFolder(place: .inside, name: "", mode: .move)
        block.relativeName = nil
        draft = block
        draftText = ""
        draftTouched = false
        return .newDraft
    }

    /// 第 i 块名字框里显示的文字：这一趟打过的原样显示（不合法的、带首尾空格的）；
    /// 打过的已经不是设置里的名字了（设置窗口开着时从边栏换掉了这一块，FV-99），显示设置里的
    func text(at index: Int, in list: [FavoriteFolder]) -> String {
        guard list.indices.contains(index) else { return "" }
        let saved = list[index].relativeName ?? ""
        guard let typed = editing[index] else { return saved }
        if problem(at: index, in: list) != nil { return typed }
        return FavoriteFolders.trimmedName(typed) == saved ? typed : saved
    }

    /// 第 i 块名字的问题（红框、红字，FV-28 至 FV-30）；没打过字的不查
    func problem(at index: Int, in list: [FavoriteFolder]) -> FavoriteNameProblem? {
        guard list.indices.contains(index), let typed = editing[index], list[index].place != .fixed else { return nil }
        return FavoriteFolders.nameProblem(typed, place: list[index].place, at: index, in: list)
    }

    /// 草稿名字的问题；还没打过字时不算（FV-29）
    func draftProblem(in list: [FavoriteFolder]) -> FavoriteNameProblem? {
        guard let draft, draftTouched else { return nil }
        return FavoriteFolders.nameProblem(draftText, place: draft.place, at: list.count, in: list)
    }

    /// 第 i 块名字不合法期间（FV-31、FV-41）
    func isInvalid(at index: Int, in list: [FavoriteFolder]) -> Bool { problem(at: index, in: list) != nil }

    /// 在第 i 块的名字框里打了字（组字中不会调到这里，FV-26）：合法就立即写进设置，不合法只记下（FV-31）
    mutating func type(_ raw: String, at index: Int, in list: inout [FavoriteFolder]) {
        guard list.indices.contains(index), list[index].place != .fixed else { return }
        editing[index] = raw
        commitIfValid(at: index, in: &list)
    }

    private mutating func commitIfValid(at index: Int, in list: inout [FavoriteFolder]) {
        guard let typed = editing[index],
              FavoriteFolders.nameProblem(typed, place: list[index].place, at: index, in: list) == nil else { return }
        let name = FavoriteFolders.trimmedName(typed)
        if list[index].relativeName != name { list[index].relativeName = name }
    }

    /// 在草稿的名字框里打了字：名字第一次合法时加进设置、草稿清掉（FV-10）；框里的字照原样留着
    mutating func typeDraft(_ raw: String, in list: inout [FavoriteFolder]) {
        guard var block = draft else { return }
        draftText = raw
        draftTouched = true
        guard list.count < FavoriteFolders.limit,
              FavoriteFolders.nameProblem(raw, place: block.place, at: list.count, in: list) == nil else { return }
        block.relativeName = FavoriteFolders.trimmedName(raw)
        list.append(block)
        editing[list.count - 1] = raw
        clearDraft()
    }

    enum PlaceOutcome: Equatable, Sendable {
        /// 换好了；selectName：从固定的换成相对位置，名字框里预填的名字全选（FV-20）
        case switched(selectName: Bool)
        /// 换成固定的、这一块从没记过固定的文件夹：先开选择文件夹面板（FV-19），种类先不变
        case needsFolder
        /// 没变
        case unchanged
    }

    /// 第 i 块换种类（FV-19 至 FV-22）：只改种类，记着的另一样不动（FV-21）
    mutating func setPlace(_ place: FavoriteFolder.Place, at index: Int, in list: inout [FavoriteFolder]) -> PlaceOutcome {
        guard list.indices.contains(index), list[index].place != place else { return .unchanged }
        let wasFixed = list[index].place == .fixed
        switch FavoriteFolders.switching(list[index], to: place) {
        case .needsFolder:
            return .needsFolder
        case .switched(let next):
            list[index] = next
            if place == .fixed {
                // 不合法的名字不再显示，退回最后一个合法的（FV-32 同样的道理）
                editing[index] = nil
            } else {
                // 里的 ↔ 旁边的：名字不变（FV-22）；打着的不合法名字换了种类可能就不重复了
                commitIfValid(at: index, in: &list)
            }
            return .switched(selectName: wasFixed && place != .fixed)
        }
    }

    /// 草稿换种类：换成固定的要先选文件夹（FV-19）；里的 ↔ 旁边的名字不变
    mutating func setDraftPlace(_ place: FavoriteFolder.Place, in list: inout [FavoriteFolder]) -> PlaceOutcome {
        guard var block = draft, block.place != place else { return .unchanged }
        if place == .fixed { return .needsFolder }
        block.place = place
        draft = block
        if draftTouched { typeDraft(draftText, in: &list) }
        return .switched(selectName: false)
    }

    /// 草稿的移动 / 复制
    mutating func setDraftMode(_ mode: FavoriteFolder.Mode) {
        draft?.mode = mode
    }

    /// 草稿选好了固定的文件夹：设置里加一块固定的，方式沿用草稿选的（FV-19、FV-33）。
    /// added 是 `FavoriteFolders.setting(url, at: nil, in:)` 返回的新列表（最后一块是新加的）
    mutating func draftBecameFixed(_ added: [FavoriteFolder]) -> [FavoriteFolder] {
        var next = added
        if let mode = draft?.mode, let last = next.indices.last { next[last].mode = mode }
        clearDraft()
        return next
    }

    /// 第 i 块换成了固定的文件夹（选好了文件夹）：框里打着的字不要了
    mutating func forget(at index: Int) {
        editing[index] = nil
    }

    /// 草稿点「移除」：直接丢掉
    mutating func removeDraft() { clearDraft() }

    /// 第 i 块被移除（FV-46）：后面的往前补，打着的字跟着块走
    mutating func removed(at index: Int) {
        var next: [Int: String] = [:]
        for (i, text) in editing where i != index { next[i > index ? i - 1 : i] = text }
        editing = next
    }

    /// 离开这一页（换到设置的别的页、关掉设置窗口，FV-12、FV-32）：草稿丢掉，不合法的名字退回最后一个合法的
    mutating func leave() {
        editing.removeAll()
        clearDraft()
    }

    private mutating func clearDraft() {
        draft = nil
        draftText = ""
        draftTouched = false
    }
}

// MARK: - 「现在按：送到…」那一行、固定文件夹的路径（FV-18、FV-36 至 FV-45）

extension FavoriteFolders {
    /// 相对位置那一块的第三行文字（纯函数，FV-36 至 FV-44）。固定的、名字还没有的返回 nil（没有这一行，FV-05）。
    /// current：主窗口当前文件夹；check：后台查出的结果，还没查出来是 nil（先不加“还没有”那半句，FV-38）；
    /// editingInvalid：名字框里的名字不合法，slot 里是最后一个合法的名字（FV-41）
    static func nowLine(_ slot: FavoriteFolder, current: URL?, check: FavoriteCheck?, editingInvalid: Bool) -> String? {
        guard slot.place != .fixed, let name = slot.relativeName, !name.isEmpty else { return nil }
        guard let current else {
            return String(localized: "现在按：还没有打开文件夹", comment: "设置：常用文件夹，主窗口没有打开文件夹（FV-T12）")
        }
        switch FavoriteTarget.resolve(slot, current: current) {
        case .alreadyHere(let here):
            return String(localized: "现在按：不送（正看着的就是“\(here)”）", comment: "设置：常用文件夹，正看着的就是目标（FV-T13）；%@ 是文件夹名")
        case .relative(let destination, let parent, _, _):
            let parentName = displayName(parent)
            if editingInvalid {
                return String(localized: "现在按：仍然送到“\(parentName) › \(name)”（改好之前用原来的名字）",
                              comment: "设置：常用文件夹，名字不合法期间（FV-T11）；%1$@ 是上一层，%2$@ 是原来的名字")
            }
            switch check {
            case .topLevel(let volume):
                return String(localized: "现在按：不送（“\(volume)”已经是盘的最上层）", comment: "设置：常用文件夹，当前文件夹是盘的最上层（FV-T14）；%@ 是盘名")
            case .readOnlyVolume(let volume):
                return String(localized: "现在按：不送（“\(volume)”是只读的）", comment: "设置：常用文件夹，要建在只读的盘上（FV-T15）；%@ 是盘名")
            case .noPermission(let folder):
                return String(localized: "现在按：不送（没有权限写入“\(folder)”）", comment: "设置：常用文件夹，没有权限（FV-T15）；%@ 是文件夹名")
            case .notWritable:
                return String(localized: "现在按：不送（没有权限写入“\(displayName(destination))”）", comment: "设置：常用文件夹，没有权限（FV-T15）；%@ 是文件夹名")
            case .willCreate:
                return String(localized: "现在按：送到“\(parentName) › \(name)”（还没有，第一次送时建好）",
                              comment: "设置：常用文件夹，目标还不存在（FV-T09 + FV-T10）；%1$@ 是上一层，%2$@ 是名字")
            default:
                return String(localized: "现在按：送到“\(parentName) › \(name)”", comment: "设置：常用文件夹，现在按会送到哪（FV-T09）；%1$@ 是上一层，%2$@ 是名字")
            }
        case .fixed, nil:
            return nil
        }
    }

    /// 固定文件夹的路径写法（FV-18）：各层用“ › ”连，最后一层是文件夹自己。
    /// 个人文件夹里的从“~”开始；别的盘从盘名开始；启动盘上别处的从启动盘名开始。
    /// mount：路径所在卷的挂载点；volumeName：那块盘的名字（取不到用挂载点的最后一段）；startupName：启动盘的名字
    static func breadcrumb(path: String, home: String, mount: String?, volumeName: String?, startupName: String) -> String {
        func parts(_ rest: Substring) -> [String] { rest.split(separator: "/").map(String.init) }
        func under(_ root: String) -> Substring? {
            if path == root { return "" }
            let prefix = root.hasSuffix("/") ? root : root + "/"
            return path.hasPrefix(prefix) ? path.dropFirst(prefix.count) : nil
        }
        let head: String
        let rest: Substring
        if !home.isEmpty, home != "/", let r = under(home) {
            head = "~"
            rest = r
        } else if let mount, mount != "/", let r = under(mount) {
            head = volumeName.flatMap { $0.isEmpty ? nil : $0 } ?? URL(fileURLWithPath: mount).lastPathComponent
            rest = r
        } else {
            head = startupName
            rest = path.dropFirst(path.hasPrefix("/") ? 1 : 0)[...]
        }
        return ([head] + parts(rest)).joined(separator: " › ")
    }

    /// 设置页里固定文件夹此刻的样子（后台查，FV-18、FV-24）：在不在、路径写法
    struct FixedLook: Equatable, Sendable {
        var missing: Bool
        var breadcrumb: String
    }

    /// 查一块固定的文件夹：在不在（0.7 的查法）、路径写法要的盘名。碰磁盘，在 DiskQueues 上调
    nonisolated static func fixedLook(_ slot: FavoriteFolder) -> FixedLook? {
        guard let path = slot.path else { return nil }
        let missing = state(of: slot) == .missing
        let mount = VolumeTable.mountPoint(for: path, in: FolderIO.mountPoints())
        func name(_ p: String) -> String? {
            (try? URL(fileURLWithPath: p).resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName
        }
        let volumeName = mount.flatMap { $0 == "/" || missing ? nil : name($0) }
        let startup = name("/") ?? "Macintosh HD"
        return FixedLook(missing: missing,
                         breadcrumb: breadcrumb(path: path, home: NSHomeDirectory(), mount: mount, volumeName: volumeName,
                                                startupName: startup))
    }
}
