import Foundation

// 图标视图里的文件夹格子（v0.8 第六部分 FT25 至 FT27、FT29 至 FT31，技术方案 1、3.3）。
// 文件夹不变成 MediaItem：items、allItems 仍然只有照片和视频，图标视图把 subfolders 和 items 拼起来显示，文件夹在前。
// 第 0 步只放类型和换算（subfolders 一直是空的，所以 gridEntries 就是 items），进文件夹、右键菜单、拖动等由甲在这个文件里做。

/// 图标视图里的一格：一个子文件夹，或者一张照片（视频、合成的一项）
enum GridEntry: Equatable, Sendable {
    case folder(Subfolder)
    case item(MediaItem)

    var url: URL {
        switch self {
        case .folder(let folder): folder.url
        case .item(let item): item.url
        }
    }
}

/// 图标视图的数据源：文件夹在前、照片在后（GF-05）。格子的位置（entry 下标）和照片的位置（items 下标）之间一律经它换算，
/// 免得有文件夹时打开、删除、评星打到别的照片上（技术方案第 5 节“索引换算错”）
struct GridEntries: Equatable, Sendable {
    let folders: [Subfolder]
    let items: [MediaItem]

    var count: Int { folders.count + items.count }
    var isEmpty: Bool { count == 0 }

    /// 第 index 格
    func entry(at index: Int) -> GridEntry? {
        guard index >= 0 else { return nil }
        if index < folders.count { return .folder(folders[index]) }
        let i = index - folders.count
        return i < items.count ? .item(items[i]) : nil
    }

    /// 第 index 格是照片时，它在 items 里的下标；是文件夹或越界时 nil
    func itemIndex(forEntry index: Int) -> Int? {
        let i = index - folders.count
        return index >= 0 && i >= 0 && i < items.count ? i : nil
    }

    /// items 里第 index 张在第几格
    func entryIndex(forItem index: Int) -> Int? {
        index >= 0 && index < items.count ? index + folders.count : nil
    }

    /// 这个 URL 在第几格（文件夹或照片）
    func index(of url: URL) -> Int? {
        if let i = folders.firstIndex(where: { $0.url == url }) { return i }
        return items.firstIndex { $0.url == url }.map { $0 + folders.count }
    }

    /// 全部格子的 URL，按格子的顺序（GridSelection 的方向键、⇧ 点按按这一串走，GF-49）
    var urls: [URL] { folders.map(\.url) + items.map(\.url) }
}

extension BrowserModel {
    /// 图标视图的数据源（第 0 步：subfolders 是空的，所以和 items 一样）
    var gridEntries: GridEntries { GridEntries(folders: subfolders, items: items) }
    /// 图标视图全部格子的 URL，文件夹在前
    var gridEntryURLs: [URL] { gridEntries.urls }
}
