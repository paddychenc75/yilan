import Foundation
import Testing
@testable import Yilan

// v0.7 C2：一万个文件（5,000 对 RAW + JPEG）时分组、列表、按项显示的值要多久（技术方案第四部分第 6 节）。
// 全在内存里，不碰磁盘，每次都跑。数字写到 /tmp/yilan-pair-perf.txt。
// 目标「合计不超过 15 毫秒」是对优化过的正式包说的；scripts/run-tests.sh 跑的是未优化的调试构建（慢 2–3 倍），
// 这里只挡明显的退化（100 毫秒）。正式包的数字用 -O 单独编译同一段代码量（C2 时约 14.5–15 毫秒）

@Suite("同名文件合成：一万个文件的性能", .serialized)
@MainActor
struct PairPerformanceTests {
    static func ms(_ d: Duration) -> Double { Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15 }
    static func median(_ xs: [Double]) -> Double { xs.sorted()[xs.count / 2] }

    /// 5,000 个名字，各一个 .JPG 和一个 .NEF，按名称排好（和扫描结果一样）
    static func files() -> [MediaItem] {
        let dir = URL(fileURLWithPath: "/tmp/yilan-pair-perf/DCIM")
        var result: [MediaItem] = []
        for i in 0..<5_000 {
            for ext in ["JPG", "NEF"] {
                let url = dir.appendingPathComponent(String(format: "DSC_%05d.%@", i, ext))
                result.append(MediaItem(url: url, format: SupportedFormats.format(forExtension: ext)!, fileSize: 1_000 + Int64(i),
                                        modificationDate: Date(timeIntervalSince1970: 1_000_000 + Double(i))))
            }
        }
        return FolderScanner.naturalSorted(result)
    }

    @Test("开关打开：make + visible + 三个 display* 合计；开关全关：一万项 replaceFiles 一次")
    func tenThousand() throws {
        let files = Self.files()
        #expect(files.count == 10_000)
        let on = PairingSettings(rawPlusJPEG: true, livePhoto: true, companions: true)
        let ratings = Dictionary(uniqueKeysWithValues: files.enumerated().map { ($1.url, $0 % 6) })
        let tags: [URL: [FinderTag]] = Dictionary(uniqueKeysWithValues: files.enumerated().filter { $0.offset % 5 == 0 }
            .map { ($1.url, [FinderTag(name: "标签\($0 % 3)")]) })
        let protected = Set(files.enumerated().filter { $0.offset % 20 == 0 }.map(\.element.url))
        _ = FinderTag(name: "预热").key   // 标签名字表第一次用时要读系统字符串表，不算在内

        let clock = ContinuousClock()
        var makeVisible: [Double] = [], display: [Double] = [], total: [Double] = []
        for _ in 0..<7 {
            let t0 = clock.now
            let grouping = FileGrouping.make(files: files, companionNames: [], settings: on, verified: [], rejected: [])
            let visible = grouping.visible(files)
            let t1 = clock.now
            let r = ListDisplay.ratings(ratings, grouping: grouping)
            let g = ListDisplay.tags(tags, grouping: grouping)
            let p = ListDisplay.protected(protected, grouping: grouping)
            let t2 = clock.now
            #expect(visible.count == 5_000 && grouping.groups.count == 5_000)
            #expect(r.count == 10_000 && !g.isEmpty && !p.isEmpty)
            makeVisible.append(Self.ms(t1 - t0))
            display.append(Self.ms(t2 - t1))
            total.append(Self.ms(t2 - t0))
        }

        // 开关全关（阶段 1 的实际情况）：一万项的文件夹里删掉一个文件，重新生成列表一次
        let model = BrowserModel(settings: T5.settings(), recents: RecentFolders(defaults: T5.suite().defaults))
        model.apply(FolderScanner.Result(folder: files[0].url.deletingLastPathComponent(), items: files, initialIndex: 0,
                                         sidecars: .empty))
        var replaceOff: [Double] = []
        for i in 0..<7 {
            let next = model.allFiles.filter { $0.url != files[100 + i].url }
            let t0 = clock.now
            model.replaceFiles(next, showing: model.current)
            replaceOff.append(Self.ms(clock.now - t0))
        }
        #expect(model.allItems.count == 10_000 - 7 && model.grouping.isEmpty)

        let report = String(format: """
            一万个文件（5,000 对 RAW + JPEG），7 次取中位数（毫秒）
            开关打开：make + visible %.2f；三个 display* %.2f；合计 %.2f（调试构建；正式包目标 ≤ 15）
            开关全关：replaceFiles 一次 %.2f
            """, Self.median(makeVisible), Self.median(display), Self.median(total), Self.median(replaceOff))
        try? report.write(toFile: "/tmp/yilan-pair-perf.txt", atomically: true, encoding: .utf8)
        print(report)
        #expect(Self.median(total) < 100, "\(report)")
    }
}
