import Foundation
import Testing
@testable import Yilan

// v0.7 C1：同名文件合成一项的纯值类型（技术方案第四部分 3.1、3.2、3.15，第 7 节 ItemGroupTests）。
// 文件都是现造的 MediaItem，不碰磁盘。G1–G7 用随机文件名集合做性质测试（固定种子，失败可复现）

private let folder = URL(fileURLWithPath: "/tmp/yilan-group-test/DCIM")

private func item(_ name: String, in dir: URL = folder, size: Int64 = 1000, date: Double = 1_000_000) -> MediaItem {
    let url = dir.appendingPathComponent(name)
    return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: size,
                     modificationDate: Date(timeIntervalSince1970: date))
}

private let all = PairingSettings(rawPlusJPEG: true, livePhoto: true, companions: true)

private func make(_ files: [MediaItem], companions: [String] = [], settings: PairingSettings = all,
                  verified: Set<PairKey> = [], rejected: Set<PairKey> = []) -> FileGrouping {
    FileGrouping.make(files: files, companionNames: companions, settings: settings, verified: verified, rejected: rejected)
}

/// 固定种子的随机数（SplitMix64）
private struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("同名文件分组：具体情况（C1）")
struct ItemGroupCaseTests {
    @Test("RAW + JPEG、RAW + HEIF / HIF 合成一项，显示 JPEG / HEIF（PR-05、PR-295、PR-296）")
    func rawPlusJPEG() throws {
        for partner in ["JPG", "jpeg", "HEIC", "heif", "HIF"] {
            let raw = item("DSC_0812.NEF"), shown = item("DSC_0812.\(partner)")
            let g = make([raw, shown])
            let group = try #require(g.group(for: shown))
            #expect(group.kind == .rawPlusJPEG && group.shown == shown && group.other == raw && group.state == .candidate)
            #expect(g.group(for: raw) == nil)
            #expect(g.group(forFile: raw.url) == group)
            #expect(g.isHidden(raw.url) && !g.isHidden(shown.url))
            #expect(g.shownURL(forFile: raw.url) == shown.url && g.shownURL(forFile: shown.url) == shown.url)
            #expect(g.files(of: shown) == [shown, raw])
            #expect(g.visible([raw, shown]) == [shown])
            #expect(g.counts == [.rawPlusJPEG: 1])
        }
    }

    @Test("实况照片：照片 + .MOV，显示照片；RAW + .MOV 也走实况（PR-298）；MP4 / M4V 不算（PR-09）；GIF、SVG 不算照片（PR-297）")
    func livePhoto() throws {
        for photo in ["IMG_1.HEIC", "IMG_1.JPG", "IMG_1.png", "IMG_1.DNG"] {
            let p = item(photo), mov = item("IMG_1.MOV")
            let group = try #require(make([mov, p]).group(for: p))
            #expect(group.kind == .livePhoto && group.shown == p && group.other == mov)
        }
        for (a, b) in [("IMG_1.HEIC", "IMG_1.MP4"), ("IMG_1.JPG", "IMG_1.m4v"), ("IMG_1.GIF", "IMG_1.MOV"), ("IMG_1.svg", "IMG_1.mov")] {
            #expect(make([item(a), item(b)]).counts.isEmpty, "\(a) \(b)")
        }
    }

    @Test("不成组的组合：两个 RAW、JPEG + HEIF、PNG + RAW、MP4 + MOV、TIFF + RAW")
    func noGroup() {
        for (a, b) in [("A.NEF", "A.DNG"), ("A.JPG", "A.HEIC"), ("A.PNG", "A.CR3"), ("A.MP4", "A.MOV"), ("A.TIF", "A.ARW")] {
            let files = [item(a), item(b)]
            let g = make(files)
            #expect(g.counts.isEmpty && g.visible(files) == files, "\(a) \(b)")
        }
    }

    @Test("PR8：RAW、JPEG、HEIF 三个同名各自显示；RAW + JPG + MOV 三个同名，关掉实况开关也不合 RAW + JPG（G6）")
    func threeOfAKind() {
        let three = [item("DSC_1.NEF"), item("DSC_1.JPG"), item("DSC_1.HEIC")]
        #expect(make(three).visible(three) == three)
        let mixed = [item("IMG_2.DNG"), item("IMG_2.JPG"), item("IMG_2.MOV")]
        for live in [true, false] {
            let g = make(mixed, settings: PairingSettings(rawPlusJPEG: true, livePhoto: live, companions: true))
            #expect(g.counts.isEmpty && g.visible(mixed) == mixed)
        }
    }

    @Test("名字不分大小写；不同文件夹里的同名不合")
    func caseAndFolder() {
        let a = item("dsc_9.nef"), b = item("DSC_9.JPG")
        #expect(make([a, b]).counts == [.rawPlusJPEG: 1])
        let other = URL(fileURLWithPath: "/tmp/yilan-group-test/Other")
        #expect(make([item("X.NEF"), item("X.JPG", in: other)]).counts.isEmpty)
    }

    @Test("开关：RAW + JPEG、实况各管各的；全关等于 .empty（G4）")
    func settings() {
        let files = [item("A.NEF"), item("A.JPG"), item("B.HEIC"), item("B.MOV"), item("C.MP4")]
        let names = ["C.LRF"]
        #expect(make(files, companions: names, settings: PairingSettings(rawPlusJPEG: true, livePhoto: false, companions: false)).counts == [.rawPlusJPEG: 1])
        #expect(make(files, companions: names, settings: PairingSettings(rawPlusJPEG: false, livePhoto: true, companions: false)).counts == [.livePhoto: 1])
        let onlyCompanions = make(files, companions: names, settings: PairingSettings(rawPlusJPEG: false, livePhoto: false, companions: true))
        #expect(onlyCompanions.counts.isEmpty && onlyCompanions.companions(ofVideo: files[4].url) == [folder.appendingPathComponent("C.LRF")])
        let off = make(files, companions: names, settings: .off)
        #expect(off == .empty && off.visible(files) == files)
        #expect(make(files, companions: names).companions(ofVideo: files[4].url).count == 1)
        #expect(make(files, companions: names, settings: PairingSettings(rawPlusJPEG: true, livePhoto: true, companions: false))
            .companions(ofVideo: files[4].url).isEmpty)
    }

    @Test("先合后验：rejected 的不成组，verified 的是 .verified，其余是候选；candidates 只列候选、按 files 的顺序（G5）")
    func verifiedRejected() {
        let files = [item("A.NEF"), item("A.JPG"), item("B.HEIC"), item("B.MOV"), item("C.CR3"), item("C.HIF")]
        let keyA = PairKey(shown: files[1], other: files[0])
        let keyB = PairKey(shown: files[2], other: files[3])
        let g = make(files, verified: [keyA], rejected: [keyB])
        #expect(g.group(for: files[1])?.state == .verified)
        #expect(g.group(for: files[2]) == nil && !g.isHidden(files[3].url))
        #expect(g.candidates.map(\.shown) == [files[5]])
        #expect(g.counts == [.rawPlusJPEG: 2])
        #expect(make(files).candidates.map(\.shown) == [files[1], files[2], files[5]])
    }

    @Test("附带文件：同名的 .LRF / .THM 归 MP4 / MOV；GoPro 的 GL 归 GH / GX；两个认领者、没有认领者、实况照片的小视频都不归（PR-243 至 PR-247）")
    func companions() {
        let dji = item("DJI_0001.MP4"), gopro = item("GX010042.MP4"), clash1 = item("V_1.MP4"), clash2 = item("V_1.MOV")
        let livePhoto = item("IMG_5.HEIC"), liveVideo = item("IMG_5.MOV")
        let files = [dji, gopro, clash1, clash2, livePhoto, liveVideo]
        let names = ["DJI_0001.LRF", "dji_0001.thm", "GL010042.LRV", "GX010042.THM", "V_1.THM", "IMG_5.THM", "ALONE.LRF",
                     "DJI_0001.SRT", "GLabcdef.LRV"]
        let g = make(files, companions: names)
        func urls(_ n: [String]) -> [URL] { n.map { folder.appendingPathComponent($0) } }
        #expect(g.companions(ofVideo: dji.url) == urls(["DJI_0001.LRF", "dji_0001.thm"]))
        #expect(g.companions(ofVideo: gopro.url) == urls(["GL010042.LRV", "GX010042.THM"]))
        #expect(g.companions(ofVideo: clash1.url).isEmpty && g.companions(ofVideo: clash2.url).isEmpty)
        #expect(g.companions(ofVideo: liveVideo.url).isEmpty)
        // 实况照片被拆开（rejected）后，小视频是单独的一项视频，可以认领
        let split = make(files, companions: names, rejected: [PairKey(shown: livePhoto, other: liveVideo)])
        #expect(split.companions(ofVideo: liveVideo.url) == urls(["IMG_5.THM"]))
        // GH 和 GX 同时在：GL 能对上两段视频，谁都不归
        let both = make([item("GH010042.MP4"), gopro], companions: ["GL010042.LRV"])
        #expect(both.companions(ofVideo: gopro.url).isEmpty)
    }

    @Test("PairKey：同一个 MediaItem 两次相等；大小或修改时间变了就不等；不读磁盘（文件不存在也能造）")
    func pairKey() {
        let shown = item("A.JPG"), other = item("A.NEF")
        #expect(PairKey(shown: shown, other: other) == PairKey(shown: shown, other: other))
        #expect(PairKey(shown: shown, other: other) != PairKey(shown: item("A.JPG", size: 1001), other: other))
        #expect(PairKey(shown: shown, other: other) != PairKey(shown: shown, other: item("A.NEF", date: 1_000_001)))
        #expect(PairKey(shown: shown, other: other) != PairKey(shown: other, other: shown))
        // 文件不存在：init(item:) 照样给出 exists == true、扫描时的大小和修改时间
        let stamp = FileStamp(item: shown)
        #expect(!FileManager.default.fileExists(atPath: shown.url.path))
        #expect(stamp == FileStamp(path: shown.url.path, exists: true, size: 1000, modificationDate: Date(timeIntervalSince1970: 1_000_000)))
    }

    @Test("FileStamp(item:) 不解析符号链接，和 FileStamp(url:) 不是一回事；ItemGroup.swift 里不出现 FileStamp(url:")
    func stampKinds() throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        let link = dir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir)
        let real = try MetaFixtures.item(dir.appendingPathComponent("aurora.jpg"))
        let viaLink = MediaItem(url: link.appendingPathComponent("aurora.jpg"), format: real.format, fileSize: real.fileSize,
                                modificationDate: real.modificationDate)
        #expect(FileStamp(item: viaLink).path == viaLink.url.path)
        #expect(FileStamp(url: viaLink.url).path != viaLink.url.path)
        let source = try #require(try T5.sources().first { $0.path == "Model/ItemGroup.swift" })
        #expect(!source.lines.contains { $0.contains("FileStamp(url:") })
        #expect(source.lines.contains { $0.contains("FileStamp(item:") })
    }
}

@Suite("同名文件分组：随机文件名的性质测试（G1–G7）")
struct ItemGroupPropertyTests {
    private static let bases = ["IMG_0001", "img_0001", "DSC_2", "dsc_2", "P100", "GX010007", "GH010007", "DJI_9", "a"]
    private static let exts = ["JPG", "jpg", "jpeg", "HEIC", "heif", "HIF", "NEF", "dng", "CR3", "ARW", "MOV", "mov",
                               "MP4", "m4v", "PNG", "gif", "svg", "tif"]
    private static let companionNames = ["IMG_0001.THM", "DSC_2.LRF", "GL010007.LRV", "GX010007.THM", "DJI_9.LRF",
                                         "dji_9.thm", "P100.LRV", "a.thm", "none.LRF", "DJI_9.SRT"]
    private static let dirs = [folder, URL(fileURLWithPath: "/tmp/yilan-group-test/Other")]

    private struct Case {
        var files: [MediaItem]
        var companions: [String]
        var settings: PairingSettings
    }

    private static func randomCase(_ rng: inout SeededRandom) -> Case {
        var names: [URL: MediaItem] = [:]
        for _ in 0..<Int.random(in: 0...24, using: &rng) {
            let dir = Int.random(in: 0..<10, using: &rng) == 0 ? dirs[1] : dirs[0]
            let name = bases.randomElement(using: &rng)! + "." + exts.randomElement(using: &rng)!
            let url = dir.appendingPathComponent(name)
            // 同一个文件夹里文件名不分大小写重复的去掉（APFS 默认不分大小写）
            guard !names.keys.contains(where: { $0.path.lowercased() == url.path.lowercased() }) else { continue }
            names[url] = item(name, in: dir, size: Int64.random(in: 1...5, using: &rng), date: Double(Int.random(in: 1...3, using: &rng)))
        }
        let files = names.values.sorted { $0.url.path < $1.url.path }.shuffled(using: &rng)
        let companions = companionNames.filter { _ in Bool.random(using: &rng) }
        let settings = PairingSettings(rawPlusJPEG: Bool.random(using: &rng), livePhoto: Bool.random(using: &rng),
                                       companions: Bool.random(using: &rng))
        return Case(files: files, companions: companions, settings: settings)
    }

    /// 分组：按文件查到的全部（去重）
    private static func groups(_ g: FileGrouping, _ files: [MediaItem]) -> [ItemGroup] {
        files.compactMap { g.group(for: $0) }
    }

    private static func bucket(_ url: URL) -> String { url.deletingLastPathComponent().path + "/" + SidecarIndex.base(of: url) }

    @Test("500 组随机输入：G1–G7 都成立")
    func invariants() {
        var rng = SeededRandom(state: 20261206)
        for round in 0..<500 {
            let c = Self.randomCase(&rng)
            // 先全部按候选算一遍，再随机挑一些当成已验明、验不过
            let allKeys = Self.groups(make(c.files, companions: c.companions, settings: c.settings), c.files).map(\.key)
            var verified = Set<PairKey>(), rejected = Set<PairKey>()
            for key in allKeys {
                switch Int.random(in: 0..<3, using: &rng) {
                case 0: verified.insert(key)
                case 1: rejected.insert(key)
                default: break
                }
            }
            let g = make(c.files, companions: c.companions, settings: c.settings, verified: verified, rejected: rejected)
            let groups = Self.groups(g, c.files)
            let label = "第 \(round) 组：\(c.files.map(\.name)) \(c.settings)"

            // G1：同样的输入给出相等的输出
            #expect(g == make(c.files, companions: c.companions, settings: c.settings, verified: verified, rejected: rejected), "\(label)")

            // G2：一个文件最多属于一个分组；两个都在 files 里、同一个文件夹
            var seen = Set<URL>()
            for group in groups {
                #expect(c.files.contains(group.shown) && c.files.contains(group.other), "\(label)")
                #expect(group.shown.url.deletingLastPathComponent() == group.other.url.deletingLastPathComponent(), "\(label)")
                #expect(seen.insert(group.shown.url).inserted && seen.insert(group.other.url).inserted, "\(label)")
                #expect(g.group(forFile: group.other.url) == group && g.shownURL(forFile: group.other.url) == group.shown.url)
                #expect(g.files(of: group.shown) == [group.shown, group.other])
            }

            // G3：visible 的个数 = 文件数 − 分组数，保持原顺序
            let visible = g.visible(c.files)
            #expect(visible.count == c.files.count - groups.count, "\(label)")
            #expect(visible == c.files.filter { !g.isHidden($0.url) }, "\(label)")

            // G4：全关等于 .empty
            if c.settings == .off {
                #expect(g == .empty && visible == c.files, "\(label)")
                #expect(c.files.allSatisfy { g.group(for: $0) == nil && g.companions(ofVideo: $0.url).isEmpty }, "\(label)")
            }
            if !c.settings.rawPlusJPEG { #expect(groups.allSatisfy { $0.kind != .rawPlusJPEG }, "\(label)") }
            if !c.settings.livePhoto { #expect(groups.allSatisfy { $0.kind != .livePhoto }, "\(label)") }

            // G5：rejected 永不成组；verified 是 .verified；其余是候选
            for group in groups {
                #expect(!rejected.contains(group.key), "\(label)")
                #expect(group.state == (verified.contains(group.key) ? .verified : .candidate), "\(label)")
            }
            #expect(g.candidates == groups.filter { $0.state == .candidate }, "\(label)")
            #expect(g.counts.values.reduce(0, +) == groups.count, "\(label)")

            // G6：同名（小写）下支持的文件不是正好两个，不产生分组
            for group in groups {
                #expect(c.files.filter { Self.bucket($0.url) == Self.bucket(group.shown.url) }.count == 2, "\(label)")
            }

            // G7：一个附带文件最多属于一段视频；只归列表里单独的一项视频；开关关着不归
            var owners: [URL: Int] = [:]
            for file in c.files {
                let list = g.companions(ofVideo: file.url)
                if !list.isEmpty {
                    #expect(c.settings.companions && file.kind == .video && !g.isHidden(file.url), "\(label)")
                    #expect(["mp4", "mov"].contains(file.url.pathExtension.lowercased()), "\(label)")
                }
                for url in list { owners[url, default: 0] += 1 }
            }
            #expect(owners.values.allSatisfy { $0 == 1 }, "\(label)")
        }
    }
}
