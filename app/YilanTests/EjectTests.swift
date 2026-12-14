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

    init(_ outcomes: [EjectOutcome]) { self.outcomes = outcomes }

    var ejector: VolumeEjector {
        VolumeEjector(eject: { mountPoint, _ in
            var stopped = false
            if let probe = self.probe { stopped = DispatchQueue.main.sync { MainActor.assumeIsolated { probe() } } }
            return self.lock.withLock {
                self.calls.append(mountPoint)
                self.stageStoppedAtCall.append(stopped)
                return self.outcomes.count > 1 ? self.outcomes.removeFirst() : (self.outcomes.first ?? .ejected)
            }
        })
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
        let rows = s.tree.rows().filter { if case .folder(let id) = $0.kind { id.root.kind == .volume } else { false } }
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
}
