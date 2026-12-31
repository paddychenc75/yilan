import Foundation

// 边栏的两组行（v0.8 第六部分，技术方案 3.9；规格 SB-224 至 SB-245）：纯值类型，所有规则在单元测试里测。
// 根列表只有一层：“个人收藏”的每一项、“位置”的每个盘各一行，没有三角、不展开，不读任何文件夹里面（SB-224、SB-225）。
// 全程只用路径字符串，不碰盘；行下的说明（正在读取、没有权限、连不上、找不到）由打开文件夹的过程告诉边栏（接口 A）。

/// 一行的来源：“个人收藏”的一项，或“位置”的一个盘
struct SidebarRootID: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case favorite, volume }
    let kind: Kind
    /// 收藏：收藏的 id；卷：挂载点路径
    let key: String
}

/// 一行的身份。同一个文件夹可能在两组里各有一行（把一个盘加进了收藏），所以身份带着它属于哪一项
struct NodeID: Hashable, Sendable {
    let root: SidebarRootID
    /// 标准化后的路径（VolumeTable.normalized）
    let path: String
}

/// 边栏的两组（SB-50）
enum SidebarGroup: Equatable, Sendable { case favorites, locations }

/// 一行怎么画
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

/// 行下面的说明（技术方案 3.9 的 RowStatus，平时没有）
enum SidebarNote: Equatable, Sendable {
    /// “正在读取…”和转圈（SB-237）
    case loading
    /// 小锁和“打开系统设置”（SB-232）
    case denied
    /// “这个位置现在连不上”（SB-238）
    case unreachable
    /// 找不到（SB-62）
    case missing
}

/// 拍平后的一行（界面只照这个画）
struct SidebarRow: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case header(SidebarGroup)
        case folder(NodeID)
        case note(NodeID, SidebarNote)
    }

    let kind: Kind
    var name = ""
    /// SF Symbols 的名字（组标题、说明行没有）
    var symbol: String?
    /// 当前文件夹正好是这一项：高亮（SB-227）
    var isCurrent = false
    var dimmed = false
    var ejectable = false
    /// 悬停提示；nil 时悬停显示全名
    var hint: String?
    /// 保留真实深度，缩进在显示时按列宽收紧。
    var depth = 0
    var expanded = false
    var leaf = false
    var failure: SidebarNote?
    var reading = false

    /// 键盘能走到的行：跳过组标题和说明行（SB-233）
    var isKeyboardSelectable: Bool {
        if case .folder = kind { return true }
        return false
    }

    var nodeID: NodeID? {
        switch kind {
        case .folder(let id), .note(let id, _): id
        case .header: nil
        }
    }
}

struct SidebarList: Equatable, Sendable {
    /// 两组里的项，按显示顺序：先“个人收藏”，后“位置”
    private(set) var roots: [SidebarRoot] = []
    /// 当前文件夹的路径（标准化过）；欢迎页是 nil
    private(set) var current: String?
    /// 也算“当前文件夹”的别的写法：打开时用的是符号链接（打开后得到的真实路径是 current），
    /// 以及 /tmp ↔ /private/tmp 这类系统自带的链接（只按字符串换，不碰盘）
    private(set) var currentAliases: Set<String> = []
    /// 行下的说明（没有的就是平时）
    var notes: [NodeID: SidebarNote] = [:]

    init(roots: [SidebarRoot] = []) {
        self.roots = Self.ordered(roots)
    }

    func root(_ id: SidebarRootID) -> SidebarRoot? { roots.first { $0.id == id } }

    func note(_ id: NodeID) -> SidebarNote? { notes[id] }

    /// 换上新的两组（收藏改了、卷插拔了）。不在了的行的说明丢掉
    mutating func setRoots(_ newRoots: [SidebarRoot]) {
        roots = Self.ordered(newRoots)
        let alive = Set(roots.map(\.nodeID))
        notes = notes.filter { alive.contains($0.key) }
    }

    private static func ordered(_ roots: [SidebarRoot]) -> [SidebarRoot] {
        roots.filter { $0.group == .favorites } + roots.filter { $0.group == .locations }
    }

    // MARK: 当前文件夹和高亮（SB-227）

    /// 换了当前文件夹；欢迎页传 nil。只记路径，不碰盘
    mutating func setCurrent(_ path: String?) {
        let p = path.map(VolumeTable.normalized)
        guard p != current else { return }
        current = p
        currentAliases = p.map(Self.systemAliases) ?? []
    }

    /// 打开时用的路径和打开后得到的真实路径不一样（符号链接）：用的那个路径也算当前文件夹（技术方案 3.9）
    mutating func addAlias(_ path: String) {
        let p = VolumeTable.normalized(path)
        guard current != nil, p != current else { return }
        currentAliases.insert(p)
        currentAliases.formUnion(Self.systemAliases(p))
    }

    /// 系统自带的几个链接（/tmp、/var、/etc 指到 /private 下面）：两种写法互换，只按字符串
    static func systemAliases(_ path: String) -> Set<String> {
        var out: Set<String> = []
        for short in ["/tmp", "/var", "/etc"] {
            let long = "/private" + short
            if path == long || path.hasPrefix(long + "/") { out.insert(short + path.dropFirst(long.count)) }
            if path == short || path.hasPrefix(short + "/") { out.insert(long + path.dropFirst(short.count)) }
        }
        return out
    }

    /// 这个路径是不是当前文件夹（含别的写法）
    func isCurrentPath(_ path: String) -> Bool {
        guard let current else { return false }
        let p = VolumeTable.normalized(path)
        return p == current || currentAliases.contains(p)
    }

    /// 高亮的那一行：当前文件夹正好是某一项才有；同一个文件夹两组都有时只取“个人收藏”里的（排在前面的那一行，F6-6）。
    /// 在某一项下面更深的地方、或不在任何一项下面：nil
    var currentRow: NodeID? {
        roots.first { isCurrentPath($0.path) }?.nodeID
    }

    // MARK: 拍平

    /// 组标题、每项一行、说明行（挂在它说明的那一行下面）。边栏里“位置”至少有启动盘一行（SB-248）；这里不管，一个都没有时只有组标题
    func rows() -> [SidebarRow] {
        let highlighted = currentRow
        var out: [SidebarRow] = [SidebarRow(kind: .header(.favorites))]
        func emit(_ root: SidebarRoot) {
            let id = root.nodeID
            out.append(SidebarRow(kind: .folder(id), name: root.name, symbol: root.symbol, isCurrent: id == highlighted,
                                  dimmed: root.dimmed, ejectable: root.ejectable, hint: root.hint))
            if let note = notes[id] { out.append(SidebarRow(kind: .note(id, note))) }
        }
        for root in roots where root.group == .favorites { emit(root) }
        out.append(SidebarRow(kind: .header(.locations)))
        for root in roots where root.group == .locations { emit(root) }
        return out
    }

    /// 键盘能走的行（跳过组标题和说明行）
    func keyboardRows() -> [SidebarRow] { rows().filter(\.isKeyboardSelectable) }

    /// p 是 base 本身或在它下面（按路径分段比）
    static func isInside(_ p: String, _ base: String) -> Bool {
        base == "/" ? p.hasPrefix("/") : (p == base || p.hasPrefix(base + "/"))
    }
}

/// 个人收藏的拖入落点（GF-81，PRD 决定 ⑤，实验 E4、技术方案 7.2）：纯函数，按鼠标的竖直位置算，不用系统的提议。
/// 坐标是边栏列表自己的（从上往下增大）
enum FavoriteDropGeometry {
    /// 每一行上下各 7 点算“两行之间”
    static let edge: CGFloat = 7
    /// 最后一行下沿往下 29 点算“这一组下面的空白”（7.2：从最后一行下沿算），但不盖到“位置”两个字
    static let belowZone: CGFloat = 29

    struct Slot: Equatable {
        /// 插在个人收藏里的第几项之前（= 收藏的项数时插到最后）
        var index: Int
        /// 插入线画在哪一条横线上
        var lineY: CGFloat
    }

    /// rows：个人收藏每一项占的竖直范围（连同它下面的说明行），从上往下；headerBottom：“个人收藏”组标题的下沿；
    /// limit：“位置”组标题的字的上沿（空白处最多到这里）。行的中间、组标题上、“位置”一组里返回 nil
    static func slot(y: CGFloat, rows: [ClosedRange<CGFloat>], headerBottom: CGFloat, limit: CGFloat) -> Slot? {
        guard let last = rows.last else {
            // 个人收藏是空的：组标题下面到“位置”组标题之间都算（插在第 0 项）
            return y >= headerBottom && y < limit ? Slot(index: 0, lineY: headerBottom) : nil
        }
        for (i, r) in rows.enumerated() where y >= r.lowerBound && y <= r.upperBound {
            if y < r.lowerBound + edge { return Slot(index: i, lineY: r.lowerBound) }
            if y > r.upperBound - edge { return Slot(index: i + 1, lineY: r.upperBound) }
            return nil
        }
        let bottom = min(last.upperBound + belowZone, limit)
        if y > last.upperBound && y < bottom { return Slot(index: rows.count, lineY: last.upperBound) }
        return nil
    }
}
