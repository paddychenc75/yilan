import AppKit
import CryptoKit
import Foundation
import Testing
@testable import Yilan

// v0.8 常用文件夹送出的测试工具（FavoriteCheckTests、FavoriteCreateTests、FavoriteCopyTests、FavoriteCountTests 共用）。
// 会动文件的测试只在 /tmp 下现建的文件夹里做（素材是 MetaFixtures.sample 的副本）

enum FV {
    /// /tmp 下一个新的根文件夹
    static func root() throws -> URL {
        let dir = URL(fileURLWithPath: "/tmp/yilan-fv-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// root 下的文件夹（rel 可以多层），里面放样例的副本：[(新名字, 样例名)]
    @discardableResult
    static func folder(_ root: URL, _ rel: String, _ files: [(String, String)] = []) throws -> URL {
        let dir = root.appendingPathComponent(rel, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, source) in files {
            try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(source), to: dir.appendingPathComponent(name))
        }
        return dir
    }

    /// n 个 JPEG（aurora.jpg 的副本，名字 p01.jpg …）
    static func jpegs(_ n: Int, prefix: String = "p") -> [(String, String)] {
        (1...n).map { (String(format: "\(prefix)%02d.jpg", $0), "aurora.jpg") }
    }

    /// 收拾：先把权限、锁定都放开再删
    static func cleanup(_ root: URL) {
        let fm = FileManager.default
        _ = chmod(root.path, 0o755)
        if let walker = fm.enumerator(atPath: root.path) {
            for case let rel as String in walker {
                let path = root.appendingPathComponent(rel).path
                try? fm.setAttributes([.immutable: false], ofItemAtPath: path)
                var st = stat()
                if lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR { _ = chmod(path, 0o755) } else { _ = chmod(path, 0o644) }
            }
        }
        try? fm.removeItem(at: root)
    }

    static func exists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    /// 文件夹里不以“.”开头的名字，排好序
    static func listing(_ folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    /// 整棵树（含隐藏的）：相对路径 → 文件的内容摘要和修改时间（纳秒）、文件夹的修改时间、符号链接指到哪；“.”是 root 自己。
    /// 用来断言“磁盘上什么都没变”，文件夹自己的修改时间变了也算变了
    static func tree(_ root: URL) throws -> [String: String] {
        var result: [String: String] = [".": try describe(root)]
        if let walker = FileManager.default.enumerator(atPath: root.path) {
            for case let rel as String in walker {
                result[rel] = try describe(root.appendingPathComponent(rel))
            }
        }
        return result
    }

    private static func describe(_ url: URL) throws -> String {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return "missing" }
        let time = "\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)"
        switch st.st_mode & S_IFMT {
        case S_IFDIR: return "dir@\(time)"
        case S_IFLNK: return "link->" + ((try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) ?? "?")
        default:
            let data = try Data(contentsOf: url)
            return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + "@\(time)"
        }
    }

    /// ⌥1、⌥2、⌥3（n 从 0 数）
    static func optionDigit(_ n: Int) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option], timestamp: 0, windowNumber: 0, context: nil,
                                      characters: ["¡", "™", "£"][n], charactersIgnoringModifiers: "\(n + 1)",
                                      isARepeat: false, keyCode: [18, 19, 20][n]))
    }

    static func inside(_ name: String, _ mode: FavoriteFolder.Mode = .move) -> FavoriteFolder {
        FavoriteFolder(place: .inside, name: name, mode: mode)
    }

    static func beside(_ name: String, _ mode: FavoriteFolder.Mode = .move) -> FavoriteFolder {
        FavoriteFolder(place: .beside, name: name, mode: mode)
    }

    static func fixed(_ url: URL, _ mode: FavoriteFolder.Mode = .move) -> FavoriteFolder {
        var folder = FavoriteFolder(url: url)
        folder.mode = mode
        return folder
    }

    /// 打开 dir 的模型，常用文件夹设成 slots
    @MainActor
    static func model(_ dir: URL, _ slots: [FavoriteFolder], settings: AppSettings = T5.settings(), grid: Bool = false) throws -> BrowserModel {
        settings.favoriteFolders = slots
        let m = try T5.model(dir, settings: settings)
        if grid { m.setViewMode(.grid) }
        return m
    }

    /// 换到另一个文件夹（和打开文件夹的结果一样，绕过读盘的异步）
    @MainActor
    static func switchTo(_ m: BrowserModel, _ dir: URL) throws {
        let items = try FolderScanner.scan(folder: dir)
        m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: items.isEmpty ? nil : 0,
                                     sidecars: SidecarIndex.scan(folder: dir, media: items)))
    }

    /// 等这一次送完（出了提示条，没有在检查、没有在占用、没有在进行）
    @MainActor
    @discardableResult
    static func settle(_ m: BrowserModel) async -> Bool {
        await T5.waitFor {
            (m.toast != nil || m.batchReport != nil || m.itemListReport != nil || m.strandedAlert != nil)
                && !m.favoriteSending && !m.trashBusy && !m.batchRunning
        }
    }

    /// 关掉失败时的提示框（关了才能再送）
    @MainActor
    static func dismissReports(_ m: BrowserModel) {
        for _ in 0..<5 {
            m.dismissBatchReport(performAction: false)
            m.dismissItemListReport(performAction: false)
            m.dismissStrandedAlert()
        }
    }

    /// 不该有反应的情况：等一会儿
    @MainActor
    static func idle() async { try? await Task.sleep(for: .milliseconds(300)) }

    /// 文件夹里每个文件（不含子文件夹、隐藏文件）的内容摘要和修改时间：同 T5.snapshot，但跳过子文件夹
    static func snapshot(_ folder: URL) throws -> [String: String] {
        try tree(folder).filter { !$0.key.contains("/") && $0.key != "." && !$0.key.hasPrefix(".") && !$0.value.hasPrefix("dir@") }
    }

    /// 把文件的修改时间设成精确到纳秒（FileManager 的 Date 是浮点数，精度不够）
    static func setModified(_ url: URL, sec: Int, nsec: Int) throws {
        var times = [timespec(tv_sec: sec, tv_nsec: nsec), timespec(tv_sec: sec, tv_nsec: nsec)]
        let r = times.withUnsafeMutableBufferPointer { utimensat(AT_FDCWD, url.path, $0.baseAddress, 0) }
        try #require(r == 0)
    }

    static func modified(_ url: URL) -> (sec: Int, nsec: Int) {
        var st = stat()
        _ = lstat(url.path, &st)
        return (st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec)
    }

    /// 看磁盘的探针：在真的上面改几样（卷只读、是盘的最上层、连不上）
    static func look(_ tweak: @escaping @Sendable (URL, inout FavoritePathFacts) -> Void) -> FavoriteFolders.Look {
        FavoriteFolders.Look(facts: { url in
            var facts = FavoriteFolders.liveFacts(url)
            tweak(url, &facts)
            return facts
        })
    }

    static func same(_ a: URL, _ b: URL) -> Bool { a.standardizedFileURL.path == b.standardizedFileURL.path }
}

/// 线程安全的计数（看探针被调了几次）
final class FVCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func add() { lock.lock(); value += 1; lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}

/// 线程安全的开关（慢的假函数做完了没有）
final class FVFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// 线程安全的一格（后台的假函数记下当时看到的东西，v0.8 RV-09）
final class FVBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
