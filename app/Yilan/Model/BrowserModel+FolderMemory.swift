import Foundation

/// 记住每个文件夹上次看到哪一张（v0.7 RM1，技术方案第五部分 3.5）。
/// 离开时记（打开别的文件夹、关窗口、退出、失去激活），打开文件夹时在列表里找回来
extension BrowserModel {
    /// 记下当前文件夹停在哪一张。大图视图记当前这一张；图标视图记有焦点的那一张，没有焦点不改（RM-02、RM-28）；
    /// 空文件夹、筛选结果为空时不改原来记的（RM-24）
    func rememberPosition() {
        guard let folder = folderURL, !folderUnreadable, !positionsSuspended else { return }
        // 焦点在文件夹格子上不算停在哪一张（只记照片，v0.8 GF-44）
        let url = isGrid ? grid.focus.flatMap { isFolderEntry($0) ? nil : $0 } : current?.url
        guard let url else { return }
        folderMemory.setLastFile(url.lastPathComponent, for: folder)
    }

    /// 以文件夹方式打开时停在哪一张（apply 里，列表生成之后）：
    /// 记住的文件在当前列表里就停在它所在的那一项（合成的项按 RM-22）；被类型或筛选挡住、不在了、没记过：第一张。
    /// 不为了回到它去改类型（RM-10、RM-11）
    func rememberedIndex(in folder: URL) -> Int? {
        guard !items.isEmpty else { return nil }
        guard let name = folderMemory.record(for: folder)?.lastFile,
              let file = allFiles.first(where: { $0.url.lastPathComponent == name }) else { return 0 }
        let shown = grouping.shownURL(forFile: file.url)
        return items.firstIndex { $0.url == shown } ?? 0
    }

    /// 打开了一个文件夹（apply 末尾）：更新这条记录的时间，恢复记位置。文件夹打不开时不动它的记录（RM-27）
    func folderOpenedForMemory(_ result: FolderScanner.Result) {
        folderUnreadable = result.folderUnreadable
        guard !result.folderUnreadable else { return }
        folderMemory.touch(result.folder)
        positionsSuspended = false
    }

    /// 「打开最近使用 › 清除菜单」：清最近打开和全部位置记录（排序留着）；到下一次打开文件夹之前不再记位置（RM-15、RM-16）
    func clearRecents() {
        recents.clear()
        folderMemory.clearPositions()
        positionsSuspended = true
    }

    /// 退出、失去激活时：记一次位置并同步写盘
    func saveFolderMemory() {
        rememberPosition()
        folderMemory.flush()
    }
}
