import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 K2 分发切到查找表（技术方案第一部分 3.5、第 7 节 KeyDispatchTests）：模型级，合成 NSEvent，
// 给模型换上自己造的 KeymapStore（美式布局 + 改过的键），按键后看状态。
// 对应 spec KC-34、KC-46、KC-49、KC-102、KC-108 至 KC-118、KC-187、KC-194 至 KC-197。

private let samples = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"]

@MainActor
private func abc() throws -> KeyLayout { try #require(KeyLayout.load(id: "com.apple.keylayout.ABC")) }

/// 打开样张的模型，换上给定的改键
@MainActor
private func model(_ overrides: [ShortcutAction: [KeyStroke]] = [:]) throws -> BrowserModel {
    let m = try T5.model(try MetaFixtures.copy(samples))
    m.keymapStore = KeymapStore(keymap: Keymap(overrides: overrides), layout: try abc())
    return m
}

@MainActor
private func key(_ code: UInt16, _ chars: String = "", _ mods: NSEvent.ModifierFlags = [], repeat isRepeat: Bool = false) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0,
                                  context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                  isARepeat: isRepeat, keyCode: code))
}

@Suite("按键分发走查找表（v0.8 K2）", .serialized)
@MainActor
struct KeyDispatchTests {
    @Test("KC-34：评 5 星换成 P 后按 P 评 5 星，按 5 不再评星（5 没分给别人，交回系统）")
    func replacedKey() throws {
        let m = try model([.rate5: [.char("p", 35)]])
        let url = try #require(m.current?.url)
        #expect(!m.handleKey(try key(23, "5")))
        #expect(m.ratings[url] == nil)
        #expect(m.handleKey(try key(35, "p")))
        #expect(m.ratings[url] == 5)
        // 按住不放的重复不再评（KC-112）
        m.select(1)
        let next = try #require(m.current?.url)
        #expect(m.handleKey(try key(35, "p", repeat: true)))
        #expect(m.ratings[next] == nil)
    }

    @Test("8.37 KO-18：没改过键时 ← → ↑ ↓ PageUp PageDown Home End（带不带 ⇧）照 0.7 翻张；空格从图标视图进来时回去；⌫ 删除先问；⌘⌫ 不删")
    func defaultNavigation() throws {
        let m = try model()
        m.select(1)
        let steps: [(UInt16, NSEvent.ModifierFlags, Int)] = [
            (124, .function, 2), (123, .function, 1), (125, .function, 2), (126, .function, 1),
            (121, .function, 2), (116, .function, 1), (124, [.function, .shift], 2), (126, [.function, .shift], 1),
            (119, .function, 3), (115, .function, 0), (119, [.function, .shift], 3), (115, [.function, .shift], 0),
        ]
        for (code, mods, index) in steps {
            #expect(m.handleKey(try key(code, "", mods)), "\(code)")
            #expect(m.currentIndex == index, "\(code) \(mods.rawValue)")
        }
        // 按住连续翻
        #expect(m.handleKey(try key(124, "", .function, repeat: true)))
        #expect(m.currentIndex == 1)
        // ⌘⌫ 不删（KO-03），⌫ 删除先问
        #expect(!m.handleKey(try key(51, "\u{7F}", .command)))
        #expect(m.pendingDelete == nil)
        #expect(m.handleKey(try key(51, "\u{7F}")))
        #expect(m.pendingDelete != nil)
        m.cancelDelete()
        // 空格：从图标视图进来看照片时回去（V3-05、KO-06）；没从图标视图进来时交回系统
        #expect(!m.handleKey(try key(49, " ")))
        m.setViewMode(.grid)
        m.openFromGrid(m.items[2].url)
        #expect(!m.isGrid && m.cameFromGrid)
        #expect(m.handleKey(try key(49, " ")))
        #expect(m.isGrid)
    }

    @Test("8.37 KO-05、KO-07：“上一个”换成 D 后，大图里 D 回上一张，← ↑ PageUp（带不带 ⇧）都不再回；→ 照旧；图标视图里 ← 仍移动选中")
    func previousToD() throws {
        let m = try model([.goPrevious: [.char("d", 2)]])
        m.select(2)
        for (code, mods) in [(123, .function), (126, .function), (116, .function), (123, [.function, .shift]), (126, [.function, .shift])]
            as [(UInt16, NSEvent.ModifierFlags)] {
            #expect(!m.handleKey(try key(code, "", mods)), "\(code)")
            #expect(m.currentIndex == 2)
        }
        #expect(m.handleKey(try key(2, "d")))
        #expect(m.currentIndex == 1)
        #expect(m.handleKey(try key(2, "D", .shift)))          // ⇧D 是 D 的派生键（KC-53）
        #expect(m.currentIndex == 0)
        #expect(m.handleKey(try key(124, "", .function)))
        #expect(m.currentIndex == 1)
        // 图标视图：方向键照旧移动选中（KO-07），D 也是“上一个”
        m.setViewMode(.grid)
        m.gridClick(m.items[2].url, command: false, shift: false)
        #expect(m.handleKey(try key(123, "", .function)))
        #expect(m.grid.selection == [m.items[1].url])
        #expect(m.handleKey(try key(124, "", .function)))
        #expect(m.grid.selection == [m.items[2].url])
        #expect(m.handleKey(try key(2, "d")))
        #expect(m.grid.selection == [m.items[1].url])
    }

    @Test("8.37 KO-06：“播放 / 暂停”换成 K 后，空格不再从大图回图标视图，K 回去")
    func playPauseToK() throws {
        let m = try model([.videoPlayPause: [.char("k", 40)]])
        m.setViewMode(.grid)
        m.openFromGrid(m.items[1].url)
        #expect(!m.handleKey(try key(49, " ")))
        #expect(!m.isGrid)
        #expect(m.handleKey(try key(40, "k")))
        #expect(m.isGrid)
        // 图标视图里空格照旧看大图（KO-07）
        m.gridClick(m.items[1].url, command: false, shift: false)
        #expect(m.handleKey(try key(49, " ")))
        #expect(!m.isGrid)
    }

    @Test("KC-102：“下一个”换成 F13 后按住连续翻；→ ↓ PageDown 不再翻")
    func nextToF13() throws {
        let m = try model([.goNext: [.code(105)]])
        m.select(0)
        #expect(m.handleKey(try key(105, "", .function)))
        #expect(m.currentIndex == 1)
        #expect(m.handleKey(try key(105, "", .function, repeat: true)))
        #expect(m.currentIndex == 2)
        for code in [UInt16(124), 125, 121] {
            #expect(!m.handleKey(try key(code, "", .function)), "\(code)")
        }
        #expect(m.currentIndex == 2)
        #expect(m.handleKey(try key(123, "", .function)))
        #expect(m.currentIndex == 1)
    }

    @Test("KC-53：“下一个”换成 D 后，⇧D 也翻到下一张")
    func derivedKeysShift() throws {
        let m = try model([.goNext: [.char("d", 2)]])
        m.select(1)
        #expect(m.handleKey(try key(2, "D", .shift)))
        #expect(m.currentIndex == 2)
    }

    @Test("KC-196：⌫ 给了清除星级、移到废纸篓换成 ⌘⌫ 后，按 ⌫ 清除星级、不删除；按 ⌘⌫ 移到废纸篓（先问）")
    func deleteKeyReassigned() async throws {
        let m = try model([.rateClear: [.code(KeyCode.delete)], .trash: [.code(KeyCode.delete, .command)]])
        let url = try #require(m.current?.url)
        #expect(m.handleKey(try key(21, "4")))
        #expect(m.ratings[url] == 4)
        #expect(m.handleKey(try key(51, "\u{7F}")))
        #expect(m.pendingDelete == nil)
        #expect((m.ratings[url] ?? 0) == 0)
        #expect(m.handleKey(try key(51, "\u{7F}", .command)))
        // 刚清的星级先写完，再弹确认框（0.9.1 B2）
        #expect(await T5.waitFor { m.pendingDelete != nil })
        m.cancelDelete()
    }

    @Test("KC-196 另一面：“移到废纸篓”的键删掉后，按 ⌫ 交回系统、什么都不做")
    func trashWithoutKeys() throws {
        let m = try model([.trash: []])
        #expect(!m.handleKey(try key(51, "\u{7F}")))
        #expect(!m.handleKey(try key(51, "\u{7F}", .command)))
        #expect(m.pendingDelete == nil)
    }

    @Test("1077：T、⇧T 和菜单开关只改变本次放映底片，Esc 后恢复原偏好")
    func presentationStripKeys() throws {
        let m = try model()
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        defer { m.stopSlideshow() }
        for preference in [true, false] {
            m.stripVisible = preference
            m.toggleSlideshow()
            try #require(m.slideshow != nil)
            #expect(!m.effectiveStripVisible)
            #expect(m.handleKey(try key(17, "t")))
            #expect(m.effectiveStripVisible && m.floatingBarHolds.contains(.slideshowStrip))
            #expect(m.stripVisible == preference)
            #expect(m.handleKey(try key(17, "T", .shift)))
            #expect(!m.effectiveStripVisible && !m.floatingBarHolds.contains(.slideshowStrip))
            m.effectiveStripVisible = true
            #expect(m.handleKey(try key(53)))
            #expect(m.slideshow == nil && !m.floatingBarHolds.contains(.slideshowStrip))
            #expect(m.effectiveStripVisible == preference)
        }
    }

    @Test("KC-53：⇧T 和 T 一样；用户自己设的单键 V 打绿色标签，⇧V 也打（标签按住只算一次）")
    func derivedKeys() throws {
        let m = try model([.tagGreen: [.char("v", 9)]])
        let strip = m.stripVisible
        #expect(m.handleKey(try key(17, "T", .shift)))
        #expect(m.stripVisible != strip)
        #expect(m.handleKey(try key(9, "v")))
        #expect(m.handleKey(try key(9, "V", .shift, repeat: true)))   // 按住的重复吞掉、不执行
        // 绿色原来的 ⌃4 换成了 V：⌃4 不再是谁的键，交回系统
        #expect(!m.handleKey(try key(21, "4", .control)))
    }

    @Test("KC-110、KC-111：图标视图里“下一个”用户加的键 = 前往 › 下一个（选中往右一格）；没有作用的动作改了键也吃掉")
    func gridActions() throws {
        let m = try model([.goNext: [.char("d", 2)], .goPrevious: [.char("a", 0)], .rotateRight: [.char("x", 7)], .goLast: [.code(105)]])
        m.setViewMode(.grid)
        // 没有选中时没有反应（和菜单项一样）
        m.deselectAllInGrid()
        #expect(m.handleKey(try key(2, "d")))
        m.gridClick(m.items[1].url, command: false, shift: false)
        #expect(m.handleKey(try key(2, "d")))
        #expect(m.grid.selection == [m.items[2].url])
        #expect(m.handleKey(try key(0, "a")))
        #expect(m.grid.selection == [m.items[1].url])
        #expect(m.handleKey(try key(105, "", .function)))
        #expect(m.grid.selection == [m.items.last!.url])
        // 向右旋转改成 X：图标视图里吃掉、什么都不做；默认的 R、Z、T 也一样
        let before = m.grid
        for (code, chars, mods) in [(7, "x", []), (15, "R", .shift), (6, "z", []), (17, "t", []), (38, "j", [])] as [(UInt16, String, NSEvent.ModifierFlags)] {
            #expect(m.handleKey(try key(code, chars, mods)), "\(chars)")
        }
        // 向右旋转原来的 R 换成了 X：R 不再是谁的键，交回系统
        #expect(!m.handleKey(try key(15, "r")))
        #expect(m.grid == before)
        // 放大 / 缩小调缩略图大小
        let size = m.gridSize
        #expect(m.handleKey(try key(27, "-", .command)))
        #expect(m.gridSize != size || size == GridSize.allCases.first)
    }

    @Test("KC-113：筛选面板开着时主键盘和小键盘的 0–5 选星级，不管分给了谁；⇧ 加数字一样；评星改成的 P 什么都不做")
    func filterPanelDigits() throws {
        let m = try model([.rate5: [.char("p", 35)], .favorite1: [.digit(1)], .rate1: [.code(83)]])
        m.toggleFilterPanel()
        #expect(m.filterPanelOpen)
        let url = try #require(m.current?.url)
        #expect(m.handleKey(try key(18, "1")))                      // 1 现在是“送到第 1 个常用文件夹”：这里只选星级
        #expect(m.browseFilter.rating.mode == .stars(1))
        #expect(m.toast == nil)
        #expect(m.handleKey(try key(20, "#", .shift)))              // ⇧3
        #expect(m.browseFilter.rating.mode == .stars(3))
        #expect(m.handleKey(try key(86, "4", .numericPad)))         // 小键盘 4
        #expect(m.browseFilter.rating.mode == .stars(4))
        #expect(m.handleKey(try key(35, "p")))                      // 评 5 星的 P：吞掉
        #expect(m.browseFilter.rating.mode == .stars(4))
        #expect(m.ratings[url] == nil)
    }

    @Test("VA5-48：筛选导航和确认只送面板，按住确认只执行一次，网格和临览原位保留")
    func filterPanelNavigation() throws {
        let m = try model()
        m.sidebar.userWantsVisible = true
        m.setViewMode(.grid)
        let url = m.items[1].url
        m.gridClick(url, command: false, shift: false)
        for grid in [true, false] {
            if !grid { m.openFromGrid(url) }
            let selection = m.grid
            let index = m.currentIndex
            m.toggleFilterPanel()
            for flags: NSEvent.ModifierFlags in [[], .shift] {
                for code in [KeyCode.tab, KeyCode.up, KeyCode.down, KeyCode.left, KeyCode.right, KeyCode.home,
                             KeyCode.end, KeyCode.pageUp, KeyCode.pageDown, KeyCode.space, KeyCode.returnKey, KeyCode.keypadEnter] {
                    var deliveries = 0
                    let handled = m.handleKey(try key(code, "", flags)) { deliveries += 1 }
                    #expect(handled && deliveries == 1)
                    #expect(m.filterPanelOpen && !m.sidebarHasKeyboardFocus)
                    #expect(m.isGrid == grid && m.grid == selection && m.currentIndex == index)
                }
            }
            for code in [KeyCode.space, KeyCode.returnKey, KeyCode.keypadEnter] {
                let handled = m.handleKey(try key(code, "", repeat: true)) { Issue.record("按住不应重复提交") }
                #expect(handled)
            }
            #expect(m.handleKey(try key(KeyCode.escape)))
            #expect(!m.filterPanelOpen && m.isGrid == grid && m.grid == selection)
        }
        #expect(m.handleKey(try key(KeyCode.space, " ")))
        #expect(m.isGrid)
    }

    @Test("VA5-49：放映中打开筛选，空格不切换暂停，第一次 Esc 只关筛选")
    func filterPanelDuringSlideshow() throws {
        let m = try model()
        m.slideshow = SlideshowSession(showing: m.current?.url)
        m.toggleFilterPanel()
        #expect(m.handleKey(try key(KeyCode.space, " ")))
        #expect(m.filterPanelOpen && m.slideshow?.userPaused == false)
        #expect(m.handleKey(try key(KeyCode.escape)))
        #expect(!m.filterPanelOpen && m.slideshow != nil)
        #expect(m.handleKey(try key(KeyCode.escape)))
        #expect(m.slideshow == nil)
    }

    @Test("KC-117、KC-195：速查表开着时只认 Esc 和“快捷键速查”现在的键；? 改给了别的动作后按 ? 执行那个动作、不再关表")
    func cheatSheet() throws {
        let m = try model([.cheatSheet: [.char("k", 40)], .info: [.char("?", 44)]])
        #expect(m.handleKey(try key(40, "k")))
        #expect(m.cheatSheetOpen)
        let info = m.infoVisible
        #expect(m.handleKey(try key(44, "?", .shift)))      // 表开着：? 不是速查键，吞掉
        #expect(m.cheatSheetOpen && m.infoVisible == info)
        #expect(!m.handleKey(try key(12, "q", .command)))   // ⌘Q 放行
        #expect(m.handleKey(try key(40, "k")))
        #expect(!m.cheatSheetOpen)
        #expect(m.handleKey(try key(44, "?", .shift)))      // 表关着：? 是信息面板
        #expect(m.infoVisible != info)
    }

    @Test("KC-194：速查键全删掉后按 ? 没有反应（交回系统）")
    func cheatSheetWithoutKey() throws {
        let m = try model([.cheatSheet: []])
        #expect(!m.handleKey(try key(44, "?", .shift)))
        #expect(!m.cheatSheetOpen)
    }

    @Test("KC-108：幻灯片进行中改过的缩放、铺满、逐帧键照样被吃掉；改过的评星键照常评星")
    func slideshow() throws {
        let m = try model([.zoomToggle: [.char("y", 16)], .rate3: [.char("u", 32)]])
        m.toggleSlideshow()
        defer { m.stopSlideshow() }
        #expect(m.slideshow != nil)
        let url = try #require(m.current?.url)
        #expect(m.handleKey(try key(16, "y")))
        #expect(m.handleKey(try key(32, "u")))
        #expect(m.ratings[url] == 3)
    }

    @Test("KC-114：边栏有键盘焦点时吞掉的动作（不带 ⌘ 的；废纸篓、常用文件夹、评星、标签不管带不带 ⌘）")
    func sidebarBlocks() {
        #expect(!BrowserModel.shared.sidebarHasKeyboardFocus)   // 没按 ⇥ 进边栏
        #expect(BrowserModel.sidebarBlocks(.viewStrip, mods: []))
        #expect(BrowserModel.sidebarBlocks(.fillWindow, mods: .shift))
        #expect(BrowserModel.sidebarBlocks(.trash, mods: .command))
        #expect(BrowserModel.sidebarBlocks(.favorite2, mods: .option))
        #expect(BrowserModel.sidebarBlocks(.rate3, mods: .command))
        #expect(BrowserModel.sidebarBlocks(.tagRed, mods: [.control, .command]))
        #expect(!BrowserModel.sidebarBlocks(.typeAll, mods: .command))
        #expect(!BrowserModel.sidebarBlocks(.folderEnclosing, mods: .command))
        #expect(!BrowserModel.sidebarBlocks(.slideshow, mods: [.command, .shift]))
    }

    @Test("KC-187：欢迎页（没打开文件夹）按评星、旋转、送到常用文件夹的键改没改过都没有反应")
    func welcome() throws {
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        m.keymapStore = KeymapStore(keymap: Keymap(overrides: [.rate5: [.char("p", 35)]]), layout: try abc())
        for (code, chars, mods) in [(35, "p", []), (15, "r", []), (18, "1", .option), (51, "\u{7F}", [])] as [(UInt16, String, NSEvent.ModifierFlags)] {
            _ = m.handleKey(try key(code, chars, mods))
        }
        #expect(m.current == nil && m.ratings.isEmpty && m.pendingDelete == nil)
    }

    @Test("KC-118：有菜单项的动作按键都认领（返回 true），菜单不会再执行一次；新动作的执行函数还没有时按了没有反应")
    func menuActionsClaimed() throws {
        // 0.7 由菜单执行的 ⌥⌘C、⇧⌘E 和这一版新加、执行函数还没有的默认键
        let rows: [(UInt16, String, NSEvent.ModifierFlags)] = [
            (14, "E", [.command, .shift]),          // 导出为 JPEG：不是 RAW，菜单项灰着，按了没有反应
        ]
        let m = try model()
        let before = m.current?.url
        for (code, chars, mods) in rows {
            #expect(m.handleKey(try key(code, chars, mods)), "\(code) \(mods.rawValue)")
        }
        #expect(m.current?.url == before && m.toast == nil)
        // 第二部分做好的（边栏、上一级、上一个 / 下一个、刷新）：一样认领，执行见 SidebarKeysTests、FolderNavTests
        let done: [(UInt16, String, NSEvent.ModifierFlags)] = [
            (1, "\u{13}", [.control, .command]),    // 显示或隐藏边栏 ⌃⌘S
            (126, "", [.command, .function]),       // 上一级 ⌘↑
            (126, "", [.option, .command, .function]),
            (125, "", [.option, .command, .function]),
            (15, "r", .command),                    // 刷新
        ]
        for (code, chars, mods) in done {
            let fresh = try model()
            #expect(fresh.handleKey(try key(code, chars, mods)), "\(code) \(mods.rawValue)")
            fresh.cancelFolderSearch()
            fresh.scanTask?.cancel()   // ⌘↑ 真的去打开上一级（临时目录）：不等它
        }
        // 新建文件夹、用所选项新建文件夹（NF-02、NF-28）：认领并打开对话框，执行见 NewFolderTests、NewFolderWithSelectionTests
        for (code, chars, mods) in [(45, "N", [.shift, .command]), (45, "\u{e}", [.control, .command])] as [(UInt16, String, NSEvent.ModifierFlags)] {
            let fresh = try model()
            #expect(fresh.handleKey(try key(code, chars, mods)), "\(code) \(mods.rawValue)")
            #expect(fresh.folderDialog != nil)
            fresh.cancelFolderDialog()
        }
        // 能不能用 = 菜单项灰不灰
        #expect(m.isShortcutEnabled(.exportJPEG) == (m.fileMenu(.menuBarFile).first { $0.action == .exportJPEG }?.enabled ?? false))
        #expect(m.isShortcutEnabled(.copyPath) == (m.fileMenu(.menuBarFile).first { $0.action == .copyPath }?.enabled ?? false))
        #expect(m.isShortcutEnabled(.folderEnclosing) == m.canGoEnclosing)
        #expect(m.isShortcutEnabled(.folderNew) == m.canNewFolder)
        // 图标视图没有选中：拷贝文件路径灰着，⌥⌘C 认领但不拷
        m.setViewMode(.grid)
        m.deselectAllInGrid()
        #expect(!m.isShortcutEnabled(.copyPath))
        #expect(m.handleKey(try key(8, "ç", [.option, .command])))
    }

    @Test("KC-118：默认数据里每个有菜单项、有键的动作，按它的第一个键分发都认领")
    func everyMenuActionReturnsTrue() throws {
        let layout = try abc()
        let noMenu: Set<ShortcutAction> = [.videoBack5, .videoForward5, .videoFrameBack, .videoFrameForward, .videoMute, .videoPlayPause]
        for action in ShortcutAction.allCases where action.isBuilt && !noMenu.contains(action) {
            guard let stroke = Keymap.standard.primaryKey(for: action) else { continue }
            let chord = Keymap.chord(for: stroke, in: layout)
            guard case .code(let code) = chord.key else { continue }
            var flags: NSEvent.ModifierFlags = []
            if chord.mods.contains(.command) { flags.insert(.command) }
            if chord.mods.contains(.shift) { flags.insert(.shift) }
            if chord.mods.contains(.option) { flags.insert(.option) }
            if chord.mods.contains(.control) { flags.insert(.control) }
            let m = try model()
            #expect(m.handleKey(try key(code, layout.char(code), flags)), "\(action.rawValue)")
            if m.slideshow != nil { m.stopSlideshow() }
            if m.pendingDelete != nil { m.cancelDelete() }
            m.cancelFolderSearch()
            m.scanTask?.cancel()
        }
    }
}
