import AppKit
import SwiftUI

// 访达标签：只读（v0.6 TG1，技术方案 3.2.1）。
// 标签存在文件的扩展属性 com.apple.metadata:_kMDItemUserTags 里：二进制属性列表，字符串数组，
// 每项是「名字」或「名字 + 换行 + 颜色号」。这里只读不写；写标签的办法还在等负责人决定

/// 七种颜色标签。原始值就是属性里的颜色号（实验 T1 核对过）：1 灰、2 绿、3 紫、4 蓝、5 黄、6 红、7 橙；0 或没写 = 无色
enum TagColor: Int, CaseIterable, Sendable, Comparable {
    case gray = 1, green, purple, blue, yellow, red, orange

    /// 筛选面板、「标签…」里的顺序：红、橙、黄、绿、蓝、紫、灰（访达的默认顺序，spec TG4-04）
    static let displayOrder: [TagColor] = [.red, .orange, .yellow, .green, .blue, .purple, .gray]

    static func < (a: TagColor, b: TagColor) -> Bool {
        displayOrder.firstIndex(of: a)! < displayOrder.firstIndex(of: b)!
    }

    /// 色值（设计稿 314、343「七种颜色」）
    var color: Color {
        switch self {
        case .red: Color(red: 1, green: 69 / 255, blue: 58 / 255)               // #FF453A
        case .orange: Color(red: 1, green: 159 / 255, blue: 10 / 255)           // #FF9F0A
        case .yellow: Color(red: 1, green: 214 / 255, blue: 10 / 255)           // #FFD60A
        case .green: Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)     // #30D158
        case .blue: Color(red: 10 / 255, green: 132 / 255, blue: 1)             // #0A84FF
        case .purple: Color(red: 191 / 255, green: 90 / 255, blue: 242 / 255)   // #BF5AF2
        case .gray: Color(red: 152 / 255, green: 152 / 255, blue: 157 / 255)    // #98989D
        }
    }

    var nsColor: NSColor { NSColor(color) }

    /// 系统给不出标签名时的兜底名字（TX-G01 至 TX-G07）
    var fallbackName: String {
        switch self {
        case .red: String(localized: "红色", comment: "颜色标签名的兜底（TX-G01）")
        case .orange: String(localized: "橙色", comment: "颜色标签名的兜底（TX-G02）")
        case .yellow: String(localized: "黄色", comment: "颜色标签名的兜底（TX-G03）")
        case .green: String(localized: "绿色", comment: "颜色标签名的兜底（TX-G04）")
        case .blue: String(localized: "蓝色", comment: "颜色标签名的兜底（TX-G05）")
        case .purple: String(localized: "紫色", comment: "颜色标签名的兜底（TX-G06）")
        case .gray: String(localized: "灰色", comment: "颜色标签名的兜底（TX-G07）")
        }
    }
}

/// 文件上的一个标签：名字照文件里存的显示（颜色标签的名字跟写它的系统走，TG1-12）；color 为 nil 是无色的自定义标签
struct FinderTag: Hashable, Sendable {
    let name: String
    let color: TagColor?

    init(name: String, color: TagColor? = nil) {
        self.name = name
        self.color = color
    }

    /// 筛选时怎么归并：颜色标签按颜色号（「红色」和英文系统打的「Red」算同一个），无色标签按名字（技术方案 3.2.9）
    var key: TagKey { color.map { .color($0) } ?? .name(name) }
}

/// 筛选里的一项标签
enum TagKey: Hashable, Sendable {
    case color(TagColor)
    case name(String)
}

enum FinderTags {
    static let attributeName = "com.apple.metadata:_kMDItemUserTags"

    /// 读一个文件的标签：没有这一项 = 没有标签（[]）；有但看不懂 = nil（读不出，界面上不显示，写日志）
    static func read(_ url: URL) -> [FinderTag]? {
        guard let data = attribute(url) else { return [] }
        guard let tags = parse(data) else {
            Log.app.error("标签属性看不懂：\(url.lastPathComponent, privacy: .public)")
            return nil
        }
        return tags
    }

    /// 读扩展属性的原始字节；没有这一项、读不了时 nil。不跟随符号链接，只读
    static func attribute(_ url: URL) -> Data? {
        url.withUnsafeFileSystemRepresentation { path -> Data? in
            guard let path else { return nil }
            let size = getxattr(path, attributeName, nil, 0, 0, XATTR_NOFOLLOW)
            guard size > 0 else { return nil }
            var data = Data(count: size)
            let read = data.withUnsafeMutableBytes { getxattr(path, attributeName, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
            guard read > 0 else { return nil }
            return data.prefix(read)
        }
    }

    /// 解析属性内容。不是属性列表、不是数组时返回 nil；数组里不是字符串的项、空名字跳过；
    /// 没有换行的是无色标签；换行后面是 1–7 的是颜色，0、越界或不是数字时按无色（不是数字时整串当名字）
    static func parse(_ data: Data) -> [FinderTag]? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let array = plist as? [Any] else { return nil }
        var tags: [FinderTag] = []
        for case let raw as String in array {
            guard let tag = parseEntry(raw) else { continue }
            tags.append(tag)
        }
        return tags
    }

    static func parseEntry(_ raw: String) -> FinderTag? {
        var name = raw
        var color: TagColor?
        if let newline = raw.lastIndex(of: "\n") {
            let suffix = raw[raw.index(after: newline)...]
            if let number = Int(suffix) {
                name = String(raw[..<newline])
                color = TagColor(rawValue: number)
            }
        }
        guard !name.isEmpty else { return nil }
        return FinderTag(name: name, color: color)
    }

    /// 缩略图上画的色点（spec TG1-03、实验 T1）：和访达一样取最后 3 个有颜色的标签；
    /// 返回的顺序是从左到右，最后一个标签在最左、压在最上面。无色标签不画
    static func dotColors(_ tags: [FinderTag]) -> [TagColor] {
        Array(tags.compactMap(\.color).suffix(3).reversed())
    }

    /// 悬停提示、「拷贝信息」里列标签名：中文用「、」，英文用「, 」（spec TG1-08、TG1-11）
    static func joinedNames(_ tags: [FinderTag]) -> String {
        let english = Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
        return tags.map(\.name).joined(separator: english ? ", " : "、")
    }

    /// 后台读一批（同星级：4 路并行）
    static func readChunk(_ urls: [URL]) -> [(URL, [FinderTag]?)] {
        let lock = NSLock()
        var out: [(URL, [FinderTag]?)] = []
        out.reserveCapacity(urls.count)
        DispatchQueue.concurrentPerform(iterations: 4) { lane in
            var mine: [(URL, [FinderTag]?)] = []
            for i in stride(from: lane, to: urls.count, by: 4) { mine.append((urls[i], read(urls[i]))) }
            lock.lock()
            out += mine
            lock.unlock()
        }
        return out
    }
}
