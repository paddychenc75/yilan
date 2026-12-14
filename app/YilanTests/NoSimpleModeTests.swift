import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.7 去掉简洁模式（spec SM-01 至 SM-35、技术方案第五部分 3.1）：
// ① 偏好里存着的 simpleMode 是开、关、没有三种情况下，菜单、快捷键表、各个入口逐项相同（SM-34）
// ② 存着的值不读、不写、不删；打开文件夹不动用户文件（SM-18、SM-20）
// ③ 现用的偏好键名不和已退役的键名重复
// ④ 源码里搜不到简洁模式的开关和闸门；⑤ 字符串表里搜不到「简洁模式」「Simple Mode」（SM-07）
// 文件操作都在临时目录的样例副本上做

/// 偏好里那个旧开关的三种情况
enum StoredSimpleMode: String, CaseIterable, Sendable {
    case on, off, absent

    /// 一份独立的偏好存储，按这种情况放好旧开关
    func defaults() -> UserDefaults {
        let d = T5.suite().defaults
        switch self {
        case .on: d.set(true, forKey: "simpleMode")
        case .off: d.set(false, forKey: "simpleMode")
        case .absent: d.removeObject(forKey: "simpleMode")
        }
        return d
    }
}

// MARK: - ① 入口表

/// 一行：哪个入口、怎么检查「这个入口在 / 有反应」
private struct EntryRow: Sendable {
    let entry: String
    /// 用哪些样例
    var files: [String] = ["aurora.jpg", "IMG_2034.jpg", "harbor_night.png"]
    /// 额外放进去的假 RAW
    var fakeRaw = false
    /// 给第一个文件写上「红色」「代码」两个标签（测试夹具）
    var tagged = false
    /// 把第一个文件锁上（测试夹具，结束时解锁）
    var locked = false
    /// 检查之前先做的准备
    var prepare: @MainActor @Sendable (BrowserModel) async throws -> Void = { _ in }
    /// 入口在 / 有反应时返回 true
    let check: @MainActor @Sendable (BrowserModel) async throws -> Bool
}

@MainActor
private func key(_ code: UInt16, _ chars: String, _ mods: NSEvent.ModifierFlags = []) throws -> NSEvent { try T5.key(code, chars, mods) }

@MainActor
private func settle(_ m: BrowserModel) async {
    await m.ratingWriter.waitUntilIdle()
    _ = await T5.waitFor { m.pendingRatingWrites == 0 && m.ratingBatches.isEmpty }
}

private let entryRows: [EntryRow] = [
    EntryRow(entry: "画廊视图数字键评星", check: { m in
        _ = m.handleKey(try key(T5.digitKeyCodes[4]!, "4"))
        await settle(m)
        return m.ratings[m.current!.url] == 4
    }),
    EntryRow(entry: "按数字键的闪现", check: { m in
        _ = m.handleKey(try key(T5.digitKeyCodes[3]!, "3"))
        let flashed = m.ratingFlash != nil
        await settle(m)
        return flashed
    }),
    EntryRow(entry: "「文件 › 评星」子菜单的动作", check: { m in
        m.rateCurrent(2, fromKeyboard: false)
        await settle(m)
        return m.ratings[m.current!.url] == 2
    }),
    EntryRow(entry: "图标视图数字键（单选）", prepare: { m in m.setViewMode(.grid) }, check: { m in
        m.gridClick(m.items[1].url, command: false, shift: false)
        _ = m.handleKey(try key(T5.digitKeyCodes[5]!, "5"))
        await settle(m)
        return m.ratings[m.items[1].url] == 5
    }),
    EntryRow(entry: "图标视图批量评星（多选）", prepare: { m in m.setViewMode(.grid) }, check: { m in
        m.selectAllInGrid()
        _ = m.handleKey(try key(T5.digitKeyCodes[1]!, "1"))
        await settle(m)
        return m.allItems.allSatisfy { m.ratings[$0.url] == 1 }
    }),
    EntryRow(entry: "信息行、信息面板、计数里的当前星级", prepare: { m in
        m.rateCurrent(4, fromKeyboard: false)
        await settle(m)
    }, check: { m in m.currentRating == 4 }),
    EntryRow(entry: "筛选面板的星级部分", check: { m in
        m.setRatingCriterion(.stars(3))
        return m.browseFilter.rating.isActive
    }),
    EntryRow(entry: "正在生效的星级条件", prepare: { m in
        m.setRatingCriterion(.unrated)
    }, check: { m in m.browseFilter.rating.isActive }),
    EntryRow(entry: "快捷键页的「评星」一组", check: { m in
        ShortcutCatalog.current.contains { $0.id == "评星" }
    }),
    EntryRow(entry: "评星的撤销记录", prepare: { m in
        m.rateCurrent(3, fromKeyboard: false)
        await settle(m)
    }, check: { m in m.undoHistory.entries.contains { if case .rating = $0 { true } else { false } } }),

    EntryRow(entry: "E 快捷键进入编辑（编辑按钮、拉直都在编辑里）", check: { m in
        _ = await T5.waitFor { m.displayed != nil }
        _ = m.handleKey(try key(14, "e"))
        return m.edit != nil
    }),
    EntryRow(entry: "右键菜单的「编辑」", check: { m in
        m.fileMenu(.single).contains { $0.action == .edit }
    }),
    EntryRow(entry: "旋转显示后出现的「保存旋转」", check: { m in
        _ = await T5.waitFor { m.displayed != nil }
        _ = m.handleKey(try key(15, "r"))
        return m.showsSaveRotation
    }),
    EntryRow(entry: "RAW 的「导出为 JPEG」（右键菜单、「⋯」菜单、能不能导出）", files: [], fakeRaw: true, check: { m in
        _ = await T5.waitFor { m.showingCameraPreview }
        let menus = [FileMenuContext.single, .more].allSatisfy { c in m.fileMenu(c).contains { $0.action == .exportJPEG } }
        return menus && m.canExportCurrent
    }),
    EntryRow(entry: "快捷键页的「编辑」「把 RAW 导出为 JPEG」", check: { m in
        let ids = ShortcutCatalog.current.flatMap { $0.rows.map(\.id) }
        return ids.contains("编辑") && ids.contains("把 RAW 导出为 JPEG")
    }),

    EntryRow(entry: "画廊右键菜单的「复制到 / 移动到文件夹…」", check: { m in
        let actions = m.fileMenu(.single).compactMap(\.action)
        return actions.contains(.copyTo) && actions.contains(.moveTo)
    }),
    EntryRow(entry: "图标视图右键菜单（单选、多选）的「复制到 / 移动到文件夹…」", prepare: { m in m.setViewMode(.grid) }, check: { m in
        m.gridClick(m.items[0].url, command: false, shift: false)
        let single = m.fileMenu(.gridItem).contains { $0.action == .copyTo }
        m.selectAllInGrid()
        let multi = m.fileMenu(.gridItem).contains { $0.action == .moveTo }
        return single && multi
    }),

    EntryRow(entry: "⌘F 打开筛选面板", check: { m in
        _ = m.handleKey(try key(3, "f", .command))
        return m.filterPanelOpen
    }),
    EntryRow(entry: "按格式筛选", prepare: { m in
        var f = BrowseFilter()
        f.format.selected = [.png]
        m.setBrowseFilter(f)
    }, check: { m in m.browseFilter.format.selected == [.png] && m.items.count == 1 }),
    EntryRow(entry: "快捷键页的「打开 / 关闭筛选面板」", check: { m in
        ShortcutCatalog.current.flatMap { $0.rows.map(\.id) }.contains("打开 / 关闭筛选面板")
    }),

    EntryRow(entry: "右键菜单（画廊、图标视图）和「文件」菜单的「设为桌面壁纸」", check: { m in
        let gallery = m.fileMenu(.single).contains { $0.action == .setWallpaper && $0.enabled }
        let bar = m.fileMenu(.menuBarFile).contains { $0.action == .setWallpaper }
        m.setViewMode(.grid)
        m.gridClick(m.items[0].url, command: false, shift: false)
        let grid = m.fileMenu(.gridItem).contains { $0.action == .setWallpaper }
        return gallery && bar && grid && m.canSetWallpaper
    }),

    EntryRow(entry: "缩略图和信息行的色点、信息面板的「标签」一组", tagged: true, check: { m in
        let item = try #require(m.allItems.first { $0.name == "aurora.jpg" })
        return !FinderTags.dotColors(m.thumbnailTags[item.url] ?? []).isEmpty && !m.displayedTags(for: item).isEmpty
    }),
    EntryRow(entry: "「拷贝信息」里的标签一行", tagged: true, check: { m in
        m.setInfoVisible(true)
        _ = await T5.waitFor { m.info != nil }
        return m.copyInfoText()?.contains(String(localized: "标签：\("红色、代码")", comment: "拷贝信息里的标签行（TX-G30）；%@ 是标签名")) == true
    }),
    EntryRow(entry: "筛选面板的「标签」分区；正在生效的标签条件", tagged: true, prepare: { m in
        if let red = m.filterFacets.presentTags.first { m.toggleTagFilter(red) }
    }, check: { m in !m.filterFacets.presentTags.isEmpty && m.browseFilter.tags.isActive }),

    EntryRow(entry: "右键菜单的色点一排和「标签…」、菜单栏「文件 › 标签」", check: { m in
        let row = m.fileMenu(.single).contains { if case .tagRow = $0.kind { true } else { false } }
        let panel = m.fileMenu(.single).contains { $0.action == .tagsPanel }
        let bar = m.fileMenu(.menuBarFile).contains { $0.title == String(localized: "标签") }
        return row && panel && bar
    }),
    EntryRow(entry: "⌃1–⌃7、⌃0 打标签", check: { m in
        _ = m.handleKey(try key(18, "1", .control))
        _ = await T5.waitFor { !m.tagWriteBusy }
        return m.tagMark(.color(.red)) == .all
    }),
    EntryRow(entry: "快捷键页的「标签」一组", check: { m in
        ShortcutCatalog.current.contains { $0.id == "标签" }
    }),

    EntryRow(entry: "小锁、信息面板和「拷贝信息」的保护一行、筛选的「已保护」", locked: true, check: { m in
        _ = await T5.waitFor { !m.protectedURLs.isEmpty }
        let item = try #require(m.allItems.first { $0.name == "aurora.jpg" })
        m.select(m.items.firstIndex(of: item))
        let shown = m.currentIsProtected && m.copyInfoProtectionLine != nil
        m.toggleProtectionFilter()
        return shown && m.filterFacets.hasProtected && m.items.map(\.name) == ["aurora.jpg"]
    }),

    EntryRow(entry: "黄色「预览」角标、可点的黄标和气泡", files: [], fakeRaw: true, check: { m in
        _ = await T5.waitFor { m.showingCameraPreview }
        let item = try #require(m.current)
        let image = try #require(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        let badge = m.typeBadge(for: item, thumbnail: Thumbnail(image: image, duration: nil)) == .cameraPreview
        m.toggleCameraPreviewPopover(now: .distantFuture)
        return badge && m.cameraPreviewPopoverOpen
    }),
    EntryRow(entry: "相机预览图气泡里的「导出为 JPEG」按钮", files: [], fakeRaw: true, check: { m in
        _ = await T5.waitFor { m.showingCameraPreview }
        return m.cameraPreviewPopoverContent.showsExport
    }),

    EntryRow(entry: "右键菜单和「文件」菜单的「共享…」", check: { m in
        let bar = m.fileMenu(.menuBarFile).contains { $0.action == .share && $0.enabled }
        m.perform(.share)
        let fake = try #require(m.handOff as? FakeFileHandOff)
        return bar && m.fileMenu(.single).contains { $0.action == .share && $0.enabled } && fake.shared.count == 1
    }),
    EntryRow(entry: "右键菜单和「文件」菜单的「打开方式」子菜单", check: { m in
        let has = [FileMenuContext.single, .menuBarFile].allSatisfy { c in m.fileMenu(c).contains { $0.kind == .openWithMenu && $0.enabled } }
        return has && m.openWithItems().contains { if case .action(.openWithApp) = $0.kind { true } else { false } }
    }),

    EntryRow(entry: "只改显示的旋转 R", check: { m in
        _ = m.handleKey(try key(15, "r"))
        return m.rotation == 1
    }),
    EntryRow(entry: "信息面板 I", check: { m in
        _ = m.handleKey(try key(34, "i"))
        return m.infoVisible
    }),
    EntryRow(entry: "G 切换到图标视图", check: { m in
        _ = m.handleKey(try key(5, "g"))
        return m.isGrid
    }),
    EntryRow(entry: "⌘2「只看图片」类型切换", files: ["aurora.jpg", "river.mp4"], check: { m in
        _ = m.handleKey(try key(19, "2", .command))
        return m.items.count == 1
    }),
    EntryRow(entry: "右键菜单的拷贝（按住 ⌥ 拷贝文件路径）、在访达中显示、移到废纸篓", check: { m in
        let menu = m.fileMenu(.single)
        let actions = menu.compactMap(\.action)
        let copyPath = menu.first { $0.action == .copy }?.alternate?.action == .copyPath
        return [.copy, .reveal, .trash].allSatisfy(actions.contains) && copyPath
    }),
]

@Suite("去掉简洁模式：0.6 收起的入口始终都在")
struct NoSimpleModeEntryTests {
    @Test("入口表：偏好里的旧开关是开、关、没有时，每个入口都在、都响应（SM-08 至 SM-14、SM-34）",
          arguments: entryRows.indices)
    @MainActor
    func entry(_ index: Int) async throws {
        let row = entryRows[index]
        for stored in StoredSimpleMode.allCases {
            let folder = try MetaFixtures.copy(row.files)
            if row.fakeRaw {
                let jpeg = try Data(contentsOf: MetaFixtures.sample.appendingPathComponent("aurora.jpg"))
                let junk = Data((0..<4096).map { UInt8($0 % 251) })
                try (junk + jpeg + junk).write(to: folder.appendingPathComponent("DSC_0001.x3f"))
            }
            if row.locked, let first = row.files.first { try lockFile(folder.appendingPathComponent(first)) }
            defer { unlockAll(folder) }
            if row.tagged, let first = row.files.first {
                try writeTagAttribute(folder.appendingPathComponent(first), entries: ["红色\n6", "代码"])
            }
            let m = try T5.model(folder, settings: AppSettings(defaults: stored.defaults()))
            _ = await T5.waitFor { m.ratingsLoaded && m.tagsLoaded }
            try await row.prepare(m)
            #expect(try await row.check(m), "\(row.entry)：偏好里的旧开关 \(stored)")
        }
    }

    @Test("四个场合的菜单、快捷键表：三种情况逐项相同（SM-14、SM-34）")
    @MainActor
    func menusIdentical() async throws {
        var menus: [[[FileMenuItem]]] = []
        for stored in StoredSimpleMode.allCases {
            let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
            let m = try T5.model(folder, settings: AppSettings(defaults: stored.defaults()))
            _ = await T5.waitFor { m.displayedItem == m.current && m.ratingsLoaded && m.tagsLoaded }
            menus.append([FileMenuContext.single, .more, .gridItem, .menuBarFile].map(m.fileMenu))
        }
        #expect(menus[0] == menus[1] && menus[1] == menus[2])
        // 完整的那一份：评星、编辑、复制 / 移动、标签都在
        let single = menus[0][0].compactMap(\.action)
        #expect([.edit, .copyTo, .moveTo, .tagsPanel].allSatisfy(single.contains))
        #expect(menus[0][3].contains { $0.title == String(localized: "评星") })
        // 快捷键表只有一份：有「评星」「标签」两组，撤销那一行是完整的说法（SM-14、SM-26）
        let sections = ShortcutCatalog.current
        #expect(sections.map(\.id).prefix(2) == ["评星", "标签"])
        let rows = sections.flatMap { $0.rows.map(\.id) }
        #expect(rows.contains("撤销"))   // v0.8 速查表“文件”一组的“撤销 ⌘Z”（KC-157）
        #expect(["编辑", "把 RAW 导出为 JPEG", "打开 / 关闭筛选面板"].allSatisfy(rows.contains))
    }

    @Test("相机预览图气泡始终是带「导出为 JPEG」按钮的那一版（SM-26）")
    @MainActor
    func cameraPreviewPopover() async throws {
        let folder = try MetaFixtures.copy([])
        let jpeg = try Data(contentsOf: MetaFixtures.sample.appendingPathComponent("aurora.jpg"))
        let junk = Data((0..<4096).map { UInt8($0 % 251) })
        try (junk + jpeg + junk).write(to: folder.appendingPathComponent("DSC_0001.x3f"))
        let m = try T5.model(folder, settings: AppSettings(defaults: StoredSimpleMode.on.defaults()))
        _ = await T5.waitFor { m.showingCameraPreview }
        let content = m.cameraPreviewPopoverContent
        #expect(content.showsExport)
    }
}

// MARK: - ② 存着的值和用户文件

@Suite("去掉简洁模式：升级不动偏好和文件", .serialized)
struct NoSimpleModeStoredValueTests {
    @Test("三种情况下建模型、打开文件夹、评星之后，偏好里 simpleMode 的值逐位不变（SM-20）")
    @MainActor
    func storedValueUntouched() async throws {
        for stored in StoredSimpleMode.allCases {
            let defaults = stored.defaults()
            let before = defaults.object(forKey: "simpleMode") as? NSObject
            let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
            let settings = AppSettings(defaults: defaults)
            let m = try T5.model(folder, settings: settings)
            _ = await T5.waitFor { m.ratingsLoaded && m.tagsLoaded }
            m.rateCurrent(3, fromKeyboard: false)
            await m.ratingWriter.waitUntilIdle()
            _ = await T5.waitFor { m.pendingRatingWrites == 0 }
            #expect(m.ratings[try #require(m.current).url] == 3, "\(stored)")
            let after = defaults.object(forKey: "simpleMode") as? NSObject
            #expect(after == before, "\(stored)：\(String(describing: before)) → \(String(describing: after))")
            // 再建一份设置也一样（启动时不写回）
            _ = AppSettings(defaults: defaults)
            #expect(defaults.object(forKey: "simpleMode") as? NSObject == before)
        }
    }

    @Test("旧开关开着时打开带星级、标签、锁定的文件夹：目录里的文件逐字节不变、修改时间不变（SM-18、SM-19）")
    @MainActor
    func filesUntouched() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "harbor_night.png"])
        try writeTagAttribute(folder.appendingPathComponent("aurora.jpg"), entries: ["红色\n6", "代码"])
        try lockFile(folder.appendingPathComponent("harbor_night.png"))
        defer { unlockAll(folder) }
        // 先在「0.6」里打好星：用另一个模型写一颗星，等写完
        let first = try T5.model(folder)
        _ = await T5.waitFor { first.ratingsLoaded }
        first.rateCurrent(4, fromKeyboard: false)
        await first.ratingWriter.waitUntilIdle()
        _ = await T5.waitFor { first.pendingRatingWrites == 0 }
        let rated = try #require(first.current).url
        let before = try T5.snapshot(folder)
        let m = try T5.model(folder, settings: AppSettings(defaults: StoredSimpleMode.on.defaults()))
        _ = await T5.waitFor { m.ratingsLoaded && m.tagsLoaded && !m.protectedURLs.isEmpty }
        // 星级、色点、小锁按文件上的值显示
        #expect(m.ratings[rated] == 4)
        let aurora = try #require(m.allItems.first { $0.name == "aurora.jpg" })
        #expect(!FinderTags.dotColors(m.thumbnailTags[aurora.url] ?? []).isEmpty)
        #expect(m.protectedURLs.contains { $0.lastPathComponent == "harbor_night.png" })
        #expect(try T5.snapshot(folder) == before)
    }
}

// MARK: - ③ 偏好键名

@Suite("去掉简洁模式：偏好键名")
struct NoSimpleModeKeyTests {
    /// 现用的键名（AppSettings.Key 里的全部）。加了新键要同时加在这里，下面的扫描会核对个数
    static let currentKeys: [String] = [
        AppSettings.Key.loopVideo, AppSettings.Key.autoplayVideo, AppSettings.Key.rememberFilter, AppSettings.Key.wrapAround,
        AppSettings.Key.reopenLastFolder, AppSettings.Key.startFilter, AppSettings.Key.autoHideControls, AppSettings.Key.hideDelay,
        AppSettings.Key.ambientBackground, AppSettings.Key.scrollZooms, AppSettings.Key.confirmBeforeDelete,
        AppSettings.Key.autoAdvanceAfterRating, AppSettings.Key.flashRatingOnStage, AppSettings.Key.autoCheckUpdates,
        AppSettings.Key.ratingStorage, AppSettings.Key.lastLaunchedVersion, AppSettings.Key.didShowSidecarHint,
        AppSettings.Key.didShowVideoSidecarHint,
        AppSettings.Key.didShowCameraPreviewHint, AppSettings.Key.lastViewMode, AppSettings.Key.openFolderView,
        AppSettings.Key.gridSize, AppSettings.Key.lastTransferFolder, AppSettings.Key.fillWindow, AppSettings.Key.didShowFillHint,
        AppSettings.Key.pairRawJPEG, AppSettings.Key.pairLivePhoto, AppSettings.Key.moveCompanions, AppSettings.Key.keepZoom,
        AppSettings.Key.didShowPairHintRaw, AppSettings.Key.didShowPairHintLive,
        AppSettings.Key.defaultSort, AppSettings.Key.slideshowInterval, AppSettings.Key.slideshowLoop,
        AppSettings.Key.slideshowShuffle, AppSettings.Key.favoriteFolders,
        AppSettings.Key.favoriteFolders2, AppSettings.Key.shortcutOverrides,
        // v0.8 边栏
        AppSettings.Key.sidebarVisible, AppSettings.Key.sidebarWidth, AppSettings.Key.sidebarFavorites,
        AppSettings.Key.sidebarExpanded, AppSettings.Key.sidebarGrants,
    ]

    @Test("现用的键名不和已退役的重复；手列的个数和源码里 Key 的个数对得上（SM-20）")
    @MainActor
    func retiredKeysNotReused() throws {
        #expect(AppSettings.retiredKeys.contains("simpleMode"))
        #expect(Set(Self.currentKeys).count == Self.currentKeys.count)
        #expect(Set(Self.currentKeys).isDisjoint(with: AppSettings.retiredKeys))
        let file = try #require(try T5.sources().first { $0.path == "Model/AppSettings.swift" })
        // Key 枚举里的 `static let 名字 = "…"`
        var inKey = false, count = 0
        for line in file.lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("enum Key") { inKey = true; continue }
            if inKey, t == "}" { break }
            if inKey, t.range(of: #"^static let \w+ = ""#, options: .regularExpression) != nil { count += 1 }
        }
        #expect(count == Self.currentKeys.count)
    }
}

// MARK: - ④⑤ 扫描

@Suite("去掉简洁模式：源码和字符串表里搜不到")
struct NoSimpleModeScanTests {
    @Test("app/Yilan 下搜不到 simpleMode（retiredKeys 那一行除外）、FeatureGate、AppFeature、has(.（SM-34）")
    func sourceScan() throws {
        let files = try T5.sources()
        #expect(files.count > 50)
        var offenders: [String] = []
        for (path, lines) in files {
            for (n, line) in lines.enumerated() {
                let hit = line.range(of: "simplemode", options: .caseInsensitive) != nil && !line.contains("static let retiredKeys")
                    || line.contains("FeatureGate") || line.contains("AppFeature") || line.contains("has(.")
                if hit { offenders.append("\(path):\(n + 1): \(line.trimmingCharacters(in: .whitespaces))") }
            }
        }
        #expect(offenders.isEmpty, "还有简洁模式的代码：\n\(offenders.joined(separator: "\n"))")
    }

    @Test("Localizable.xcstrings 的键和中英文值里搜不到「简洁模式」「Simple Mode」（SM-07、SM-23）")
    func stringTableScan() throws {
        let dir = ProcessInfo.processInfo.environment["YILAN_RESOURCES_DIR"].map(URL.init(fileURLWithPath:))
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Yilan/Resources")
        // 整个文件按文字搜：键、各语言的值、单复数变体都在里面
        let text = try String(contentsOf: dir.appendingPathComponent("Localizable.xcstrings"), encoding: .utf8)
        #expect(!text.contains("简洁模式"))
        #expect(text.range(of: "Simple Mode", options: .caseInsensitive) == nil)
        // 「0.5 的新变化」卡片的正文换成了 SM-T04 的整句
        let json = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: Any])
        let card = "按 G 切换到图标视图，一屏看很多张，可以选中多张一起删除或拷贝。在图片上点右键能直接操作。"
        let en = ((((strings[card] as? [String: Any])?["localizations"] as? [String: Any])?["en"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
        #expect(en == "Press G for Icon View to see many photos at once and select several to delete or copy together. Right-click a photo for quick actions.")
        // 「打开设置」：卡片上那个按钮去掉了（SM-25）；D4-1 常用文件夹的提示条又用上这几个字（TF-T24 至 TF-T26，链接到「设置 › 通用」），不再算去掉的
        for gone in ["撤销上一次删除", "保护", "保护 %lld 项"] { #expect(strings[gone] == nil, "\(gone)") }
    }
}
