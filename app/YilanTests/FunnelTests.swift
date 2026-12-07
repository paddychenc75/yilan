import Foundation
import Testing
@testable import Yilan

// 信息面板的小漏斗（v0.7 B13，FL11、FL16；技术方案第三部分 3.2.9、第 7 节）

@Suite("信息面板的小漏斗（B13）", .serialized)
@MainActor
struct FunnelTests {
    /// a、b、c 同一天同一台相机；d 另一天另一台；e 是视频
    private let records: [String: CaptureRecord] = [
        "a.jpg": cfRecord(camera: "Sony α7 IV", lens: "FE 24-70mm F2.8 GM II", focal: 42, day: 20_000),
        "b.jpg": cfRecord(camera: "Sony α7 IV", lens: "FE 24-70mm F2.8 GM II", focal: 300, day: 20_000),
        "c.jpg": cfRecord(camera: "Sony α7 IV", lens: "FE 70-200mm F4", focal: 50, day: 20_000),
        "d.jpg": cfRecord(camera: "Canon EOS R6", lens: "RF 50mm F1.8", focal: 50, day: 20_001),
        "e.mov": cfRecord(camera: "iPhone 15 Pro", day: 20_001),
    ]

    private func model(_ names: [String] = ["a.jpg", "b.jpg", "c.jpg", "d.jpg", "e.mov"],
                       records: [String: CaptureRecord]? = nil,
                       reader: NamedCaptureReader? = nil) async throws -> (BrowserModel, URL) {
        let dir = try CaptureFixtures.folder()
        let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        m.captureScheduler = CaptureScheduler(reader: (reader ?? NamedCaptureReader(records ?? self.records)).reader)
        m.captureMemo = CaptureMemo()
        let items = names.map { name -> MediaItem in
            let url = dir.appendingPathComponent(name)
            return MediaItem(url: url, format: SupportedFormats.format(forExtension: url.pathExtension)!, fileSize: 1,
                             modificationDate: Date(timeIntervalSince1970: 1_000))
        }
        m.apply(FolderScanner.Result(folder: dir, items: items, initialIndex: 0))
        #expect(await T5.waitFor { m.captureComplete })
        return (m, dir)
    }

    private func show(_ m: BrowserModel, _ name: String) throws {
        m.select(try #require(m.items.firstIndex { $0.name == name }))
    }

    @Test("FL-92 至 FL-94、FL-97：四项都有漏斗，数量是点了之后剩下的；点镜头的漏斗 = 面板里只勾它")
    func lensFunnelEqualsPanel() async throws {
        let (m, dir) = try await model()
        defer { try? FileManager.default.removeItem(at: dir) }
        try show(m, "a.jpg")
        let funnels = m.funnels
        #expect(Set(funnels.keys) == [.day, .camera, .lens, .focal])
        #expect(funnels[.day]?.state == .available(count: 3))
        #expect(funnels[.camera]?.state == .available(count: 3))
        #expect(funnels[.lens]?.state == .available(count: 2))
        #expect(funnels[.focal]?.state == .available(count: 3))   // 42、50、50 都是标准
        #expect(funnels[.lens]?.help == String(localized: "funnel.help \(String(localized: "只看这支镜头拍的")) \(2)"))
        let shown = try #require(m.current)
        m.toggleFunnel(.lens)
        #expect(m.items.map(\.name) == ["a.jpg", "b.jpg"])
        #expect(m.current == shown)   // FL-95：停在这一张
        let viaFunnel = m.chosenFilter
        // 在面板里只勾这支镜头：条件和结果完全一样
        m.clearBrowseFilter()
        try show(m, "a.jpg")
        m.toggleCaptureValue(.lens("FE 24-70mm F2.8 GM II"))
        #expect(m.chosenFilter == viaFunnel)
        #expect(m.items.map(\.name) == ["a.jpg", "b.jpg"])
    }

    @Test("设计稿 421、422：漏斗的玻璃提示——前面「只看…的」、后面灰色的剩下数量；常亮时只有「取消按…筛选」")
    func glassTips() async throws {
        let (m, dir) = try await model()
        defer { try? FileManager.default.removeItem(at: dir) }
        try show(m, "a.jpg")
        let lens = try #require(m.funnels[.lens]?.tip)
        #expect(lens == GlassTipContent(title: String(localized: "只看这支镜头拍的"), detail: String(localized: "funnel.count \(2)")))
        #expect(m.funnels[.focal]?.tip.title == FocalBand.normal.funnelTitle)
        #expect(m.funnels[.day]?.tip.detail == String(localized: "funnel.count \(3)"))
        m.toggleFunnel(.lens)
        #expect(m.funnels[.lens]?.tip == GlassTipContent(title: String(localized: "取消按镜头筛选")))
    }

    @Test("FL-96：分区只选了这一张的值时常亮，再点清空这个分区；别的分区不动")
    func activeTogglesOff() async throws {
        let (m, dir) = try await model()
        defer { try? FileManager.default.removeItem(at: dir) }
        try show(m, "c.jpg")
        m.toggleCaptureValue(.band(.normal))
        #expect(m.items.map(\.name) == ["a.jpg", "c.jpg", "d.jpg"])
        #expect(m.funnels[.focal]?.state == .active)
        #expect(m.funnels[.focal]?.help == String(localized: "取消按焦距筛选"))
        // 点相机：其他分区（焦段）不动，只看这台相机
        m.toggleFunnel(.camera)
        #expect(m.items.map(\.name) == ["a.jpg", "c.jpg"])
        #expect(m.chosenFilter.focal.bands == [.normal])
        #expect(m.funnels[.camera]?.state == .active)
        m.toggleFunnel(.focal)
        #expect(!m.chosenFilter.focal.isActive)
        #expect(m.items.map(\.name) == ["a.jpg", "b.jpg", "c.jpg"])
        #expect(m.current?.name == "c.jpg")
        // 选了两个值：不算常亮，点了换成这一个
        m.toggleFunnel(.camera)
        m.toggleCaptureValue(.day(20_000))
        m.toggleCaptureValue(.day(20_001))
        #expect(m.funnels[.day]?.state == .available(count: 3))
        m.toggleFunnel(.day)
        #expect(m.chosenFilter.captureDay.days == [20_000])
    }

    @Test("FL-99、FL-100：分区不出现时没有漏斗；按它筛选时分区保留，漏斗也在；视频下没有镜头、焦距（FL-102）")
    func hiddenWhenPartitionHidden() async throws {
        // 只有一台相机、一支镜头
        let one: [String: CaptureRecord] = [
            "a.jpg": cfRecord(camera: "Sony α7 IV", lens: "FE 24-70mm", focal: 42, day: 20_000),
            "b.jpg": cfRecord(camera: "Sony α7 IV", lens: "FE 24-70mm", focal: 300, day: 20_001),
        ]
        let (m, dir) = try await model(["a.jpg", "b.jpg"], records: one)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(Set(m.funnels.keys) == [.day, .focal])
        m.toggleFunnel(.day)
        #expect(m.items.count == 1)
        // 结果里只剩一天，但正在按它筛选：分区保留，漏斗也在、可以点掉
        #expect(m.funnels[.day]?.state == .active)
        m.toggleFunnel(.day)
        #expect(m.items.count == 2)

        let (v, vdir) = try await model()
        defer { try? FileManager.default.removeItem(at: vdir) }
        try show(v, "e.mov")
        #expect(Set(v.funnels.keys) == [.day, .camera])
        v.setFilter(.videos)
        // 只有一段视频：视频下各分区都只有一种值，都不出现
        #expect(v.funnels.isEmpty)
    }

    @Test("FL-101：拍摄信息没读完时没有漏斗；FL-102：没有这一项信息就没有漏斗")
    func notBeforeCaptureComplete() async throws {
        let (m, dir) = try await model(["a.jpg", "b.jpg", "x.jpg"],
                                       records: ["a.jpg": records["a.jpg"]!, "b.jpg": records["d.jpg"]!])
        defer { try? FileManager.default.removeItem(at: dir) }
        try show(m, "x.jpg")
        #expect(m.funnels.isEmpty)   // 这张什么都没有
        try show(m, "a.jpg")
        #expect(!m.funnels.isEmpty)
        m.captureComplete = false
        #expect(m.funnels.isEmpty)
    }

    @Test("FL-98：焦距的提示写焦段名和范围")
    func focalTooltip() {
        let cases: [(FocalBand, String)] = [(.ultraWide, "只看超广角 24 mm 以下的"), (.wide, "只看广角 24–35 mm 的"),
                                            (.normal, "只看标准 35–70 mm 的"), (.tele, "只看中长焦 70–200 mm 的"),
                                            (.superTele, "只看长焦 200 mm 以上的")]
        for (band, title) in cases {
            #expect(band.funnelTitle == String(localized: String.LocalizationValue(title)))
            #expect(BrowserModel.funnelHelp(.focal, band: band, state: .available(count: 9))
                    == String(localized: "funnel.help \(band.funnelTitle) \(9)"))
        }
    }

    @Test("FL-92、FL-93：信息面板的拍摄时间、相机、镜头三行和焦距格带上分区；光圈、快门、ISO 没有")
    func contentFacets() {
        var meta = MediaMetadata(url: URL(fileURLWithPath: "/tmp/a.jpg"), kind: .image, formatName: "JPEG", fileSize: 1)
        meta.capture = .init(date: "2026-10-12 15:18", camera: "Sony α7 IV", lens: "FE 24-70mm", fNumber: 5.6,
                             exposureTime: 1.0 / 250, iso: 200, focalLength: 42)
        let content = InfoContent.make(meta)
        #expect(content.captureTop.map(\.facet) == [.day, .camera, .lens])
        #expect(content.tiles.map(\.facet) == [nil, nil, nil, .focal])
    }
}
