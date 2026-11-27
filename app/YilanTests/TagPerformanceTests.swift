import Foundation
import Testing
@testable import Yilan

// 1000 个文件的文件夹：读标签会不会拖慢缩略图出现（spec TG1-01、技术方案 5.1）。
// 平时不跑（要几十秒）：TEST_RUNNER_YILAN_PERF=1 scripts/run-tests.sh -only-testing:YilanTests/TagPerformanceTests
// 素材：公开样例 IMG_2034.jpg 的 1000 个 APFS 克隆（各自独立的文件，扩展属性互不影响；不用硬链接），
// 其中一半现场写上 1–3 个标签（测试夹具）。结果写到 /tmp/yilan-tag-perf.txt

private let perfEnabled = ProcessInfo.processInfo.environment["YILAN_PERF"] != nil

@Suite("访达标签：1000 个文件的性能", .serialized, .enabled(if: perfEnabled))
struct TagPerformanceTests {
    static func makeFolder(count: Int = 1000, tagged: Bool) throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yilan-perf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let source = MetaFixtures.sample.appendingPathComponent("IMG_2034.jpg")
        let colors = ["红色\n6", "橙色\n7", "黄色\n5", "绿色\n2", "蓝色\n4", "紫色\n3", "灰色\n1", "代码"]
        for i in 0..<count {
            let url = dir.appendingPathComponent(String(format: "IMG_%04d.jpg", i))
            try FileManager.default.copyItem(at: source, to: url)   // APFS 上是克隆：独立的文件
            if tagged, i % 2 == 0 {
                let n = i % 3 + 1
                try writeTagAttribute(url, entries: (0..<n).map { colors[(i / 2 + $0) % colors.count] })
            }
        }
        return dir
    }

    static func median(_ xs: [Double]) -> Double { xs.sorted()[xs.count / 2] }
    static func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }

    /// 第一屏的缩略图（图标视图默认一屏约 40 张）全部生成出来要多久。不写磁盘缓存，每次都真的生成
    static func firstScreen(_ items: [MediaItem]) async -> Double {
        let clock = ContinuousClock()
        let start = clock.now
        await withTaskGroup(of: Void.self) { group in
            for item in items.prefix(40) { group.addTask { _ = await ThumbnailGenerator.generate(item) } }
        }
        return ms(clock.now - start)
    }

    @Test("打开 → 第一屏缩略图出现：读标签和不读标签对比；标签全部读完要多久")
    @MainActor
    func compare() async throws {
        let plain = try Self.makeFolder(tagged: false)
        let tagged = try Self.makeFolder(tagged: true)
        defer {
            try? FileManager.default.removeItem(at: plain)
            try? FileManager.default.removeItem(at: tagged)
        }
        let clock = ContinuousClock()
        var scanPlain: [Double] = [], scanTagged: [Double] = []
        var thumbsOff: [Double] = [], thumbsOn: [Double] = []
        var tagsAll: [Double] = []
        var modelTags: [Double] = []
        for round in 0..<5 {
            // 扫描
            var t = clock.now
            let itemsPlain = try FolderScanner.scan(folder: plain)
            scanPlain.append(Self.ms(clock.now - t))
            t = clock.now
            let itemsTagged = try FolderScanner.scan(folder: tagged)
            scanTagged.append(Self.ms(clock.now - t))
            #expect(itemsPlain.count == 1000 && itemsTagged.count == 1000)

            // 第一屏缩略图：不读标签 / 同时在后台读标签（和模型一样每 64 个一批）。两种轮流先跑，免得系统文件缓存偏向后跑的一种
            let urls = itemsTagged.map(\.url)
            func withTagReading() async -> (Double, Double) {
                let reading = Task.detached(priority: .utility) { () -> (Double, Int) in
                    let c = ContinuousClock()
                    let s = c.now
                    var start = 0
                    var withTags = 0
                    while start < urls.count {
                        let chunk = Array(urls[start..<min(start + 64, urls.count)])
                        withTags += FinderTags.readChunk(chunk).filter { !($0.1 ?? []).isEmpty }.count
                        start += chunk.count
                    }
                    return (TagPerformanceTests.ms(c.now - s), withTags)
                }
                let thumbs = await Self.firstScreen(itemsTagged)
                let (read, withTags) = await reading.value
                #expect(withTags == 500)
                return (thumbs, read)
            }
            if round % 2 == 0 {
                thumbsOff.append(await Self.firstScreen(itemsTagged))
                let (a, b) = await withTagReading()
                thumbsOn.append(a); tagsAll.append(b)
            } else {
                let (a, b) = await withTagReading()
                thumbsOn.append(a); tagsAll.append(b)
                thumbsOff.append(await Self.firstScreen(itemsTagged))
            }

            // 模型：apply → 标签全部读完
            let m = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
            t = clock.now
            m.apply(FolderScanner.Result(folder: tagged, items: itemsTagged, initialIndex: 0,
                                         sidecars: SidecarIndex.scan(folder: tagged, media: itemsTagged)))
            _ = await T5.waitFor { m.tagsLoaded }
            modelTags.append(Self.ms(clock.now - t))
            #expect(m.tags.values.filter { !$0.isEmpty }.count == 500)
        }
        func line(_ name: String, _ xs: [Double]) -> String {
            String(format: "%@：中位数 %.1f ms，最慢 %.1f ms，全部 %@", name, Self.median(xs), xs.max() ?? 0,
                   xs.map { String(format: "%.1f", $0) }.joined(separator: " / "))
        }
        let report = [
            "1000 个文件（500 个带 1–3 个标签），各量 5 次",
            line("扫描（没有标签的文件夹）", scanPlain),
            line("扫描（有标签的文件夹）", scanTagged),
            line("第一屏 40 张缩略图，不读标签", thumbsOff),
            line("第一屏 40 张缩略图，同时在后台读标签", thumbsOn),
            line("1000 个文件的标签全部读完（后台，每批 64）", tagsAll),
            line("模型：打开文件夹 → 标签全部读完", modelTags),
        ].joined(separator: "\n")
        print("TAG-PERF\n" + report)
        try report.write(to: URL(fileURLWithPath: "/tmp/yilan-tag-perf.txt"), atomically: true, encoding: .utf8)
    }
}
