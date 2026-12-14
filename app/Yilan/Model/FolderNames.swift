import Foundation

// 桩（第三部分先写，第二部分交付 `FolderName` 后整个文件以第二部分的为准）。
// 签名照技术方案第零部分共享接口表 1.2：`FolderName.problem(_:existing:caseSensitive:)`。
// 第三部分只用「有没有问题」，不看具体是哪一种，所以第二部分换掉 Problem 的各种情况也不影响常用文件夹。

/// 文件夹名字的检查（FT21、NF-10 至 NF-17；常用文件夹的名字共用，FV-27）
enum FolderName {
    enum Problem: Equatable, Sendable {
        /// 空的或只有空格（NF-14）
        case empty
        /// 有半角「/」或「:」（NF-11）
        case slashOrColon
        /// 以「.」开头（NF-15）
        case leadingDot
        /// UTF-8 超过 255 个字节（NF-16）
        case tooLong
        /// 和这里已有的重名（NF-12、NF-13）
        case exists
    }

    /// 纯函数：先去掉首尾空格（NF-17）再检查；existing 是这里已有的名字，比较前做 Unicode 规范化，不区分大小写的盘再忽略大小写
    static func problem(_ raw: String, existing: Set<String> = [], caseSensitive: Bool = false) -> Problem? {
        let name = raw.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return .empty }
        if name.contains("/") || name.contains(":") { return .slashOrColon }
        if name.hasPrefix(".") { return .leadingDot }
        if name.utf8.count > 255 { return .tooLong }
        func key(_ s: String) -> String {
            let n = s.precomposedStringWithCanonicalMapping
            return caseSensitive ? n : n.lowercased()
        }
        if !existing.isEmpty, Set(existing.map(key)).contains(key(name)) { return .exists }
        return nil
    }
}
