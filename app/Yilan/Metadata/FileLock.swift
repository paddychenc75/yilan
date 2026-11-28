import Foundation

// 文件的「已锁定」（访达「显示简介」里的「已锁定」，文件的用户不可改标志 uchg，v0.6 LK）。
// 一览这一版在任何情况下都不解除、不设置用户文件的锁定（PRD 第 6 节「保护标记缩小范围」）。
// 唯一会改锁定的地方是「复制到文件夹」时一览自己刚建的临时副本（见 BatchTransfer.place），从不碰原文件
enum FileLock {
    /// 文件是不是已锁定。只看文件自己的锁定标志：只读权限、只读磁盘、不可写的文件夹都不算（LK1-01）。不跟随符号链接
    static func isLocked(_ url: URL) -> Bool {
        var info = stat()
        let status = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return lstat(path, &info)
        }
        return status == 0 && (info.st_flags & UInt32(UF_IMMUTABLE)) != 0
    }

    /// 一批文件里已锁定的（后台调用）
    static func lockedAmong(_ urls: [URL]) -> Set<URL> {
        Set(urls.filter(isLocked))
    }

    /// 只给一览自己新建的文件用（复制时的临时副本）：设或清锁定标志
    static func setLocked(_ locked: Bool, ownFile url: URL) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw POSIXError(.ENOENT) }
        var flags = info.st_flags
        if locked { flags |= UInt32(UF_IMMUTABLE) } else { flags &= ~UInt32(UF_IMMUTABLE) }
        guard lchflags(url.path, flags) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPERM) }
    }
}
