import Foundation

// 边栏的文件夹树（技术方案第二部分做法 A4）：纯值类型，所有规则在单元测试里测。
// 全程只用路径字符串，不碰盘（SB-92）；读盘由 SidebarModel 在 DiskQueues 上做，读完把结果交给这里。

/// 一棵子树的根：“个人收藏”每一项、“位置”每个卷、必要时临时出现的本机磁盘
struct SidebarRootID: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case favorite, volume, bootVolume }
    let kind: Kind
    /// 收藏：收藏的 id；卷：挂载点路径；本机磁盘："/"
    let key: String
}

/// 树里的一个节点。同一个文件夹可能出现在两棵树里（“个人文件夹 / Pictures / x”和“图片 / x”），所以身份带着根
struct NodeID: Hashable, Sendable {
    let root: SidebarRootID
    /// standardizedFileURL.path，根节点就是根自己的路径
    let path: String
}

/// 边栏的两组（SB-50）
enum SidebarGroup: Equatable, Sendable { case favorites, locations }

/// 一棵子树的根怎么画
struct SidebarRoot: Equatable, Sendable {
    let id: SidebarRootID
    var path: String
    var name: String
    /// SF Symbols 的名字
    var symbol: String
    /// 变淡（找不到的收藏、连不上的卷，SB-62、SB-110）
    var dimmed = false
    /// 有推出按钮（SB-151）
    var ejectable = false
    /// 悬停提示（不是名字时才有）：收藏里没连上的网络位置写 SB-T17（FT24）
    var hint: String?

    var group: SidebarGroup { id.kind == .favorite ? .favorites : .locations }
    var nodeID: NodeID { NodeID(root: id, path: path) }
}

/// 一个节点的子文件夹现在是什么状态
enum Children: Equatable, Sendable {
    /// 没读过：一律画三角（SB-14）
    case unread
    /// 只列路径经过的那一个子文件夹（SB-70）
    case pathOnly(String)
    /// 正在读：0.2 秒后 noteVisible（SB-107）；刷新时先留着旧的（SB-119）
    case loading(token: Int, noteVisible: Bool, previous: [String]?)
    /// 子文件夹路径，已排序；空的不画三角（SB-14）
    case loaded([String])
    /// 没有权限（SB-97）
    case denied
    /// 连不上（SB-110、SB-148）
    case unreachable
    /// 找不到（SB-62）
    case missing
}

/// 文件夹行下面的说明行
enum SidebarNote: Equatable, Sendable {
    /// “正在读取…”和转圈（SB-107）
    case loading
    /// 小锁和“打开系统设置”（SB-97）
    case denied
    /// “这个位置现在连不上”（SB-110）
    case unreachable
    /// 找不到（SB-62）
    case missing
}

/// 很深的路径自动展开时中间折起来的那几层（SB-210 至 SB-219，技术方案第四部分第 8 节）。
/// 不是节点：树里的数据一点不变，只影响拍平出来的行
struct SidebarFold: Equatable, Sendable {
    /// 第 1 层：折叠行挂在它下面
    var anchor: NodeID
    /// 折起来的几层（第 2 层到当前文件夹的上上一级），从上到下，至少 2 个
    var hidden: [NodeID]
    /// 当前文件夹的上一级：接在折叠行下面
    var resume: NodeID
}

/// 拍平后的一行（界面只照这个画）
struct SidebarRow: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case header(SidebarGroup)
        case folder(NodeID)
        case note(NodeID, SidebarNote)
        /// 折叠行“⋯ 中间 N 层”（SB-213）：身份用折起来的第一层（第 2 层那个文件夹），展开后键盘选中的行自然落在它上面（SB-220）
        case fold(NodeID, count: Int)
    }

    enum Disclosure: Equatable, Sendable {
        /// 不画三角（读过、确定没有子文件夹）
        case none
        case collapsed
        case expanded
    }

    let kind: Kind
    var depth = 0
    var name = ""
    /// 根那一行的图标；子文件夹行是 nil（画文件夹图标）
    var symbol: String?
    var disclosure: Disclosure = .none
    /// 当前文件夹：灰色高亮（SB-69）
    var isCurrent = false
    var dimmed = false
    var ejectable = false
    /// 悬停提示；nil 时悬停显示全名。折叠行是折掉的几层名字，从上到下用“ › ”连起来（SB-T37 冒号后面那一段）
    var hint: String?

    /// 键盘能走到的行：跳过组标题和说明行；折叠行也停（SB-134、SB-220）
    var isKeyboardSelectable: Bool {
        switch kind {
        case .folder, .fold: true
        case .header, .note: false
        }
    }

    var nodeID: NodeID? {
        switch kind {
        case .folder(let id), .note(let id, _), .fold(let id, _): id
        case .header: nil
        }
    }

    /// 是折叠行
    var isFold: Bool {
        if case .fold = kind { return true }
        return false
    }
}

/// 当前文件夹从哪一项展开（SB-71、SB-72、SB-190、GO-34）
enum SidebarRootPicker {
    /// 在“个人收藏”各项和“位置”各盘里选路径最长的（离当前文件夹最近的）；一样长时取排在前面的（roots 按显示顺序，收藏在前）。
    /// 都不是返回 nil（由调用方临时加本机磁盘）。本机磁盘自己不参加
    static func pick(path: String, roots: [SidebarRoot]) -> SidebarRoot? {
        let p = VolumeTable.normalized(path)
        var best: SidebarRoot?
        var bestLength = -1
        for root in roots where root.id.kind != .bootVolume {
            let rp = VolumeTable.normalized(root.path)
            guard SidebarTree.isInside(p, rp), rp.count > bestLength else { continue }
            best = root
            bestLength = rp.count
        }
        return best
    }
}

struct SidebarTree: Equatable, Sendable {
    /// 两组里的项，按显示顺序：先“个人收藏”，后“位置”
    private(set) var roots: [SidebarRoot] = []
    /// 当前文件夹不在任何一项下面时，“位置”最前面临时出现的本机磁盘（SB-72）
    private(set) var bootRoot: SidebarRoot?
    /// 本机磁盘的名字和图标（卷名取到以后由边栏设）
    var bootName = "Macintosh HD"
    var bootSymbol = "internaldrive"
    /// 个人文件夹：子文件夹行的显示名按它认系统文件夹（SB-221；测试里换成临时目录）
    var home = NSHomeDirectory()

    var children: [NodeID: Children] = [:]
    /// 用户点开的（存设置，SB-79）
    var userExpanded: Set<NodeID> = []
    /// 为当前文件夹自动展开的（临时）
    private(set) var pathExpanded: Set<NodeID> = []
    /// 当前文件夹路径上必须显示的那几层（隐藏文件夹、包、还没列进去的，SB-77）：不管这一层读没读过都画出来，离开后不再显示
    private(set) var pinnedPaths: Set<String> = []
    /// 当前文件夹的路径；欢迎页是 nil（SB-78）
    private(set) var current: String?
    /// 当前文件夹是从哪一项展开的（⇥ 进入时落在这一棵里，SB-130）
    private(set) var currentRoot: SidebarRootID?
    /// 这次自动展开时中间折起来的几层（SB-210）；只在 setCurrent 里算，用户点三角、按 → 不会产生折叠（SB-216）
    private(set) var fold: SidebarFold?
    /// 这次打开一览以来点开过的折叠层（SB-215）：不存设置，退出就没了；也不算“用户自己展开过的层”（不进 userExpanded）
    private(set) var unfoldedThisSession: Set<NodeID> = []
    /// 当前文件夹在第几层（组里那一项是第 0 层）起才折：固定，不跟边栏宽度变（SB-210 ①、SB-211）
    static let foldMinLevel = 5

    init(roots: [SidebarRoot] = []) {
        self.roots = Self.ordered(roots)
    }

    /// 全部根，按显示顺序（本机磁盘在“位置”最前面）
    var allRoots: [SidebarRoot] {
        roots.filter { $0.group == .favorites } + (bootRoot.map { [$0] } ?? []) + roots.filter { $0.group == .locations }
    }

    func root(_ id: SidebarRootID) -> SidebarRoot? { allRoots.first { $0.id == id } }

    func state(_ id: NodeID) -> Children { children[id] ?? .unread }

    func isExpanded(_ id: NodeID) -> Bool { userExpanded.contains(id) || pathExpanded.contains(id) }

    // MARK: 根

    /// 换上新的两组（收藏改了、卷插拔了）。不在了的根下面的读取结果、自动展开都丢掉；当前文件夹重新选根（SB-190）
    mutating func setRoots(_ newRoots: [SidebarRoot]) {
        roots = Self.ordered(newRoots)
        let alive = Set(allRoots.map(\.id))
        children = children.filter { alive.contains($0.key.root) }
        pathExpanded = pathExpanded.filter { alive.contains($0.root) }
        let path = current
        current = nil
        setCurrent(path)
    }

    private static func ordered(_ roots: [SidebarRoot]) -> [SidebarRoot] {
        roots.filter { $0.group == .favorites } + roots.filter { $0.group == .locations && $0.id.kind != .bootVolume }
    }

    // MARK: 当前文件夹

    /// 换了当前文件夹（SB-69 至 SB-73、SB-77、SB-78）：只展开一条路径，只按路径字符串建节点，不碰盘。
    /// 路径上已经读过的层照常显示全部（这一层已经读过，不算“读旁边的”）；没读过的只列路径经过的那一个。当前文件夹自己保持收起
    mutating func setCurrent(_ newPath: String?) {
        let path = newPath.map(VolumeTable.normalized)
        // 选根：收藏和卷里路径最长的；都不是就临时用本机磁盘
        var chain: [NodeID] = []
        var rootID: SidebarRootID?
        if let path {
            let picked = SidebarRootPicker.pick(path: path, roots: roots)
            if picked == nil {
                bootRoot = SidebarRoot(id: SidebarRootID(kind: .bootVolume, key: "/"), path: "/", name: bootName, symbol: bootSymbol)
            } else {
                bootRoot = nil
            }
            if let root = picked ?? bootRoot {
                rootID = root.id
                chain = Self.chain(from: root, to: path)
            }
        } else {
            bootRoot = nil   // 回到欢迎页：本机磁盘不再需要
        }
        let onChain = Set(chain.dropLast())
        // 离开时收拾：不在新路径上的自动展开去掉，只列路径的层退回没读过；用户自己展开的不动
        for id in pathExpanded where !onChain.contains(id) {
            pathExpanded.remove(id)
            if case .pathOnly = state(id) { children[id] = nil }
        }
        let alive = Set(allRoots.map(\.id))
        children = children.filter { alive.contains($0.key.root) }
        pathExpanded = pathExpanded.filter { alive.contains($0.root) }
        pinnedPaths = []
        current = path
        currentRoot = rootID
        // 从根到当前文件夹逐层（不含当前文件夹自己：它保持收起，SB-73）
        for (i, id) in chain.dropLast().enumerated() {
            let next = chain[i + 1].path
            pathExpanded.insert(id)
            pinnedPaths.insert(next)
            switch state(id) {
            case .loaded, .loading: break
            case .unread, .pathOnly, .denied, .unreachable, .missing: children[id] = .pathOnly(next)
            }
        }
        fold = foldFor(chain)
    }

    /// 自动展开到当前文件夹时中间折哪几层（SB-210、SB-212）。chain[0] 是组里那一项（第 0 层），chain[n] 是当前文件夹。
    /// 三条都满足才折：① n ≥ 5；② 第 1 层到当前文件夹的上上一级都只列着路径（这一步刚设成 .pathOnly 的；读过、列全过的不折）；
    /// ③ 要折的几层这次没点开过（SB-215），也不是用户自己展开过的（SB-216）
    private func foldFor(_ chain: [NodeID]) -> SidebarFold? {
        let n = chain.count - 1
        guard n >= Self.foldMinLevel else { return nil }
        for id in chain[1...(n - 2)] {
            guard case .pathOnly = state(id) else { return nil }
        }
        let hidden = Array(chain[2...(n - 2)])
        guard hidden.allSatisfy({ !unfoldedThisSession.contains($0) && !userExpanded.contains($0) }) else { return nil }
        return SidebarFold(anchor: chain[1], hidden: hidden, resume: chain[n - 1])
    }

    /// 现在画得出来的折叠：两次 setCurrent 之间状态可能变了（收起、读开、删掉、点开），拍平前再查一次，不对就不折
    var visibleFold: SidebarFold? {
        guard let fold, fold.hidden.count >= 2, case .pathOnly = state(fold.anchor) else { return nil }
        for id in fold.hidden {
            guard case .pathOnly = state(id), !unfoldedThisSession.contains(id), !userExpanded.contains(id) else { return nil }
        }
        // 路径上必须显示的几层（SB-77）：中间某层被删了（unpin）就不再硬画，折叠也不画
        guard (fold.hidden + [fold.resume]).allSatisfy({ pinnedPaths.contains($0.path) }) else { return nil }
        return fold
    }

    /// 这一行身份是不是现在画着的折叠行
    func isFold(_ id: NodeID) -> Bool { visibleFold?.hidden.first == id }

    /// 点开折叠行（SB-214、SB-215）：中间几层原地展开，这次运行内这几层不再折。那几层本来就只列着路径，拍平时照常一层层写出来
    mutating func unfold() {
        guard let fold else { return }
        unfoldedThisSession.formUnion(fold.hidden)
        self.fold = nil
    }

    /// 从根到 path 经过的每一层（含根和 path 自己）
    static func chain(from root: SidebarRoot, to path: String) -> [NodeID] {
        let rp = VolumeTable.normalized(root.path)
        var ids = [NodeID(root: root.id, path: rp)]
        guard path != rp else { return ids }
        let rest = rp == "/" ? String(path.dropFirst()) : String(path.dropFirst(rp.count + 1))
        var walk = rp
        for part in rest.split(separator: "/", omittingEmptySubsequences: true) {
            walk = walk == "/" ? "/" + part : walk + "/" + part
            ids.append(NodeID(root: root.id, path: walk))
        }
        return ids
    }

    /// p 是 base 本身或在它下面（按路径分段比）
    static func isInside(_ p: String, _ base: String) -> Bool {
        base == "/" ? p.hasPrefix("/") : (p == base || p.hasPrefix(base + "/"))
    }

    // MARK: 磁盘上变了（FT22）

    /// 当前文件夹（或它路径上的某一层）在访达里被改名（SB-127）：换成新路径，照样只展开这一条、高亮
    mutating func currentPathRenamed(from old: String, to new: String) {
        guard let path = current, Self.isInside(path, old) else { return }
        // 点开过的折叠层跟着改名（SB-218）：改名后照样不再折
        unfoldedThisSession = Set(unfoldedThisSession.map { id in
            Self.isInside(id.path, old) ? NodeID(root: id.root, path: new + String(id.path.dropFirst(old.count))) : id
        })
        setCurrent(new + String(path.dropFirst(old.count)))
    }

    /// 路径上必须显示的这一层被删了（SB-188）：它和它下面的不再硬画出来
    mutating func unpin(inside path: String) {
        pinnedPaths = pinnedPaths.filter { !Self.isInside($0, path) }
    }

    // MARK: 展开、收起

    /// 点三角（SB-74、SB-75）。返回 true = 要读这一层
    mutating func toggle(_ id: NodeID) -> Bool {
        unfoldIfTouched(id)
        // 只列着一条路径的层：这时才读这一层，列出全部，保持展开（不是收起）
        if case .pathOnly = state(id) {
            userExpanded.insert(id)
            return true
        }
        if isExpanded(id) {
            collapse(id)
            return false
        }
        return expand(id)
    }

    /// 展开。返回 true = 要读这一层（没读过、没有权限、连不上、找不到的都重读，SB-99）
    @discardableResult
    mutating func expand(_ id: NodeID) -> Bool {
        unfoldIfTouched(id)
        userExpanded.insert(id)
        switch state(id) {
        case .loaded, .loading: return false
        case .unread, .pathOnly, .denied, .unreachable, .missing: return true
        }
    }

    /// 第 1 层的三角被点了（这一层列全，SB-74），或者读屏、⌥ 点之类的路子展开了折起来的某一层：折叠行同时原地展开，
    /// 算作点开过（SB-216）
    private mutating func unfoldIfTouched(_ id: NodeID) {
        guard let fold = visibleFold, id == fold.anchor || fold.hidden.contains(id) else { return }
        unfold()
    }

    /// 收起。正在读的那次结果作废（SB-109）：读完回来时 token 对不上就扔掉
    mutating func collapse(_ id: NodeID) {
        userExpanded.remove(id)
        pathExpanded.remove(id)
        switch state(id) {
        case .loading(_, _, let previous?): children[id] = .loaded(previous)
        case .loading, .pathOnly: children[id] = nil
        default: break
        }
    }

    // MARK: 读取

    /// 开始读这一层。读过的先留着旧的子文件夹（刷新时，SB-119）
    mutating func beginLoading(_ id: NodeID, token: Int) {
        let previous: [String]? = switch state(id) {
        case .loaded(let list): list
        case .loading(_, _, let p): p
        default: nil
        }
        children[id] = .loading(token: token, noteVisible: false, previous: previous)
    }

    /// 0.2 秒到了还在读同一次：显示“正在读取…”（SB-107）。返回 false = 已经读完或换了一次
    @discardableResult
    mutating func revealLoadingNote(_ id: NodeID, token: Int) -> Bool {
        guard case .loading(let t, false, let previous) = state(id), t == token else { return false }
        children[id] = .loading(token: token, noteVisible: true, previous: previous)
        return true
    }

    /// 读完。token 对不上（收起了、又读了一次）就扔掉，返回 false。outcome：.loaded（子文件夹路径，不用先排）、.denied、.unreachable、.missing
    @discardableResult
    mutating func finishLoading(_ id: NodeID, token: Int, _ outcome: Children) -> Bool {
        guard case .loading(let t, _, _) = state(id), t == token else { return false }
        switch outcome {
        case .loaded(let paths): children[id] = .loaded(Self.sortedPaths(paths, home: home))
        case .denied, .unreachable, .missing: children[id] = outcome
        case .unread, .pathOnly, .loading: children[id] = nil
        }
        return true
    }

    /// 子文件夹路径按显示的名字排（SB-13、SB-221：和访达一样，“桌面”按“桌面”排；规则同 FolderIO.sortedNames）
    static func sortedPaths(_ paths: [String], home: String = NSHomeDirectory()) -> [String] {
        FolderDisplayName.sorted(paths, home: home)
    }

    /// 子文件夹行显示的名字（SB-221）：系统文件夹写本地化的名字，盘的根写卷名，其余是文件夹名
    func displayName(_ path: String) -> String { FolderDisplayName.name(ofPath: path, home: home) }

    // MARK: 拍平

    /// 拍平成行：组标题、文件夹行（层级、三角、是否当前、是否变淡）、说明行。“位置”一个都没有时只有组标题（SB-67）
    func rows() -> [SidebarRow] {
        var out: [SidebarRow] = [SidebarRow(kind: .header(.favorites))]
        for root in roots where root.group == .favorites { emit(root.nodeID, depth: 0, root: root, into: &out) }
        out.append(SidebarRow(kind: .header(.locations)))
        if let bootRoot { emit(bootRoot.nodeID, depth: 0, root: bootRoot, into: &out) }
        for root in roots where root.group == .locations { emit(root.nodeID, depth: 0, root: root, into: &out) }
        return out
    }

    /// 键盘能走的行（跳过组标题和说明行）
    func keyboardRows() -> [SidebarRow] { rows().filter(\.isKeyboardSelectable) }

    private func emit(_ id: NodeID, depth: Int, root: SidebarRoot?, into out: inout [SidebarRow]) {
        let state = state(id)
        let pinned = pinnedChildren(of: id.path)
        let expanded = isExpanded(id)
        let disclosure: SidebarRow.Disclosure = switch state {
        case .loaded(let list) where list.isEmpty && pinned.isEmpty: .none
        case .pathOnly: .expanded
        default: expanded ? .expanded : .collapsed
        }
        out.append(SidebarRow(kind: .folder(id), depth: depth, name: root?.name ?? displayName(id.path),
                              symbol: root?.symbol, disclosure: disclosure, isCurrent: isCurrentRow(id),
                              dimmed: root?.dimmed ?? false, ejectable: root?.ejectable ?? false, hint: root?.hint))
        guard disclosure == .expanded else { return }
        // 中间几层折起来（SB-212）：第 1 层下面先是折叠行，再是当前文件夹的上一级（缩进都和第 2 层一样），当前文件夹再缩一层
        if let fold = visibleFold, fold.anchor == id {
            let names = fold.hidden.map { displayName($0.path) }
            out.append(SidebarRow(kind: .fold(fold.hidden[0], count: fold.hidden.count), depth: depth + 1,
                                  name: names.joined(separator: " › "), hint: names.joined(separator: " › ")))
            emit(fold.resume, depth: depth + 1, root: nil, into: &out)
            return
        }
        func emitChildren(_ list: [String]) {
            for child in Self.sortedPaths(Array(Set(list).union(pinned)), home: home) {
                emit(NodeID(root: id.root, path: child), depth: depth + 1, root: nil, into: &out)
            }
        }
        func note(_ n: SidebarNote) { out.append(SidebarRow(kind: .note(id, n), depth: depth + 1)) }
        switch state {
        case .unread: emitChildren([])
        case .pathOnly(let child): emitChildren([child])
        case .loaded(let list): emitChildren(list)
        case .loading(_, let noteVisible, let previous):
            if noteVisible { note(.loading) }
            emitChildren(previous ?? [])
        case .denied: note(.denied)
        case .unreachable: note(.unreachable)
        case .missing: note(.missing)
        }
    }

    /// 当前文件夹那一行（SB-69、SB-223）：同一个文件夹在树里出现不止一次时（“图片”在收藏里，又在个人文件夹下面展开着），
    /// 只有它实际所在的那一棵（currentRoot，SB-71 选出的那一项）里的那一行高亮
    func isCurrentRow(_ id: NodeID) -> Bool { current == id.path && (currentRoot == nil || id.root == currentRoot) }

    /// 路径上必须显示的、在 parent 正下方的那几层
    private func pinnedChildren(of parent: String) -> [String] {
        pinnedPaths.filter { ($0 as NSString).deletingLastPathComponent == parent }
    }
}
