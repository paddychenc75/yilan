import Foundation

// 写访达标签（v0.6 TG2、TG3、TG5、TG7、TG8；PRD 第 6 节「标签怎么写进文件」：负责人选 A）。
// 直接写 com.apple.metadata:_kMDItemUserTags 这一项属性，不用系统的标签接口（它写不出可靠的颜色，还会改掉文件上已有的外来标签）。
// 安全规则：
// 1. 只动这一项属性；照片内容、修改时间、其他扩展属性都不碰（setxattr 不改内容和修改时间）。
// 2. 先读出现有条目，只增删这一次的那一个标签，其余条目原样保留（名字、颜色号、顺序都不变，数组里不认识的项也原样留着）。
// 3. 全部去掉后移除这一项属性，不写空数组。
// 4. 写完立刻读回核对；不对就把写之前的原始字节原样写回，报「核对不一致」。
// 5. 看不懂的属性不改；FAT / exFAT 卷不写；系统拒绝（锁定、只读、没权限）按失败处理，不解锁、不重试。
// 6. FinderInfo 里的旧式颜色位不动（访达按属性里的颜色号显示，实验 T1；要不要同步待虚拟机确认）

/// 对一个文件的标签做的一次改动
enum TagEdit: Equatable, Sendable {
    /// 打上一个标签：raw 是要写进去的条目（「名字\n颜色号」）。文件上已有同一个标签（颜色按颜色号，无色按名字）时什么都不做
    case add(raw: String, key: TagKey)
    /// 去掉这个标签（颜色按颜色号认，同一颜色的条目全部去掉）
    case remove(TagKey)
    /// 去掉全部标签
    case clear
    /// 撤销用：把这些条目插回原来的位置（位置超出时放到最后），已经有同一个标签的跳过
    case reinsert([RemovedEntry])
}

/// 去掉的一个条目：原来的位置和原样的内容
struct RemovedEntry: Equatable, Sendable {
    let index: Int
    let raw: String
}

/// 一次写成功的结果（撤销用）
struct TagWriteResult: Equatable, Sendable {
    let url: URL
    /// 这次真的打上的条目（nil = 本来就有，没改）
    let added: String?
    /// 这次去掉的条目
    let removed: [RemovedEntry]
    /// 写之后文件上的标签
    let tags: [FinderTag]

    var changed: Bool { added != nil || !removed.isEmpty }
}

enum TagWriteError: Error, Equatable, Sendable {
    /// 文件已经不在原处（TX-W05）
    case vanished
    /// FAT / exFAT 卷：不写（TG7-02，TX-G13）
    case unsupportedVolume
    /// 文件上已有的标签属性看不懂：不改，免得覆盖掉（TX-G21）
    case unreadable
    /// 系统拒绝（只读位置、没有权限、锁定、磁盘不支持，TG7-01，TX-G13）
    case refused(Int32)
    /// 写完读回和应该写的不一致，已恢复成写之前的样子（TX-G22）
    case mismatch
}

enum FinderTagWriter {
    /// 这个位置能不能写标签：FAT / exFAT（相机存储卡常用）不写，会在卡上生成「._」隐藏文件（实验 T7）。
    /// 用 statfs 的文件系统类型名判断，不能用 volumeSupports… 或 pathconf（两种卷上都说支持）
    static func volumeAllowsTags(_ url: URL) -> Bool {
        var info = statfs()
        let target = FileManager.default.fileExists(atPath: url.path) ? url : url.deletingLastPathComponent()
        guard statfs(target.path, &info) == 0 else { return true }
        let name = withUnsafeBytes(of: info.f_fstypename) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }.lowercased()
        return !["msdos", "exfat"].contains(name)
    }

    /// 一个条目的标签：颜色按颜色号，无色按名字
    static func key(ofEntry raw: String) -> TagKey? { FinderTags.parseEntry(raw)?.key }

    /// 新打上的条目怎么写：颜色标签「名字\n颜色号」；无色标签「名字\n0」（系统写无色标签就是这样，实验 T2）
    static func entry(name: String, color: TagColor?) -> String { "\(name)\n\(color?.rawValue ?? 0)" }

    /// 改一个文件的标签。同步函数，后台调用
    static func apply(_ edit: TagEdit, to url: URL) throws -> TagWriteResult {
        guard FileManager.default.fileExists(atPath: url.path) else { throw TagWriteError.vanished }
        guard volumeAllowsTags(url) else { throw TagWriteError.unsupportedVolume }
        let original = FinderTags.attribute(url)
        var array: [Any] = []
        if let original {
            guard let plist = try? PropertyListSerialization.propertyList(from: original, options: [], format: nil),
                  let list = plist as? [Any] else { throw TagWriteError.unreadable }
            array = list
        }
        let keys: [TagKey?] = array.map { ($0 as? String).flatMap(key(ofEntry:)) }
        var added: String?
        var removed: [RemovedEntry] = []
        switch edit {
        case .add(let raw, let k):
            guard !keys.contains(k) else { return result(url, nil, [], array) }
            array.append(raw)
            added = raw
        case .remove(let k):
            for (i, entryKey) in keys.enumerated().reversed() where entryKey == k {
                if let raw = array[i] as? String { removed.insert(RemovedEntry(index: i, raw: raw), at: 0) }
                array.remove(at: i)
            }
            guard !removed.isEmpty else { return result(url, nil, [], array) }
        case .clear:
            // 只去掉标签条目；数组里不是字符串的项（看不懂的）原样留着
            for (i, item) in array.enumerated().reversed() {
                guard let raw = item as? String, keys[i] != nil else { continue }
                removed.insert(RemovedEntry(index: i, raw: raw), at: 0)
                array.remove(at: i)
            }
            guard !removed.isEmpty else { return result(url, nil, [], array) }
        case .reinsert(let entries):
            var present = Set(keys.compactMap { $0 })
            var reinserted: [String] = []
            for entry in entries.sorted(by: { $0.index < $1.index }) {
                guard let k = key(ofEntry: entry.raw), present.insert(k).inserted else { continue }
                array.insert(entry.raw, at: min(entry.index, array.count))
                reinserted.append(entry.raw)
            }
            guard !reinserted.isEmpty else { return result(url, nil, [], array) }
            added = reinserted.joined(separator: "\u{1}")
        }
        try write(array, to: url, original: original)
        return result(url, added, removed, array)
    }

    private static func result(_ url: URL, _ added: String?, _ removed: [RemovedEntry], _ array: [Any]) -> TagWriteResult {
        TagWriteResult(url: url, added: added, removed: removed, tags: array.compactMap { ($0 as? String).flatMap(FinderTags.parseEntry) })
    }

    /// 写回数组（空了就移除这一项），读回核对；不对就恢复原来的字节
    static func write(_ array: [Any], to url: URL, original: Data?) throws {
        let data: Data? = array.isEmpty ? nil : try PropertyListSerialization.data(fromPropertyList: array, format: .binary, options: 0)
        try setRaw(data, on: url)
        let back = FinderTags.attribute(url)
        let expected = data.flatMap { try? PropertyListSerialization.propertyList(from: $0, options: [], format: nil) } as? [Any]
        let actual = back.flatMap { try? PropertyListSerialization.propertyList(from: $0, options: [], format: nil) } as? [Any]
        let same = (expected == nil && back == nil)
            || (expected.map { NSArray(array: $0) } == actual.map { NSArray(array: $0) } && back != nil)
        guard same else {
            try? setRaw(original, on: url)
            throw TagWriteError.mismatch
        }
    }

    /// 把这一项属性设成这些字节；nil = 移除。不跟随符号链接
    static func setRaw(_ data: Data?, on url: URL) throws {
        let status: Int32 = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            if let data {
                return data.withUnsafeBytes { setxattr(path, FinderTags.attributeName, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
            }
            let r = removexattr(path, FinderTags.attributeName, XATTR_NOFOLLOW)
            return r != 0 && errno == ENOATTR ? 0 : r
        }
        guard status == 0 else {
            let code = errno
            if code == ENOENT { throw TagWriteError.vanished }
            throw TagWriteError.refused(code)
        }
    }

    /// 把一个文件的标签属性原样抄到另一个文件上（「替换原图」之后用，实验 T4），读回核对字节
    static func copyRaw(_ data: Data?, to url: URL) throws {
        try setRaw(data, on: url)
        guard FinderTags.attribute(url) == data else { throw TagWriteError.mismatch }
    }
}
