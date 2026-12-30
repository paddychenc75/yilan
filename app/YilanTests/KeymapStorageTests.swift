import Foundation
import SwiftUI
import Testing
@testable import Yilan

// v0.8 K3 按键数据的存取（技术方案第一部分 4.1 至 4.3、第 7 节 KeymapStorageTests）：独立的 UserDefaults 套件，
// 只存差异、删光存空数组、挤掉的默认键存下、往返；坏数据 → 全默认；不认识的行原样写回；两个动作同一个键 → 用默认；
// 新版本的默认键撞用户的键；systemOK 存取和全部恢复清空；换布局重算；存过两个键的行只留第一个（8.37 KO-14）。
// 对应 spec KC-125 至 KC-133、KC-193、KC-201、KC-203

private let key = AppSettings.Key.shortcutOverrides
private let P = KeyStroke.char("p", 35)

@MainActor
private func abc() throws -> KeyLayout { try #require(KeyLayout.load(id: "com.apple.keylayout.ABC")) }

/// 一个空的独立套件
private func suite() -> UserDefaults { T5.emptySuite().defaults }

private func stored(_ d: UserDefaults) -> String? { d.data(forKey: key).map { String(decoding: $0, as: UTF8.self) } }

@Suite("按键数据的存取（v0.8 K3）", .serialized)
@MainActor
struct KeymapStorageTests {
    @Test("KC-129：没有存下的改动 = 全部默认；全默认时不写这个键")
    func emptyIsDefault() throws {
        let d = suite()
        let store = KeymapStore(defaults: d, layout: try abc())
        #expect(store.keymap == .standard)
        store.apply(.standard)
        #expect(d.object(forKey: key) == nil)
    }

    @Test("KC-126、KC-127：每次改动立即写，只写和默认不一样的那一行；JSON 按键名排序，同样的内容字节一样；退出再打开仍然有效")
    func onlyDifferences() throws {
        let d = suite()
        let layout = try abc()
        let store = KeymapStore(defaults: d, layout: layout)
        let rev = store.revision
        store.apply(Keymap.standard.assigning(P, to: .rate5, layout: layout))
        #expect(store.revision == rev + 1)
        #expect(stored(d) == #"{"actions":{"rate.5":[{"char":"p","code":35}]},"version":1}"#)
        let reopened = KeymapStore(defaults: d, layout: layout)
        #expect(reopened.keymap == store.keymap)
        #expect(reopened.match(35, [])?.action == .rate5 && reopened.match(23, []) == nil)
    }

    @Test("KC-127、KC-128：删光存空数组；冲突时被挤掉的默认键记成删掉了，下次启动不会又冒出来")
    func removedAndSqueezed() throws {
        let d = suite()
        let layout = try abc()
        let store = KeymapStore(defaults: d, layout: layout)
        store.apply(Keymap.standard.removingKey(from: .cheatSheet))
        store.apply(store.keymap.assigning(.char("r", 15), to: .rate5, layout: layout))
        let json = try #require(stored(d))
        #expect(json.contains(#""cheatSheet":[]"#) && json.contains(#""rotate.right":[]"#))
        let reopened = KeymapStore(defaults: d, layout: layout)
        #expect(reopened.keymap.keys(for: .rotateRight).isEmpty && reopened.keymap.keys(for: .cheatSheet).isEmpty)
        #expect(reopened.match(15, [])?.action == .rate5)
    }

    @Test("附带按法的标记也存：小键盘那一份被拿走写 keypad 不写，⇧⌘ 那一份被拿走写 shiftCmd:false")
    func flags() throws {
        let d = suite()
        let layout = try abc()
        let store = KeymapStore(defaults: d, layout: layout)
        var k = Keymap.standard.assigning(.code(83), to: .favorite1, layout: layout)
        k = k.assigning(.digit(1, [.shift, .command]), to: .rate5, layout: layout)
        store.apply(k)
        let json = try #require(stored(d))
        #expect(json.contains(#""rate.1":[{"code":18}]"#))
        #expect(json.contains(#""type.all":[{"code":18,"keypad":true,"mods":["cmd"],"shiftCmd":false}]"#))
        #expect(KeymapStore(defaults: d, layout: layout).keymap == k)
    }

    @Test("KC-132：读不出来（不是 JSON、actions 不是字典）按全部默认，不删坏数据；下次改键时覆盖")
    func corrupt() throws {
        let layout = try abc()
        for bad in [Data("garbage".utf8), Data(#"{"version":1,"actions":[1,2]}"#.utf8), Data(#"[]"#.utf8)] {
            let d = suite()
            d.set(bad, forKey: key)
            let store = KeymapStore(defaults: d, layout: layout)
            #expect(store.keymap == .standard)
            #expect(d.data(forKey: key) == bad)
            store.apply(Keymap.standard.assigning(P, to: .rate5, layout: layout))
            #expect(stored(d) == #"{"actions":{"rate.5":[{"char":"p","code":35}]},"version":1}"#)
        }
        // 不是 Data（被别的程序写成了字符串）
        let d = suite()
        d.set("oops", forKey: key)
        #expect(KeymapStore(defaults: d, layout: layout).keymap == .standard)
    }

    @Test("KC-132：认不出的行（以后版本的动作、没做的尽量做、不认识的键）不生效、原样留着，下次保存写回；其余照常；存了三个键的行只留第一个（KO-14）")
    func unknownRows() throws {
        let d = suite()
        let layout = try abc()
        // “没做的尽量做”取当前还没打开的一项（各部分做完一项就把它打开，写死某一项会跟着失效）
        let unbuilt = ShortcutAction.allCases.first { !$0.isBuilt }?.rawValue
        let unbuiltRow = unbuilt.map { #"""# + $0 + #"":[{"code":5}],"# } ?? ""
        let json = #"{"actions":{"# + unbuiltRow + #""future.thing":[{"code":5,"mods":["hyper"]}],"rate.4":[{"code":200}],"#
            + #""rate.3":[{"code":1},{"code":2},{"code":3}],"rate.5":[{"char":"p","code":35}]},"version":2,"whatever":true}"#
        d.set(Data(json.utf8), forKey: key)
        let store = KeymapStore(defaults: d, layout: layout)
        #expect(store.keymap.keys(for: .rate5) == [P])
        #expect(store.keymap.keys(for: .rate4) == ShortcutAction.rate4.defaults.keys)
        #expect(store.keymap.keys(for: .rate3) == [.code(1)])
        #expect(Set(store.keymap.unknown.keys) == Set(["future.thing", "rate.4"] + (unbuilt.map { [$0] } ?? [])))
        // 改别的键后保存：认不出的行原样写回
        store.apply(store.keymap.assigning(.char("x", 7), to: .rotateRight, layout: layout))
        let saved = try #require(stored(d))
        #expect(saved.contains(#""future.thing":[{"code":5,"mods":["hyper"]}]"#))
        #expect(saved.contains(#""rate.4":[{"code":200}]"#))
        if let unbuilt { #expect(saved.contains(#"""# + unbuilt + #"":[{"code":5}]"#)) }
        #expect(saved.contains(#""rate.3":[{"code":1}]"#))
        #expect(saved.contains(#""rotate.right":[{"char":"x","code":7}]"#))
        #expect(saved.contains(#""version":1"#))
    }

    @Test("KC-193：两个动作存了同一个键（手改坏了），这几行都当作认不出、用默认；别的行照常")
    func duplicates() throws {
        let d = suite()
        let layout = try abc()
        let json = #"{"actions":{"rate.4":[{"char":"p","code":35}],"rate.5":[{"char":"p","code":35}],"info":[{"char":"k","code":40}]},"version":1}"#
        d.set(Data(json.utf8), forKey: key)
        let k = KeymapStore(defaults: d, layout: layout).keymap
        #expect(k.keys(for: .rate4) == ShortcutAction.rate4.defaults.keys && k.keys(for: .rate5) == ShortcutAction.rate5.defaults.keys)
        #expect(k.keys(for: .info) == [.char("k", 40)])
        #expect(Set(k.unknown.keys) == ["rate.4", "rate.5"])
    }

    @Test("KA-81：旧设置里录给别的动作的 ⌘↓ 载入时去掉，留下后面那个键；只有这一个键的显示“未设置”；去掉后和默认一样的行不算改动；⌥⌘↓ 不动")
    func enterFolderStripped() throws {
        let d = suite()
        let layout = try abc()
        let json = #"{"actions":{"folder.next":[{"code":125,"mods":["opt","cmd"]},{"char":"k","code":40}],"info":[{"code":125,"mods":["cmd"]}],"rate.4":[{"code":125,"mods":["cmd"]},{"code":21,"keypad":true}],"rate.5":[{"code":125,"mods":["cmd"]},{"char":"p","code":35}]},"version":1}"#
        d.set(Data(json.utf8), forKey: key)
        let store = KeymapStore(defaults: d, layout: layout)
        let k = store.keymap
        #expect(k.keys(for: .rate5) == [P])
        #expect(k.keys(for: .info).isEmpty && k.overrides[.info] == [])
        #expect(ShortcutTableModel.row(for: .info, keymap: k, layout: layout).caps.map(\.style) == [.unset])
        #expect(k.overrides[.rate4] == nil && k.keys(for: .rate4) == ShortcutAction.rate4.defaults.keys)
        // ⌥⌘↓、K 两个键：只留第一个（KO-14），和默认一样，不算改动
        #expect(k.keys(for: .folderNext) == [.code(KeyCode.down, [.option, .command])] && k.overrides[.folderNext] == nil)
        #expect(k.unknown.isEmpty)
        #expect(store.match(KeyCode.down, [.command]) == nil)
        // 不提示，下次存的时候就不再有 ⌘↓
        store.apply(store.keymap)
        #expect(stored(d)?.contains(#"{"code":125,"mods":["cmd"]}"#) == false)
        #expect(stored(d)?.contains(#""info":[]"#) == true)
    }

    @Test("KC-131：以后的版本加的默认键正好是用户设给别的动作的键：以用户的为准，这个动作没有键；不存这个结果")
    func newDefaultYields() throws {
        let d = suite()
        let layout = try abc()
        // 模拟：用户在“以前的版本”把 5 设给了送到第 1 个常用文件夹，而 5 是现在评 5 星的默认键
        d.set(Data(#"{"actions":{"favorite.1":[{"code":23}]},"version":1}"#.utf8), forKey: key)
        let store = KeymapStore(defaults: d, layout: layout)
        #expect(store.keymap.keys(for: .rate5).isEmpty)
        #expect(store.match(23, [])?.action == .favorite1)
        #expect(store.keymap.overrides[.rate5] == nil)
        store.apply(store.keymap)
        #expect(stored(d) == #"{"actions":{"favorite.1":[{"code":23}]},"version":1}"#)
    }

    @Test("升级后保留已给其他操作的 ⇧⌘S、⇧⌘C，取帧菜单不冒领，恢复新默认前显示原动作")
    func previousFrameKeyOwners() throws {
        let d = suite()
        let layout = try abc()
        let json = #"{"actions":{"info":[{"char":"s","code":1,"mods":["shift","cmd"]}],"rotate.right":[{"char":"c","code":8,"mods":["shift","cmd"]}]},"version":1}"#
        d.set(Data(json.utf8), forKey: key)
        for _ in 0..<2 {
            let store = KeymapStore(defaults: d, layout: layout)
            let map = store.keymap
            let oldKeys: [(UInt16, ShortcutAction, ShortcutAction)] = [
                (1, .info, .videoSaveFrame), (8, .rotateRight, .videoCopyFrame)
            ]
            for (code, owner, frame) in oldKeys {
                #expect(store.match(code, [.command, .shift])?.action == owner)
                #expect(map.menuKey(for: owner) == frame.defaults.keys.first)
                #expect(map.keys(for: frame).isEmpty)
                #expect(map.menuKey(for: frame) == nil)
                #expect(map.restoreConflicts(for: frame, layout: layout).map { $0.info.owner } == [owner])
            }
            store.apply(map)
        }
    }

    @Test("KC-69、KC-123：systemOK 存取；全部恢复把改动和 systemOK 一起清掉，不再写这个键")
    func systemOKAndRestoreAll() throws {
        let d = suite()
        let layout = try abc()
        let store = KeymapStore(defaults: d, layout: layout)
        store.apply(Keymap.standard.assigning(.code(96), to: .info, layout: layout, systemConfirmed: true))
        #expect(stored(d) == #"{"actions":{"info":[{"code":96}]},"systemOK":[{"code":96}],"version":1}"#)
        let reopened = KeymapStore(defaults: d, layout: layout)
        #expect(reopened.keymap.systemOK == [.code(96)])
        #expect(reopened.keymap.hasChanges)
        reopened.apply(reopened.keymap.restoredAll)
        #expect(d.object(forKey: key) == nil)
        #expect(reopened.keymap == .standard && !reopened.keymap.hasChanges)
    }

    @Test("KC-100：换键盘布局后字符键落到新布局打出它的键，查找表重算、revision 加一；同一个布局不重算")
    func layoutChange() throws {
        let layout = try abc()
        let french = try #require(KeyLayout.load(id: "com.apple.keylayout.French"))
        let store = KeymapStore(keymap: .standard, layout: layout)
        #expect(store.match(6, [])?.action == .zoomToggle)
        let rev = store.revision
        store.layoutChanged(to: layout)
        #expect(store.revision == rev)
        store.layoutChanged(to: french)
        #expect(store.revision == rev + 1 && store.layout == french)
        let z = try #require(french.locate("z"))
        #expect(store.match(z.code, z.mods)?.action == .zoomToggle)
    }

    @Test("RV-05：存下的键不是正好一个字（空的、两个字、一串）：这一行当作认不出、用默认，不进菜单、不崩；原样写回")
    func multiCharacterKey() throws {
        let d = suite()
        let layout = try abc()
        let json = #"{"actions":{"info":[{"char":"ab","code":34}],"rate.5":[{"char":"","code":35}],"fillWindow":[{"char":"e\u0301x","code":14,"mods":["cmd"]}],"rotate.right":[{"char":"x","code":7}]},"version":1}"#
        d.set(Data(json.utf8), forKey: key)
        let store = KeymapStore(defaults: d, layout: layout)
        let k = store.keymap
        #expect(k.keys(for: .info) == ShortcutAction.info.defaults.keys)
        #expect(k.keys(for: .rate5) == ShortcutAction.rate5.defaults.keys)
        #expect(k.keys(for: .fillWindow) == ShortcutAction.fillWindow.defaults.keys)
        #expect(k.keys(for: .rotateRight) == [.char("x", 7)])
        #expect(Set(k.unknown.keys) == ["info", "rate.5", "fillWindow"])
        // 每个动作的菜单键都写得出来（KeyEquivalent 只收一个字）
        for a in ShortcutAction.allCases {
            if let m = k.menuKey(for: a)?.menuShortcut { #expect(m.key.count == 1, "\(a)"); _ = m.keyboardShortcut }
        }
        store.apply(store.keymap)
        #expect(stored(d)?.contains(#""info":[{"char":"ab","code":34}]"#) == true)
    }

    @Test("RV-05：不是一个字的键（比如在内存里拼出来的）不写到菜单上，菜单不写键")
    func multiCharacterMenu() {
        #expect(KeyStroke(.char("ab", recordedCode: 0), [.command]).menuShortcut == nil)
        #expect(KeyStroke(.char("", recordedCode: 0), [.command]).menuShortcut == nil)
        #expect(KeyStroke.char("p", 35, [.command]).menuShortcut?.key == "p")
        let k = Keymap(overrides: [.info: [KeyStroke(.char("ab", recordedCode: 0))]])
        #expect(k.menuKey(for: .info) == nil && k.keyboardShortcut(for: .info) == nil)
    }

    @Test("RV-05：存下的一行里有固定键（⌘Q、⌘W、⌘,、⌘↓、回车、⇥、⌘Tab）或同一个键存了两份：读出来时去掉，留下的第一个键是这一行的键；清单甲的键照留")
    func fixedAndDuplicateKeysDropped() throws {
        let d = suite()
        let layout = try abc()
        let json = #"{"actions":{"info":[{"char":"q","code":12,"mods":["cmd"]},{"char":"k","code":40}],"#
            + #""rate.5":[{"char":"w","code":13,"mods":["cmd"]},{"char":",","code":43,"mods":["cmd"]}],"#
            + #""fillWindow":[{"code":36},{"code":48}],"#
            + #""rotate.right":[{"char":"x","code":7},{"char":"x","code":9}],"#
            + #""rotate.left":[{"char":"y","code":16},{"code":16}],"#
            + #""cheatSheet":[{"code":48,"mods":["cmd"]},{"code":96}]},"version":1}"#
        d.set(Data(json.utf8), forKey: key)
        let store = KeymapStore(defaults: d, layout: layout)
        let k = store.keymap
        #expect(k.unknown.isEmpty)
        #expect(k.keys(for: .info) == [.char("k", 40)])
        #expect(k.keys(for: .rate5).isEmpty && k.overrides[.rate5] == [])
        #expect(k.keys(for: .fillWindow).isEmpty)
        #expect(k.keys(for: .rotateRight) == [.char("x", 7)])
        #expect(k.keys(for: .rotateLeft) == [.char("y", 16)])
        #expect(k.keys(for: .cheatSheet) == [.code(96)])          // F5 是清单甲，照留
        #expect(store.match(12, [.command]) == nil && store.match(13, [.command]) == nil && store.match(36, []) == nil)
        // 按布局认：法文键盘上录的 ⌃⌘A（落在美式 Q 的位置）不是 ⌃⌘Q（锁定屏幕），不去掉
        if let french = KeyLayout.load(id: "com.apple.keylayout.French") {
            let fr = #"{"actions":{"info":[{"char":"a","code":12,"mods":["ctrl","cmd"]}]},"version":1}"#
            d.set(Data(fr.utf8), forKey: key)
            #expect(KeymapStore(defaults: d, layout: french).keymap.keys(for: .info) == [.char("a", 12, [.control, .command])])
        }
        // 默认键都不会被去掉：每个默认键存成“铺满窗口”（它自己的存成“信息”）的键，读出来照留
        for a in ShortcutAction.allCases.filter(\.isBuilt) {
            guard let k = a.defaults.keys.first else { continue }
            let target: ShortcutAction = a == .fillWindow ? .info : .fillWindow
            let row = String(decoding: try JSONEncoder().encode([k]), as: UTF8.self)
            d.set(Data((#"{"actions":{""# + target.rawValue + #"":"# + row + #"},"version":1}"#).utf8), forKey: key)
            #expect(KeymapStore(defaults: d, layout: layout).keymap.keys(for: target) == [k], "\(a)")
        }
    }

    @Test("v0.8.1 RE5：以前给“编辑”改过键：那一行当作认不出、留着不删，别的设置照旧生效；E 空出来，能给别的动作用")
    func removedEditAction() throws {
        let d = suite()
        let layout = try abc()
        let json = #"{"actions":{"edit":[{"char":"k","code":40}],"info":[{"char":"y","code":16}]},"version":1}"#
        d.set(Data(json.utf8), forKey: key)
        let store = KeymapStore(defaults: d, layout: layout)
        #expect(store.keymap.keys(for: .info) == [.char("y", 16)])
        #expect(Array(store.keymap.unknown.keys) == ["edit"])
        #expect(store.match(40, []) == nil && store.match(14, []) == nil)
        store.apply(store.keymap.assigning(.char("e", 14), to: .fillWindow, layout: layout))
        #expect(store.match(14, [])?.action == .fillWindow)
        #expect(KeymapStore(defaults: d, layout: layout).keymap.keys(for: .fillWindow) == [.char("e", 14)])
    }

    @Test("8.37 KO-14：0.8 开发中存了两个键的行读出来只留第一个；存的数据里没有固定键：“下一个 [D]”就是 D，→ 不再翻；别的设置不受影响，不崩")
    func twoKeyRowsKeepFirst() throws {
        let d = suite()
        let layout = try abc()
        let json = #"{"actions":{"go.next":[{"char":"d","code":2}],"tag.red":[{"code":18,"keypad":true,"mods":["ctrl"]},{"code":22}],"#
            + #""trash":[{"code":51},{"code":51,"mods":["cmd"]}],"video.playPause":[{"char":"k","code":40},{"code":105}],"#
            + #""rate.5":[{"char":"p","code":35},{"char":"o","code":31}],"future.thing":[{"code":5}]},"systemOK":[{"code":96}],"version":1}"#
        d.set(Data(json.utf8), forKey: key)
        let store = KeymapStore(defaults: d, layout: layout)
        let k = store.keymap
        // 每行最多一个键
        #expect(ShortcutAction.allCases.allSatisfy { k.keys(for: $0).count <= 1 })
        #expect(k.keys(for: .goNext) == [.char("d", 2)])
        #expect(store.match(2, [])?.action == .goNext && store.match(KeyCode.right, []) == nil && store.match(KeyCode.down, []) == nil)
        // ⌃1（带小键盘那一份）、6：只留 ⌃1，和默认一样，不算改动；6 不归红色标签
        #expect(k.overrides[.tagRed] == nil && k.keys(for: .tagRed) == ShortcutAction.tagRed.defaults.keys && store.match(22, []) == nil)
        // ⌫、⌘⌫：只留 ⌫，和默认一样；⌘⌫ 不删
        #expect(k.overrides[.trash] == nil && store.match(51, [.command]) == nil && store.match(51, [])?.action == .trash)
        #expect(k.keys(for: .videoPlayPause) == [.char("k", 40)] && store.match(KeyCode.space, []) == nil)
        #expect(k.keys(for: .rate5) == [P] && store.match(31, []) == nil)
        // 认不出的行、systemOK 照旧
        #expect(Set(k.unknown.keys) == ["future.thing"] && k.systemOK == [.code(96)])
        // 再存一次：按新格式写（每行一个键），认不出的行原样写回
        store.apply(store.keymap)
        let saved = try #require(stored(d))
        #expect(saved == #"{"actions":{"future.thing":[{"code":5}],"go.next":[{"char":"d","code":2}],"rate.5":[{"char":"p","code":35}],"video.playPause":[{"char":"k","code":40}]},"systemOK":[{"code":96}],"version":1}"#)
    }

    @Test("只在内存里的一份不写存储；测试里的 KeymapStore.shared 是默认数据、美式布局，不读本机设置")
    func memoryOnly() throws {
        let store = KeymapStore(keymap: .standard, layout: try abc())
        store.apply(Keymap.standard.removingKey(from: .rate5))
        #expect(store.match(23, []) == nil)
        #expect(KeymapStore.shared.keymap == .standard)
        #expect(KeymapStore.shared.layout.id == "com.apple.keylayout.ABC")
    }
}
