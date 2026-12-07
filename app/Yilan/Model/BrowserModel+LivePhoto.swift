import SwiftUI

/// 实况照片的「实况」标记和播放（v0.7 C13，PR2，spec PR-60 至 PR-72；技术方案第四部分 3.18）。
/// 只有一个入口：点大图左上角的标记（PR-66：空格、自动播放、悬停都不播）。只读那段小视频，不碰文件
extension BrowserModel {
    /// 大图上画不画「实况」标记：大图视图、不在幻灯片和编辑里、当前是合成的实况照片（PR-60、PR-71、SL-57）
    var showsLiveBadge: Bool {
        !isGrid && slideshow == nil && edit == nil && failure == nil && liveVideo != nil
    }

    /// 当前这一项的那段小视频（不是实况照片时 nil）
    var liveVideo: MediaItem? {
        guard let current, let group = grouping.group(for: current), group.kind == .livePhoto else { return nil }
        return group.other
    }

    /// 实况正在播（A 的 handleVideoKey 据此放行 M，PR-68）
    var livePhotoPlaying: Bool { livePlayer.playing != nil }

    /// 点标记：没在播就从头播一遍，正在播就立即停下（PR-62、PR-64）
    func toggleLivePhoto() {
        if livePhotoPlaying {
            stopLivePhoto()
            return
        }
        guard showsLiveBadge, let video = liveVideo else { return }
        let player = livePlayer
        Task { @MainActor in
            do {
                try await player.play(video.url, in: stageView, muted: self.video.isMuted, volume: self.video.volume)
            } catch {
                // 读不出、播不了：画面保持照片，深色警告条 4 秒（PR-72）
                guard self.liveVideo?.url == video.url else { return }
                self.showToast(symbol: "exclamationmark.triangle",
                               text: String(localized: "无法播放实况：\(video.name) 读不出来",
                                            comment: "警告条：实况照片的小视频播不了（PR-72）；%@ 是视频文件名"),
                               tone: .warning, solid: true, duration: 4)
            }
        }
    }

    /// 停下实况，回到照片。切图、进编辑、切到图标视图、换文件夹、改开关时调（PR-65）；
    /// 开始幻灯片（B9）、开始临时查看 RAW（C17）做出来时也要调
    func stopLivePhoto() {
        livePlayer.stop()
    }

    /// 大图区建好时接上：照片的显示区域交给播放器（标记按它摆）
    func attachLiveStage(_ view: ImageStageView) {
        let player = livePlayer
        view.onImageFrame = { [weak player] frame in
            // 布局过程中回调，推迟到下一轮再改状态
            DispatchQueue.main.async { player?.photoFrame = frame }
        }
    }
}

/// 「实况」标记放在哪（PR-60、PR-70）：照片显示区域的左上角各进 12；照片放大后左上角移出了可见区域时，
/// 停在可见区域（大图区去掉顶部按钮那一条）的左上角各进 12，不跟着照片跑出去
enum LiveBadgeGeometry {
    static let inset: CGFloat = 12

    static func origin(photo: CGRect, visible: CGRect) -> CGPoint {
        CGPoint(x: max(photo.minX, visible.minX) + inset, y: max(photo.minY, visible.minY) + inset)
    }
}
