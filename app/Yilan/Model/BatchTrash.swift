import Foundation

/// 移到废纸篓、放回（spec X3，v0.7 C3 起单项删除也走这里）。会碰磁盘，在后台调用；不碰界面状态。
/// 单位是项（OpUnit，只有 planUnits 造得出来）：一项的文件要么都进废纸篓，要么都留在原处；
/// 动到一半失败就把已经进去的放回去，放不回去就逐个写明在哪（技术方案第四部分 3.7、防线 D3、D4）
enum BatchTrash {
    /// 移不走、放不回的一个文件和原因
    struct Failure: Equatable, Sendable {
        let item: MediaItem
        let reason: String
    }

    struct Result: Sendable {
        var moved: [TrashedUnit] = []
        var failed: [UnitFailure] = []
        /// 动到一半、又没能全部放回的项
        var stranded: [StrandedUnit] = []
        var companionIssues: [CompanionIssue] = []
        /// 点了「停止」之后没有处理的（显示文件）
        var untouched: [MediaItem] = []
    }

    /// 「停止」的开关：界面那边置位，后台每处理完一项看一眼（只在两项之间生效，PR-136）
    final class StopFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func stop() { lock.lock(); value = true; lock.unlock() }
        var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// 按顺序逐项移到废纸篓。一项失败不影响其余的；trash、restore 可以在测试里换成会失败的版本
    static func run(_ units: [OpUnit], stop: StopFlag,
                    trash: @Sendable (URL) throws -> URL = TrashService.trash,
                    restore: @Sendable (TrashEntry) throws -> Void = TrashService.restore,
                    progress: @Sendable (Int) -> Void = { _ in }) -> Result {
        var result = Result()
        for (index, unit) in units.enumerated() {
            if stop.isStopped {
                result.untouched = units[index...].map(\.shown)
                break
            }
            // 附带文件 C18 接上；在那之前 planUnits 不会给
            assert(unit.companions.isEmpty, "附带文件还没有接上（C18）")
            switch trashUnit(unit, trash: trash, restore: restore) {
            case .moved(let moved): result.moved.append(moved)
            case .failed(let failure): result.failed.append(failure)
            case .stranded(let stranded): result.stranded.append(stranded)
            }
            progress(index + 1)
        }
        return result
    }

    private enum UnitOutcome {
        case moved(TrashedUnit)
        case failed(UnitFailure)
        case stranded(StrandedUnit)
    }

    /// 一项：先全部检查，再按顺序移（文件 → 它的小文件 → 下一个文件 → 它的小文件，PR-116）
    private static func trashUnit(_ unit: OpUnit, trash: (URL) throws -> URL, restore: (TrashEntry) throws -> Void) -> UnitOutcome {
        let fm = FileManager.default
        if let failure = preflight(unit, mode: nil) { return .failed(failure) }
        var done: [TrashEntry] = []
        for (k, file) in unit.files.enumerated() {
            let url = file.item.url
            do {
                let trashed = try trash(url)
                var entry = TrashEntry(item: file.item, trashedURL: trashed)
                // 小文件失败不影响照片本身（spec S-23）
                if let side = file.sidecar, fm.fileExists(atPath: side.path), let t = try? trash(side) { entry.sidecar = (side, t) }
                done.append(entry)
            } catch {
                let reason = reason(for: error, url: url)
                guard k > 0 else { return .failed(UnitFailure(shown: unit.shown, file: file.item, reason: reason, kind: .failed)) }
                return rollBack(unit, done: done, failed: file.item, reason: reason, restore: restore)
            }
        }
        return .moved(TrashedUnit(shown: unit.shown, files: done))
    }

    /// 第 k 个文件（k ≥ 1）失败：把已经进废纸篓的按相反的顺序放回原处（连小文件）。
    /// 全部放回 → 失败（已放回）；有放不回的 → 逐个文件记下现在在哪
    private static func rollBack(_ unit: OpUnit, done: [TrashEntry], failed: MediaItem, reason: String,
                                 restore: (TrashEntry) throws -> Void) -> UnitOutcome {
        let fm = FileManager.default
        var putBack: [URL] = []
        var locations: [StrandedUnit.Location] = []
        var stranded = false
        for entry in done.reversed() {
            do {
                try restore(entry)
                putBack.append(entry.item.url)
                locations.append(.init(file: entry.item.url, place: .inPlace))
            } catch {
                stranded = true
                locations.append(.init(file: entry.item.url, place: .inTrash(entry.trashedURL)))
            }
            // 小文件也要回到原处，回不去的同样要说
            if let side = entry.sidecar {
                if fm.fileExists(atPath: side.original.path), !fm.fileExists(atPath: side.trashed.path) {
                    putBack.append(side.original)
                    locations.append(.init(file: side.original, place: .inPlace))
                } else {
                    stranded = true
                    locations.append(.init(file: side.original, place: .inTrash(side.trashed)))
                }
            }
        }
        // 没动过的文件都在原处
        let moved = Set(done.map(\.item.url))
        for file in unit.files where !moved.contains(file.item.url) {
            locations.append(.init(file: file.item.url, place: .inPlace))
        }
        if stranded {
            return .stranded(StrandedUnit(shown: unit.shown, failedFile: failed.url, reason: reason, locations: locations))
        }
        return .failed(UnitFailure(shown: unit.shown, file: failed, reason: reason, putBack: putBack, kind: .rolledBack))
    }

    /// 开始前检查（防线 D3）。mode 为 nil 是移到废纸篓；.copy 只要求读得到。
    /// 都在原处是每一项都查（0.6 批量删除本来就查）。锁定、所在位置可写 / 可读只在一项有两个以上文件时查：
    /// 一个文件的项没有「动了一半」的可能，失败了和 0.6 一样由动手时的错误说明原因，这样各种磁盘上的行为和 0.6 完全一致
    /// （access 在 exFAT、SMB 上可不可信还没验证，技术方案第四部分第 8 节第 7 条）
    static func preflight(_ unit: OpUnit, mode: BatchTransfer.Mode?) -> UnitFailure? {
        let fm = FileManager.default
        for file in unit.files where !fm.fileExists(atPath: file.item.url.path) {
            return UnitFailure(shown: unit.shown, file: file.item, reason: String(localized: "文件已经不在原处"), kind: .missing)
        }
        guard unit.files.count > 1 else { return nil }
        for file in unit.files {
            let url = file.item.url
            if mode == .copy {
                if access(url.path, R_OK) != 0 {
                    return UnitFailure(shown: unit.shown, file: file.item, reason: String(localized: "没有权限"), kind: .preflight)
                }
                continue
            }
            if FileLock.isLocked(url) {
                return UnitFailure(shown: unit.shown, file: file.item, reason: String(localized: "文件已锁定"), kind: .preflight)
            }
            if access(url.deletingLastPathComponent().path, W_OK) != 0 {
                return UnitFailure(shown: unit.shown, file: file.item, reason: String(localized: "没有权限"), kind: .preflight)
            }
        }
        return nil
    }

    private struct Missing: Error {}

    /// 移不走的原因（spec X3-13）
    static func reason(for error: Error, url: URL) -> String {
        if error is Missing || !FileManager.default.fileExists(atPath: url.path) { return String(localized: "文件已经不在原处") }
        // 访达里「已锁定」的文件
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        if attributes?[.immutable] as? Bool == true { return String(localized: "文件已锁定") }
        let ns = error as NSError
        // 复制 / 移动（spec R9）直接给的是系统错误码
        let posix = ns.domain == NSPOSIXErrorDomain ? ns.code : (ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFeatureUnsupportedError: return String(localized: "这个位置没有废纸篓")
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError: return String(localized: "没有权限")
            case NSFileWriteVolumeReadOnlyError: return String(localized: "没有权限")
            default: break
            }
        }
        if posix == Int(EACCES) || posix == Int(EPERM) || posix == Int(EROFS) { return String(localized: "没有权限") }
        return ns.localizedDescription
    }

    struct RestoreResult: Sendable {
        /// 放回了的项（files 只留真的放回了的文件）
        var restored: [TrashedUnit] = []
        var failed: [Failure] = []
        /// 和 failed 一一对应：系统给的原因原文（单项撤销的提示条照 0.6 用它）
        var underlying: [String] = []
    }

    /// 把一批项从废纸篓放回原位（spec X3-16、X3-17）：逐项、逐文件放回，放不回的跳过，其余照常。
    /// 原位置已有同名文件时不放（不覆盖）
    static func restore(_ units: [TrashedUnit],
                        restore: (TrashEntry) throws -> Void = TrashService.restore) -> RestoreResult {
        var result = RestoreResult()
        for unit in units {
            var back = unit
            back.files = []
            for entry in unit.files {
                do {
                    try restore(entry)
                    back.files.append(entry)
                } catch {
                    let reason: String
                    switch error {
                    case TrashService.Failure.originalExists: reason = String(localized: "原位置已经有同名文件")
                    case TrashService.Failure.missingInTrash: reason = String(localized: "废纸篓里已经没有这个文件")
                    default: reason = error.localizedDescription
                    }
                    result.failed.append(Failure(item: entry.item, reason: reason))
                    result.underlying.append(error.localizedDescription)
                }
            }
            if !back.files.isEmpty { result.restored.append(back) }
        }
        return result
    }
}

/// 批量操作报进度时的节流：最多每 0.1 秒往界面发一次，最后一个一定发。
/// 不节流的话，几万个文件会往主线程塞几万次更新，「停止」的点击要排很久才轮到（界面验证时点停止后又多移走了约 5000 个）
final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    private let interval: TimeInterval
    private let total: Int

    init(total: Int, interval: TimeInterval = 0.1) {
        self.total = total
        self.interval = interval
    }

    /// 这一次要不要发
    func shouldReport(_ done: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        guard done >= total || now.timeIntervalSince(last) >= interval else { return false }
        last = now
        return true
    }
}
