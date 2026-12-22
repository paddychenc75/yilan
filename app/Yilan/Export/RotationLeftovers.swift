import Darwin
import Foundation

/// 0.8.0 及以前“保存旋转”给撤销留的原文件副本，放在 ~/Library/Caches/com.yilan.viewer/rotation-undo/<进程号>/。
/// v0.8.1 去掉了保存旋转，不再产生新的；没正常退出时留下的，启动时照旧清掉（RE5）
enum RotationLeftovers {
    static let root: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("com.yilan.viewer/rotation-undo", isDirectory: true)

    /// 启动时：删掉已经不在运行的一览留下的副本（崩溃、强制退出）
    static func removeStale(root: URL = root) {
        guard let dirs = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return }
        for name in dirs {
            guard let pid = Int32(name) else {
                try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
                continue
            }
            if pid != getpid(), kill(pid, 0) != 0, errno == ESRCH {
                try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
            }
        }
    }
}
