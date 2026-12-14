import Foundation

// 桩：边栏右键菜单“设为常用文件夹 ›”的子菜单（第零部分 1.4，第三部分提供，FV-88 至 FV-99）。
// 第三部分在 BrowserModel+Favorites.swift 里写真的 favoriteSlotSubmenu(for:) 时删掉这个文件，
// 并在 FileActions.perform 的 `.setFavoriteSlot` 里转调 setFavoriteSlot(_:folder:knownWritable:)。
// 现在只摆出子菜单的样子：已设的每个一行“第 N 个”、没设满时加下一个空位；行都是灰的（选了还不能做）。
extension BrowserModel {
    func favoriteSlotSubmenu(for facts: SidebarFolderFacts) -> FileMenuItem {
        let limit = FavoriteFolders.limit
        let count = min(settings.favoriteFolders.count, limit)
        let rows = (0..<min(count + 1, limit)).map { i in
            FileMenuItem(kind: .action(.setFavoriteSlot(i, facts.url)),
                         title: String(localized: "第 \(i + 1) 个", comment: "FV-T37：设为常用文件夹子菜单的行；%lld 是第几个"),
                         shortcut: MenuShortcut.for(.favorite(i)), enabled: false)
        }
        // 整项变灰（FV-95、SB-166、SB-168、SB-169）
        let gray = facts.volumeReadOnly || facts.writable == false || facts.unreachable || facts.denied || facts.missing
            || batchRunning || batchModalOpen
        return FileMenuItem(kind: .submenu(rows), title: String(localized: "设为常用文件夹", comment: "边栏右键菜单（SB-T27）"), enabled: !gray)
    }
}
