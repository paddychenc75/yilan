import Accelerate
import Foundation

// 排序（v0.7 ST，技术方案第一部分 3.2、第三部分 3.3.1）。
// 类型叫 ItemSortOrder 不叫 SortOrder：Foundation 也有一个 SortOrder，测试里两个模块都导入时会撞名

/// 排序方式。原始值是字符串：全局排序覆盖、默认排序和旧版目录记录都按它存，以后加新的方式旧记录照样读得出
enum SortKey: String, Codable, CaseIterable, Sendable {
    case name, captureTime, added, created, modified, rating

    /// 最近加入的项目和高星项目优先，其余保留升序。
    var startsAscending: Bool { self != .rating && self != .added }
    var isTime: Bool { self != .name && self != .rating }
    var usesFileDate: Bool { isTime && self != .captureTime }

    func fileDate(of item: MediaItem) -> Date? {
        switch self {
        case .added: item.addedDate
        case .created: item.creationDate
        case .modified: item.modificationDate == .distantPast ? nil : item.modificationDate
        case .name, .rating, .captureTime: nil
        }
    }

    /// 只管排序（VA5-108）。目录没有拍摄日期，按拍摄时间排时用创建日，缺失用修改日。
    func folderDate(_ folder: Subfolder) -> Date? {
        switch self {
        case .added: folder.addedDate
        case .created: folder.creationDate
        case .modified: folder.modificationDate
        case .name, .rating, .captureTime: folder.creationDate ?? folder.modificationDate
        }
    }
}

/// 排序方式 + 方向
struct ItemSortOrder: Codable, Equatable, Hashable, Sendable {
    var key: SortKey = .name
    var ascending = true

    /// 名称升序：出厂的默认排序方式；打开文件夹时拍摄信息没读完、等着按拍摄时间排的那段时间也用它（ST-24）
    static let nameAscending = ItemSortOrder()

    /// 换成另一种方式，方向回到它的起始方向（ST-04、ST-30）
    func switching(to key: SortKey) -> ItemSortOrder {
        key == self.key ? self : ItemSortOrder(key: key, ascending: key.startsAscending)
    }
}

enum ItemSorter {
    /// 把一组项按 order 排好。items 必须是「名称升序」下的先后（就是它们在 allFiles 里的顺序）：
    /// - 名称：直接用这个顺序（升序原样、降序整个反过来），主线程上不做字符串比较（ST-02）。
    /// - 添加、创建、修改时间：本项的文件属性，缺失时放在最后（VA5-64）。
    /// - 拍摄时间：记录里的 wallClock；没有的用修改时间顶替，先换到同一个刻度（加 zone 在那一刻的偏移），
    ///   不写回记录（ST-05、ST-06）。
    /// 时间相同的按名称升序（两个方向都是，ST-08）；名次就是在 items 里的位置，同名不同扩展名的也有固定先后（ST-53）
    static func sorted(_ items: [MediaItem], by order: ItemSortOrder, capture: [URL: CaptureRecord],
                       ratings: [URL: Int] = [:], zone: TimeZone = .autoupdatingCurrent) -> [MediaItem] {
        guard items.count > 1 else { return items }
        let times: [Double]
        switch order.key {
        case .name:
            return order.ascending ? items : items.reversed()
        case .rating:
            times = items.map { Double(ratings[$0.url] ?? 0) }
        case .added, .created, .modified:
            // 未知时间在两个方向都置末。同一批缺失值仍参与下方的稳定排序。
            let unknown = order.ascending ? Double.infinity : -Double.infinity
            times = items.map { order.key.fileDate(of: $0)?.timeIntervalSince1970 ?? unknown }
        case .captureTime:
            times = items.map { item in
                capture[item.url]?.wallClock ?? CaptureReader.wallClock(of: item.modificationDate, zone: zone)
            }
        }
        // 让系统直接排时间索引，避免在主线程上反复进入 Swift 比较闭包。
        let count = vDSP_Length(times.count)
        var indices = Array(0..<count)
        vDSP_vsortiD(times, &indices, nil, count, order.ascending ? 1 : -1)

        // vDSP 不保证同一时刻的先后。记下每项所在时间段的起点，再按原名称顺序填入，
        // 降序与大量同秒连拍也保持名称升序，不需要二次排序（ST-08）。
        var groupStart = [Int](repeating: 0, count: times.count)
        var start = 0, rank = 0
        while rank < indices.count {
            let index = Int(indices[rank])
            if rank > 0 && times[index] != times[Int(indices[rank - 1])] { start = rank }
            groupStart[index] = start
            rank += 1
        }
        if start == 0 { return items }
        var next = Array(times.indices)
        var sorted = items
        var index = 0
        while index < items.count {
            let group = groupStart[index]
            sorted[next[group]] = items[index]
            next[group] += 1
            index += 1
        }
        return sorted
    }
}
