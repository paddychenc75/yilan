import Foundation

/// 系统按类别给授权的受保护位置（PRD 第 8 节，技术方案 A7）。授权按类别给，不是按文件夹：同意过“下载”，下载里所有文件夹都能读
enum Protection: String, Codable, CaseIterable, Sendable {
    case desktop, documents, downloads
    /// 外接盘、存储卡、磁盘映像（可移除卷）
    case removable
    /// 网络盘
    case network
    /// iCloud 云盘（~/Library/Mobile Documents）、~/Library/CloudStorage
    case cloud
    /// 其他应用的数据（~/Library/Containers、~/Library/Group Containers）
    case appData
}

/// 路径属于哪种受保护位置（纯函数，按路径文字判断，不碰盘；SB-91 至 SB-93）。
/// 个人文件夹本身、图片、/Users/Shared、启动盘的其他地方都不受保护；桌面、文稿、下载自己（列它们里面会弹框）和它们里面都受保护
enum ProtectedLocations {
    /// 相对个人文件夹的受保护位置
    static let homeEntries: [(relative: String, kind: Protection)] = [
        ("Desktop", .desktop),
        ("Documents", .documents),
        ("Downloads", .downloads),
        ("Library/Mobile Documents", .cloud),
        ("Library/CloudStorage", .cloud),
        ("Library/Containers", .appData),
        ("Library/Group Containers", .appData),
    ]

    /// path 属于哪一类；不受保护返回 nil。volumes：已知的卷（外接盘、网络盘按卷的种类判断）
    static func protection(of path: String, home: String = NSHomeDirectory(), volumes: [VolumeInfo] = []) -> Protection? {
        let p = VolumeTable.normalized(path)
        let h = VolumeTable.normalized(home)
        // 个人文件夹下面的（不分大小写：多数盘不区分，路径的写法可能和磁盘上的大小写不同）
        for entry in homeEntries {
            let base = h + "/" + entry.relative
            if isInside(p, base) { return entry.kind }
        }
        // 卷上的：按卷的种类
        if let mp = VolumeTable.mountPoint(for: p, in: volumes.map(\.mountPoint)),
           let volume = volumes.first(where: { VolumeTable.normalized($0.mountPoint) == mp }) {
            return volume.protection
        }
        // /Volumes/ 下面、卷表里还没有的：当成可移除卷（宁可不碰，点了再读）
        if p.hasPrefix("/Volumes/") { return .removable }
        return nil
    }

    static func isProtected(_ path: String, home: String = NSHomeDirectory(), volumes: [VolumeInfo] = []) -> Bool {
        protection(of: path, home: home, volumes: volumes) != nil
    }

    /// p 是 base 本身或在它下面（按路径分段比，不分大小写）
    private static func isInside(_ p: String, _ base: String) -> Bool {
        let lp = p.lowercased(), lb = base.lowercased()
        return lp == lb || lp.hasPrefix(lb + "/")
    }
}

/// “这个版本号的一览读成功过哪些受保护位置”（技术方案 A7，DR-05、DR-11）。系统不让查授权状态，一查就弹框，
/// 只能记自己读成功过的类别。一览是临时签名，升级后系统多半要重新问，所以连同 CFBundleVersion 一起记，版本号变了全部作废。
/// 存在设置的 sidebarGrants 里：{"build": "11", "kinds": ["downloads", "removable"]}
struct ProtectionGrants: Equatable, Sendable {
    let build: String
    private(set) var kinds: Set<Protection>

    init(build: String, kinds: Set<Protection> = []) {
        self.build = build
        self.kinds = kinds
    }

    /// 当前程序的版本号（CFBundleVersion）
    static var currentBuild: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "" }

    func contains(_ kind: Protection) -> Bool { kinds.contains(kind) }

    /// 读成功了一次：记下这一类。返回 true = 是新记下的（要存设置）
    @discardableResult
    mutating func record(_ kind: Protection) -> Bool { kinds.insert(kind).inserted }

    private struct Stored: Codable {
        var build: String
        var kinds: [String]
    }

    /// 读设置：没有、坏了、版本号和现在的不同 → 空的
    static func decode(_ data: Data?, currentBuild: String = ProtectionGrants.currentBuild) -> ProtectionGrants {
        guard let data, let stored = try? JSONDecoder().decode(Stored.self, from: data), stored.build == currentBuild else {
            return ProtectionGrants(build: currentBuild)
        }
        // 认不出的类别丢掉那一个
        return ProtectionGrants(build: currentBuild, kinds: Set(stored.kinds.compactMap(Protection.init(rawValue:))))
    }

    func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let stored = Stored(build: build, kinds: kinds.map(\.rawValue).sorted())
        return (try? encoder.encode(stored)) ?? Data()
    }
}
