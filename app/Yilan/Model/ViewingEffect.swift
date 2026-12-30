import Foundation
import CoreGraphics

extension BrowserModel {
    /// F、⇧F 或快门打开专注大图时先看原图。用户在专注状态下明确选了效果，
    /// 就在当前窗口里应用它，不切换布局。放映期间单独使用本次放映的效果。
    var presentedViewingEffect: ViewingEffect {
        guard !showsFinishedMovie, slideshow != nil || zoomState?.isFit != false else { return .plain }
        return slideshow != nil || stageMode == .normal ? viewingEffect : (focusedEffect ?? .plain)
    }

    /// 正在看一览导出的特效短片。它的画面里已经有画框，再套一层就成了框中框。
    var showsFinishedMovie: Bool {
        current?.kind == .video && video.item == current && video.hasBuiltInEffect
    }

    var activeEffectImage: CGImage? {
        guard usesPrintStage else { return nil }
        if current?.kind == .video {
            // 视频层就绪前先垫同一项的海报。上一段的最后一帧不能当成这一段的海报。
            guard displayedItem == current else { return nil }
            return displayed?.image ?? placeholder
        }
        return effectImage
    }

    /// 邻片进入中央时大图可能还在解码，保留已经在场的图片和机身。
    /// 实况和动图继续使用原舞台。视频由原播放器驱动，只有当前展位接入视频层。
    var usesPrintStage: Bool {
        guard presentedViewingEffect != .plain, !isGrid, let current,
              failure == nil, !livePhotoPlaying else { return false }
        if current.kind == .video { return true }
        if displayedItem == stageItem, let displayed { return !displayed.isAnimated }
        return current.format != .gif
    }

    /// 放映条和看图菜单共用。切换只改变画面所在的位置，不调用 prepare、seek 或 play。
    func chooseViewingEffect(_ effect: ViewingEffect) {
        guard !isGrid, let current else { return }
        viewingEffect = effect
        if slideshow == nil {
            focusedEffect = stageMode == .normal || effect == .plain ? nil : effect
        }
        if showsFinishedMovie {
            guard effect != .plain else { return }
            showToast(symbol: effect.symbol, text: effect.title,
                      detail: String(localized: "这段短片的画面里已经有特效，按原片播放"), duration: 2.5)
        } else if current.kind == .video {
            if effect != .plain, slideshow == nil, zoomState?.isFit == false { zoom(.fit) }
        } else if displayedItem == stageItem && displayed?.isAnimated == true {
            showToast(symbol: effect.symbol, text: effect.title,
                      detail: String(localized: "照片特效不会改变动图播放"), duration: 2.5)
        } else if effect != .plain, slideshow == nil {
            if livePhotoPlaying { stopLivePhoto() }
            clearZoomCarry()
            zoom(.fit)
        }
    }

    /// 已经在铺满或全屏时，快门只收起机身。普通窗口进入铺满，退出后仍回到同一张相机视图。
    func focusCameraPhoto() {
        guard slideshow == nil, presentedViewingEffect == .camera, usesPrintStage else { return }
        focusedEffect = nil
        if stageMode == .normal { toggleFillWindow() }
    }

    /// 底片按本轮实际顺序排列。只在范围或顺序改变时重建，暂停、计时和普通翻片不重排。
    var visibleStripItems: [MediaItem] {
        guard let show = slideshow, show.deck != nil || show.queue != nil else { return items }
        if let cached = slideshowRuntime.stripCache { return cached }
        let indexed = Dictionary(uniqueKeysWithValues: items.map { ($0.url, $0) })
        let order = show.deck.map { $0.played + $0.remaining } ?? show.queue ?? []
        let result = order.compactMap { indexed[$0] }
        slideshowRuntime.stripCache = result
        return result
    }

    /// 用媒体身份驱动相纸换位。两张循环时同一张会在两侧出现，副本需要独立身份。
    struct PrintSlot: Identifiable {
        struct ID: Hashable {
            let url: URL
            let duplicate: Bool
        }
        let item: MediaItem
        let side: Int
        let id: ID
    }

    var effectPrints: [PrintSlot] {
        guard let current else { return [] }
        let left = effectNeighbor(-1)
        let right = effectNeighbor(1)
        return [left, current, right].enumerated().compactMap { index, value in
            guard let item = value else { return nil }
            let duplicate = left == right && index == (browseDirection > 0 ? 0 : 2)
            return PrintSlot(item: item, side: index - 1, id: .init(url: item.url, duplicate: duplicate))
        }
    }

    /// 走廊沿真实播放顺序向前后各延伸两个展位。短队列中每张照片只出现一次，
    /// 两张时依次固定在左、右，反向切换沿原轨迹返回。
    var suspendedPrints: [PrintSlot] {
        guard let current else { return [] }
        let count = visibleStripItems.count
        let sides = count == 2 ? [0, slideshowPosition == 1 ? 1 : -1] : [0, -1, 1, -2, 2]
        var used = Set<URL>()
        return sides.compactMap { step in
            guard let item = step == 0 ? current : effectNeighbor(step),
                  used.insert(item.url).inserted else { return nil }
            return PrintSlot(item: item, side: step, id: .init(url: item.url, duplicate: false))
        }
    }

    /// 选片后大图异步解码。相邻片已有同版本预览时先在原位置接续，避免拆掉整座特效舞台。
    var effectImage: CGImage? {
        guard let item = stageItem else { return nil }
        if displayedItem == item, let displayed {
            return displayed.frames.count <= 1 ? displayed.image : nil
        }
        guard item == current, item.format == .standard || item.format == .raw else { return nil }
        return ThumbnailStore.large.cached(item)?.image ?? ThumbnailStore.shared.cached(item)?.image
    }

    func effectNeighbor(_ step: Int) -> MediaItem? {
        guard let index = currentIndex else { return nil }
        let strip = visibleStripItems
        let position: Int
        let wraps: Bool
        if let show = slideshow {
            position = slideshowPosition - 1
            guard strip.indices.contains(position), strip[position].url == current?.url else { return nil }
            // 随机时下一轮在实际换片时才洗牌，不提前消费随机数或显示错误的预览。
            wraps = show.deck == nil && settings.slideshowLoop
        } else {
            position = index
            wraps = settings.wrapAround
        }
        guard let target = Navigation.target(from: position, delta: step, count: strip.count, wrap: wraps) else { return nil }
        return strip[target]
    }
}


/// 手动浏览和放映共用一份特效选择。视频始终走原播放器。
enum ViewingEffect: Int, CaseIterable, Identifiable, Sendable {
    case hall, paper, camera, plain, projector
    static let menuOrder: [Self] = [.plain, .hall, .paper, .camera, .projector]
    var id: Int { rawValue }
    var symbol: String {
        switch self {
        case .hall: "rectangle.split.3x1"
        case .paper: "photo.artframe"
        case .camera: "camera"
        case .plain: "photo"
        case .projector: "film"
        }
    }
    var title: String {
        switch self {
        case .hall: String(localized: "环幕")
        case .paper: String(localized: "悬影")
        case .camera: String(localized: "相机")
        case .plain: String(localized: "无特效")
        case .projector: String(localized: "放映机")
        }
    }
}
