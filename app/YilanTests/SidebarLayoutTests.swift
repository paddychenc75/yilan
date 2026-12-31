import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import Yilan

// v0.8 边栏的停靠、自动收起、临时浮出（SidebarLayout.decide，技术方案第二部分做法 A3）和顶部栏左边（SB-07、SB-20、SB-22 至 SB-49）

private func decide(_ window: CGFloat, width: CGFloat = 232, user: Bool = true, info: Bool = false,
                    suppressed: Bool = false, overlay: Bool = false) -> SidebarPresentation {
    SidebarLayout.decide(.init(windowWidth: window, width: width, userWantsVisible: user, infoPanelOpen: info,
                               suppressed: suppressed, overlayRequested: overlay))
}

@Suite("边栏：停靠、自动收起、临时浮出")
struct SidebarLayoutTests {
    @MainActor @Test("底栏图文能放进默认宽度，收窄、浮出或禁用不撑高按钮")
    func footerActions() {
        let footer = SidebarFooterActions(onSettings: {}, onShortcuts: {})
        let natural = NSHostingView(rootView: footer).fittingSize
        // 两个 32 点图标按钮，中间至少 4，两端各补 2。反馈层内缩后直径为 28。
        let compact = CGSize(width: 2 * 32 + 4 + 2 * 2, height: 32)
        #expect(NSHostingView(rootView: footer.compact).fittingSize == compact)
        #expect(NSHostingView(rootView: footer.compact.disabled(true)).fittingSize == compact)
        #expect(YilanMetrics.row - 2 * YilanMetrics.itemInset == 28)
        #expect(natural.width > compact.width)
        #expect(natural.width <= 232 - 20)
        for floating in [false, true] {
            for width: CGFloat in [180, 232, 360] {
                let bar = SidebarGlassGeometry(width: width, windowHeight: 800, floating: floating)
                let available = bar.frame.width - bar.contentInsets.leading - bar.contentInsets.trailing
                let row = footer.frame(width: available)
                let expected = CGSize(width: available, height: YilanMetrics.row)
                #expect(NSHostingView(rootView: row).fittingSize == expected)
                #expect(NSHostingView(rootView: row.disabled(true)).fittingSize == expected)
            }
        }
    }

    @Test("VA3-18：欢迎页独立停靠，最窄 640 留出 432 点主区，800 起切换到 232 点")
    func welcomeWidths() {
        for width: CGFloat in [640, 799, 800, 984, 1280] {
            let input = SidebarLayout.Input(windowWidth: width, width: 360, userWantsVisible: false,
                                            overlayRequested: true, welcomeVisible: true)
            let panel = SidebarLayout.decide(input)
            #expect(SidebarLayout.fitsDocked(input))
            #expect(panel.docked && !panel.overlay && panel.width == (width < 800 ? 208 : 232))
            #expect(width - panel.inset >= 432)
            var collapsed = input
            collapsed.welcomeVisible = false
            let hidden = SidebarLayout.decide(collapsed)
            #expect(hidden.state == .hiddenByUser && hidden.inset == 0 && !hidden.overlay)
        }
    }

    @Test("宽度夹在 180–360，存着的越界或没有按 232（SB-07、SB-09）")
    func widthClamp() {
        #expect(SidebarLayout.clampWidth(100) == 180)
        #expect(SidebarLayout.clampWidth(500) == 360)
        #expect(SidebarLayout.clampWidth(250) == 250)
        #expect(SidebarLayout.clampWidth(.nan) == 232)
        #expect(SidebarLayout.storedWidth(nil) == 232)
        #expect(SidebarLayout.storedWidth(100) == 232)
        #expect(SidebarLayout.storedWidth(400) == 232)
        #expect(SidebarLayout.storedWidth(300) == 300)
    }

    @Test("1280 宽、默认宽度：停靠，看图区那一层 1048、看图区 1016（SB-05、SB-06、SB-196）")
    func docked1280() {
        let p = decide(1280)
        #expect(p.state == .docked)
        #expect(p.inset == 232)
        #expect(1280 - p.inset == 1048)
        #expect(p.shown && p.docked)
        let stage = StageFrame.make(windowWidth: 1280, presentation: p)
        #expect(stage.minX == 248 && stage.maxX == 1264 && stage.width == 1016)
    }

    @Test("看图区（窗口宽 − 边栏宽 − 32）不到 720 自动收起；信息面板开着时界限是 1000（SB-38 至 SB-41，通栏 984 / 1264）")
    func autoCollapse() {
        #expect(decide(984).state == .docked)          // 984 − 232 − 32 = 720
        #expect(decide(983).state == .hiddenAuto)
        #expect(decide(1264, info: true).state == .docked)
        #expect(decide(1263, info: true).state == .hiddenAuto)
        // 默认 1280 × 800 两个都开也不收（SB-40）
        #expect(decide(1280, info: true).state == .docked)
        // 拉宽回来自动回来（SB-41）
        #expect(decide(983).state == .hiddenAuto && decide(984).state == .docked)
        // 拖宽到 360：界限跟着变
        #expect(decide(1112, width: 360).state == .docked)
        #expect(decide(1111, width: 360).state == .hiddenAuto)
        // 640 宽（最窄窗口）
        #expect(decide(640).state == .hiddenAuto)
        #expect(decide(640).inset == 0)
    }

    @Test("用户收起的永远不自动打开；自动收起不改用户的选择（SB-42、SB-43）")
    func userChoice() {
        let hidden = decide(1600, user: false)
        #expect(hidden.state == .hiddenByUser)
        #expect(hidden.inset == 0)
        #expect(!hidden.shown && !hidden.docked)
        // 窄了自动收起，拉宽回来又停靠（用户的选择一直是“显示”）
        #expect(decide(800).state == .hiddenAuto)
        #expect(decide(1280).state == .docked)
    }

    @Test("自动收起时临时浮出：盖在照片上，看图区不让（SB-45、SB-46、SB-49）")
    func overlay() {
        let p = decide(800, overlay: true)
        #expect(p.state == .hiddenAuto)
        #expect(p.overlay && p.visible && p.shown)
        #expect(p.inset == 0)
        #expect(!p.docked)
        #expect(p.width == 232)
        // 拉宽到放得下：变回停靠，浮出自然没了（SB-47）
        let wide = decide(1280, overlay: true)
        #expect(wide.state == .docked && !wide.overlay)
        // v0.8 第二轮（UI-03）：窄窗里不管用户选的是什么，点边栏按钮就浮出
        #expect(decide(800, user: false, overlay: true).overlay)
        #expect(decide(800, user: false, overlay: true).state == .hiddenAuto)
        // 拉宽到放得下：回到用户原来的选择（UI-07）
        #expect(decide(1280, user: false, overlay: true).state == .hiddenByUser)
        #expect(!decide(1280, user: false, overlay: true).overlay)
    }

    @Test("铺满 / 全屏 / 幻灯片 / 编辑：不显示，退出后回到原样（SB-31、SB-32）")
    func suppressed() {
        let p = decide(1600, suppressed: true, overlay: true)
        #expect(p.state == .suppressed)
        #expect(!p.visible && p.inset == 0)
        #expect(decide(1600, suppressed: false).state == .docked)
        #expect(decide(1600, user: false, suppressed: false).state == .hiddenByUser)
    }

    @Test("左上角一组位置写死：红绿灯 20、边栏按钮 86（34 宽）、视图切换 132，开关边栏都一样（SB-195、UI-21）")
    func leadingGroup() {
        #expect(TopBarTier.barLeading == 20)
        #expect(TopBarTier.sidebarButtonX == 86 && TopBarTier.sidebarButtonWidth == 34)
        #expect(TopBarTier.viewSwitchX == 132)
        // 红绿灯 20–72，隔 14 是按钮，再隔 12 是视图切换
        #expect(TopBarTier.barLeading + 52 + TopBarTier.gap == TopBarTier.sidebarButtonX)
        #expect(TopBarTier.sidebarButtonX + TopBarTier.sidebarButtonWidth + TopBarTier.switchGap == TopBarTier.viewSwitchX)
        #expect(SidebarToggleButton.size == 34)
        // 没有视图切换时左缘 86 + 34 + 12 = 132；有视图切换时跟在它后面 12
        var w = TopBarWidths()
        #expect(TopBarTier.titleLeft(w) == 132)
        w.viewSwitch = 72
        #expect(TopBarTier.titleLeft(w) == 132 + 72 + TopBarTier.switchGap)
    }

    @Test("边栏：停靠时贴窗口左边、通顶通底；浮出时左 12、上 54、下 12，最宽 310，圆角 17，后面压暗约 27%（UI-40、UI-41、VP-24）")
    func glassGeometry() {
        let docked = SidebarGlassGeometry(width: 232, windowHeight: 800)
        #expect(docked.frame == CGRect(x: 0, y: 0, width: 232, height: 800))
        #expect(docked.contentInsets.top == SidebarGlassGeometry.dockedContentTop)
        let floating = SidebarGlassGeometry(width: 232, windowHeight: 660, floating: true)
        #expect(floating.frame == CGRect(x: 12, y: 54, width: 232, height: 594))
        #expect(SidebarGlassGeometry(width: 360, windowHeight: 660, floating: true).frame.width == 310)
        #expect(Theme.sidebarGlassRadius == 17)
        #expect(Theme.sidebarGlassTop == 54)
        #expect(abs(SidebarGlassGeometry.overlayDim - 0x44 / 255.0) < 0.001)
    }
}

@Suite("边栏一行里的位置（SB-226，画板 542）")
struct SidebarRowGeometryTests {
    @Test("VA3-20：180 点侧栏常驻滚动条，四字当前目录和计数并排，后六层仍有区分")
    @MainActor
    func narrowBranchAndCount() throws {
        let (sidebar, _) = makeSidebar(FakeSidebarDisk())
        let id = try #require(sidebar.list.roots.first?.nodeID)
        let cell = SidebarFolderCell()
        cell.configureEject(mountPoint: nil, name: "")
        let name = try #require(cell.textField)
        // 两侧各 10，系统常驻滚动条常规 17 / 小号 13，覆盖式 0。
        for width: CGFloat in [143, 147, 160] {
            cell.frame = NSRect(x: 0, y: 0, width: width, height: 32)
            var previousX: CGFloat = -1
            for depth in 0...8 {
                let current = depth == 2
                let row = SidebarRow(kind: .folder(id), name: "海岸漫游", isCurrent: current, depth: depth)
                cell.configure(row, note: nil)
                cell.setCount(current ? 9 : 0)
                cell.layoutSubtreeIfNeeded()
                #expect(name.frame.minX > previousX)
                #expect(name.frame.width >= name.intrinsicContentSize.width)
                if current {
                    let count = try #require(cell.subviews.compactMap { $0 as? NSTextField }.first { $0 !== name && !$0.isHidden })
                    #expect(name.frame.maxX <= count.frame.minX)
                    #expect(count.frame.maxX <= width)
                }
                previousX = name.frame.minX
            }
        }
    }

    @Test("行尾的数量：一到四位数、当前和非当前、最窄侧栏，数字都画得全，不压文件夹名")
    @MainActor
    func countIsNotClipped() throws {
        // 有字的列数：框只要窄一点，最后一位就会少几列
        func ink(_ field: NSTextField) throws -> Int {
            let rep = try #require(field.bitmapImageRepForCachingDisplay(in: field.bounds))
            field.cacheDisplay(in: field.bounds, to: rep)
            return (0..<rep.pixelsWide).filter { x in
                (0..<rep.pixelsHigh).contains { (rep.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.05 }
            }.count
        }
        let (sidebar, _) = makeSidebar(FakeSidebarDisk())
        let id = try #require(sidebar.list.roots.first?.nodeID)
        for width: CGFloat in [143, 147, 160, 212] {
            for current in [true, false] {
                for value in [9, 48, 128, 2048] {
                    let cell = SidebarFolderCell()
                    cell.configureEject(mountPoint: nil, name: "")
                    cell.frame = NSRect(x: 0, y: 0, width: width, height: 32)
                    cell.configure(SidebarRow(kind: .folder(id), name: "海岸漫游的一个很长的名字", isCurrent: current, depth: 2), note: nil)
                    cell.setCount(value)
                    cell.layoutSubtreeIfNeeded()
                    let name = try #require(cell.textField)
                    let count = try #require(cell.subviews.compactMap { $0 as? NSTextField }.first { $0 !== name && !$0.isHidden })
                    let roomy = NSTextField(labelWithString: count.stringValue)
                    roomy.font = count.font
                    roomy.textColor = count.textColor
                    roomy.frame = NSRect(x: 0, y: 0, width: count.frame.width + 20, height: count.frame.height)
                    let drawn = try ink(count)
                    #expect(drawn > 0)
                    #expect(drawn == (try ink(roomy)), "宽 \(width)，数量 \(value)")
                    #expect(name.frame.maxX <= count.frame.minX)
                    #expect(name.frame.width >= 40)
                    #expect(count.frame.maxX <= width)
                }
            }
        }
    }

    @Test("VA3-20：深层目录只缩进内容，空白处没有连接竖线，当前行仍整行高亮")
    @MainActor
    func clearBranchGutter() throws {
        let (sidebar, _) = makeSidebar(FakeSidebarDisk())
        let id = try #require(sidebar.list.roots.first?.nodeID)
        let delegate = SidebarOutline.Coordinator(sidebar: sidebar)
        let outline = SidebarOutlineView()
        for (width, depth) in [(160, 8), (212, 4)] {
            let model = SidebarRow(kind: .folder(id), name: "晨光", depth: depth)
            let item = SidebarItem(key: .folder(id), row: model)
            let row = try #require(delegate.outlineView(outline, rowViewForItem: item) as? SidebarRowView)
            row.frame = NSRect(x: 0, y: 0, width: CGFloat(width), height: 32)
            let cell = SidebarFolderCell()
            cell.frame = row.bounds
            cell.configure(model, note: nil)
            cell.configureEject(mountPoint: nil, name: model.name)
            cell.layoutSubtreeIfNeeded()
            let offset = SidebarIndent.offset(depth: depth, width: CGFloat(width))
            let name = try #require(cell.textField)
            #expect(name.frame.minX + SidebarFolderCell.textFieldInset == 14 + offset + SidebarFolderCell.nameLeading)

            let context = try #require(CGContext(data: nil, width: width, height: 32, bitsPerComponent: 8,
                                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            context.clear(row.bounds)
            row.drawBackground(in: row.bounds)
            let idle = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
            #expect((0..<width).allSatisfy { idle.colorAt(x: $0, y: 16)?.alphaComponent == 0 })
            row.isCurrent = true
            row.drawBackground(in: row.bounds)
            let current = NSBitmapImageRep(cgImage: try #require(context.makeImage()))
            #expect((0..<width).allSatisfy { (current.colorAt(x: $0, y: 16)?.alphaComponent ?? 0) > 0 })
        }
    }

    @Test("行高 32、行和行之间不留空、圆角 8；预留箭头和缩进后图标间距、名字和右边距固定")
    @MainActor
    func rowGeometry() {
        #expect(SidebarOutlineView.rowPitch == 32)
        #expect(SidebarRowView.radius == 8)
        #expect(SidebarFolderCell.iconLeading == 9)
        #expect(SidebarFolderCell.nameLeading == 36)
        #expect(SidebarFolderCell.iconSize == 18 && SidebarFolderCell.trailing == 8)
        #expect(SidebarNoteCell.textLeading == 9)
        #expect(SidebarHeaderCell.firstHeight == 25 && SidebarHeaderCell.laterHeight == 44)
        #expect(SidebarHeaderCell.laterTop == 23)
        // 个人收藏组下面多 10（设计稿 .fav-end）：“位置”的字离收藏最后一行 33，组下 29 点的落点正好到字上面
        #expect(SidebarHeaderCell.locationsHeight == 54)
        #expect(SidebarHeaderCell.favoritesEndGap + SidebarHeaderCell.laterTop >= FavoriteDropGeometry.belowZone)
        let outline = SidebarOutlineView()
        #expect(outline.frameOfOutlineCell(atRow: 0) == .zero)
    }
}

@Suite("VA3：目录探查与查找", .serialized)
@MainActor
struct SidebarExplorerTests {
    @Test("VA3-20：可见子行提前判定叶节点，滚出视野、根行和读取失败不误判，右方向键与箭头一致")
    func visibleDisclosure() async throws {
        let disk = FakeSidebarDisk()
        let (sidebar, _) = makeSidebar(disk)
        let explorer = sidebar.explorer
        let root = try #require(sidebar.list.roots.first { $0.id.key == "pictures" })
        let url = URL(fileURLWithPath: root.path, isDirectory: true)
        let io = FolderNavIO(listSubfolders: { url in
            .listed(["照片", "分组", "过屏", "权限"].map {
                Subfolder(url: url.appendingPathComponent($0, isDirectory: true), fileID: nil)
            })
        })
        explorer.expand(url, root: root.id, using: io)
        try #require(await T5.waitFor { explorer.levels.last?.content != nil })
        func rows() -> [SidebarRow] { explorer.outlineRows(in: sidebar.list) }
        let children = rows().filter { $0.depth == 1 }
        try #require(children.count == 4)
        let probe: @Sendable (URL) -> Bool? = { child in
            disk.record(Thread.isMainThread ? "主线程" : child.lastPathComponent)
            return child.lastPathComponent == "权限" ? nil : child.lastPathComponent == "分组"
        }
        let parent = try #require(rows().first { $0.nodeID == root.nodeID })
        let checkingParent = sidebar.checkDisclosure(parent, visible: { true }, probe: probe)
        #expect(!checkingParent)
        for row in children {
            let checking = sidebar.checkDisclosure(row, visible: { row.name != "过屏" }, probe: probe)
            #expect(checking)
        }
        sidebar.keyboardSelection = children[0].nodeID
        sidebar.navigateBranch(right: true, using: io)
        #expect(explorer.active == root.nodeID)
        try #require(await T5.waitFor { children.allSatisfy { !explorer.isChecking($0.nodeID!.path) } })
        #expect(disk.touched.sorted() == ["照片", "分组", "权限"].sorted())
        #expect(rows().filter(\.leaf).map(\.name) == ["照片"])
        sidebar.navigateBranch(right: true, using: io)
        #expect(explorer.active == root.nodeID)
        let checkingAgain = sidebar.checkDisclosure(children[1], visible: { true }, probe: probe)
        #expect(!checkingAgain)
        sidebar.keyboardSelection = children[3].nodeID
        sidebar.navigateBranch(right: true, using: io)
        #expect(explorer.active == children[3].nodeID)
        explorer.collapse()
    }

    @Test("VA3-20：刷新、创建子目录和撤销后重算，晚到的叶节点结果不会抹掉新目录")
    func staleDisclosure() async throws {
        let disk = FakeSidebarDisk()
        let (sidebar, _) = makeSidebar(disk)
        let explorer = sidebar.explorer
        let root = try #require(sidebar.list.roots.first { $0.id.key == "pictures" })
        let url = URL(fileURLWithPath: root.path, isDirectory: true)
        let child = url.appendingPathComponent("新相册", isDirectory: true)
        let sub = child.appendingPathComponent("照片", isDirectory: true)
        explorer.expand(url, root: root.id, using: FolderNavIO(listSubfolders: { _ in
            .listed([Subfolder(url: child, fileID: nil)])
        }))
        try #require(await T5.waitFor { explorer.levels.last?.content != nil })
        let item = try #require(explorer.outlineRows(in: sidebar.list).first { $0.nodeID?.path == child.path })
        let pending = sidebar.checkDisclosure(item, visible: { true }, probe: { _ in
            disk.record("开始")
            Thread.sleep(forTimeInterval: 0.1)
            disk.record("返回")
            return false
        })
        #expect(pending)
        try #require(await T5.waitFor { disk.touched.contains("开始") })
        explorer.folderChanged(sub, created: true)
        try #require(await T5.waitFor { disk.touched.contains("返回") })
        #expect(!explorer.isLeaf(child.path))
        explorer.recordSubfolders(in: child, entries: [], roots: sidebar.list.roots)
        #expect(explorer.isLeaf(child.path))
        explorer.recordSubfolders(in: child, entries: [Subfolder(url: sub, fileID: nil)], roots: sidebar.list.roots)
        #expect(!explorer.isLeaf(child.path))
        explorer.invalidateLeaves()
        let refreshed = sidebar.checkDisclosure(item, visible: { true }, probe: { _ in false })
        #expect(refreshed)
        try #require(await T5.waitFor { explorer.isLeaf(child.path) })
        explorer.invalidateLeaves()
        #expect(!explorer.isLeaf(child.path))
        let collapsing = sidebar.checkDisclosure(item, visible: { true }, probe: { _ in false })
        #expect(collapsing)
        explorer.collapse(root.nodeID)
        #expect(!explorer.isChecking(child.path))
    }

    @Test("VA3-20：不跨入受保护位置或网络卷，已读移动盘卸载时取消检查")
    func disclosurePrivacy() async throws {
        let disk = FakeSidebarDisk()
        disk.snapshot.volumes = [
            VolumeInfo(mountPoint: "/Volumes/testNas", name: "testNas", kind: .network, readOnly: false,
                       ejectable: true, server: "smb://test/photos", uuid: nil),
            VolumeInfo(mountPoint: "/Volumes/testCard", name: "testCard", kind: .removable, readOnly: false,
                       ejectable: true, server: nil, uuid: "testCard")
        ]
        let (sidebar, _) = makeSidebar(disk)
        sidebar.refreshVolumes()
        await settle(sidebar)
        let explorer = sidebar.explorer
        for path in ["/Users/t", "/Volumes/testNas", "/Volumes/testCard"] {
            let root = try #require(sidebar.list.roots.first { $0.path == path })
            let parent = URL(fileURLWithPath: path, isDirectory: true)
            let child = parent.appendingPathComponent("Documents", isDirectory: true)
            explorer.expand(parent, root: root.id, using: FolderNavIO(listSubfolders: { _ in
                .listed([Subfolder(url: child, fileID: nil)])
            }))
            try #require(await T5.waitFor { explorer.levels.last?.content != nil })
            let row = try #require(explorer.outlineRows(in: sidebar.list).first { $0.nodeID?.path == child.path })
            let pending = sidebar.checkDisclosure(row, visible: { true }, probe: { _ in false })
            #expect(pending == (path == "/Volumes/testCard"))
            if pending {
                sidebar.volumeEjected(path)
                #expect(!explorer.isChecking(child.path))
                #expect(!explorer.isLeaf(child.path))
            }
        }
    }

    @Test("VA3-20：真实子目录探测与列表过滤一致，超预算、无效路径不视为叶子")
    func subfolderProbe() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try Data().write(to: root.appendingPathComponent("照片.jpg"))
        try files.createDirectory(at: root.appendingPathComponent(".隐藏"), withIntermediateDirectories: false)
        try files.createDirectory(at: root.appendingPathComponent("示例.app"), withIntermediateDirectories: false)
        let alias = root.appendingPathComponent("链接", isDirectory: true)
        try files.createSymbolicLink(at: alias, withDestinationURL: root)
        let sub = root.appendingPathComponent("相册", isDirectory: true)
        func probe(_ url: URL, limit: Int = 4096) async -> Bool? {
            await DiskQueues.shared.run(for: url) { FolderIO.containsSubfolder(url, limit: limit) }
        }
        #expect(await probe(root) == false)
        #expect(await probe(root, limit: 1) == nil)
        #expect(await probe(alias) == nil)
        #expect(await probe(sub) == nil)
        try files.createDirectory(at: sub, withIntermediateDirectories: false)
        #expect(await probe(root) == true)
        #expect(await probe(sub) == false)
    }

    @Test("VA3-20：同一行复用时依次显示分支、探测、叶节点、分支并恢复辅助功能")
    func disclosureReuse() throws {
        let cell = SidebarFolderCell()
        let id = NodeID(root: SidebarRootID(kind: .favorite, key: "test"), path: "/test")
        var row = SidebarRow(kind: .folder(id), name: "目录", depth: 1)
        cell.configure(row, note: nil)
        let button = try #require(cell.subviews.compactMap { $0 as? NSButton }.first { $0.action == NSSelectorFromString("openBranch") })
        #expect(!button.isHidden && button.isEnabled)
        cell.configure(row, note: nil, checking: true)
        #expect(button.isHidden && !button.isEnabled && button.toolTip == nil)
        row.leaf = true
        cell.configure(row, note: nil)
        #expect(button.isHidden && !button.isEnabled && button.toolTip == nil)
        cell.prepareForReuse()
        row.leaf = false
        cell.configure(row, note: nil)
        #expect(!button.isHidden && button.isEnabled && button.toolTip != nil)
    }

    @Test("VA3-20：十层祖先和同级原位保留，窄栏压缩缩进，逐层退回恢复原来的行")
    func inlineBranch() async throws {
        let disk = FakeSidebarDisk()
        let (sidebar, _) = makeSidebar(disk)
        let explorer = sidebar.explorer
        let root = try #require(sidebar.list.roots.first { $0.id.key == "pictures" })
        let active = URL(fileURLWithPath: "/Users/t/Downloads/当前目录", isDirectory: true)
        sidebar.currentFolderDidChange(active)
        let original = explorer.outlineRows(in: sidebar.list)
        let rootIDs = sidebar.list.roots.map(\.nodeID)
        let io = FolderNavIO(listSubfolders: { url in
            disk.record(url.path)
            return .listed(["深入", "同级"].map {
                Subfolder(url: url.appendingPathComponent($0, isDirectory: true), fileID: nil)
            })
        })
        var next = URL(fileURLWithPath: root.path, isDirectory: true)
        var path: [URL] = []
        var snapshots = [original]
        for depth in 1...10 {
            path.append(next)
            let revision = explorer.treeRevision
            explorer.expand(next, root: root.id, using: io)
            try #require(await T5.waitFor { explorer.levels.last?.content != nil })
            let rows = explorer.outlineRows(in: sidebar.list)
            snapshots.append(rows)
            #expect(explorer.treeRevision > revision && !explorer.showingOverlay)
            #expect(rows.filter { $0.depth == 0 }.compactMap(\.nodeID) == rootIDs)
            #expect(rows.filter(\.isCurrent).compactMap(\.nodeID).map(\.path) == [active.path])
            let expanded = try #require(rows.first { $0.nodeID?.path == next.path })
            #expect(expanded.expanded && expanded.depth == depth - 1)
            let ancestors = rows.filter(\.expanded).compactMap(\.nodeID).filter { $0.root == root.id }
            #expect(ancestors.map(\.path) == path.map(\.path))
            #expect(SidebarIndent.offset(depth: depth, width: 160) <= 48)
            #expect(SidebarIndent.offset(depth: depth, width: 212) <= 78)
            if depth > 1 {
                let sibling = next.deletingLastPathComponent().appendingPathComponent("同级", isDirectory: true)
                #expect(rows.contains { $0.nodeID?.path == sibling.path && $0.depth == depth - 1 && !$0.expanded })
                #expect(rows.contains { $0.nodeID?.path == root.path + "/同级" })
            }
            next = next.appendingPathComponent("深入", isDirectory: true)
            let child = try #require(rows.first { $0.nodeID?.path == next.path })
            #expect(child.depth == depth && !child.expanded)
        }
        for snapshot in snapshots.dropLast().reversed() {
            #expect(explorer.escape())
            #expect(explorer.outlineRows(in: sidebar.list) == snapshot)
        }
        #expect(!explorer.escape() && explorer.active == nil)
        #expect(disk.touched == path.map(\.path))
    }

    @Test("VA3-26：当前行露出一半以上不提示，滚走或不在树里才提示，并分清上下")
    func currentPlace() {
        typealias Place = SidebarExplorer.CurrentPlace
        #expect(Place.of(row: 100...132, visible: 0...200) == .visible)
        #expect(Place.of(row: 100...132, visible: 110...310) == .visible)
        #expect(Place.of(row: 100...132, visible: 120...320) == .above)
        #expect(Place.of(row: 100...132, visible: 0...110) == .below)
        #expect(Place.of(row: nil, visible: 0...200) == .missing)
    }

    @Test("VA3-26：真实目录树滚走时提示方向，定位后回到眼前，不打开文件夹")
    func currentPlaceInOutline() async throws {
        let (sidebar, _) = makeSidebar(FakeSidebarDisk())
        let explorer = sidebar.explorer
        // 不在任何收藏下面，目录树不会自己把它显示出来
        let outside = URL(fileURLWithPath: "/opt/照片/深层", isDirectory: true)
        sidebar.currentFolderDidChange(outside)
        await settle(sidebar)
        func content() -> some View {
            SidebarOutline(sidebar: sidebar, revision: sidebar.revision &+ explorer.treeRevision, revealRevision: sidebar.revealRevision,
                           keyboardSelection: nil, keyboardFocus: false, menuFor: { _ in nil })
                .frame(width: 220, height: 90)
        }
        let host = NSHostingView(rootView: content())
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 220, height: 90), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        func outline(_ view: NSView) -> NSOutlineView? {
            (view as? NSOutlineView) ?? view.subviews.lazy.compactMap { outline($0) }.first
        }
        host.layoutSubtreeIfNeeded()
        let scroll = try #require(outline(host)?.enclosingScrollView)
        #expect(await T5.waitFor { explorer.currentPlace == .missing && scroll.contentInsets.bottom == SidebarReturnButton.reserve })

        func locate() {
            explorer.locate(in: sidebar.list)
            sidebar.revealCurrentRow()
            host.rootView = content()
            host.layoutSubtreeIfNeeded()
        }
        func scrolled(to y: CGFloat) {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        locate()
        #expect(await T5.waitFor { explorer.currentPlace == .visible && scroll.contentInsets.bottom == 0 })
        let document = try #require(scroll.documentView)
        try #require(document.frame.height > 200)
        scrolled(to: document.frame.height - scroll.contentView.bounds.height)
        #expect(await T5.waitFor { explorer.currentPlace == .above })
        locate()
        #expect(await T5.waitFor { explorer.currentPlace == .visible })
        #expect(sidebar.list.current == outside.path)
    }

    @Test("VA3-20、VA3-23：探查不抢高亮，定位键找回当前目录，切换后不折叠已展开目录")
    func activateBranch() async throws {
        let (sidebar, _) = makeSidebar(FakeSidebarDisk())
        let explorer = sidebar.explorer
        let root = try #require(sidebar.list.roots.first { $0.id.key == "pictures" })
        let rootURL = URL(fileURLWithPath: root.path, isDirectory: true)
        let parent = rootURL.appendingPathComponent("雪山", isDirectory: true)
        let branch = parent.appendingPathComponent("山口", isDirectory: true)
        let child = branch.appendingPathComponent("迎风坡", isDirectory: true)
        let tip = child.appendingPathComponent("一号", isDirectory: true)
        let path = [rootURL, parent, branch, child, tip]
        let io = FolderNavIO(listSubfolders: { url in
            guard let index = path.firstIndex(of: url), path.indices.contains(index + 1) else { return .listed([]) }
            return .listed([Subfolder(url: path[index + 1], fileID: nil)])
        })
        for url in path.dropLast() {
            explorer.expand(url, root: root.id, using: io)
            try #require(await T5.waitFor { explorer.levels.last?.content != nil })
        }
        func rows() -> [SidebarRow] { explorer.outlineRows(in: sidebar.list) }
        #expect(!rows().contains { $0.isCurrent })
        sidebar.currentFolderDidChange(child)
        #expect(rows().filter(\.isCurrent).compactMap(\.nodeID) == [NodeID(root: root.id, path: child.path)])
        #expect(explorer.escape() && explorer.escape())
        #expect(explorer.levels.map(\.url) == [rootURL, parent])
        #expect(sidebar.list.current == child.path)
        explorer.locate(in: sidebar.list)
        #expect(rows().filter(\.isCurrent).compactMap(\.nodeID).map(\.path) == [child.path])
        let outside = URL(fileURLWithPath: "/Users/t/Downloads", isDirectory: true)
        sidebar.currentFolderDidChange(outside)
        #expect(explorer.levels.count == 2)
        #expect(rows().filter(\.isCurrent).compactMap(\.nodeID).map(\.path) == [outside.path])
        #expect(!rows().contains { $0.nodeID?.path == child.path })
    }

    @Test("VA3-20：直接打开收藏下的子目录并展开，回到根目录后补齐全部同级，保留子树和焦点")
    func scanCompletesImplicitRoot() async throws {
        let disk = FakeSidebarDisk()
        let (sidebar, _) = makeSidebar(disk)
        let explorer = sidebar.explorer
        let root = try #require(sidebar.list.roots.first { $0.id.key == "pictures" })
        let url = URL(fileURLWithPath: root.path, isDirectory: true)
        let entries = (1...22).map {
            Subfolder(url: url.appendingPathComponent("相册\($0)", isDirectory: true), fileID: nil)
        }
        let child = entries[12].url
        let nested = child.appendingPathComponent("喜欢", isDirectory: true)
        func rows() -> [SidebarRow] { explorer.outlineRows(in: sidebar.list) }
        func scan(_ children: [Subfolder]) {
            explorer.recordSubfolders(in: url, entries: children, roots: sidebar.list.roots)
        }
        sidebar.currentFolderDidChange(child)
        explorer.expand(child, root: root.id, using: FolderNavIO(listSubfolders: { folder in
            disk.record(folder.path)
            return .listed([Subfolder(url: nested, fileID: nil)])
        }))
        try #require(await T5.waitFor { explorer.levels.last?.content != nil })
        let active = try #require(explorer.active)
        #expect(rows().filter { $0.depth == 1 }.count == 1)
        sidebar.currentFolderDidChange(url)
        scan(entries)
        #expect(rows().filter { $0.depth == 1 }.compactMap(\.nodeID).map(\.path) == entries.map { $0.url.path })
        #expect(rows().filter { $0.depth == 2 }.compactMap(\.nodeID).map(\.path) == [nested.path])
        #expect(rows().filter(\.isCurrent).compactMap(\.nodeID) == [root.nodeID])
        #expect(explorer.active == active && explorer.levels.map(\.id) == [root.nodeID, active])
        let revision = explorer.treeRevision
        scan(entries)
        #expect(explorer.treeRevision == revision && disk.touched == [child.path])
        scan(entries.filter { $0.url != child })
        #expect(explorer.active == root.nodeID && !rows().contains { $0.depth == 2 })
        sidebar.collapseBranch(root.nodeID)
        scan(entries)
        #expect(explorer.active == nil && !rows().contains { $0.depth > 0 })
    }

    @Test("VA3-20：主区成功扫描取代旧的读取错误和在途结果，空目录不保留旧子树")
    func scanSupersedesBranchRead() async throws {
        let (sidebar, _) = makeSidebar(FakeSidebarDisk())
        let explorer = sidebar.explorer
        let root = try #require(sidebar.list.roots.first { $0.id.key == "pictures" })
        let url = URL(fileURLWithPath: root.path, isDirectory: true)
        let child = url.appendingPathComponent("新目录", isDirectory: true)
        let fresh = [Subfolder(url: child, fileID: nil)]
        func scan(_ children: [Subfolder]) {
            explorer.recordSubfolders(in: url, entries: children, roots: sidebar.list.roots)
        }
        explorer.expand(url, root: root.id, using: FolderNavIO(listSubfolders: { _ in .failed(.denied) }))
        try #require(await T5.waitFor { explorer.levels.last?.content == .failed(.denied) })
        scan(fresh)
        #expect(explorer.levels.last?.content == .listed(fresh))
        let gate = DispatchSemaphore(value: 0)
        let finished = FakeSidebarDisk()
        defer { gate.signal() }
        explorer.expand(url, root: root.id, using: FolderNavIO(listSubfolders: { folder in
            _ = gate.wait(timeout: .now() + 2)
            finished.record(folder.path)
            return .listed([])
        }))
        try #require(await T5.waitFor { explorer.levels.last?.showProgress == true })
        scan(fresh)
        gate.signal()
        try #require(await T5.waitFor { !finished.touched.isEmpty })
        await Task.yield()
        #expect(explorer.levels.last?.content == .listed(fresh))
        #expect(explorer.levels.last?.showProgress == false)
        explorer.collapse(root.nodeID)
        sidebar.currentFolderDidChange(child)
        explorer.expand(child, root: root.id, using: FolderNavIO(listSubfolders: { _ in .failed(.denied) }))
        sidebar.currentFolderDidChange(url)
        scan([])
        #expect(explorer.active == nil && explorer.isLeaf(root.path))
        #expect(explorer.outlineRows(in: sidebar.list).compactMap(\.nodeID) == sidebar.list.rows().compactMap(\.nodeID))
    }

    @Test("VA3-20：读取和失败均不插行，拒绝授权可重试，空叶去掉箭头，创建后恢复")
    func branchListing() async throws {
        let (sidebar, _) = makeSidebar(FakeSidebarDisk())
        let explorer = sidebar.explorer
        let root = try #require(sidebar.list.roots.first { $0.id.key == "pictures" })
        let url = URL(fileURLWithPath: root.path, isDirectory: true)
        let child = url.appendingPathComponent("空目录", isDirectory: true)
        sidebar.currentFolderDidChange(child)
        func rows() -> [SidebarRow] { explorer.outlineRows(in: sidebar.list) }
        func item() -> SidebarRow? { rows().first { $0.nodeID?.path == child.path } }
        let original = rows().count
        explorer.expand(child, root: root.id, using: FolderNavIO(listSubfolders: { _ in .failed(.denied) }))
        #expect(rows().count == original && item()?.reading == false)
        try #require(await T5.waitFor { explorer.levels.last?.content != nil })
        #expect(rows().count == original && item()?.failure == .denied)
        #expect(item()?.expanded == true && item()?.leaf == false)
        explorer.expand(child, root: root.id, using: FolderNavIO(listSubfolders: { _ in .listed([]) }))
        try #require(await T5.waitFor { explorer.isLeaf(child.path) })
        #expect(rows().count == original && item()?.leaf == true)
        #expect(item()?.expanded == false && item()?.failure == nil)
        #expect(item()?.isKeyboardSelectable == true)
        explorer.folderChanged(child.appendingPathComponent("新建", isDirectory: true), created: true)
        #expect(item()?.leaf == false)
        sidebar.collapseBranch(root.nodeID)
        #expect(rows() == sidebar.list.rows())
        #expect(sidebar.list.current == child.path)
    }

    @Test("VA3-20：读取超过 200 毫秒只在原行转圈，收起不受迟到结果影响")
    func slowBranch() async throws {
        let (sidebar, _) = makeSidebar(FakeSidebarDisk())
        let explorer = sidebar.explorer
        let root = try #require(sidebar.list.roots.first { $0.id.key == "downloads" })
        let url = URL(fileURLWithPath: root.path, isDirectory: true)
        let gate = DispatchSemaphore(value: 0)
        let finished = FakeSidebarDisk()
        defer { gate.signal() }
        explorer.expand(url, root: root.id, using: FolderNavIO(listSubfolders: { url in
            _ = gate.wait(timeout: .now() + 2)
            finished.record(url.path)
            return .listed([Subfolder(url: url.appendingPathComponent("迟到", isDirectory: true), fileID: nil)])
        }))
        func rows() -> [SidebarRow] { explorer.outlineRows(in: sidebar.list) }
        let count = sidebar.list.rows().count
        #expect(rows().count == count && !rows().contains(where: \.reading))
        try #require(await T5.waitFor { rows().contains(where: \.reading) })
        #expect(rows().count == count)
        sidebar.collapseBranch(root.nodeID)
        #expect(rows() == sidebar.list.rows())
        gate.signal()
        try #require(await T5.waitFor { !finished.touched.isEmpty })
        await Task.yield()
        #expect(rows() == sidebar.list.rows() && explorer.active == nil)
    }

    @Test("当前目录仅在直属收藏下自动展开一次，不改变原有收藏和插入位置")
    func currentFolderBranch() {
        let parent = SidebarRoot(id: .init(kind: .favorite, key: "pics"), path: "/Pictures",
                                 name: "图片", symbol: "photo")
        var list = SidebarList(roots: [parent])
        list.setCurrent("/Pictures/海岸漫游")
        #expect(list.currentFavoriteChild == NodeID(root: parent.id, path: "/Pictures/海岸漫游"))
        #expect(list.currentRow == nil && list.roots == [parent])
        list.setCurrent("/PicturesExtra/海岸漫游")
        #expect(list.currentFavoriteChild == nil)
        list.setCurrent("/Pictures")
        #expect(list.currentFavoriteChild == nil && list.currentRow == parent.nodeID)
        let pinned = SidebarRoot(id: .init(kind: .favorite, key: "pin"), path: "/Pictures/海岸漫游",
                                 name: "海岸漫游", symbol: "folder")
        list.setRoots([parent, pinned])
        list.setCurrent(pinned.path)
        #expect(list.currentFavoriteChild == nil && list.currentRow == pinned.nodeID)
    }

    @Test("深入八层只列子目录，不打开、不改访问历史和勾选，查找和最近打开先于层级退出")
    func exploreAndEscape() async throws {
        let model = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        let explorer = model.sidebar.explorer
        let io = FolderNavIO(listSubfolders: { url in
            .listed([Subfolder(url: url.appendingPathComponent("child", isDirectory: true), fileID: nil)])
        })
        var url = URL(fileURLWithPath: "/tmp/level", isDirectory: true)
        let picks = (1...3).map { URL(fileURLWithPath: "/tmp/album/\($0).jpg", isDirectory: false) }
        model.grid = GridSelectionState(selection: Set(picks), focus: picks[1], anchor: picks[0], lastClicked: picks[2])
        let before = model.grid
        for depth in 1...8 {
            explorer.expand(url, using: io)
            #expect(await T5.waitFor { explorer.levels.last?.content != nil })
            #expect(explorer.levels.count == depth && explorer.levels.last?.url == url)
            guard case .listed(let folders) = explorer.levels.last?.content else {
                Issue.record("没有列出子目录")
                return
            }
            url = try #require(folders.first?.url)
        }
        explorer.recent = true
        explorer.query = "child"
        #expect(explorer.escape() && explorer.recent && !explorer.searching)
        #expect(explorer.escape() && !explorer.recent && explorer.levels.count == 8)
        for depth in 0..<8 {
            #expect(explorer.escape())
            #expect(explorer.levels.count == 7 - depth)
        }
        #expect(!explorer.escape() && !explorer.showingOverlay)
        #expect(model.folderURL == nil && model.recents.folders.isEmpty && model.grid == before)
    }

    @Test("同级独立保留，跨目录从查找进入时不带入错误的祖先")
    func branchContext() async throws {
        let explorer = SidebarExplorer()
        let root = URL(fileURLWithPath: "/tmp/album", isDirectory: true)
        let children = ["A", "B"].map { Subfolder(url: root.appendingPathComponent($0, isDirectory: true), fileID: nil) }
        let io = FolderNavIO(listSubfolders: { url in
            .listed(url == root ? children : [Subfolder(url: url.appendingPathComponent("孙", isDirectory: true), fileID: nil)])
        })
        explorer.expand(root, using: io)
        #expect(await T5.waitFor { explorer.levels.last?.content != nil })
        for child in children {
            explorer.expand(child.url, using: io)
            #expect(explorer.levels.map(\.url) == [root, child.url])
            try #require(await T5.waitFor { explorer.levels.last?.content != nil })
        }
        let rows = explorer.outlineRows(in: SidebarList())
        #expect(rows.filter { $0.name == "孙" }.count == 2)
        let first = try #require(rows.first { $0.name == "A" }?.nodeID)
        explorer.collapse(first)
        #expect(explorer.outlineRows(in: SidebarList()).filter { $0.name == "孙" }.count == 1)
        explorer.query = "outside"
        let other = URL(fileURLWithPath: "/tmp/outside", isDirectory: true)
        explorer.expand(other, using: io)
        #expect(!explorer.searching && explorer.levels.count == 1)
        #expect(explorer.levels.map(\.url) == [other])
        #expect(explorer.escape() && !explorer.showingOverlay)
    }

    @Test("按名称或父路径找同名文件夹，同一路径只出现一次")
    func lookup() {
        let explorer = SidebarExplorer()
        let left = URL(fileURLWithPath: "/tmp/left/旅行", isDirectory: true)
        let right = URL(fileURLWithPath: "/tmp/right/旅行", isDirectory: true)
        let children = [left, right].map { Subfolder(url: $0, fileID: nil) }
        func results(_ query: String) -> [URL] {
            explorer.query = query
            return explorer.results(roots: [], visits: [], current: left, children: children)
        }
        #expect(results("旅行") == [left, right])
        #expect(results("RiGht") == [right])
        #expect(results("没有匹配").isEmpty)
        #expect(results("").isEmpty)
    }
}
