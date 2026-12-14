import Foundation

/// 新建文件夹的名字检查（纯函数，NF-10 至 NF-17、NF-48、NF-49）。第三部分常用文件夹的名字规则共用（FV）
enum FolderName {
    /// 名字的问题；nil = 没问题
    enum Problem: Equatable, Sendable {
        /// 空的或只有空格：不说明，不能点（NF-14）
        case empty
        /// 含半角“/”或“:”（NF-11）；全角“：”、“\”、表情允许（NF-48）
        case invalidCharacter
        /// 以“.”开头：会被隐藏（NF-15）
        case leadingDot
        /// UTF-8 超过 255 个字节（NF-16）
        case tooLong
        /// 和这里已有的文件夹重名（NF-12）
        case duplicateFolder
        /// 和这里已有的文件重名（NF-13）
        case duplicateFile
    }

    /// 文件名最多多少字节（APFS、HFS+ 的上限）
    static let maxBytes = 255

    /// 去掉首尾的空格（NF-17）：建的时候、检查重名时都按去掉后的算
    static func trimmed(_ raw: String) -> String { raw.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 名字的问题。existing：这里已有的文件夹名；existingFiles：这里已有的文件名（替身、符号链接都算文件）。
    /// 重名按这个盘自己的规则：两边先做 Unicode 规范化（APFS 不分 NFC / NFD），不区分大小写的盘再忽略大小写（NF-12、NF-49）
    static func problem(_ raw: String, existing: Set<String> = [], existingFiles: Set<String> = [],
                        caseSensitive: Bool = false) -> Problem? {
        let name = trimmed(raw)
        if name.isEmpty { return .empty }
        if name.contains("/") || name.contains(":") { return .invalidCharacter }
        if name.hasPrefix(".") { return .leadingDot }
        if name.utf8.count > maxBytes { return .tooLong }
        if existing.contains(where: { sameName($0, name, caseSensitive: caseSensitive) }) { return .duplicateFolder }
        if existingFiles.contains(where: { sameName($0, name, caseSensitive: caseSensitive) }) { return .duplicateFile }
        return nil
    }

    /// 两个名字在这个盘上算不算同一个
    static func sameName(_ a: String, _ b: String, caseSensitive: Bool) -> Bool {
        let na = a.precomposedStringWithCanonicalMapping, nb = b.precomposedStringWithCanonicalMapping
        if caseSensitive { return na == nb }
        return na.compare(nb, options: [.caseInsensitive], range: nil, locale: nil) == .orderedSame
    }

    /// 对话框里名字的默认值（NF-T04）
    static var baseName: String { String(localized: "未命名文件夹", comment: "新建文件夹对话框里名字的默认值（NF-T04）") }

    /// 默认名字（NF-08、NF-09）：这里没有“未命名文件夹”就用它，有了就“未命名文件夹 2”，再有就 3、4……（和访达一样）。
    /// existing：这里已有的全部名字（文件夹和文件）
    static func defaultName(existing: Set<String>, caseSensitive: Bool = false) -> String {
        let base = baseName
        func taken(_ name: String) -> Bool { existing.contains { sameName($0, name, caseSensitive: caseSensitive) } }
        if !taken(base) { return base }
        var n = 2
        while taken("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
}
