import Foundation
import Testing
@testable import Yilan

// v0.8 设置页「常用文件夹」背后的纯逻辑（技术方案第三部分 2.8、6.2；spec FV-06、FV-10 至 FV-12、FV-18 至 FV-22、
// FV-26 至 FV-32、FV-36 至 FV-45、FV-46）。视图把设置里的列表交给 FavoriteSettingsEditor，这里直接测它

private func inside(_ name: String, _ mode: FavoriteFolder.Mode = .move) -> FavoriteFolder { FavoriteFolder(place: .inside, name: name, mode: mode) }
private func beside(_ name: String, _ mode: FavoriteFolder.Mode = .move) -> FavoriteFolder { FavoriteFolder(place: .beside, name: name, mode: mode) }
private func fixed(_ path: String) -> FavoriteFolder { FavoriteFolder(url: URL(fileURLWithPath: path)) }

@Suite("常用文件夹设置页：名字框、草稿、换种类（FV-10 至 FV-32）")
struct FavoriteSettingsEditorTests {
    @Test("添加…：加一块草稿（当前文件夹里的、名字空、移动），不在设置里；再点不加第二块、光标回去；满 3 个不能加（FV-10、FV-11、FV-47）")
    func addDraft() throws {
        var editor = FavoriteSettingsEditor()
        #expect(editor.add(savedCount: 1) == .newDraft)
        let draft = try #require(editor.draft)
        #expect(draft.place == .inside && draft.relativeName == nil && draft.mode == .move)
        #expect(editor.add(savedCount: 1) == .focusDraft)
        var full = FavoriteSettingsEditor()
        #expect(full.add(savedCount: 3) == .full)
        #expect(full.draft == nil)
    }

    @Test("草稿：刚添加还没打字不变红；打了又删空是“名字不能空着”；名字第一次合法时才加进设置，方式、种类沿用草稿的（FV-10、FV-29）")
    func draftCommit() throws {
        var list = [fixed("/tmp/a")]
        var editor = FavoriteSettingsEditor()
        _ = editor.add(savedCount: list.count)
        #expect(editor.draftProblem(in: list) == nil)
        editor.setDraftMode(.copy)
        #expect(editor.setDraftPlace(.beside, in: &list) == .switched(selectName: false))
        editor.typeDraft("交付/", in: &list)
        #expect(list.count == 1)
        #expect(editor.draftProblem(in: list) == .rule(.invalidCharacter))
        editor.typeDraft("", in: &list)
        #expect(editor.draftProblem(in: list) == .rule(.empty))
        editor.typeDraft("精修 ", in: &list)
        #expect(list.count == 2 && editor.draft == nil)
        #expect(list[1] == beside("精修", .copy))
        // 框里的字照原样留着（带空格），设置里是去掉首尾空格的（NF-17）
        #expect(editor.text(at: 1, in: list) == "精修 ")
    }

    @Test("草稿换成固定的：先选文件夹；选好后加进设置，方式沿用草稿的（FV-19）")
    func draftToFixed() {
        var list: [FavoriteFolder] = []
        var editor = FavoriteSettingsEditor()
        _ = editor.add(savedCount: 0)
        editor.setDraftMode(.copy)
        #expect(editor.setDraftPlace(.fixed, in: &list) == .needsFolder)
        #expect(editor.draft != nil && list.isEmpty)
        let added = editor.draftBecameFixed([fixed("/tmp/交付")])
        #expect(added.count == 1 && added[0].place == .fixed && added[0].mode == .copy)
        #expect(editor.draft == nil)
    }

    @Test("名字：合法的每改一个字立即写进设置；不合法期间设置里仍是最后一个合法的名字、框里照打的显示（FV-26、FV-28、FV-31）")
    func typing() {
        var list = [inside("精修"), inside("不要")]
        var editor = FavoriteSettingsEditor()
        editor.type("精修2", at: 0, in: &list)
        #expect(list[0].relativeName == "精修2")
        #expect(!editor.isInvalid(at: 0, in: list))
        editor.type("交付/精修", at: 0, in: &list)
        #expect(list[0].relativeName == "精修2")
        #expect(editor.problem(at: 0, in: list) == .rule(.invalidCharacter))
        #expect(editor.text(at: 0, in: list) == "交付/精修")
        #expect(editor.isInvalid(at: 0, in: list))
        editor.type("", at: 0, in: &list)
        #expect(editor.problem(at: 0, in: list) == .rule(.empty))
        editor.type(".精修", at: 0, in: &list)
        #expect(editor.problem(at: 0, in: list) == .rule(.leadingDot))
        #expect(list[0].relativeName == "精修2")
        // 别的块不受影响
        #expect(editor.problem(at: 1, in: list) == nil && editor.text(at: 1, in: list) == "不要")
    }

    @Test("重复：和另一块种类相同、名字相同（不分大小写）算重复，写第几个；换成另一种就不重复了、立即生效（FV-30、FV-22）")
    func duplicates() {
        var list = [inside("Picks"), inside("不要")]
        var editor = FavoriteSettingsEditor()
        editor.type("picks", at: 1, in: &list)
        #expect(editor.problem(at: 1, in: list) == .duplicate(of: 0))
        #expect(list[1].relativeName == "不要")
        #expect(editor.setPlace(.beside, at: 1, in: &list) == .switched(selectName: false))
        #expect(editor.problem(at: 1, in: list) == nil)
        #expect(list[1] == beside("picks"))
    }

    @Test("离开这一页：不合法的名字退回最后一个合法的，红字没了；草稿丢掉（FV-12、FV-32）")
    func leave() {
        var list = [inside("精修")]
        var editor = FavoriteSettingsEditor()
        editor.type("交付/精修", at: 0, in: &list)
        _ = editor.add(savedCount: list.count)
        editor.leave()
        #expect(editor.text(at: 0, in: list) == "精修")
        #expect(editor.problem(at: 0, in: list) == nil)
        #expect(editor.draft == nil)
        #expect(list == [inside("精修")])
    }

    @Test("换种类：固定的 → 相对位置预填名字并全选；相对 → 固定的没记过路径要先选、种类先不变；换成固定的时打着的不合法名字不要了（FV-19、FV-20、FV-21）")
    func places() {
        var list = [fixed("/Volumes/studio-nas/交付/精修"), inside("不要")]
        var editor = FavoriteSettingsEditor()
        #expect(editor.setPlace(.inside, at: 0, in: &list) == .switched(selectName: true))
        #expect(list[0].place == .inside && list[0].relativeName == "精修" && list[0].path == "/Volumes/studio-nas/交付/精修")
        #expect(editor.setPlace(.fixed, at: 1, in: &list) == .needsFolder)
        #expect(list[1] == inside("不要"))
        #expect(editor.setPlace(.inside, at: 1, in: &list) == .unchanged)
        editor.type("a:b", at: 0, in: &list)
        #expect(editor.setPlace(.fixed, at: 0, in: &list) == .switched(selectName: false))
        #expect(list[0].place == .fixed && list[0].relativeName == "精修")
        #expect(editor.problem(at: 0, in: list) == nil)
        // 再换回来：名字还是记着的那个，不用重填（FV-21）
        #expect(editor.setPlace(.beside, at: 0, in: &list) == .switched(selectName: true))
        #expect(editor.text(at: 0, in: list) == "精修")
    }

    @Test("移除：后面的往前补，打着的字跟着块走（FV-46）")
    func remove() {
        var list = [inside("A"), inside("B"), inside("C")]
        var editor = FavoriteSettingsEditor()
        editor.type("C/", at: 2, in: &list)
        editor.removed(at: 0)
        list = FavoriteFolders.removing(0, from: list)
        #expect(editor.text(at: 1, in: list) == "C/")
        #expect(editor.problem(at: 1, in: list) == .rule(.invalidCharacter))
    }

    @Test("名字问题的说明（FV-28 至 FV-30、FV-27 用新建文件夹同一批说明）")
    func problemTexts() {
        #expect(FavoriteFoldersSettings.problemText(.rule(.invalidCharacter)) == String(localized: "名字里不能有“/”或“:”。只能填一层名字。"))
        #expect(FavoriteFoldersSettings.problemText(.rule(.empty)) == String(localized: "名字不能空着。"))
        #expect(FavoriteFoldersSettings.problemText(.rule(.leadingDot)) == String(localized: "以“.”开头的文件夹会被隐藏，换一个名字。"))
        #expect(FavoriteFoldersSettings.problemText(.rule(.tooLong)) == String(localized: "名字太长了。"))
        #expect(FavoriteFoldersSettings.problemText(.duplicate(of: 1)) == String(localized: "和第 \(2) 个重复了。"))
    }
}

@Suite("常用文件夹设置页：“现在按”一行、路径写法（FV-18、FV-36 至 FV-45）")
struct FavoriteNowLineTests {
    private let trip = URL(fileURLWithPath: "/Users/x/Pictures/2026 秋 · 旅行", isDirectory: true)
    private let film = URL(fileURLWithPath: "/Volumes/NAS/张家/底片", isDirectory: true)

    private func to(_ a: String, _ b: String) -> String { String(localized: "现在按：送到“\(a) › \(b)”") }

    @Test("当前文件夹里的：送到“当前文件夹名 › 名字”；旁边的：“上一级 › 名字”；固定的、没有名字的没有这一行（FV-36、FV-37、FV-05）")
    func basic() {
        #expect(FavoriteFolders.nowLine(inside("精修"), current: trip, check: nil, editingInvalid: false) == to("2026 秋 · 旅行", "精修"))
        #expect(FavoriteFolders.nowLine(beside("精修"), current: film, check: nil, editingInvalid: false) == to("张家", "精修"))
        #expect(FavoriteFolders.nowLine(fixed("/tmp/a"), current: trip, check: nil, editingInvalid: false) == nil)
        var unnamed = inside("x")
        unnamed.relativeName = nil
        #expect(FavoriteFolders.nowLine(unnamed, current: trip, check: nil, editingInvalid: false) == nil)
    }

    @Test("目标还不存在：查出来以后加“（还没有，第一次送时建好）”；已经有了、还没查出来都不加（FV-38）")
    func notYet() {
        #expect(FavoriteFolders.nowLine(inside("精修"), current: trip, check: .willCreate, editingInvalid: false)
                == String(localized: "现在按：送到“\("2026 秋 · 旅行") › \("精修")”（还没有，第一次送时建好）"))
        #expect(FavoriteFolders.nowLine(beside("精修"), current: film, check: .willCreate, editingInvalid: false)
                == String(localized: "现在按：送到“\("张家") › \("精修")”（还没有，第一次送时建好）"))
        #expect(FavoriteFolders.nowLine(inside("精修"), current: trip, check: .ready, editingInvalid: false) == to("2026 秋 · 旅行", "精修"))
        #expect(FavoriteFolders.nowLine(inside("精修"), current: trip, check: nil, editingInvalid: false) == to("2026 秋 · 旅行", "精修"))
    }

    @Test("没有打开文件夹；名字不合法期间；正看着的就是目标；盘的最上层；只读；没有权限（FV-40 至 FV-44）")
    func others() {
        #expect(FavoriteFolders.nowLine(inside("精修"), current: nil, check: nil, editingInvalid: false) == String(localized: "现在按：还没有打开文件夹"))
        #expect(FavoriteFolders.nowLine(inside("精修"), current: trip, check: .willCreate, editingInvalid: true)
                == String(localized: "现在按：仍然送到“\("2026 秋 · 旅行") › \("精修")”（改好之前用原来的名字）"))
        let here = URL(fileURLWithPath: "/Users/x/张家/精修", isDirectory: true)
        #expect(FavoriteFolders.nowLine(inside("精修"), current: here, check: nil, editingInvalid: false)
                == String(localized: "现在按：不送（正看着的就是“\("精修")”）"))
        let card = URL(fileURLWithPath: "/Volumes/EOS_DIGITAL", isDirectory: true)
        #expect(FavoriteFolders.nowLine(beside("精修"), current: card, check: .topLevel(volume: "EOS_DIGITAL"), editingInvalid: false)
                == String(localized: "现在按：不送（“\("EOS_DIGITAL")”已经是盘的最上层）"))
        #expect(FavoriteFolders.nowLine(inside("精修"), current: card, check: .readOnlyVolume(volume: "EOS_DIGITAL"), editingInvalid: false)
                == String(localized: "现在按：不送（“\("EOS_DIGITAL")”是只读的）"))
        #expect(FavoriteFolders.nowLine(beside("精修"), current: film, check: .noPermission(parent: "客户"), editingInvalid: false)
                == String(localized: "现在按：不送（没有权限写入“\("客户")”）"))
        #expect(FavoriteFolders.nowLine(inside("精修"), current: trip, check: .notWritable, editingInvalid: false)
                == String(localized: "现在按：不送（没有权限写入“\("精修")”）"))
    }

    @Test("固定的路径：用“ › ”连；个人文件夹里从“~”开始，别的盘从盘名开始，启动盘别处从启动盘名开始（FV-18）")
    func breadcrumb() {
        func crumb(_ path: String, mount: String?, name: String? = nil) -> String {
            FavoriteFolders.breadcrumb(path: path, home: "/Users/x", mount: mount, volumeName: name, startupName: "Macintosh HD")
        }
        #expect(crumb("/Users/x/Pictures/精选", mount: "/") == "~ › Pictures › 精选")
        #expect(crumb("/Users/x", mount: "/") == "~")
        #expect(crumb("/Users/xy/a", mount: "/") == "Macintosh HD › Users › xy › a")
        #expect(crumb("/Volumes/studio-nas/交付/修图师收件箱", mount: "/Volumes/studio-nas", name: "studio-nas")
                == "studio-nas › 交付 › 修图师收件箱")
        #expect(crumb("/Volumes/Untitled 1/a", mount: "/Volumes/Untitled 1", name: nil) == "Untitled 1 › a")
        #expect(crumb("/Library/Photos", mount: "/") == "Macintosh HD › Library › Photos")
    }

    @Test("键帽：第 N 块是“送到第 N 个常用文件夹”的键，读按键数据；删光了是“未设置”（FV-06）")
    @MainActor
    func keyCap() throws {
        let store = KeymapStore(keymap: .standard, layout: KeyLayout.load(id: "com.apple.keylayout.ABC"))
        let first = try #require(store.keymap.primaryKey(for: .favorite(0)))
        #expect(first.label(in: store.layout) == "⌥1")
        #expect(store.keymap.primaryKey(for: .favorite(2))?.label(in: store.layout) == "⌥3")
        var changed = Keymap.standard
        changed.overrides[.favorite1] = []
        #expect(changed.primaryKey(for: .favorite(0)) == nil)
    }
}
