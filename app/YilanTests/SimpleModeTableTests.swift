import AppKit
import Foundation
import Testing
@testable import Yilan

// 简洁模式统一维护（v0.6 PRD 4.7、spec SM-22 至 SM-24；v0.5 PRD 4.3）：
// 1. 功能归类表：每个 AppFeature 在简洁模式里保留还是收起、撤销记录作不作废，和 PRD 的两张表逐行一致
// 2. 入口表：v0.5 已有的入口在完整 / 简洁两种模式下各跑一遍（v0.6 的入口在接入时补进来）
// 3. 源码扫描：除定义处和两处开关本身外，没有地方直接读简洁模式的开关
// 4. 菜单快照：右键菜单、菜单栏「文件」「显示」在两种模式下的完整条目，和 Snapshots/ 里的文字逐行比对
// 文件操作都在临时目录的样例副本上做

// MARK: - 1. 功能归类表

/// PRD 的表：功能、出处、简洁模式里怎样、撤销记录作不作废
private let featureTable: [(feature: AppFeature, source: String, rule: SimpleModeRule, discardsUndo: Bool)] = [
    (.rating, "v0.5 PRD 4.3 评星", .hidden, true),
    (.edit, "v0.5 PRD 4.3 编辑（含 RAW 导出为 JPEG、PV 气泡里的导出按钮）", .hidden, true),
    (.transfer, "v0.5 PRD 4.3 复制 / 移动到文件夹；撤销保留（v0.6 PRD 第 6 节缺口④）", .hidden, false),
    (.filter, "v0.5 PRD 4.3 仍然保留：筛选按钮和面板（按格式）", .kept, false),
    (.wallpaper, "v0.6 PRD 4.7 设为桌面壁纸", .kept, false),
    (.share, "v0.6 PRD 4.7 共享", .kept, false),
    (.openWith, "v0.6 PRD 4.7 打开方式", .kept, false),
    (.finderTags, "v0.6 PRD 4.7 访达标签：色点、信息面板、拷贝信息、筛选（只读的部分）", .hidden, true),
    (.finderTagEditing, "v0.6 PRD 4.7 访达标签：右键色点、标签菜单、⌃ 快捷键、撤销作废（写的部分）", .hidden, true),
    (.protectionBadge, "v0.6 PRD 4.7 小锁、已保护、筛选「已保护」", .kept, false),
    (.protectionToggle, "v0.6 PRD 4.7 保护 / 取消保护（撤销作废，缺口④）", .hidden, true),
    (.protectedDeleteGuard, "v0.6 PRD 4.7 删除确认框对受保护照片的提醒和勾选", .kept, false),
    (.cameraPreviewHint, "v0.6 PRD 4.7 黄色预览角标、标注和气泡", .kept, false),
]

@Suite("简洁模式：功能归类表")
struct SimpleModeFeatureTableTests {
    @Test("每个功能的归类和 PRD 的表一致；表里正好是全部功能，不多不少（SM-23）")
    func table() {
        for row in featureTable {
            #expect(row.feature.inSimpleMode == row.rule, "\(row.feature)：\(row.source)")
            #expect(row.feature.discardsUndoOnSimpleMode == row.discardsUndo, "\(row.feature)：\(row.source)")
            #expect(FeatureGate.full.allows(row.feature))
            #expect(FeatureGate(simpleMode: true).allows(row.feature) == (row.rule == .kept))
        }
        let listed = featureTable.map(\.feature)
        #expect(Set(listed).count == listed.count)
        #expect(Set(listed) == Set(AppFeature.allCases))
    }

    @Test("撤销记录：评星、编辑作废；删除、移动到文件夹保留（v0.5 T2-07、T2-14；v0.6 SM-18）")
    @MainActor
    func undoEntries() throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        let model = try T5.model(folder)
        let item = try #require(model.current)
        let entries: [UndoHistory.Entry] = [
            .trashBatch([]),
            .rating(RatingChange(item: item, old: 0, new: 3)),
            .ratingBatch(RatingBatchUndo(id: 1, changes: [])),
            .moveBatch([]),
            .edit(.copy(original: item, created: folder.appendingPathComponent("copy.jpg"), sidecar: nil)),
        ]
        #expect(entries.map(\.feature) == [nil, .rating, .rating, .transfer, .edit])
        for entry in entries { model.undoHistory.push(entry) }
        model.setSimpleMode(true)
        #expect(model.undoHistory.entries == [.trashBatch([]), .moveBatch([])])
        // 关掉简洁模式不会把记录找回来
        model.setSimpleMode(false)
        #expect(model.undoHistory.entries == [.trashBatch([]), .moveBatch([])])
    }
}

// MARK: - 2. 入口表

/// 一行：哪个功能（nil = 不属于任何可收起的功能，任何模式都有）、哪个入口、怎么检查「这个入口在 / 有反应」
private struct EntryRow: Sendable {
    let feature: AppFeature?
    let entry: String
    /// 用哪些样例
    var files: [String] = ["aurora.jpg", "IMG_2034.jpg", "harbor_night.png"]
    /// 额外放进去的假 RAW
    var fakeRaw = false
    /// 给第一个文件写上「红色」「代码」两个标签（测试夹具）
    var tagged = false
    /// 把第一个文件锁上（测试夹具，结束时解锁）
    var locked = false
    /// 切换模式之前（完整功能下）先做的准备
    var prepare: @MainActor @Sendable (BrowserModel) async throws -> Void = { _ in }
    /// 入口在 / 有反应时返回 true
    let check: @MainActor @Sendable (BrowserModel) async throws -> Bool
    /// 简洁模式里收起时，检查过程中文件夹里的文件不能有任何变化
    var touchesFiles = false
}

@MainActor
private func key(_ code: UInt16, _ chars: String, _ mods: NSEvent.ModifierFlags = []) throws -> NSEvent { try T5.key(code, chars, mods) }

@MainActor
private func settle(_ m: BrowserModel) async {
    await m.ratingWriter.waitUntilIdle()
    _ = await T5.waitFor { m.pendingRatingWrites == 0 && m.ratingBatches.isEmpty }
}

private let entryRows: [EntryRow] = [
    // 评星（v0.5 PRD 4.3 第一行）
    EntryRow(feature: .rating, entry: "画廊视图数字键评星", check: { m in
        _ = m.handleKey(try key(T5.digitKeyCodes[4]!, "4"))
        await settle(m)
        return m.ratings[m.current!.url] == 4
    }, touchesFiles: true),
    EntryRow(feature: .rating, entry: "按数字键的闪现", check: { m in
        _ = m.handleKey(try key(T5.digitKeyCodes[3]!, "3"))
        let flashed = m.ratingFlash != nil
        await settle(m)
        return flashed
    }, touchesFiles: true),
    EntryRow(feature: .rating, entry: "「文件 › 评星」子菜单的动作", check: { m in
        m.rateCurrent(2, fromKeyboard: false)
        await settle(m)
        return m.ratings[m.current!.url] == 2
    }, touchesFiles: true),
    EntryRow(feature: .rating, entry: "图标视图数字键（单选）", prepare: { m in m.setViewMode(.grid) }, check: { m in
        m.gridClick(m.items[1].url, command: false, shift: false)
        _ = m.handleKey(try key(T5.digitKeyCodes[5]!, "5"))
        await settle(m)
        return m.ratings[m.items[1].url] == 5
    }, touchesFiles: true),
    EntryRow(feature: .rating, entry: "图标视图批量评星（多选）", prepare: { m in m.setViewMode(.grid) }, check: { m in
        m.selectAllInGrid()
        _ = m.handleKey(try key(T5.digitKeyCodes[1]!, "1"))
        await settle(m)
        return m.allItems.allSatisfy { m.ratings[$0.url] == 1 }
    }, touchesFiles: true),
    EntryRow(feature: .rating, entry: "信息行、信息面板、计数里的当前星级", prepare: { m in
        m.rateCurrent(4, fromKeyboard: false)
        await settle(m)
    }, check: { m in m.currentRating == 4 }),
    EntryRow(feature: .rating, entry: "筛选面板的星级部分", check: { m in
        m.setRatingCriterion(.stars(3))
        return m.browseFilter.rating.isActive
    }),
    EntryRow(feature: .rating, entry: "打开简洁模式时正在生效的星级条件（格式条件另见筛选一行）", prepare: { m in
        m.setRatingCriterion(.unrated)
    }, check: { m in m.browseFilter.rating.isActive }),
    EntryRow(feature: .rating, entry: "快捷键页的「评星」一组", check: { m in
        ShortcutsPane.sections(m.features).contains { $0.id == "评星" }
    }),
    EntryRow(feature: .rating, entry: "评星的撤销记录", prepare: { m in
        m.rateCurrent(3, fromKeyboard: false)
        await settle(m)
    }, check: { m in m.undoHistory.entries.contains { $0.feature == .rating } }),

    // 编辑（v0.5 PRD 4.3 第二行）
    EntryRow(feature: .edit, entry: "E 快捷键进入编辑（编辑按钮、拉直都在编辑里）", check: { m in
        _ = await T5.waitFor { m.displayed != nil }
        _ = m.handleKey(try key(14, "e"))
        return m.edit != nil
    }),
    EntryRow(feature: .edit, entry: "右键菜单的「编辑」", check: { m in
        m.fileMenu(.single).contains { $0.action == .edit }
    }),
    EntryRow(feature: .edit, entry: "旋转显示后出现的「保存旋转」", check: { m in
        _ = await T5.waitFor { m.displayed != nil }
        _ = m.handleKey(try key(15, "r"))
        return m.showsSaveRotation
    }),
    EntryRow(feature: .edit, entry: "RAW 的「导出为 JPEG」（右键菜单、「⋯」菜单、能不能导出）", files: [], fakeRaw: true, check: { m in
        _ = await T5.waitFor { m.showingCameraPreview }
        let menus = [FileMenuContext.single, .more].allSatisfy { c in m.fileMenu(c).contains { $0.action == .exportJPEG } }
        return menus && m.canExportCurrent
    }),
    EntryRow(feature: .edit, entry: "快捷键页的「编辑」「把 RAW 导出为 JPEG」", check: { m in
        let ids = ShortcutsPane.sections(m.features).flatMap { $0.rows.map(\.id) }
        return ids.contains("编辑") && ids.contains("把 RAW 导出为 JPEG")
    }),

    // 复制 / 移动到文件夹（v0.5 PRD 4.3 第三行）
    EntryRow(feature: .transfer, entry: "画廊右键菜单的「复制到 / 移动到文件夹…」", check: { m in
        let actions = m.fileMenu(.single).compactMap(\.action)
        return actions.contains(.copyTo) && actions.contains(.moveTo)
    }),
    EntryRow(feature: .transfer, entry: "图标视图右键菜单（单选、多选）的「复制到 / 移动到文件夹…」", prepare: { m in m.setViewMode(.grid) }, check: { m in
        m.gridClick(m.items[0].url, command: false, shift: false)
        let single = m.fileMenu(.gridItem).contains { $0.action == .copyTo }
        m.selectAllInGrid()
        let multi = m.fileMenu(.gridItem).contains { $0.action == .moveTo }
        return single && multi
    }),

    // 筛选：保留（v0.5 PRD 4.3「仍然保留的」）
    EntryRow(feature: .filter, entry: "⌘F 打开筛选面板", check: { m in
        _ = m.handleKey(try key(3, "f", .command))
        return m.filterPanelOpen
    }),
    EntryRow(feature: .filter, entry: "按格式筛选；打开简洁模式时格式条件保留", prepare: { m in
        var f = BrowseFilter()
        f.format.selected = [.png]
        m.setBrowseFilter(f)
    }, check: { m in m.browseFilter.format.selected == [.png] && m.items.count == 1 }),
    EntryRow(feature: .filter, entry: "快捷键页的「打开 / 关闭筛选面板」", check: { m in
        ShortcutsPane.sections(m.features).flatMap { $0.rows.map(\.id) }.contains("打开 / 关闭筛选面板")
    }),

    // 设为桌面壁纸：保留（v0.6 PRD 4.7、spec WP7-01）
    EntryRow(feature: .wallpaper, entry: "右键菜单（画廊、图标视图）和「文件」菜单的「设为桌面壁纸」", check: { m in
        let gallery = m.fileMenu(.single).contains { $0.action == .setWallpaper && $0.enabled }
        let bar = m.fileMenu(.menuBarFile).contains { $0.action == .setWallpaper }
        m.setViewMode(.grid)
        m.gridClick(m.items[0].url, command: false, shift: false)
        let grid = m.fileMenu(.gridItem).contains { $0.action == .setWallpaper }
        return gallery && bar && grid && m.canSetWallpaper
    }),

    // 访达标签（只读的部分）：收起（v0.6 PRD 4.7、spec SM-04 至 SM-06、SM-10）
    EntryRow(feature: .finderTags, entry: "缩略图和信息行的色点、信息面板的「标签」一组", tagged: true, check: { m in
        let item = try #require(m.allItems.first { $0.name == "aurora.jpg" })
        return !FinderTags.dotColors(m.thumbnailTags[item.url] ?? []).isEmpty && !m.displayedTags(for: item).isEmpty
    }),
    EntryRow(feature: .finderTags, entry: "「拷贝信息」里的标签一行", tagged: true, check: { m in
        m.setInfoVisible(true)
        _ = await T5.waitFor { m.info != nil }
        return m.copyInfoText()?.contains(String(localized: "标签：\("红色、代码")", comment: "拷贝信息里的标签行（TX-G30）；%@ 是标签名")) == true
    }),
    EntryRow(feature: .finderTags, entry: "筛选面板的「标签」分区；打开简洁模式时正在生效的标签条件", tagged: true, prepare: { m in
        if let red = m.filterFacets.presentTags.first { m.toggleTagFilter(red) }
    }, check: { m in !m.filterFacets.presentTags.isEmpty && m.browseFilter.tags.isActive }),

    // 访达标签（写的部分）：收起（v0.6 PRD 4.7、spec SM-07 至 SM-09、SM-11）
    EntryRow(feature: .finderTagEditing, entry: "右键菜单的色点一排和「标签…」、菜单栏「文件 › 标签」", check: { m in
        let row = m.fileMenu(.single).contains { if case .tagRow = $0.kind { true } else { false } }
        let panel = m.fileMenu(.single).contains { $0.action == .tagsPanel }
        let bar = m.fileMenu(.menuBarFile).contains { $0.title == String(localized: "标签") }
        return row && panel && bar
    }),
    EntryRow(feature: .finderTagEditing, entry: "⌃1–⌃7、⌃0 打标签（按键被吃掉，简洁模式里文件不变）", check: { m in
        _ = m.handleKey(try key(18, "1", .control))
        _ = await T5.waitFor { !m.tagWriteBusy }
        return m.tagMark(.color(.red)) == .all
    }, touchesFiles: true),
    EntryRow(feature: .finderTagEditing, entry: "快捷键页的「标签」一组", check: { m in
        ShortcutsPane.sections(m.features).contains { $0.id == "标签" }
    }),

    // 保护标记：保留（v0.6 PRD 4.7、spec LK6、SM-12、SM-13）
    EntryRow(feature: .protectionBadge, entry: "小锁、信息面板和「拷贝信息」的保护一行、筛选的「已保护」", locked: true, check: { m in
        _ = await T5.waitFor { !m.protectedURLs.isEmpty }
        let item = try #require(m.allItems.first { $0.name == "aurora.jpg" })
        m.select(m.items.firstIndex(of: item))
        let shown = m.currentIsProtected && m.copyInfoProtectionLine != nil
        m.toggleProtectionFilter()
        return shown && m.filterFacets.hasProtected && m.items.map(\.name) == ["aurora.jpg"]
    }),

    // 相机预览图提示：保留（v0.6 PRD 4.7、spec PV1-05）；气泡里的导出按钮属于编辑（PV2-05）
    EntryRow(feature: .cameraPreviewHint, entry: "黄色「预览」角标、可点的黄标和气泡", files: [], fakeRaw: true, check: { m in
        _ = await T5.waitFor { m.showingCameraPreview }
        let item = try #require(m.current)
        let image = try #require(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        let badge = m.typeBadge(for: item, thumbnail: Thumbnail(image: image, duration: nil)) == .cameraPreview
        m.toggleCameraPreviewPopover(now: .distantFuture)
        return badge && m.cameraPreviewPopoverOpen
    }),
    EntryRow(feature: .edit, entry: "相机预览图气泡里的「导出为 JPEG」按钮", files: [], fakeRaw: true, check: { m in
        _ = await T5.waitFor { m.showingCameraPreview }
        return m.cameraPreviewPopoverContent.showsExport
    }),

    // 共享、打开方式：保留（v0.6 PRD 4.7、spec SH1-06、OW1-09）
    EntryRow(feature: .share, entry: "右键菜单和「文件」菜单的「共享…」", check: { m in
        let bar = m.fileMenu(.menuBarFile).contains { $0.action == .share && $0.enabled }
        m.perform(.share)
        let fake = try #require(m.handOff as? FakeFileHandOff)
        return bar && m.fileMenu(.single).contains { $0.action == .share && $0.enabled } && fake.shared.count == 1
    }),
    EntryRow(feature: .openWith, entry: "右键菜单和「文件」菜单的「打开方式」子菜单", check: { m in
        let has = [FileMenuContext.single, .menuBarFile].allSatisfy { c in m.fileMenu(c).contains { $0.kind == .openWithMenu && $0.enabled } }
        return has && m.openWithItems().contains { if case .action(.openWithApp) = $0.kind { true } else { false } }
    }),

    // 其余保留的（v0.5 PRD 4.3「仍然保留的」）：不属于任何可收起的功能
    EntryRow(feature: nil, entry: "只改显示的旋转 R", check: { m in
        _ = m.handleKey(try key(15, "r"))
        return m.rotation == 1
    }),
    EntryRow(feature: nil, entry: "信息面板 I", check: { m in
        _ = m.handleKey(try key(34, "i"))
        return m.infoVisible
    }),
    EntryRow(feature: nil, entry: "G 切换到图标视图", check: { m in
        _ = m.handleKey(try key(5, "g"))
        return m.isGrid
    }),
    EntryRow(feature: nil, entry: "⌘2「只看图片」类型切换", files: ["aurora.jpg", "river.mp4"], check: { m in
        _ = m.handleKey(try key(19, "2", .command))
        return m.items.count == 1
    }),
    EntryRow(feature: nil, entry: "右键菜单的拷贝（按住 ⌥ 拷贝文件路径）、在访达中显示、移到废纸篓", check: { m in
        let menu = m.fileMenu(.single)
        let actions = menu.compactMap(\.action)
        let copyPath = menu.first { $0.action == .copy }?.alternate?.action == .copyPath
        return [.copy, .reveal, .trash].allSatisfy(actions.contains) && copyPath
    }),
]

/// 已经登记归类、但这一版还没做出来的功能（AppFeature.isBuilt 为 false）。做完一个就把它的入口补进 entryRows，并从这里去掉
private let featuresWithoutEntries: Set<AppFeature> = [
    .protectionToggle, .protectedDeleteGuard,
]

@Suite("简洁模式：逐个入口核对（两种模式各一遍）")
struct SimpleModeEntryTableTests {
    @Test("入口表：完整功能下都在；简洁模式里收起的不出现、不响应、不改文件，保留的照常（SM-24、v0.5 PRD 4.3）",
          arguments: entryRows.indices)
    @MainActor
    func entry(_ index: Int) async throws {
        let row = entryRows[index]
        let expectedInSimple = row.feature.map { $0.inSimpleMode == .kept } ?? true
        var results: [String] = []
        for simple in [false, true] {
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
            let m = try T5.model(folder)
            _ = await T5.waitFor { m.ratingsLoaded && m.tagsLoaded }
            try await row.prepare(m)
            m.setSimpleMode(simple)
            let before = try T5.snapshot(folder)
            let present = try await row.check(m)
            let expected = simple ? expectedInSimple : true
            #expect(present == expected, "\(row.entry)：\(simple ? "简洁模式" : "完整功能")")
            if simple, !expected, row.touchesFiles {
                #expect(try T5.snapshot(folder) == before, "\(row.entry)：简洁模式里改了文件")
            }
            results.append(present ? "有" : "没有")
        }
        print("SM-TABLE | \(row.feature.map { "\($0)" } ?? "（任何模式）") | \(row.entry) | 完整：\(results[0]) | 简洁：\(results[1])")
    }

    @Test("表里覆盖的功能 + 还没做入口的功能 = 全部功能（SM-23）")
    func coverage() {
        let covered = Set(entryRows.compactMap(\.feature))
        #expect(featuresWithoutEntries == Set(AppFeature.allCases.filter { !$0.isBuilt }))
        #expect(covered.isDisjoint(with: featuresWithoutEntries))
        #expect(covered.union(featuresWithoutEntries) == Set(AppFeature.allCases))
    }
}

// MARK: - 3. 源码扫描

@Suite("简洁模式：只有一处定义（源码扫描）")
struct SimpleModeSourceScanTests {
    /// 只有这几个文件可以出现简洁模式开关和旧名字：定义处、存储、模型上的闸门
    static let allowedFiles: Set<String> = ["Model/AppFeature.swift", "Model/AppSettings.swift", "Model/BrowserModel+Features.swift"]
    /// 这两个文件里，开关本身那几行用行内标记认出来（设置页、菜单栏「显示 › 简洁模式」，PRD 第 6 节缺口⑤）
    static let switchFiles: Set<String> = ["Views/SettingsView.swift", "App/YilanApp.swift"]
    static let switchMarker = "// simple-mode-switch"
    /// 已经去掉的旧名字：再出现就是又开始分散判断了
    static let retiredNames = ["featureRating", "featureFilter", "featureEdit", "ratingEnabled", "editEnabled",
                               "filterEnabled", "transferEnabled", "exportEnabled", "showsRatingUI"]
    /// AppFeature 的登记用词（不是开关）：扫描前先去掉
    static let vocabulary = ["discardsUndoOnSimpleMode", "inSimpleMode", "SimpleModeRule"]

    /// 源码目录：scripts/run-tests.sh 把 app/Yilan 镜像到 /tmp（测试宿主读「桌面」要等系统授权）
    static var sourceRoot: URL {
        ProcessInfo.processInfo.environment["YILAN_SOURCE_DIR"].map(URL.init(fileURLWithPath:))
            ?? MetaFixtures.appDir.appendingPathComponent("Yilan")
    }

    static func sources() throws -> [(path: String, lines: [String])] {
        let root = sourceRoot.standardizedFileURL.resolvingSymlinksInPath()
        let walker = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var result: [(String, [String])] = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            let path = String(url.standardizedFileURL.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
            result.append((path, try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")))
        }
        return result.sorted { $0.0 < $1.0 }
    }

    @Test("除定义处和两处开关本身外，搜不到直接判断简洁模式开关的代码，也没有旧的分散属性（SM-22）")
    func scan() throws {
        let files = try Self.sources()
        // 镜像是完整的：至少有这几个文件
        let paths = Set(files.map(\.path))
        #expect(files.count > 50)
        #expect(Self.allowedFiles.isSubset(of: paths) && Self.switchFiles.isSubset(of: paths))
        var offenders: [String] = []
        var markedLines: [String: Int] = [:]
        for (path, lines) in files where !Self.allowedFiles.contains(path) {
            for (n, line) in lines.enumerated() {
                var text = line
                for word in Self.vocabulary { text = text.replacingOccurrences(of: word, with: "") }
                let mentionsSwitch = text.range(of: "simplemode", options: .caseInsensitive) != nil
                let retired = Self.retiredNames.contains { text.contains($0) }
                guard mentionsSwitch || retired else { continue }
                if Self.switchFiles.contains(path), line.contains(Self.switchMarker), !retired {
                    markedLines[path, default: 0] += 1
                    continue
                }
                offenders.append("\(path):\(n + 1): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        #expect(offenders.isEmpty, "直接判断简洁模式开关的地方：\n\(offenders.joined(separator: "\n"))")
        // 开关本身：设置页两行（能不能拨、开关）、菜单栏两行（开关、能不能拨）。标记只能用在开关上，多了说明被拿去绕过扫描
        #expect(markedLines == ["Views/SettingsView.swift": 2, "App/YilanApp.swift": 2])
    }
}

// MARK: - 4. 菜单快照

/// 快照文件跟着测试包走（xcodegen 把 YilanTests/Snapshots/*.txt 放进测试包的资源），读的时候不碰「桌面」
private final class SnapshotBundle {}

private func shortcutText(_ k: MenuShortcut?) -> String {
    guard let k else { return "" }
    return "  [" + (k.control ? "⌃" : "") + (k.command ? "⌘" : "") + (k.shift ? "⇧" : "") + (k.option ? "⌥" : "")
        + (k.key == "\u{8}" ? "⌫" : k.key) + "]"
}

/// 菜单清单的文字快照：一项一行；子菜单缩进列出；按住 ⌥ 时的备用项写在下一行，前面标「⌥ →」
@MainActor
private func snapshotLines(_ items: [FileMenuItem], indent: String = "") -> [String] {
    var out: [String] = []
    for item in items {
        let gray = item.enabled ? "" : "  [灰]"
        switch item.kind {
        case .separator:
            out.append(indent + "—")
        case .action:
            out.append(indent + item.title + shortcutText(item.shortcut) + gray)
            if let alt = item.alternate { out.append(indent + "    ⌥ → " + alt.title + shortcutText(alt.shortcut) + gray) }
        case .submenu(let children):
            out.append(indent + item.title + "  ▸" + gray)
            out += snapshotLines(children, indent: indent + "    ")
        case .openWithMenu:
            // 内容打开时才查（依赖本机装了什么应用），快照里只记这一行
            out.append(indent + item.title + "  ▸" + gray)
        case .tagRow(let dots):
            out.append(indent + "<色点一排 " + dots.map { "\($0.color)" + ($0.mark == .all ? "✓" : $0.mark == .some ? "–" : "") }.joined(separator: " ") + ">" + gray)
        }
    }
    return out
}

@MainActor
private func snapshotLines(_ menu: NSMenu, indent: String = "") -> [String] {
    var out: [String] = []
    for item in menu.items where !item.isHidden {
        if item.isSeparatorItem { out.append(indent + "—"); continue }
        var s = indent + item.title
        if !item.keyEquivalent.isEmpty {
            let m = item.keyEquivalentModifierMask
            let mods = (m.contains(.control) ? "⌃" : "") + (m.contains(.option) ? "⌥" : "") + (m.contains(.shift) ? "⇧" : "") + (m.contains(.command) ? "⌘" : "")
            s += "  [\(mods)\(item.keyEquivalent == "\u{8}" ? "⌫" : item.keyEquivalent)]"
        }
        if item.state == .on { s += "  [✓]" }
        if !item.isEnabled { s += "  [灰]" }
        out.append(s)
        // 「打开最近使用」的内容随最近打开的文件夹变，不进快照
        if let sub = item.submenu, item.title != String(localized: "打开最近使用") { out += snapshotLines(sub, indent: indent + "    ") }
    }
    return out
}

/// 和快照文件比对。实际内容总是写到 /tmp/yilan-snapshots-actual/，改了菜单时把它拷回 app/YilanTests/Snapshots/ 再评审
private func compareSnapshot(_ name: String, _ lines: [String]) throws {
    let text = lines.joined(separator: "\n") + "\n"
    let out = URL(fileURLWithPath: "/tmp/yilan-snapshots-actual")
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    try text.write(to: out.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
    let url = try #require(Bundle(for: SnapshotBundle.self).url(forResource: name, withExtension: "txt"), "缺快照文件 \(name).txt")
    let expected = try String(contentsOf: url, encoding: .utf8)
    if expected != text {
        let a = expected.components(separatedBy: "\n"), b = text.components(separatedBy: "\n")
        let firstDiff = zip(a, b).enumerated().first { $0.element.0 != $0.element.1 }.map { "第 \($0.offset + 1) 行：快照「\($0.element.0)」，实际「\($0.element.1)」" }
            ?? "行数不同：快照 \(a.count) 行，实际 \(b.count) 行"
        Issue.record("\(name) 和快照不一致（实际内容在 /tmp/yilan-snapshots-actual/\(name).txt）。\(firstDiff)")
    }
}

/// 快照里的文字是中文界面的；界面是别的语言时不比对
private var chineseUI: Bool { Bundle.main.preferredLocalizations.first == "zh-Hans" }

@Suite("简洁模式：菜单快照", .serialized)
struct SimpleModeMenuSnapshotTests {
    @Test("右键菜单和「⋯」菜单：画廊（图片、RAW、视频、出错卡片）、图标（单张图片、单张 RAW、多张、没有选中），完整 / 简洁各一份（SM-24）")
    @MainActor
    func contextMenus() async throws {
        guard chineseUI else { return }
        for simple in [false, true] {
            var out: [String] = []
            func dump(_ label: String, _ m: BrowserModel, _ contexts: [FileMenuContext]) {
                for c in contexts {
                    out.append("## \(label) · \(c)")
                    out += snapshotLines(m.fileMenu(c))
                    out.append("")
                }
            }
            let dir = try MetaFixtures.copy(["aurora.jpg", "river.mp4", "broken.jpg", "IMG_2034.jpg"])
            let jpeg = try Data(contentsOf: MetaFixtures.sample.appendingPathComponent("aurora.jpg"))
            try (Data((0..<4096).map { UInt8($0 % 251) }) + jpeg + Data((0..<8192).map { UInt8($0 % 251) }))
                .write(to: dir.appendingPathComponent("DSC_0001.x3f"))
            let m = try T5.model(dir)
            m.setSimpleMode(simple)
            func pick(_ name: String) async {
                m.select(m.items.firstIndex { $0.name == name })
                await T5.waitFor { m.displayedItem == m.current || m.failure != nil }
                try? await Task.sleep(for: .milliseconds(200))
            }
            await pick("aurora.jpg")
            dump("画廊 · 图片", m, [.single, .more])
            await pick("DSC_0001.x3f")
            await T5.waitFor { m.showingCameraPreview }
            dump("画廊 · RAW（相机预览图）", m, [.single, .more])
            await pick("river.mp4")
            dump("画廊 · 视频", m, [.single, .more])
            await pick("broken.jpg")
            await T5.waitFor { m.failure != nil }
            dump("画廊 · 出错卡片", m, [.single, .more])
            m.setViewMode(.grid)
            m.gridClick(try #require(m.items.first { $0.name == "aurora.jpg" }).url, command: false, shift: false)
            dump("图标 · 单张图片", m, [.gridItem, .more])
            m.gridClick(try #require(m.items.first { $0.name == "DSC_0001.x3f" }).url, command: false, shift: false)
            dump("图标 · 单张 RAW", m, [.gridItem, .more])
            m.selectAllInGrid()
            dump("图标 · 多张", m, [.gridItem, .more])
            m.deselectAllInGrid()
            dump("图标 · 没有选中", m, [.gridItem, .more])
            try compareSnapshot("snapshot-context-\(simple ? "simple" : "full")", out)
        }
    }

    @Test("菜单栏「文件」「显示」：完整 / 简洁各一份（没有打开文件夹时，SM-24）")
    @MainActor
    func menuBar() async throws {
        guard chineseUI else { return }
        // 测试宿主就是一览本身，用的是共享的模型和设置。只在它用单独的设置存储时才切换（project.yml 里测试的启动参数），
        // 绝不改本机真实的设置
        try #require(AppDefaults.domainName == "yilan-test-host", "测试宿主没有用单独的设置存储，不切换简洁模式")
        let model = BrowserModel.shared
        let original = model.features.simpleMode
        defer { model.setSimpleMode(original) }
        func top(_ title: String) throws -> NSMenu {
            let menu = try #require(NSApp.mainMenu?.items.first { $0.title == title }?.submenu)
            // SwiftUI 在菜单要打开时才刷新内容：模拟一次「将要打开」
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.delegate?.menuWillOpen?(menu)
            menu.update()
            menu.delegate?.menuDidClose?(menu)
            return menu
        }
        for simple in [false, true] {
            model.setSimpleMode(simple)
            try? await Task.sleep(for: .milliseconds(600))
            let lines = ["## 文件"] + snapshotLines(try top(String(localized: "文件")))
                + ["", "## 显示"] + snapshotLines(try top(String(localized: "显示")))
            try compareSnapshot("snapshot-menubar-\(simple ? "simple" : "full")", lines)
        }
    }
}
