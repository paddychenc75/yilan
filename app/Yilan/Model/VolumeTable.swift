import Foundation

/// 边栏“位置”组里的一个卷（SB-63 至 SB-68、SB-182、SB-185）
struct VolumeInfo: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable {
        /// 启动盘：“位置”第一行一直是它（SB-248），边栏单独放，不在 make 给的列表里
        case boot
        /// 第二块内置硬盘、内置盘上的其他分区：列出来，和访达一样，没有推出按钮（SB-64，第零部分 7.2 第 10 条）
        case internalDisk
        /// 系统认作可移除介质的（存储卡）
        case removable
        /// 其他外接盘（USB 硬盘、SSD）
        case external
        /// 打开的磁盘映像（.dmg），当作外接盘（SB-185）
        case diskImage
        /// 网络盘
        case network
    }

    /// 挂载点：同名的两张卡靠它区分（SB-182）
    let mountPoint: String
    /// 卷名；取不到时用挂载点最后一段（SB-115）
    var name: String
    let kind: Kind
    /// 只读（MNT_RDONLY，但启动卷不算：“/”是封存的只读系统卷，个人文件夹在可写的 Data 卷上，实验 X9）
    let readOnly: Bool
    /// 有推出按钮
    let ejectable: Bool
    /// 网络盘的服务器地址（smb://server/share），重新连接用（SB-149、FT24）
    var server: String?
    var uuid: String?

    var id: String { mountPoint }
    var isNetwork: Bool { kind == .network }

    /// 图标（SB-65）：SF Symbols 的名字。不用 NSWorkspace.icon(forFile:)：它会读卷根里的自定义图标，外接盘上会弹授权框，断线的网络盘上会卡
    var symbol: String {
        switch kind {
        case .removable: "sdcard"
        case .external, .diskImage: "externaldrive"
        case .network: "server.rack"
        case .boot, .internalDisk: "internaldrive"
        }
    }

    /// 受保护的类别（授权框按类别给，PRD 第 8 节）：外接盘、存储卡、磁盘映像算可移除卷，网络盘单独一类，内置的不算
    var protection: Protection? {
        switch kind {
        case .removable, .external, .diskImage: .removable
        case .network: .network
        case .boot, .internalDisk: nil
        }
    }
}

/// 卷的判断（纯函数，单测）。规则照实验 X9 第 4 节，按顺序，先命中先算
enum VolumeTable {
    static let networkTypes: Set<String> = ["smbfs", "afpfs", "nfs", "webdav", "ftp", "cifs"]
    /// 双保险：这些地方下面的挂载点一律不进（实验 X9 第 4 节第 3 条）
    static let systemPrefixes = ["/System/Volumes/", "/private/", "/dev/"]
    /// APFS 的角色：Backup 是 Time Machine 盘（实验 X9，它没有 DONTBROWSE，只能靠这个排除）；其余几种系统角色在 DONTBROWSE 之外再挡一道。
    /// 不挡 Data、System：外接的可启动盘、第二块内置盘上的这两种卷访达也列
    static let systemRoles: Set<String> = ["Backup", "Recovery", "Preboot", "VM", "Update", "xART", "Hardware"]

    static func isNetwork(_ m: MountRecord) -> Bool { networkTypes.contains(m.fsType.lowercased()) }

    /// 启动盘以外哪些卷进“位置”，已按 SB-66 排好（启动盘由 bootVolume 给，边栏排在第一行，SB-248）
    static func make(mounts: [MountRecord], disks: [String: DiskRecord]) -> [VolumeInfo] {
        sorted(mounts.compactMap { classify($0, disk: disks[$0.mountPoint]) }.filter { $0.kind != .boot })
    }

    /// 启动盘（“位置”第一行，SB-248）
    static func bootVolume(mounts: [MountRecord], disks: [String: DiskRecord]) -> VolumeInfo? {
        guard let root = mounts.first(where: { $0.has(MNT_ROOTFS) }) ?? mounts.first(where: { $0.mountPoint == "/" }) else { return nil }
        return VolumeInfo(mountPoint: root.mountPoint, name: disks[root.mountPoint]?.volumeName ?? "Macintosh HD", kind: .boot,
                          readOnly: false, ejectable: false, uuid: disks[root.mountPoint]?.volumeUUID)
    }

    /// 一个挂载点进不进“位置”、是哪种。返回 nil = 不进。启动盘返回 .boot（make 把它滤掉，边栏另外放在第一行）
    static func classify(_ m: MountRecord, disk: DiskRecord?) -> VolumeInfo? {
        let mp = m.mountPoint
        let fallbackName = mp == "/" ? "Macintosh HD" : (mp as NSString).lastPathComponent
        let name = disk?.volumeName.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
        // 1. 系统卷、恢复分区、带 nobrowse 的映像、系统自己挂的映像（DONTBROWSE 必须排在“磁盘映像 → 进”之前）
        if m.has(MNT_DONTBROWSE) { return nil }
        // 2. 启动卷：由 bootVolume 单独给；“/”的只读标志不用
        if m.has(MNT_ROOTFS) {
            return VolumeInfo(mountPoint: mp, name: name, kind: .boot, readOnly: false, ejectable: false, uuid: disk?.volumeUUID)
        }
        // 3. 双保险
        if mp == "/dev" || systemPrefixes.contains(where: { mp.hasPrefix($0) }) { return nil }
        let readOnly = m.has(MNT_RDONLY)
        // 4. 网络盘
        if isNetwork(m) {
            return VolumeInfo(mountPoint: mp, name: fallbackName, kind: .network, readOnly: readOnly, ejectable: true,
                              server: serverURL(fsType: m.fsType, mountedFrom: m.mountedFrom))
        }
        // 没有 DiskArbitration 描述的本机挂载（不是 /dev 设备）：只认 /Volumes/ 下面的，当外接盘，不给推出
        guard let disk else {
            guard mp.hasPrefix("/Volumes/") else { return nil }
            return VolumeInfo(mountPoint: mp, name: name, kind: .external, readOnly: readOnly, ejectable: false)
        }
        // 5. Time Machine 备份盘（APFS Role 含 Backup，实验 X9）和其他系统角色
        if disk.roles.contains(where: { systemRoles.contains($0) }) { return nil }
        // 6. 可移除或可推出：磁盘映像先认（它的 MediaRemovable 也是真，不能当存储卡）
        if disk.mediaRemovable == true || disk.mediaEjectable == true {
            let kind: VolumeInfo.Kind = isDiskImage(disk) ? .diskImage : disk.mediaRemovable == true ? .removable : .external
            return VolumeInfo(mountPoint: mp, name: name, kind: kind, readOnly: readOnly, ejectable: true, uuid: disk.volumeUUID)
        }
        // 7. 内置、不可移除、不可推出的其他分区、第二块内置硬盘：列出来，没有推出按钮（SB-64）
        return VolumeInfo(mountPoint: mp, name: name, kind: .internalDisk, readOnly: readOnly, ejectable: false, uuid: disk.volumeUUID)
    }

    static func isDiskImage(_ d: DiskRecord) -> Bool {
        d.deviceModel == "Disk Image" || d.deviceProtocol == "Virtual Interface"
    }

    /// 网络盘的服务器地址：//user@server/share → smb://server/share（不带用户名）
    static func serverURL(fsType: String, mountedFrom: String) -> String? {
        let type = fsType.lowercased()
        if type == "webdav" { return mountedFrom.hasPrefix("http") ? mountedFrom : nil }
        if type == "nfs" {
            // server:/path
            guard let colon = mountedFrom.firstIndex(of: ":") else { return nil }
            return "nfs://\(mountedFrom[..<colon])\(mountedFrom[mountedFrom.index(after: colon)...])"
        }
        guard mountedFrom.hasPrefix("//") else { return nil }
        var rest = String(mountedFrom.dropFirst(2))
        if let at = rest.firstIndex(of: "@") { rest = String(rest[rest.index(after: at)...]) }
        let scheme = type == "afpfs" ? "afp" : "smb"
        return "\(scheme)://\(rest)"
    }

    /// 排序（SB-66）：启动盘第一，其余按名字（规则同 SB-13）；同名的按挂载点（SB-182）
    static func sorted(_ volumes: [VolumeInfo]) -> [VolumeInfo] {
        volumes.sorted { a, b in
            if (a.kind == .boot) != (b.kind == .boot) { return a.kind == .boot }
            if a.name != b.name { return FolderIO.nameLess(a.name, b.name) }
            return FolderIO.nameLess(a.mountPoint, b.mountPoint)
        }
    }

    // MARK: 路径属于哪个卷（纯字符串，不碰盘）

    /// path 所在卷的挂载点：在 mountPoints 里取路径最长的、按路径分段匹配的那个。
    /// “/Volumes/卡 1/DCIM”属于“/Volumes/卡 1”，不属于“/Volumes/卡”（实验 X9 第 3 节第 3 条）
    static func mountPoint(for path: String, in mountPoints: [String]) -> String? {
        let p = normalized(path)
        var best: String?
        for raw in mountPoints {
            let mp = normalized(raw)
            let inside = mp == "/" ? p.hasPrefix("/") : (p == mp || p.hasPrefix(mp + "/"))
            if inside, mp.count > (best?.count ?? -1) { best = mp }
        }
        return best
    }

    /// 两个路径在不在同一个卷上（DR-07）
    static func sameVolume(_ a: String, _ b: String, mountPoints: [String]) -> Bool {
        guard let ma = mountPoint(for: a, in: mountPoints), let mb = mountPoint(for: b, in: mountPoints) else { return false }
        return ma == mb
    }

    /// path 是不是某个卷的最上层（“上一级”“上一个 / 下一个文件夹”在这里是灰的，GO-24、GO-33）
    static func isVolumeRoot(_ path: String, mountPoints: [String]) -> Bool {
        let p = normalized(path)
        return p == "/" || mountPoints.contains { normalized($0) == p }
    }

    // MARK: 收藏里的网络位置（FT24，纯字符串）

    /// 两个服务器地址是不是同一个共享（smb://Studio-NAS.local/share/ 和 smb://studio-nas.local/share 算同一个）：
    /// 协议和主机名不分大小写，共享名按原样比，末尾的“/”不算
    static func sameServer(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b, let ua = URL(string: a), let ub = URL(string: b) else { return false }
        func key(_ u: URL) -> String {
            let path = u.path.hasSuffix("/") ? String(u.path.dropLast()) : u.path
            return "\(u.scheme?.lowercased() ?? "")://\(u.host?.lowercased() ?? "")\(u.port.map { ":\($0)" } ?? "")\(path)"
        }
        return key(ua) == key(ub)
    }

    /// 网络位置原来所在的挂载点：/Volumes/<名字>（收藏只记了路径，盘没挂着时只能按路径的前两段算）
    static func formerMountPoint(of path: String) -> String? {
        let parts = normalized(path).split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0] == "Volumes" else { return nil }
        return "/Volumes/" + parts[1]
    }

    /// 重新连上后挂载点变了（挂成了“studio-nas-1”）：把收藏的路径换到新的挂载点下面（SB-147）
    static func remap(_ path: String, toMountPoint newMount: String) -> String {
        let p = normalized(path)
        guard let old = formerMountPoint(of: p) else { return p }
        return normalized(newMount) + String(p.dropFirst(old.count))
    }

    /// 去掉末尾的“/”（“/”本身保留）
    static func normalized(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p.isEmpty ? "/" : p
    }
}
