import AppKit

// 推出存储卡、移动硬盘、网络盘（FT11，尽量做；技术方案第二部分做法 A6，SB-151 至 SB-158、SB-167、SB-193、DR-37；实验 X15）。
// 点“位置”里的推出按钮或右键菜单的“推出”都走 ejectVolume。推出前停下一览自己对这个盘的监视和大图，推不出去时恢复。

/// 推出怎么做（测试里换成假的）。在 DiskQueues 的系统队上调
struct VolumeEjector: Sendable {
    var eject: @Sendable (_ mountPoint: String, _ isNetwork: Bool) -> EjectOutcome = { FolderIO.eject(mountPoint: $0, isNetwork: $1) }
    /// 推出这个卷会一起卸下的已挂载卷，含它自己（v0.8 RV-03：同一块盘、同一个 APFS 容器）
    var group: @Sendable (_ mountPoint: String, _ isNetwork: Bool) -> [String] = { FolderIO.ejectGroup(mountPoint: $0, isNetwork: $1) }

    static let live = VolumeEjector()
}

extension BrowserModel {
    /// 推出“位置”里的这个盘（SB-153）。不能推（不是可推出的盘、正在推）时什么都不做。
    /// 同一块盘（或同一个 APFS 容器）上的已挂载卷会一起卸下，当成一组看（v0.8 RV-03）：组在系统队上查
    func ejectVolume(_ mountPoint: String) {
        guard frameRequest == nil, BuildFeature.eject.isBuilt,
              let volume = sidebar.volumes.first(where: { $0.mountPoint == mountPoint }), volume.ejectable,
              !ejectingVolumes.contains(mountPoint) else { return }
        // 点的这个卷自己正在拷：不用等查组，当场拒绝
        if transferRunning(on: [mountPoint]) {
            showToast(symbol: "exclamationmark.triangle", text: Self.ejectCopyingText(volume.name), tone: .warning, solid: true, duration: 4)
            return
        }
        ejectingVolumes.insert(mountPoint)
        let ejector = volumeEjector
        let retryDelay = ejectRetryDelay
        let isNetwork = volume.isNetwork
        Task {
            var group = await DiskQueues.shared.runSystem { ejector.group(mountPoint, isNetwork) }
            if !group.contains(mountPoint) { group.append(mountPoint) }
            // 刚打在这些盘上的星还没写完：写完再推，不然盘走了星级就丢了；可以取消（0.9.1 B2）
            let mounts = group
            // 每 10 毫秒看一次，在不在这组盘上每个文件夹只算一次：几千张没写完时不占住界面（0.9.1 B2 第三次审核）
            var onGroup: [String: Bool] = [:]
            let written = await waitForRatingWrites { [self] in
                unwrittenRatingFiles.filter { file in
                    let folder = (file.path as NSString).deletingLastPathComponent
                    if let known = onGroup[folder] { return known }
                    let found = VolumeTable.mountPoint(for: file.standardizedFileURL.path, in: mounts) != nil
                    onGroup[folder] = found
                    return found
                }.map { [$0] }
            }
            guard written else {
                ejectingVolumes.remove(mountPoint)
                return
            }
            // 一览自己正在往组里任一个卷上拷、或从它上面拷：不推，拷贝照常继续（SB-156、DR-37）
            if transferRunning(on: group) {
                ejectingVolumes.remove(mountPoint)
                showToast(symbol: "exclamationmark.triangle", text: Self.ejectCopyingText(volume.name), tone: .warning, solid: true, duration: 4)
                return
            }
            // 停下一览自己对这组盘的使用（SB-153）：当前文件夹的监视、大图（视频、实况、解码）。边栏只有一层，不读、不监视任何层
            // （v0.8 第六部分），没有要停的。O_EVTONLY 的监视本来就不挡推出（实验 X15），照规格先停、推不出去再恢复
            let here = currentFolderIsOn(group)
            if here {
                stopWatching()
                suspendStage()
            }
            var outcome = await DiskQueues.shared.runSystem { ejector.eject(mountPoint, isNetwork) }
            // 自己刚停掉了视频、解码：系统关文件要一点时间（实验 X15），等一下再试一次
            if outcome == .busy, here {
                try? await Task.sleep(for: retryDelay)
                outcome = await DiskQueues.shared.runSystem { ejector.eject(mountPoint, isNetwork) }
            }
            ejectingVolumes.remove(mountPoint)
            ejectFinished(volume, group: group, outcome: outcome, wasCurrent: here)
        }
    }

    /// 这几个卷上有没有一览自己的拷贝或移动在进行（SB-156）
    private func transferRunning(on mountPoints: [String]) -> Bool {
        mountPoints.contains { activeTransferVolumes[VolumeTable.normalized($0), default: 0] > 0 }
    }

    /// 当前文件夹在不在这几个卷上
    private func currentFolderIsOn(_ mountPoints: [String]) -> Bool {
        folderURL.map { VolumeTable.mountPoint(for: $0.standardizedFileURL.path, in: mountPoints) != nil } ?? false
    }

    private func ejectFinished(_ volume: VolumeInfo, group: [String], outcome: EjectOutcome, wasCurrent: Bool) {
        switch outcome {
        case .ejected:
            // 推出成功：组里每个盘都从“位置”里消失，不出提示条（SB-154）；正在看组里任一个盘上的：回到欢迎页，不弹报错框（SB-155）
            for mount in group { sidebar.volumeEjected(mount) }
            if currentFolderIsOn(group) { closeFolder() }
        case .busy, .failed:
            // 推不出去：恢复监视、重新显示正在看的那一张（SB-153、SB-157）
            if wasCurrent, currentFolderIsOn(group), let folder = folderURL {
                startWatching(folder)
                if !isGrid { resumeStage() }
            }
            let text = if case .failed(let reason) = outcome { Self.ejectFailedText(volume.name, reason: reason) } else { Self.ejectBusyText(volume.name) }
            showToast(symbol: "exclamationmark.triangle", text: text, tone: .warning, solid: true, duration: 4)
        }
    }

    // MARK: 拷贝、移动涉及的卷（SB-156）

    /// 这些路径所在的卷（“位置”里的盘的挂载点；启动盘上的不算，它推不出）
    func transferVolumes(_ urls: [URL]) -> Set<String> {
        let mounts = sidebar.volumes.map(\.mountPoint)
        return Set(urls.compactMap { VolumeTable.mountPoint(for: $0.standardizedFileURL.path, in: mounts) })
    }

    /// 开始拷贝 / 移动：记下涉及的卷
    func beginTransferVolumes(_ volumes: Set<String>) {
        for v in volumes { activeTransferVolumes[v, default: 0] += 1 }
    }

    /// 拷贝 / 移动结束：清掉
    func endTransferVolumes(_ volumes: Set<String>) {
        for v in volumes {
            let n = activeTransferVolumes[v, default: 0] - 1
            activeTransferVolumes[v] = n > 0 ? n : nil
        }
    }

    // MARK: 文字（SB-T18 至 SB-T21、SB-T28）

    /// 推出按钮的悬停提示、读屏（SB-T18），右键菜单的“推出”（SB-T28）
    nonisolated static func ejectTitle(_ name: String) -> String {
        String(localized: "推出“\(name)”", comment: "边栏推出按钮的悬停提示和读屏（SB-T18）、右键菜单的推出（SB-T28）；%@ 是盘名")
    }

    /// 正在拷贝或移动，推不出去（SB-T19）
    nonisolated static func ejectCopyingText(_ name: String) -> String {
        String(localized: "“\(name)”正在拷贝文件，拷完才能推出", comment: "警告条：盘上正在拷贝或移动文件，推不出去（SB-T19）；%@ 是盘名")
    }

    /// 被别的应用占着（SB-T20）
    nonisolated static func ejectBusyText(_ name: String) -> String {
        String(localized: "“\(name)”正被其他应用使用，现在推不出去", comment: "警告条：盘被别的应用占着，推不出去（SB-T20）；%@ 是盘名")
    }

    /// 系统给的其他原因（SB-T21）
    nonisolated static func ejectFailedText(_ name: String, reason: String) -> String {
        String(localized: "现在推不出去“\(name)”：\(reason)", comment: "警告条：推不出去，系统给的其他原因（SB-T21）；盘名、系统给的原因")
    }
}
