import Foundation
import Testing
@testable import Yilan

// v0.8 FolderIO：列子文件夹（SB-102 至 SB-105、SB-177）、出错的分类（SB-110，实验 X7）、探测位置（实验 X20、X21）、
// 建文件夹、排序（SB-13）、DiskQueues（做法 A5）

private func tempDir(_ label: String = "list") throws -> URL {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-\(label)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func mkdirs(_ base: URL, _ names: [String]) throws {
    for n in names { try FileManager.default.createDirectory(at: base.appendingPathComponent(n), withIntermediateDirectories: true) }
}

private func listedNames(_ url: URL) -> [String]? {
    guard case .listed(let folders) = FolderIO.listSubfolders(url) else { return nil }
    return folders.map(\.name)
}

/// 用代码造访达替身（实验 X21）
private func makeAlias(to target: URL, at alias: URL) throws {
    let data = try target.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
    try URL.writeBookmarkData(data, to: alias)
}

private func posix(_ code: Int32) -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }

@Suite("文件夹：列子文件夹")
struct FolderListingTests {
    @Test("只列真的文件夹：“.”开头的、系统标了隐藏的、.app、.photoslibrary、符号链接、替身、普通文件都不列（SB-102 至 SB-105）")
    func filters() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try mkdirs(dir, ["2026-01", ".Trash", "资源库", "某个包.app/Contents", "照片图库.photoslibrary", "真文件夹"])
        // 系统标了隐藏（UF_HIDDEN，像 ~/Library）
        #expect(chflags(dir.appendingPathComponent("资源库").path, UInt32(UF_HIDDEN)) == 0)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("链接"), withDestinationURL: dir.appendingPathComponent("真文件夹"))
        try makeAlias(to: dir.appendingPathComponent("真文件夹"), at: dir.appendingPathComponent("替身"))
        try Data("x".utf8).write(to: dir.appendingPathComponent("a.jpg"))
        #expect(listedNames(dir) == ["2026-01", "真文件夹"])
    }

    @Test("同一层按名字排：数字按大小、不分大小写，“2026.01”这类带点的名字也按整名比（SB-13、GO-12）")
    func sorting() throws {
        #expect(FolderIO.sortedNames(["10", "2", "b", "A", "2026.10", "2026.02", "2026.1"]) == ["2", "10", "2026.1", "2026.02", "2026.10", "A", "b"])
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try mkdirs(dir, ["IMG 10", "img 2", "Img 1"])
        #expect(listedNames(dir) == ["Img 1", "img 2", "IMG 10"])
    }

    @Test("带回文件编号（改名后靠它认出来，SB-127）")
    func fileIDs() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try mkdirs(dir, ["a"])
        guard case .listed(let folders) = FolderIO.listSubfolders(dir) else { Issue.record("没列出来"); return }
        var st = stat()
        #expect(lstat(dir.appendingPathComponent("a").path, &st) == 0)
        #expect(folders.first?.fileID == UInt64(st.st_ino))
    }

    @Test("读不了：不存在 → 找不到；没有权限 → 没有权限")
    func failures() throws {
        let dir = try tempDir()
        defer {
            chmod(dir.appendingPathComponent("锁").path, 0o755)
            try? FileManager.default.removeItem(at: dir)
        }
        #expect(FolderIO.listSubfolders(dir.appendingPathComponent("没有")) == .failed(.missing))
        try mkdirs(dir, ["锁/子"])
        chmod(dir.appendingPathComponent("锁").path, 0o000)
        #expect(FolderIO.listSubfolders(dir.appendingPathComponent("锁")) == .failed(.denied))
    }

    @Test("2,000 个子文件夹 1 秒内列完（SB-177）")
    func manyFolders() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try mkdirs(dir, (1...2000).map { "folder \($0)" })
        let start = Date()
        let names = listedNames(dir)
        #expect(Date().timeIntervalSince(start) < 1)
        #expect(names?.count == 2000)
        #expect(names?.prefix(3) == ["folder 1", "folder 2", "folder 3"])
    }
}

@Suite("文件夹：出错的分类")
struct FolderProblemTests {
    @Test("POSIX 错误码：没有权限、连不上、找不到、网络盘上的 EIO（SB-97、SB-110）")
    func posixCodes() {
        #expect(FolderIO.problem(for: posix(EPERM)) == .denied)
        #expect(FolderIO.problem(for: posix(EACCES)) == .denied)
        for code in [ETIMEDOUT, ENOTCONN, EHOSTDOWN, EHOSTUNREACH, ENETDOWN, ENETUNREACH, ESTALE, ENXIO] {
            #expect(FolderIO.problem(for: posix(code)) == .unreachable, "errno \(code)")
        }
        #expect(FolderIO.problem(for: posix(EIO), onNetworkVolume: true) == .unreachable)
        if case .other = FolderIO.problem(for: posix(EIO)) {} else { Issue.record("本机盘上的 EIO 应该算其他") }
        #expect(FolderIO.problem(for: posix(ENOENT)) == .missing)
        #expect(FolderIO.problem(for: posix(ENOTDIR)) == .missing)
        if case .other(let reason) = FolderIO.problem(for: posix(ENOSPC)) { #expect(!reason.isEmpty) } else { Issue.record("磁盘满应该算其他") }
    }

    @Test("包在别的错误里的也认得：NSCocoaErrorDomain 260 ← POSIX 2、NSOSStatusErrorDomain -43（实验 X7）")
    func wrapped() {
        let cocoa = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError, userInfo: [NSUnderlyingErrorKey: posix(ENOENT)])
        #expect(FolderIO.problem(for: cocoa) == .missing)
        let fnf = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError,
                          userInfo: [NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -43)])
        #expect(FolderIO.problem(for: fnf) == .missing)
        #expect(FolderIO.problem(for: NSError(domain: NSOSStatusErrorDomain, code: -43)) == .missing)
        let denied = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError, userInfo: [NSUnderlyingErrorKey: posix(EPERM)])
        #expect(FolderIO.problem(for: denied) == .denied)
        #expect(FolderIO.problem(for: NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError)) == .denied)
        let timeout = NSError(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError, userInfo: [NSUnderlyingErrorKey: posix(ETIMEDOUT)])
        #expect(FolderIO.problem(for: timeout) == .unreachable)
        // 真的读一个不存在的路径，两种写法都分成“找不到”
        let missing = URL(fileURLWithPath: "/tmp/yilan-没有-\(UUID().uuidString)")
        do { _ = try FileManager.default.contentsOfDirectory(atPath: missing.path) } catch { #expect(FolderIO.problem(for: error) == .missing) }
        do { _ = try FileManager.default.contentsOfDirectory(at: missing, includingPropertiesForKeys: nil) } catch {
            #expect(FolderIO.problem(for: error) == .missing)
        }
    }
}

@Suite("文件夹：探测位置、建文件夹")
struct FolderProbeTests {
    @Test("能写、区分大小写、已有的名字分成文件夹和文件（替身、符号链接都算文件）")
    func probe() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try mkdirs(dir, ["精修", "a"])
        try Data("x".utf8).write(to: dir.appendingPathComponent("说明.txt"))
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("链接"), withDestinationURL: dir.appendingPathComponent("a"))
        try makeAlias(to: dir.appendingPathComponent("a"), at: dir.appendingPathComponent("替身"))
        let p = FolderIO.probeLocation(dir)
        #expect(p.exists && p.isDirectory && p.writable && !p.volumeReadOnly && !p.isAlias && !p.isSymbolicLink)
        #expect(p.childFolders == ["精修", "a"])
        #expect(p.childFiles == ["说明.txt", "链接", "替身"])
        #expect(p.problem == nil)
    }

    @Test("替身和符号链接分得开：isAliasFileKey 对符号链接也是 true，先看 isSymbolicLink（实验 X21）")
    func aliasVersusLink() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try mkdirs(dir, ["a"])
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("链接"), withDestinationURL: dir.appendingPathComponent("a"))
        try makeAlias(to: dir.appendingPathComponent("a"), at: dir.appendingPathComponent("替身"))
        let link = FolderIO.probeLocation(dir.appendingPathComponent("链接"))
        #expect(link.isSymbolicLink && !link.isAlias && !link.isDirectory)
        let alias = FolderIO.probeLocation(dir.appendingPathComponent("替身"))
        #expect(alias.isAlias && !alias.isSymbolicLink && !alias.isDirectory)
    }

    @Test("没有写权限：只靠 access(W_OK) 认出来（实验 X20）；不存在：找不到")
    func notWritable() throws {
        let dir = try tempDir()
        defer {
            chmod(dir.path, 0o755)
            try? FileManager.default.removeItem(at: dir)
        }
        chmod(dir.path, 0o555)
        let p = FolderIO.probeLocation(dir)
        #expect(p.exists && !p.writable && !p.volumeReadOnly)
        #expect(FolderIO.probeLocation(dir.appendingPathComponent("没有")).problem == .missing)
        // “/”是只读的系统卷，access 认得出；卷的只读标志在这里不对，不靠它
        #expect(!FolderIO.probeLocation(URL(fileURLWithPath: "/")).writable)
    }

    @Test("建文件夹：成功带回文件编号；同名的已经在了不覆盖（分文件夹和文件）；没有权限；名字不合规不建（NF-22、NF-50、NF-51）")
    func create() throws {
        let dir = try tempDir()
        defer {
            chmod(dir.appendingPathComponent("锁").path, 0o755)
            try? FileManager.default.removeItem(at: dir)
        }
        let created = try FolderIO.createFolder(named: "精修", in: dir).get()
        #expect(created.url.lastPathComponent == "精修")
        var st = stat()
        #expect(lstat(created.url.path, &st) == 0 && UInt64(st.st_ino) == created.fileID && String(st.st_dev) == created.volumeID)
        // 已经在了：不覆盖、不合并
        try Data("x".utf8).write(to: created.url.appendingPathComponent("a.jpg"))
        #expect(FolderIO.createFolder(named: "精修", in: dir) == .failure(.alreadyExists(isDirectory: true)))
        #expect(FileManager.default.fileExists(atPath: created.url.appendingPathComponent("a.jpg").path))
        try Data("x".utf8).write(to: dir.appendingPathComponent("交付"))
        #expect(FolderIO.createFolder(named: "交付", in: dir) == .failure(.alreadyExists(isDirectory: false)))
        // 没有权限
        try mkdirs(dir, ["锁"])
        chmod(dir.appendingPathComponent("锁").path, 0o555)
        #expect(FolderIO.createFolder(named: "x", in: dir.appendingPathComponent("锁")) == .failure(.failed(.denied)))
        // 名字里有“/”：绝不建成两层
        if case .failure(.failed(.other)) = FolderIO.createFolder(named: "a/b", in: dir) {} else { Issue.record("带“/”的名字不该建") }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("a").path))
        if case .failure = FolderIO.createFolder(named: "", in: dir) {} else { Issue.record("空名字不该建") }
        // 上一级不在了
        #expect(FolderIO.createFolder(named: "x", in: dir.appendingPathComponent("没有")) == .failure(.failed(.missing)))
    }
}

@Suite("文件夹：读盘队")
struct DiskQueuesTests {
    @Test("按路径分段找所在的卷：“/Volumes/卡 1/DCIM”不归“/Volumes/卡”（实验 X9）")
    func queueKeys() {
        let q = DiskQueues(mountPoints: { ["/", "/Volumes/卡", "/Volumes/卡 1", "/Volumes/nas"] })
        #expect(q.queueKey(for: URL(fileURLWithPath: "/Volumes/卡 1/DCIM")) == "/Volumes/卡 1")
        #expect(q.queueKey(for: URL(fileURLWithPath: "/Volumes/卡/DCIM")) == "/Volumes/卡")
        #expect(q.queueKey(for: URL(fileURLWithPath: "/Volumes/卡")) == "/Volumes/卡")
        #expect(q.queueKey(for: URL(fileURLWithPath: "/Users/a/Pictures")) == "/")
    }

    @Test("一个卷卡住只卡它自己那条队：别的卷照常；同一条队最多同时 2 个")
    func isolation() async {
        let q = DiskQueues(mountPoints: { ["/", "/Volumes/nas"] })
        let gate = DispatchSemaphore(value: 0)
        let nas = URL(fileURLWithPath: "/Volumes/nas/a")
        // 占满 nas 的两个位置
        let stuck1 = Task { await q.run(for: nas) { gate.wait(); return 1 } }
        let stuck2 = Task { await q.run(for: nas) { gate.wait(); return 2 } }
        try? await Task.sleep(for: .milliseconds(100))
        // 第三个排在 nas 后面，用期限取：到期返回 nil
        let third = await q.run(for: nas, deadline: .milliseconds(200)) { 3 }
        #expect(third == nil)
        // 别的卷照常
        let local = await q.run(for: URL(fileURLWithPath: "/tmp")) { 42 }
        #expect(local == 42)
        gate.signal()
        gate.signal()
        gate.signal()
        let (a, b) = (await stuck1.value, await stuck2.value)
        #expect(a == 1 && b == 2)
        // 期限之内做完：拿到结果
        let quick = await q.run(for: nas, deadline: .seconds(5)) { 7 }
        #expect(quick == 7)
    }
}
