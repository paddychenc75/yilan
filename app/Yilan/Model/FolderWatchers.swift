import Foundation

// v0.8 FT22 边栏自己跟着变（技术方案第二部分做法 A8，SB-124 至 SB-129、SB-188）。
// 给边栏里读过并展开着的、本机盘和外接盘上的层各开一个 kqueue 监视（DispatchSource + open(O_EVTONLY)）：
// 目录里有子项新建、删除、改名时目录本身收到 .write。O_EVTONLY 只收通知，不挡推出（实验 X15）。
// 文件描述符只在自己的串行队上开关，主线程不碰盘。不用 FSEvents：它监视整棵子树，给“个人文件夹”开一个，
// ~/Library 里的缓存变化会一直吵。

/// 一组目录监视。update 给出想监视的路径（已按上限裁好），变了的目录 0.3 秒合并一次后报给 onChange（在监视自己的队上调）
final class FolderWatchers: @unchecked Sendable {
    /// 最多同时监视几层；超过的最早展开的那些不监视（要按 ⌘R）
    static let limit = 64

    private let queue = DispatchQueue(label: "com.yilan.folder-watchers", qos: .utility)
    private let coalesce: DispatchTimeInterval
    private let onChange: @Sendable ([String]) -> Void
    // 以下只在 queue 上读写
    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var changed: Set<String> = []
    private var flushScheduled = false

    init(coalesce: DispatchTimeInterval = .milliseconds(300), onChange: @escaping @Sendable ([String]) -> Void) {
        self.coalesce = coalesce
        self.onChange = onChange
    }

    deinit {
        for source in sources.values { source.cancel() }
    }

    /// 换成监视这些路径：不在里面的关掉，新的打开（打不开的——不在了、没有权限——跳过）
    func update(_ paths: Set<String>) {
        queue.async { self.apply(paths) }
    }

    /// 现在真正开着的监视（测试用）
    func activePaths() -> Set<String> {
        queue.sync { Set(sources.keys) }
    }

    private func apply(_ wanted: Set<String>) {
        for (path, source) in sources where !wanted.contains(path) {
            source.cancel()
            sources[path] = nil
        }
        for path in wanted where sources[path] == nil {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: queue)
            source.setEventHandler { [weak self, unowned source] in
                guard let self else { return }
                // 目录自己被删、被改名：旧的描述符跟着它走了，关掉；它的上一级（如果也在监视）会收到 .write
                if !source.data.isDisjoint(with: [.delete, .rename]) {
                    source.cancel()
                    if self.sources[path] === source { self.sources[path] = nil }
                }
                self.mark(path)
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources[path] = source
        }
    }

    private func mark(_ path: String) {
        changed.insert(path)
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + coalesce) { [weak self] in
            guard let self else { return }
            let paths = Array(self.changed)
            self.changed = []
            self.flushScheduled = false
            self.onChange(paths)
        }
    }

    /// 按“最早展开的先让出来”裁到上限：order 是展开的先后（最早的在前）
    static func kept(_ order: [String], limit: Int = FolderWatchers.limit) -> Set<String> {
        Set(order.suffix(limit))
    }
}
