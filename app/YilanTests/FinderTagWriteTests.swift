import AppKit
import Foundation
import Testing
@testable import Yilan

// 写访达标签（v0.6 PRD 第 6 节「标签怎么写进文件」：直接写标签属性）。
// 全部在临时目录里的公开素材副本上做；写属性的测试夹具见 FinderTagsTests.swift

/// 一个文件的「指纹」：内容摘要、修改时间（纳秒）、除标签外的全部扩展属性
private struct Fingerprint: Equatable {
    let sha: String
    let mtime: timespec
    let otherXattrs: [String: Data]

    static func == (a: Fingerprint, b: Fingerprint) -> Bool {
        a.sha == b.sha && a.mtime.tv_sec == b.mtime.tv_sec && a.mtime.tv_nsec == b.mtime.tv_nsec && a.otherXattrs == b.otherXattrs
    }
}

private func fingerprint(_ url: URL) throws -> Fingerprint {
    var all: [String: Data] = [:]
    for name in xattrNames(url) where name != FinderTags.attributeName {
        all[name] = xattr(url, name)
    }
    return Fingerprint(sha: try MetaFixtures.sha(url), mtime: MetaFixtures.mtime(url), otherXattrs: all)
}

private func xattrNames(_ url: URL) -> [String] {
    let size = listxattr(url.path, nil, 0, XATTR_NOFOLLOW)
    guard size > 0 else { return [] }
    var buffer = [CChar](repeating: 0, count: size)
    listxattr(url.path, &buffer, size, XATTR_NOFOLLOW)
    return buffer.split(separator: 0).map { String(cString: Array($0) + [0]) }
}

private func xattr(_ url: URL, _ name: String) -> Data? {
    let size = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
    guard size >= 0 else { return nil }
    var data = Data(count: size)
    _ = data.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, size, 0, XATTR_NOFOLLOW) }
    return data
}

private func setOther(_ url: URL) {
    let bytes = Array("keep me".utf8)
    _ = setxattr(url.path, "com.example.unrelated", bytes, bytes.count, 0, 0)
}

private func entries(_ url: URL) -> [String]? {
    FinderTags.attribute(url).flatMap { try? PropertyListSerialization.propertyList(from: $0, options: [], format: nil) as? [String] }
}

@Suite("写标签：只增删这一个，其余原样", .serialized)
struct FinderTagWriterTests {
    private func file(_ existing: [Any]? = nil) throws -> URL {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        let url = dir.appendingPathComponent("aurora.jpg")
        setOther(url)
        if let existing { try writeTagAttribute(url, entries: existing) }
        return url
    }

    @Test("打上：加在最后，原有的外来标签（本机标签库里没有的、颜色号对不上名字的）名字和颜色号原样；内容、修改时间、其他属性不变（TG2-07、TG2-08）")
    func add() throws {
        let url = try file(["代码\n4", "Red\n6", "书籍", "红色\n4"])
        let before = try fingerprint(url)
        let r = try FinderTagWriter.apply(.add(raw: "绿色\n2", key: .color(.green)), to: url)
        #expect(entries(url) == ["代码\n4", "Red\n6", "书籍", "红色\n4", "绿色\n2"])
        #expect(r.added == "绿色\n2" && r.removed.isEmpty)
        #expect(try fingerprint(url) == before)
    }

    @Test("已有这个颜色标签（英文系统打的「Red」也算红色标签）：什么都不写，字节不变；同色的自定义标签不算")
    func addExisting() throws {
        let custom = try file(["Rouge\n6"])
        _ = try FinderTagWriter.apply(.add(raw: "红色\n6", key: .color(.red)), to: custom)
        #expect(entries(custom) == ["Rouge\n6", "红色\n6"])
        let url = try file(["Red\n6"])
        let bytes = FinderTags.attribute(url)
        let r = try FinderTagWriter.apply(.add(raw: "红色\n6", key: .color(.red)), to: url)
        #expect(!r.changed && FinderTags.attribute(url) == bytes)
    }

    @Test("没有标签的文件打上：写成二进制属性列表；无色标签写成「名字\\n0」")
    func addFirst() throws {
        let url = try file()
        let before = try fingerprint(url)
        _ = try FinderTagWriter.apply(.add(raw: FinderTagWriter.entry(name: "代码", color: nil), key: .name("代码")), to: url)
        #expect(entries(url) == ["代码\n0"])
        #expect(FinderTags.read(url) == [FinderTag(name: "代码")])
        let data = try #require(FinderTags.attribute(url))
        #expect(data.starts(with: Array("bplist00".utf8)))
        #expect(try fingerprint(url) == before)
    }

    @Test("去掉：同一颜色的条目全部去掉，其余顺序不变；去掉最后一个时整项属性移除，不留空数组")
    func remove() throws {
        let url = try file(["代码\n4", "Red\n6", "书籍", "红色\n6"])
        let before = try fingerprint(url)
        let r = try FinderTagWriter.apply(.remove(.color(.red)), to: url)
        #expect(entries(url) == ["代码\n4", "书籍"])
        #expect(r.removed == [RemovedEntry(index: 1, raw: "Red\n6"), RemovedEntry(index: 3, raw: "红色\n6")])
        // 「代码\n4」是带蓝色的自定义标签：去蓝色标签时不动它
        _ = try FinderTagWriter.apply(.remove(.color(.blue)), to: url)
        #expect(entries(url) == ["代码\n4", "书籍"])
        _ = try FinderTagWriter.apply(.remove(.name("代码")), to: url)
        _ = try FinderTagWriter.apply(.remove(.name("书籍")), to: url)
        #expect(FinderTags.attribute(url) == nil)
        #expect(try fingerprint(url) == before)
    }

    @Test("清除全部：只去掉标签条目，数组里看不懂的项原样留着；撤销插回原来的位置，字节和原来相同")
    func clearAndReinsert() throws {
        let url = try file(["代码\n4", "Red\n6", "书籍"])
        let original = FinderTags.attribute(url)
        let r = try FinderTagWriter.apply(.clear, to: url)
        #expect(FinderTags.attribute(url) == nil && r.removed.count == 3)
        _ = try FinderTagWriter.apply(.reinsert(r.removed), to: url)
        #expect(FinderTags.attribute(url) == original)
        // 去掉中间一个再插回：回到原位
        let r2 = try FinderTagWriter.apply(.remove(.color(.red)), to: url)
        _ = try FinderTagWriter.apply(.add(raw: "绿色\n2", key: .color(.green)), to: url)
        _ = try FinderTagWriter.apply(.reinsert(r2.removed), to: url)
        #expect(entries(url) == ["代码\n4", "Red\n6", "书籍", "绿色\n2"])
        // 看不懂的项
        let mixed = try file([5, "红色\n6"] as [Any])
        _ = try FinderTagWriter.apply(.clear, to: mixed)
        let left = FinderTags.attribute(mixed).flatMap { try? PropertyListSerialization.propertyList(from: $0, options: [], format: nil) as? [Any] }
        #expect(left?.count == 1 && left?.first as? Int == 5)
    }

    @Test("属性看不懂：不改、不覆盖")
    func unreadable() throws {
        let url = try file()
        try writeRawTagAttribute(url, Data([1, 2, 3]))
        #expect(throws: TagWriteError.unreadable) { try FinderTagWriter.apply(.add(raw: "红色\n6", key: .color(.red)), to: url) }
        #expect(FinderTags.attribute(url) == Data([1, 2, 3]))
        let dict = try file()
        try writeRawTagAttribute(dict, try PropertyListSerialization.data(fromPropertyList: ["a": "b"], format: .binary, options: 0))
        #expect(throws: TagWriteError.unreadable) { try FinderTagWriter.apply(.clear, to: dict) }
    }

    @Test("锁定的文件、没有写权限的文件：系统拒绝，按失败处理，原样保留，不解锁（TG7-01）")
    func refused() throws {
        let url = try file(["红色\n6"])
        let bytes = FinderTags.attribute(url)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path) }
        #expect {
            try FinderTagWriter.apply(.add(raw: "绿色\n2", key: .color(.green)), to: url)
        } throws: { if case TagWriteError.refused = $0 { true } else { false } }
        #expect(FinderTags.attribute(url) == bytes)
        #expect((try FileManager.default.attributesOfItem(atPath: url.path)[.immutable] as? Bool) == true)

        let readOnly = try file(["红色\n6"])
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: readOnly.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: readOnly.path) }
        #expect {
            try FinderTagWriter.apply(.remove(.color(.red)), to: readOnly)
        } throws: { if case TagWriteError.refused = $0 { true } else { false } }
        #expect(entries(readOnly) == ["红色\n6"])
    }

    @Test("文件不在了；临时目录（APFS）可以写")
    func vanishedAndVolume() throws {
        let url = try file()
        #expect(FinderTagWriter.volumeAllowsTags(url))
        try FileManager.default.removeItem(at: url)
        #expect(throws: TagWriteError.vanished) { try FinderTagWriter.apply(.clear, to: url) }
    }

    @Test("「替换原图」：新文件带着原图的标签属性（字节相同，TG10-05、实验 T4）")
    func replaceOriginalKeepsTags() throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg"])
        let url = dir.appendingPathComponent("IMG_2034.jpg")
        try writeTagAttribute(url, entries: ["外来Q9\n4", "红色\n6", "代码"])
        let bytes = FinderTags.attribute(url)
        let item = try MetaFixtures.item(url)
        let size = try #require(EditWriter.orientedSize(url))
        let crop = PixelRect(x: 0, y: 0, width: 1200, height: 900)
        let plan = EditPlan(source: url, imageSize: size, quarterTurns: 0, crop: crop, output: crop.size)
        let info = EditWriter.sourceInfo(url)
        let target = EditTarget.decide(for: item, sourceType: info.typeIdentifier, hasAlpha: info.hasAlpha)
        let (entry, kept) = try EditWriter.replaceOriginal(plan, target: target, item: item)
        #expect(kept)
        #expect(FinderTags.attribute(url) == bytes)
        #expect(EditWriter.orientedSize(url) == PixelSize(width: 1200, height: 900))
        try? FileManager.default.removeItem(at: entry.trashedURL)
    }

    @Test("保存旋转（改方向标记）、写进文件内部的评星：换文件后标签不变（TG10-06、实验 T4 的回归）")
    func inPlaceRewritesKeepTags() throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg", "aurora.jpg"])
        let a = dir.appendingPathComponent("IMG_2034.jpg")
        try writeTagAttribute(a, entries: ["外来Q9\n4", "红色\n6"])
        let bytes = FinderTags.attribute(a)
        try EditWriter.setOrientation(a, to: 6)
        #expect(FinderTags.attribute(a) == bytes)
        let b = dir.appendingPathComponent("aurora.jpg")
        try writeTagAttribute(b, entries: ["代码", "蓝色\n4"])
        let bBytes = FinderTags.attribute(b)
        let index = try MetaFixtures.index(dir)
        _ = try RatingFileIO.write(4, for: try MetaFixtures.item(b), mode: .embedded, sidecars: index)
        #expect(FinderTags.attribute(b) == bBytes)
    }

    @Test("复制、移动到文件夹：标签跟着走；另存副本、导出为 JPEG 不带标签（TG10-01、TG10-02、TG10-04）")
    func transferAndCopies() throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg", "aurora.jpg"])
        let dest = try MetaFixtures.copy([])
        let a = dir.appendingPathComponent("IMG_2034.jpg")
        try writeTagAttribute(a, entries: ["红色\n6", "代码"])
        let bytes = FinderTags.attribute(a)
        try BatchTransfer.place(a, at: dest.appendingPathComponent("copy.jpg"), mode: .copy)
        #expect(FinderTags.attribute(dest.appendingPathComponent("copy.jpg")) == bytes)
        // 跨盘移动走「复制 + 删原件」：用假的「不同磁盘」
        let crossDisk = BatchTransfer.Disk(sameVolume: { _, _ in false })
        try BatchTransfer.place(a, at: dest.appendingPathComponent("moved.jpg"), mode: .move, disk: crossDisk)
        #expect(FinderTags.attribute(dest.appendingPathComponent("moved.jpg")) == bytes)
        let b = dir.appendingPathComponent("aurora.jpg")
        try writeTagAttribute(b, entries: ["红色\n6"])
        try BatchTransfer.place(b, at: dest.appendingPathComponent("same.jpg"), mode: .move)
        #expect(entries(dest.appendingPathComponent("same.jpg")) == ["红色\n6"])
        // 另存副本
        let c = dest.appendingPathComponent("copy.jpg")
        let size = try #require(EditWriter.orientedSize(c))
        let plan = EditPlan(source: c, imageSize: size, quarterTurns: 1, crop: PixelRect(size: size.swapped), output: size.swapped)
        let item = try MetaFixtures.item(c)
        let info = EditWriter.sourceInfo(c)
        let saved = try EditWriter.saveCopy(plan, target: EditTarget.decide(for: item, sourceType: info.typeIdentifier, hasAlpha: info.hasAlpha))
        #expect(FinderTags.attribute(saved) == nil)
    }
}

// MARK: - 模型

@MainActor
private func model(_ setup: (URL) throws -> Void, names: [String] = ["aurora.jpg", "IMG_2034.jpg", "harbor_night.png"],
                   settings: AppSettings? = nil) async throws -> (BrowserModel, URL) {
    let dir = try MetaFixtures.copy(names)
    try setup(dir)
    let m = try T5.model(dir, settings: settings)
    _ = await T5.waitFor { m.tagsLoaded }
    return (m, dir)
}

@MainActor
private func settle(_ m: BrowserModel) async { _ = await T5.waitFor { !m.tagWriteBusy } }

@Suite("写标签：模型（打、去、清除、撤销、多选、名字）", .serialized)
struct TagEditingModelTests {
    @Test("单张打上、再点去掉；色点状态、撤销记录、文件内容和修改时间不变（TG2-04、TG2-08、TG5-01）")
    @MainActor
    func single() async throws {
        let (m, dir) = try await model { _ in }
        let url = dir.appendingPathComponent("aurora.jpg")
        let before = try MetaFixtures.sha(url)
        #expect(m.canEditTags)
        m.toggleTag(.color(.red), source: .menu)
        await settle(m)
        #expect(m.tagMark(.color(.red)) == .all)
        #expect(FinderTags.read(url)?.map(\.color) == [.red])
        #expect(m.undoMenuTitle == String(localized: "撤销“添加标签”", comment: "编辑菜单（TX-U01）"))
        #expect(m.toast == nil)   // 单张不出提示条
        m.toggleTag(.color(.red), source: .menu)
        await settle(m)
        #expect(FinderTags.attribute(url) == nil && m.tagMark(.color(.red)) == .none)
        #expect(m.undoMenuTitle == String(localized: "撤销“移除标签”", comment: "编辑菜单（TX-U02）"))
        await m.undoLast()
        #expect(FinderTags.read(url)?.map(\.color) == [.red])
        #expect(try MetaFixtures.sha(url) == before)
    }

    @Test("颜色标签和自定义标签分开：文件夹里有带蓝色的自定义标签「代码」时，打蓝色写的是系统默认名，「代码」不算蓝色标签、去蓝色时不动它（虚拟机回归问题 1）")
    @MainActor
    func colorVersusCustom() async throws {
        let (m, dir) = try await model { dir in
            try writeTagAttribute(dir.appendingPathComponent("aurora.jpg"), entries: ["代码\n4"])
            try writeTagAttribute(dir.appendingPathComponent("harbor_night.png"), entries: ["要修\n6", "Red\n6"])
        }
        let url = dir.appendingPathComponent("aurora.jpg")
        let blue = TagNaming.current.name(.blue)
        #expect(m.colorTagName(.blue) == blue)
        #expect(m.tagMark(.color(.blue)) == .none)   // 「代码」是自定义标签
        m.toggleTag(.color(.blue), source: .menu)
        await settle(m)
        #expect(entries(url) == ["代码\n4", "\(blue)\n4"])
        m.toggleTag(.color(.blue), source: .menu)
        await settle(m)
        #expect(entries(url) == ["代码\n4"])
        // 面板：上面七行是颜色标签（系统语言默认名），下面是自定义标签「代码」（带蓝点）和「要修」（带红点）
        let rows = m.tagsPanelRows
        #expect(rows.prefix(7).map(\.name) == TagColor.displayOrder.map { TagNaming.current.name($0) })
        #expect(rows.dropFirst(7).map(\.name) == ["代码", "要修"])
        #expect(rows.dropFirst(7).map(\.color) == [.blue, .red])
        // 筛选：「Red」算红色标签；「代码」「要修」各自一个胶囊、带色点
        let facets = m.filterFacets.presentTags
        #expect(facets.map(\.key) == [.color(.red), .name("代码"), .name("要修")])
        #expect(facets[0].name == TagNaming.current.name(.red) && facets[1].color == .blue)
        // 自定义带色标签打到别的文件上：带它自己的颜色
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        m.toggleTag(.name("代码"), source: .menu)
        await settle(m)
        #expect(entries(dir.appendingPathComponent("IMG_2034.jpg")) == ["代码\n4"])
    }

    @Test("多选：有的有、有的没有时点一下给还没有的全部打上；全都有时全部去掉；提示条带撤销；撤销只撤回这次的（TG3-02、TG3-03、TG5-01）")
    @MainActor
    func multi() async throws {
        let (m, dir) = try await model { dir in
            try writeTagAttribute(dir.appendingPathComponent("aurora.jpg"), entries: ["Red\n6", "代码"])
        }
        m.setViewMode(.grid)
        m.selectAllInGrid()
        #expect(m.tagMark(.color(.red)) == .some)
        m.toggleTag(.color(.red), source: .menu)
        await settle(m)
        #expect(m.tagMark(.color(.red)) == .all)
        #expect(m.toast?.text == String(localized: "已给 \(3) 项添加标签“\(TagNaming.current.name(.red))”", comment: "多选打标签（TX-G10）；%1$lld 是数量，%2$@ 是标签名"))
        #expect(m.toast?.action == .undo)
        // aurora 原样（没再写一遍）
        #expect(FinderTags.read(dir.appendingPathComponent("aurora.jpg")) == [FinderTag(name: "Red", color: .red), FinderTag(name: "代码")])
        // 别人后来给其中一张加了蓝色：撤销不碰它
        let png = dir.appendingPathComponent("harbor_night.png")
        _ = try FinderTagWriter.apply(.add(raw: "蓝色\n4", key: .color(.blue)), to: png)
        await m.undoLast()
        _ = await T5.waitFor { !m.tagWriteBusy }
        #expect(FinderTags.read(png) == [FinderTag(name: "蓝色", color: .blue)])
        #expect(FinderTags.attribute(dir.appendingPathComponent("IMG_2034.jpg")) == nil)
        #expect(FinderTags.read(dir.appendingPathComponent("aurora.jpg"))?.count == 2)
        // 撤销后图标视图只选中被撤销的那些文件（UD-05）；重新全选
        m.selectAllInGrid()
        // 全都有 → 全部去掉
        m.toggleTag(.name("代码"), source: .menu)   // 给另外两张打上「代码」
        await settle(m)
        m.toggleTag(.name("代码"), source: .menu)
        await settle(m)
        #expect(m.tagMark(.name("代码")) == .none)
        #expect(m.toast?.text == String(localized: "已移除 \(3) 项的标签“\("代码")”", comment: "多选去标签（TX-G11）；%1$lld 是数量，%2$@ 是标签名"))
    }

    @Test("⌃0 清除：去掉全部（含自定义标签）；撤销恢复名字和顺序；没有标签时没有任何反应（TG8-02、UD-04）")
    @MainActor
    func clear() async throws {
        let (m, dir) = try await model { dir in
            try writeTagAttribute(dir.appendingPathComponent("aurora.jpg"), entries: ["代码\n4", "Red\n6", "书籍"])
        }
        let url = dir.appendingPathComponent("aurora.jpg")
        let original = FinderTags.attribute(url)
        m.clearTags(source: .keyboard)
        await settle(m)
        #expect(FinderTags.attribute(url) == nil)
        #expect(m.undoMenuTitle == String(localized: "撤销“清除标签”", comment: "编辑菜单（TX-U03）"))
        await m.undoLast()
        _ = await T5.waitFor { !m.tagWriteBusy }
        #expect(FinderTags.attribute(url) == original)
        // 没有标签的文件
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        let entries = m.undoHistory.entries.count
        m.tagFlash = nil
        m.clearTags(source: .keyboard)
        await settle(m)
        #expect(m.undoHistory.entries.count == entries && m.tagFlash == nil)
    }

    @Test("写不进：属性看不懂的文件不改并提示；锁定的文件提示「这个位置不能保存标签」、不进撤销、不闪现；同一原因 10 秒内不重复（TG7-01、TG7-07）")
    @MainActor
    func failures() async throws {
        let (m, dir) = try await model { dir in
            try writeRawTagAttribute(dir.appendingPathComponent("aurora.jpg"), Data([9, 9]))
        }
        let a = dir.appendingPathComponent("aurora.jpg")
        m.toggleTag(.color(.red), source: .keyboard)
        await settle(m)
        #expect(FinderTags.attribute(a) == Data([9, 9]))
        #expect(m.toast?.tone == .warning && m.undoHistory.entries.isEmpty && m.tagFlash == nil)
        m.hideToast()
        let b = dir.appendingPathComponent("IMG_2034.jpg")
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: b.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: b.path) }
        m.toggleTag(.color(.red), source: .menu)
        await settle(m)
        #expect(m.toast?.text == String(localized: "这个位置不能保存标签", comment: "TX-G13"))
        #expect(FinderTags.attribute(b) == nil && m.undoHistory.entries.isEmpty)
        m.hideToast()
        m.toggleTag(.color(.green), source: .menu)
        await settle(m)
        #expect(m.toast == nil)   // 10 秒内同一原因不重复
    }

    @Test("多选一部分写不进：其余照常，提示「N 项里有 M 项…」带撤销，只撤销写成功的（TG7-03）")
    @MainActor
    func partial() async throws {
        let (m, dir) = try await model { _ in }
        let locked = dir.appendingPathComponent("harbor_night.png")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked.path) }
        m.setViewMode(.grid)
        m.selectAllInGrid()
        m.toggleTag(.color(.yellow), source: .menu)
        await settle(m)
        #expect(m.toast?.text == String(localized: "\(3) 项里有 \(1) 项所在的位置不能保存标签", comment: "多选打标签有一部分写不进（TX-G19）"))
        #expect(m.toast?.action == .undo)
        if case .tags(let u)? = m.undoHistory.last { #expect(u.results.count == 2) } else { Issue.record("没有撤销记录") }
    }

    @Test("简洁模式：标签的撤销记录作废，不能改标签，菜单里没有标签入口（SM-07、SM-08、SM-18）")
    @MainActor
    func simpleMode() async throws {
        let (m, _) = try await model { _ in }
        m.toggleTag(.color(.red), source: .menu)
        await settle(m)
        #expect(m.undoHistory.canUndo)
        m.setSimpleMode(true)
        #expect(!m.undoHistory.canUndo && !m.canEditTags)
        #expect(!m.fileMenu(.single).contains { if case .tagRow = $0.kind { true } else { false } })
        #expect(!m.fileMenu(.single).contains { $0.action == .tagsPanel })
        #expect(!m.fileMenu(.menuBarFile).contains { $0.title == String(localized: "标签") })
        m.toggleTag(.color(.blue), source: .menu)
        #expect(!m.tagWriteBusy)
    }
}

@Suite("写标签：入口（⌃ 快捷键、右键色点、「标签…」面板、快捷键页、菜单栏）", .serialized)
struct TagEntryPointTests {
    private static let digitCodes: [Int: UInt16] = [0: 29, 1: 18, 2: 19, 3: 20, 4: 21, 5: 23, 6: 22, 7: 26]

    @MainActor
    private func press(_ m: BrowserModel, _ n: Int, keypad: Bool = false) throws -> Bool {
        let code: UInt16 = keypad ? [82, 83, 84, 85, 86, 87, 88, 89][n] : Self.digitCodes[n]!
        return m.handleKey(try T5.key(code, "\(n)", .control))
    }

    @Test("⌃1–⌃7 对应红橙黄绿蓝紫灰，⌃0 清除；主键盘和小键盘都算；成功后闪现；筛选面板开着、简洁模式里吃掉但没有反应（TG8-01 至 TG8-05、KB-03）")
    @MainActor
    func shortcuts() async throws {
        let (m, dir) = try await model { _ in }
        let url = dir.appendingPathComponent("aurora.jpg")
        #expect(try press(m, 2))
        await settle(m)
        #expect(FinderTags.read(url)?.map(\.color) == [.orange])
        #expect(m.tagFlash?.pressed == .orange && m.tagFlash?.present == [.orange])
        #expect(try press(m, 7, keypad: true))
        await settle(m)
        #expect(FinderTags.read(url)?.map(\.color) == [.orange, .gray])
        #expect(try press(m, 0))
        await settle(m)
        #expect(FinderTags.attribute(url) == nil)
        #expect(m.tagFlash?.text == String(localized: "已清除标签", comment: "标签闪现：⌃0（TX-G24）"))
        // 筛选面板开着：吃掉，没有反应
        m.toggleFilterPanel()
        #expect(try press(m, 1))
        await settle(m)
        #expect(FinderTags.attribute(url) == nil)
        m.closeFilterPanel()
        // 「评星时在画面上闪现星级」关掉时不闪现（TG8-06）
        m.settings.flashRatingOnStage = false
        m.tagFlash = nil
        #expect(try press(m, 1))
        await settle(m)
        #expect(FinderTags.read(url)?.map(\.color) == [.red] && m.tagFlash == nil)
        // 简洁模式
        m.setSimpleMode(true)
        #expect(try press(m, 3))
        await settle(m)
        #expect(FinderTags.read(url)?.map(\.color) == [.red])
    }

    @Test("右键菜单的色点一排：七个按钮、顺序红橙黄绿蓝紫灰，状态按作用对象；点一个就执行这个颜色（TG2-01、TG2-02、TG2-04）")
    @MainActor
    func dotRow() async throws {
        let (m, _) = try await model { dir in
            try writeTagAttribute(dir.appendingPathComponent("aurora.jpg"), entries: ["Red\n6"])
        }
        let items = m.fileMenu(.single)
        let rowEntry = try #require(items.first { if case .tagRow = $0.kind { true } else { false } })
        guard case .tagRow(let dots) = rowEntry.kind else { return }
        #expect(dots.map(\.color) == TagColor.displayOrder)
        #expect(dots.first?.mark == .all && dots.dropFirst().allSatisfy { $0.mark == .none })
        var picked: [FileAction] = []
        let menu = ContextMenuPresenter.make(items) { picked.append($0) }
        let rowIndex = try #require(menu.items.firstIndex { $0.view is TagRowView })
        let row = try #require(menu.items[rowIndex].view as? TagRowView)
        #expect(row.labelItem === menu.items[rowIndex + 1])
        #expect(menu.items[rowIndex + 1].title == String(localized: "标签…"))
        let buttons = row.subviews.compactMap { $0 as? TagDotButton }
        #expect(buttons.count == 7)
        buttons[3].performClick(nil)
        #expect(picked == [.tag(.color(.green))])
    }

    @Test("「标签…」面板：七种颜色 + 文件夹里用到过的其余标签；点一行打上或去掉，面板不关；Esc、切换图片、简洁模式关掉（TG9-02 至 TG9-05）")
    @MainActor
    func panel() async throws {
        let (m, dir) = try await model { dir in
            try writeTagAttribute(dir.appendingPathComponent("IMG_2034.jpg"), entries: ["书籍", "代码", "Red\n6"])
        }
        m.openTagsPanel()
        #expect(m.tagsPanelOpen)
        let rows = m.tagsPanelRows
        #expect(rows.prefix(7).map(\.key) == TagColor.displayOrder.map { TagKey.color($0) })
        #expect(rows.dropFirst(7).map(\.name) == ["代码", "书籍"])
        #expect(rows.first?.name == TagNaming.current.name(.red) && rows.first?.shortcut == 1)
        m.tagsPanelToggle(.name("代码"))
        await settle(m)
        m.tagsPanelToggle(.color(.blue))
        await settle(m)
        #expect(m.tagsPanelOpen)
        #expect(FinderTags.read(dir.appendingPathComponent("aurora.jpg"))?.map(\.name) == ["代码", "蓝色"])
        #expect(m.tagsPanelAppliedCount == 2)
        #expect(m.handleKey(try T5.key(53)))
        #expect(!m.tagsPanelOpen)
        m.openTagsPanel()
        m.select(m.items.firstIndex { $0.name == "IMG_2034.jpg" })
        #expect(!m.tagsPanelOpen && m.tagsPanelTargets == nil)
        m.openTagsPanel()
        m.setSimpleMode(true)
        #expect(!m.tagsPanelOpen)
        m.openTagsPanel()
        #expect(!m.tagsPanelOpen)
    }

    @Test("快捷键页：「评星」后面是「标签」一组和那句小字；简洁模式里没有（TG8-10、KB-04a、SM-11）")
    @MainActor
    func shortcutsPane() {
        let full = ShortcutsPane.sections(.full)
        #expect(full.map(\.id).prefix(2) == ["评星", "标签"])
        #expect(full[1].rows.count == 2 && full[1].notes.count == 2)
        // 快捷键页的「清除全部标签」和同页其他行一样句首大写（英文 Clear all tags），不和菜单项共用
        #expect(full[1].rows[1].id == "shortcuts.clearAllTags")
        #expect(!ShortcutsPane.sections(FeatureGate(simpleMode: true)).contains { $0.id == "标签" })
    }

    @Test("菜单栏「文件 › 标签」：七种颜色带名字和 ⌃ 快捷键，作用对象都有的打勾、一部分有的横线（MB-02）")
    @MainActor
    func menuBar() async throws {
        let (m, _) = try await model { dir in
            try writeTagAttribute(dir.appendingPathComponent("aurora.jpg"), entries: ["Red\n6"])
        }
        m.setViewMode(.grid)
        m.selectAllInGrid()
        let tags = try #require(m.fileMenu(.menuBarFile).first { $0.title == String(localized: "标签") }?.submenu)
        #expect(tags.first?.mark == .some && tags.first?.title == TagNaming.current.name(.red))
        #expect(tags.first?.shortcut == MenuShortcut(key: "1", control: true))
    }
}

@Suite("颜色标签的名字（系统语言默认名、认得出的名字）")
struct TagNamingTests {
    private let zhLabels = ["无", "灰色", "绿色", "紫色", "蓝色", "黄色", "红色", "橙色"]
    private let enLabels = ["None", "Gray", "Green", "Purple", "Blue", "Yellow", "Red", "Orange"]

    @Test("系统英文 + 一览中文：写英文默认名；「红色」「Red」都认得")
    func systemEnglishAppChinese() {
        let n = TagNaming.make(systemLanguages: ["en-US"], finderTable: TagNaming.finderTable(), processLabels: zhLabels)
        #expect(n.name(.red) == "Red" && n.name(.blue) == "Blue")
        #expect(n.key(FinderTag(name: "红色", color: .red)) == .color(.red))
        #expect(n.key(FinderTag(name: "Red", color: .red)) == .color(.red))
        // 颜色号对不上、名字不在集合里：自定义标签
        #expect(n.key(FinderTag(name: "Red", color: .blue)) == .name("Red"))
        #expect(n.key(FinderTag(name: "Red")) == .name("Red"))
        #expect(n.key(FinderTag(name: "代码", color: .blue)) == .name("代码"))
    }

    @Test("系统中文 + 一览英文：写中文默认名")
    func systemChineseAppEnglish() {
        let n = TagNaming.make(systemLanguages: ["zh-Hans-CN", "en-CN"], finderTable: TagNaming.finderTable(), processLabels: enLabels)
        #expect(n.name(.red) == "红色" && n.name(.gray) == "灰色")
        #expect(n.key(FinderTag(name: "Red", color: .red)) == .color(.red))
        let tw = TagNaming.make(systemLanguages: ["zh-Hant-TW"], finderTable: nil, processLabels: enLabels)
        #expect(tw.name(.blue) == "藍色")
        let ja = TagNaming.make(systemLanguages: ["ja-JP"], finderTable: nil, processLabels: enLabels)
        #expect(ja.name(.gray) == "グレイ")
    }

    @Test("系统是表里没有的语言、访达字符串表读不到：用英文")
    func unknownLanguage() {
        let n = TagNaming.make(systemLanguages: ["sw-KE"], finderTable: TagNaming.finderTable(), processLabels: zhLabels)
        #expect(n.name(.orange) == "Orange")
        let noTable = TagNaming.make(systemLanguages: ["sw-KE"], finderTable: nil, processLabels: [])
        #expect(noTable.name(.purple) == "Purple")
        #expect(TagNaming.finderTable(path: "/nonexistent") == nil)
    }

    @Test("访达的字符串表（只读）：七个键都在，中英文和颜色号对得上")
    func finderTable() throws {
        let table = try #require(TagNaming.finderTable())
        #expect(table["en"]?[.red] == "Red" && table["en"]?[.gray] == "Gray")
        #expect(table["zh_CN"]?[.green] == "绿色")
    }

    @Test("系统语言取全局偏好，不受这个进程的语言设置影响")
    func systemLanguages() {
        let global = CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication,
                                            kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
        #expect(TagNaming.systemLanguages() == (global ?? ["en"]))
    }
}
