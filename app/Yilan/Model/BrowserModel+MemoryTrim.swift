import Darwin
import Foundation

// 换文件夹后放开上一个文件夹占的内存（实验 X12 的退路，技术方案第二部分第 5 节、第零部分 6.1）：
// 0.7 连换 20 个文件夹后内存是开始时的 2.1–2.6 倍，缩略图内存缓存只在系统内存紧张时才淘汰。
// 这一版换文件夹 2 秒后把不属于当前文件夹的缩略图从内存缓存里清掉（磁盘缓存不动，回去时很快读回来），
// 拍摄信息只留当前和上一个文件夹的（来回切两个文件夹时不用重读）。
extension BrowserModel {
    /// 换文件夹后等多久再清：连按换文件夹时只清最后停下的那一次
    static let memoryTrimDelay: Duration = .seconds(2)

    func scheduleMemoryTrim(for folder: URL, previous: URL?) {
        memoryTrimTask?.cancel()
        let current = folder.standardizedFileURL.path
        // 连换时上一个文件夹算“上一次清的时候留下的”：用真正停留过的那个
        let keepPrevious = previous?.standardizedFileURL.path
        memoryTrimTask = Task { [weak self] in
            try? await Task.sleep(for: Self.memoryTrimDelay)
            guard !Task.isCancelled, let self, self.folderURL?.standardizedFileURL.path == current else { return }
            Self.trimMemory(keepingFolder: current, previous: keepPrevious, memo: self.captureMemo)
        }
    }

    /// 缩略图只留当前文件夹的；拍摄信息留当前和上一个文件夹的
    static func trimMemory(keepingFolder current: String, previous: String?, memo: CaptureMemo) {
        ThumbnailStore.shared.retainOnly(folder: current)
        ThumbnailStore.large.retainOnly(folder: current)
        memo.retain(folders: [current] + (previous.map { [$0] } ?? []))
        // 清掉的缩略图释放后，空出来的内存页还留在进程里（实测 20 个文件夹后 malloc 碎片约 60%）：请系统收回空页。
        // 在后台做，不卡界面
        DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) }
    }
}
