import AppKit
import CoreServices
import Foundation
import Testing
@testable import Yilan

// 访达标签：只读的部分（v0.6 spec TG1、TG4、TG11；技术方案 3.2.1、3.2.5、3.2.6、3.2.9）。
// 带标签的素材：在测试里给临时目录里的公开素材副本现场写入构造好的扩展属性（测试夹具，不是一览的写入代码）

/// 测试夹具：把标签属性原样写到临时文件上（entries 例如 ["红色\n6", "代码"]）
func writeTagAttribute(_ url: URL, entries: [Any]) throws {
    let data = try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
    try writeRawTagAttribute(url, data)
}

func writeRawTagAttribute(_ url: URL, _ data: Data) throws {
    let result = data.withUnsafeBytes { buffer in
        setxattr(url.path, FinderTags.attributeName, buffer.baseAddress, buffer.count, 0, 0)
    }
    #expect(result == 0, "写测试夹具的扩展属性失败：\(String(cString: strerror(errno)))")
}

private func plist(_ value: Any) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
}

@Suite("访达标签：解析")
struct FinderTagParseTests {
    @Test("名字 + 颜色号：1 灰 2 绿 3 紫 4 蓝 5 黄 6 红 7 橙；0 和没写是无色（实验 T1）")
    func colors() throws {
        let tags = try #require(FinderTags.parse(try plist(["灰色\n1", "绿色\n2", "紫色\n3", "蓝色\n4", "黄色\n5", "红色\n6", "橙色\n7",
                                                          "无色\n0", "代码"])))
        #expect(tags.map(\.color) == [.gray, .green, .purple, .blue, .yellow, .red, .orange, nil, nil])
        #expect(tags.map(\.name) == ["灰色", "绿色", "紫色", "蓝色", "黄色", "红色", "橙色", "无色", "代码"])
    }

    @Test("畸形数据：不是属性列表、不是数组 → 读不出；不是字符串的项、空名字跳过；颜色号越界按无色；换行后不是数字时整串当名字")
    func malformed() throws {
        #expect(FinderTags.parse(Data("not a plist".utf8)) == nil)
        #expect(FinderTags.parse(Data()) == nil)
        #expect(FinderTags.parse(try plist(["a": "b"])) == nil)
        #expect(FinderTags.parse(try plist("红色\n6")) == nil)
        #expect(FinderTags.parse(try plist([String]())) == [])
        let tags = try #require(FinderTags.parse(try plist([5, "", "\n6", "越界\n9", "负数\n-1", "多行\n名字", "Red\n6", ["x"]] as [Any])))
        #expect(tags == [FinderTag(name: "越界"), FinderTag(name: "负数"), FinderTag(name: "多行\n名字"), FinderTag(name: "Red", color: .red)])
        // XML 格式的属性列表同样认
        let xml = try PropertyListSerialization.data(fromPropertyList: ["蓝色\n4"], format: .xml, options: 0)
        #expect(FinderTags.parse(xml) == [FinderTag(name: "蓝色", color: .blue)])
    }

    @Test("读文件：没有这一项 = 没有标签；有 = 解析；看不懂 = nil。只读，文件内容和修改时间不变（TG1-02）")
    func readFile() throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "harbor_night.png"])
        let a = dir.appendingPathComponent("aurora.jpg"), b = dir.appendingPathComponent("IMG_2034.jpg"), c = dir.appendingPathComponent("harbor_night.png")
        try writeTagAttribute(b, entries: ["红色\n6", "代码"])
        try writeRawTagAttribute(c, Data([0, 1, 2, 3]))
        let before = try T5.snapshot(dir)
        #expect(FinderTags.read(a) == [])
        #expect(FinderTags.read(b) == [FinderTag(name: "红色", color: .red), FinderTag(name: "代码")])
        #expect(FinderTags.read(c) == nil)
        #expect(FinderTags.read(dir.appendingPathComponent("missing.jpg")) == [])
        #expect(try T5.snapshot(dir) == before)
        #expect(FinderTags.readChunk([a, b, c]).count == 3)
    }

    @Test("缩略图上的色点：取最后 3 个有颜色的，最后一个在最左（实验 T1）；无色的不画")
    func dots() {
        let five = [TagColor.red, .orange, .yellow, .green, .blue].map { FinderTag(name: "\($0)", color: $0) }
        #expect(FinderTags.dotColors(five) == [.blue, .green, .yellow])
        #expect(FinderTags.dotColors(Array(five.reversed())) == [.red, .orange, .yellow])
        #expect(FinderTags.dotColors([FinderTag(name: "代码"), FinderTag(name: "红", color: .red), FinderTag(name: "书")]) == [.red])
        #expect(FinderTags.dotColors([]) == [])
    }

    @Test("色点让位（TG1-04、设计稿 314）：缩略图栏 76 宽带星标放得下 3 个；图标视图最小档 52 宽带星标只放得下 1 个")
    func fitting() {
        let style = TagDotStyle.thumbnail
        #expect(style.width(1) == 11 && style.width(2) == 16 && style.width(3) == 21)
        #expect(style.fitting(3, in: 76 - 4 - (4 + ThumbnailCell.ratingBadgeWidth + 3)) == 3)
        #expect(style.fitting(3, in: 52 - 4 - (4 + ThumbnailCell.ratingBadgeWidth + 3)) == 1)
        #expect(style.fitting(3, in: 10) == 0)
        #expect(style.fitting(5, in: 100) == 3)
    }
}

@Suite("访达标签：文件夹事件分类（实验 T3）")
struct FolderEventClassifyTests {
    private let folder = "/private/var/x/Photos"
    private func f(_ flags: Int) -> FSEventStreamEventFlags { FSEventStreamEventFlags(flags) }

    @Test("标签（XattrMod + FinderInfoMod）、锁定（InodeMetaMod）：只重读属性；内容变化、新建（累积标志）：重扫")
    func classify() {
        let file = folder + "/a.jpg"
        let tag = f(kFSEventStreamEventFlagItemFinderInfoMod | kFSEventStreamEventFlagItemXattrMod | kFSEventStreamEventFlagItemIsFile)
        #expect(FolderEvents.classify([(file, tag)], folderPath: folder) == FolderEvents(contentChanged: false, attributePaths: [file]))
        let lock = f(kFSEventStreamEventFlagItemInodeMetaMod | kFSEventStreamEventFlagItemIsFile)
        #expect(FolderEvents.classify([(file, lock)], folderPath: folder).attributePaths == [file])
        let modified = f(kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemIsFile)
        #expect(FolderEvents.classify([(file, modified)], folderPath: folder) == FolderEvents(contentChanged: true))
        // 刚创建或改名的文件：累积标志同时触发重扫和属性刷新
        let fresh = f(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemInodeMetaMod | kFSEventStreamEventFlagItemModified
                      | kFSEventStreamEventFlagItemChangeOwner | kFSEventStreamEventFlagItemXattrMod | kFSEventStreamEventFlagItemIsFile)
        let both = FolderEvents(contentChanged: true, attributePaths: [file])
        #expect(FolderEvents.classify([(file, fresh)], folderPath: folder) == both)
        #expect(FolderEvents.classify([(file, tag | f(kFSEventStreamEventFlagItemRenamed))], folderPath: folder) == both)
        #expect(FolderEvents.classify([(file, lock | modified)], folderPath: folder) == both)
        // 子文件夹里的、别的文件夹的：不管
        #expect(FolderEvents.classify([(folder + "/sub/b.jpg", tag), ("/other/c.jpg", modified)], folderPath: folder).isEmpty)
        // 文件夹本身、要求整个重扫：重扫
        #expect(FolderEvents.classify([(folder, f(kFSEventStreamEventFlagItemIsDir))], folderPath: folder).contentChanged)
        #expect(FolderEvents.classify([(folder + "/x", f(kFSEventStreamEventFlagMustScanSubDirs))], folderPath: folder).contentChanged)
        // 路径大小写不同也认
        #expect(FolderEvents.classify([(file.uppercased(), tag)], folderPath: folder).attributePaths.count == 1)
    }
}

@MainActor
private func taggedFolder() throws -> URL {
    let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "harbor_night.png", "river.mp4", "gears.gif"])
    try writeTagAttribute(dir.appendingPathComponent("aurora.jpg"), entries: ["红色\n6", "代码"])
    try writeTagAttribute(dir.appendingPathComponent("IMG_2034.jpg"), entries: ["Red\n6", "绿色\n2"])
    try writeTagAttribute(dir.appendingPathComponent("river.mp4"), entries: ["橙色\n7"])
    try writeTagAttribute(dir.appendingPathComponent("gears.gif"), entries: ["书籍"])
    return dir
}

@MainActor
private func loaded(_ dir: URL, settings: AppSettings? = nil) async throws -> BrowserModel {
    let m = try T5.model(dir, settings: settings)
    _ = await T5.waitFor { m.tagsLoaded }
    return m
}

@MainActor
private func item(_ m: BrowserModel, _ name: String) throws -> MediaItem {
    try #require(m.allItems.first { $0.name == name })
}

@Suite("访达标签：读进模型、显示", .serialized)
struct TagModelTests {
    @Test("TG1-13、LK1-06 真实路径和浏览路径不同，改名后标签和锁定仍同步")
    @MainActor
    func watchedRealPath() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { unlockAll(dir) }
        let m = try await loaded(dir)
        let renamed = dir.appendingPathComponent("外部改名 后.jpg")
        try FileManager.default.moveItem(at: dir.appendingPathComponent("aurora.jpg"), to: renamed)
        m.applySync(try FolderScanner.scan(folder: dir))
        let photo = try item(m, renamed.lastPathComponent)
        try #require(await T5.waitFor { m.tags[photo.url] != nil })
        let real = try #require(FolderWatcher.realPath(of: renamed))
        let parent = try #require(FolderWatcher.realPath(of: dir))
        try writeTagAttribute(renamed, entries: ["绿色\n2"])
        try lockFile(renamed)
        let flags = FSEventStreamEventFlags(kFSEventStreamEventFlagItemXattrMod | kFSEventStreamEventFlagItemRenamed)
        let events = FolderEvents.classify([(real, flags)], folderPath: parent)
        #expect(events.contentChanged)
        m.folderAttributesDidChange(realPaths: events.attributePaths)
        #expect(await T5.waitFor {
            m.tags[photo.url] == [FinderTag(name: "绿色", color: .green)] && m.protectedURLs.contains(photo.url)
        })
        unlockAll(dir)
        m.folderAttributesDidChange(realPaths: [real])
        #expect(await T5.waitFor { !m.protectedURLs.contains(photo.url) })
    }

    @Test("打开文件夹后在后台读完；视频、动图一样读（TG1-01、TG1-14）")
    @MainActor
    func loads() async throws {
        let m = try await loaded(try taggedFolder())
        #expect(m.tagsLoaded)
        #expect(m.tags.count == 5)
        #expect(m.displayedTags(for: try item(m, "river.mp4")) == [FinderTag(name: "橙色", color: .orange)])
        #expect(m.displayedTags(for: try item(m, "gears.gif")) == [FinderTag(name: "书籍")])
        #expect(m.displayedTags(for: try item(m, "harbor_night.png")) == [])
    }

    @Test("「拷贝信息」：评星那一行后面一行「标签：…」，用「、」隔开；没有标签不写（TG1-11）")
    @MainActor
    func copyInfo() async throws {
        let m = try await loaded(try taggedFolder())
        m.setInfoVisible(true)
        m.select(m.items.firstIndex { $0.name == "aurora.jpg" })
        _ = await T5.waitFor { m.info != nil && m.ratingsLoaded }
        let lines = try #require(m.copyInfoText()).components(separatedBy: "\n")
        let tagLine = String(localized: "标签：\(T5.ui("红色、代码", "红色, 代码"))", comment: "拷贝信息里的标签行（TX-G30）；%@ 是标签名")
        let ratingLine = String(localized: "评星：\(String(localized: "未评星"))", comment: "拷贝信息里的星级行；%@ 是“4 星”或“未评星”")
        let r = try #require(lines.firstIndex(of: ratingLine))
        #expect(lines.firstIndex(of: tagLine) == r + 1)
        let tagPrefix = String(localized: "标签：\("")", comment: "拷贝信息里的标签行（TX-G30）；%@ 是标签名")
        m.select(m.items.firstIndex { $0.name == "harbor_night.png" })
        _ = await T5.waitFor { m.info != nil && m.current?.name == "harbor_night.png" }
        #expect(m.copyInfoText()?.components(separatedBy: "\n").contains { $0.hasPrefix(tagPrefix) } == false)
    }

    @Test("在模型外改了标签：属性变化事件只重读这些文件；新出现的文件也读（TG1-13）")
    @MainActor
    func externalChange() async throws {
        let dir = try taggedFolder()
        let m = try await loaded(dir)
        let png = dir.appendingPathComponent("harbor_night.png")
        try writeTagAttribute(png, entries: ["紫色\n3"])
        m.folderAttributesDidChange(realPaths: [png.resolvingSymlinksInPath().path])
        #expect(await T5.waitFor { m.displayedTags(for: (try? item(m, "harbor_night.png"))!) == [FinderTag(name: "紫色", color: .purple)] })
        // 新文件
        let new = dir.appendingPathComponent("IMG_2052.jpg")
        try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent("IMG_2052.jpg"), to: new)
        try writeTagAttribute(new, entries: ["蓝色\n4"])
        m.applySync(try FolderScanner.scan(folder: dir))
        let added = try item(m, "IMG_2052.jpg")
        #expect(await T5.waitFor { m.tags[added.url] == [FinderTag(name: "蓝色", color: .blue)] })
    }
}

@Suite("访达标签：筛选（TG4）", .serialized)
struct TagFilterTests {
    @Test("分区的胶囊：颜色标签按红橙黄绿蓝紫灰在前（「红色」和「Red」归并成一个），其余按名字；数量 = 带它且满足其他条件的文件数（TG4-02 至 TG4-05、TG4-10）")
    @MainActor
    func facets() async throws {
        let m = try await loaded(try taggedFolder())
        let facets = m.filterFacets
        // 其余标签按系统语言的顺序排，中文名在英文界面下先后不同
        let named = ["代码", "书籍"].sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map(TagKey.name)
        #expect(facets.presentTags.map(\.key) == [.color(.red), .color(.orange), .color(.green)] + named)
        #expect(facets.presentTags.first?.name == "红色")
        #expect(facets.tagCounts[.color(.red)] == 2)
        #expect(facets.tagCounts[.color(.orange)] == 1)   // 视频也算
        // 其他条件：只看图片时视频不算；格式条件 JPEG 时 GIF 的「书籍」是 0
        m.setFilter(.images)
        #expect(m.filterFacets.tagCounts[.color(.orange)] == nil)
        m.setFilter(.all)
        m.toggleFormat(.jpeg)
        #expect(m.filterFacets.tagCounts[.name("书籍")] == nil && m.filterFacets.tagCounts[.color(.red)] == 2)
    }

    @Test("多选是「带其中任何一个」，和格式之间是「且」；摘要写名字或「N 个标签」；清除筛选一并清掉；换文件夹清空（TG4-07、TG4-08、TG4-11、TG4-13、TG4-15）")
    @MainActor
    func criterion() async throws {
        let m = try await loaded(try taggedFolder())
        func facet(_ key: TagKey) throws -> TagFacet { try #require(m.filterFacets.presentTags.first { $0.key == key }) }
        m.toggleTagFilter(try facet(.color(.green)))
        #expect(Set(m.items.map(\.name)) == ["IMG_2034.jpg"])
        #expect(m.browseFilter.summaryParts == ["绿色"])
        m.toggleTagFilter(try facet(.color(.orange)))
        #expect(Set(m.items.map(\.name)) == ["IMG_2034.jpg", "river.mp4"])
        #expect(m.browseFilter.summaryParts == [String(localized: "\(2) 个标签", comment: "筛选按钮摘要：选了几个标签（TX-F02）")])
        #expect(m.browseFilter.activeKinds == 1)
        m.toggleFormat(.jpeg)
        #expect(m.items.map(\.name) == ["IMG_2034.jpg"])
        #expect(m.browseFilter.activeKinds == 2)
        // 类型切换上的数字也算标签条件（TG4-09）。v0.7 改变了 0.6 的表现（FL-121 / FL-129）：
        // 「视频」按视频自己的生效条件计数，「JPEG」在视频下暂时不起作用，只剩标签条件 → river.mp4
        #expect(m.filteredCounts[.videos] == 1)
        m.clearBrowseFilter()
        #expect(!m.browseFilter.tags.isActive && m.items.count == 5)
        // 再点同一个取消
        m.toggleTagFilter(try facet(.name("代码")))
        m.toggleTagFilter(try facet(.name("代码")))
        #expect(!m.browseFilter.isActive)
        // 换文件夹
        m.toggleTagFilter(try facet(.name("代码")))
        let other = try MetaFixtures.copy(["aurora.jpg"])
        m.apply(FolderScanner.Result(folder: other, items: try FolderScanner.scan(folder: other), initialIndex: 0,
                                     sidecars: SidecarIndex.scan(folder: other, media: [])))
        #expect(!m.browseFilter.isActive)
    }

    @Test("ItemFacts：还没读到标签按没有标签算；选中项里任何一个在文件上就算")
    func matches() throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        let it = try MetaFixtures.item(dir.appendingPathComponent("aurora.jpg"))
        var c = TagCriterion()
        #expect(c.matches(ItemFacts(item: it, rating: nil)))
        c.selected = [.color(.red), .name("代码")]
        #expect(!c.matches(ItemFacts(item: it, rating: nil)))
        #expect(c.matches(ItemFacts(item: it, rating: nil, tags: [FinderTag(name: "Red", color: .red)])))
        // 名字不是颜色默认名的红色标签是自定义标签，不算红色
        #expect(!c.matches(ItemFacts(item: it, rating: nil, tags: [FinderTag(name: "Rouge", color: .red)])))
        #expect(c.matches(ItemFacts(item: it, rating: nil, tags: [FinderTag(name: "代码")])))
        // 带色的自定义标签「代码」和无色的是同一个标签（按名字）
        #expect(c.matches(ItemFacts(item: it, rating: nil, tags: [FinderTag(name: "代码", color: .blue)])))
    }
}
