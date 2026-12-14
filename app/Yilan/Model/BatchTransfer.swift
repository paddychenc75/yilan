import Darwin
import Foundation

/// 复制到 / 移动到文件夹（spec R9）。会碰磁盘，在后台调用；不碰界面状态。
/// 原则：绝不覆盖目标里已有的文件；任何一步失败都不能丢文件（失败的那一项两边恢复原样）。
/// v0.7 C3 起单位是项（OpUnit，只有 planUnits 造得出来）：一项的全部文件用同一个序号；同盘移动逐个改名、失败改回去；
/// 复制和跨盘移动先把这一项的文件全部复制过去并核对，再删原件（跨盘移动），中途失败只删一览自己刚复制出来的副本
/// （技术方案第四部分 3.8、防线 D3–D5）
enum BatchTransfer {
    enum Mode: Sendable, Equatable { case copy, move }

    /// 一起放过去的 .xmp 小文件：原来的位置、新的位置
    struct SidecarPlaced: Equatable, Sendable {
        let source: URL
        let destination: URL
    }

    /// 一个文件放到了哪里（撤销移动时按它移回去）
    struct Placed: Equatable, Sendable {
        /// 原来的文件（item.url 是原位置）
        let item: MediaItem
        let destination: URL
        var sidecar: SidecarPlaced?

        /// 目标里有同名文件，加了序号（spec R9-05）
        var renamed: Bool { item.url.lastPathComponent != destination.lastPathComponent }
    }

    struct Result: Sendable {
        var placed: [PlacedUnit] = []
        var failed: [UnitFailure] = []
        /// 动到一半、又没能全部恢复的项
        var stranded: [StrandedUnit] = []
        var companionIssues: [CompanionIssue] = []
        /// 点了「停止」之后没有处理的（显示文件）
        var untouched: [MediaItem] = []
        /// 复制到常用文件夹时那边已经有了、没有复制的项（显示文件，v0.8 FV-72、FV-73）
        var alreadyThere: [MediaItem] = []
    }

    /// 一个文件此刻的大小和修改时间（lstat，不跟进符号链接）。修改时间用整数纳秒，比较时不经浮点数（实验 X16）
    struct FileStamp: Equatable, Sendable {
        var size: Int64
        /// st_mtimespec 换成纳秒
        var modified: Int64
        /// 是普通文件（S_ISREG）：文件夹、符号链接都不算
        var isRegular: Bool
    }

    /// 磁盘操作：测试里可以换成会在某一步失败的版本（模拟跨磁盘、磁盘满、改名失败、删不掉）
    struct Disk: Sendable {
        /// 文件和目标文件夹在同一个磁盘上：移动时直接改名
        var sameVolume: @Sendable (URL, URL) -> Bool = BatchTransfer.sameVolume
        /// 把文件复制到一个还不存在的位置（保留修改时间等属性）
        var copy: @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }
        /// 不覆盖的改名（目标存在就失败）
        var rename: @Sendable (URL, URL) throws -> Void = { try BatchTransfer.renameExclusive($0, to: $1) }
        /// 删除：只用在一览这一次自己刚复制出来的副本，和跨盘移动时已经核对过副本的原件上（见 removeOwnCopy、removeMovedOriginal）
        var remove: @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
        /// 读大小和修改时间（v0.8「已经有这张了」用，只读）；读不到返回 nil
        var stamp: @Sendable (URL) -> FileStamp? = { BatchTransfer.liveStamp($0) }

        static let live = Disk()
    }

    struct SizeMismatch: Error {}

    /// 跨盘移动（place 的 .move）：副本已核对放好，删原件时原件已经不在原处。副本保留在 kept，没有删
    struct OriginalGone: Error {
        let kept: URL
        let underlying: Error
    }

    // MARK: - 整批

    /// 按顺序逐项复制或移动到 folder。一项失败不影响其余的（spec R9-10）；小文件由 planUnits 定好（规则同 X3-06）。
    /// skipExisting：只有复制到常用文件夹时传 true（v0.8 FV-78）——每一项复制之前当场看那边是不是已经有了，有了就跳过、记进
    /// alreadyThere，进度照样加一；判断错的后果只会是少复制一项，绝不覆盖（覆盖由 transferUnit 只往空着的名字上放来保证）
    static func run(_ units: [OpUnit], to folder: URL, mode: Mode, stop: BatchTrash.StopFlag, disk: Disk = .live,
                    skipExisting: Bool = false, progress: @Sendable (Int) -> Void = { _ in }) -> Result {
        var result = Result()
        for (index, unit) in units.enumerated() {
            if stop.isStopped {
                result.untouched = units[index...].map(\.shown)
                break
            }
            if skipExisting, mode == .copy, isAlreadyThere(unit, in: folder, stamp: disk.stamp) {
                result.alreadyThere.append(unit.shown)
                progress(index + 1)
                continue
            }
            switch transferUnit(unit, to: folder, mode: mode, disk: disk) {
            case .placed(let placed, let issues):
                result.placed.append(placed)
                result.companionIssues += issues
            case .failed(let failure): result.failed.append(failure)
            case .stranded(let stranded): result.stranded.append(stranded)
            }
            progress(index + 1)
        }
        return result
    }

    private enum UnitOutcome {
        /// 放好了；附带文件没跟上的另列（视频已经到了，C18）
        case placed(PlacedUnit, [CompanionIssue])
        case failed(UnitFailure)
        case stranded(StrandedUnit)
    }

    /// 一项里要放过去的一个文件（照片、视频或小文件）
    private struct Step {
        let source: URL
        let dest: URL
        /// 属于 unit.files 的第几个
        let file: Int
        let isSidecar: Bool
    }

    /// 动到一半出的错
    private struct StepError: Error {
        let step: Int
        let error: Error
        /// 已经动过、又放回原处的原件
        var putBack: [URL] = []
        /// 回退时没能删掉的、一览自己刚复制出来的副本
        var leftovers: [URL] = []
    }

    /// 复制或移动一项。目标里有同名文件时在文件名后加空格和序号（「IMG_2035 2.HEIC」），
    /// 一项的全部文件和小文件用同一个序号：只要有一个重名，全部用下一个（spec R9-05、PR-125）
    private static func transferUnit(_ unit: OpUnit, to folder: URL, mode: Mode, disk: Disk) -> UnitOutcome {
        let fm = FileManager.default
        if let failure = BatchTrash.preflight(unit, mode: mode) { return .failed(failure) }
        let sidecars = unit.files.map { $0.sidecar.flatMap { fm.fileExists(atPath: $0.path) ? $0 : nil } }
        let sameDisk = mode == .move && disk.sameVolume(unit.files[0].item.url, folder)
        // 相机附带文件只在移动时跟着走（复制不带，PR-250）；已经不在的不管
        let companions = mode == .move ? unit.companions.filter { fm.fileExists(atPath: $0.path) } : []
        var n = 1
        while n < 10_000 {
            let steps = makeSteps(unit, sidecars: sidecars, folder: folder, n: n)
            // 附带文件和视频用同一个序号（PR-252）：定序号时它们的名字也要空着
            let companionDests = companions.map { folder.appendingPathComponent(Self.numbered($0.lastPathComponent, n)) }
            let numbered = n > 1
            n += 1
            // 这一项所有要放过去的名字都要空着
            if steps.contains(where: { fm.fileExists(atPath: $0.dest.path) })
                || companionDests.contains(where: { fm.fileExists(atPath: $0.path) }) { continue }
            let outcome: Attempt
            if sameDisk {
                outcome = renameAll(steps, disk: disk)
            } else {
                outcome = copyAll(steps, removeOriginals: mode == .move, disk: disk)
            }
            switch outcome {
            case .done:
                let files = unit.files.indices.map { i -> Placed in
                    let main = steps.first { $0.file == i && !$0.isSidecar }!
                    var placed = Placed(item: unit.files[i].item, destination: main.dest)
                    if let side = steps.first(where: { $0.file == i && $0.isSidecar }) {
                        placed.sidecar = SidecarPlaced(source: side.source, destination: side.dest)
                    }
                    return placed
                }
                // 视频成功之后才动附带文件（PR-248）；动不了的留在原处，不影响视频（PR-253）
                let (extras, issues) = moveCompanions(Array(zip(companions, companionDests)), disk: disk)
                return .placed(PlacedUnit(shown: unit.shown, files: files, extras: extras, renamed: numbered), issues)
            case .conflict:
                continue   // 检查之后刚好有人放了同名文件：已经全部退回，换下一个序号重来（仍是同一个序号）
            case .failed(let failure):
                let file = unit.files[steps[failure.step].file].item
                let reason = BatchTrash.reason(for: failure.error, url: file.url)
                // 真有原件被动过、又放回了，才算「放回原处」；复制、跨盘移动的 A 段失败时原件一个都没动过（C7–C12 审查第 5 条）
                let anyMoved = !failure.putBack.isEmpty
                return .failed(UnitFailure(shown: unit.shown, file: file, reason: reason, putBack: failure.putBack,
                                           kind: anyMoved ? .rolledBack : .failed,
                                           problem: BatchTrash.problem(for: failure.error, url: file.url), leftovers: failure.leftovers))
            case .stranded(let failure, let locations):
                let file = unit.files[steps[failure.step].file].item
                return .stranded(StrandedUnit(shown: unit.shown, failedFile: file.url,
                                              reason: BatchTrash.reason(for: failure.error, url: file.url), locations: locations,
                                              problem: BatchTrash.problem(for: failure.error, url: file.url), leftovers: failure.leftovers))
            }
        }
        let file = unit.files[0].item
        let error = CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: file.url.path])
        return .failed(UnitFailure(shown: unit.shown, file: file, reason: BatchTrash.reason(for: error, url: file.url), kind: .failed))
    }

    /// 相机附带文件逐个移到定好的名字（C18）：锁定的、移不动的留在原处，记成问题；
    /// 同盘改名、跨盘复制核对后再删原件（place），失败时 place 自己把目标里的副本收拾掉、原件不动
    private static func moveCompanions(_ moves: [(source: URL, dest: URL)], disk: Disk) -> (extras: [MovedFile], issues: [CompanionIssue]) {
        var extras: [MovedFile] = []
        var issues: [CompanionIssue] = []
        for (source, dest) in moves {
            if FileLock.isLocked(source) {
                issues.append(CompanionIssue(file: source, reason: String(localized: "文件已锁定"), problem: .locked))
                continue
            }
            do {
                try place(source, at: dest, mode: .move, disk: disk)
                extras.append(MovedFile(original: source, current: dest))
            } catch let gone as OriginalGone {
                // 删原件时原件已经不在：目标里核对过的那份是唯一的一份，算移过去了
                extras.append(MovedFile(original: source, current: gone.kept))
            } catch {
                issues.append(CompanionIssue(file: source, reason: BatchTrash.reason(for: error, url: source),
                                             problem: BatchTrash.problem(for: error, url: source)))
            }
        }
        if !issues.isEmpty { Log.app.error("有 \(issues.count) 个附带文件没能移动") }
        return (extras, issues)
    }

    /// 这一项在序号 n 下的全部步骤：文件 → 它的小文件 → 下一个文件 → 它的小文件（PR-116）
    private static func makeSteps(_ unit: OpUnit, sidecars: [URL?], folder: URL, n: Int) -> [Step] {
        var steps: [Step] = []
        for (i, file) in unit.files.enumerated() {
            let source = file.item.url
            let name = numbered(source.lastPathComponent, n)
            steps.append(Step(source: source, dest: folder.appendingPathComponent(name), file: i, isSidecar: false))
            if let side = sidecars[i] {
                let sideName = sidecarName(side, photo: source, newName: name, numbered: n > 1)
                steps.append(Step(source: side, dest: folder.appendingPathComponent(sideName), file: i, isSidecar: true))
            }
        }
        return steps
    }

    private enum Attempt {
        case done
        /// 目标名字被别人抢了，已经全部退回
        case conflict
        /// 失败，已经全部恢复原样
        case failed(StepError)
        /// 失败，而且没能全部恢复：逐个文件现在在哪
        case stranded(StepError, [StrandedUnit.Location])
    }

    private static func isConflict(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == NSPOSIXErrorDomain && ns.code == Int(EEXIST)
    }

    /// 同盘移动：按顺序不覆盖地改名；第 k 个失败就把前面的按相反顺序改回去（原位置刚腾出来，同样是不覆盖的改名）
    private static func renameAll(_ steps: [Step], disk: Disk) -> Attempt {
        var done: [Step] = []
        for (k, step) in steps.enumerated() {
            do {
                try disk.rename(step.source, step.dest)
                done.append(step)
            } catch {
                let failure = StepError(step: k, error: error)
                var locations: [StrandedUnit.Location] = []
                var stranded = false
                for back in done.reversed() {
                    do {
                        try disk.rename(back.dest, back.source)
                        locations.append(.init(file: back.source, place: .inPlace))
                    } catch {
                        stranded = true
                        locations.append(.init(file: back.source, place: .inFolder(back.dest)))
                    }
                }
                if stranded {
                    for rest in steps[k...] { locations.append(.init(file: rest.source, place: .inPlace)) }
                    return .stranded(failure, locations)
                }
                var rolled = failure
                rolled.putBack = done.map(\.source)
                return isConflict(error) ? .conflict : .failed(rolled)
            }
        }
        return .done
    }

    /// 复制、跨盘移动：A 段先把这一项的全部文件复制过去并核对大小（任何一个失败只删自己刚复制的副本，原件一个字节都没动过）；
    /// 跨盘移动再进 B 段按顺序删原件（第 k 个删不掉：前面已删的从副本复制回原处，再删掉目标里的副本）
    private static func copyAll(_ steps: [Step], removeOriginals: Bool, disk: Disk) -> Attempt {
        var created: Set<URL> = []
        // A 段
        for (k, step) in steps.enumerated() {
            do {
                try place(step.source, at: step.dest, mode: .copy, disk: disk)
                created.insert(step.dest)
            } catch {
                var failure = StepError(step: k, error: error)
                // 原件都在原处，只是目标里多了删不掉的副本：不丢文件，按失败报，并写明留下了哪些副本（dev-notes：不能只写日志）
                for made in steps[..<k] where !removeOwnCopy(made.dest, created: created, disk: disk) {
                    failure.leftovers.append(made.dest)
                }
                if !failure.leftovers.isEmpty {
                    Log.app.error("复制失败后没能删掉 \(failure.leftovers.count) 个副本")
                    return .failed(failure)   // 有删不掉的副本时不再换序号重来，如实报出
                }
                return isConflict(error) ? .conflict : .failed(failure)
            }
        }
        guard removeOriginals else { return .done }
        // B 段
        for (k, step) in steps.enumerated() {
            do {
                try removeMovedOriginal(step, created: created, disk: disk)
            } catch {
                var failure = StepError(step: k, error: error)
                var locations: [StrandedUnit.Location] = []
                var stranded = false
                // 已经删了原件的：从副本复制回原处，再删副本
                for back in steps[..<k] {
                    do {
                        try place(back.dest, at: back.source, mode: .copy, disk: disk)
                        locations.append(.init(file: back.source, place: .inPlace))
                        if !removeOwnCopy(back.dest, created: created, disk: disk) {
                            failure.leftovers.append(back.dest)
                            Log.app.error("跨盘移动回退后没能删掉副本 \(back.dest.lastPathComponent, privacy: .public)")
                        }
                    } catch {
                        stranded = true
                        locations.append(.init(file: back.source, place: .inFolder(back.dest)))
                    }
                }
                // 原件还在的：删掉目标里的副本。原件已经不在原处（例如被别的程序直接删了）：
                // 目标里核对过的副本就是唯一的一份，保留它，按「没能全部恢复」报出它在目标文件夹里
                for rest in steps[k...] {
                    guard FileManager.default.fileExists(atPath: rest.source.path) else {
                        stranded = true
                        locations.append(.init(file: rest.source, place: .inFolder(rest.dest)))
                        Log.app.error("跨盘移动删原件失败时原件已经不在，保留副本 \(rest.dest.lastPathComponent, privacy: .public)")
                        continue
                    }
                    locations.append(.init(file: rest.source, place: .inPlace))
                    if !removeOwnCopy(rest.dest, created: created, disk: disk) {
                        failure.leftovers.append(rest.dest)
                        Log.app.error("跨盘移动失败后没能删掉副本 \(rest.dest.lastPathComponent, privacy: .public)")
                    }
                }
                var rolled = failure
                rolled.putBack = steps[..<k].map(\.source)
                return stranded ? .stranded(failure, locations) : .failed(rolled)
            }
        }
        return .done
    }

    /// 删掉一览这一次自己刚复制出来的副本（全方案唯一删除副本的地方，防线 D5）。不在本次「已创建」集合里的一律不删
    @discardableResult
    private static func removeOwnCopy(_ url: URL, created: Set<URL>, disk: Disk) -> Bool {
        precondition(created.contains(url), "只能删一览这一次自己创建的副本")
        // 原件锁定时副本也是锁定的（place 里锁回去的），先解锁才删得掉
        if FileLock.isLocked(url) { try? FileLock.setLocked(false, ownFile: url) }
        do {
            try disk.remove(url)
            return true
        } catch {
            return false
        }
    }

    /// 跨盘移动的最后一步：删原件。只在它的副本已经由这一次复制并核对过之后
    private static func removeMovedOriginal(_ step: Step, created: Set<URL>, disk: Disk) throws {
        precondition(created.contains(step.dest), "副本没有核对过，不能删原件")
        try disk.remove(step.source)
    }

    /// 把一个文件放到 dest（dest 必须还不存在，绝不覆盖）。
    /// 同盘移动：原子改名。复制、跨盘移动：先复制成目标文件夹里的临时文件，核对大小一致后改成正式名字，
    /// 移动时最后才删原件；中途失败时原件不动，目标里的半成品删掉（spec R9-09）
    static func place(_ source: URL, at dest: URL, mode: Mode, disk: Disk = .live) throws {
        let fm = FileManager.default
        let folder = dest.deletingLastPathComponent()
        if mode == .move, disk.sameVolume(source, folder) {
            try disk.rename(source, dest)
            return
        }
        let temp = folder.appendingPathComponent(".yilan-\(UUID().uuidString).tmp")
        // 原件已锁定（受保护）时复制出来的临时副本也是锁定的：锁定的文件改不了名、也删不掉（实验 L3）。
        // 一览自己的临时副本先解锁 → 改名到位 → 再锁上，副本保持锁定，也不留下删不掉的临时文件。原件一直不动
        var relock = false
        do {
            try disk.copy(source, temp)
            if FileLock.isLocked(temp) {
                try FileLock.setLocked(false, ownFile: temp)
                relock = true
            }
            guard try size(of: source) == size(of: temp) else { throw SizeMismatch() }
            try renameExclusive(temp, to: dest)
        } catch {
            if FileLock.isLocked(temp) { try? FileLock.setLocked(false, ownFile: temp) }
            try? fm.removeItem(at: temp)
            throw error
        }
        if relock {
            do { try FileLock.setLocked(true, ownFile: dest) } catch {
                // 锁不回去：副本留着（内容完整），记一笔；原件不受影响
                Log.app.error("复制后没能把副本锁回去：\(dest.lastPathComponent, privacy: .public)")
            }
        }
        guard mode == .move else { return }
        do {
            try disk.remove(source)
        } catch {
            // 原件已经不在原处（例如被别的程序直接删了）：dest 里核对过的副本是唯一的一份，不删，报出它在哪
            guard fm.fileExists(atPath: source.path) else {
                Log.app.error("移动删原件失败时原件已经不在，保留副本 \(dest.lastPathComponent, privacy: .public)")
                throw OriginalGone(kept: dest, underlying: error)
            }
            // 原件删不掉（例如刚被锁上）：目标里刚放的副本也删掉，两边恢复原样；副本是一览自己刚放的，锁着就先解锁
            if FileLock.isLocked(dest) { try? FileLock.setLocked(false, ownFile: dest) }
            try? fm.removeItem(at: dest)
            throw error
        }
    }

    /// 改名，目标已存在时失败（不覆盖）。不支持「不覆盖改名」的磁盘（部分 FAT、网络盘）退回先检查再改名
    static func renameExclusive(_ source: URL, to dest: URL) throws {
        if renamex_np(source.path, dest.path, UInt32(RENAME_EXCL)) == 0 { return }
        let code = errno
        if code == ENOTSUP || code == EINVAL {
            guard !FileManager.default.fileExists(atPath: dest.path) else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(EEXIST)) }
            try FileManager.default.moveItem(at: source, to: dest)
            return
        }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: source.path])
    }

    static func size(of url: URL) throws -> Int64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.int64Value ?? -1
    }

    static func sameVolume(_ a: URL, _ folder: URL) -> Bool {
        let key: Set<URLResourceKey> = [.volumeIdentifierKey]
        guard let va = try? a.resourceValues(forKeys: key).volumeIdentifier as? NSObject,
              let vb = try? folder.resourceValues(forKeys: key).volumeIdentifier as? NSObject else { return false }
        return va.isEqual(vb)
    }

    // MARK: - 已经有这张了（v0.8 FV-72 至 FV-74，技术方案第三部分 2.4）

    /// 修改时间相差不超过 2 秒算一样，正好差 2 秒也算（负责人 2026-12-14 按实验 X16 定：FAT32 只存偶数秒，向下截断后最多差
    /// 1.999999999 秒；向上取整的驱动会正好差 2 秒）。单位纳秒
    static let sameTimeTolerance: Int64 = 2_000_000_000

    /// 当场读一个文件的大小和修改时间（lstat）
    static func liveStamp(_ url: URL) -> FileStamp? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        let seconds = Int64(st.st_mtimespec.tv_sec)
        let (nanos, overflow) = seconds.multipliedReportingOverflow(by: 1_000_000_000)
        guard !overflow else { return nil }
        return FileStamp(size: Int64(st.st_size), modified: nanos &+ Int64(st.st_mtimespec.tv_nsec),
                         isRegular: (st.st_mode & S_IFMT) == S_IFREG)
    }

    /// 目标里的 dest 和 source 是不是同一个文件（FV-72）：两边都是普通文件、字节数相同、修改时间相差不超过 2 秒。
    /// 两边都当场读（不用扫描时缓存的大小和时间，扫描之后可能被改过）
    static func isSameFile(_ source: URL, as dest: URL, stamp: (URL) -> FileStamp?) -> Bool {
        guard let a = stamp(source), let b = stamp(dest), a.isRegular, b.isRegular, a.size == b.size else { return false }
        let (diff, overflow) = a.modified.subtractingReportingOverflow(b.modified)
        return !overflow && diff.magnitude <= UInt64(sameTimeTolerance)
    }

    /// 这一项那边是不是已经有了（FV-73、FV-74）：这一项的每个照片 / 视频文件在目标里都有同名的同一个文件才算；
    /// .xmp 小文件、相机附带文件不看。同名按目标所在盘自己的规则找（lstat 由系统按盘的大小写规则查，FV-72）
    static func isAlreadyThere(_ unit: OpUnit, in folder: URL, stamp: (URL) -> FileStamp?) -> Bool {
        !unit.files.isEmpty && unit.files.allSatisfy { file in
            isSameFile(file.item.url, as: folder.appendingPathComponent(file.item.url.lastPathComponent), stamp: stamp)
        }
    }

    // MARK: - 名字

    /// 第 n 个候选名字：1 是原名，之后是「IMG_2035 2.HEIC」「IMG_2035 3.HEIC」……（和访达一样）
    static func numbered(_ name: String, _ n: Int) -> String {
        guard n > 1 else { return name }
        let ext = (name as NSString).pathExtension
        let base = (name as NSString).deletingPathExtension
        return ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
    }

    /// 小文件的新名字：照片加了序号时小文件跟着改（「IMG_2035 2.xmp」或「IMG_2035 2.HEIC.xmp」）
    static func sidecarName(_ sidecar: URL, photo: URL, newName: String, numbered: Bool) -> String {
        let old = sidecar.lastPathComponent
        guard numbered else { return old }
        let ext = sidecar.pathExtension
        // 「照片全名.xmp」的写法
        if old.lowercased() == (photo.lastPathComponent + ".xmp").lowercased() { return newName + "." + ext }
        return (newName as NSString).deletingPathExtension + "." + ext
    }

    // MARK: - 撤销移动

    struct RestoreResult: Sendable {
        /// 移回了的项（files 只留真的移回了的文件）
        var restored: [PlacedUnit] = []
        var failed: [BatchTrash.Failure] = []
        /// 有文件（含小文件）移不回去的项，每项一条（C9）
        var problems: [UndoProblem] = []
    }

    /// ⌘Z：把移走的文件全部移回原位（spec R9-08）。逐项、逐文件：原位置已有同名文件、文件已经不在目标里的跳过，其余照常
    static func moveBack(_ units: [PlacedUnit], disk: Disk = .live) -> RestoreResult {
        let fm = FileManager.default
        var result = RestoreResult()
        for unit in units {
            var back = unit
            back.files = []
            var rows: [UndoProblem.Row] = []
            var sidecarFailed = false
            func fail(_ entry: Placed, _ reason: String) {
                result.failed.append(.init(item: entry.item, reason: reason))
                rows.append(.init(name: entry.item.name, reason: reason, now: entry.destination))
            }
            for entry in unit.files {
                guard fm.fileExists(atPath: entry.destination.path) else {
                    fail(entry, String(localized: "文件已经不在原处"))
                    continue
                }
                guard !fm.fileExists(atPath: entry.item.url.path) else {
                    fail(entry, String(localized: "原位置已经有同名文件"))
                    continue
                }
                do {
                    try place(entry.destination, at: entry.item.url, mode: .move, disk: disk)
                } catch is OriginalGone {
                    // 目标里的那份在删除前被别的程序删了：复制回原位置的那份保留着，文件已经在原处，算移回了
                } catch {
                    fail(entry, BatchTrash.reason(for: error, url: entry.destination))
                    continue
                }
                // 小文件移不回去不影响照片本身，但不再悄悄跳过：照样报出来（C9，PR-259）
                if let side = entry.sidecar, fm.fileExists(atPath: side.destination.path) {
                    var reason: String?
                    if fm.fileExists(atPath: side.source.path) {
                        reason = String(localized: "原位置已经有同名文件")
                    } else {
                        do {
                            try place(side.destination, at: side.source, mode: .move, disk: disk)
                        } catch is OriginalGone {
                        } catch {
                            reason = BatchTrash.reason(for: error, url: side.destination)
                        }
                    }
                    if let reason {
                        rows.append(.init(name: side.source.lastPathComponent, reason: reason, now: side.destination))
                        sidecarFailed = true
                    }
                }
                back.files.append(entry)
            }
            // 附带文件跟着视频回来（PR-259）：视频回来了才移；移不回去的报出来、留在目标文件夹（算 0.6 没有的情况）
            for extra in unit.extras {
                let name = extra.original.lastPathComponent
                var reason: String?
                if back.files.isEmpty {
                    reason = rows.first?.reason ?? String(localized: "没有权限")
                } else if !fm.fileExists(atPath: extra.current.path) {
                    reason = String(localized: "文件已经不在原处")
                } else if fm.fileExists(atPath: extra.original.path) {
                    reason = String(localized: "原位置已经有同名文件")
                } else {
                    do {
                        try place(extra.current, at: extra.original, mode: .move, disk: disk)
                    } catch is OriginalGone {
                    } catch {
                        reason = BatchTrash.reason(for: error, url: extra.current)
                    }
                }
                if let reason {
                    rows.append(.init(name: name, reason: reason, now: extra.current))
                    sidecarFailed = true
                }
            }
            if !back.files.isEmpty { result.restored.append(back) }
            if !rows.isEmpty {
                result.problems.append(UndoProblem(shown: unit.shown, beyond06: unit.files.count > 1 || sidecarFailed, rows: rows))
            }
        }
        return result
    }
}
