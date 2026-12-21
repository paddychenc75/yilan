import Foundation
import os

// 文件夹给人看的名字（SB-221、SB-222，2026-12-15 验收时补）：和访达一样，系统文件夹写系统本地化的名字
// （中文界面“桌面”“图片”“应用程序”，英文界面 Desktop、Pictures、Applications），盘的根写卷名（“/”写“Macintosh HD”）。
// 只用于显示和同一层里的排序；路径、改名、新建文件夹的重名检查、送到常用文件夹时认目标一律用真实文件名。
//
// 为什么不直接取 URLResourceValues.localizedName / FileManager.displayName：它们要去读那个文件夹里面的“.localized”
// （2026-12-15 用 sandbox-exec 挡住文件夹里面的读取实测：挡住后返回英文名），对“桌面”“文稿”“下载”这类受保护位置
// 就是碰了里面的东西，会弹“想访问桌面文件夹”的系统授权框（SB-91、SB-92 不许）。系统认的那几个文件夹是固定的，
// 名字取自系统自己的翻译表（/System/Library/CoreServices/SystemFolderLocalizations，访达和 displayName 用的同一张表），
// 语言跟一览界面的语言走（和 displayName 一样），结果和 displayName 一字不差（FolderDisplayNameTests 对照过）。

enum FolderDisplayName {
    /// 个人文件夹里系统建的文件夹（里面都有“.localized”）：相对个人文件夹的路径
    static let homeFolders: [String] = [
        "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Library", "Applications", "Public/Drop Box",
    ]
    /// 启动盘上系统的文件夹
    static let systemFolders: [String] = [
        "/Applications", "/Applications/Utilities", "/Library", "/System", "/System/Library", "/System/Applications",
        "/System/Applications/Utilities", "/Users", "/Users/Shared",
    ]

    /// 显示的名字。path 是任意写法的绝对路径；home 是个人文件夹（测试里换成临时目录）
    /// volumes：挂载点 → 卷名；nil 用边栏列出的那一份（setVolumeNames），测试里直接给
    static func name(ofPath path: String, home: String = NSHomeDirectory(), volumes: [String: String]? = nil) -> String {
        let p = VolumeTable.normalized(path)
        if let volume = volumes.map({ $0[p].flatMap { $0.isEmpty ? nil : $0 } }) ?? volumeName(p) { return volume }
        if let key = systemKey(p, home: home), let localized = table[key] { return localized }
        return p == "/" ? "/" : (p as NSString).lastPathComponent
    }

    static func name(of url: URL, home: String = NSHomeDirectory()) -> String {
        name(ofPath: url.standardizedFileURL.path, home: home)
    }

    /// 同一层里的先后（SB-13、GO-12，和访达一样按显示的名字排）：数字按大小、不分大小写；显示的名字一样时再比真名，保证稳定
    static func less(_ a: String, _ b: String, home: String = NSHomeDirectory()) -> Bool {
        let na = name(ofPath: a, home: home), nb = name(ofPath: b, home: home)
        let r = na.localizedStandardCompare(nb)
        if r != .orderedSame { return r == .orderedAscending }
        return FolderIO.nameLess((a as NSString).lastPathComponent, (b as NSString).lastPathComponent)
    }

    /// 一组路径按 less 排（先把显示的名字算好再排，不在每次比较时重算）
    static func sorted(_ paths: [String], home: String = NSHomeDirectory()) -> [String] {
        paths.map { (path: $0, name: name(ofPath: $0, home: home)) }
            .sorted { a, b in
                let r = a.name.localizedStandardCompare(b.name)
                if r != .orderedSame { return r == .orderedAscending }
                return FolderIO.nameLess((a.path as NSString).lastPathComponent, (b.path as NSString).lastPathComponent)
            }
            .map(\.path)
    }

    /// 是系统认的文件夹时，返回它在翻译表里的键（就是英文原名）；不是返回 nil。只看路径文字，不碰盘
    static func systemKey(_ path: String, home: String) -> String? {
        let p = VolumeTable.normalized(path)
        let h = VolumeTable.normalized(home)
        if p.hasPrefix(h + "/") {
            let rest = String(p.dropFirst(h.count + 1))
            if homeFolders.contains(rest) { return (rest as NSString).lastPathComponent }
        }
        if systemFolders.contains(p) { return (p as NSString).lastPathComponent }
        return nil
    }

    // MARK: 卷名

    private static let knownVolumes = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    /// 边栏列出卷后告诉这里（挂载点 → 卷名，含启动盘“/”）。只记，不碰盘
    static func setVolumeNames(_ names: [String: String]) {
        let normalized = Dictionary(names.map { (VolumeTable.normalized($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
        knownVolumes.withLock { $0 = normalized }
    }

    /// 盘的根（挂载点）的名字（SB-222）。“/”还没列过卷时问一次系统（启动盘，不受保护，不会卡）
    static func volumeName(_ normalizedPath: String) -> String? {
        if let known = knownVolumes.withLock({ $0[normalizedPath] }), !known.isEmpty { return known }
        return normalizedPath == "/" ? bootVolumeName : nil
    }

    /// 启动盘的卷名（问系统“/”，只问一次）。边栏卷还没列过时“位置”第一行用它（SB-248）
    static let bootVolumeName: String = {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeLocalizedNameKey, .volumeNameKey])
        return [v?.volumeLocalizedName, v?.volumeName].compactMap { $0 }.first { !$0.isEmpty } ?? "Macintosh HD"
    }()

    // MARK: 系统的翻译表

    /// 系统文件夹的翻译表：按一览界面现在的语言挑（Bundle.main.preferredLocalizations，和 FileManager.displayName 一样）
    static let table: [String: String] = loadTable(preferences: Bundle.main.preferredLocalizations)

    static func loadTable(preferences: [String]) -> [String: String] {
        guard let bundle = Bundle(path: "/System/Library/CoreServices/SystemFolderLocalizations") else { return [:] }
        let picked = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: preferences).first
        guard let path = bundle.path(forResource: "SystemFolderLocalizations", ofType: "strings", inDirectory: nil, forLocalization: picked),
              let dict = NSDictionary(contentsOfFile: path) as? [String: String] else { return [:] }
        return dict
    }
}
