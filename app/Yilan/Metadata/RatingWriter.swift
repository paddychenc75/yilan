import Foundation

/// 后台写星级的队列（技术方案 4.1）：按文件排队，同一个文件排队时只写最新的值（spec R1-11）
actor RatingWriter {
    struct Job: Sendable {
        let item: MediaItem
        let value: Int
        let mode: RatingStorageMode
        let sidecars: SidecarIndex
    }

    enum Outcome: Sendable {
        case written(RatingFileIO.WriteResult, [FileStamp])
        /// 排队时被同一文件更新的值取代，没有写
        case superseded
        case failed(RatingWriteError)
    }

    typealias Completion = @Sendable (Outcome) async -> Void

    /// 每个盘一条写入的队，和打开文件夹的读盘队分开。不用 Task.detached：盘卡住时一个文件占一个公共线程，
    /// 占满以后连计时都停，3 秒退出、Esc 都不灵（0.9.1 B2 复审）
    private let queues: DiskQueues
    /// 测试用：写入前在写入的线程上做，模拟写入一直不返回
    private let beforeWriteForTesting: (@Sendable (URL) -> Void)?

    /// 每个盘最多同时写几个：和 0.9.0 一样跟着核数走。太少的话，网络盘每个都慢一点，打完一大批马上退出时 3 秒写不完；
    /// 最多 16 个，盘卡死时别占掉太多系统线程（0.9.1 B2，测试实测）
    static let width = min(16, max(4, ProcessInfo.processInfo.activeProcessorCount))

    init(queues: DiskQueues = DiskQueues(width: RatingWriter.width), beforeWriteForTesting: (@Sendable (URL) -> Void)? = nil) {
        self.queues = queues
        self.beforeWriteForTesting = beforeWriteForTesting
    }

    private var running: Set<URL> = []
    private var waiting: [URL: (Job, Completion)] = [:]
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    /// 测试用：写入前停一下，模拟慢盘
    var delayForTesting: Duration?

    var isIdle: Bool { running.isEmpty && waiting.isEmpty }

    func setDelayForTesting(_ d: Duration?) { delayForTesting = d }

    func enqueue(_ job: Job, completion: @escaping Completion) async {
        let url = job.item.url
        if running.contains(url) {
            // 先换再通知：通知时要等，先通知的话几次会挤在一起，有的收不到结果（0.9.1 B2 复审）
            if let (_, old) = waiting.updateValue((job, completion), forKey: url) { await old(.superseded) }
            return
        }
        running.insert(url)
        Task { await self.run(job, completion) }
    }

    private func run(_ job: Job, _ completion: Completion) async {
        if let delayForTesting { try? await Task.sleep(for: delayForTesting) }
        let before = beforeWriteForTesting
        let outcome: Outcome = await queues.run(for: job.item.url) {
            before?(job.item.url)
            do {
                let result = try RatingFileIO.write(job.value, for: job.item, mode: job.mode, sidecars: job.sidecars)
                return .written(result, result.stamps())
            } catch {
                return .failed(SafeReplace.map(error))
            }
        }
        await completion(outcome)
        let url = job.item.url
        if let (next, nextCompletion) = waiting.removeValue(forKey: url) {
            Task { await self.run(next, nextCompletion) }
        } else {
            running.remove(url)
            if isIdle {
                let waiters = idleWaiters
                idleWaiters.removeAll()
                waiters.forEach { $0.resume() }
            }
        }
    }

    /// 等全部写完（退出前，spec S-20）
    func waitUntilIdle() async {
        if isIdle { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }
}
