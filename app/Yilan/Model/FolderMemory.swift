import Foundation

/// 一个文件夹记下的东西（v0.7 RM1、ST5；技术方案第五部分 3.5、第一部分 8.2）
struct FolderRecord: Codable, Equatable, Sendable {
    /// 兼容旧版的目录排序记录。VA5 起只随浏览位置保留，列表不再读取它。
    var sort: ItemSortOrder?
    /// 上次离开时看的那个文件的文件名（不是完整路径，RM-20）
    var lastFile: String?
    /// 最后一次打开或改动的时间：超过 500 条时先丢最久的（RM-17）
    var touched: Date

    /// sort 和 lastFile 都没有的记录不留，不占名额
    var isEmpty: Bool { sort == nil && lastFile == nil }
}

/// 每个文件夹的「上次看到哪一张」和旧版排序记录，存在一览自己的数据目录里的 folder-memory.json。
/// 不往用户的文件夹里写任何东西（RM-19、RM-30）。
///
/// - 键是 `folder.standardizedFileURL.path`（和 RecentFolders 一样）。
/// - 改动只改内存并标脏，1 秒后合并成一次写（后台串行队列）；退出、失去激活时 `flush()` 同步写。
/// - 整个文件原子替换（写临时文件再换名），不会留下写了一半的文件。写失败只记日志。
/// - 读不出来（不是 JSON、字段不对）当成空的，下次写入时覆盖；文件里的 version 比认识的大时这一次运行只读不写。
@MainActor
final class FolderMemory {
    /// 文件位置取 AppDefaults.dataDirectory；跑单元测试时（dataDirectory 为 nil）只在内存里
    static let shared = FolderMemory(fileURL: AppDefaults.dataDirectory?.appendingPathComponent(fileName))
    nonisolated static let fileName = "folder-memory.json"
    static let limit = 500
    /// 这一版写的格式版本
    nonisolated static let version = 1
    /// 改动后多久合并写一次
    static let writeDelay: Duration = .seconds(1)

    /// 文件格式：{"version":1,"folders":{"<文件夹路径>":{…}}}
    struct Stored: Codable {
        var version: Int
        var folders: [String: FolderRecord]
    }

    /// nil = 只在内存里（测试）
    let fileURL: URL?
    private(set) var records: [String: FolderRecord] = [:]
    /// 文件里的 version 比这一版认识的大（装过更新的版本又退回来）：只在内存里记，不写文件，免得冲掉新版本的数据
    private(set) var readOnly = false
    /// 打开时文件不存在（第一次运行）：seedIfEmpty 才垫底
    private(set) var fileWasMissing = true
    private var dirty = false
    private var writeTask: Task<Void, Never>?
    /// 后台写盘的串行队列：两次写不会交错
    nonisolated private static let writeQueue = DispatchQueue(label: "yilan.folder-memory", qos: .utility)

    init(fileURL: URL?) {
        self.fileURL = fileURL
        guard let fileURL else { return }
        guard let data = try? Data(contentsOf: fileURL) else {
            fileWasMissing = !FileManager.default.fileExists(atPath: fileURL.path)
            return
        }
        fileWasMissing = false
        let loaded = Self.decode(data)
        records = loaded.records
        readOnly = loaded.newerVersion
    }

    /// 解码文件内容。读不出来当成空的；version 比认识的大时照读，但标记成只读
    nonisolated static func decode(_ data: Data) -> (records: [String: FolderRecord], newerVersion: Bool) {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let stored = try? decoder.decode(Stored.self, from: data) else {
            // 整体读不出：也许是更新的版本换了记录的样子。只要 version 读得出来且更大，就不覆盖它
            if let head = try? JSONDecoder().decode(VersionOnly.self, from: data), head.version > version {
                return ([:], true)
            }
            return ([:], false)
        }
        return (stored.folders.filter { !$0.value.isEmpty }, stored.version > version)
    }

    private struct VersionOnly: Decodable { var version: Int }

    /// 编码成文件内容：键排好序，同样的内容写出同样的字节；没有的字段不写
    nonisolated static func encode(_ records: [String: FolderRecord]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(Stored(version: version, folders: records))
    }

    static func key(_ folder: URL) -> String { folder.standardizedFileURL.path }

    // MARK: - 读

    func record(for folder: URL) -> FolderRecord? { records[Self.key(folder)] }

    // MARK: - 改

    /// 打开文件夹时调：有记录就更新时间（最近用过的不先丢）。没有记录不新建（空记录不占名额）
    func touch(_ folder: URL, at date: Date = Date()) {
        let key = Self.key(folder)
        guard records[key] != nil else { return }
        records[key]?.touched = date
        changed()
    }

    /// B 调（ST5）：nil 表示改回默认
    func setSort(_ sort: ItemSortOrder?, for folder: URL, at date: Date = Date()) {
        update(folder, at: date) { $0.sort = sort }
    }

    func setLastFile(_ name: String?, for folder: URL, at date: Date = Date()) {
        update(folder, at: date) { $0.lastFile = name }
    }

    /// 「清除菜单」：只清位置；排序留着（RM-15、RM-16）
    func clearPositions() {
        guard records.values.contains(where: { $0.lastFile != nil }) else { return }
        for key in Array(records.keys) {
            records[key]?.lastFile = nil
            if records[key]?.isEmpty == true { records[key] = nil }
        }
        changed()
    }

    /// 第一次运行（文件还不存在）：用 0.6 的最近打开垫底，升级后第一次启动仍回到上次那一张。
    /// 只取封面就在这个文件夹里的（封面的上级目录就是这个文件夹）
    func seedIfEmpty(from recents: [RecentFolder]) {
        guard fileWasMissing, records.isEmpty else { return }
        fileWasMissing = false
        for recent in recents.prefix(RecentFolders.limit) {
            guard let cover = recent.coverPath else { continue }
            let coverURL = URL(fileURLWithPath: cover)
            guard Self.key(coverURL.deletingLastPathComponent()) == Self.key(recent.url) else { continue }
            records[Self.key(recent.url)] = FolderRecord(sort: nil, lastFile: coverURL.lastPathComponent, touched: recent.openedAt)
        }
        if !records.isEmpty { changed() }
    }

    private func update(_ folder: URL, at date: Date, _ change: (inout FolderRecord) -> Void) {
        let key = Self.key(folder)
        var record = records[key] ?? FolderRecord(touched: date)
        let before = records[key]
        change(&record)
        record.touched = date
        if record.isEmpty {
            guard before != nil else { return }
            records[key] = nil
        } else {
            records[key] = record
            evictIfNeeded()
        }
        changed()
    }

    /// 超过 500 条：最久没打开的先丢（RM-17）
    private func evictIfNeeded() {
        let extra = records.count - Self.limit
        guard extra > 0 else { return }
        let oldest = records.sorted { $0.value.touched < $1.value.touched }.prefix(extra).map(\.key)
        for key in oldest { records[key] = nil }
    }

    // MARK: - 写盘

    private func changed() {
        dirty = true
        guard fileURL != nil, !readOnly, writeTask == nil else { return }
        writeTask = Task { [weak self] in
            try? await Task.sleep(for: Self.writeDelay)
            guard let self, !Task.isCancelled else { return }
            self.writeTask = nil
            self.writeInBackground()
        }
    }

    private func snapshot() -> (URL, Data)? {
        guard dirty, let fileURL, !readOnly else { return nil }
        dirty = false
        do {
            return (fileURL, try Self.encode(records))
        } catch {
            Log.app.error("位置记录编码失败 \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func writeInBackground() {
        guard let (url, data) = snapshot() else { return }
        Self.writeQueue.async { Self.write(data, to: url) }
    }

    /// 同步写一次（退出、失去激活时）。先等后台那一次写完，保证落盘的是最新的
    func flush() {
        writeTask?.cancel()
        writeTask = nil
        let pending = snapshot()
        Self.writeQueue.sync {
            if let (url, data) = pending { Self.write(data, to: url) }
        }
    }

    /// 唯一的写调用：原子替换（写临时文件再换名）。目录不存在时先建；失败只记日志，内存里的照用（ST-51）
    nonisolated private static func write(_ data: Data, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            Log.app.error("位置记录写入失败 \(error.localizedDescription, privacy: .public)")
        }
    }
}
