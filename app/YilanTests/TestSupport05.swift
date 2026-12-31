import AppKit
import CryptoKit
import Foundation
import Testing
@testable import Yilan

/// v0.5 测试的公共工具
enum T5 {
    /// 界面上应当出现的字：按测试正在用的语言取中文或英文。写成字面量，两种语言的文案都核对得到（0.9.1 B5）
    static func ui(_ zh: String, _ en: String) -> String {
        Bundle.main.preferredLocalizations.first == "zh-Hans" ? zh : en
    }

    /// 一份独立的偏好存储，三个合成开关显式关掉：0.6 的测试按 0.6 的行为跑（不合成）。
    /// 合成开关默认是开（PR-36），v0.7 合成相关的测试自己把开关打开（pairSettings）。技术方案第四部分 3.20
    static func suite() -> (defaults: UserDefaults, name: String) {
        let s = emptySuite()
        pairingOff(s.defaults)
        return s
    }

    /// 一份什么都没存过的偏好存储：看新用户默认值时用（合成开关按 register(defaults:) 的默认值，是开）
    static func emptySuite() -> (defaults: UserDefaults, name: String) {
        let name = "yilan-v05-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return (d, name)
    }

    /// 在偏好里把三个合成开关存成关（各测试文件自建的偏好存储也调它）
    static func pairingOff(_ d: UserDefaults) {
        d.set(false, forKey: AppSettings.Key.pairRawJPEG)
        d.set(false, forKey: AppSettings.Key.pairLivePhoto)
        d.set(false, forKey: AppSettings.Key.moveCompanions)
    }

    @MainActor
    static func settings() -> AppSettings { AppSettings(defaults: suite().defaults) }

    /// 在临时目录的样例副本上建一个模型
    @MainActor
    static func model(_ folder: URL, initial: Int? = 0, settings: AppSettings? = nil) throws -> BrowserModel {
        let model = BrowserModel(settings: settings ?? self.settings(), recents: RecentFolders(defaults: suite().defaults))
        let items = try FolderScanner.scan(folder: folder)
        model.apply(FolderScanner.Result(folder: folder, items: items, initialIndex: items.isEmpty ? nil : initial,
                                         sidecars: SidecarIndex.scan(folder: folder, media: items)))
        return model
    }

    static func key(_ keyCode: UInt16, _ chars: String = "", _ mods: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0,
                                      context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                      isARepeat: false, keyCode: keyCode))
    }

    /// 等到条件成立（最多 5 秒）
    @MainActor
    @discardableResult
    static func waitFor(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<250 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// 文件夹里每个文件的内容摘要和修改时间：用来断言「没被动过」
    static func snapshot(_ folder: URL) throws -> [String: String] {
        var result: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() where !name.hasPrefix(".") {
            let url = folder.appendingPathComponent(name)
            let data = try Data(contentsOf: url)
            let mtime = (try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            result[name] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() + "@\(mtime)"
        }
        return result
    }

    static let digitKeyCodes: [Int: UInt16] = [0: 29, 1: 18, 2: 19, 3: 20, 4: 21, 5: 23]
}

// MARK: - 源码扫描（v0.6 起；v0.7 从 SimpleModeTableTests 搬来，NoSimpleModeTests 等用）

extension T5 {
    /// 源码目录：scripts/run-tests.sh 把 app/Yilan 镜像到 /tmp（测试宿主读「桌面」要等系统授权）
    static var sourceRoot: URL {
        ProcessInfo.processInfo.environment["YILAN_SOURCE_DIR"].map(URL.init(fileURLWithPath:))
            ?? MetaFixtures.appDir.appendingPathComponent("Yilan")
    }

    /// app/Yilan 下全部 .swift 文件：相对路径和逐行内容，按路径排序
    static func sources() throws -> [(path: String, lines: [String])] {
        let root = sourceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let walker = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var result: [(String, [String])] = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            let path = String(url.standardizedFileURL.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
            result.append((path, try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")))
        }
        return result.sorted { $0.0 < $1.0 }
    }
}
