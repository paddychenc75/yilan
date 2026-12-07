import Foundation
import Testing
@testable import Yilan

// v0.7 D4-1 常用文件夹的设置（技术方案第五部分 3.6、第 7 节 FavoriteFolderTests；spec TF-01 至 TF-18、TF-21、TF-99）：
// 增删改的校验（最多 3 个、重复、只读、移除后往前补、更改不换位置）、菜单里名字的省略、存储格式、在不在 / 能不能写的检查。
// 碰磁盘的只在 /tmp 下新建的文件夹里

/// /tmp 下的一个新文件夹
private func tmpFolder(_ label: String) throws -> URL {
    let dir = URL(fileURLWithPath: "/tmp/yilan-favset-\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

/// 不碰磁盘的检查：都能写；同一个 = 标准化后路径相同
private let writable = FavoriteFolders.Probe(isWritable: { _ in true },
                                             same: { $0.standardizedFileURL.path == $1.standardizedFileURL.path })

private func folder(_ path: String) -> FavoriteFolder { FavoriteFolder(url: URL(fileURLWithPath: path)) }

@Suite("常用文件夹：设置的增删改（D4-1）")
struct FavoriteFolderTests {
    @Test("添加加在最后；满 3 个不能再加；同一个文件夹不能加两次（TF-10、TF-12、TF-01）")
    func add() {
        let a = URL(fileURLWithPath: "/tmp/fav/精选"), b = URL(fileURLWithPath: "/tmp/fav/废片"), c = URL(fileURLWithPath: "/tmp/fav/待修")
        guard case .added(let one) = FavoriteFolders.setting(a, at: nil, in: [], probe: writable) else { Issue.record("没加上"); return }
        #expect(one.map(\.name) == ["精选"])
        guard case .added(let two) = FavoriteFolders.setting(b, at: nil, in: one, probe: writable) else { Issue.record("没加上"); return }
        #expect(two.map(\.name) == ["精选", "废片"])
        guard case .added(let three) = FavoriteFolders.setting(c, at: nil, in: two, probe: writable) else { Issue.record("没加上"); return }
        #expect(three.map(\.name) == ["精选", "废片", "待修"])
        #expect(FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/另一个"), at: nil, in: three, probe: writable) == .full)
        // 末尾带「/」、带「.」也是同一个
        #expect(FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/精选/"), at: nil, in: one, probe: writable) == .duplicate)
        #expect(FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/./废片"), at: nil, in: two, probe: writable) == .duplicate)
    }

    @Test("经过替身（符号链接）的也算同一个文件夹（TF-12，用真的 sameFolder）")
    func aliasIsSame() throws {
        let real = try tmpFolder("real")
        let link = URL(fileURLWithPath: "/tmp/yilan-favset-link-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: real)
        }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let list = [FavoriteFolder(url: real)]
        let probe = FavoriteFolders.Probe(isWritable: { _ in true }, same: FavoriteFolders.Probe.live.same)
        #expect(FavoriteFolders.setting(link, at: nil, in: list, probe: probe) == .duplicate)
    }

    @Test("更改：这一行换成新选的，位置不变；选到自己原来那个不算变；选到别的一行已有的不改（TF-11、TF-12）")
    func change() {
        let list = [folder("/tmp/fav/精选"), folder("/tmp/fav/废片"), folder("/tmp/fav/待修")]
        guard case .added(let changed) = FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/新的"), at: 1, in: list, probe: writable) else {
            Issue.record("没改成"); return
        }
        #expect(changed.map(\.name) == ["精选", "新的", "待修"])
        #expect(FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/废片/"), at: 1, in: list, probe: writable) == .added(list))
        #expect(FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/待修"), at: 0, in: list, probe: writable) == .duplicate)
        // 满 3 个时也能更改
        guard case .added = FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/x"), at: 2, in: list, probe: writable) else {
            Issue.record("满 3 个时改不了"); return
        }
    }

    @Test("不能写的不加、不改，返回文件夹名（TF-99）")
    func readOnly() {
        let probe = FavoriteFolders.Probe(isWritable: { _ in false }, same: writable.same)
        #expect(FavoriteFolders.setting(URL(fileURLWithPath: "/Volumes/SD/DCIM"), at: nil, in: [], probe: probe) == .readOnly(name: "DCIM"))
        let list = [folder("/tmp/fav/精选")]
        #expect(FavoriteFolders.setting(URL(fileURLWithPath: "/Volumes/SD/DCIM"), at: 0, in: list, probe: probe) == .readOnly(name: "DCIM"))
    }

    @Test("移除：后面的往前补（TF-13）")
    func remove() {
        let list = [folder("/tmp/fav/a"), folder("/tmp/fav/b"), folder("/tmp/fav/c")]
        #expect(FavoriteFolders.removing(0, from: list).map(\.name) == ["b", "c"])
        #expect(FavoriteFolders.removing(1, from: list).map(\.name) == ["a", "c"])
        #expect(FavoriteFolders.removing(5, from: list) == list)
    }

    @Test("名字和路径：名字是文件夹自己的名字，路径里主目录写成 ~（TF-06、TF-07）")
    func names() {
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/2026 精选")
        let f = FavoriteFolder(url: home)
        #expect(f.name == "2026 精选")
        #expect(f.displayPath == "~/Pictures/2026 精选")
        #expect(folder("/Volumes/Photo SSD/待修").displayPath == "/Volumes/Photo SSD/待修")
    }

    @Test("菜单里的名字超过 16 个字符从中间省略，表情不被切开（TF-21、TF-72）")
    func menuName() {
        #expect(FavoriteFolders.menuName("精选") == "精选")
        let sixteen = "2026 云南大理丽江旅行 精选"
        #expect(sixteen.count == 16 && FavoriteFolders.menuName(sixteen) == sixteen)
        let long = "2026 云南大理丽江之行 精选集"
        let short = FavoriteFolders.menuName(long)
        #expect(long.count == 17 && short == "2026 云南大…江之行 精选集" && short.count == 16)
        let emoji = "🏔️旅行👨‍👩‍👧‍👦「精选」“引号”和表情一起很长的名字"
        let e = FavoriteFolders.menuName(emoji)
        #expect(e.count == 16 && e.hasPrefix("🏔️旅行👨‍👩‍👧‍👦"))
    }

    @Test("存储：UserDefaults 键 favoriteFolders，[{\"path\": …}] 的 JSON；退出再打开还在；坏数据当没设、多于 3 个只取前 3 个（TF-18）")
    @MainActor
    func storage() throws {
        let (defaults, _) = T5.suite()
        let settings = AppSettings(defaults: defaults)
        #expect(settings.favoriteFolders.isEmpty)
        settings.favoriteFolders = [folder("/tmp/fav/2026 精选"), folder("/Volumes/Photo SSD/待修")]
        let data = try #require(defaults.data(forKey: AppSettings.Key.favoriteFolders))
        #expect(String(decoding: data, as: UTF8.self) == #"[{"path":"/tmp/fav/2026 精选"},{"path":"/Volumes/Photo SSD/待修"}]"#)
        #expect(AppSettings(defaults: defaults).favoriteFolders.map(\.name) == ["2026 精选", "待修"])
        defaults.set(Data("不是 JSON".utf8), forKey: AppSettings.Key.favoriteFolders)
        #expect(AppSettings(defaults: defaults).favoriteFolders.isEmpty)
        defaults.set(Data(#"[{"path":"/a"},{"path":"/b"},{"path":"/c"},{"path":"/d"}]"#.utf8), forKey: AppSettings.Key.favoriteFolders)
        #expect(AppSettings(defaults: defaults).favoriteFolders.map(\.path) == ["/a", "/b", "/c"])
    }

    @Test("卷标识：记了的和现在的对不上算找不到；对得上、现在取不到（网络盘）、没记过（旧数据）的只比路径（D4-1 审查修正第 1 条，注入的卷标识）")
    func volumeState() throws {
        let dir = try tmpFolder("vol")
        defer { try? FileManager.default.removeItem(at: dir) }
        let disk: @Sendable (String?) -> @Sendable (URL) -> String? = { id in { _ in id } }
        let recorded = FavoriteFolder(url: dir, volume: "DISK-A")
        #expect(FavoriteFolders.state(of: recorded, volume: disk("DISK-B")) == .missing)
        #expect(FavoriteFolders.state(of: recorded, volume: disk("DISK-A")) == .ok)
        #expect(FavoriteFolders.state(of: recorded, volume: disk(nil)) == .ok)
        #expect(FavoriteFolders.state(of: FavoriteFolder(url: dir), volume: disk("DISK-B")) == .ok)
        // 路径不在时仍是找不到，不管卷标识
        #expect(FavoriteFolders.state(of: FavoriteFolder(url: dir.appendingPathComponent("没有"), volume: "DISK-A"), volume: disk("DISK-A")) == .missing)
        // 真的卷标识：/tmp 所在的卷取得到，记对了是 ok，记成别的是找不到
        let live = try #require(FavoriteFolders.liveVolume(dir))
        #expect(FavoriteFolders.state(of: FavoriteFolder(url: dir, volume: live)) == .ok)
        #expect(FavoriteFolders.state(of: FavoriteFolder(url: dir, volume: live + "-x")) == .missing)
    }

    @Test("添加、更改时记下卷标识；「更改…」在同一路径上重选到另一块盘时换成新的，旧数据重选时补上，现在取不到时保留原来的（D4-1 审查修正第 1 条）")
    func volumeRecorded() {
        func probe(_ id: String?) -> FavoriteFolders.Probe {
            FavoriteFolders.Probe(isWritable: { _ in true }, same: writable.same, volume: { _ in id })
        }
        let path = URL(fileURLWithPath: "/Volumes/Photos 1/精选")
        guard case .added(let one) = FavoriteFolders.setting(path, at: nil, in: [], probe: probe("DISK-A")) else { Issue.record("没加上"); return }
        #expect(one == [FavoriteFolder(path: "/Volumes/Photos 1/精选", volume: "DISK-A")])
        // 同一路径上现在是另一块盘：重选它就改指这块盘
        #expect(FavoriteFolders.setting(path, at: 0, in: one, probe: probe("DISK-B")) == .added([FavoriteFolder(path: path.path, volume: "DISK-B")]))
        // 同一块盘重选：不变
        #expect(FavoriteFolders.setting(path, at: 0, in: one, probe: probe("DISK-A")) == .added(one))
        // 现在取不到：保留原来记的
        #expect(FavoriteFolders.setting(path, at: 0, in: one, probe: probe(nil)) == .added(one))
        // 旧数据（没记）重选：补上
        let old = [FavoriteFolder(path: path.path)]
        #expect(FavoriteFolders.setting(path, at: 0, in: old, probe: probe("DISK-A")) == .added(one))
        // 取不到卷标识的盘：只记路径
        guard case .added(let net) = FavoriteFolders.setting(URL(fileURLWithPath: "/Volumes/NAS/精选"), at: nil, in: [], probe: probe(nil)) else {
            Issue.record("没加上"); return
        }
        #expect(net.first?.volume == nil)
    }

    @Test("存储：记了卷标识的多一个 volume 键，没记的不写；旧数据没有这个键照读；空串当没记（D4-1 审查修正第 1 条）")
    @MainActor
    func volumeStorage() throws {
        let (defaults, _) = T5.suite()
        let settings = AppSettings(defaults: defaults)
        settings.favoriteFolders = [FavoriteFolder(path: "/Volumes/Photos/精选", volume: "DISK-A"), folder("/tmp/fav/待修")]
        let data = try #require(defaults.data(forKey: AppSettings.Key.favoriteFolders))
        #expect(String(decoding: data, as: UTF8.self) == #"[{"path":"/Volumes/Photos/精选","volume":"DISK-A"},{"path":"/tmp/fav/待修"}]"#)
        #expect(AppSettings(defaults: defaults).favoriteFolders == settings.favoriteFolders)
        defaults.set(Data(#"[{"path":"/a"},{"path":"/b","volume":""}]"#.utf8), forKey: AppSettings.Key.favoriteFolders)
        #expect(AppSettings(defaults: defaults).favoriteFolders == [FavoriteFolder(path: "/a"), FavoriteFolder(path: "/b")])
    }

    @Test("坏数据：不以「/」开头的、含「.」「..」这一段的丢掉，其余照收、再取前 3 个（D4-1 审查修正第 3 条）")
    @MainActor
    func badPaths() {
        let (defaults, _) = T5.suite()
        let raw = #"[{"path":"相对/路径"},{"path":"~/Pictures"},{"path":"/Volumes/x/.."},{"path":"/a/./b"},{"path":".."},{"path":"/ok/一"},{"path":"/ok/二"},{"path":"/ok/三"},{"path":"/ok/四"}]"#
        defaults.set(Data(raw.utf8), forKey: AppSettings.Key.favoriteFolders)
        #expect(AppSettings(defaults: defaults).favoriteFolders.map(\.path) == ["/ok/一", "/ok/二", "/ok/三"])
    }

    @Test("在不在、能不能写：不在、不是文件夹算找不到；chmod 555 的算只读；检查只看不写，文件夹里什么都没多、修改时间不变（TF-15、TF-99）")
    func state() throws {
        let dir = try tmpFolder("state")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        try Data("x".utf8).write(to: dir.appendingPathComponent("a.jpg"))
        #expect(FavoriteFolders.state(of: FavoriteFolder(url: dir)) == .ok)
        #expect(FavoriteFolders.state(of: FavoriteFolder(url: dir.appendingPathComponent("没有这个"))) == .missing)
        #expect(FavoriteFolders.state(of: FavoriteFolder(url: dir.appendingPathComponent("a.jpg"))) == .missing)
        let before = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        let mtime = try FileManager.default.attributesOfItem(atPath: dir.path)[.modificationDate] as? Date
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        #expect(FavoriteFolders.state(of: FavoriteFolder(url: dir)) == .readOnly)
        #expect(FavoriteFolders.setting(dir, at: nil, in: []) == .readOnly(name: dir.lastPathComponent))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        guard case .added = FavoriteFolders.setting(dir, at: nil, in: []) else { Issue.record("能写的没加上"); return }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == before)
        #expect(try FileManager.default.attributesOfItem(atPath: dir.path)[.modificationDate] as? Date == mtime)
    }

    @Test("源码扫描：常用文件夹的代码里没有建文件夹（TF-98），也没有往磁盘写文件")
    func noCreateDirectory() throws {
        let files = ["Model/BrowserModel+Favorites.swift", "Model/FavoriteFolders.swift", "Views/FavoriteFoldersSettings.swift"]
        let sources = try T5.sources().filter { files.contains($0.path) }
        #expect(sources.count == files.count)
        for (path, lines) in sources {
            for (n, line) in lines.enumerated() where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                #expect(!line.contains("createDirectory"), "\(path):\(n + 1)")
                #expect(!line.contains(".write(to"), "\(path):\(n + 1)")
                #expect(!line.contains("moveItem") && !line.contains("copyItem") && !line.contains("removeItem"), "\(path):\(n + 1)")
            }
        }
    }
}
