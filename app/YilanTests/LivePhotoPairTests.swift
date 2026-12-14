import AppKit
import AVFoundation
import Foundation
import Testing
@testable import Yilan

// v0.7 C13：实况照片的「实况」标记和播放（spec PR-60 至 PR-72，技术方案第四部分 3.18）。
// 素材在测试里现造（LivePhotoFixtures）：仓库里公开授权的 HEIC 和 MOV，写入同一个实况标记，先确认系统和一览都认得

/// 打开一个有实况照片的临时文件夹（真文件、真读取），等后台验明
@MainActor
private func liveModel(extra: [String] = [], seconds: Double = 1.5) async throws -> (BrowserModel, URL, LivePhotoFixtures.Pair) {
    let folder = try CaptureFixtures.folder()
    let pair = try await LivePhotoFixtures.make(in: folder, seconds: seconds)
    for name in extra {
        try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent(name), to: folder.appendingPathComponent(name))
    }
    let m = BrowserModel(settings: pairSettings(raw: false, live: true), recents: RecentFolders(defaults: T5.suite().defaults))
    m.captureMemo = CaptureMemo()
    let items = try FolderScanner.scan(folder: folder)
    let start = try #require(items.firstIndex { $0.name == pair.photo.lastPathComponent })
    m.apply(FolderScanner.Result(folder: folder, items: items, initialIndex: start))
    #expect(await T5.waitFor { m.captureComplete })
    #expect(await T5.waitFor { m.grouping.group(for: m.current!)?.state == .verified })
    return (m, folder, pair)
}

@MainActor
private func waitUntilPlaying(_ m: BrowserModel, sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
    let ok = await T5.waitFor { m.livePlayer.player?.timeControlStatus == .playing || m.livePlayer.elapsed > 0 }
    if !ok {
        // 起不来时把现场写进失败信息
        let p = m.livePlayer
        let state: String = "没起播：toast=\(String(describing: m.toast?.text)) playing=\(String(describing: p.playing)) elapsed=\(p.elapsed) "
            + "rate=\(String(describing: p.player?.rate)) status=\(String(describing: p.player?.currentItem?.status.rawValue)) "
            + "wait=\(String(describing: p.player?.reasonForWaitingToPlay?.rawValue)) badge=\(m.showsLiveBadge)"
        Issue.record(Comment(rawValue: state), sourceLocation: sourceLocation)
    }
    return ok
}

@Suite("实况照片：标记和播放（C13）", .serialized)
@MainActor
struct LivePhotoPairTests {
    @Test("素材：现造的一对系统认得（PHLivePhoto）、一览读得出同一个标记并验明；标记不同的系统和一览都不认")
    func fixtureRecognized() async throws {
        let folder = try CaptureFixtures.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pair = try await LivePhotoFixtures.make(in: folder)
        #expect(await LivePhotoFixtures.systemAccepts(pair.photo, pair.video))
        let photo = try MetaFixtures.item(pair.photo), video = try MetaFixtures.item(pair.video)
        #expect(await CaptureReader.read(photo).livePhotoID == pair.id)
        #expect(await CaptureReader.read(video).livePhotoID == pair.id)
        let group = ItemGroup(kind: .livePhoto, shown: photo, other: video, state: .candidate)
        #expect(await PairVerifier.verifyNow(group) == true)

        // 碰巧同名：视频的标记是别的
        let odd = try await LivePhotoFixtures.make(in: folder, name: "IMG_9002", videoID: UUID().uuidString)
        #expect(await LivePhotoFixtures.systemAccepts(odd.photo, odd.video) == false)
        let oddGroup = ItemGroup(kind: .livePhoto, shown: try MetaFixtures.item(odd.photo), other: try MetaFixtures.item(odd.video),
                                 state: .candidate)
        #expect(await PairVerifier.verifyNow(oddGroup) == false)
    }

    @Test("PR-60、PR-62：打开文件夹合成一项、有标记；点一下从头播放，放完自动回到照片；文件一个字节都不变")
    func playsOnceAndReturns() async throws {
        let (m, folder, pair) = try await liveModel(seconds: 1.0)
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try T5.snapshot(folder)
        #expect(m.items.map(\.name) == [pair.photo.lastPathComponent])
        #expect(m.showsLiveBadge && m.liveVideo?.name == pair.video.lastPathComponent && !m.livePhotoPlaying)
        m.toggleLivePhoto()
        #expect(await T5.waitFor { m.livePhotoPlaying } && m.livePlayer.playing?.lastPathComponent == pair.video.lastPathComponent)
        #expect(await waitUntilPlaying(m))
        #expect(m.livePlayer.duration.map { abs($0 - 1.0) < 0.2 } == true)
        #expect(await T5.waitFor { !m.livePhotoPlaying })
        #expect(m.livePlayer.player == nil && m.livePlayer.elapsed == 0)
        #expect(m.current?.name == pair.photo.lastPathComponent && m.toast == nil)
        #expect(try T5.snapshot(folder) == before)
    }

    @Test("PR-64、PR-65：播放中再点一下停下；切到别的文件、切到图标视图、关掉开关时停下")
    func stops() async throws {
        let (m, folder, _) = try await liveModel(extra: ["aurora.jpg"], seconds: 3)
        defer { try? FileManager.default.removeItem(at: folder) }
        m.toggleLivePhoto()
        #expect(await waitUntilPlaying(m))
        m.toggleLivePhoto()
        #expect(!m.livePhotoPlaying && m.livePlayer.player == nil)

        let photoIndex = try #require(m.currentIndex)
        m.toggleLivePhoto()
        #expect(await waitUntilPlaying(m))
        m.select(m.items.firstIndex { $0.name == "aurora.jpg" })
        #expect(!m.livePhotoPlaying && !m.showsLiveBadge)

        m.select(photoIndex)
        m.toggleLivePhoto()
        #expect(await waitUntilPlaying(m))
        m.setViewMode(.grid)
        #expect(!m.livePhotoPlaying && !m.showsLiveBadge)
        m.setViewMode(.gallery)

        m.toggleLivePhoto()
        #expect(await waitUntilPlaying(m))
        m.settings.pairLivePhoto = false
        m.pairingSettingsChanged()
        #expect(!m.livePhotoPlaying && !m.showsLiveBadge)
    }

    @Test("PR-65：进入编辑时停下；编辑中没有标记")
    func stopsOnEdit() async throws {
        let (m, folder, _) = try await liveModel(seconds: 3)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await T5.waitFor { m.displayed != nil })
        try #require(m.canEditCurrent)
        m.toggleLivePhoto()
        #expect(await waitUntilPlaying(m))
        m.enterEdit()
        #expect(m.edit != nil && !m.livePhotoPlaying && !m.showsLiveBadge)
        m.cancelEdit()
    }

    @Test("SL-57、SL-58：开始幻灯片时正在播的实况停下；放映中没有标记，退出后标记回来")
    func stopsOnSlideshow() async throws {
        let (m, folder, _) = try await liveModel(seconds: 3)
        defer { try? FileManager.default.removeItem(at: folder) }
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.toggleLivePhoto()
        #expect(await waitUntilPlaying(m))
        m.toggleSlideshow()
        #expect(m.slideshow != nil && !m.livePhotoPlaying && m.livePlayer.player == nil && !m.showsLiveBadge)
        // 放映中点标记也不播（没有标记可点）
        m.toggleLivePhoto()
        #expect(!m.livePhotoPlaying)
        m.stopSlideshow()
        #expect(m.slideshow == nil && m.showsLiveBadge)
    }

    @Test("PR-68：声音跟着视频的静音和音量；播放中 M 照常开关静音；没在播时 M 不被放行")
    func followsMute() async throws {
        let (m, folder, _) = try await liveModel(seconds: 3)
        defer { try? FileManager.default.removeItem(at: folder) }
        let m_ = KeyChord(.code(46))
        let mute = Keymap.Match(action: .videoMute, via: .key(0))
        // 没在播：当前是照片，M 不归视频这一层管
        #expect(!m.handleVideoKey(m_, match: mute, isRepeat: false))
        m.video.volume = 0.4
        m.video.setMuted(true)
        m.toggleLivePhoto()
        #expect(await waitUntilPlaying(m))
        let player = try #require(m.livePlayer.player)
        #expect(player.isMuted && abs(player.volume - 0.4) < 0.001)
        // 按 M：调的是 video.toggleMute()，实况的跟着变；不叫出控制条之外的东西
        #expect(m.handleKey(try T5.key(46, "m")))
        #expect(!m.video.isMuted)
        #expect(await T5.waitFor { !player.isMuted })
        m.video.volume = 0.7
        #expect(await T5.waitFor { abs(player.volume - 0.7) < 0.001 })
        m.toggleLivePhoto()
        // 停下之后不再跟：改静音不影响已经拿掉的播放器
        m.video.setMuted(true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(!player.isMuted)
        m.video.setMuted(false)
    }

    @Test("PR-66：空格不播放实况；没有别的入口")
    func spaceDoesNotPlay() async throws {
        let (m, folder, _) = try await liveModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = m.handleKey(try T5.key(49, " "))
        try await Task.sleep(for: .milliseconds(200))
        #expect(!m.livePhotoPlaying && m.livePlayer.player == nil)
    }

    @Test("PR-72：小视频读不出来：画面保持照片、深色警告条写明文件名，4 秒")
    func unreadable() async throws {
        let (m, folder, pair) = try await liveModel()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(repeating: 7, count: 4096).write(to: pair.video)
        m.toggleLivePhoto()
        #expect(await T5.waitFor { m.toast != nil })
        let toast = try #require(m.toast)
        #expect(toast.text == String(localized: "无法播放实况：\(pair.video.lastPathComponent) 读不出来"))
        #expect(toast.tone == .warning && toast.solid)
        #expect(!m.livePhotoPlaying && m.livePlayer.player == nil && m.current?.name == pair.photo.lastPathComponent)
    }

    @Test("不是实况照片、开关关掉、图标视图：没有标记，点了也不播")
    func noBadge() async throws {
        let (m, folder, _) = try await liveModel(extra: ["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        m.select(m.items.firstIndex { $0.name == "aurora.jpg" })
        #expect(!m.showsLiveBadge && m.liveVideo == nil)
        m.toggleLivePhoto()
        #expect(!m.livePhotoPlaying)
    }

    @Test("PR-60、PR-70：标记在照片左上角各进 12；照片放大后左上角移出可见区域时停在可见区域的左上角")
    func geometry() {
        let visible = CGRect(x: 32, y: 64, width: 1216, height: 604)
        #expect(LiveBadgeGeometry.origin(photo: CGRect(x: 250, y: 158, width: 805, height: 604), visible: visible) == CGPoint(x: 262, y: 170))
        #expect(LiveBadgeGeometry.origin(photo: CGRect(x: -900, y: -500, width: 4000, height: 3000), visible: visible) == CGPoint(x: 44, y: 76))
        // 铺满：可见区域就是整个窗口
        #expect(LiveBadgeGeometry.origin(photo: CGRect(x: -10, y: 40, width: 1300, height: 700), visible: CGRect(x: 0, y: 0, width: 1280, height: 800))
                == CGPoint(x: 12, y: 52))
    }

    @Test("PR-61、PR-63：悬停提示带时长；播放中「已放 / 总长」，一位小数")
    func texts() {
        let en = Locale(identifier: "en_US")
        #expect(LiveBadgeText.progress(elapsed: 1.23, total: 2.8, locale: en) == "1.2 / 2.8")
        #expect(LiveBadgeText.progress(elapsed: 3.4, total: 2.8, locale: en) == "2.8 / 2.8")
        #expect(LiveBadgeText.progress(elapsed: 0.5, total: nil, locale: en) == "0.5")
        #expect(LiveBadgeText.help(duration: nil) == String(localized: "播放实况"))
        #expect(LiveBadgeText.help(duration: 2.8, locale: en) == "\(String(localized: "播放实况")) \(PairFormatting.seconds(2.8, locale: en))")
    }
}
