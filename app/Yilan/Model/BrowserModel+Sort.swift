import Foundation

/// 排序的状态（技术方案第三部分 3.3.2）。B2 只有 listSortOrder：列表只按它排；
/// 改排序、等拍摄信息读完再排、每个文件夹各记、菜单和标记是 B8
extension BrowserModel {
    /// 列表现在实际的顺序：在等拍摄信息读完时是暂时保持的那个，否则是用户选的。C 的列表生成只用它
    var listSortOrder: SortOrder { sortHeldOrder ?? sortOrder }
}
