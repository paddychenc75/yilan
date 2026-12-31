import CoreServices
import Foundation

/// 两次扫描之间文件夹的变化
struct FolderDiff: Equatable {
    /// 新出现的文件（不含改名后的）
    var added: [MediaItem] = []
    /// 不见了的文件（不含改名前的）
    var removed: [MediaItem] = []
    /// 同一路径，内容变了（新版本）
    var modified: [MediaItem] = []
    /// 只有创建时间或添加时间变化。需要重排和更新信息面板，不清图片缓存、不重读星级。
    var dateChanges: Set<URL> = []
    /// 改名：旧 → 新（同一个文件编号）
    var renamed: [MediaItem: MediaItem] = [:]

    /// written：一览自己写过的文件现在的编号，旧条目里记的是写之前的
    init(old: [MediaItem], new: [MediaItem], written: (URL) -> UInt64? = { _ in nil }) {
        let oldByPath = Dictionary(old.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
        let newByPath = Dictionary(new.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
        var gone = old.filter { newByPath[$0.url.path] == nil }
        var appeared = new.filter { oldByPath[$0.url.path] == nil }
        for n in new {
            guard let o = oldByPath[n.url.path] else { continue }
            // 同名替换可能连大小和修改时间都保留。两次都取得文件编号时先核对身份。
            let replaced = o.fileID != nil && n.fileID != nil && o.fileID != n.fileID
            if replaced || o.modificationDate != n.modificationDate || o.fileSize != n.fileSize {
                modified.append(n)
            } else if o.creationDate != n.creationDate || o.addedDate != n.addedDate {
                dateChanges.insert(n.url)
            }
        }
        for g in gone {
            // 先认列表里现在的编号：一览写过以后别的软件可能又存过，记下的那个就旧了
            let match = [g.fileID, written(g.url)].lazy.compactMap { $0 }
                .compactMap { id in appeared.firstIndex { $0.fileID == id } }.first
            if let match { renamed[g] = appeared.remove(at: match) }
        }
        gone.removeAll { renamed[$0] != nil }
        added = appeared
        removed = gone
    }

    var isEmpty: Bool { added.isEmpty && removed.isEmpty && modified.isEmpty && renamed.isEmpty && dateChanges.isEmpty }

    /// 文件内容或路径受影响的条目（清图片缓存用）
    var changedURLs: Set<URL> {
        var urls = Set((added + removed + modified).map(\.url))
        for (from, to) in renamed { urls.insert(from.url); urls.insert(to.url) }
        return urls
    }
}

/// 当前文件被删除或移走后显示哪一个
enum SyncSelection {
    /// 在旧列表里从当前项往后找第一个还在的；后面都没了就往前找。
    /// 返回新版本的文件和是否是“下一个”
    static func replacement(for current: MediaItem, oldList: [MediaItem], newList: [MediaItem]) -> (item: MediaItem, isNext: Bool)? {
        let newByPath = Dictionary(newList.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
        guard let i = oldList.firstIndex(of: current) else { return newList.first.map { ($0, true) } }
        for j in oldList.indices where j > i {
            if let n = newByPath[oldList[j].url.path] { return (n, true) }
        }
        for j in oldList.indices.reversed() where j < i {
            if let n = newByPath[oldList[j].url.path] { return (n, false) }
        }
        return newList.first.map { ($0, true) }
    }
}

/// 一次文件夹事件回调里要做的事（技术方案 3.2.6、实验 T3）
struct FolderEvents: Equatable {
    /// 有文件新增、删除、改名、内容变了（或者看不出来）：照旧整个重扫
    var contentChanged = false
    /// 需要重读标签、锁定状态的文件（真实路径）。可能同时需要重扫目录。
    var attributePaths: Set<String> = []

    var isEmpty: Bool { !contentChanged && attributePaths.isEmpty }

    /// 按事件标志分类（实验 T3）：标签变化报 XattrMod（同时有 FinderInfoMod），锁定变化报 InodeMetaMod，内容变化报 Modified。
    /// 标志会累积。刚重扫过改名的文件又被打了标签时，重扫可能看不出差异，仍要保留属性事件。
    static func classify(_ events: [(path: String, flags: FSEventStreamEventFlags)], folderPath: String) -> FolderEvents {
        let folder = folderPath.lowercased()
        let content = FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved
            | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemModified)
        let rescan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
            | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged)
        let attributes = FSEventStreamEventFlags(kFSEventStreamEventFlagItemXattrMod | kFSEventStreamEventFlagItemFinderInfoMod
            | kFSEventStreamEventFlagItemInodeMetaMod)
        var result = FolderEvents()
        for (path, flags) in events {
            let p = path.lowercased()
            if flags & rescan != 0 { result.contentChanged = true; continue }
            if p == folder { result.contentChanged = true; continue }
            guard (p as NSString).deletingLastPathComponent == folder else { continue }
            if flags & attributes != 0 {
                result.attributePaths.insert(path)
            }
            // 仅属性变化不重扫。识别不出的事件照旧重扫。
            if flags & content != 0 || flags & attributes == 0 {
                result.contentChanged = true
            }
        }
        return result
    }
}

/// 监听文件夹（FSEvents，0.3 秒合并一次）。只关心这一层的增、删、改名、修改，子文件夹里的变化忽略
@MainActor
final class FolderWatcher {
    nonisolated(unsafe) private var stream: FSEventStreamRef?
    private let folderPath: String
    private let onChange: @MainActor (FolderEvents) -> Void

    /// FSEvents 报的是真实路径（/tmp → /private/tmp），监视和比较都用真实路径。realpath 会碰盘：在后台调（v0.8 A5）
    nonisolated static func realPath(of folder: URL) -> String? {
        guard let real = realpath(folder.path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    convenience init?(folder: URL, onChange: @escaping @MainActor (FolderEvents) -> Void) {
        guard let real = Self.realPath(of: folder) else { return nil }
        self.init(realPath: real, onChange: onChange)
    }

    /// realPath：已经在后台算好的真实路径（FolderWatcher.realPath(of:)）
    init?(realPath: String, onChange: @escaping @MainActor (FolderEvents) -> Void) {
        folderPath = realPath.lowercased()
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            let events = list.enumerated().map { (path: $0.element, flags: $0.offset < count ? flags[$0.offset] : 0) }
            // 回调在主队列上（见 FSEventStreamSetDispatchQueue）
            MainActor.assumeIsolated { watcher.handle(events) }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                                             | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(nil, callback, &context, [realPath] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags)
        else { return nil }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func handle(_ events: [(path: String, flags: FSEventStreamEventFlags)]) {
        let classified = FolderEvents.classify(events, folderPath: folderPath)
        if !classified.isEmpty { onChange(classified) }
    }
}
