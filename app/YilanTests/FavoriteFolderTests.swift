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

    // v0.8 FV-107 改变了 0.7 的存法（只写新键 favoriteFolders2，0.7 的键只读不写），负责人 2026-12-14 确认技术方案：
    // 存出来的样子改成新格式；读旧键（坏数据、多于 3 个）的部分在没有新键时照旧
    @Test("存储：退出再打开还在；改动写新键 favoriteFolders2，旧键不写；旧键坏数据当没设、多于 3 个只取前 3 个（TF-18、FV-107）")
    @MainActor
    func storage() throws {
        let (defaults, _) = T5.suite()
        let settings = AppSettings(defaults: defaults)
        #expect(settings.favoriteFolders.isEmpty)
        settings.favoriteFolders = [folder("/tmp/fav/2026 精选"), folder("/Volumes/Photo SSD/待修")]
        let data = try #require(defaults.data(forKey: AppSettings.Key.favoriteFolders2))
        #expect(String(decoding: data, as: UTF8.self)
            == #"{"folders":[{"mode":"move","path":"/tmp/fav/2026 精选","place":"fixed"},{"mode":"move","path":"/Volumes/Photo SSD/待修","place":"fixed"}],"version":2}"#)
        #expect(defaults.object(forKey: AppSettings.Key.favoriteFolders) == nil)
        #expect(AppSettings(defaults: defaults).favoriteFolders.map(\.name) == ["2026 精选", "待修"])
        let (old, _) = T5.suite()
        old.set(Data("不是 JSON".utf8), forKey: AppSettings.Key.favoriteFolders)
        #expect(AppSettings(defaults: old).favoriteFolders.isEmpty)
        old.set(Data(#"[{"path":"/a"},{"path":"/b"},{"path":"/c"},{"path":"/d"}]"#.utf8), forKey: AppSettings.Key.favoriteFolders)
        #expect(AppSettings(defaults: old).favoriteFolders.map(\.path) == ["/a", "/b", "/c"])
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

    // v0.8 FV-107 改变了 0.7 的存法（只写新键），负责人 2026-12-14 确认技术方案：存出来的样子改成新格式
    @Test("存储：记了卷标识的多一个 volume 键，没记的不写；旧数据没有这个键照读；空串当没记（D4-1 审查修正第 1 条）")
    @MainActor
    func volumeStorage() throws {
        let (defaults, _) = T5.suite()
        let settings = AppSettings(defaults: defaults)
        settings.favoriteFolders = [FavoriteFolder(path: "/Volumes/Photos/精选", volume: "DISK-A"), folder("/tmp/fav/待修")]
        let data = try #require(defaults.data(forKey: AppSettings.Key.favoriteFolders2))
        #expect(String(decoding: data, as: UTF8.self)
            == #"{"folders":[{"mode":"move","path":"/Volumes/Photos/精选","place":"fixed","volume":"DISK-A"},{"mode":"move","path":"/tmp/fav/待修","place":"fixed"}],"version":2}"#)
        #expect(AppSettings(defaults: defaults).favoriteFolders == settings.favoriteFolders)
        let (old, _) = T5.suite()
        old.set(Data(#"[{"path":"/a"},{"path":"/b","volume":""}]"#.utf8), forKey: AppSettings.Key.favoriteFolders)
        #expect(AppSettings(defaults: old).favoriteFolders == [FavoriteFolder(path: "/a"), FavoriteFolder(path: "/b")])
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

// MARK: - v0.8 常用文件夹的数据（技术方案第三部分 2.2、第 3 节；spec FV-15 至 FV-22、FV-27 至 FV-30、FV-105 至 FV-108）

private func inside(_ name: String, _ mode: FavoriteFolder.Mode = .move) -> FavoriteFolder { FavoriteFolder(place: .inside, name: name, mode: mode) }
private func beside(_ name: String, _ mode: FavoriteFolder.Mode = .move) -> FavoriteFolder { FavoriteFolder(place: .beside, name: name, mode: mode) }

/// 存进新键的原样字节
private func storedV2(_ defaults: UserDefaults) -> String? {
    defaults.data(forKey: AppSettings.Key.favoriteFolders2).map { String(decoding: $0, as: UTF8.self) }
}

@Suite("常用文件夹：种类、名字、方式和存储（v0.8）")
struct FavoriteFolderV2Tests {
    @Test("从 0.7 升级：三个原样保留、顺序不变，都是固定的、移动，卷标识保留；启动时不写新键，旧键的字节不变（FV-107）")
    @MainActor
    func upgradeFrom07() throws {
        let (defaults, _) = T5.suite()
        let raw = Data(#"[{"path":"/Volumes/Photos/精选","volume":"DISK-A"},{"path":"/tmp/fav/废片"},{"path":"/tmp/fav/待修"}]"#.utf8)
        defaults.set(raw, forKey: AppSettings.Key.favoriteFolders)
        let settings = AppSettings(defaults: defaults)
        #expect(settings.favoriteFolders.map(\.path) == ["/Volumes/Photos/精选", "/tmp/fav/废片", "/tmp/fav/待修"])
        #expect(settings.favoriteFolders.allSatisfy { $0.place == .fixed && $0.mode == .move && $0.relativeName == nil })
        #expect(settings.favoriteFolders.map(\.volume) == ["DISK-A", nil, nil])
        #expect(settings.favoriteFolders.map(\.name) == ["精选", "废片", "待修"])
        #expect(settings.favoriteFolders.map(\.mode.transfer) == [.move, .move, .move])
        // 只是读：两个键都没动
        #expect(defaults.object(forKey: AppSettings.Key.favoriteFolders2) == nil)
        #expect(defaults.data(forKey: AppSettings.Key.favoriteFolders) == raw)
        // 改一次：新键有值，旧键字节仍不变
        settings.favoriteFolders[1].mode = .copy
        #expect(storedV2(defaults) != nil)
        #expect(defaults.data(forKey: AppSettings.Key.favoriteFolders) == raw)
        let again = AppSettings(defaults: defaults).favoriteFolders
        #expect(again == settings.favoriteFolders && again[1].mode == .copy)
        // 之后在别处（例如降回 0.7）改了旧键：0.8 只认新键
        defaults.set(Data(#"[{"path":"/x"}]"#.utf8), forKey: AppSettings.Key.favoriteFolders)
        #expect(AppSettings(defaults: defaults).favoriteFolders == again)
    }

    @Test("降回 0.7、在 0.7 里改了、再升回来，期间从没在 0.8 里改过：读到的是 0.7 里改过的那份（技术方案第三部分第 3 节）")
    @MainActor
    func downgradeRoundTrip() {
        let (defaults, _) = T5.suite()
        defaults.set(Data(#"[{"path":"/a"}]"#.utf8), forKey: AppSettings.Key.favoriteFolders)
        _ = AppSettings(defaults: defaults)                       // 0.8 打开过，没改
        defaults.set(Data(#"[{"path":"/b"},{"path":"/c"}]"#.utf8), forKey: AppSettings.Key.favoriteFolders)   // 0.7 里改了
        #expect(AppSettings(defaults: defaults).favoriteFolders.map(\.path) == ["/b", "/c"])
    }

    @Test("新键的格式：外面一层带 version，三种种类、方式、名字；没有的字段不写；读回来一样（FV-106）")
    @MainActor
    func formatV2() throws {
        let (defaults, _) = T5.suite()
        let settings = AppSettings(defaults: defaults)
        var nas = FavoriteFolder(path: "/Volumes/studio-nas/交付/修图师收件箱", volume: "VOL-1")
        nas.mode = .copy
        settings.favoriteFolders = [inside("精修", .copy), beside("不要"), nas]
        #expect(storedV2(defaults) == #"{"folders":[{"mode":"copy","name":"精修","place":"inside"},{"mode":"move","name":"不要","place":"beside"},{"mode":"copy","path":"/Volumes/studio-nas/交付/修图师收件箱","place":"fixed","volume":"VOL-1"}],"version":2}"#)
        #expect(AppSettings(defaults: defaults).favoriteFolders == settings.favoriteFolders)
        // 两样都记着的块：都写、都读回来（FV-21）
        var both = inside("精修")
        both.path = "/tmp/fav/精修"
        settings.favoriteFolders = [both]
        #expect(AppSettings(defaults: defaults).favoriteFolders == [both])
        // 设成一个都没有：写空列表，不回头读旧键
        defaults.set(Data(#"[{"path":"/a"}]"#.utf8), forKey: AppSettings.Key.favoriteFolders)
        settings.favoriteFolders = []
        #expect(AppSettings(defaults: defaults).favoriteFolders.isEmpty)
    }

    @Test("新键读不出来（不是 JSON、没有 folders、类型不对）：当一个都没设，不回头读旧键（FV-108）")
    @MainActor
    func badV2() {
        for bad: Any in [Data("不是 JSON".utf8), Data(#"{"version":2}"#.utf8), Data(#"[{"path":"/a"}]"#.utf8), "字符串", 3] {
            let (defaults, _) = T5.suite()
            defaults.set(Data(#"[{"path":"/old"}]"#.utf8), forKey: AppSettings.Key.favoriteFolders)
            defaults.set(bad, forKey: AppSettings.Key.favoriteFolders2)
            #expect(AppSettings(defaults: defaults).favoriteFolders.isEmpty, "\(bad)")
        }
    }

    @Test("新键里坏的只丢那一条：种类、方式不认识或没写；固定的路径坏；相对位置的名字不合法；附带记着的另一样坏只去掉那个字段（FV-108）")
    func badEntries() {
        let raw = #"""
        {"version":2,"folders":[
          {"place":"somewhere","name":"甲","mode":"move"},
          {"place":"inside","name":"乙","mode":"teleport"},
          {"place":"inside","name":"丙"},
          {"place":"fixed","path":"相对/路径","mode":"move"},
          {"place":"fixed","path":"/Volumes/x/..","mode":"move"},
          {"place":"inside","name":"交付/精修","mode":"move"},
          {"place":"beside","name":"   ","mode":"move"},
          {"place":"inside","name":".隐藏","mode":"move"},
          {"place":"fixed","path":"/ok/固定","name":"a:b","volume":"","mode":"copy"},
          {"place":"inside","name":"  精修 ","path":"../坏","volume":"V","mode":"copy"},
          {"place":"beside","name":"不要","path":"/ok/记着的","volume":"V2","mode":"move"},
          {"place":"inside","name":"第四个","mode":"move"}
        ]}
        """#
        let list = FavoriteFolders.decodeV2(Data(raw.utf8))
        var fixed = FavoriteFolder(path: "/ok/固定")
        fixed.mode = .copy
        var remembered = beside("不要")
        remembered.path = "/ok/记着的"
        remembered.volume = "V2"
        #expect(list == [fixed, inside("精修", .copy), remembered])
    }

    @Test("新键里重复的：后面那条丢掉（名字不分大小写、NFC / NFD 一样）；种类不同不算重复（FV-30、FV-121、FV-108）")
    func duplicatesInStorage() {
        let nfd = "Cafe\u{301}精修"
        #expect(nfd.unicodeScalars.count == "Café精修".unicodeScalars.count + 1)   // 真的是拆开的写法
        let raw = #"{"version":2,"folders":[{"place":"inside","name":"Café精修","mode":"move"},{"place":"inside","name":"\#(nfd)","mode":"copy"},{"place":"beside","name":"café精修","mode":"move"},{"place":"inside","name":"CAFÉ精修","mode":"move"},{"place":"fixed","path":"/a/café精修","mode":"move"}]}"#
        let list = FavoriteFolders.decodeV2(Data(raw.utf8))
        #expect(list.map(\.place) == [.inside, .beside, .fixed])
        #expect(list.first?.relativeName == "Café精修")
        let fixedTwice = #"{"version":2,"folders":[{"place":"fixed","path":"/a","mode":"move"},{"place":"fixed","path":"/a","mode":"copy"},{"place":"fixed","path":"/b","mode":"move"}]}"#
        #expect(FavoriteFolders.decodeV2(Data(fixedTwice.utf8)).map(\.path) == ["/a", "/b"])
    }

    @Test("换种类：只改 place，另一样不动；换成固定的而没记过路径要先选文件夹；换成相对位置而没记过名字预填文件夹名（FV-19 至 FV-22）")
    func switching() {
        // 固定 → 当前文件夹里：预填「精修」
        let fixed = folder("/tmp/fav/精修")
        guard case .switched(let a) = FavoriteFolders.switching(fixed, to: .inside) else { Issue.record("没换成"); return }
        #expect(a.place == .inside && a.relativeName == "精修" && a.path == "/tmp/fav/精修" && a.mode == .move)
        #expect(a.displayName == "精修" && a.url == nil && a.fixedURL?.path == "/tmp/fav/精修")
        // 里的 → 旁边的：名字不变（FV-22）
        guard case .switched(let b) = FavoriteFolders.switching(a, to: .beside) else { Issue.record("没换成"); return }
        #expect(b.place == .beside && b.relativeName == "精修" && b.path == "/tmp/fav/精修")
        // 再换回固定：记着路径，直接换回去，不用重选（FV-21）
        guard case .switched(let c) = FavoriteFolders.switching(b, to: .fixed) else { Issue.record("没换成"); return }
        #expect(c.place == .fixed && c.url?.path == "/tmp/fav/精修" && c.relativeName == "精修")
        // 已经记过名字的：不用固定文件夹的名字覆盖（FV-20）
        var named = folder("/tmp/fav/精修")
        named.relativeName = "给客户"
        guard case .switched(let d) = FavoriteFolders.switching(named, to: .inside) else { Issue.record("没换成"); return }
        #expect(d.relativeName == "给客户" && d.displayName == "给客户")
        // 从没记过固定的文件夹：要先开选择面板（FV-19）
        #expect(FavoriteFolders.switching(inside("精修", .copy), to: .fixed) == .needsFolder)
    }

    @Test("从相对位置换成固定的、选好文件夹：位置不变，方式和记着的名字照旧（FV-19、FV-21、FV-23）；只读的不换（TF-99）")
    func pickFolderForRelative() {
        let list = [inside("精修", .copy), beside("不要")]
        guard case .added(let next) = FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/交付"), at: 0, in: list, probe: writable) else {
            Issue.record("没换成"); return
        }
        #expect(next[0].place == .fixed && next[0].path == "/tmp/fav/交付" && next[0].mode == .copy && next[0].relativeName == "精修")
        #expect(next[1] == list[1])
        let readOnly = FavoriteFolders.Probe(isWritable: { _ in false }, same: writable.same)
        #expect(FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/交付"), at: 0, in: list, probe: readOnly) == .readOnly(name: "交付"))
        // 「更改…」固定的那一块：方式照旧
        var copy = folder("/tmp/fav/精选")
        copy.mode = .copy
        guard case .added(let changed) = FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/新的"), at: 0, in: [copy], probe: writable) else {
            Issue.record("没改成"); return
        }
        #expect(changed[0].mode == .copy && changed[0].path == "/tmp/fav/新的")
    }

    @Test("固定的文件夹只和固定的比重复：相对位置那块记着同一个路径、或名字相同，都不算（TF-12、FV-121）")
    func fixedDuplicateOnlyAmongFixed() {
        var remembered = inside("精修")
        remembered.path = "/tmp/fav/精修"
        #expect(FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/精修"), at: nil, in: [remembered], probe: writable) != .duplicate)
        #expect(FavoriteFolders.setting(URL(fileURLWithPath: "/tmp/fav/精修"), at: nil, in: [folder("/tmp/fav/精修")], probe: writable) == .duplicate)
    }

    @Test("名字：和新建文件夹同一个检查（“/”“:”、空、只有空格、以“.”开头、太长）；和另一块种类相同、名字相同算重复，写第几个（FV-27 至 FV-30）")
    func names() {
        let list = [inside("精修"), beside("不要"), folder("/tmp/fav/交付")]
        func isRule(_ p: FavoriteNameProblem?) -> Bool { if case .rule = p { true } else { false } }
        for bad in ["交付/精修", "a:b", "", "   ", ".隐藏", String(repeating: "长", count: 86)] {
            #expect(isRule(FavoriteFolders.nameProblem(bad, place: .inside, at: 0, in: list)), "\(bad)")
        }
        #expect(String(repeating: "长", count: 85).utf8.count == 255)
        #expect(FavoriteFolders.nameProblem(String(repeating: "长", count: 85), place: .inside, at: 0, in: list) == nil)
        // 全角冒号、表情可以
        #expect(FavoriteFolders.nameProblem("精修：第一轮 📷", place: .inside, at: 0, in: list) == nil)
        // 第 2 块（旁边的）改成和第 1 块一样：种类不同，不算重复
        #expect(FavoriteFolders.nameProblem("精修", place: .beside, at: 1, in: list) == nil)
        // 第 2 块换成「里的」、名字「精修」：和第 1 个重复（下标 0）
        #expect(FavoriteFolders.nameProblem("精修", place: .inside, at: 1, in: list) == .duplicate(of: 0))
        // 不分大小写、首尾空格去掉后再比
        let en = [inside("Picks"), beside("x")]
        #expect(FavoriteFolders.nameProblem("  picks ", place: .inside, at: 1, in: en) == .duplicate(of: 0))
        // 自己和自己不算
        #expect(FavoriteFolders.nameProblem("精修", place: .inside, at: 0, in: list) == nil)
        // 固定的文件夹恰好也叫「交付」：不算
        #expect(FavoriteFolders.nameProblem("交付", place: .inside, at: 0, in: list) == nil)
        // 还没加进列表的草稿块（下标在最后）
        #expect(FavoriteFolders.nameProblem("不要", place: .beside, at: 3, in: list) == .duplicate(of: 1))
        #expect(FavoriteFolders.trimmedName("  精修 ") == "精修")
    }

    @Test("0.7 的用法照旧：FavoriteFolder(url:) 是固定的、移动；名字是文件夹自己的名字；相对位置的名字就是填的名字")
    func compat() {
        let f = folder("/tmp/fav/2026 精选")
        #expect(f.place == .fixed && f.mode == .move && f.relativeName == nil && f.volume == nil)
        #expect(f.url == URL(fileURLWithPath: "/tmp/fav/2026 精选", isDirectory: true))
        #expect(f.name == "2026 精选" && f.displayName == "2026 精选")
        let r = beside("不要", .copy)
        #expect(r.url == nil && r.path == nil && r.name == "不要" && r.displayPath.isEmpty)
        #expect(r.mode.transfer == .copy && FavoriteFolder.Mode.move.transfer == .move)
        #expect(FavoriteFolders.state(of: r) == .missing)   // 没记过固定的文件夹
    }
}
