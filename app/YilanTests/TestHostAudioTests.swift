import AVFoundation
import Foundation
import Testing
@testable import Yilan

// 跑测试时播放不出声（负责人 2026-12-07：测试时电脑里有声音）：测试宿主里播放器的每个 AVPlayerItem 都挂了音量 0 的混音，
// 带音轨的测试素材的音轨编号都落在混音覆盖的范围里；播放器自己的 isMuted / volume 不受影响
@Suite("测试宿主里播放静音")
struct TestHostAudioTests {
    @Test("测试里认得出是测试宿主；混音把带音轨素材的每条音轨都压到 0")
    @MainActor
    func silenced() async throws {
        #expect(TestHostAudio.silent)
        for name in ["river.mp4", "IMG_2036.mov"] {
            let url = MetaFixtures.sample.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let item = AVPlayerItem(url: url)
            TestHostAudio.silence(item)
            let mix = try #require(item.audioMix)
            let tracks = try await item.asset.loadTracks(withMediaType: .audio)
            for track in tracks {
                let parameters = try #require(mix.inputParameters.first { $0.trackID == track.trackID }, "\(name) 的音轨 \(track.trackID) 没被静音")
                var volume: Float = 1
                #expect(parameters.getVolumeRamp(for: .zero, startVolume: &volume, endVolume: nil, timeRange: nil))
                #expect(volume == 0)
            }
        }
    }

    @Test("播放器的静音、音量照常跟着设置（不靠 isMuted 静音）")
    @MainActor
    func controllerStateUnchanged() {
        let video = VideoPlayerController(loopAtEnd: { false }, autoplay: { false })
        #expect(!video.isMuted && video.volume == 1)
    }
}
