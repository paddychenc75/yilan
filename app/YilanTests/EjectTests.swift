import DiskArbitration
import Foundation
import Testing
@testable import Yilan

// v0.8 推出（FT11，尽量做；技术方案第二部分做法 A6，SB-151 至 SB-158、SB-167、SB-193、DR-37；实验 X15）。
// 推出本身换成假的（不真的卸盘）：拷贝中拒绝、推出前停监视和大图、成功回欢迎页、被占用 / 别的原因的文字和恢复、右键菜单

/// 假的推出：按顺序给出结果，记下调用次数和调用那一刻大图停没停
private final class FakeEjector: @unchecked Sendable {
    private let lock = NSLock()
    private var outcomes: [EjectOutcome]
    private(set) var calls: [String] = []
    /// 每次调用时（在后台队上）回主线程看一眼：大图是不是已经停了
    var probe: (@MainActor () -> Bool)?
    private(set) var stageStoppedAtCall: [Bool] = []

    /// 推这个卷会一起卸下的卷（v0.8 RV-03）；nil = 只有它自己
    var group: [String]?

    init(_ outcomes: [EjectOutcome], group: [String]? = nil) {
        self.outcomes = outcomes
        self.group = group
    }

    var ejector: VolumeEjector {
        let group = self.group
        return VolumeEjector(eject: { mountPoint, _ in
            var stopped = false
            if let probe = self.probe { stopped = DispatchQueue.main.sync { MainActor.assumeIsolated { probe() } } }
            return self.lock.withLock {
                self.calls.append(mountPoint)
                self.stageStoppedAtCall.append(stopped)
                return self.outcomes.count > 1 ? self.outcomes.removeFirst() : (self.outcomes.first ?? .ejected)
            }
        }, group: { mountPoint, _ in group ?? [mountPoint] })
    }

    var count: Int { lock.withLock { calls.count } }
}

@Suite("推出（SB-151 至 SB-158）", .serialized)
@MainActor
struct EjectTests {
    /// 一个“卡”：临时目录当挂载点，里面的 DCIM 是当前文件夹（画廊视图，正在看第一张）
    private func card(ejectable: Bool = true, kind: VolumeInfo.Kind = .removable) throws -> (BrowserModel, VolumeInfo, URL) {
        let mount = FileManager.default.temporaryDirectory.appendingPathComponent("yilan-card-\(UUID().uuidString)")
        let dcim = mount.appendingPathComponent("DCIM", isDirectory: true)
        try FileManager.default.createDirectory(at: dcim, withIntermediateDirectories: true)
        for name in ["aurora.jpg", "IMG_2052.jpg"] {
            try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(name), to: dcim.appendingPathComponent(name))
        }
        let m = try T5.model(dcim)
        let volume = VolumeInfo(mountPoint: mount.path, name: "EOS_DIGITAL", kind: kind, readOnly: false, ejectable: ejectable)
        m.sidebar.adopt(VolumeSnapshot(volumes: [volume]))
        m.ejectRetryDelay = .milliseconds(50)
        return (m, volume, mount)
    }

    private func settle(_ m: BrowserModel) async {
        _ = await T5.waitFor { m.ejectingVolumes.isEmpty }
    }

    @Test("拷贝或移动涉及这个盘：不推，警告条 SB-T19、4 秒，推出一次都不调（SB-156、DR-37）")
    func refusedWhileCopying() async throws {
        let (m, volume, _) = try card()
        let fake = FakeEjector([.ejected])
        m.volumeEjector = fake.ejector
        m.beginTransferVolumes([VolumeTable.normalized(volume.mountPoint)])
        m.ejectVolume(volume.mountPoint)
        await settle(m)
        #expect(fake.count == 0)
        #expect(m.toast?.text == BrowserModel.ejectCopyingText("EOS_DIGITAL"))
        #expect(m.toast?.text == String(localized: "“\("EOS_DIGITAL")”正在拷贝文件，拷完才能推出"))
        #expect(m.toast?.tone == .warning && m.toast?.solid == true)
        #expect(m.hasOpenedFolder)
        // 拷完了再推：照常
        m.endTransferVolumes([VolumeTable.normalized(volume.mountPoint)])
        m.ejectVolume(volume.mountPoint)
        await settle(m)
        #expect(fake.count == 1)
    }

    @Test("刚打的星还没写完就点推出：先写完再推（0.9.1 B2）")
    func waitsForRatings() async throws {
        let (m, volume, mount) = try card()
        let ejected = LockedFlag(), photo = mount.appendingPathComponent("DCIM/aurora.jpg")
        m.volumeEjector.eject = { _, _ in ejected.set(); return .ejected }
        // 别的盘上没写完的不等
        m.inFlightRatingWrites = [photo: 1, URL(fileURLWithPath: "/Volumes/别的盘/a.jpg"): 1]
        m.ejectVolume(volume.mountPoint)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!ejected.isSet && m.ejectingVolumes.contains(volume.mountPoint))
        #expect(m.cancelRatingWait())
        await settle(m)
        #expect(!ejected.isSet, "取消了等待：不推")
        m.ejectVolume(volume.mountPoint)
        try await Task.sleep(for: .milliseconds(100))
        m.inFlightRatingWrites[photo] = nil
        await settle(m)
        #expect(ejected.isSet)
    }

    @Test("正在看这个盘上的文件夹：推之前先停大图（视频、解码）；推出成功回到欢迎页、盘从“位置”消失、不出提示（SB-153 至 SB-155）")
    func ejectCurrent() async throws {
        let (m, volume, _) = try card()
        _ = await T5.waitFor { m.displayedItem != nil }
        let fake = FakeEjector([.ejected])
        fake.probe = { [weak m] in m?.displayedItem == nil }
        m.volumeEjector = fake.ejector
        m.hideToast()
        m.ejectVolume(volume.mountPoint)
        await settle(m)
        #expect(fake.calls == [volume.mountPoint])
        #expect(fake.stageStoppedAtCall == [true])
        #expect(!m.hasOpenedFolder && m.folderURL == nil)
        #expect(!m.sidebar.volumes.contains { $0.mountPoint == volume.mountPoint })
        #expect(m.toast == nil && m.batchReport == nil && m.openError == nil)
    }

    @Test("看的不是这个盘：推出成功只是盘消失，右边不动；不停大图")
    func ejectOther() async throws {
        let (m, _, _) = try card()
        let other = VolumeInfo(mountPoint: "/Volumes/T7 Shield", name: "T7 Shield", kind: .external, readOnly: false, ejectable: true)
        m.sidebar.adopt(VolumeSnapshot(volumes: m.sidebar.volumes + [other]))
        _ = await T5.waitFor { m.displayedItem != nil }
        let fake = FakeEjector([.ejected])
        fake.probe = { [weak m] in m?.displayedItem == nil }
        m.volumeEjector = fake.ejector
        m.ejectVolume(other.mountPoint)
        await settle(m)
        #expect(fake.stageStoppedAtCall == [false])
        #expect(m.hasOpenedFolder && m.displayedItem != nil)
        #expect(!m.sidebar.volumes.contains { $0.mountPoint == other.mountPoint })
        #expect(m.toast == nil)
    }

    @Test("被别的应用占着：等一下再试一次，还不行出 SB-T20；恢复监视、正在看的那一张重新显示（SB-157）")
    func busyRestores() async throws {
        let (m, volume, _) = try card()
        _ = await T5.waitFor { m.displayedItem != nil }
        let shown = m.current
        let fake = FakeEjector([.busy, .busy])
        m.volumeEjector = fake.ejector
        m.ejectVolume(volume.mountPoint)
        await settle(m)
        #expect(fake.count == 2)
        #expect(m.toast?.text == BrowserModel.ejectBusyText("EOS_DIGITAL"))
        #expect(m.toast?.text == String(localized: "“\("EOS_DIGITAL")”正被其他应用使用，现在推不出去"))
        #expect(m.toast?.tone == .warning && m.toast?.solid == true)
        #expect(m.hasOpenedFolder && m.current == shown)
        #expect(await T5.waitFor { m.displayedItem == shown })
        #expect(m.sidebar.volumes.contains { $0.mountPoint == volume.mountPoint })
    }

    @Test("自己刚停掉视频、第一次还说被占用：第二次推成了就算成功（实验 X15：停掉后 0.5 秒内才关文件）")
    func retryThenSuccess() async throws {
        let (m, volume, _) = try card()
        let fake = FakeEjector([.busy, .ejected])
        m.volumeEjector = fake.ejector
        m.ejectVolume(volume.mountPoint)
        await settle(m)
        #expect(fake.count == 2)
        #expect(!m.hasOpenedFolder)
    }

    @Test("看的不是这个盘、被占用：不重试（一览自己没停什么），直接说明")
    func busyOtherNoRetry() async throws {
        let (m, _, _) = try card()
        let other = VolumeInfo(mountPoint: "/Volumes/T7 Shield", name: "T7 Shield", kind: .external, readOnly: false, ejectable: true)
        m.sidebar.adopt(VolumeSnapshot(volumes: m.sidebar.volumes + [other]))
        let fake = FakeEjector([.busy])
        m.volumeEjector = fake.ejector
        m.ejectVolume(other.mountPoint)
        await settle(m)
        #expect(fake.count == 1)
        #expect(m.toast?.text == BrowserModel.ejectBusyText("T7 Shield"))
    }

    @Test("系统给的别的原因：SB-T21 写上系统的原因，照样恢复")
    func otherReason() async throws {
        let (m, volume, _) = try card()
        let fake = FakeEjector([.failed("设备未就绪")])
        m.volumeEjector = fake.ejector
        m.ejectVolume(volume.mountPoint)
        await settle(m)
        #expect(m.toast?.text == BrowserModel.ejectFailedText("EOS_DIGITAL", reason: "设备未就绪"))
        #expect(m.toast?.text == String(localized: "现在推不出去“\("EOS_DIGITAL")”：\("设备未就绪")"))
        #expect(m.hasOpenedFolder)
    }

    @Test("推不出的（本机磁盘）、正在推的：什么都不做；连点两次只推一次")
    func notEjectable() async throws {
        let (m, volume, _) = try card(ejectable: false, kind: .internalDisk)
        let fake = FakeEjector([.ejected])
        m.volumeEjector = fake.ejector
        m.ejectVolume(volume.mountPoint)
        m.ejectVolume("/Volumes/没有这个盘")
        await settle(m)
        #expect(fake.count == 0)
        let (m2, card2, _) = try card()
        let slow = FakeEjector([.busy, .busy])
        m2.volumeEjector = slow.ejector
        m2.ejectRetryDelay = .milliseconds(200)
        m2.ejectVolume(card2.mountPoint)
        m2.ejectVolume(card2.mountPoint)
        await settle(m2)
        #expect(slow.count == 2)   // 一次推出（被占用后重试一次），第二下没起作用
    }

    @Test("右键菜单：可推出的盘那一行最后是分隔线和“推出“盘名””（SB-159、SB-167）；本机磁盘、收藏、子文件夹没有")
    func menu() throws {
        let (m, volume, mount) = try card()
        let internalDisk = VolumeInfo(mountPoint: "/Volumes/Data2", name: "Data2", kind: .internalDisk, readOnly: false, ejectable: false)
        m.sidebar.adopt(VolumeSnapshot(volumes: [volume, internalDisk]))
        let cardRow = NodeID(root: SidebarRootID(kind: .volume, key: volume.mountPoint), path: VolumeTable.normalized(volume.mountPoint))
        let entries = m.sidebarMenu(for: cardRow)
        #expect(entries.suffix(2).first == .separator)
        let last = try #require(entries.last)
        #expect(last.kind == .command(.eject(volume.mountPoint)))
        #expect(last.title == BrowserModel.ejectTitle("EOS_DIGITAL"))
        #expect(last.title == String(localized: "推出“\("EOS_DIGITAL")”"))
        #expect(last.enabled)
        let internalRow = NodeID(root: SidebarRootID(kind: .volume, key: internalDisk.mountPoint), path: internalDisk.mountPoint)
        #expect(!m.sidebarMenu(for: internalRow).contains { if case .command(.eject) = $0.kind { true } else { false } })
        let child = NodeID(root: cardRow.root, path: mount.appendingPathComponent("DCIM").path)
        #expect(!m.sidebarMenu(for: child).contains { if case .command(.eject) = $0.kind { true } else { false } })
        // 选了和点推出按钮一样
        let fake = FakeEjector([.ejected])
        m.volumeEjector = fake.ejector
        m.performSidebarMenu(.eject(volume.mountPoint))
        #expect(m.ejectingVolumes.contains(volume.mountPoint) || fake.count == 1)
    }

    @Test("边栏的行：可推出的盘有推出按钮（SB-151），本机磁盘没有")
    func ejectButtonRows() {
        let disk = FakeSidebarDisk()
        let (s, _) = makeSidebar(disk)
        s.adopt(VolumeSnapshot(volumes: [
            VolumeInfo(mountPoint: "/Volumes/EOS", name: "EOS", kind: .removable, readOnly: false, ejectable: true),
            VolumeInfo(mountPoint: "/Volumes/Data2", name: "Data2", kind: .internalDisk, readOnly: false, ejectable: false),
        ]))
        let rows = s.list.rows().filter { if case .folder(let id) = $0.kind { id.root.kind == .volume } else { false } }
        #expect(rows.first { $0.name == "EOS" }?.ejectable == true)
        #expect(rows.first { $0.name == "Data2" }?.ejectable == false)
    }

    @Test("系统回的状态分成“被占用”和别的（实验 X15：被占用是 unix_err(EBUSY) = 0xC010；NSWorkspace 是 -47）")
    func classify() {
        #expect(FolderIO.classify(daStatus: DAReturn(bitPattern: 0x0000_C010), message: nil) == .busy)
        #expect(FolderIO.classify(daStatus: DAReturn(kDAReturnBusy), message: nil) == .busy)
        #expect(FolderIO.classify(daStatus: DAReturn(bitPattern: 0x0000_C000 | UInt32(ENOENT)), message: nil)
            == .failed(FolderIO.posixError(ENOENT).localizedDescription))
        #expect(FolderIO.classify(daStatus: DAReturn(kDAReturnNotPermitted), message: "不允许") == .failed("不允许"))
        #expect(FolderIO.classify(daStatus: DAReturn(kDAReturnNotPermitted), message: nil) == .failed("0xF8DA0008"))
        #expect(FolderIO.classify(workspaceError: NSError(domain: NSOSStatusErrorDomain, code: -47)) == .busy)
        #expect(FolderIO.classify(workspaceError: NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))) == .busy)
        if case .failed = FolderIO.classify(workspaceError: NSError(domain: NSOSStatusErrorDomain, code: -36)) {} else {
            Issue.record("-36 应该算别的原因")
        }
    }

    /// 同一块盘上的两个卷（v0.8 RV-03）：点的是 card 那个，另一个是 sibling；当前文件夹在 sibling 上时 here = true
    private func twoVolumeDisk(currentOnSibling: Bool) throws -> (BrowserModel, VolumeInfo, VolumeInfo) {
        let (m, card, _) = try self.card()
        let sibMount = FileManager.default.temporaryDirectory.appendingPathComponent("yilan-sib-\(UUID().uuidString)")
        let sibDCIM = sibMount.appendingPathComponent("DCIM", isDirectory: true)
        try FileManager.default.createDirectory(at: sibDCIM, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent("aurora.jpg"), to: sibDCIM.appendingPathComponent("aurora.jpg"))
        let sibling = VolumeInfo(mountPoint: sibMount.path, name: "EOS_DATA", kind: .removable, readOnly: false, ejectable: true)
        m.sidebar.adopt(VolumeSnapshot(volumes: [card, sibling]))
        if currentOnSibling { m.apply(try FolderScanner.open(sibDCIM)) }
        return (m, card, sibling)
    }

    @Test("RV-03：同一块盘的另一个卷上正在拷贝：不推，出 SB-T19，推出一次都不调；拷完再推照常")
    func groupRefusedWhileSiblingCopying() async throws {
        let (m, card, sibling) = try twoVolumeDisk(currentOnSibling: false)
        let fake = FakeEjector([.ejected], group: [card.mountPoint, sibling.mountPoint])
        m.volumeEjector = fake.ejector
        m.beginTransferVolumes([VolumeTable.normalized(sibling.mountPoint)])
        m.ejectVolume(card.mountPoint)
        await settle(m)
        #expect(fake.count == 0)
        #expect(m.toast?.text == BrowserModel.ejectCopyingText("EOS_DIGITAL"))
        #expect(m.sidebar.volumes.count == 2)
        #expect(m.hasOpenedFolder)
        m.endTransferVolumes([VolumeTable.normalized(sibling.mountPoint)])
        m.hideToast()
        m.ejectVolume(card.mountPoint)
        await settle(m)
        #expect(fake.count == 1)
    }

    @Test("RV-03：当前文件夹在同一块盘的另一个卷上：推之前停大图，推出后回欢迎页；组里两个卷都从“位置”消失")
    func groupClosesSiblingFolder() async throws {
        let (m, card, sibling) = try twoVolumeDisk(currentOnSibling: true)
        _ = await T5.waitFor { m.displayedItem != nil }
        let fake = FakeEjector([.ejected], group: [card.mountPoint, sibling.mountPoint])
        fake.probe = { [weak m] in m?.displayedItem == nil }
        m.volumeEjector = fake.ejector
        m.hideToast()
        m.ejectVolume(card.mountPoint)
        await settle(m)
        #expect(fake.calls == [card.mountPoint])
        #expect(fake.stageStoppedAtCall == [true])
        #expect(!m.hasOpenedFolder && m.folderURL == nil)
        #expect(m.sidebar.volumes.isEmpty)
        #expect(m.toast == nil && m.openError == nil)
    }

    @Test("RV-03：组里的卷推不出去：当前文件夹在另一个卷上时恢复显示，两个卷都还在")
    func groupBusyRestoresSibling() async throws {
        let (m, card, sibling) = try twoVolumeDisk(currentOnSibling: true)
        _ = await T5.waitFor { m.displayedItem != nil }
        let shown = m.current
        let fake = FakeEjector([.busy, .busy], group: [card.mountPoint, sibling.mountPoint])
        m.volumeEjector = fake.ejector
        m.ejectVolume(card.mountPoint)
        await settle(m)
        #expect(fake.count == 2)   // 停了大图，等一下重试一次
        #expect(m.hasOpenedFolder && m.current == shown)
        #expect(await T5.waitFor { m.displayedItem == shown })
        #expect(m.sidebar.volumes.count == 2)
    }

    @Test("RV-03：真的 APFS 映像里同一个容器的两个卷，ejectGroup 互相找得到；普通文件夹、网络盘只有它自己")
    func ejectGroupFindsContainerSiblings() throws {
        let plain = FileManager.default.temporaryDirectory.path
        #expect(FolderIO.ejectGroup(mountPoint: plain, isNetwork: false) == [plain])
        #expect(FolderIO.ejectGroup(mountPoint: "/Volumes/share", isNetwork: true) == ["/Volumes/share"])
        let root = URL(fileURLWithPath: "/private/tmp/yilan-group-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let mountA = root.appendingPathComponent("a"), mountB = root.appendingPathComponent("b")
        try FileManager.default.createDirectory(at: mountA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: mountB, withIntermediateDirectories: true)
        func run(_ tool: String, _ args: [String]) -> (Int32, String) {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return (-1, "") }
            let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return (p.terminationStatus, out)
        }
        // 一个容器里要放两个卷，容器得够大（每 512 MB 才能多一个卷）；稀疏映像不真的占这么多
        let image = root.appendingPathComponent("two")
        guard run("/usr/bin/hdiutil", ["create", "-size", "1100m", "-type", "SPARSE", "-fs", "APFS", "-volname", "YILAN_A", image.path]).0 == 0 else {
            Issue.record("hdiutil create 不能用，跳过"); return
        }
        let attached = run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-mountpoint", mountA.path, image.path + ".sparseimage"])
        guard attached.0 == 0 else { Issue.record("hdiutil attach 不能用，跳过"); return }
        let lines = attached.1.split(separator: "\n").map { $0.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init) }
        let device = lines.first?.first
        defer { if let device { _ = run("/usr/bin/hdiutil", ["detach", device, "-force"]) } }
        // 合成的容器盘：挂着 mountA 的那一行是 /dev/diskNs1，容器是 diskN
        guard let volumeDev = lines.first(where: { $0.last == mountA.path })?.first, volumeDev.hasPrefix("/dev/disk") else {
            Issue.record("找不到 APFS 容器，跳过"); return
        }
        let containerName = "disk" + volumeDev.dropFirst("/dev/disk".count).prefix(while: \.isNumber)
        let added = run("/usr/sbin/diskutil", ["apfs", "addVolume", containerName, "APFS", "YILAN_B", "-nomount"])
        guard added.0 == 0, let bDev = added.1.split(separator: "\n").first(where: { $0.contains("Disk from APFS operation") })?
            .split(separator: " ").last.map(String.init)
        else { Issue.record("diskutil apfs addVolume 不能用，跳过"); return }
        guard run("/usr/sbin/diskutil", ["mount", "-mountOptions", "nobrowse", "-mountPoint", mountB.path, bDev]).0 == 0 else {
            Issue.record("diskutil mount 不能用，跳过"); return
        }
        let groupA = Set(FolderIO.ejectGroup(mountPoint: mountA.path, isNetwork: false))
        let groupB = Set(FolderIO.ejectGroup(mountPoint: mountB.path, isNetwork: false))
        #expect(groupA == [mountA.path, mountB.path])
        #expect(groupB == [mountA.path, mountB.path])
        // 真推一次：两个卷都卸下
        #expect(FolderIO.eject(mountPoint: mountA.path, isNetwork: false) == .ejected)
        let mounted = Set(FolderIO.mountPoints())
        #expect(!mounted.contains(mountA.path) && !mounted.contains(mountB.path))
    }

    @Test("真的推出 APFS 映像：推的是合成容器盘底下的物理盘，推完 hdiutil 里不再挂着（验收发现：原来只推合成盘，物理盘还在）")
    func ejectsAPFSPhysicalStore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("yilan-eject-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let image = root.appendingPathComponent("apfs.dmg"), mount = root.appendingPathComponent("mnt")
        func hdiutil(_ args: [String]) -> (Int32, String) {
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = args
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return (-1, "") }
            let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return (p.terminationStatus, out)
        }
        guard hdiutil(["create", "-size", "20m", "-fs", "APFS", "-volname", "YILAN_EJECT", image.path]).0 == 0 else {
            Issue.record("hdiutil create 不能用，跳过"); return
        }
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        let attached = hdiutil(["attach", "-nobrowse", "-mountpoint", mount.path, image.path])
        guard attached.0 == 0 else {
            Issue.record("hdiutil attach 不能用，跳过"); return
        }
        // 收尾按物理盘卸（第一行是 /dev/diskN）：没推干净时挂载点已经没了，按挂载点卸不掉
        let device = attached.1.split(separator: "\n").first?.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init)
        defer { if let device { _ = hdiutil(["detach", device, "-force"]) } }
        #expect(hdiutil(["info"]).1.contains(image.path))
        #expect(FolderIO.eject(mountPoint: mount.path, isNetwork: false) == .ejected)
        var gone = false
        for _ in 0..<50 where !gone {
            gone = !hdiutil(["info"]).1.contains(image.path)
            if !gone { Thread.sleep(forTimeInterval: 0.1) }
        }
        #expect(gone, "推出后映像还挂着（只推了 APFS 合成盘）")
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
