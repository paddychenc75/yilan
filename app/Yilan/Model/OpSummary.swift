import Foundation

/// 删除、移动、复制的提示条、确认框、提示框的文字（v0.7 C8，技术方案第四部分 3.10）：纯函数，从 OpPlan 和执行结果算出来，
/// 不在各个 finish… 函数里手拼，这样「项数 / 文件数 / 附带文件数 / 跳过数 / 拆开数」的每种组合都能单测。
/// 一项只有一个文件时（开关全关，或者不是合成的项）各句和 0.6 一字不差（PR-131、PR-139、PR-39）
enum OpSummary {
    enum Op: Sendable, Equatable { case trash, move, copy }

    // MARK: - 括号（PR-139、PR-140）

    /// 「（N 个文件）」「（含 M 个附带文件）」「（N 个文件，另含 M 个附带文件）」；文件数不比项数多、又没有附带文件时是空的，和 0.6 一样。
    /// 英文是「 (5 files)」，前面带空格
    static func parenthetical(units: Int, files: Int, companions: Int = 0) -> String {
        let fileText = files > units ? String(localized: "\(files) 个文件", comment: "提示条、确认框括号里的文件数（只算照片和视频）") : nil
        let companionText = companions > 0 ? String(localized: "\(companions) 个附带文件", comment: "提示条、确认框括号里的相机附带文件数") : nil
        let inner: String
        switch (fileText, companionText) {
        case (nil, nil): return ""
        case (let f?, nil): inner = f
        case (nil, let c?): inner = String(localized: "含 \(c)", comment: "括号里只有附带文件时：含 N 个附带文件；%@ 是「N 个附带文件」")
        case (let f?, let c?): inner = String(localized: "\(f)，另含 \(c)", comment: "括号里既有文件数又有附带文件数；两个 %@ 分别是「N 个文件」「M 个附带文件」")
        }
        return String(localized: "（\(inner)）", comment: "提示条、确认框里的括号；英文是前面带空格的半角括号")
    }

    static func parenthetical(_ plan: OpPlan) -> String {
        parenthetical(units: plan.units.count, files: plan.mediaFileCount, companions: plan.companionCount)
    }

    // MARK: - 成功的提示条（PR-126、PR-137、PR-138、PR-26）

    /// 单项删除：「已移到废纸篓（2 个文件）」「已移到废纸篓（含 1 个附带文件）」。
    /// companions：真的进了废纸篓的附带文件数（没跟上的不算，PR-253）；nil 时按计划
    static func trashedOne(_ plan: OpPlan, companions: Int? = nil) -> String {
        String(localized: "已移到废纸篓")
            + parenthetical(units: plan.units.count, files: plan.mediaFileCount, companions: companions ?? plan.companionCount)
    }

    /// 批量删除：「已将 3 项移到废纸篓（5 个文件）」+ 受保护的半句
    static func trashed(units: Int, files: Int, companions: Int = 0, kept: [MediaItem]) -> String {
        var text = String(localized: "已将 \(units) 项移到废纸篓", comment: "批量删除后的提示条；%lld 是数量")
            + parenthetical(units: units, files: files, companions: companions)
        // 留下了受保护的：后面加一句（TX-N15、TX-N16）
        if !kept.isEmpty {
            text += kept.contains { $0.kind == .video }
                ? String(localized: "，\(kept.count) 项受保护的没有删除", comment: "批量删除提示条后半句（TX-N16）；%lld 是数量")
                : String(localized: "，\(kept.count) 张受保护的照片没有删除", comment: "批量删除提示条后半句（TX-N15）；%lld 是数量")
            text = endSentence(text)
        }
        return text
    }

    /// 移动完成：「已移动 1 项到“待修”（2 个文件）」+ 常用文件夹的重名半句（TF-82）+ 受保护的半句 + 拆开的半句。
    /// newFolder：目标是这一次送到常用文件夹时自动建的（v0.8 FV-67），换成带「（新建）」的那一整句，不在拼好的句子里插字
    static func moved(units: Int, files: Int, companions: Int = 0, folder: String, renamed: Int = 0, origin: TransferOrigin = .panel,
                      skipped: [MediaItem] = [], split: Int = 0, newFolder: Bool = false) -> String {
        var text = origin == .newFolder
            // v0.8 用所选项新建文件夹（NF-38、NF-T26）
            ? String(localized: "已移动 \(units) 项到新文件夹“\(folder)”", comment: "用所选项新建文件夹完成（NF-T26）；%lld 是数量，%@ 是新文件夹的名字")
            : newFolder
            ? String(localized: "已移动 \(units) 项到“\(folder)”（新建）", comment: "送到常用文件夹、目标是这次新建的（FV-67、FV-T21）；%lld 是数量，%@ 是文件夹名")
            : String(localized: "已移动 \(units) 项到“\(folder)”", comment: "移动到文件夹完成；%lld 是数量，%@ 是文件夹名")
        let paren = parenthetical(units: units, files: files, companions: companions)
        // 送到常用文件夹有重名：「已移动 N 项到“精选”，其中 R 项重名，已加序号（M 个文件）」，括号接在这一整句最后（TF-82）
        let withRenamed = origin == .favorite && renamed > 0
        if withRenamed { text += closing(renamedClause(renamed), paren) } else { text += paren }
        // 拖到边栏有重名：括号后面接「，其中 R 项重名，已加序号」（DR-24、DR-T03）
        let dragRenamed = origin == .drag && renamed > 0
        if dragRenamed { text += renamedClause(renamed) }
        // 跳过了受保护的：后面加一句（TX-L11、TX-L12）
        if !skipped.isEmpty {
            text += skipped.contains { $0.kind == .video }
                ? String(localized: "，\(skipped.count) 项受保护的没有移动", comment: "移动提示条后半句（TX-L12）；%lld 是数量")
                : String(localized: "，\(skipped.count) 张受保护的没有移动", comment: "移动提示条后半句（TX-L11）；%lld 是数量")
        }
        text += splitClause(split)
        // 接了半句（重名、受保护、拆开）就是多句：中文整句末尾加一次「。」（CW-33）
        return withRenamed || dragRenamed || !skipped.isEmpty || split > 0 ? endSentence(text) : text
    }

    // MARK: - 拖到边栏（v0.8 DR-19 至 DR-39，技术方案第二部分做法 A14）

    /// 拖放拷贝成功（DR-T02）：「已拷贝 3 项到“交付”（4 个文件）」；重名接 DR-T03，拆开的接拆开的半句
    static func dragCopied(units: Int, files: Int, folder: String, renamed: Int, split: Int = 0) -> String {
        let text = String(localized: "已拷贝 \(units) 项到“\(folder)”", comment: "提示条：把照片拖到边栏的文件夹里拷贝过去（DR-T02）；%lld 是项数，%@ 是文件夹名")
            + parenthetical(units: units, files: files) + (renamed > 0 ? renamedClause(renamed) : "") + splitClause(split)
        return renamed > 0 || split > 0 ? endSentence(text) : text
    }

    /// 拖放拷贝中途停止（DR-39、DR-T08）
    static func dragCopyStopped(placed: Int, untouched: Int) -> String {
        String(localized: "已停止：\(placed) 项已拷贝，\(untouched) 项没有拷贝", comment: "提示条：拖到边栏拷贝中途点了停止（DR-T08）；已拷贝的项数、没有拷贝的项数")
    }

    /// 拖放拷贝有失败的提示框标题（DR-T06）
    static func dragCopyFailedTitle(_ count: Int) -> String {
        String(localized: "有 \(count) 项无法拷贝", comment: "提示框标题：拖到边栏拷贝有失败的（DR-T06）；%lld 是项数")
    }

    /// 拖放有失败的提示框正文（DR-T07）：其余过去了的项数；一项都没过去时没有这一句
    static func dragOthersDone(_ mode: BatchTransfer.Mode, count: Int) -> String? {
        guard count > 0 else { return nil }
        return mode == .copy
            ? String(localized: "其余 \(count) 项已经拷过去。", comment: "提示框正文：拖到边栏拷贝，其余已经拷过去的项数（DR-T07）")
            : String(localized: "其余 \(count) 项已经移过去。", comment: "提示框正文：拖到边栏移动，其余已经移过去的项数（DR-T07）")
    }

    /// 复制完成：「已复制 1 项到“待修”（2 个文件）」；有重名加了序号时多说一句（spec R9-07）。
    /// v0.8 送到常用文件夹：newFolder 换成带「（新建）」的那一整句（FV-71）；alreadyThere 是那边已经有了、没复制的项数，
    /// 接「，另有 K 项那里已经有了」，括号在它后面（FV-76）
    static func copied(units: Int, files: Int, folder: String, renamed: Int, split: Int = 0,
                       newFolder: Bool = false, alreadyThere: Int = 0) -> String {
        let paren = parenthetical(units: units, files: files)
        if paren.isEmpty, split == 0, !newFolder, alreadyThere == 0 {
            // 和 0.6 一字不差（重名时整句是 0.6 的一个键，句末「。」在键里，CW-31）
            return renamed > 0
                ? String(localized: "已复制 \(units) 项到“\(folder)”，其中 \(renamed) 项重名，已加序号。", comment: "复制到文件夹完成；数量、文件夹名、重名数")
                : String(localized: "已复制 \(units) 项到“\(folder)”", comment: "复制到文件夹完成；%lld 是数量，%@ 是文件夹名")
        }
        let head = newFolder
            ? String(localized: "已复制 \(units) 项到“\(folder)”（新建）", comment: "送到常用文件夹、目标是这次新建的（FV-71、FV-T21）；%lld 是数量，%@ 是文件夹名")
            : String(localized: "已复制 \(units) 项到“\(folder)”", comment: "复制到文件夹完成；%lld 是数量，%@ 是文件夹名")
        let text = head + closing(alreadyThereClause(alreadyThere), paren) + (renamed > 0 ? renamedClause(renamed) : "") + splitClause(split)
        // 接了半句就是多句：中文整句末尾加一次「。」（CW-33）
        return renamed > 0 || split > 0 || alreadyThere > 0 ? endSentence(text) : text
    }

    // MARK: - 送到常用文件夹（v0.8 FV-67、FV-71、FV-75、FV-76、FV-100、FV-103，技术方案第三部分 2.7）

    /// 「，另有 K 项那里已经有了」（FV-76、FV-T25）；0 是空的
    static func alreadyThereClause(_ count: Int) -> String {
        guard count > 0 else { return "" }
        return String(localized: "，另有 \(count) 项那里已经有了", comment: "复制到常用文件夹的提示条后半句：那边已经有了、没复制的项数（FV-76、FV-T25）")
    }

    /// 这一次要复制的全都已经有了（FV-75）：一项「“精修”里已经有这张了」（FV-T23），多项「“精修”里已经有这 N 项了」（FV-T24）
    static func favoriteAlready(name: String, count: Int) -> String {
        count == 1
            ? String(localized: "“\(name)”里已经有这张了", comment: "提示条：同一张又复制到常用文件夹了一次（FV-T23）；%@ 是文件夹名")
            : String(localized: "“\(name)”里已经有这 \(count) 项了", comment: "提示条：要复制到常用文件夹的多项都已经有了（FV-T24）；文件夹名、项数")
    }

    /// 「· 那里现在有 N 项」（FV-100、FV-T22）：提示条最后接的半句，画成次要文字色
    static func countNote(_ count: Int) -> String {
        String(localized: "· 那里现在有 \(count) 项", comment: "送到常用文件夹之后提示条最后的半句（FV-100、FV-T22）；%lld 是目标文件夹现在的项数")
    }

    /// 接上「那里现在有 N 项」（FV-103）：前面的句子以句号结尾时先去掉句号。count 是 nil（没数出来、0.5 秒内没数完）时原样、没有这半句（FV-102）
    static func withCount(_ text: String, count: Int?) -> (text: String, note: String?) {
        guard let count else { return (text, nil) }
        let head = text.hasSuffix(sentenceEnd) ? String(text.dropLast(sentenceEnd.count)) : text
        return (head, countNote(count))
    }

    /// 几段拼成、英文是多句的提示条，在拼接的最后一步收尾（文案统一 CW-33）：
    /// 中文在整句末尾加一次「。」；英文的片段自带句号，这里什么都不加。已经以句号结尾的不重复加
    static func endSentence(_ text: String) -> String {
        let mark = sentenceEnd
        return text.hasSuffix(mark) ? text : text + mark
    }

    /// 半句和括号接起来：中文括号在半句后面；英文的半句自带句号，括号放在它前面，不落在句号后头（0.9.1 B5）
    private static func closing(_ clause: String, _ paren: String) -> String {
        clause.hasSuffix(sentenceEnd) ? paren + clause : clause + paren
    }

    /// 句末的句号：中文「。」，英文「.」
    static var sentenceEnd: String {
        String(localized: "op.sentence.end", defaultValue: "。", comment: "拼成多句的提示条在整句末尾加的句号（CW-33）：中文「。」，英文「.」（英文片段本来就以句号结尾，不会重复加）")
    }

    /// 「，其中 R 项重名，已加序号」（复制带括号时、送到常用文件夹时，TF-82）
    static func renamedClause(_ renamed: Int) -> String {
        String(localized: "，其中 \(renamed) 项重名，已加序号", comment: "移动、复制提示条后半句：有重名加了序号的项数")
    }

    /// 批量、没有确认框时验不过拆开的半句：「，2 项不是同一张照片，已拆成两项」（PR-26）
    static func splitClause(_ count: Int) -> String {
        guard count > 0 else { return "" }
        return String(localized: "，\(count) 项不是同一张照片，已拆成两项", comment: "批量移动、复制结束提示条后半句（PR-26）；%lld 是验不过拆开的项数")
    }

    /// 单项操作当场验不过：「这两个文件不是同一张照片，已拆成两项。只删除了 IMG_2040.HEIC」（PR-21）
    static func splitOne(_ op: Op, name: String) -> String {
        switch op {
        case .trash: String(localized: "这两个文件不是同一张照片，已拆成两项。只删除了 \(name)。", comment: "删除时当场验不过的警告条（PR-21）；%@ 是文件名")
        case .move: String(localized: "这两个文件不是同一张照片，已拆成两项。只移动了 \(name)。", comment: "移动时当场验不过的警告条（PR-21）；%@ 是文件名")
        case .copy: String(localized: "这两个文件不是同一张照片，已拆成两项。只复制了 \(name)。", comment: "复制时当场验不过的警告条（PR-21）；%@ 是文件名")
        }
    }

    /// 打星时当场验不过：「这两个文件不是同一张照片，已拆成两项。星级只记在 IMG_2040.HEIC 上」（PR-309）
    static func splitRated(name: String) -> String {
        String(localized: "这两个文件不是同一张照片，已拆成两项。星级只记在 \(name) 上。", comment: "打星时当场验不过的警告条（PR-309）；%@ 是文件名")
    }

    /// 打标签时当场验不过：「这两个文件不是同一张照片，已拆成两项。标签只打在 IMG_2040.HEIC 上」（PR-21）
    static func splitTagged(name: String) -> String {
        String(localized: "这两个文件不是同一张照片，已拆成两项。标签只打在 \(name) 上。", comment: "打标签时当场验不过的警告条（PR-21）；%@ 是文件名")
    }

    // MARK: - 一项（两个文件）没动成的警告条（PR-113、PR-117、PR-118、PR-293、PR-289）

    /// 「DSC_0812.ARW 没有权限」这样带文件名的原因；磁盘满、没有废纸篓不说文件名
    static func problemAbout(_ problem: FileProblem, name: String, reason: String) -> String {
        switch problem {
        case .noPermission: String(localized: "\(name) 没有权限", comment: "警告条里的原因：%@ 是文件名（英文 no permission for …）")
        case .missing: String(localized: "\(name) 已经不在这个文件夹", comment: "警告条里的原因：%@ 是文件名")
        case .locked: String(localized: "\(name) 已锁定", comment: "警告条里的原因：%@ 是文件名")
        case .diskFull: String(localized: "op.problem.diskFull", defaultValue: "磁盘已满", comment: "警告条、提示框句子里的原因")
        case .noTrash: String(localized: "op.problem.noTrash", defaultValue: "这个位置没有废纸篓", comment: "警告条、提示框句子里的原因（句中，英文小写开头）")
        case .other: String(localized: "\(name)：\(reason)", comment: "警告条里的原因：文件名、系统给的原因")
        }
    }

    /// 提示框括号里的短原因：「没有权限」「磁盘已满」……
    static func shortProblem(_ problem: FileProblem, reason: String) -> String {
        switch problem {
        case .noPermission: String(localized: "op.problem.short.noPermission", defaultValue: "没有权限", comment: "提示框句子括号里的原因")
        case .missing: String(localized: "op.problem.short.missing", defaultValue: "文件已经不在原处", comment: "提示框句子括号里的原因")
        case .locked: String(localized: "op.problem.short.locked", defaultValue: "文件已锁定", comment: "提示框句子括号里的原因")
        case .diskFull: String(localized: "op.problem.diskFull", defaultValue: "磁盘已满", comment: "警告条、提示框句子里的原因")
        case .noTrash: String(localized: "op.problem.noTrash", defaultValue: "这个位置没有废纸篓", comment: "警告条、提示框句子里的原因（句中，英文小写开头）")
        case .other: reason
        }
    }

    /// 一项有两个以上文件、没动成（都在原处）时的警告条。一项只有一个文件时返回 nil：调用方照 0.6 的提示走
    static func failure(_ op: Op, _ failure: UnitFailure, unit: OpUnit?) -> String? {
        guard let unit, unit.files.count > 1 else { return nil }
        let name = failure.file.name
        let about = problemAbout(failure.problem, name: name, reason: failure.reason)
        if failure.problem == .locked, op != .copy {
            // 有文件锁定：按受保护的项的写法（PR-114、PR-210、PR-211）
            return op == .trash
                ? String(localized: "这一项受保护（\(name) 已锁定），两个文件都没有删除。先在访达的“显示简介”里取消“已锁定”。",
                         comment: "删除受保护的一项的警告条（PR-210）；%@ 是锁定的文件名")
                : String(localized: "这一项受保护（\(name) 已锁定），先在访达的“显示简介”里取消“已锁定”才能移动。",
                         comment: "移动受保护的一项的警告条（PR-211）；%@ 是锁定的文件名")
        }
        switch (op, failure.kind) {
        case (.copy, .preflight):
            return String(localized: "没有复制：\(name) 读不出来", comment: "复制前检查不过的警告条（PR-115）；%@ 是文件名")
        case (.copy, .missing):
            return String(localized: "没有复制：\(about)", comment: "复制前检查时文件已经不在；%@ 是带文件名的原因")
        case (.copy, _):
            return String(localized: "无法复制：\(about)。两个文件都没有复制。", comment: "复制到一半第二个失败的警告条（PR-118）；%@ 是原因")
        case (.trash, .missing):
            return String(localized: "没有删除：\(about)", comment: "删除前检查时文件已经不在（PR-293）；%@ 是带文件名的原因")
        case (.move, .missing):
            return String(localized: "没有移动：\(about)", comment: "移动前检查时文件已经不在（PR-293）；%@ 是带文件名的原因")
        case (.trash, .rolledBack) where putBackNames(failure).isEmpty, (.move, .rolledBack) where putBackNames(failure).isEmpty:
            // 兜底：没有放回的照片、视频（只放回了小文件，或者其实什么都没动）时不写残缺的「已放回原处」（审查第 5 条）
            return op == .trash
                ? String(localized: "没有删除：\(about)。两个文件都留在原处。", comment: "删除前检查不过的警告条（PR-113）；%@ 是带文件名的原因")
                : String(localized: "没有移动：\(about)。两个文件都留在原处。", comment: "移动前检查不过的警告条（PR-113）；%@ 是带文件名的原因")
        case (.trash, .rolledBack):
            return String(localized: "无法移到废纸篓：\(about)。\(putBackNames(failure)) 已放回原处。",
                          comment: "删到一半第二个失败、第一个已放回的警告条（PR-117）；原因、放回的文件名")
        case (.move, .rolledBack):
            return String(localized: "无法移动：\(about)。\(putBackNames(failure)) 已放回原处。",
                          comment: "移动到一半第二个失败、第一个已放回的警告条（PR-117）；原因、放回的文件名")
        case (.trash, _):
            return String(localized: "没有删除：\(about)。两个文件都留在原处。", comment: "删除前检查不过的警告条（PR-113）；%@ 是带文件名的原因")
        case (.move, _):
            return String(localized: "没有移动：\(about)。两个文件都留在原处。", comment: "移动前检查不过的警告条（PR-113）；%@ 是带文件名的原因")
        }
    }

    /// 已放回的文件名（不算 .xmp 小文件）
    private static func putBackNames(_ failure: UnitFailure) -> String {
        let media = failure.putBack.filter { $0.pathExtension.lowercased() != "xmp" }.map(\.lastPathComponent)
        return media.joined(separator: String(localized: "、"))
    }

    // MARK: - 放不回去（PR-119 至 PR-123）

    /// 一项放不回去的提示框（StrandedAlert）的内容
    struct Stranded: Equatable, Sendable {
        struct Row: Equatable, Sendable {
            let name: String
            let place: String
        }
        var title: String
        var message: String
        /// 加粗的那一句：「两个文件都还在，没有丢失。」
        var emphasis: String
        var rows: [Row]
        /// 次要按钮：打开废纸篓，或在访达中选中已经移过去的那个文件（按了不关框，PR-120、PR-121）
        var actionTitle: String
        var action: BatchReport.Action
    }

    /// 文件现在在哪：「在废纸篓里」「在原处：~/Pictures/文件夹」「在“待修”里」
    static func placeText(_ place: StrandedUnit.Place, original: URL) -> String {
        switch place {
        case .inTrash: String(localized: "在废纸篓里", comment: "放不回去的提示框：文件现在的位置")
        case .inPlace: String(localized: "在原处：\(abbreviated(original.deletingLastPathComponent()))", comment: "放不回去的提示框：文件现在的位置；%@ 是文件夹路径")
        case .inFolder(let url): String(localized: "在“\(FolderDisplayName.name(of: url.deletingLastPathComponent()))”里", comment: "放不回去的提示框：文件现在的位置；%@ 是目标文件夹名")
        }
    }

    /// 路径里的家目录写成 ~
    static func abbreviated(_ folder: URL) -> String {
        (folder.path as NSString).abbreviatingWithTildeInPath
    }

    /// 一项里一个文件的称呼（句子里用）：RAW + JPEG 写「RAW」「JPEG / HEIF」，实况照片和别的写文件名
    static func label(_ url: URL, in unit: StrandedUnit, kind: GroupKind?) -> String {
        if kind == .rawPlusJPEG {
            if url == unit.shown.url {
                return PairSummary.isHEIF(unit.shown)
                    ? String(localized: "op.label.heif", defaultValue: "HEIF", comment: "放不回去的提示框句子里对 HEIF 的称呼（英文带 the）")
                    : String(localized: "op.label.jpeg", defaultValue: "JPEG", comment: "放不回去的提示框句子里对 JPEG 的称呼（英文带 the）")
            }
            return String(localized: "op.label.raw", defaultValue: "RAW", comment: "放不回去的提示框句子里对 RAW 的称呼（英文带 the）")
        }
        return url.lastPathComponent
    }

    static func stranded(_ op: Op, _ unit: StrandedUnit, kind: GroupKind?, folder: URL? = nil) -> Stranded {
        let base = unit.shown.url.deletingPathExtension().lastPathComponent
        let title = String(localized: "“\(base)”的两个文件现在不在一起", comment: "放不回去的提示框标题（PR-119）；%@ 是不带扩展名的文件名")
        let failed = label(unit.failedFile, in: unit, kind: kind)
        let away = unit.locations.first { $0.place != .inPlace && $0.file != unit.failedFile && $0.file.pathExtension.lowercased() != "xmp" }
            ?? unit.firstAway
        let other = away.map { label($0.file, in: unit, kind: kind) } ?? ""
        let why = shortProblem(unit.problem, reason: unit.reason)
        var message: String
        if op == .trash {
            message = String(localized: "\(failed) 没能移到废纸篓（\(why)），已经进了废纸篓的 \(other) 也没能放回原处。",
                             comment: "放不回去的提示框正文（删除，PR-119）：没移成的文件、原因、没能放回的文件")
        } else {
            let target = folder.map { FolderDisplayName.name(of: $0) } ?? ""
            message = String(localized: "\(failed) 没能移动到“\(target)”（\(why)），已经移过去的 \(other) 也没能放回原处。",
                             comment: "放不回去的提示框正文（移动，PR-121）：没移成的文件、目标文件夹名、原因、没能放回的文件")
        }
        message = capitalizedFirst(message)
        // 逐个文件写明现在在哪：照片和视频文件都列；.xmp 小文件只在它自己没回到原处时列
        let rows = unit.locations.filter { $0.place != .inPlace || $0.file.pathExtension.lowercased() != "xmp" }
            .map { Stranded.Row(name: $0.file.lastPathComponent, place: placeText($0.place, original: $0.file)) }
            + unit.leftovers.map { Stranded.Row(name: $0.lastPathComponent, place: leftoverText($0)) }
        let emphasis = String(localized: "两个文件都还在，没有丢失。", comment: "放不回去的提示框正文里加粗的一句（PR-119）")
        if op == .trash {
            return Stranded(title: title, message: message, emphasis: emphasis, rows: rows,
                            actionTitle: String(localized: "打开废纸篓"), action: .openTrash)
        }
        let moved = unit.locations.compactMap { location -> URL? in
            if case .inFolder(let url) = location.place { return url }
            return nil
        }
        return Stranded(title: title, message: message, emphasis: emphasis, rows: rows,
                        actionTitle: String(localized: "在访达中显示"), action: .reveal(moved))
    }

    /// 回退时没能删掉的副本那一行的位置：「多出的副本，在“待修”里」
    static func leftoverText(_ copy: URL) -> String {
        String(localized: "多出的副本，在“\(copy.deletingLastPathComponent().lastPathComponent)”里",
               comment: "提示框里一行：回退时没能删掉的、一览刚复制出来的副本；%@ 是目标文件夹名")
    }

    /// 英文句子开头大写（标签是「the RAW」这种写法）；中文不变
    static func capitalizedFirst(_ text: String) -> String {
        guard let first = text.first, first.isLowercase else { return text }
        return first.uppercased() + text.dropFirst()
    }

    /// 批量里不止一项放不回去：一个多项提示框（PR-123）。每项一行：没能放回的那个文件和它现在的位置
    static func strandedList(_ op: Op, _ units: [StrandedUnit]) -> ItemListReport {
        let rows = units.map { unit -> ItemListReport.Row in
            let away = unit.firstAway
            return ItemListReport.Row(name: (away?.file ?? unit.failedFile).lastPathComponent,
                                      detail: away.map { placeText($0.place, original: $0.file) } ?? unit.reason)
        }
        let action: BatchReport.Action
        if op == .trash {
            action = .openTrash
        } else {
            // 「在访达中显示」选中列出的第一个文件（它现在的位置）
            let first = units.first?.firstAway.map { location -> URL in
                if case .inFolder(let url) = location.place { return url }
                return location.file
            }
            action = .reveal(first.map { [$0] } ?? [])
        }
        return ItemListReport.make(
            title: String(localized: "有 \(units.count) 项无法放回原位", comment: "撤销批量删除部分失败的提示框标题；%lld 是数量"),
            message: String(localized: "这几项各有一个文件没能放回原处，两个文件现在不在一起。", comment: "批量里多项放不回去的提示框正文（PR-123）"),
            emphasis: String(localized: "文件都还在，没有丢失。", comment: "多项放不回去的提示框正文里加粗的一句（PR-123）"),
            rows: rows,
            actionTitle: op == .trash ? String(localized: "打开废纸篓") : String(localized: "在访达中显示"), action: action)
    }

    /// 回退时没能删掉的副本：一个多项提示框，逐个写明在哪（dev-notes「回退时删不掉的副本要报出来」）
    static func leftoverList(_ copies: [URL]) -> ItemListReport {
        ItemListReport.make(
            title: String(localized: "有 \(copies.count) 个副本没能删掉", comment: "复制、跨盘移动失败回退时没能删掉一览刚复制出来的副本的提示框标题；%lld 是个数"),
            message: String(localized: "这些是一览刚复制出来的副本，原文件都在原处，没有丢失。可以在访达里把这些副本删掉。",
                            comment: "没能删掉的副本提示框正文"),
            emphasis: nil,
            rows: copies.map { ItemListReport.Row(name: $0.lastPathComponent, detail: leftoverText($0)) },
            actionTitle: String(localized: "在访达中显示"), action: .reveal(copies))
    }

    // MARK: - 确认框（PR-127、PR-129 至 PR-134）

    /// 单项删除确认框多出的一行（PR-127）；一项只有一个文件时 nil（和 0.6 相同）
    static func singleConfirmNote(_ unit: OpUnit?) -> String? {
        guard let unit, unit.files.count > 1, let kind = unit.kind else { return nil }
        let others = unit.files.dropFirst().map(\.item.name).joined(separator: String(localized: "、"))
        let total = unit.files.count
        switch kind {
        case .rawPlusJPEG:
            let label = PairSummary.isHEIF(unit.shown) ? "RAW + HEIF" : "RAW + JPEG"
            return String(localized: "这一项是 \(label)，\(others) 会一起移走（共 \(total) 个文件）。",
                          comment: "单张删除确认框多出的一行（PR-127）：RAW + JPEG、另一个文件名、文件总数")
        case .livePhoto:
            return String(localized: "这一项是实况照片，\(others) 会一起移走（共 \(total) 个文件）。",
                          comment: "单张删除确认框多出的一行（PR-127）：另一个文件名、文件总数")
        }
    }

    /// 批量删除确认框标题（PR-129、PR-132）：「将 3 项（5 个文件）移到废纸篓？」和两种「全部」的写法
    static func batchTitle(scope: BatchDeleteRequest.Scope, units: Int, files: Int, companions: Int = 0) -> String {
        let paren = parenthetical(units: units, files: files, companions: companions)
        return switch scope {
        case .some: String(localized: "将 \(units) 项\(paren)移到废纸篓？", comment: "批量删除确认框标题；%lld 是项数，%@ 是括号（可能为空）")
        case .wholeFolder: String(localized: "将这个文件夹里的全部 \(units) 项\(paren)移到废纸篓？", comment: "批量删除确认框标题；%lld 是项数，%@ 是括号（可能为空）")
        case .wholeFilter: String(localized: "将筛选出的全部 \(units) 项\(paren)移到废纸篓？", comment: "批量删除确认框标题；%lld 是项数，%@ 是括号（可能为空）")
        }
    }

    /// 批量确认框说明块里「两个文件的」一行（PR-130）
    static func pairsNote(rawPlusJPEG: Int, live: Int) -> String? {
        let total = rawPlusJPEG + live
        guard total > 0 else { return nil }
        let raw = String(localized: "\(rawPlusJPEG) 项 RAW + JPEG", comment: "批量确认框说明里的一段：几项 RAW + JPEG")
        let lives = String(localized: "\(live) 项实况照片", comment: "批量确认框说明里的一段：几项实况照片")
        let kinds: String = switch (rawPlusJPEG > 0, live > 0) {
        case (true, true): raw + String(localized: "、") + lives
        case (true, false): "RAW + JPEG"
        default: String(localized: "实况照片")
        }
        if total == 1 {
            return String(localized: "其中 1 项有两个文件（\(kinds)），两个文件一起移走。", comment: "批量删除确认框说明（PR-130）：只有 1 项有两个文件，括号里是种类")
        }
        return String(localized: "其中 \(total) 项各有两个文件（\(kinds)），两个文件一起移走。",
                      comment: "批量删除确认框说明（PR-130）：有两个文件的项数，括号里是种类")
    }

    /// 批量确认框说明块里「验不过拆开的」一行（PR-26）
    static func splitNote(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return String(localized: "\(count) 项的两个文件不是同一张照片，已拆成两项，只处理显示的那个文件。",
                      comment: "批量确认框说明（PR-26）：验不过拆开的项数")
    }

    // MARK: - 相机附带文件（C18，PR-253、PR-256、PR-257）

    /// 确认框里附带文件的一行：「另有 3 个相机附带文件（.LRF）会跟着视频一起移走。」。
    /// extensions：这一次带的附带文件的扩展名（去重、按字母排，大写，前面加点）；batch：批量确认框（英文按视频的单复数不同）
    static func companionNote(count: Int, extensions: [String], batch: Bool) -> String? {
        guard count > 0 else { return nil }
        let list = Set(extensions.map { "." + $0.uppercased() }).sorted().joined(separator: String(localized: "、"))
        if batch {
            return String(localized: "另有 \(count) 个相机附带文件（\(list)）会跟着视频一起移走。",
                          comment: "批量删除确认框说明（PR-257）：附带文件个数、括号里是出现的扩展名")
        }
        return String(localized: "op.companionNote.single \(count) \(list)",
                      comment: "单张删除确认框多出的一行（PR-256）：附带文件个数、括号里是扩展名。中文同批量那一行")
    }

    /// 一次的附带文件的扩展名
    static func companionExtensions(_ units: [OpUnit]) -> [String] {
        units.flatMap(\.companions).map(\.pathExtension)
    }

    /// 附带文件没跟上时，在提示条后面接一句（PR-253）：「已移到废纸篓。附带文件 DJI_0042.LRF 已锁定，留在原处」。
    /// 没有问题时原样返回
    static func withCompanionIssues(_ text: String, _ issues: [CompanionIssue]) -> String {
        guard let first = issues.first else { return text }
        let clause: String
        if issues.count > 1 {
            clause = String(localized: "有 \(issues.count) 个附带文件没能移走，留在原处", comment: "提示条后半句（PR-253）：不止一个附带文件没跟上；%lld 是个数")
        } else {
            let name = first.file.lastPathComponent
            clause = switch first.problem {
            case .locked: String(localized: "附带文件 \(name) 已锁定，留在原处", comment: "提示条后半句（PR-253）；%@ 是附带文件名")
            case .noPermission: String(localized: "附带文件 \(name) 没有权限，留在原处", comment: "提示条后半句（PR-253）；%@ 是附带文件名")
            default: String(localized: "附带文件 \(name) 没能移走（\(first.reason)），留在原处", comment: "提示条后半句（PR-253）：其他原因；文件名、系统给的原因")
            }
        }
        // 前一句已经收了尾（CW-33）的先去掉句号，拼好后整句再收一次尾，不出现「。。」
        let head = text.hasSuffix(sentenceEnd) ? String(text.dropLast(sentenceEnd.count)) : text
        return endSentence(String(localized: "\(head)。\(clause)", comment: "提示条：前一句是做完了什么，后一句是附带文件没跟上（PR-253）"))
    }

    /// 批量操作另有提示框要出时，附带文件没跟上的另列一个提示框（逐个写名字和原因），不在提示条里挤
    static func companionIssueList(_ issues: [CompanionIssue]) -> ItemListReport {
        ItemListReport.make(
            title: String(localized: "有 \(issues.count) 个附带文件留在原处", comment: "提示框标题：批量操作有别的问题要报时，附带文件没跟上的另列一个提示框；%lld 是个数"),
            message: String(localized: "视频已经处理好了。下面这些相机附带文件没能跟着走，还在原来的文件夹里。", comment: "附带文件没跟上的提示框正文"),
            rows: issues.map { ItemListReport.Row(name: $0.file.lastPathComponent, detail: $0.reason) },
            actionTitle: String(localized: "在访达中显示"), action: .reveal(issues.map(\.file)))
    }

    // MARK: - 只删一半（C16，PR-182 至 PR-189、PR-194 至 PR-202）

    /// 单项「只删除 …」成功的提示条：「已把 RAW 移到废纸篓，留下 DSC_0812.JPG」（PR-182 至 PR-184）。
    /// removed：删掉的那个文件；kept：留下的那个；kind：删之前这一项合成的种类
    static func trashedOnly(removed: MediaItem, kept: MediaItem, kind: GroupKind) -> String {
        if kind == .livePhoto {
            return String(localized: "已把视频部分移到废纸篓，留下照片 \(kept.name)。", comment: "「只删除视频部分」成功的提示条（PR-184）；%@ 是留下的照片文件名")
        }
        if removed.format == .raw {
            return String(localized: "已把 RAW 移到废纸篓，留下 \(kept.name)。", comment: "「只删除 RAW」成功的提示条（PR-182）；%@ 是留下的文件名")
        }
        return PairSummary.isHEIF(removed)
            ? String(localized: "已把 HEIF 移到废纸篓，留下 \(kept.name)。", comment: "「只删除 HEIF」成功的提示条（PR-183）；%@ 是留下的 RAW 文件名")
            : String(localized: "已把 JPEG 移到废纸篓，留下 \(kept.name)。", comment: "「只删除 JPEG」成功的提示条（PR-183）；%@ 是留下的 RAW 文件名")
    }

    /// 「只删除 …」时当场验不过：什么都不删（PR-189）
    static var splitNothingDeleted: String {
        String(localized: "这两个文件不是同一张照片，已拆成两项。没有删除任何文件。", comment: "「只删除 …」时当场验不过的警告条（PR-189）")
    }

    /// 「只删除 …」确认后发现已经不是原来那一对（另一半被删、被移走，或分组换了种类）：什么都不删（C16 审查修正，新拟）
    static var pairChangedNothingDeleted: String {
        String(localized: "这一项已经不是原来的两个文件，没有删除任何文件。",
               comment: "「只删除 …」时另一个文件不在了或这一项换了种类的警告条（C16 审查修正，规格表没有，开发自拟）")
    }

    /// 批量只删除 RAW 确认框标题：「将 5 个 RAW 文件移到废纸篓？」（PR-194）
    static func rawOnlyTitle(_ count: Int) -> String {
        String(localized: "将 \(count) 个 RAW 文件移到废纸篓？", comment: "批量只删除 RAW 的确认框标题（PR-194）；%lld 是真正会删的 RAW 文件数")
    }

    /// 批量只删除 RAW 确认框正文（PR-195）：第一句留下几个，换行，第二句同批量删除
    static func rawOnlyMessage(kept: Int, heif: Bool) -> String {
        let first = heif
            ? String(localized: "对应的 \(kept) 个 JPEG / HEIF 留下。", comment: "批量只删除 RAW 确认框正文第一句（PR-195），留下的里面有 HEIF；%lld 是留下的个数")
            : String(localized: "对应的 \(kept) 个 JPEG 留下。", comment: "批量只删除 RAW 确认框正文第一句（PR-195）；%lld 是留下的个数")
        return first + "\n" + String(localized: "可以在废纸篓里恢复，删除后按 ⌘Z 可以一次全部撤销。",
                                     comment: "批量只删除 RAW 确认框正文第二句（PR-195）")
    }

    /// 批量只删除 RAW 确认框的说明块（PR-196）：跳过受保护的 → 跳过验不过的 → 不是 RAW + JPEG 的。图标、文字
    static func rawOnlyNotes(protected: Int, split: Int, others: Int) -> [(symbol: String, text: String)] {
        var notes: [(String, String)] = []
        if protected == 1 {
            notes.append(("lock", String(localized: "跳过 1 项：它受保护（有文件已锁定）。", comment: "批量只删除 RAW 确认框说明（PR-196）：跳过 1 项受保护的")))
        } else if protected > 1 {
            notes.append(("lock", String(localized: "跳过 \(protected) 项：它们受保护（有文件已锁定）。", comment: "批量只删除 RAW 确认框说明（PR-196）：跳过几项受保护的；%lld 是项数")))
        }
        if split > 0 {
            notes.append(("rectangle.split.2x1", String(localized: "跳过 \(split) 项：两个文件不是同一张照片。", comment: "批量只删除 RAW 确认框说明（PR-196）：跳过验不过的项数")))
        }
        if others > 0 {
            notes.append(("photo", String(localized: "选中的另外 \(others) 项不是 RAW + JPEG，不会动。", comment: "批量只删除 RAW 确认框说明（PR-196）：选中的其他项数")))
        }
        return notes
    }

    /// 批量只删除 RAW 的结束提示条（PR-202）：「已将 6 个 RAW 移到废纸篓，留下 6 个 JPEG」，有跳过接「，跳过 1 项」。
    /// 一句里几个数量各自单复数：拆成几段拼（技术方案第四部分第 9 节）
    static func rawOnlyDone(raws: Int, kept: Int, heif: Bool, skipped: Int) -> String {
        var text = String(localized: "已将 \(raws) 个 RAW 移到废纸篓", comment: "批量只删除 RAW 的结束提示条第一段（PR-202）；%lld 是删掉的 RAW 个数")
        text += heif
            ? String(localized: "，留下 \(kept) 个 JPEG / HEIF", comment: "批量只删除 RAW 的结束提示条第二段（PR-202），留下的里面有 HEIF；%lld 是留下的个数")
            : String(localized: "，留下 \(kept) 个 JPEG", comment: "批量只删除 RAW 的结束提示条第二段（PR-202）；%lld 是留下的个数")
        if skipped > 0 {
            text += String(localized: "，跳过 \(skipped) 项", comment: "批量只删除 RAW 的结束提示条第三段（PR-202）：跳过的项数（受保护的和验不过的合在一起）")
        }
        return text + String(localized: "op.rawOnly.end", defaultValue: "。", comment: "批量只删除 RAW 结束提示条的句末：中文「。」（CW-33），英文是句号")
    }

    /// 要删的全都受保护（PR-199）
    static var rawOnlyAllProtected: String {
        String(localized: "没有删除：选中的 RAW + JPEG 项都受保护。先在访达的“显示简介”里取消“已锁定”。", comment: "批量只删除 RAW 时要删的全都受保护的警告条（PR-199）")
    }

    /// 一个可删的都没有、又不是全都受保护（PR-200）
    static var rawOnlyNone: String {
        String(localized: "没有删除：选中的项里没有可以只删 RAW 的", comment: "批量只删除 RAW 时一个可删的都没有的警告条（PR-200）")
    }
}

/// 送走的入口（技术方案第四部分 3.8）：panel = 「移动到文件夹…」「复制到文件夹…」；favorite = 常用文件夹（D 的 TF1）；
/// v0.8 加 drag = 拖到边栏（DR）、newFolder = 用所选项新建文件夹（NF，撤销菜单写 NF-T28）
enum TransferOrigin: Sendable, Equatable { case panel, favorite, drag, newFolder }
