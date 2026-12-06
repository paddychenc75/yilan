import Foundation

// 排序（v0.7 ST，技术方案第一部分 3.2、第三部分 3.3.1）。
// B2 只有「名称」在用；「拍摄时间」「修改时间」的比较、等读完再排、每个文件夹各记是 B8

/// 排序方式。原始值是字符串：每个文件夹记下的排序、默认排序方式都按它存，以后加新的方式旧记录照样读得出
enum SortKey: String, Codable, CaseIterable, Sendable {
    case name, captureTime, modified
}

/// 排序方式 + 方向
struct SortOrder: Codable, Equatable, Hashable, Sendable {
    var key: SortKey = .name
    var ascending = true

    /// 名称升序：打开文件夹时拍摄信息没读完、等着按拍摄时间排的那段时间也用它（ST-24）
    static let nameAscending = SortOrder()
}

enum ItemSorter {
    /// 把一组项按 order 排好。items 必须是「名称升序」下的先后（就是它们在 allFiles 里的顺序）：
    /// 按名称时直接用这个顺序（升序原样、降序整个反过来），主线程上不做字符串比较（ST-02）。
    /// capture、zone 是按拍摄时间排时用的（没有拍摄时间的用修改时间顶替，换到同一个刻度要用本机时区，ST-06）；
    /// B2 只有名称，按时间的两种在 B8 实现，在那之前也按名称排
    static func sorted(_ items: [MediaItem], by order: SortOrder, capture: [URL: CaptureRecord],
                       zone: TimeZone = .autoupdatingCurrent) -> [MediaItem] {
        switch order.key {
        case .name, .captureTime, .modified:
            return order.ascending ? items : items.reversed()
        }
    }
}
