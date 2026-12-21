import Foundation
import Testing
@testable import Yilan

// 打不开的视频，出错卡片的标题不再写“图片”（UI-T24a，0.8 发布前样本测试发现）

@Suite("出错卡片标题：图片和视频分开")
struct ErrorCardTitleTests {
    private func localized(_ key: String, _ lang: String) throws -> String {
        let bundle = try #require(Bundle.main.path(forResource: lang, ofType: "lproj").flatMap(Bundle.init(path:)))
        return bundle.localizedString(forKey: key, value: nil, table: nil)
    }

    @Test("UI-T24、UI-T24a：图片写“无法打开这张图片”，视频写“无法播放这个视频”")
    func titleByKind() throws {
        #expect(ErrorCard.title(isVideo: false) == String(localized: "无法打开这张图片"))
        #expect(ErrorCard.title(isVideo: true) == String(localized: "无法播放这个视频"))
        #expect(ErrorCard.title(isVideo: true) != ErrorCard.title(isVideo: false))
        #expect(try localized("无法播放这个视频", "en") == "Unable to play video")
        #expect(try localized("无法打开这张图片", "en") == "Unable to open image")
    }

    @Test("视频打不开时卡片按视频出标题")
    func videoCardUsesVideoTitle() {
        let failure = DecodeFailure(reason: String(localized: "这个视频无法播放。"), detail: "", kind: .unplayable)
        let card = ErrorCard(name: "坏.mp4", failure: failure, isVideo: true, hasNext: false, onReveal: {}, onNext: {})
        #expect(card.isVideo)
        #expect(card.message == String(localized: "这个视频无法播放。"))
    }
}
