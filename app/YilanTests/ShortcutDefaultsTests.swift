import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Yilan

// v0.8 第一部分 K1：动作清单和默认键（技术方案第一部分 3.1、第 7 节 ShortcutDefaultsTests；spec KC-02、KC-03、KC-16、KC-74、KA-01 至 KA-60）。
// 61 个动作、ID 快照（改名就失败）、组和行序、默认键逐行对 KA 表、新默认键不在系统清单、默认键彼此不撞、没做的尽量做不出现；
// 另有 KeyStroke 的存储格式、菜单和悬停提示几个接口。键帽文字按 ABC 布局算（和机器当前用什么输入法无关）。

private typealias M = KeyChord.Mods

@MainActor
private func abc() throws -> KeyLayout {
    try #require(KeyLayout.load(id: "com.apple.keylayout.ABC"))
}

/// 键帽文字（空格键按界面语言写）
private let space = String(localized: "空格", comment: "快捷键列表里的空格键")

@Suite("动作清单和默认键（v0.8 K1）")
struct ShortcutDefaultsTests {
    /// ID 快照：存储、测试都认它，永不改名（技术方案 3.1、4.4）。顺序就是设置表的行序（KC-02）
    static let idSnapshot = [
        "rate.1", "rate.2", "rate.3", "rate.4", "rate.5", "rate.clear",
        "tag.red", "tag.orange", "tag.yellow", "tag.green", "tag.blue", "tag.purple", "tag.gray", "tag.clearAll",
        "go.previous", "go.next", "go.first", "go.last", "view.toggleMode", "type.all", "type.images", "type.videos",
        "filter.panel", "filter.clear", "view.strip", "slideshow",
        "sidebar.toggle", "folder.enclosing", "folder.previous", "folder.next", "folder.back", "folder.forward",
        "folder.new", "folder.newWithSelection", "folder.refresh",
        "zoom.fit", "zoom.actual", "zoom.toggle", "zoom.in", "zoom.out", "fullScreen", "fillWindow", "info",
        "rotate.right", "rotate.left", "cheatSheet",
        "exportJPEG", "favorite.1", "favorite.2", "favorite.3", "trash", "copyPath", "copyFileNames",
        // 视频组“播放 / 暂停”排第一（画板 507、KC-155；规格 KA 表把 KA-60 排在最后，和设计稿不一致，照设计稿）
        "video.playPause", "video.back5", "video.forward5", "video.frameBack", "video.frameForward", "video.mute",
        "video.saveFrame", "video.copyFrame",
    ]

    @Test("61 个动作，ID 和顺序和快照一致；case 名是 ID 去掉点后的驼峰（第零部分 1.1）")
    func ids() {
        #expect(ShortcutAction.allCases.count == 61)
        #expect(ShortcutAction.allCases.map(\.rawValue) == Self.idSnapshot)
        for a in ShortcutAction.allCases {
            var camel = ""
            var upper = false
            for c in a.rawValue {
                if c == "." { upper = true; continue }
                camel += upper ? c.uppercased() : String(c)
                upper = false
            }
            #expect(String(describing: a) == camel, "\(a.rawValue)")
            #expect(ShortcutAction(rawValue: a.rawValue) == a)
        }
        // 第二、三部分用到的几个名字
        #expect(ShortcutAction.folderEnclosing.rawValue == "folder.enclosing")
        #expect(ShortcutAction.sidebarToggle.rawValue == "sidebar.toggle")
        #expect(ShortcutAction.rate5.rawValue == "rate.5")
    }

    @Test("按数字取：rate(0) 是清除星级，favorite 从 0 数，tag(0) 是清除全部标签")
    func numbered() {
        #expect((1...5).map { ShortcutAction.rate($0) } == [.rate1, .rate2, .rate3, .rate4, .rate5])
        #expect(ShortcutAction.rate(0) == .rateClear)
        #expect((0...2).map { ShortcutAction.favorite($0) } == [.favorite1, .favorite2, .favorite3])
        #expect((1...7).map { ShortcutAction.tag($0) } == [.tagRed, .tagOrange, .tagYellow, .tagGreen, .tagBlue, .tagPurple, .tagGray])
        #expect(ShortcutAction.tag(0) == .tagClearAll)
        // 和 KeyCommand 对得上
        for n in 0...5 { #expect(ShortcutAction.rate(n).defaults.command == .rate(n)) }
        for n in 0...7 { #expect(ShortcutAction.tag(n).defaults.command == .tag(n)) }
        for i in 0...2 { #expect(ShortcutAction.favorite(i).defaults.command == .favorite(i)) }
    }

    @Test("分组和组里的行序（KC-02、KA 表）；没做的尽量做不出现（KC-16）")
    func groups() {
        #expect(ShortcutGroup.allCases == [.rating, .tags, .browsing, .folders, .viewing, .files, .video, .unchangeable])
        let expected: [ShortcutGroup: [ShortcutAction]] = [
            .rating: [.rate1, .rate2, .rate3, .rate4, .rate5, .rateClear],
            .tags: [.tagRed, .tagOrange, .tagYellow, .tagGreen, .tagBlue, .tagPurple, .tagGray, .tagClearAll],
            .browsing: [.goPrevious, .goNext, .goFirst, .goLast, .viewToggleMode, .typeAll, .typeImages, .typeVideos,
                        .filterPanel, .filterClear, .viewStrip, .slideshow],
            .folders: [.sidebarToggle, .folderEnclosing, .folderPrevious, .folderNext, .folderBack, .folderForward,
                       .folderNew, .folderNewWithSelection, .folderRefresh],
            .viewing: [.zoomFit, .zoomActual, .zoomToggle, .zoomIn, .zoomOut, .fullScreen, .fillWindow, .info,
                       .rotateRight, .rotateLeft, .cheatSheet],
            .files: [.exportJPEG, .favorite1, .favorite2, .favorite3, .trash, .copyPath, .copyFileNames],
            .video: [.videoPlayPause, .videoBack5, .videoForward5, .videoFrameBack, .videoFrameForward, .videoMute, .videoSaveFrame, .videoCopyFrame],
            .unchangeable: [],
        ]
        for g in ShortcutGroup.allCases {
            let all = ShortcutAction.allCases.filter { $0.group == g }
            #expect(all == expected[g], "\(g)")
            #expect(g.actions == all.filter(\.isBuilt), "\(g)")
        }
        // 尽量做的三行跟着开关走
        #expect(ShortcutAction.folderBack.defaults.feature == .backForward)
        #expect(ShortcutAction.folderForward.defaults.feature == .backForward)
        #expect(ShortcutAction.copyFileNames.defaults.feature == .copyFileNames)
        #expect(ShortcutAction.allCases.filter { $0.defaults.feature != nil } == [.folderBack, .folderForward, .copyFileNames])
        #expect(ShortcutGroup.folders.actions.contains(.folderBack) == BuildFeature.backForward.isBuilt)
        #expect(ShortcutGroup.files.actions.contains(.copyFileNames) == BuildFeature.copyFileNames.isBuilt)
        // 开发期：尽量做的做完一项改一行（负责人要求全部都做）；SP1 拷贝文件名（第三部分）、KC10 ⇧ 评星并跳（第一部分 K6）已做
        #expect(BuildFeature.copyFileNames.isBuilt)
        #expect(BuildFeature.shiftRateAdvance.isBuilt)
        // 必须做的 56 行（v0.8.1 去掉了“编辑”），加上已经打开的尽量做那几行
        let optionalBuilt = ShortcutAction.allCases.filter { $0.defaults.feature?.isBuilt == true }.count
        #expect(ShortcutAction.allCases.filter(\.isBuilt).count == 58 + optionalBuilt)
        // “不能改的”一组 6 行（KC-12）：v0.8 在“打开…”后面、Esc 前面加“进入文件夹 ⌘↓”（GF-41a）
        #expect(ShortcutDefaults.unchangeable.map(\.keys) == [["⌘A", "⌥⌘A"], ["⌘C"], ["⌘Z", "⇧⌘Z"], ["⌘O"], ["⌘↓"], ["Esc"]])
        #expect(ShortcutDefaults.unchangeable[4].name.key == "shortcuts.unchangeable.enterFolder")
    }

    /// KA 表“默认键”一列（键帽文字）；每个动作最多一个（8.37 KO-01、KO-03）
    static let defaultLabels: [ShortcutAction: [String]] = [
        .rate1: ["1"], .rate2: ["2"], .rate3: ["3"], .rate4: ["4"], .rate5: ["5"], .rateClear: ["0"],
        .tagRed: ["⌃1"], .tagOrange: ["⌃2"], .tagYellow: ["⌃3"], .tagGreen: ["⌃4"], .tagBlue: ["⌃5"], .tagPurple: ["⌃6"],
        .tagGray: ["⌃7"], .tagClearAll: ["⌃0"],
        .goPrevious: ["←"], .goNext: ["→"], .goFirst: ["Home"], .goLast: ["End"],
        .viewToggleMode: ["G"], .typeAll: ["⌘1"], .typeImages: ["⌘2"], .typeVideos: ["⌘3"],
        .filterPanel: ["⌘F"], .filterClear: ["⌥⌘F"], .viewStrip: ["T"], .slideshow: ["⇧⌘F"],
        .sidebarToggle: ["⌃⌘S"], .folderEnclosing: ["⌘↑"], .folderPrevious: ["⌥⌘↑"], .folderNext: ["⌥⌘↓"],
        .folderBack: ["⌘["], .folderForward: ["⌘]"], .folderNew: ["⇧⌘N"], .folderNewWithSelection: ["⌃⌘N"], .folderRefresh: ["⌘R"],
        .zoomFit: ["⌘9"], .zoomActual: ["⌘0"], .zoomToggle: ["Z"], .zoomIn: ["⌘+"], .zoomOut: ["⌘−"],
        .fullScreen: ["F"], .fillWindow: ["⇧F"], .info: ["I"], .rotateRight: ["R"], .rotateLeft: ["⇧R"], .cheatSheet: ["?"],
        .exportJPEG: ["⇧⌘E"], .favorite1: ["⌥1"], .favorite2: ["⌥2"], .favorite3: ["⌥3"],
        .trash: ["⌫"], .copyPath: ["⌥⌘C"], .copyFileNames: [],
        .videoBack5: ["J"], .videoForward5: ["L"], .videoFrameBack: [","], .videoFrameForward: ["."], .videoMute: ["M"],
        .videoSaveFrame: ["⇧⌘S"], .videoCopyFrame: ["⇧⌘C"],
        .videoPlayPause: [space],
    ]

    @Test("默认键逐行对 KA 表（KA-01 至 KA-60），每行最多一个；没有固定键了，← → 附带 ↑ ↓、PageUp / PageDown（8.37 KO-01 至 KO-04）")
    @MainActor
    func defaultKeys() throws {
        let layout = try abc()
        #expect(Self.defaultLabels.count == 61)
        for a in ShortcutAction.allCases {
            #expect(a.defaults.keys.map { $0.label(in: layout) } == Self.defaultLabels[a], "\(a.rawValue)")
            #expect(a.defaults.keys.count <= 1)
        }
        // ← → 附带的按法（KO-04）：↑ ↓、PageUp / PageDown 和带 ⇧ 的
        #expect(ShortcutAction.goPrevious.defaults.legacy.map { $0.label(in: layout) } == ["↑", "⇧↑", "PageUp", "⇧PageUp"])
        #expect(ShortcutAction.goNext.defaults.legacy.map { $0.label(in: layout) } == ["↓", "⇧↓", "PageDown", "⇧PageDown"])
        // 小键盘那一份（KC-39、决定 6）：评星、标签、⌘1–⌘3、⌘9、⌘0、⌥1–⌥3、⌘+、⌘−
        let keypad: Set<ShortcutAction> = [.rate1, .rate2, .rate3, .rate4, .rate5, .rateClear,
                                           .tagRed, .tagOrange, .tagYellow, .tagGreen, .tagBlue, .tagPurple, .tagGray, .tagClearAll,
                                           .typeAll, .typeImages, .typeVideos, .zoomFit, .zoomActual, .favorite1, .favorite2, .favorite3,
                                           .zoomIn, .zoomOut]
        #expect(Set(ShortcutAction.allCases.filter { $0.defaults.keys.contains(where: \.keypadTwin) }) == keypad)
        // ⇧⌘ 那一份（KC-43）：只有 ⌘1、⌘2、⌘3、⌘9、⌘0
        let shiftCommand: Set<ShortcutAction> = [.typeAll, .typeImages, .typeVideos, .zoomFit, .zoomActual]
        #expect(Set(ShortcutAction.allCases.filter { $0.defaults.keys.contains(where: \.hasShiftCommandTwin) }) == shiftCommand)
        // 0.7 的同义键只给 ⌘+、⌘−、?、逗号、句号，和上一个 / 下一个（KO-04）
        #expect(Set(ShortcutAction.allCases.filter { !$0.defaults.legacy.isEmpty })
                == [.zoomIn, .zoomOut, .cheatSheet, .videoFrameBack, .videoFrameForward, .goPrevious, .goNext])
    }

    @Test("按住连续：上一个、下一个、放大、缩小、逐帧、快退、快进连续；评星、标签、送到常用文件夹、清除筛选、幻灯片、铺满窗口只一次（KC-112）")
    func repeats() {
        for a in [ShortcutAction.goPrevious, .goNext, .zoomIn, .zoomOut, .videoFrameBack, .videoFrameForward, .videoBack5, .videoForward5] {
            #expect(a.defaults.repeats, "\(a.rawValue)")
        }
        let once: [ShortcutAction] = [.rate1, .rate2, .rate3, .rate4, .rate5, .rateClear,
                                      .tagRed, .tagOrange, .tagYellow, .tagGreen, .tagBlue, .tagPurple, .tagGray, .tagClearAll,
                                      .favorite1, .favorite2, .favorite3, .filterClear, .slideshow, .fillWindow, .cheatSheet,
                                      .videoSaveFrame, .videoCopyFrame]
        for a in once { #expect(!a.defaults.repeats, "\(a.rawValue)") }
    }

    @Test("新默认键都不在系统清单里（KC-74）：⌃⌘S、⌘↑、⌥⌘↑、⌥⌘↓、⇧⌘N、⌃⌘N、⌘R、⌘[、⌘]、⇧⌘S、⇧⌘C")
    @MainActor
    func newDefaultsNotSystem() throws {
        let layout = try abc()
        let new: [ShortcutAction] = [.sidebarToggle, .folderEnclosing, .folderPrevious, .folderNext, .folderNew,
                                     .folderNewWithSelection, .folderRefresh, .folderBack, .folderForward,
                                     .videoSaveFrame, .videoCopyFrame]
        for a in new {
            for s in a.defaults.keys {
                #expect(SystemShortcuts.check(s, in: layout) == nil, "\(a.rawValue) \(s.label(in: layout))")
            }
        }
        // 清单本身的抽查：⌃2、⌘Q、⇧⌘R 在里面
        #expect(SystemShortcuts.check(.digit(2, [.control]), in: layout)?.rule == "KC-75")
        #expect(SystemShortcuts.check(.char("q", 12, [.command]), in: layout)?.rule == "KA-61")
        #expect(SystemShortcuts.check(.char("r", 15, [.command, .shift]), in: layout)?.rule == "KA-76")
    }

    @Test("默认键彼此不撞（含附带的按法和派生键）：看得到的键各不相同，被盖住的只有规格写明的 ⇧F、⇧R（KC-54）")
    @MainActor
    func noCollisions() throws {
        for layout in [try abc(), try #require(KeyLayout.load(id: "com.apple.keylayout.French")),
                       try #require(KeyLayout.load(id: "com.apple.keylayout.German"))] {
            let keymap = Keymap.standard
            let table = keymap.resolved(in: layout)
            var visible: [KeyChord: ShortcutAction] = [:]
            for a in ShortcutAction.allCases where a.isBuilt {
                for s in keymap.keys(for: a) {
                    let chord = Keymap.chord(for: s, in: layout)
                    #expect(visible[chord] == nil, "\(layout.id)：\(a.rawValue) 和 \(visible[chord]?.rawValue ?? "") 撞了")
                    visible[chord] = a
                    #expect(table[chord] == Keymap.Match(action: a, via: .key(keymap.keys(for: a).firstIndex(of: s)!)))
                }
            }
            // 附带的按法、派生键被别的动作盖住的：只有 F 的 ⇧F（铺满窗口）、R 的 ⇧R（向左旋转）
            var shadowed: Set<String> = []
            for a in ShortcutAction.allCases where a.isBuilt {
                for s in keymap.keys(for: a) {
                    var attached: [KeyChord] = []
                    if let twin = s.keypadTwinCode { attached.append(KeyChord(.code(twin), s.mods)) }
                    if s.hasShiftCommandTwin { attached.append(KeyChord(.code(s.code), [.command, .shift])) }
                    if s.mods.isEmpty, s.key != .code(KeyCode.delete), a.group != .rating {
                        var shifted = s
                        shifted.mods = [.shift]
                        attached.append(Keymap.chord(for: shifted, in: layout))
                    }
                    for chord in attached where table[chord]?.action != a {
                        shadowed.insert("\(a.rawValue)→\(table[chord]?.action.rawValue ?? "nil")")
                    }
                }
                for s in keymap.legacyKeys(for: a) {
                    for chord in Keymap.legacyChords(for: s, in: layout) where table[chord]?.action != a {
                        shadowed.insert("\(a.rawValue) 同义键→\(table[chord]?.action.rawValue ?? "nil")")
                    }
                }
            }
            var expected: Set<String> = ["fullScreen→fillWindow", "rotate.right→rotate.left"]
            // 法文键盘：⇧ 加逗号那个键打出“?”，是快捷键速查的键（和 0.7 一样），逗号就没有派生键
            if layout.id.hasSuffix(".French") { expected.insert("video.frameBack→cheatSheet") }
            #expect(shadowed == expected, "\(layout.id)")
        }
    }

    @Test("没做的尽量做不进查找表、没有键（KC-16、KC-132）")
    @MainActor
    func unbuiltAbsent() throws {
        let table = Keymap.standard.resolved(in: try abc())
        for a in ShortcutAction.allCases where !a.isBuilt {
            #expect(Keymap.standard.keys(for: a).isEmpty)
            #expect(Keymap.standard.primaryKey(for: a) == nil)
            #expect(!table.values.contains { $0.action == a })
        }
        // 评星的派生键 ⇧1 只在做了 KC10 时才有（KC-52）
        #expect((table[KeyChord(.code(18), [.shift])] != nil) == BuildFeature.shiftRateAdvance.isBuilt)
        // 改键存储里留着没做的动作的改动：照样不进表
        var keymap = Keymap()
        keymap.overrides[.folderBack] = [.char("b", 11, .command)]
        #expect(keymap.keys(for: .folderBack).isEmpty == !BuildFeature.backForward.isBuilt)
    }

    @Test("动作名：中英文照 KA 表，字符串目录里两种语言都有；组名照 KC-T03")
    func names() throws {
        let strings = try Catalog.strings()
        for a in ShortcutAction.allCases {
            let entry = try #require(strings[ShortcutDefaults.nameKey(a)], "缺少 \(a.rawValue)")
            #expect(Catalog.value(entry, "zh-Hans") == ShortcutDefaults.names[a], "\(a.rawValue)")
            #expect(Catalog.value(entry, "en") == ShortcutDefaults.englishNames[a], "\(a.rawValue)")
        }
        // KA 表里写明的几条英文（最长的两条 KC-18）
        #expect(ShortcutDefaults.englishNames[.tagPurple] == "Add or Remove Purple Tag")
        #expect(ShortcutDefaults.englishNames[.favorite1] == "Send to Quick Folder 1")
        #expect(ShortcutDefaults.names[.favorite1] == "送到第 1 个常用文件夹")
        let groups = ["rating": ("评星", "Rating"), "tags": ("标签", "Tags"), "browsing": ("浏览", "Browsing"), "folders": ("文件夹", "Folders"),
                      "viewing": ("查看", "Viewing"), "files": ("文件", "Files"), "video": ("视频", "Video"),
                      "unchangeable": ("不能改的", "Can’t Be Changed")]
        for (key, (zh, en)) in groups {
            let entry = try #require(strings["shortcuts.group." + key])
            #expect(Catalog.value(entry, "zh-Hans") == zh)
            #expect(Catalog.value(entry, "en") == en)
        }
        let keypad = try #require(strings["小键盘 %@"])
        #expect(Catalog.value(keypad, "en") == "Keypad %@")
        #expect(Catalog.value(try #require(strings["%@（%@）"]), "en") == "%1$@ (%2$@)")
    }
}

@Suite("一个键的存储格式和显示（v0.8 K1，技术方案 3.2、4.2）")
struct KeyStrokeFormatTests {
    private func json(_ s: KeyStroke) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: try encoder.encode(s), as: UTF8.self)
    }

    @Test("编码照 4.2：code 必有、char 只有字符键有、mods 空时省略、keypad 只写 true、shiftCmd 只写 false；往返不变")
    func codable() throws {
        #expect(try json(.char("p", 35)) == #"{"char":"p","code":35}"#)
        #expect(try json(.code(83)) == #"{"code":83}"#)
        #expect(try json(.code(18, .option)) == #"{"code":18,"mods":["opt"]}"#)
        #expect(try json(.code(51)) == #"{"code":51}"#)
        #expect(try json(.digit(1, .control, keypad: true)) == #"{"code":18,"keypad":true,"mods":["ctrl"]}"#)
        var noTwin = KeyStroke.digit(1, .command)
        noTwin.shiftCommandTwin = false
        #expect(try json(noTwin) == #"{"code":18,"mods":["cmd"],"shiftCmd":false}"#)
        #expect(try json(.char("k", 40, [.command, .shift, .option, .control])) == #"{"char":"k","code":40,"mods":["ctrl","opt","shift","cmd"]}"#)
        let all: [KeyStroke] = ShortcutAction.allCases.flatMap { $0.defaults.keys + $0.defaults.legacy } + [noTwin]
        for s in all {
            let back = try JSONDecoder().decode(KeyStroke.self, from: Data(try json(s).utf8))
            #expect(back == s && back.key == s.key && back.keypadTwin == s.keypadTwin && back.shiftCommandTwin == s.shiftCommandTwin)
        }
        // 不认识的修饰键、键码超出范围、空字符：这一个键读不出来（KC-132 由 K3 把整行原样留着）
        for bad in [#"{"code":18,"mods":["hyper"]}"#, #"{"code":300}"#, #"{"code":1,"char":""}"#, #"{"char":"a"}"#] {
            #expect(throws: (any Error).self) { try JSONDecoder().decode(KeyStroke.self, from: Data(bad.utf8)) }
        }
    }

    @Test("== 和哈希只看键和修饰键：字符键只比字符，不比录的位置；附带按法的标记不算")
    func equality() {
        #expect(KeyStroke.char("p", 35) == KeyStroke.char("p", 12))
        #expect(KeyStroke.char("p", 35) != KeyStroke.char("p", 35, .shift))
        #expect(KeyStroke.digit(1, keypad: true) == KeyStroke.digit(1))
        #expect(KeyStroke.code(83) != KeyStroke.digit(1))
        #expect(Set([KeyStroke.char("a", 0), .char("A", 12)]).count == 1)
    }

    @Test("键帽文字（KC-99）：修饰键 ⌃⌥⇧⌘ 在前；小键盘写“小键盘 1”；F 键、方向键、⌫ ⌦ 等写名字；字母大写；连字符写成减号")
    @MainActor
    func labels() throws {
        let layout = try abc()
        let keypad1 = String(localized: "小键盘 \("1")", comment: "键帽：小键盘的键，%@ 是键上的字")
        let rows: [(KeyStroke, String)] = [
            (.char("k", 40, [.command, .shift, .option, .control]), "⌃⌥⇧⌘K"),
            (.code(83), keypad1),
            (.code(83, .control), "⌃" + keypad1),
            (.code(105), "F13"), (.code(80), "F19"), (.code(122), "F1"),
            (.code(117), "⌦"), (.code(51), "⌫"), (.code(53), "Esc"), (.code(48), "⇥"), (.code(36), "↩"),
            (.code(115), "Home"), (.code(119), "End"), (.code(116), "PageUp"), (.code(121), "PageDown"),
            (.code(123), "←"), (.code(124), "→"), (.code(126), "↑"), (.code(125), "↓"), (.code(49), space),
            (.char("-", 27), "−"), (.char("/", 44), "/"), (.char("[", 33, .command), "⌘["), (.char("p", 35), "P"),
        ]
        for (s, label) in rows { #expect(s.label(in: layout) == label, "\(label)") }
    }

    @Test("菜单上的键（技术方案 3.4）：F13 等功能键用 AppKit 的功能键字符，⌫ 照 0.7，小键盘写不出返回 nil；换成 SwiftUI 快捷键")
    func menuKeys() {
        func ch(_ v: Int) -> String { String(Character(UnicodeScalar(UInt32(v))!)) }
        #expect(KeyStroke.code(105).menuShortcut == MenuShortcut(key: ch(NSF13FunctionKey)))
        #expect(KeyStroke.code(80).menuShortcut == MenuShortcut(key: ch(NSF19FunctionKey)))
        #expect(KeyStroke.code(117).menuShortcut == MenuShortcut(key: ch(NSDeleteFunctionKey)))
        #expect(KeyStroke.code(116).menuShortcut == MenuShortcut(key: ch(NSPageUpFunctionKey)))
        #expect(KeyStroke.code(126, .command).menuShortcut == MenuShortcut(key: ch(NSUpArrowFunctionKey), command: true))
        #expect(KeyStroke.code(125, [.option, .command]).menuShortcut == MenuShortcut(key: ch(NSDownArrowFunctionKey), command: true, option: true))
        #expect(KeyStroke.code(51).menuShortcut == .delete)
        #expect(KeyStroke.char("[", 33, .command).menuShortcut == MenuShortcut(key: "[", command: true))
        #expect(KeyStroke.code(83).menuShortcut == nil)
        #expect(KeyStroke.code(69, .command).menuShortcut == nil)
        let up = KeyStroke.code(126, .command).menuShortcut!.keyboardShortcut
        #expect(up.key.character == KeyEquivalent.upArrow.character && up.modifiers == .command)
        #expect(MenuShortcut.delete.keyboardShortcut.key.character == KeyEquivalent.delete.character)
    }

    @Test("菜单写排在前面的键，小键盘的跳到下一个，没有就不写（KC-140、KC-142）；悬停提示有键写“名字（键）”，没键只写名字（KC-165）")
    @MainActor
    func menuAndHelp() throws {
        let layout = try abc()
        var keymap = Keymap()
        keymap.overrides[.rate1] = [.digit(6)]
        keymap.overrides[.tagGreen] = [.digit(8, .control, keypad: true)]
        keymap.overrides[.info] = []
        keymap.overrides[.rate2] = [.code(84)]                   // 只剩小键盘 2：菜单写不出来，不写（8.37 KO-15）
        #expect(keymap.menuKey(for: .rate1) == .digit(6))
        #expect(keymap.menuKey(for: .tagGreen)?.menuShortcut == MenuShortcut(key: "8", control: true))
        #expect(keymap.menuKey(for: .rate2) == nil)
        #expect(keymap.keyboardShortcut(for: .rate2) == nil)
        #expect(keymap.menuKey(for: .info) == nil)
        #expect(keymap.primaryKey(for: .rate2) == .code(84))
        #expect(keymap.primaryKey(for: .info) == nil)
        #expect(Keymap.standard.menuKey(for: .trash)?.menuShortcut == .delete)   // 默认只有 ⌫（8.37 KO-03）
        #expect(Keymap.standard.primaryKey(for: .favorite1) == .digit(1, .option))
        // 悬停提示
        #expect(Shortcuts.help("信息", .info, keymap: keymap, layout: layout) == "信息")
        let withKey = Shortcuts.help("信息", .info, keymap: .standard, layout: layout)
        #expect(withKey == String(localized: "\("信息")（\("I")）", comment: "悬停提示：按钮的名字（快捷键）"))
        #expect(withKey.contains("信息") && withKey.contains("I") && withKey != "信息")
        #expect(Shortcuts.help("放大", .zoomIn, keymap: .standard, layout: layout).contains("⌘+"))
        // 默认数据下 MenuShortcut.for 读的是全局那一份
        #expect(MenuShortcut.for(.rate5) == MenuShortcut(key: "5"))
        #expect(MenuShortcut.for(.copyFileNames) == nil)
        #expect(Shortcuts.help("信息", .info).hasPrefix("信息"))
    }
}

/// 字符串目录（照 LocalizationTests 的读法）
enum Catalog {
    static func strings() throws -> [String: [String: Any]] {
        let dir = ProcessInfo.processInfo.environment["YILAN_RESOURCES_DIR"].map(URL.init(fileURLWithPath:))
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Yilan/Resources")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appendingPathComponent("Localizable.xcstrings"))) as? [String: Any]
        return try #require(json?["strings"] as? [String: [String: Any]])
    }

    static func value(_ entry: [String: Any], _ language: String) -> String? {
        let unit = ((entry["localizations"] as? [String: Any])?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
        return unit?["value"] as? String
    }
}
