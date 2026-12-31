import AVFoundation
import SwiftUI

extension BrowserModel {
    /// 仅当前展位拥有活动画面。换片中的旧机身、侧片和镜面倒影只使用各自的海报。
    func effectVideoLayer(for url: URL?) -> AVPlayerLayer? {
        guard let current, current.kind == .video, current.url == url,
              video.item == current, displayedItem == current, usesPrintStage else { return nil }
        return video.layer
    }

    /// 取景窗必须声明自己的效果。退出中的旧视图也可能收到本轮更新，
    /// 不能让它继承新效果的身份，取走并在拆除时一起移除正在播放的图层。
    func effectVideoOwner(for url: URL?, in effect: ViewingEffect) -> EffectVideoOwner? {
        guard presentedViewingEffect == effect, effectVideoLayer(for: url) != nil else { return nil }
        return EffectVideoOwner(self)
    }
}

extension EffectPhoto {
    /// 取景窗中的实际画面。大播放键和点按都用它，避免把留白或相机拨盘算作视频。
    func videoRect(in area: CGRect, effect: ViewingEffect) -> CGRect? {
        let gate: CGRect
        switch effect {
        case .camera:
            let k = CameraMechanism.scale(in: area.size)
            let screen = CameraMechanism.screen
            gate = CGRect(x: area.midX + (screen.minX - CameraMechanism.body.midX) * k,
                          y: area.midY + (screen.minY - CameraMechanism.body.midY) * k,
                          width: screen.width * k, height: screen.height * k)
        case .projector:
            let size = ProjectorLayout(size: area.size).gate
            gate = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                          width: size.width, height: size.height)
        case .hall:
            let size = HallLayout(size: area.size).frame
            gate = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
                          width: size.width, height: size.height)
        case .paper:
            let layout = SuspendedLayout(size: area.size)
            gate = layout.photoRect.offsetBy(dx: area.midX - layout.frame.width / 2,
                                             dy: area.midY - layout.frame.height / 2)
        case .plain: return nil
        }
        let fit = printSize(gate.size)
        return CGRect(x: gate.midX - fit.width / 2, y: gate.midY - fit.height / 2,
                      width: fit.width, height: fit.height)
    }
}

/// 切换时 SwiftUI 可能在拆除旧视图之前再调一次 updateNSView。
/// 旧取景窗不能从原片或另一个效果拿走唯一的视频层。
struct EffectVideoOwner: Sendable {
    private weak var model: BrowserModel?
    private let url: URL?
    private let effect: ViewingEffect

    @MainActor init(_ model: BrowserModel) {
        self.model = model
        url = model.current?.url
        effect = model.presentedViewingEffect
    }

    @MainActor var currentLayer: AVPlayerLayer? {
        guard let model, model.presentedViewingEffect == effect else { return nil }
        return model.effectVideoLayer(for: url)
    }

    @MainActor func accepts(_ layer: AVPlayerLayer) -> Bool { currentLayer === layer }
}

/// AVPlayerLayer 原位迁移，保持同一个 AVPlayerItem 和声音。由 AppKit 原图舞台处理鼠标与滚轮。
struct EffectVideo: NSViewRepresentable {
    let owner: EffectVideoOwner
    let rotation: Int

    func makeNSView(context: Context) -> EffectVideoHost { EffectVideoHost(frame: .zero) }

    func updateNSView(_ view: EffectVideoHost, context: Context) {
        guard let playerLayer = owner.currentLayer else {
            view.detach()
            return
        }
        view.mount(playerLayer, rotation: rotation)
    }

    static func dismantleNSView(_ view: EffectVideoHost, coordinator: ()) { view.detach() }
}

final class EffectVideoHost: NSView {
    private weak var hosted: AVPlayerLayer?
    private var rotation = 0

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func mount(_ video: AVPlayerLayer, rotation turns: Int) {
        if !wantsLayer { wantsLayer = true }
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if hosted !== video || video.superlayer !== layer {
            detach()
            layer.masksToBounds = true
            video.removeFromSuperlayer()
            layer.addSublayer(video)
            hosted = video
            // 原片放大、旋转或进出铺满时可能还在做隐式动画，不能带到取景窗。
            for key in ["bounds", "position", "transform", "cornerRadius"] { video.removeAnimation(forKey: key) }
            video.cornerRadius = 0
        }
        rotation = turns
        place()
        CATransaction.commit()
    }

    /// SwiftUI 可能先挂上新展位、再回收上一个。旧视图只能拆自己仍持有的图层。
    func detach() {
        if let hosted, hosted.superlayer === layer { hosted.removeFromSuperlayer() }
        hosted = nil
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place()
        CATransaction.commit()
    }

    private func place() {
        guard let hosted, hosted.superlayer === layer else { return }
        let swap = !rotation.isMultiple(of: 2)
        hosted.bounds = CGRect(origin: .zero, size: swap ? CGSize(width: bounds.height, height: bounds.width) : bounds.size)
        hosted.position = CGPoint(x: bounds.midX, y: bounds.midY)
        hosted.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(rotation) * .pi / 2))
    }
}
