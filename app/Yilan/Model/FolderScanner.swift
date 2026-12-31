import Foundation

/// 扫描文件夹：只读当前层，按文件名自然排序。v0.8 第六部分起同一趟列目录顺带留下这一层的子文件夹（图标视图的文件夹格子，FT25），
/// 不进任何子文件夹去读
enum FolderScanner {
    struct Result: Sendable {
        let folder: URL
        let items: [MediaItem]
        /// 打开的是某个文件时，它在 items 里的位置
        let initialIndex: Int?
        /// 没有权限列出文件夹（例如“桌面”“文稿”受系统隐私保护，用户拒绝了授权），只显示打开的这一个文件
        var folderUnreadable = false
        /// 文件夹里的 .xmp 小文件（评星用）
        var sidecars: SidecarIndex = .empty
        /// 相机放在视频旁边的附带文件名（.LRF / .LRV / .THM，v0.7 PR16）
        var companions: [String] = []
        /// 打开的是文件夹本身（不是其中某个文件）：停在哪一张按记住的位置（v0.7 RM1）。
        /// 这时 initialIndex 仍是 0（0.6 的约定），apply 不把它当成「打开了第一个文件」
        var openedFolder = false
        /// 这个文件夹能不能写（v0.8：在后台扫描时一起算，apply 不在主线程碰盘）。nil = 没算过（测试里直接造的结果），apply 自己算
        var writable: Bool? = nil
        /// 这一层的子文件夹（v0.8 第六部分 FT25）：已按显示的名字排好，隐藏的、包、符号链接、替身不在里面（GF-02）。
        /// 打开的是文件、读不了文件夹时是空的
        var subfolders: [Subfolder] = []
        var hasOtherFiles = false
    }

    /// 打开文件或文件夹。传入文件时扫描它所在的文件夹并选中它；传入文件夹时从第一个开始
    static func open(_ url: URL) throws -> Result {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey])
        if values.isDirectory == true {
            let listing = try scanFolder(url)
            let items = listing.items
            SafeReplace.cleanStaleTemps(in: url)
            return Result(folder: url, items: items, initialIndex: items.isEmpty ? nil : 0,
                          sidecars: SidecarIndex.scan(folder: url, media: items), companions: listing.companions,
                          openedFolder: true, writable: SafeReplace.isWritable(folder: url), subfolders: listing.subfolders,
                          hasOtherFiles: listing.hasOtherFiles)
        }
        // 指向文件夹的符号链接：打开它指向的文件夹（v0.8.1 BF16）
        let real = FolderIO.followingLastLink(url)
        if real != url, (try? real.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { return try open(real) }
        let folder = url.deletingLastPathComponent()
        let items: [MediaItem], companions: [String], subfolders: [Subfolder], hasOtherFiles: Bool
        do {
            (items, companions, subfolders, hasOtherFiles) = try scanFolder(folder)
        } catch {
            // 读不了文件夹，但打开的这个文件本身可以读：退化为只看这一个
            guard let single = item(at: url) else { throw error }
            return Result(folder: folder, items: [single], initialIndex: 0, folderUnreadable: true,
                          writable: SafeReplace.isWritable(folder: folder))
        }
        let target = url.standardizedFileURL.resolvingSymlinksInPath().path
        let index = items.firstIndex { $0.url.standardizedFileURL.resolvingSymlinksInPath().path == target }
        SafeReplace.cleanStaleTemps(in: folder)
        return Result(folder: folder, items: items, initialIndex: index ?? (items.isEmpty ? nil : 0),
                      sidecars: SidecarIndex.scan(folder: folder, media: items), companions: companions,
                      writable: SafeReplace.isWritable(folder: folder), subfolders: subfolders, hasOtherFiles: hasOtherFiles)
    }

    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .fileIdentifierKey,
                                                    .creationDateKey, .contentModificationDateKey, .addedToDirectoryDateKey]
    /// 每个目录项只取一次预取属性，媒体与目录共用。排序、分组不再碰盘。
    static let listingKeys = keys.union([.isPackageKey, .isHiddenKey, .isSymbolicLinkKey, .isAliasFileKey])

    static func scan(folder: URL) throws -> [MediaItem] {
        try scanWithCompanions(folder: folder).items
    }

    /// 同一趟列目录顺带记下相机的附带文件名（.LRF / .LRV / .THM，v0.7 C6）：不读它们的属性，只要名字
    static func scanWithCompanions(folder: URL) throws -> (items: [MediaItem], companions: [String]) {
        let r = try scanFolder(folder)
        return (r.items, r.companions)
    }

    /// 列一次目录：照片、相机附带文件名、这一层的子文件夹（v0.8 第六部分 FT25，技术方案 3.1）。
    /// 子文件夹只用列目录时预取的属性判断（隐藏、包、链接、替身），不进去读，也不单独取它的属性
    static func scanFolder(_ folder: URL) throws -> (items: [MediaItem], companions: [String], subfolders: [Subfolder], hasOtherFiles: Bool) {
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: Array(listingKeys),
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants]
        )
        let companions = urls.lazy.map(\.lastPathComponent)
            .filter { FileGrouping.companionExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        var items: [MediaItem] = []
        var folders: [Subfolder] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: listingKeys)
            if let v = values, v.isDirectory == true {
                if let sub = FolderIO.subfolder(url, v) { folders.append(sub) }
                continue
            }
            if let format = SupportedFormats.format(forExtension: url.pathExtension) {
                items.append(mediaItem(url, format: format, values: values))
            }
        }
        return (naturalSorted(items), Array(companions).sorted(), FolderIO.sortSubfolders(folders),
                urls.count > items.count + folders.count)
    }

    /// 一个文件对应的 MediaItem；不支持的格式、文件夹返回 nil
    static func item(at url: URL) -> MediaItem? {
        guard let format = SupportedFormats.format(forExtension: url.pathExtension) else { return nil }
        // URL 会缓存读过的属性（扫描文件夹时预取的大小、修改时间）：文件在原地被改写后（保存旋转、替换原图、撤销）
        // 不清掉就会读回旧值，列表里还是旧条目，缩略图不更新（F2-02）
        var url = url
        url.removeAllCachedResourceValues()
        let v = try? url.resourceValues(forKeys: keys)
        if v?.isDirectory == true { return nil }
        return mediaItem(url, format: format, values: v)
    }

    private static func mediaItem(_ url: URL, format: MediaFormat, values v: URLResourceValues?) -> MediaItem {
        MediaItem(
            url: url,
            format: format,
            fileSize: Int64(v?.fileSize ?? 0),
            modificationDate: v?.contentModificationDate ?? .distantPast,
            fileID: v?.fileIdentifier,
            creationDate: v?.creationDate,
            addedDate: v?.directoryAddedDate
        )
    }

    /// 只有属性事件时不列目录，也不向下探查。创建时间或添加时间可能从有值变为缺失。
    static func datesChanged(files: [MediaItem], folders: [Subfolder]) -> Bool {
        func changed(_ url: URL, _ created: Date?, _ added: Date?, _ modified: Date?) -> Bool {
            var url = url
            url.removeAllCachedResourceValues()
            guard let v = try? url.resourceValues(forKeys: [.creationDateKey, .addedToDirectoryDateKey, .contentModificationDateKey])
            else { return false }
            return v.creationDate != created || v.directoryAddedDate != added || v.contentModificationDate != modified
        }
        return files.contains {
            changed($0.url, $0.creationDate, $0.addedDate, $0.modificationDate == .distantPast ? nil : $0.modificationDate)
        } || folders.contains { changed($0.url, $0.creationDate, $0.addedDate, $0.modificationDate) }
    }

    /// 自然排序：img2 在 img10 前面，大小写不敏感，与访达一致
    static func naturalSorted(_ items: [MediaItem]) -> [MediaItem] {
        items.sorted { naturalLess($0.name, $1.name) }
    }

    /// 先比去掉扩展名的名字：「IMG_1.jpg」排在「IMG_1 编辑.jpg」前面，0.8.0 及以前编辑出的副本紧跟原图
    static func naturalLess(_ a: String, _ b: String) -> Bool {
        let stem = (a as NSString).deletingPathExtension.localizedStandardCompare((b as NSString).deletingPathExtension)
        if stem != .orderedSame { return stem == .orderedAscending }
        let r = a.localizedStandardCompare(b)
        if r == .orderedSame { return a < b }   // 保证排序稳定
        return r == .orderedAscending
    }
}
