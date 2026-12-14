import Foundation

/// 一次评星：撤销时把这个文件恢复成 old（spec R7-03）
struct RatingChange: Equatable, Sendable {
    let item: MediaItem
    let old: Int
    let new: Int
    /// 一起改的另一个文件原来的星级（RAW + JPEG，PR-151）。撤销时各回各的
    var others: [FileRating] = []
    /// 合成一项的打星编号（C10）：写入结果回来后按它找到这条记录，拿掉没写上的文件
    var op: Int? = nil
}

/// 一次编辑保存（spec ED-39、ED-42）：撤销时怎么恢复
enum EditUndo: Equatable, Sendable {
    /// 另存的副本：撤销 = 副本（和为它新建的 .xmp）进废纸篓
    case copy(original: MediaItem, created: URL, sidecar: URL?)
    /// 替换原图：撤销 = 编辑后的文件进废纸篓，原图从废纸篓放回
    case replace(TrashEntry)
    /// 保存旋转改了原图的方向标记：撤销 = 放回保存前的原文件（backup，F2-03）；没有副本时把方向标记改回 old
    case rotation(url: URL, old: Int, new: Int, backup: RotationBackup?)
    /// RAW 导出为 JPEG（spec C6-10）：撤销 = 导出的 JPEG（和为它新建的 .xmp）进废纸篓，回到原来的 RAW
    case export(original: MediaItem, created: URL, sidecar: URL?)
}

/// 一次标签操作（spec TG5、UD-04）：每个写成功的文件这次加了哪个条目、去了哪些条目
struct TagUndo: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case add, remove, clear }
    let kind: Kind
    let results: [TagWriteResult]
}

/// 一次批量评星（spec X7-03）：整批一条记录，撤销时每张恢复成各自原来的星级
struct RatingBatchUndo: Equatable, Sendable {
    /// 写盘结果回来时按它找到这条记录
    let id: Int
    var changes: [RatingChange]
}

/// 一次移动的撤销记录里附带的东西（v0.8 技术方案第零部分 1.2）
struct MoveUndoInfo: Equatable, Sendable {
    /// 撤销菜单的叫法
    enum Title: Equatable, Sendable {
        /// 撤销“移动到文件夹”
        case moveToFolder
        /// 撤销“用所选项新建文件夹”（NF-44、NF-T28）
        case newFolderWithSelection
    }

    /// 这一步自己建的文件夹（用所选项新建、常用文件夹自动新建）：撤销后空了就删掉（NF-43、FV-68）
    var createdFolder: CreatedFolder? = nil
    var title: Title = .moveToFolder
}

/// 边栏里“设为常用文件夹”的一次替换（v0.8 FV-93、FV-94）：撤销时第 index 个变回 before；before 为 nil（原来是空位）时去掉 after
struct FavoriteSlotChange: Equatable, Sendable {
    /// 第几个（从 0 数）
    let index: Int
    let before: FavoriteFolder?
    let after: FavoriteFolder
}

/// 删除、评星和编辑共用的撤销记录（spec R7-01）：按时间先后，⌘Z 撤销最近的一条，最多 100 条
struct UndoHistory: Equatable {
    enum Entry: Equatable {
        /// 移到废纸篓（v0.7 起按项：一项的每个文件和它去了哪，PR-46）
        case trash(TrashedUnit)
        /// 批量移到废纸篓：整批是一条记录（spec X3-16）
        case trashBatch([TrashedUnit])
        case rating(RatingChange)
        /// 批量评星：整批是一条记录（spec X7-03）
        case ratingBatch(RatingBatchUndo)
        /// 移动到文件夹：整批是一条记录（spec R9-08）。info：这一步自己建的文件夹、撤销菜单的叫法（v0.8 NF-43、NF-44）
        case moveBatch([PlacedUnit], MoveUndoInfo = .init())
        case edit(EditUndo)
        /// 打标签、去标签、清除标签（单张、多选各一条，spec TG5-01）
        case tags(TagUndo)
        /// 边栏里设为常用文件夹（v0.8 FV-93、FV-94，MN-12）
        case favoriteSlot(FavoriteSlotChange)
    }

    private(set) var entries: [Entry] = []
    static let limit = 100

    var canUndo: Bool { !entries.isEmpty }
    var last: Entry? { entries.last }

    mutating func push(_ entry: Entry) {
        entries.append(entry)
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    @discardableResult
    mutating func pop() -> Entry? { entries.popLast() }

    mutating func removeAll() { entries.removeAll() }

    /// 记录里保存旋转留着的原文件副本
    var rotationBackups: [RotationBackup] {
        entries.compactMap { if case .edit(.rotation(_, _, _, let b?)) = $0 { b } else { nil } }
    }

    /// 写盘失败时：去掉这个文件最近一条评星记录（spec S-14：失败的操作不进撤销记录）
    mutating func removeLastRating(for url: URL) {
        guard let i = entries.lastIndex(where: { if case .rating(let c) = $0 { c.item.url == url } else { false } }) else { return }
        entries.remove(at: i)
    }

    /// 合成一项的打星（C10）：按编号改这条记录；body 返回 false 时整条拿掉（两个都没写上，PR-153）
    mutating func updateRating(op: Int, _ body: (inout RatingChange) -> Bool) {
        guard let i = entries.lastIndex(where: { if case .rating(let c) = $0 { c.op == op } else { false } }),
              case .rating(var change) = entries[i] else { return }
        if body(&change) { entries[i] = .rating(change) } else { entries.remove(at: i) }
    }

    /// 批量评星里有的文件没写成：从那条记录里拿掉它们（spec X7-04）；全都没写成时整条拿掉
    mutating func dropFromRatingBatch(_ id: Int, urls: Set<URL>) {
        guard let i = entries.firstIndex(where: { if case .ratingBatch(let b) = $0 { b.id == id } else { false } }),
              case .ratingBatch(var batch) = entries[i] else { return }
        batch.changes.removeAll { urls.contains($0.item.url) }
        if batch.changes.isEmpty { entries.remove(at: i) } else { entries[i] = .ratingBatch(batch) }
    }
}
