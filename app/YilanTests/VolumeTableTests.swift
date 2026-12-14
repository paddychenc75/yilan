import Foundation
import Testing
@testable import Yilan

// v0.8 VolumeTable（SB-63 至 SB-68、SB-182、SB-185、GO-24、GO-33、DR-07）。
// 记录照实验 X9 在本机测到的 getfsstat 标志和 DiskArbitration 描述造

private func flags(_ list: Int32...) -> UInt32 { list.reduce(0) { $0 | UInt32(bitPattern: $1) } }

private func mount(_ mp: String, _ type: String, from: String = "/dev/disk9s1", _ f: UInt32) -> MountRecord {
    MountRecord(mountPoint: mp, fsType: type, mountedFrom: from, flags: f)
}

private func mount(_ mp: String, _ f: UInt32) -> MountRecord {
    MountRecord(mountPoint: mp, fsType: "apfs", mountedFrom: "/dev/disk9s1", flags: f)
}

/// 磁盘映像（实验 X9：可移除、可推出，DeviceModel 是 “Disk Image”）
private func image(_ name: String, roles: [String] = []) -> DiskRecord {
    DiskRecord(volumeName: name, mediaRemovable: true, mediaEjectable: true, deviceInternal: nil,
               deviceProtocol: "Virtual Interface", deviceModel: "Disk Image", roles: roles)
}

private let internalSSD = DiskRecord(volumeName: "Macintosh HD", mediaRemovable: false, mediaEjectable: false, deviceInternal: true,
                                     deviceProtocol: "Apple Fabric", deviceModel: "APPLE SSD")

/// 本机这次的挂载表（实验 X9 第 2.1 节）加上真卡、T7、网络盘、第二个内置分区
private func table() -> (mounts: [MountRecord], disks: [String: DiskRecord]) {
    var m: [MountRecord] = []
    var d: [String: DiskRecord] = [:]
    func add(_ r: MountRecord, _ disk: DiskRecord?) { m.append(r); if let disk { d[r.mountPoint] = disk } }
    add(mount("/", flags(MNT_RDONLY, MNT_LOCAL, MNT_ROOTFS, MNT_SNAPSHOT)), internalSSD)
    var data = internalSSD; data.roles = ["Data"]
    add(mount("/System/Volumes/Data", flags(MNT_LOCAL, MNT_DONTBROWSE)), data)
    var vm = internalSSD; vm.roles = ["VM"]
    add(mount("/System/Volumes/VM", flags(MNT_LOCAL, MNT_DONTBROWSE)), vm)
    var recovery = internalSSD; recovery.volumeName = "Recovery"; recovery.roles = ["Recovery"]
    add(mount("/Volumes/Recovery", flags(MNT_LOCAL, MNT_DONTBROWSE)), recovery)
    add(mount("/dev", "devfs", from: "devfs", flags(MNT_DONTBROWSE)), nil)
    add(mount("/System/Volumes/Data/home", "autofs", from: "map auto_home", flags(MNT_DONTBROWSE, MNT_AUTOMOUNTED)), nil)
    add(mount("/private/var/run/com.apple.MetalToolchain", flags(MNT_RDONLY, MNT_DONTBROWSE, MNT_REMOVABLE)), image("MetalToolchain"))
    add(mount("/Volumes/YLEXFAT", "exfat", flags(MNT_LOCAL, MNT_REMOVABLE, MNT_IGNORE_OWNERSHIP)), image("YLEXFAT"))
    add(mount("/Volumes/YLRO", flags(MNT_RDONLY, MNT_LOCAL, MNT_REMOVABLE)), image("YLRO"))
    add(mount("/Volumes/YLNOBROWSE", "hfs", flags(MNT_DONTBROWSE, MNT_REMOVABLE)), image("YLNOBROWSE"))
    add(mount("/Volumes/YLTMROLE", flags(MNT_LOCAL, MNT_REMOVABLE)), image("YLTMROLE", roles: ["Backup"]))
    // 真存储卡（机身读卡器）、两张同名的卡、T7、第二个内置分区、网络盘
    let card = DiskRecord(volumeName: "EOS_DIGITAL", mediaRemovable: true, mediaEjectable: true, deviceInternal: true,
                          deviceProtocol: "Secure Digital", deviceModel: "SD Card Reader")
    add(mount("/Volumes/EOS_DIGITAL", "exfat", flags(MNT_LOCAL, MNT_REMOVABLE)), card)
    add(mount("/Volumes/EOS_DIGITAL 1", "msdos", flags(MNT_LOCAL, MNT_REMOVABLE, MNT_RDONLY)), card)
    let t7 = DiskRecord(volumeName: "T7", mediaRemovable: false, mediaEjectable: true, deviceInternal: false,
                        deviceProtocol: "USB", deviceModel: "PSSD T7")
    add(mount("/Volumes/T7", flags(MNT_LOCAL)), t7)
    var other = internalSSD; other.volumeName = "资料"
    add(mount("/Volumes/资料", flags(MNT_LOCAL)), other)
    add(mount("/Volumes/studio-nas", "smbfs", from: "//paddy@studio-nas._smb._tcp.local/photos", flags(MNT_NOSUID, MNT_NODEV)), nil)
    return (m, d)
}

@Suite("卷：哪些进“位置”")
struct VolumeTableTests {
    @Test("系统卷、恢复分区、nobrowse 的映像、系统自己挂的映像、Time Machine、启动盘都不进（SB-64，实验 X9）")
    func excluded() {
        let (m, d) = table()
        let points = Set(VolumeTable.make(mounts: m, disks: d).map(\.mountPoint))
        for mp in ["/", "/System/Volumes/Data", "/System/Volumes/VM", "/Volumes/Recovery", "/dev", "/System/Volumes/Data/home",
                   "/private/var/run/com.apple.MetalToolchain", "/Volumes/YLNOBROWSE", "/Volumes/YLTMROLE"] {
            #expect(!points.contains(mp), "\(mp) 不该进")
        }
        #expect(points == ["/Volumes/YLEXFAT", "/Volumes/YLRO", "/Volumes/EOS_DIGITAL", "/Volumes/EOS_DIGITAL 1", "/Volumes/T7",
                           "/Volumes/资料", "/Volumes/studio-nas"])
    }

    @Test("图标和推出：存储卡、磁盘映像（不当存储卡）、外接盘、网络盘、其他内置分区（SB-64、SB-65、SB-185）")
    func kinds() throws {
        let (m, d) = table()
        let all = VolumeTable.make(mounts: m, disks: d)
        func volume(_ mp: String) throws -> VolumeInfo { try #require(all.first { $0.mountPoint == mp }) }
        #expect(try volume("/Volumes/EOS_DIGITAL").kind == .removable)
        #expect(try volume("/Volumes/EOS_DIGITAL").symbol == "sdcard")
        #expect(try volume("/Volumes/YLEXFAT").kind == .diskImage)
        #expect(try volume("/Volumes/YLEXFAT").symbol == "externaldrive")
        #expect(try volume("/Volumes/T7").kind == .external)
        #expect(try volume("/Volumes/T7").symbol == "externaldrive")
        #expect(try volume("/Volumes/studio-nas").kind == .network)
        #expect(try volume("/Volumes/studio-nas").symbol == "server.rack")
        #expect(try volume("/Volumes/资料").kind == .internalDisk)
        #expect(try volume("/Volumes/资料").symbol == "internaldrive")
        #expect(try !volume("/Volumes/资料").ejectable)
        for mp in ["/Volumes/EOS_DIGITAL", "/Volumes/YLEXFAT", "/Volumes/T7", "/Volumes/studio-nas"] { #expect(try volume(mp).ejectable, "\(mp)") }
    }

    @Test("只读：MNT_RDONLY 的盘标只读（SB-185）；启动盘的只读标志不用（个人文件夹在可写的 Data 卷上）")
    func readOnly() throws {
        let (m, d) = table()
        let all = VolumeTable.make(mounts: m, disks: d)
        #expect(all.first { $0.mountPoint == "/Volumes/YLRO" }?.readOnly == true)
        #expect(all.first { $0.mountPoint == "/Volumes/EOS_DIGITAL 1" }?.readOnly == true)
        #expect(all.first { $0.mountPoint == "/Volumes/YLEXFAT" }?.readOnly == false)
        let boot = try #require(VolumeTable.bootVolume(mounts: m, disks: d))
        #expect(boot.mountPoint == "/" && boot.name == "Macintosh HD" && !boot.readOnly && boot.kind == .boot && !boot.ejectable)
    }

    @Test("名字：用卷名，同名的两张卡都列、靠挂载点区分（SB-182）；网络盘用挂载点最后一段，记下服务器地址（SB-149）")
    func names() {
        let (m, d) = table()
        let all = VolumeTable.make(mounts: m, disks: d)
        #expect(all.filter { $0.name == "EOS_DIGITAL" }.map(\.mountPoint) == ["/Volumes/EOS_DIGITAL", "/Volumes/EOS_DIGITAL 1"])
        let nas = all.first { $0.isNetwork }
        #expect(nas?.name == "studio-nas")
        #expect(nas?.server == "smb://studio-nas._smb._tcp.local/photos")
        // 卷名取不到时用挂载点最后一段（SB-115）
        var blank = image(""); blank.volumeName = nil
        #expect(VolumeTable.classify(mount("/Volumes/UNTITLED", flags(MNT_LOCAL, MNT_REMOVABLE)), disk: blank)?.name == "UNTITLED")
    }

    @Test("排序：本机磁盘第一，其余按名字（数字按大小、不分大小写，SB-66）")
    func order() {
        let vols = [
            VolumeInfo(mountPoint: "/Volumes/b10", name: "b10", kind: .external, readOnly: false, ejectable: true),
            VolumeInfo(mountPoint: "/Volumes/B2", name: "B2", kind: .removable, readOnly: false, ejectable: true),
            VolumeInfo(mountPoint: "/", name: "Macintosh HD", kind: .boot, readOnly: false, ejectable: false),
            VolumeInfo(mountPoint: "/Volumes/a", name: "a", kind: .network, readOnly: false, ejectable: true),
        ]
        #expect(VolumeTable.sorted(vols).map(\.name) == ["Macintosh HD", "a", "B2", "b10"])
    }

    @Test("网络盘地址：smb、afp、nfs、webdav")
    func servers() {
        #expect(VolumeTable.serverURL(fsType: "smbfs", mountedFrom: "//guest@nas/share") == "smb://nas/share")
        #expect(VolumeTable.serverURL(fsType: "smbfs", mountedFrom: "//nas/share") == "smb://nas/share")
        #expect(VolumeTable.serverURL(fsType: "afpfs", mountedFrom: "//u@mac.local/Photos") == "afp://mac.local/Photos")
        #expect(VolumeTable.serverURL(fsType: "nfs", mountedFrom: "server:/export/photos") == "nfs://server/export/photos")
        #expect(VolumeTable.serverURL(fsType: "webdav", mountedFrom: "https://dav.example.com/p") == "https://dav.example.com/p")
    }

    @Test("路径属于哪个卷：按路径分段比、取最长的；同一卷；卷根（GO-24、GO-33、DR-07）")
    func paths() {
        let points = ["/", "/System/Volumes/Data", "/Volumes/卡", "/Volumes/卡 1", "/Volumes/nas"]
        #expect(VolumeTable.mountPoint(for: "/Volumes/卡 1/DCIM", in: points) == "/Volumes/卡 1")
        #expect(VolumeTable.mountPoint(for: "/Volumes/卡/DCIM/100", in: points) == "/Volumes/卡")
        #expect(VolumeTable.mountPoint(for: "/Volumes/卡/", in: points) == "/Volumes/卡")
        #expect(VolumeTable.mountPoint(for: "/Users/a/Pictures", in: points) == "/")
        #expect(VolumeTable.mountPoint(for: "/Volumes/卡片", in: points) == "/")
        #expect(VolumeTable.sameVolume("/Volumes/卡/a", "/Volumes/卡/b/c", mountPoints: points))
        #expect(!VolumeTable.sameVolume("/Volumes/卡/a", "/Volumes/卡 1/a", mountPoints: points))
        #expect(!VolumeTable.sameVolume("/Users/a", "/Volumes/nas/x", mountPoints: points))
        #expect(VolumeTable.isVolumeRoot("/Volumes/卡", mountPoints: points))
        #expect(VolumeTable.isVolumeRoot("/Volumes/卡/", mountPoints: points))
        #expect(VolumeTable.isVolumeRoot("/", mountPoints: points))
        #expect(!VolumeTable.isVolumeRoot("/Volumes/卡/DCIM", mountPoints: points))
        #expect(!VolumeTable.isVolumeRoot("/Volumes", mountPoints: points))
    }

    @Test("本机真的挂载表：启动盘认得出，系统卷一个都不进（只读挂载表，不弹授权框）")
    func live() {
        let mounts = FolderIO.mounts()
        #expect(mounts.contains { $0.mountPoint == "/" })
        let volumes = FolderIO.volumes()
        #expect(!volumes.contains { $0.mountPoint == "/" || $0.mountPoint.hasPrefix("/System/Volumes/") })
        #expect(VolumeTable.bootVolume(mounts: mounts, disks: FolderIO.diskRecords(for: mounts))?.mountPoint == "/")
    }
}
