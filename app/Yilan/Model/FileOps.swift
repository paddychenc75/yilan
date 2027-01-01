import Foundation

// 会动用户文件的操作只有一个入口（v0.7 C3，技术方案第一部分第 7 节、第四部分 3.6、3.9、5.1）。
//
// 删除、移动、复制（以后还有打星、打标签、只删一半）都先调 planUnits，把列表里的「项」展开成「这一项要动的
// 全部文件」（OpUnit）；磁盘那一层 BatchTrash.run / BatchTransfer.run 只收 [OpUnit]，所以编译器保证每一次
// 动文件都经过了这里。OpUnit 的构造函数是 fileprivate：这个文件以外的产品代码造不出来（防线 D1、D2）。
//
// 三个合成开关全关时 grouping 恒为空表，每个 OpUnit 就是「一个文件 + 它的 .xmp 小文件」，和 0.6 一样。
// 还没验明的一对由 planUnits 当场验（C7）；expand 本身遇到没验明的一对只动传进来的那个文件本身（防线 D1）。

/// 要做的操作
enum OpAction: Sendable, Equatable { case trash, move, copy, rate, tag }

/// 一项里动哪几个文件：整项、只动另一个（只删 RAW）、只动显示的那个
enum OpScope: Sendable, Equatable { case whole, otherOnly, shownOnly }

/// 一项里的一个文件，和要跟着它走的 .xmp 小文件
struct OpFile: Sendable, Equatable {
    let item: MediaItem
    /// 最多一个（U6：0.6 的规则本来就是一个文件最多认一个小文件；写成数组是给以后留的）
    var sidecars: [URL]

    /// 跟着走的小文件（最多一个）
    var sidecar: URL? { sidecars.first }
}

/// 一项要动的全部文件（不变式 U1–U8 见技术方案第四部分 3.1）
struct OpUnit: Sendable, Equatable {
    /// 列表里显示的那个文件
    let shown: MediaItem
    /// 合成的种类；不是合成的项为 nil
    let kind: GroupKind?
    /// 执行顺序：显示的在前（PR-116）。非空
    let files: [OpFile]
    /// 相机附带文件（.LRF / .LRV / .THM，C18）：只有删除、移动单独的一段视频时才有（planUnits 第 5 步）
    let companions: [URL]
    /// 只删一半时这一项留下的那个文件，按计划时的样子（C16 审查修正）：确认框开着期间它被删、被移走、
    /// 被换了内容，计划就算过时（planIsStale），动手前也要连它一起看锁定（excludingLockedPairs）。整项时为空
    let kept: [MediaItem]

    /// 只有 planUnits（经 FileOps.expand）造得出来
    fileprivate init(shown: MediaItem, kind: GroupKind?, files: [OpFile], companions: [URL] = [], kept: [MediaItem] = []) {
        precondition(!files.isEmpty, "OpUnit 至少要有一个文件")
        assert(files.allSatisfy { $0.sidecars.count <= 1 }, "一个文件最多一个小文件（U6）")
        self.shown = shown
        self.kind = kind
        self.files = files
        self.companions = companions
        self.kept = kept
    }

    /// 照片和视频文件的个数（不算小文件、附带文件）
    var mediaFileCount: Int { files.count }
}

#if DEBUG
extension OpUnit {
    /// 只给测试用：造任意形状的单位（比如界面上还合不了的「两个文件一项」）。
    /// 源码扫描测试禁止 app/Yilan 里出现它的调用（U8）
    static func forTesting(_ files: [OpFile], shown: MediaItem? = nil, kind: GroupKind? = nil, companions: [URL] = []) -> OpUnit {
        OpUnit(shown: shown ?? files[0].item, kind: kind, files: files, companions: companions)
    }
}
#endif

/// 一次操作的计划：planUnits 的结果
struct OpPlan: Sendable, Equatable {
    var units: [OpUnit] = []
    /// 当场验不过、已拆开的项（显示文件）
    var splitNow: [MediaItem] = []
    /// 因为有文件锁定被排除的项
    var protected: [MediaItem] = []
    /// scope 不适用的项（批量只删 RAW 时不是 RAW + JPEG 的，PR-196）
    var notApplicable: [MediaItem] = []
    /// 核对中途按了 Esc：调用方什么都不做
    var cancelled = false
    /// 这份计划按哪种范围展开的（C16）：确认框开着期间文件被换了、要重新计划时照原样的范围重算，
    /// 不会把「只删 RAW」的计划重算成整项删除
    var scope: OpScope = .whole
    /// 只删一半要求的合成种类（C16 审查修正）：点下时核对过的那一种。同步、重新计划后分组换了种类
    /// （比如 JPG + CR3 变成 JPG + MOV），这一项归 notApplicable，不会把「只删 RAW」删成实况的视频。nil = 不核对
    var requiredKind: GroupKind?
    /// 确认后重新计划时不再是原来那一对的项（另一半不在了、种类变了；C16 审查修正）。它们也在 notApplicable 里；
    /// 批量只删 RAW 的结束提示条把它们算进跳过数
    var droppedOnRefresh: [MediaItem] = []

    /// 全部 units 的照片和视频文件数（PR-140）
    var mediaFileCount: Int { units.reduce(0) { $0 + $1.files.count } }
    var companionCount: Int { units.reduce(0) { $0 + $1.companions.count } }
}

// MARK: - 结果和撤销记录里的单位（技术方案第四部分 3.7–3.9）

/// 一个文件从哪里到了哪里（附带文件用）
struct MovedFile: Equatable, Sendable {
    let original: URL
    let current: URL
}

/// 进了废纸篓的一项：撤销时逐个文件放回。存的是当时实际动过的文件，不存「项」（PR-46）
struct TrashedUnit: Equatable, Sendable {
    let shown: MediaItem
    var files: [TrashEntry]
    var extras: [MovedFile] = []
    /// 选片时它没勾：撤销后也不勾（PR-311）
    var unpicked = false
}

/// 移动或复制到文件夹的一项
struct PlacedUnit: Equatable, Sendable {
    let shown: MediaItem
    var files: [BatchTransfer.Placed]
    var extras: [MovedFile] = []
    /// 目标里有重名，这一项的全部文件都加了同一个序号（spec R9-05、PR-125）
    var renamed: Bool

    /// 0.6 的写法（一项就是一个文件时，它就是那个文件）：显示文件
    var item: MediaItem { shown }
}

/// 文件为什么动不了：拼提示条、提示框的句子用（原因的原文另存在 reason 里，0.6 的提示框照用原文）
enum FileProblem: Equatable, Sendable {
    case noPermission
    case missing
    case locked
    case diskFull
    case noTrash
    /// 其他：句子里照写系统给的原因
    case other
}

/// 撤销时一项里有文件放不回去（C9，PR-142、PR-308、PR-259）
struct UndoProblem: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        /// 放不回去的文件名（照片、视频，或者它的小文件）
        let name: String
        /// 原因（写法同 0.6「无法撤销：原因」里的原因）
        let reason: String
        /// 它现在在哪（废纸篓里，或者目标文件夹里）
        let now: URL
    }
    let shown: MediaItem
    /// 0.6 没有的情况：这一项有两个以上文件，或者放不回去的是小文件（0.6 悄悄跳过）。全是 false 时照 0.6 提示
    var beyond06: Bool
    var rows: [Row]
}

/// 一项没有动成（全部文件都在原处：没动过，或者动了一半已经放回）
struct UnitFailure: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// 开始前检查没过（锁定、所在位置不可写、读不了），一个文件都没动
        case preflight
        /// 文件已经不在原处，一个文件都没动（PR-293）
        case missing
        /// 第一个文件就没动成，一个文件都没动
        case failed
        /// 动到一半失败，已经动的都放回了原处（PR-117）
        case rolledBack
    }

    let shown: MediaItem
    /// 出问题的那个文件
    let file: MediaItem
    let reason: String
    /// 已经放回原处的文件
    var putBack: [URL] = []
    var kind: Kind
    var problem: FileProblem = .other
    /// 回退时没能删掉的、一览自己刚复制出来的副本（在目标文件夹里；原文件都在原处）。要报出来，不能只写日志
    var leftovers: [URL] = []

    /// 0.6 的写法：出问题的文件（批量时转成 BatchTrash.Failure 进 BatchReport 的一行）
    var item: MediaItem { file }
    var asFailure: BatchTrash.Failure { BatchTrash.Failure(item: file, reason: reason) }
}

/// 一项动到一半失败、又没能全部放回：逐个文件记下现在在哪（PR-119、PR-123）
struct StrandedUnit: Equatable, Sendable {
    enum Place: Equatable, Sendable {
        case inPlace
        case inTrash(URL)
        case inFolder(URL)
    }

    struct Location: Equatable, Sendable {
        let file: URL
        let place: Place
    }

    let shown: MediaItem
    let failedFile: URL
    let reason: String
    var locations: [Location]
    var problem: FileProblem = .other
    /// 回退时没能删掉的、一览自己刚复制出来的副本（在目标文件夹里）
    var leftovers: [URL] = []

    /// 没能回到原处的第一个文件和它现在在哪（多项提示框每项一行，PR-123）
    var firstAway: Location? { locations.first { $0.place != .inPlace } }
}

/// 附带文件没跟上（PR-253，C18）：视频已经动成了，这个附带文件还在原处
struct CompanionIssue: Equatable, Sendable {
    let file: URL
    let reason: String
    /// 拼提示条用：已锁定、没有权限，其他照写 reason
    var problem: FileProblem = .other
}

/// 一起改的另一个文件原来的星级（PR-151，C10 接上）
struct FileRating: Equatable, Sendable {
    let item: MediaItem
    let old: Int
}

// MARK: - 展开（纯函数，不读磁盘）

enum FileOps {
    /// 把列表里的项展开成 OpUnit。不读磁盘、不读时钟（这些检查在磁盘那一层的「开始前检查」里做）。
    /// items 按调用方给的顺序（列表顺序）；同一个文件只出现一次（U7）
    static func expand(_ items: [MediaItem], action: OpAction, scope: OpScope = .whole, requiredKind: GroupKind? = nil,
                       grouping: FileGrouping, sidecars: SidecarIndex, protected: Set<URL>) -> OpPlan {
        var plan = OpPlan(scope: scope, requiredKind: requiredKind)
        var seen = Set<URL>()
        // (显示文件, 种类, 文件, 留下的文件)；小文件最后统一算（两个 RAW 共用小文件的规则要看整批）
        var drafts: [(shown: MediaItem, kind: GroupKind?, files: [MediaItem], kept: [MediaItem])] = []
        for item in items {
            let found = grouping.group(forFile: item.url)
            // 只有验明了的一对才按「项」展开；没验明的（藏起来的那个也查得到）一律只看传进来的这个文件本身
            let group = found?.state == .verified ? found : nil
            let shown = group?.shown ?? item
            guard seen.insert(shown.url).inserted else { continue }
            var files: [MediaItem]
            if let group {
                // 只删一半：分组的种类和点下时核对的不一样（同步后换成了别的一对）：不适用，什么都不删（C16 审查修正）
                if scope != .whole, let requiredKind, group.kind != requiredKind {
                    plan.notApplicable.append(item)
                    continue
                }
                switch scope {
                case .whole:
                    // 实况照片打星只写照片（U4、PR-147）
                    files = action == .rate && group.kind == .livePhoto ? [group.shown] : [group.shown, group.other]
                case .otherOnly: files = [group.other]
                case .shownOnly: files = [group.shown]
                }
            } else {
                // 不成对，或者还没验明（planUnits 会先当场验；直接调 expand 时仍按没验明）：只动传进来的这个文件本身，
                // 绝不带上、也不换成另一个（U3、D1）；
                // 只删一半不适用
                guard scope == .whole else {
                    plan.notApplicable.append(item)
                    continue
                }
                files = [item]
            }
            files = files.filter { seen.insert($0.url).inserted || $0.url == shown.url }
            guard !files.isEmpty else { continue }
            // 受保护的：任何一个文件锁定，这一项不动（复制、打星照常，PR-115、PR-214）
            let guarded = action == .trash || action == .move || action == .tag || scope != .whole
            // 只删一半：留下的那个文件锁定也算这一项受保护（PR-197、PR-216），所以看这一项的两个文件
            let checked = scope != .whole ? (group.map { [$0.shown, $0.other] } ?? files) : files
            if guarded, checked.contains(where: { protected.contains($0.url) }) {
                plan.protected.append(shown)
                continue
            }
            // 只删一半：记下留下的那个文件（计划时的样子），确认后核对它还在、没变（C16 审查修正）
            let kept = scope != .whole ? (group.map { [$0.shown, $0.other] } ?? []).filter { k in !files.contains { $0.url == k.url } } : []
            drafts.append((shown, group?.kind, files, kept))
        }
        let sidecarList = sidecarsToMove(drafts.flatMap(\.files), sidecars: sidecars)
        var next = 0
        var usedSidecars = Set<URL>()
        var usedCompanions = Set<URL>()
        for draft in drafts {
            let files = draft.files.map { file -> OpFile in
                defer { next += 1 }
                // 同一个小文件只跟一个文件走（U7）
                let side = sidecarList[next].flatMap { usedSidecars.insert($0).inserted ? $0 : nil }
                return OpFile(item: file, sidecars: side.map { [$0] } ?? [])
            }
            // 第 5 步，相机附带文件（PR-244、PR-248、PR-250）：删除、移动时，列表里单独的一段视频才带；
            // 认法和开关在 grouping 里（开关关着时它不认任何附带文件）；同一个附带文件只跟一项走（U7）
            var companions: [URL] = []
            if action == .trash || action == .move, scope == .whole, draft.kind == nil, draft.files.count == 1,
               draft.files[0].url == draft.shown.url, draft.shown.kind == .video {
                companions = grouping.companions(ofVideo: draft.shown.url).filter { usedCompanions.insert($0).inserted }
            }
            // kind 只在真的两个文件一起动时才记（单独动的就是普通的一个文件）
            plan.units.append(OpUnit(shown: draft.shown, kind: files.count > 1 ? draft.kind : nil, files: files,
                                     companions: companions, kept: draft.kept))
        }
        return plan
    }

    /// 每个文件要带走哪个小文件（spec X3-06，从 0.6 的 BatchTrash.jobs 原样搬来）：照片自己的小文件跟着走；
    /// 两个 RAW 共用一个小文件时，共用它的文件全部在这一批里才带走（挂在其中最后一个上）
    static func sidecarsToMove(_ files: [MediaItem], sidecars: SidecarIndex) -> [URL?] {
        var result = files.map { sidecars.sidecarToMoveWith($0) }
        var rawsByBase: [String: [Int]] = [:]
        for (i, item) in files.enumerated() where item.kind == .image && item.format == .raw {
            rawsByBase[SidecarIndex.base(of: item.url), default: []].append(i)
        }
        for (base, indexes) in rawsByBase {
            let total = sidecars.rawPerBase[base, default: 0]
            guard total > 1, indexes.count == total, let last = indexes.last else { continue }
            result[last] = sidecars.readURL(for: files[last])
        }
        return result
    }
}

// MARK: - 浏览模型上的入口

extension BrowserModel {
    /// 唯一入口：把这些项展开成这次要动的文件。删除、移动、复制都先调它，再把 plan.units 交给磁盘那一层。
    /// 0. 有还没做完的文件夹变化：先做完那次同步，再按新的列表重新认这些项（C7）；
    /// 1–2. 其中还没验明的一对当场验（4 路并发；超过 0.5 秒顶部显示「正在核对…」，Esc 取消 → cancelled，什么都不动）；
    ///      验不过的先拆开、记进 splitNow，这一次只处理显示的那个文件（PR-21、PR-25）；
    /// 3–6. 展开成文件、带上小文件、排除受保护的（FileOps.expand）
    /// requiredKind：只删一半时点下时核对过的合成种类（C16 审查修正），对不上的归 notApplicable
    func planUnits(for items: [MediaItem], action: OpAction, scope: OpScope = .whole, requiredKind: GroupKind? = nil) async -> OpPlan {
        let cancels = pairCheckCancels, visit = ratingVisit
        var items = items, split: [MediaItem] = [], plan = OpPlan()
        repeat {
            // 刚打的星还在写：等它写完再动这些文件，免得星级写到一半文件被搬走（v0.8.1 BF4）。Esc 不等了、也不动文件
            if action != .rate {
                ratingWaitsForFiles += 1
                let written = await waitForRatingWrites { [self] in items.map(ratingFiles) }
                ratingWaitsForFiles -= 1
                // 等的时候换了文件夹：哪些文件是一对已经认不出来了，作罢
                guard written, visit == ratingVisit else { return OpPlan(cancelled: true) }
            }
            if syncPending { await syncPendingChanges() }
            // 别的操作正在当场验（比如连按两次星级，前一次还在核对）：等它完再验自己的，不当成按了 Esc（C7–C12 审查第 2 条）。
            // 等的期间按了 Esc：排着队的这一次也算取消
            while pairCheckRunning { try? await Task.sleep(for: .milliseconds(10)) }
            if pairCheckCancels != cancels { return OpPlan(cancelled: true) }
            items = currentVersions(of: items)
            let candidates = candidateGroups(items)
            if !candidates.isEmpty {
                let checked = await checkPairsNow(candidates)
                if checked.cancelled { return OpPlan(cancelled: true) }
                // 再核对过的以这一次为准，不重复算（0.9.1 B2 第三次审核）
                let rechecked = Set(candidates.flatMap { [$0.shown.url, $0.other.url] })
                split = split.filter { !rechecked.contains($0.url) } + checked.split
            }
            plan = expandUnits(items, action: action, scope: scope, requiredKind: requiredKind)
            // 同步、核对的时候又给其中哪张打了星：再等一次，按写好以后的样子重新计划（0.9.1 B2 复审）
        } while action != .rate && ratingsUnwritten(items)
        plan.splitNow = split
        // 只删一半时验不过的：什么都不删，算在 splitNow 里，不算「不适用」（PR-189、PR-197）
        if !split.isEmpty, scope != .whole {
            let splitURLs = Set(split.map(\.url))
            plan.notApplicable.removeAll { splitURLs.contains($0.url) }
        }
        return plan
    }

    private func ratingFiles(_ item: MediaItem) -> [URL] { grouping.files(of: item).map(\.url) }

    /// 这些文件的星级还没写完：正在写，或者还在队里（补读、核对，没排上写入）
    private func ratingsUnwritten(_ files: [URL]) -> Bool {
        files.contains { (inFlightRatingWrites[$0] ?? 0) > 0 || (queuedRatingFiles[$0] ?? 0) > 0 }
    }

    func ratingsUnwritten(_ items: [MediaItem]) -> Bool { items.contains { ratingsUnwritten(ratingFiles($0)) } }

    /// 还没写完星级的文件（推出硬盘前用）
    var unwrittenRatingFiles: [URL] { Array(Set(queuedRatingFiles.keys).union(inFlightRatingWrites.filter { $0.value > 0 }.keys)) }

    /// 等这些项的星级写完，只等和它们有关的。不设时限：没写完就动文件，星级会丢（0.9.1 B2）。
    /// 超过 0.5 秒显示进度条「正在保存星级」；按了 Esc 或「停止」返回 false
    /// items：每一项的文件，每次都重新看，等的时候又打了星的也一起等
    func waitForRatingWrites(_ items: () -> [[URL]]) async -> Bool {
        var left = items().filter(ratingsUnwritten)
        guard !left.isEmpty else { return true }
        let cancels = ratingWaitCancels
        var seen = Set(left)
        ratingWaits += 1
        ratingWaitCounter.done = 0
        let started = ContinuousClock.now
        var pause = Duration.milliseconds(10)
        defer {
            ratingWaits -= 1
            if ratingWaits == 0 { ratingWait = nil }
        }
        while !left.isEmpty {
            try? await Task.sleep(for: pause)
            if ratingWaitCancels != cancels { return false }
            let checking = ContinuousClock.now
            left = items().filter(ratingsUnwritten)
            seen.formUnion(left)
            // 几千张时看一遍要好几毫秒：歇的时间跟着变长，主线程最多占一成左右（0.9.1 B2 第三次审核）
            pause = min(.milliseconds(200), max(.milliseconds(10), (ContinuousClock.now - checking) * 9))
            guard !left.isEmpty, ContinuousClock.now - started > Self.pairCheckBannerDelay else { continue }
            let progress = BatchProgress(kind: .saveRatings, total: seen.count, visible: true)
            if ratingWait != progress { ratingWait = progress }
            if ratingWaitCounter.done != seen.count - left.count { ratingWaitCounter.done = seen.count - left.count }
        }
        return true
    }

    /// Esc、「停止」、退出：不等星级写完了，这次移动、删除、推出作罢，打的星照样写
    @discardableResult
    func cancelRatingWait() -> Bool {
        guard ratingWaits > 0 else { return false }
        ratingWaitCancels += 1
        return true
    }

    /// 计划里有文件在磁盘上已经不是计划时的样子（大小或修改时间变了，比如确认框开着时被别的程序用同名文件覆盖）。
    /// 已经不在的不算：那由磁盘那一层的开始前检查报「已经不在」（PR-293）。
    /// 只删一半时（C16 审查修正）还要看留下的那个：它不在了、变了，或者现在的分组已经不是计划时的那一对
    /// （拆开了、回到候选、换了种类），都算过时——不能删了 RAW 却说「留下 X.JPG」
    func planIsStale(_ plan: OpPlan) -> Bool {
        func changed(_ item: MediaItem) -> Bool {
            let now = FileStamp(url: item.url)
            return now.size != item.fileSize || now.modificationDate != item.modificationDate
        }
        return plan.units.contains { unit in
            if unit.files.contains(where: { FileStamp(url: $0.item.url).exists && changed($0.item) }) { return true }
            guard plan.scope != .whole, !unit.kept.isEmpty else { return false }
            // 留下的那个还要看文件编号：被别的文件顶替（大小、修改时间碰巧一样）也算变了
            func replaced(_ item: MediaItem) -> Bool {
                guard let id = item.fileID else { return false }
                return (try? item.url.resourceValues(forKeys: [.fileIdentifierKey]).fileIdentifier) != id
            }
            if unit.kept.contains(where: { !FileStamp(url: $0.url).exists || changed($0) || replaced($0) }) { return true }
            guard let group = grouping.group(forFile: unit.files[0].item.url), group.state == .verified,
                  plan.requiredKind == nil || group.kind == plan.requiredKind else { return true }
            return Set([group.shown.url, group.other.url]) != Set(unit.files.map(\.item.url) + unit.kept.map(\.url))
        }
    }

    /// 计划做好以后打的星已经写完：要跟着走的小文件和计划里的不一样了，照原计划会落下（0.9.1 B2 第三次审核）
    private func sidecarsChanged(_ plan: OpPlan) -> Bool {
        let files = plan.units.flatMap(\.files)
        return Set(files.flatMap(\.sidecars)) != Set(FileOps.sidecarsToMove(files.map(\.item), sidecars: sidecars).compactMap { $0 })
    }

    /// 确认框确认后、真正动手之前（C7–C12 审查第 4 条）：计划过时了就先把文件夹的变化同步进来、按现在的文件重新计划
    /// （被换掉的文件内容变了，那一对回到候选、重新当场验）；没过时原样返回。上一份里已排除的、已拆开的照样算上。
    /// 范围照上一份的（只删一半的计划重算后仍是只删一半，C16）
    func refreshedPlan(_ plan: OpPlan, action: OpAction) async -> OpPlan {
        guard planIsStale(plan) || (action != .rate && (ratingsUnwritten(plan.units.map(\.shown)) || sidecarsChanged(plan))) else { return plan }
        // planUnits 里先等星级写完、再同步：先同步的话，星级没写完时会空等，按 Esc 也停不下来（0.9.1 B2 第三次审核）
        syncPending = true
        var fresh = await planUnits(for: plan.units.map(\.shown), action: action, scope: plan.scope, requiredKind: plan.requiredKind)
        guard !fresh.cancelled else { return fresh }
        // 原来要动、现在不适用的（只删一半时另一半不在了、种类变了）：记下来，结束提示条算进跳过数
        let dropped = fresh.notApplicable.filter { n in plan.units.contains { $0.shown.url == n.url } }
        func merged(_ old: [MediaItem], _ new: [MediaItem]) -> [MediaItem] {
            old + new.filter { n in !old.contains { $0.url == n.url } }
        }
        fresh.protected = merged(plan.protected, fresh.protected)
        fresh.splitNow = merged(plan.splitNow, fresh.splitNow)
        fresh.notApplicable = merged(plan.notApplicable, fresh.notApplicable)
        fresh.droppedOnRefresh = merged(plan.droppedOnRefresh, dropped)
        return fresh
    }

    /// 选中的项里没有需要当场验的、也没有待做的文件夹同步，就同步返回计划；有就返回 nil（调用方改走 async 的 planUnits）
    func planUnitsIfReady(for items: [MediaItem], action: OpAction, scope: OpScope = .whole, requiredKind: GroupKind? = nil) -> OpPlan? {
        guard !syncPending, candidateGroups(items).isEmpty else { return nil }
        // 星级还没写完：小文件可能马上才出现，现在的计划带不走它（0.9.1 B2）
        if action != .rate, ratingsUnwritten(items) { return nil }
        return expandUnits(items, action: action, scope: scope, requiredKind: requiredKind)
    }

    /// 打星用（C10）：和 planUnitsIfReady 一样，只是不在任何分组里的项不等待处理的文件夹同步——
    /// 它们只写自己这一个文件，和 0.6 一样当场排写入，没有延迟。碰到分组（哪怕已验明）时照 planUnitsIfReady
    func planRatingIfReady(for items: [MediaItem]) -> OpPlan? {
        if syncPending, !items.contains(where: { grouping.group(forFile: $0.url) != nil }) {
            return expandUnits(items, action: .rate, scope: .whole)
        }
        return planUnitsIfReady(for: items, action: .rate)
    }

    /// 这些项里还没验明的一对（按一对去重，保持顺序）
    private func candidateGroups(_ items: [MediaItem]) -> [ItemGroup] {
        guard !grouping.isEmpty else { return [] }
        var seen = Set<PairKey>()
        return items.compactMap { item in
            guard let group = grouping.group(forFile: item.url), group.state == .candidate,
                  seen.insert(group.key).inserted else { return nil }
            return group
        }
    }

    /// 同步之后按新的列表重新认：同一个地址换成现在的条目（内容变了的 PairKey 跟着变）；已经不在的保留原样，
    /// 由磁盘那一层的开始前检查报「已经不在」（PR-293）
    private func currentVersions(of items: [MediaItem]) -> [MediaItem] {
        let byURL = Dictionary(allFiles.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        return items.map { byURL[$0.url] ?? $0 }
    }

    private func expandUnits(_ items: [MediaItem], action: OpAction, scope: OpScope, requiredKind: GroupKind? = nil) -> OpPlan {
        FileOps.expand(items, action: action, scope: scope, requiredKind: requiredKind,
                       grouping: grouping, sidecars: sidecars, protected: protectedURLs)
    }
}
