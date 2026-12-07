import Foundation
import Testing
@testable import Yilan

// 玻璃悬停提示（v0.7 阶段 5 设计稿对照，负责人 2026-12-07 定）：小漏斗、实况标记、临时看 RAW 三处
// 不再用系统 .help，统一用 GlassTip（设计稿 421、422、442、457）；信息面板评星组的顺序和 0 星文案（445、446）

private func en(_ key: String, _ args: CVarArg...) throws -> String {
    let bundle = try #require(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
    let format = bundle.localizedString(forKey: key, value: nil, table: nil)
    return String(format: format, locale: Locale(identifier: "en"), arguments: args)
}

@Suite("玻璃悬停提示：位置")
struct GlassTipPlacementTests {
    private let window = CGSize(width: 1280, height: 800)
    private let tip = CGSize(width: 150, height: 26)

    @Test("在控件下方 8；左对齐、右对齐、居中")
    func belowAndAligned() {
        let anchor = CGRect(x: 200, y: 100, width: 60, height: 26)
        #expect(GlassTipPlacement.frame(anchor: anchor, size: tip, container: window, alignment: .leading)
                == CGRect(x: 200, y: 134, width: 150, height: 26))
        #expect(GlassTipPlacement.frame(anchor: anchor, size: tip, container: window, alignment: .trailing)
                == CGRect(x: 110, y: 134, width: 150, height: 26))
        #expect(GlassTipPlacement.frame(anchor: anchor, size: tip, container: window, alignment: .center)
                == CGRect(x: 155, y: 134, width: 150, height: 26))
    }

    @Test("不出窗口边：左右往里挪，离边至少 8；最窄窗口（640）里放得下")
    func staysInsideWindow() {
        let narrow = CGSize(width: 640, height: 440)
        // 右缘对齐但控件贴着左边：挪到 8
        let left = GlassTipPlacement.frame(anchor: CGRect(x: 2, y: 100, width: 20, height: 20), size: tip,
                                           container: narrow, alignment: .trailing)
        #expect(left.minX == 8)
        // 左缘对齐但控件贴着右边：右边留 8
        let right = GlassTipPlacement.frame(anchor: CGRect(x: 620, y: 100, width: 20, height: 20), size: tip,
                                            container: narrow, alignment: .leading)
        #expect(right.maxX == 632)
        // 比窗口还宽的提示：收窄到窗口宽减两边 8
        let wide = GlassTipPlacement.frame(anchor: CGRect(x: 100, y: 100, width: 20, height: 20),
                                           size: CGSize(width: 900, height: 26), container: narrow, alignment: .leading)
        #expect(wide.minX == 8 && wide.width == 624)
    }

    @Test("下面放不下（贴着窗口底）：放到控件上方 8")
    func flipsAbove() {
        let anchor = CGRect(x: 300, y: 770, width: 80, height: 20)
        let f = GlassTipPlacement.frame(anchor: anchor, size: tip, container: window, alignment: .trailing)
        #expect(f.minY == 770 - 8 - 26 && f.maxX == 380)
    }
}

@Suite("玻璃悬停提示：文字")
@MainActor
struct GlassTipTextTests {
    @Test("读屏念整句：标题 + 灰色部分")
    func spoken() {
        #expect(GlassTipContent(title: "播放实况", detail: "2.8 秒").spoken == "播放实况 2.8 秒")
        #expect(GlassTipContent(title: "回到 JPEG").spoken == "回到 JPEG")
    }

    @Test("FL-97、FL-98、设计稿 422：漏斗提示前面「只看…的」，后面灰色数量；在按它筛选时只有「取消按…筛选」")
    func funnelTip() throws {
        let lens = BrowserModel.funnelTip(.lens, band: nil, state: .available(count: 16))
        #expect(lens.title == String(localized: "只看这支镜头拍的"))
        #expect(lens.detail == String(localized: "funnel.count \(16)"))
        let focal = BrowserModel.funnelTip(.focal, band: .normal, state: .available(count: 9))
        #expect(focal.title == FocalBand.normal.funnelTitle && focal.detail != nil)
        let active = BrowserModel.funnelTip(.focal, band: .normal, state: .active)
        #expect(active == GlassTipContent(title: String(localized: "取消按焦距筛选")))
        // 读屏念的整句和原来的 .help 一样
        for facet in CaptureFacet.allCases {
            for state in [FunnelState.available(count: 18), .active] {
                #expect(BrowserModel.funnelTip(facet, band: .tele, state: state).spoken
                        == BrowserModel.funnelHelp(facet, band: .tele, state: state))
            }
        }
        // 中文「16 张」，英文只写数字（设计稿 422 的中英文表）
        #expect(try en("funnel.count %lld", 16) == "16")
        let zh = try #require(Bundle.main.path(forResource: "zh-Hans", ofType: "lproj").flatMap(Bundle.init(path:)))
        #expect(String(format: zh.localizedString(forKey: "funnel.count %lld", value: nil, table: nil), 16) == "16 张")
    }

    @Test("PR-61、设计稿 442：实况标记提示「播放实况」+ 灰色时长；时长没读到时只有「播放实况」")
    func liveTip() {
        let enLocale = Locale(identifier: "en_US")
        let tip = LiveBadgeText.tip(duration: 2.8, locale: enLocale)
        #expect(tip.title == String(localized: "播放实况"))
        #expect(tip.detail == PairFormatting.seconds(2.8, locale: enLocale))
        #expect(tip.spoken == LiveBadgeText.help(duration: 2.8, locale: enLocale))
        #expect(LiveBadgeText.tip(duration: nil) == GlassTipContent(title: String(localized: "播放实况")))
    }
}

@Suite("玻璃悬停提示：三处都用它")
struct GlassTipUsageTests {
    private func source(_ path: String) throws -> String {
        let file = try #require(try T5.sources().first { $0.path == path })
        return file.lines.joined(separator: "\n")
    }

    /// 从 `start` 那一行起、到下一个顶层声明之前的一段
    private func block(_ text: String, from start: String) throws -> String {
        let range = try #require(text.range(of: start))
        let rest = text[range.lowerBound...]
        let end = rest.dropFirst(start.count).range(of: "\n}\n")?.upperBound ?? rest.endIndex
        return String(rest[..<end])
    }

    @Test("小漏斗、实况标记、「RAW + JPEG」段和「正在看 RAW」小标：用玻璃提示，不再用系统 .help；提示层挂在 RootView 上")
    func sitesUseGlassTip() throws {
        let info = try source("Views/InfoPanel.swift")
        let funnel = try block(info, from: "private struct FunnelButton")
        #expect(funnel.contains(".glassTip(funnel.tip") && !funnel.contains(".help("))

        let pair = try source("Views/PairViews.swift")
        let badge = try block(pair, from: "struct LivePhotoStageBadge")
        #expect(badge.contains(".glassTip(LiveBadgeText.tip") && !badge.contains(".help("))

        let dock = try source("Views/ThumbnailDock.swift")
        let chip = try block(dock, from: "struct PeekChip")
        #expect(chip.contains(".glassTip(") && !chip.contains(".help("))
        #expect(dock.contains(".glassTip(GlassTipContent(title: peek.formatHelp)") && !dock.contains(".help(peek.formatHelp)"))
        // 信息行里只用来量宽度的那份副本不出提示（否则悬停时出两个）
        #expect(dock.contains(".glassTipsSuppressed()"))

        #expect(try source("Views/RootView.swift").contains(".glassTipLayer()"))
    }
}

@Suite("信息面板评星组（设计稿 445、446）")
struct InfoPanelRatingOrderTests {
    @Test("星级说明紧贴星星下面，0.6 的「保存位置」在最下面；没有说明时只有星星和保存位置")
    func order() {
        #expect(InfoPanel.ratingParts(hasNote: true) == [.stars, .note, .location])
        #expect(InfoPanel.ratingParts(hasNote: false) == [.stars, .location])
    }

    @Test("星级说明有一个是 0 星时写「未评星」（英文 is not rated）")
    func zeroStarEnglish() throws {
        #expect(try en("RAW 是 %lld 星，%@ 未评星，显示较高的。下次改星级时两个文件写成一样。", 3, "JPEG")
                == "The RAW has 3 stars and the JPEG is not rated. The higher rating is shown. Both files will match the next time you change it.")
        #expect(try en("RAW 是 %lld 星，%@ 未评星，显示较高的。下次改星级时两个文件写成一样。", 1, "HEIF")
                .hasPrefix("The RAW has 1 star and the HEIF is not rated."))
        #expect(try en("RAW 未评星，%@ 是 %lld 星，显示较高的。下次改星级时两个文件写成一样。", "JPEG", 4)
                == "The RAW is not rated and the JPEG has 4 stars. The higher rating is shown. Both files will match the next time you change it.")
        #expect(try en("RAW 未评星，%@ 是 %lld 星，显示较高的。下次改星级时两个文件写成一样。", "HEIF", 1)
                .hasPrefix("The RAW is not rated and the HEIF has 1 star."))
    }
}
