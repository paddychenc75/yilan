import Foundation

// 排序（v0.7 ST，技术方案第一部分 3.2、第三部分 3.3.1）。
// 类型叫 ItemSortOrder 不叫 SortOrder：Foundation 也有一个 SortOrder，测试里两个模块都导入时会撞名

/// 排序方式。原始值是字符串：每个文件夹记下的排序、默认排序方式都按它存，以后加新的方式旧记录照样读得出
enum SortKey: String, Codable, CaseIterable, Sendable {
    case name, captureTime, modified

    /// 换到这种方式时的起始方向（ST-04）：名称是升序，两种时间是最早的在前，都是 ascending
    var startsAscending: Bool { true }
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
    /// - 修改时间：文件内容的修改时间（ST-07）。
    /// - 拍摄时间：记录里的 wallClock；没有的用修改时间顶替，先换到同一个刻度（加 zone 在那一刻的偏移），
    ///   不写回记录（ST-05、ST-06）。
    /// 时间相同的按名称升序（两个方向都是，ST-08）；名次就是在 items 里的位置，同名不同扩展名的也有固定先后（ST-53）
    static func sorted(_ items: [MediaItem], by order: ItemSortOrder, capture: [URL: CaptureRecord],
                       zone: TimeZone = .autoupdatingCurrent) -> [MediaItem] {
        let times: [Double]
        switch order.key {
        case .name:
            return order.ascending ? items : items.reversed()
        case .modified:
            times = items.map { $0.modificationDate.timeIntervalSince1970 }
        case .captureTime:
            times = items.map { item in
                capture[item.url]?.wallClock ?? CaptureReader.wallClock(of: item.modificationDate, zone: zone)
            }
        }
        let ascending = order.ascending
        let ranked = items.indices.sorted { a, b in
            let ta = times[a], tb = times[b]
            if ta != tb { return ascending ? ta < tb : ta > tb }
            return a < b
        }
        return ranked.map { items[$0] }
    }
}
