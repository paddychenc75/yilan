import Foundation

/// 验明一对（v0.7 PR1、PR2、PR13，技术方案第四部分 3.3）：比两个文件的拍摄信息，纯函数。
/// 后台验明（pairsDidLoad、补验）和以后的当场验明（C7）用同一个判断。
///
/// RAW + JPEG：型号、厂商规整（去首尾空白和结尾的 NUL、转小写）后比，拍摄时间比到秒（不比亚秒、不比时区偏移）。
/// 按 `.relaxedRAW`（prd 1.9 第 2 条）：只有「两边都读得出但对不上」「JPEG / HEIF 一边读不出」「RAW 打不开」才不合；
/// RAW 一边读不出的那一项不比。实况照片：两个文件里的实况标记都有并且相同，不看时间和相机。
enum PairVerifier {
    enum Leniency: Sendable { case strict, relaxedRAW }
    /// 已定（prd 1.9 第 2 条）：.relaxedRAW。.strict（1.8 第 20 条字面）只留给测试对照
    static let leniency: Leniency = .relaxedRAW

    /// 一对的两个文件是不是同一张。shownSize、otherSize：扫描时的文件大小，0 字节直接算打不开（不用看记录）
    static func verdict(_ group: ItemGroup, shown: CaptureRecord, other: CaptureRecord,
                        leniency: Leniency = PairVerifier.leniency) -> Bool {
        guard group.shown.fileSize > 0, group.other.fileSize > 0 else { return false }
        return verdict(shown: shown, other: other, kind: group.kind, leniency: leniency)
    }

    /// shown：JPEG / HEIF（实况照片的照片）；other：RAW（实况照片的 .MOV）
    static func verdict(shown: CaptureRecord, other: CaptureRecord, kind: GroupKind,
                        leniency: Leniency = PairVerifier.leniency) -> Bool {
        switch kind {
        case .livePhoto:
            guard let a = shown.livePhotoID, let b = other.livePhotoID, !a.isEmpty else { return false }
            return a == b
        case .rawPlusJPEG:
            return rawPlusJPEG(jpeg: shown, raw: other, leniency: leniency)
        }
    }

    private static func rawPlusJPEG(jpeg: CaptureRecord, raw: CaptureRecord, leniency: Leniency) -> Bool {
        // RAW 打不开（损坏、没有权限、慢盘上读超时）：B 的记录是空的，连宽高都没有（PR-08、PR-285）
        guard raw.displayWidth != nil || raw.displayHeight != nil else { return false }
        // JPEG / HEIF 一边读不出相机或拍摄时间：不合，不放宽（PR-07、PR-08）
        guard let jpegModel = normalized(jpeg.model), let jpegMake = normalized(jpeg.make),
              let jpegTime = jpeg.wallClock else { return false }
        let strict = leniency == .strict
        // 每一项分开比：RAW 读得出就必须相同；RAW 读不出时 .relaxedRAW 不比这一项（PR-06）
        if let rawModel = normalized(raw.model) {
            guard rawModel == jpegModel else { return false }
        } else if strict { return false }
        if let rawMake = normalized(raw.make) {
            guard rawMake == jpegMake else { return false }
        } else if strict { return false }
        if let rawTime = raw.wallClock {
            guard floor(rawTime) == floor(jpegTime) else { return false }
        } else if strict { return false }
        return true
    }

    // MARK: - 当场验明（C7，技术方案第四部分 3.3、3.6 第 2 步）

    /// 当场验读一个文件用的读取器。默认就是 B 的 CaptureReader.read：不排后台索引的队、不读不写索引的表；
    /// 读出来的记录只用来判这一次，不写进 captureRecords。测试里换成假的（慢的、说「不是一对」的）
    typealias Reader = @Sendable (MediaItem) async -> CaptureRecord

    /// 单个文件读这么久没回来就不等了，按「读不出」算（同 FL-108 后台读取的数）。
    /// 读不出的结果是空记录：RAW 一边算打不开、JPEG 一边算读不出相机和时间、实况没有标记，都判「不是一对」（PR-08、PR-285）
    static let readTimeout: Duration = .seconds(10)

    /// 当场验一对：两个文件同时读，每个最多等 timeout，再用和后台验明同一个 verdict 判。
    /// 返回 nil：被取消了（Esc），什么结论都不下，这一对仍是候选（PR-24）
    static func verifyNow(_ group: ItemGroup, reader: @escaping Reader = { await CaptureReader.read($0) },
                          timeout: Duration = PairVerifier.readTimeout) async -> Bool? {
        async let shown = readNow(group.shown, reader: reader, timeout: timeout)
        async let other = readNow(group.other, reader: reader, timeout: timeout)
        let (a, b) = await (shown, other)
        guard let a, let b, !Task.isCancelled else { return nil }
        return verdict(group, shown: a, other: b)
    }

    /// 读一个文件：读完、超时（空记录）、取消（nil）谁先到算谁的。卡住的那次读取留在读取队列上自己结束，结果丢掉
    private static func readNow(_ item: MediaItem, reader: @escaping Reader, timeout: Duration) async -> CaptureRecord? {
        let once = FirstResult<CaptureRecord?>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                once.set(continuation)
                let timer = Task.detached(priority: .userInitiated) {
                    do {
                        try await Task.sleep(for: timeout)
                        once.resume(CaptureRecord())
                    } catch {}
                }
                Task.detached(priority: .userInitiated) {
                    let record = await reader(item)
                    timer.cancel()
                    once.resume(record)
                }
            }
        } onCancel: {
            once.resume(nil)
        }
    }

    /// 型号、厂商的规整：去首尾空白和结尾的 NUL、转小写（实验 2 结论 4：OM、宾得、理光的 RAW 尾部补空格）。空的算读不出
    static func normalized(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return trimmed.isEmpty ? nil : trimmed.lowercased()
    }
}

/// 只接第一次 resume（读完、超时、取消谁先到算谁的）
private final class FirstResult<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    private var early: T?
    private var done = false

    func set(_ c: CheckedContinuation<T, Never>) {
        lock.lock()
        if let early {
            lock.unlock()
            c.resume(returning: early)
            return
        }
        continuation = c
        lock.unlock()
    }

    func resume(_ value: T) {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        if let c = continuation {
            continuation = nil
            lock.unlock()
            c.resume(returning: value)
        } else {
            early = value
            lock.unlock()
        }
    }
}
