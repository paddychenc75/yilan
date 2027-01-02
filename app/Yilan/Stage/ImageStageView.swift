import AppKit
import QuartzCore
import SwiftUI

/// 大图区（AppKit 实现）：适应窗口、缩放、拖动、滚轮切换、GIF 动画、切换时淡入淡出
final class ImageStageView: NSView {
    struct Content {
        let url: URL
        let image: CGImage
        /// 原图像素尺寸（缩放比例以它为准）
        let pixelSize: CGSize
        let frames: [CGImage]
        let frameDurations: [Double]
        /// 是否允许“适应窗口”时放大到超过原始像素（矢量图、占位缩略图可以）
        let allowsUpscale: Bool
        /// 同一个文件换了更清晰的版本（RAW 预览 → 完整解码、屏幕尺寸 → 原始分辨率）
        let identity: ObjectIdentifier
        /// 换画面时可以套用带过来的比例和位置（保持放大 ZM、临时查看 RAW 的 PR-233）：静态照片是；视频、动图、
        /// 还不知道原图尺寸的占位缩略图不是（ZM-10、ZM-11、ZM-27）
        var keepsZoom = false
    }

    /// 换图之前模型来问：这一张现在的缩放状态（ZM-01、ZM-32）
    enum ZoomSnapshot: Equatable {
        /// 视频、动图、出错卡片、没有内容：不改模型里记着的
        case notApplicable
        case fit
        case zoomed(ZoomCarry)
    }

    var reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    var onNavigate: ((Int) -> Void)?
    /// 滚轮分流（v0.7 TW1、TW-26）：监听最先问它，返回 true 表示已处理（缩略图栏、控制条上），这里不再管
    var onWheel: ((NSEvent) -> Bool)?
    var onZoomChanged: ((ZoomState?) -> Void)?
    var onNeedsFullResolution: (() -> Void)?
    /// 所在屏幕的长边物理像素变了（换了屏幕、缩放比例变了），参数是新的像素数
    var onDisplayChanged: ((Int) -> Void)?

    /// 适应窗口时图片可以占用的区域（距窗口四边）
    var fitInsets = NSEdgeInsets(top: 64, left: 32, bottom: 132, right: 32) {
        didSet {
            guard !NSEdgeInsetsEqual(oldValue, fitInsets) else { return }
            // 信息面板开关、进出铺满时图片和四周一起动（设计稿：0.25 秒，VX-83、VX-84、VX-90）。
            // 放大着的时候不做动画，直接重排（放大的位置不动，只是可拖动的范围变了）
            let animated = window != nil && scale == nil
            // 进出铺满时放大规则同时在变，用和侧栏、顶栏相同的曲线。其余（信息面板）照旧
            let staging = needsFitRelayout
            if animated, reducesMotion {
                // 减弱动态效果：不做位移，改成 0.2 秒的淡入淡出，不允许跳变（VX-86）
                crossFadeLayout()
            } else {
                layoutImage(animated: animated, duration: staging ? StageMotion.duration : 0.25,
                            timing: staging ? StageMotion.timing : nil)
            }
        }
    }

    /// 放大着时画面只画在哪块里（距视图四边，RootView.zoomClipInsets）：平时的布局里是照片区（画板 555、UI-138），
    /// 铺满、全屏、视频是 0（整个视图）。放大时能拖到哪也按它算：照片的每一条边最远拖到这块的对应边上，
    /// 不会有一圈拖不进看得见的地方（ZoomPan.clamp）
    var zoomClipInsets = NSEdgeInsets() {
        didSet {
            guard !NSEdgeInsetsEqual(oldValue, zoomClipInsets), scale != nil else { return }
            layoutImage(animated: false)
        }
    }

    /// 铺满、全屏时画面四边贴着窗口：不要圆角和阴影（设计稿 .photo.flat）。只记下来，跟着下一次布局一起变
    var flat = false
    /// 适应窗口时可以放大超过 100%，宽或高至少一边贴到画面区的边（铺满时的照片和视频、全屏时的视频，VX-22、VX-23、VX-94）。
    /// 平时的布局里照 0.6：位图不放大超过 100%。变了要重排；进出铺满时四边留白同时在变，跟着那一次带动画的布局一起走
    var upscalesToEdge = false {
        didSet { if oldValue != upscalesToEdge { needsFitRelayout = true } }
    }
    /// upscalesToEdge 变了、还没跟着哪一次布局重排过
    private var needsFitRelayout = false
    /// 用户能不能缩放：幻灯片里为假，双击、捏合、⌃ 滚轮都不缩放（SL-28）；模型发来的「适应窗口」照常
    var allowsZoom = true
    /// 有东西盖在窗口上接管滚轮（快捷键速查开着，KH-16）：窗口层面的滚轮监听不拿去换图、缩放、调进度，事件照常往下送
    var wheelBlocked = false

    /// 减弱动态效果时布局变化的淡入淡出时长（VX-86）
    static let reducedMotionFade: CFTimeInterval = 0.2

    /// 显示旋转：顺时针 90° 的倍数（只影响显示）
    var rotation = 0 {
        didSet {
            guard oldValue != rotation else { return }
            // 旋转后回到适应窗口（按 R 算用户动过缩放，ZM-06；换图带来的方向复位随后由 setContent 重新定）
            scale = nil
            userTouchedZoom = true
            layoutImage(animated: window != nil && animatesRotation)
        }
    }

    /// 换图的同时改方向时不播放转动动画
    var animatesRotation = true

    /// 切换视图的过渡图还盖在上面（spec V2-03）：画面先不显示，免得和飞过来的过渡图叠成两张
    var contentHidden = false {
        didSet {
            guard oldValue != contentHidden else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            container.opacity = contentHidden ? 0 : 1
            CATransaction.commit()
        }
    }

    /// 特效盖住时不放动图：动图在特效的取景窗里放，这里再放就是两份。离开特效从头放
    var pausesAnimation = false {
        didSet {
            guard oldValue != pausesAnimation else { return }
            if pausesAnimation { imageLayer.removeAnimation(forKey: "gif") }
            else if let content, content.frames.count > 1 { startGIF(content) }
        }
    }

    /// 这次要换上的内容和现在显示的不是同一张
    func isNewContent(_ new: Content?) -> Bool {
        content?.identity != new?.identity || content?.url != new?.url
    }

    private let container = CALayer()
    private let imageLayer = CALayer()
    /// 视频画面层（AVPlayerLayer），盖在第一帧静帧上面；还没出画面时透出下面的静帧
    private weak var mountedVideo: CALayer?
    private var videoLayer: CALayer? {
        guard mountedVideo?.superlayer === container else { return nil }
        return mountedVideo
    }
    /// 特效开启时，真实的视频层在取景窗内。原片舞台仍统一处理点击、拖动与滚轮。
    var effectVideoRect: CGRect?
    var pictureFrame: CGRect? { effectVideoRect ?? reportedFrame }
    /// 实况照片播放时的画面层（v0.7 C13，LivePhotoPlayer）：和视频那一层分开，盖在照片上、跟着照片摆
    private var liveLayer: CALayer?
    /// 照片在视图里的显示区域变了（左上角为原点）：「实况」标记贴着它摆（v0.7 PR-60、PR-70）。没有画面时 nil
    var onImageFrame: ((CGRect?) -> Void)? {
        didSet { onImageFrame?(reportedFrame) }
    }
    private var reportedFrame: CGRect?
    private var content: Content?
    /// 照片按屏幕物理像素计算，窗口换屏也保持用户选择的倍率。nil 表示适应窗口。
    private var scale: CGFloat?
    /// 只记手动定位的水平锚点，侧栏开合时即使一度被夹到边界，关上仍回到原处。
    private var zoomAnchorX: CGFloat?
    /// 放大时图片中心在视图里的位置
    private var zoomCenter: CGPoint = .zero
    private var reportedZoom: ZoomState?
    /// 换上这一张时带进来的比例和位置（0.7 ZM-32）：小图在这个比例下只能适应窗口时，不算用户回到了适应窗口
    private var carriedIn: ZoomCarry?
    /// 这一张上用户动过缩放（放大、缩小、⌘9、⌘0、Z、双击、捏合、缩放菜单、按 R）
    private var userTouchedZoom = false
    /// 这一张上用户拖过画面
    private var userPanned = false
    /// 测试用：每次布局记一笔是不是适应窗口（ZM-08：换图期间不出现适应窗口）
    var layoutLog: [Bool]?

    // 滚轮切换
    private var scrollAccumulator: CGFloat = 0
    private var scrollGestureFired = false
    private var lastWheelNavigation: TimeInterval = 0
    private var wheelMonitor: Any?
    private var screenObserver: NSObjectProtocol?
    private var lastSmoothEvent: TimeInterval = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.masksToBounds = true

        // 设计稿 .photo：圆角 4，阴影 0 18 60 黑 55%
        container.shadowColor = NSColor.black.cgColor
        container.shadowOpacity = 0.55
        container.shadowRadius = 30
        container.shadowOffset = CGSize(width: 0, height: 18)
        imageLayer.masksToBounds = true
        imageLayer.cornerRadius = 4
        imageLayer.contentsGravity = .resize
        imageLayer.minificationFilter = .trilinear
        imageLayer.magnificationFilter = .linear
        container.addSublayer(imageLayer)
        layer?.addSublayer(container)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        layoutImage(animated: false)
    }

    /// 画面上面盖着的控件（视频的大播放按钮、出错提示、左右箭头等）会把滚轮吃掉，
    /// 导致滚到视频或坏文件就卡住。这里在窗口层面接住滚轮：只要鼠标在画面区域里，
    /// 就交给本视图处理；缩略图条这种自己能滚动的区域除外。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
        wheelMonitor = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        guard let window else { return }
        // 窗口拖到另一块屏幕：两块屏幕缩放比例相同时不会触发 viewDidChangeBackingProperties，单独监听
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeScreenNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportDisplay() }
        }
        reportDisplay()
        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, !self.wheelBlocked, let window = self.window, event.window === window,
                  let content = window.contentView, let frameView = content.superview else { return event }
            guard self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
            // 缩略图栏上的鼠标滚轮、控制条上的滚轮：在缩放、切换之前分走（TW-09、TW-26）
            if self.onWheel?(event) == true { return nil }
            let hit = content.hitTest(frameView.convert(event.locationInWindow, from: nil))
            // 正常情况：事件本来就会送到这里
            if let hit, hit === self || hit.isDescendant(of: self) { return event }
            // 缩略图条等可滚动区域：让它自己滚
            if hit?.enclosingScrollView != nil { return event }
            self.scrollWheel(with: event)
            return nil
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layer?.contentsScale = backingScale
        layoutImage(animated: false)
        reportDisplay()
    }

    private func reportDisplay() {
        guard let screen = window?.screen else { return }
        let pixels = BrowserModel.maxPixel(for: screen)
        // 可能在视图更新过程中被调用，推迟到下一轮再改状态
        DispatchQueue.main.async { [weak self] in self?.onDisplayChanged?(pixels) }
    }

    private var backingScale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
    private var isVideoContent: Bool {
        guard let content else { return false }
        return SupportedFormats.videos.contains(content.url.pathExtension.lowercased())
    }

    /// 不挂在窗口上的视图使用自己的单位坐标。视频保持既有 AVPlayerLayer 的点坐标。
    private var pixelsPerPoint: CGFloat { isVideoContent ? 1 : (window?.backingScaleFactor ?? 1) }

    // MARK: - 内容

    /// fade 为 false 时直接换上，不交叉淡入（换图的同时方向也变了：淡出的旧图会按新方向画出来，看上去转了一下）
    /// carry：换了文件时按它定比例和位置（保持放大 ZM-02、ZM-04，临时查看 RAW 的 PR-233）；nil 时回到适应窗口
    /// fadeDuration：换了文件时淡入淡出多久；nil 照平时 0.18 秒（幻灯片自动换张给 0.3，SL-24）
    func setContent(_ new: Content?, fade allowsFade: Bool = true, carry: ZoomCarry? = nil, fadeDuration: CFTimeInterval? = nil) {
        let old = content
        guard old?.identity != new?.identity || old?.url != new?.url else { return }
        content = new
        if new == nil, reportedZoom != nil {
            reportedZoom = nil
            onZoomChanged?(nil)
        }
        let sameFile = old?.url == new?.url
        if !sameFile {
            zoomClickStartedHere = false
            scale = nil
            zoomAnchorX = nil
            userTouchedZoom = false
            userPanned = false
            carriedIn = nil
            if let new, new.keepsZoom, let carry { applyCarry(carry) }
        } else if old?.keepsZoom == true, new?.keepsZoom == false, !userTouchedZoom {
            // 按带过来的比例摆着、换上来的原来是动图：不放大（0.7 ZM-10）
            scale = nil
        }

        // 切换图片：交叉淡入 0.18s；同一文件换成更清晰的版本：0.3s
        if allowsFade, old != nil, new != nil, !reducesMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = sameFile ? 0.3 : fadeDuration ?? 0.18
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            imageLayer.add(fade, forKey: "fade")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.removeAnimation(forKey: "gif")
        imageLayer.contents = new?.image
        container.isHidden = new == nil
        if let new, new.frames.count > 1, !pausesAnimation { startGIF(new) }
        CATransaction.commit()
        if new == nil { reportFrame(nil) }
        layoutImage(animated: false)
        if let new { Perf.displayed(new.url) }
    }

    /// 按带进来的比例和位置摆新的一张（先不布局，setContent 末尾统一布局，中间不出现适应窗口）。
    /// 这个比例比新图能缩到的最小比例还小时，这一张按适应窗口显示，但记着的不丢（ZM-32）。
    /// 小图适应窗口时超过 100%：带进来 100% 就按 100% 居中显示，和前后几张同一个比例（v0.8.2）
    private func applyCarry(_ carry: ZoomCarry) {
        carriedIn = carry
        let fit = fitScale
        guard carry.scale > fit * 1.001 || (minScale < fit * 0.999 && carry.scale >= minScale * 0.999) else { return }
        let s = min(carry.scale, maxScale)
        let rotated = rotatedBaseSize
        scale = s
        zoomAnchorX = carry.anchor.x
        zoomCenter = ZoomGeometry.center(anchor: carry.anchor,
                                         imageSize: CGSize(width: rotated.width * s, height: rotated.height * s), in: fitArea)
    }

    /// 这一张现在的缩放状态（模型换图前来问，ZM-01、ZM-07、ZM-32）。位置现算，拖过、改过比例之后用的是改过的
    var zoomSnapshot: ZoomSnapshot {
        guard let c = content, c.keepsZoom else { return .notApplicable }
        // 带进来以后用户没动过：原样带给下一张。这一张上为了不露空白被拉回贴边、居中的位置不算数，
        // 不然横图之间夹一张竖图，位置会越带越偏（v0.8.2）
        if !userTouchedZoom, !userPanned, let carriedIn { return .zoomed(carriedIn) }
        if let scale {
            let rotated = rotatedBaseSize
            let size = CGSize(width: rotated.width * scale, height: rotated.height * scale)
            let frame = CGRect(x: zoomCenter.x - size.width / 2, y: zoomCenter.y - size.height / 2,
                               width: size.width, height: size.height)
            return .zoomed(ZoomCarry(scale: scale, anchor: ZoomGeometry.anchor(frame: frame, in: fitArea)))
        }
        return .fit
    }

    /// 挂上或取下视频画面层
    func setVideoLayer(_ layer: CALayer?) {
        guard layer !== videoLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoLayer?.removeFromSuperlayer()
        mountedVideo = layer
        if let layer {
            layer.removeFromSuperlayer()
            layer.masksToBounds = true
            layer.cornerRadius = imageLayer.cornerRadius
            // 特效取景窗自身负责旋转。回到原片后由 container 统一旋转。
            layer.setAffineTransform(.identity)
            layer.frame = imageLayer.frame
            container.addSublayer(layer)
        }
        CATransaction.commit()
    }

    /// 挂上或取下实况照片的画面层（v0.7 C13）：加在装图片的 container 里、盖在照片上，
    /// frame 等于照片图层，所以缩放、平移、临时旋转都跟着照片走（PR-62）
    func setLiveLayer(_ layer: CALayer?) {
        guard layer !== liveLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        liveLayer?.removeFromSuperlayer()
        liveLayer = layer
        if let layer {
            layer.masksToBounds = true
            layer.cornerRadius = imageLayer.cornerRadius
            layer.frame = imageLayer.frame
            container.addSublayer(layer)
        }
        CATransaction.commit()
    }

    private func reportFrame(_ frame: CGRect?) {
        guard frame != reportedFrame else { return }
        reportedFrame = frame
        onImageFrame?(frame)
    }

    private func startGIF(_ content: Content) {
        let total = content.frameDurations.reduce(0, +)
        guard total > 0 else { return }
        var times: [NSNumber] = []
        var t = 0.0
        for d in content.frameDurations {
            times.append(NSNumber(value: t / total))
            t += d
        }
        times.append(1)   // .discrete 要比帧数多一个，少了它最后一帧不显示（B19）
        let anim = CAKeyframeAnimation(keyPath: "contents")
        anim.values = content.frames
        anim.keyTimes = times
        anim.calculationMode = .discrete
        anim.duration = total
        anim.repeatCount = .infinity
        anim.isRemovedOnCompletion = false
        imageLayer.add(anim, forKey: "gif")
    }

    // MARK: - 布局

    private var fitArea: CGRect {
        CGRect(x: fitInsets.left, y: fitInsets.top,
               width: max(1, bounds.width - fitInsets.left - fitInsets.right),
               height: max(1, bounds.height - fitInsets.top - fitInsets.bottom))
    }

    /// 放大着时看得见的那块（zoomClipInsets 去掉四边）
    private var zoomClip: CGRect {
        CGRect(x: zoomClipInsets.left, y: zoomClipInsets.top,
               width: max(1, bounds.width - zoomClipInsets.left - zoomClipInsets.right),
               height: max(1, bounds.height - zoomClipInsets.top - zoomClipInsets.bottom))
    }

    /// 转 90° / 270° 时宽高互换
    private var isQuarterTurned: Bool { rotation % 2 != 0 }

    /// 100% 时照片在当前屏幕上的点尺寸
    private var baseSize: CGSize {
        guard let c = content else { return .zero }
        let density = pixelsPerPoint
        return CGSize(width: c.pixelSize.width / density, height: c.pixelSize.height / density)
    }

    private var rotatedBaseSize: CGSize {
        let size = baseSize
        return isQuarterTurned ? CGSize(width: size.height, height: size.width) : size
    }

    /// 适应窗口的比例。图片（allowsUpscale）比照片区小时也放大到占满（v0.8.2，以前位图最多 100%）；视频平时最多 100%，铺满、全屏时贴边
    private var fitScale: CGFloat {
        let size = rotatedBaseSize
        guard let c = content, size.width > 0, size.height > 0 else { return 1 }
        let area = fitArea
        let s = min(area.width / size.width, area.height / size.height)
        return c.allowsUpscale || upscalesToEdge ? s : min(s, 1)
    }

    /// 能缩到多小：一般是适应窗口；小图适应窗口时超过 100%，可以再缩回 100%（v0.8.2）
    private var minScale: CGFloat {
        let fit = fitScale
        return content?.allowsUpscale == true ? min(fit, 1) : fit
    }

    /// upscalesToEdge 变了、这一轮又没有别的布局（四边留白没变、也没换图）：直接重排一次
    func flushFitRelayout() {
        guard needsFitRelayout else { return }
        needsFitRelayout = false
        layoutImage(animated: false)
    }

    private var currentScale: CGFloat { scale ?? fitScale }

    /// 减弱动态效果时的布局变化：整块画面（含视频层）0.2 秒交叉淡入淡出，不移动（VX-86）
    private func crossFadeLayout() {
        if let layer, content != nil {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = Self.reducedMotionFade
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(fade, forKey: "reducedMotionLayout")
        }
        layoutImage(animated: false)
    }

    /// 布局动画会动到的属性（隐式动画的键就是属性名）
    private static let layoutKeys = ["bounds", "position", "transform", "cornerRadius", "shadowOpacity", "shadowPath"]

    /// 上一次布局动画还没走完时，先停在屏幕上此刻的位置（VX-87：过渡中途再按一次 ⇧F，从当时的位置直接往回走）。
    /// 隐式动画默认从「上一次的目标值」出发，不先停下来会先跳到上一次的终点再往回走。
    /// 只拿掉布局的那几个动画，动图（gif）、换图的淡入（fade）不动
    private func freezeInFlightLayout() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [container, imageLayer, videoLayer, liveLayer].compactMap({ $0 }) {
            guard let keys = l.animationKeys(), keys.contains(where: Self.layoutKeys.contains),
                  let shown = l.presentation() else { continue }
            l.bounds = shown.bounds
            l.position = shown.position
            l.transform = shown.transform
            l.cornerRadius = shown.cornerRadius
            l.shadowOpacity = shown.shadowOpacity
            l.shadowPath = shown.shadowPath
            Self.layoutKeys.forEach { l.removeAnimation(forKey: $0) }
        }
        CATransaction.commit()
    }

    private func layoutImage(animated: Bool, duration: CFTimeInterval = 0.2, timing: CAMediaTimingFunction? = nil) {
        needsFitRelayout = false
        guard let c = content else { return }
        let s = currentScale
        let rotated = rotatedBaseSize
        // size：屏幕上占的区域（已旋转）；图层本身按未旋转的尺寸摆放，再整体转过去
        let size = CGSize(width: rotated.width * s, height: rotated.height * s)
        let base = baseSize
        let unrotated = CGSize(width: base.width * s, height: base.height * s)
        let area = fitArea
        var frame: CGRect
        if scale == nil {
            zoomAnchorX = nil
            frame = CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
        } else {
            // 放大时 container.frame 已经是旋转后的外框，zoomCenter 用它的中心
            if let zoomAnchorX { zoomCenter.x = area.midX + (0.5 - zoomAnchorX) * size.width }
            frame = CGRect(x: zoomCenter.x - size.width / 2, y: zoomCenter.y - size.height / 2, width: size.width, height: size.height)
            // 拖动、滚动、缩放、换上带过来的位置、改四边、拉窗口都走这里：按看得见的那块限制位置
            frame = ZoomPan.clamp(frame, clip: zoomClip, centerIn: area)
            zoomCenter = CGPoint(x: frame.midX, y: frame.midY)
            if zoomAnchorX == nil { zoomAnchorX = ZoomGeometry.anchor(frame: frame, in: area).x }
        }
        frame = frame.integral

        let animates = animated && !reducesMotion
        if animates { freezeInFlightLayout() }
        CATransaction.begin()
        if animates {
            CATransaction.setAnimationDuration(duration)
            CATransaction.setAnimationTimingFunction(timing ?? CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        let density = pixelsPerPoint
        let bounds = CGRect(origin: .zero, size: CGSize(width: (unrotated.width * density).rounded() / density,
                                                       height: (unrotated.height * density).rounded() / density))
        // bounds / position 不受 transform 影响，直接设置即可
        container.bounds = bounds
        container.position = CGPoint(x: frame.midX, y: frame.midY)
        // 视图是翻转坐标（y 向下），正角度即顺时针
        container.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(rotation) * .pi / 2))
        imageLayer.frame = container.bounds
        videoLayer?.frame = container.bounds
        liveLayer?.frame = container.bounds
        let isFit = scale == nil
        // 小图缩到 100%、四周留着空时，和适应窗口一样有圆角和阴影
        let rounded = s <= fitScale * 1.001 && !flat
        imageLayer.cornerRadius = rounded ? 4 : 0
        videoLayer?.cornerRadius = rounded ? 4 : 0
        liveLayer?.cornerRadius = rounded ? 4 : 0
        container.shadowOpacity = rounded ? 0.55 : 0
        container.shadowPath = CGPath(roundedRect: container.bounds, cornerWidth: 4, cornerHeight: 4, transform: nil)
        // 放大到每个像素 3 个物理像素以上时用最近邻，方便看清像素
        // 小图适应窗口放大上去的不算「看清像素」，照常平滑
        imageLayer.magnificationFilter = s * backingScale / density > 3 && !isFit ? .nearest : .linear
        imageLayer.contentsScale = backingScale
        CATransaction.commit()

        // 顶部缩放控件：适应窗口时也显示实际比例（spec E1-02）；最小是适应窗口（小图是 100%），最大 3200%（PD-02）
        reportFrame(frame)
        layoutLog?.append(isFit)
        let state = ZoomState(percent: max(1, Int((s * 100).rounded())), isFit: isFit,
                              canZoomIn: s < maxScale * 0.999, canZoomOut: s > minScale * 1.001,
                              fitPercent: window == nil ? nil : max(1, Int((fitScale * 100).rounded())))
        if state != reportedZoom {
            reportedZoom = state
            onZoomChanged?(state)
        }
        // 显示尺寸超过了解码尺寸，需要原始分辨率
        let shownPixels = unrotated.width * backingScale
        if !isFit, shownPixels > CGFloat(c.image.width) * 1.05 {
            DispatchQueue.main.async { [weak self] in self?.onNeedsFullResolution?() }
        }
    }

    // MARK: - 缩放

    private var maxScale: CGFloat { 32 }   // 最大 3200%

    private func zoom(to newScale: CGFloat, around point: CGPoint, animated: Bool, explicit: Bool = false) {
        guard content != nil else { return }
        userTouchedZoom = true
        let fit = fitScale
        // 0 = 回到适应窗口。小图可以缩到比适应窗口小，到 100% 为止
        let target = newScale == 0 ? fit : max(newScale, minScale)
        if !explicit && abs(target - fit) <= fit * 0.001 {
            scale = nil
            layoutImage(animated: animated)
            return
        }
        let s0 = currentScale
        let s1 = min(target, maxScale)
        let c0 = scale == nil ? CGPoint(x: container.frame.midX, y: container.frame.midY) : zoomCenter
        zoomAnchorX = nil
        zoomCenter = CGPoint(x: point.x + (c0.x - point.x) * s1 / s0, y: point.y + (c0.y - point.y) * s1 / s0)
        scale = s1
        layoutImage(animated: animated)
    }

    func apply(_ action: ZoomCommand.Action) {
        let center = CGPoint(x: fitArea.midX, y: fitArea.midY)
        switch action {
        case .fit: zoom(to: 0, around: center, animated: true)
        case .actualSize: zoom(to: 1, around: center, animated: true, explicit: !isVideoContent)
        case .percent200: zoom(to: 2, around: center, animated: true, explicit: !isVideoContent)
        case .zoomIn, .zoomOut:
            let increasing = action == .zoomIn
            let target = isVideoContent ? (increasing ? currentScale * 1.25 : currentScale / 1.25)
                : AppSettings.shared.photoZoomStep.target(scale: currentScale, fit: fitScale, increasing: increasing)
            zoom(to: target, around: center, animated: true)
        case .toggle: toggleZoom(at: center)
        }
    }

    private func toggleZoom(at point: CGPoint) {
        if scale == nil {
            // 适应窗口时正好（或差一点就）是 100%：换到 100% 看不出变化，放大到 200%
            zoom(to: (0.999...1.05).contains(fitScale) || content?.allowsUpscale != true && fitScale > 1 ? fitScale * 2 : 1,
                 around: point, animated: true)
        } else {
            zoom(to: 0, around: point, animated: true)
        }
    }

    // MARK: - 鼠标和触控板

    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // ⌃ 是主修饰键；⌘ 也保留，兼容老习惯
        let modifier = !event.modifierFlags.intersection([.control, .command]).isEmpty
        if AppSettings.shared.scrollShouldZoom(modifierPressed: modifier) {
            // 幻灯片里不缩放（SL-28）：按着 ⌃ 时什么都不做，没按（设置成滚轮缩放）时照常换张（SL-63）
            guard allowsZoom else {
                if !modifier { navigate(with: event) }
                return
            }
            // 缩放（默认是 ⌃ + 滚轮；设置里选了“缩放”时不按 ⌃ 也缩放）
            if event.hasPreciseScrollingDeltas || isVideoContent {
                let dy = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
                zoom(to: currentScale * exp(dy), around: point, animated: false)
            } else if event.scrollingDeltaY != 0 {
                let target = AppSettings.shared.photoZoomStep.target(scale: currentScale, fit: fitScale,
                                                                     increasing: event.scrollingDeltaY > 0)
                zoom(to: target, around: point, animated: false)
            }
            return
        }
        if scale != nil {
            // 放大状态：滚动 = 拖动查看
            let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 10
            pan(dx: event.scrollingDeltaX * k, dy: event.scrollingDeltaY * k)
            return
        }
        navigate(with: event)
    }

    /// 滚轮切换：鼠标滚轮每一格切一张；触控板一次手势只切一张，惯性部分忽略
    private func navigate(with event: NSEvent) {
        if !event.momentumPhase.isEmpty { return }
        let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        let now = ProcessInfo.processInfo.systemUptime
        if event.hasPreciseScrollingDeltas && event.phase.isEmpty {
            // “平滑滚动”鼠标（罗技等、或装了平滑滚动工具）：增量连续但没有手势开始/结束，
            // 按停顿分段：停 0.25 秒以上算新的一次；累计够 30 切一张，两次切换至少隔 0.25 秒
            if now - lastSmoothEvent > 0.25 { scrollAccumulator = 0 }
            lastSmoothEvent = now
            scrollAccumulator += delta
            guard abs(scrollAccumulator) > 30, now - lastWheelNavigation > 0.25 else { return }
            lastWheelNavigation = now
            onNavigate?(scrollAccumulator > 0 ? -1 : 1)
            scrollAccumulator = 0
        } else if event.hasPreciseScrollingDeltas {
            if event.phase.contains(.began) {
                scrollAccumulator = 0
                scrollGestureFired = false
            }
            guard !scrollGestureFired else { return }
            scrollAccumulator += delta
            if abs(scrollAccumulator) > 24 {
                scrollGestureFired = true
                onNavigate?(scrollAccumulator > 0 ? -1 : 1)
            }
        } else {
            guard delta != 0 else { return }
            guard now - lastWheelNavigation > 0.06 else { return }
            lastWheelNavigation = now
            onNavigate?(delta > 0 ? -1 : 1)   // 向上滚 = 上一张
        }
    }

    override func magnify(with event: NSEvent) {
        guard allowsZoom else { return }
        let point = convert(event.locationInWindow, from: nil)
        zoom(to: currentScale * (1 + event.magnification), around: point, animated: false)
    }

    override func smartMagnify(with event: NSEvent) {
        guard allowsZoom else { return }
        toggleZoom(at: convert(event.locationInWindow, from: nil))
    }

    /// 点在顶部标题栏区域（高度同设计稿标题栏）里：全屏时没有标题栏，不算
    private func isInTitleBarZone(_ event: NSEvent) -> Bool {
        guard let window, !window.styleMask.contains(.fullScreen),
              let content = window.contentView else { return false }
        return event.locationInWindow.y >= content.bounds.height - Theme.titleBarHeight
    }

    /// 双击标题栏：按系统设置（桌面与程序坞 › 连按窗口标题栏）缩放、填充、最小化窗口或什么都不做
    private func performTitleBarDoubleClick() {
        guard let window else { return }
        TitleBarDoubleClick.perform(on: window)
    }

    // AppKit 的连击计数跨视图延续。网格第一下已经打开大图，第二下可能落在视频留白。
    // 只有同一张大图上开始的双击才能切换缩放，不用延时拦截下一次独立点按。
    private var zoomClickStartedHere = false

    override func mouseDown(with event: NSEvent) {
        let continuesZoomClick = zoomClickStartedHere
        zoomClickStartedHere = false
        // 上一次按下如果开始了拖出去，系统的拖动接走了松开，这里收不到 mouseUp：先清掉
        clickDown = nil
        // 标题栏区域归窗口：双击缩放窗口、拖动移动窗口，不碰图片的缩放
        if isInTitleBarZone(event) {
            if event.clickCount == 2 { performTitleBarDoubleClick() }
            else if event.clickCount == 1 { window?.performDrag(with: event) }
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        // v0.8 VX16：按在视频画面上。单击要等松开时才知道是点按还是拖（UI-120）；
        // 双击的第二下不切换、也不缩放（UI-121）
        let onVideoPicture = onVideoClick != nil
            && StageClick.isOnVideoPicture(point, pictureFrame: pictureFrame, context: clickContext)
        if onVideoPicture {
            guard event.clickCount == 1 else { return }
            clickDown = event
            clickMoved = 0
        }
        if event.clickCount == 2 {
            if continuesZoomClick && allowsZoom { toggleZoom(at: point) }
            return
        }
        zoomClickStartedHere = event.clickCount == 1 && allowsZoom && !onVideoPicture
        // v0.8：适应窗口时按在照片上、移动超过 4 点 = 把这一张拖出去（DR-01 至 DR-03，尽量做）；按在照片外面照旧拖动窗口
        if scale == nil, event.clickCount == 1, onDragOut != nil, let frame = pictureFrame,
           frame.contains(point) {
            dragOutDown = event   // 真正开始在 mouseDragged 里
            return
        }
        // 视频画面上不拖窗口（要在松开时判断是不是点按）
        if onVideoPicture { return }
        // 适应窗口时拖动大图 = 拖动窗口
        if scale == nil, event.clickCount == 1 { window?.performDrag(with: event) }
    }

    /// 把照片拖出去（边栏的文件夹、访达）：BrowserModel.beginStageDrag。nil = 不能拖（没做 FT19、幻灯片里）
    var onDragOut: ((NSEvent, NSView) -> Void)?
    /// 按在照片上、还没移动够 4 点的那次按下
    private var dragOutDown: NSEvent?

    /// 单击视频画面切换播放 / 暂停（v0.8 VX16，UI-117）：BrowserModel.toggleVideoByClick。nil = 不切换（幻灯片里）
    var onVideoClick: (() -> Void)?
    /// 这次点按算不算切换要知道的：当前是不是能播的视频、在不在幻灯片里、是不是实况照片（UI-123）
    var clickContext = StageClick.Context()
    /// 按在视频画面上的那次单击；松开时判断算不算点按（UI-120）
    private var clickDown: NSEvent?
    /// 从按下起离按下位置最远移动过多少点
    private var clickMoved: CGFloat = 0

    override func mouseUp(with event: NSEvent) {
        dragOutDown = nil
        if let down = clickDown {
            clickDown = nil
            let point = convert(down.locationInWindow, from: nil)
            clickMoved = max(clickMoved, Self.distance(down, event))
            if StageClick.togglesVideo(at: point, pictureFrame: pictureFrame, moved: clickMoved,
                                       clickCount: event.clickCount, context: clickContext) {
                onVideoClick?()
            }
        }
        super.mouseUp(with: event)
    }

    private static func distance(_ a: NSEvent, _ b: NSEvent) -> CGFloat {
        hypot(b.locationInWindow.x - a.locationInWindow.x, b.locationInWindow.y - a.locationInWindow.y)
    }

    override func mouseDragged(with event: NSEvent) {
        if let down = clickDown { clickMoved = max(clickMoved, Self.distance(down, event)) }
        if let down = dragOutDown {
            let dx = event.locationInWindow.x - down.locationInWindow.x, dy = event.locationInWindow.y - down.locationInWindow.y
            guard dx * dx + dy * dy > 16 else { return }   // 移动超过 4 点才开始（DR-03）
            dragOutDown = nil
            if scale == nil { onDragOut?(down, self) }
            return
        }
        pan(dx: event.deltaX, dy: event.deltaY)
    }

    /// 放大时移动画面（滚动、拖动）；没放大时没有反应
    func pan(dx: CGFloat, dy: CGFloat) {
        guard scale != nil else { return }
        userPanned = true
        zoomCenter.x += dx
        zoomCenter.y += dy
        zoomAnchorX = nil
        layoutImage(animated: false)
    }

    override func resetCursorRects() {
        if scale != nil { addCursorRect(bounds, cursor: .openHand) }
    }
}

/// 单击视频画面播放 / 暂停的判定（v0.8 VX16，规格 UI-117 至 UI-123）：纯函数，方便单独测试
enum StageClick {
    /// 按下后移动超过这么多点就是拖（拖出去 DR-03、放大时移动画面），不算点按（UI-120）
    static let slop: CGFloat = 4

    /// 判定时要知道的当前状态（由 RootView 给）
    struct Context: Equatable {
        /// 当前是能播的视频（不是出错卡片）
        var isVideo = false
        /// 幻灯片在放
        var slideshow = false
        /// 当前是实况照片
        var livePhoto = false
    }

    /// 按下的位置是不是在会响应点按的视频画面上：视频 / 幻灯片 / 实况，位置在画面矩形里（UI-119、UI-123）。
    /// 盖在画面上的控件（控制条、翻页键、大圆钮、顶部栏）由 SwiftUI 先接走，点不到这里；标题栏那一段在 mouseDown 里先分走
    static func isOnVideoPicture(_ point: CGPoint, pictureFrame: CGRect?, context: Context) -> Bool {
        guard context.isVideo, !context.slideshow, !context.livePhoto else { return false }
        guard let frame = pictureFrame, frame.contains(point) else { return false }
        return true
    }

    /// 松开时：这次按下松开算不算一次点按，要切换播放 / 暂停。point 是按下的位置，moved 是按下后离按下位置最远移动过的距离。
    /// 移动超过 4 点是拖，不切换（UI-120）；双击的第二下、三连击的第三下不切换（UI-121）；画面外不切换（UI-122）
    static func togglesVideo(at point: CGPoint, pictureFrame: CGRect?, moved: CGFloat, clickCount: Int,
                             context: Context) -> Bool {
        guard clickCount == 1, moved <= slop else { return false }
        return isOnVideoPicture(point, pictureFrame: pictureFrame, context: context)
    }
}

/// 放大时画面放在哪（纯函数，方便单独测试）。v0.8 第二轮起平时的布局里放大的画面只画在照片区里（画板 555），
/// 拖动的范围也要按这块算，不能按整个视图：不然照片最外圈左右各 68、上 64、下 132 拖不进看得见的地方
enum ZoomPan {
    /// frame：按放大中心摆出来的画面外框（按显示方向）；clip：放大着时画面画在的那块（平时是照片区，铺满、全屏是整个视图）；
    /// area：适应窗口时的画面区。每个方向分开算：
    /// - 画面比 clip 大：边缘不能拉进 clip 里，每一条边最远拖到 clip 的对应边上，不露空白（0.7 ZM-13）；
    /// - 不比 clip 大：在 area 里居中（0.7 ZM-14）。平时的布局里 area 和 clip 是同一块（都是 stageInsets），就是在照片区里居中；
    ///   铺满且让开信息面板时 clip 是整个视图，居中照旧按 area
    static func clamp(_ frame: CGRect, clip: CGRect, centerIn area: CGRect) -> CGRect {
        var f = frame
        if f.width > clip.width {
            f.origin.x = min(clip.minX, max(clip.maxX - f.width, f.origin.x))
        } else {
            f.origin.x = area.midX - f.width / 2
        }
        if f.height > clip.height {
            f.origin.y = min(clip.minY, max(clip.maxY - f.height, f.origin.y))
        } else {
            f.origin.y = area.midY - f.height / 2
        }
        return f
    }
}

/// SwiftUI 包装
struct ImageStage: NSViewRepresentable {
    @ViewerReduceMotion private var reduced
    let content: ImageStageView.Content?
    let insets: NSEdgeInsets
    /// 放大着时画面画在哪块里、能拖到哪（距四边，RootView.zoomClipInsets）；铺满、全屏、视频是 0
    var zoomClip = NSEdgeInsets()
    let zoomCommand: ZoomCommand?
    var rotation = 0
    var videoLayer: CALayer?
    var effectVideoRect: CGRect?
    /// 换画面时带过去的比例和位置（保持放大 ZM、临时查看 RAW 的 PR-233）；nil = 回到适应窗口
    var carry: ZoomCarry? = nil
    let onNavigate: (Int) -> Void
    var onWheel: ((NSEvent) -> Bool)? = nil
    let onZoomChanged: (ZoomState?) -> Void
    let onNeedsFullResolution: () -> Void
    var onDisplayChanged: (Int) -> Void = { _ in }
    /// 切换视图的过渡图还没拿掉：先不显示画面
    var contentHidden = false
    /// 特效盖住时不放动图
    var pausesAnimation = false
    /// 铺满、全屏：画面不要圆角和阴影（设计稿 .photo.flat）
    var flat = false
    /// 适应窗口时可以放大到一边贴边（铺满时的照片和视频、全屏时的视频，VX-22、VX-23、VX-94）
    var upscalesToEdge = false
    /// 换了文件时淡入淡出多久（幻灯片自动换张 0.3 秒，SL-24）；nil 照平时
    var fadeDuration: CFTimeInterval? = nil
    /// 幻灯片里为假：双击、捏合、⌃ 滚轮不缩放（SL-28）
    var allowsZoom = true
    /// 换了文件也直接换上、不淡入淡出（临时查看 RAW 的 JPEG ↔ RAW 原地替换，v0.7 PR-228）
    var swapsInstantly = false
    /// 快捷键速查开着：窗口层面的滚轮监听不接（KH-16）
    var blocked = false
    /// 建好时把视图交出去（切换动画要在它被移除前直接藏起画面）
    /// 适应窗口时把照片拖出去（v0.8 DR-01、DR-02，尽量做）；nil = 不能拖（幻灯片、没做 FT19）
    var onDragOut: ((NSEvent, NSView) -> Void)? = nil
    /// 单击视频画面播放 / 暂停（v0.8 VX16，UI-117）；nil = 不切换（幻灯片）
    var onVideoClick: (() -> Void)? = nil
    /// 判定点按要知道的当前状态（UI-123）
    var clickContext = StageClick.Context()
    var onMake: (ImageStageView) -> Void = { _ in }

    final class Coordinator {
        var lastZoomSerial: Int?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ImageStageView {
        let view = ImageStageView(frame: .zero)
        context.coordinator.lastZoomSerial = zoomCommand?.serial
        onMake(view)
        return view
    }

    func updateNSView(_ view: ImageStageView, context: Context) {
        view.reducesMotion = reduced
        view.onNavigate = onNavigate
        view.onWheel = onWheel
        view.onNeedsFullResolution = onNeedsFullResolution
        view.onDisplayChanged = onDisplayChanged
        view.onZoomChanged = { percent in
            // 布局过程中回调，推迟到下一轮再改状态，避免在视图更新中修改状态
            DispatchQueue.main.async { onZoomChanged(percent) }
        }
        // 换图和改方向同时发生（保存旋转后新内容换上按旧方向暂留的旧画面）：两者看上去一样，
        // 方向直接跳到位、图直接换，不转、不淡入淡出
        let swapsWithTurn = view.isNewContent(content) && view.rotation != rotation
        if swapsWithTurn {
            view.animatesRotation = false
            view.rotation = rotation
            view.animatesRotation = true
        }
        view.allowsZoom = allowsZoom
        view.wheelBlocked = blocked
        view.onDragOut = onDragOut
        view.onVideoClick = onVideoClick
        view.clickContext = clickContext
        view.effectVideoRect = effectVideoRect
        // 要在换图、改四边留白之前设好：那两处的布局直接按新的规则算（进出铺满的 0.25 秒过渡也是）
        view.upscalesToEdge = upscalesToEdge
        // 也要在换图之前：带过来的位置（临时看 RAW，PR-233）按看得见的那块限制
        view.zoomClipInsets = zoomClip
        view.pausesAnimation = pausesAnimation
        view.setContent(content, fade: !swapsWithTurn && !swapsInstantly, carry: carry, fadeDuration: fadeDuration)
        view.setVideoLayer(videoLayer)
        view.rotation = rotation
        view.flat = flat
        view.fitInsets = insets
        view.flushFitRelayout()
        view.contentHidden = contentHidden
        if let cmd = zoomCommand, cmd.serial != context.coordinator.lastZoomSerial {
            context.coordinator.lastZoomSerial = cmd.serial
            view.apply(cmd.action)
        }
        view.window?.invalidateCursorRects(for: view)
    }
}

/// 双击标题栏要做什么：读系统设置“连按窗口标题栏以”
enum TitleBarDoubleClick: Equatable {
    case zoom, fill, minimize, none

    /// 系统存的值：Maximize（缩放）、Fill（填充）、Minimize（最小化）、None（不执行任何操作）；
    /// 没设过时系统默认是“缩放”
    static func action(defaults: UserDefaults = .standard) -> TitleBarDoubleClick {
        switch defaults.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": return .minimize
        case "None": return .none
        case "Fill": return .fill
        default: return .zoom
        }
    }

    /// 填充前的窗口位置（按窗口记）：再双击一次时恢复。大图区和边栏上方的拖窗口那一段（WindowDragStrip）共用
    @MainActor private static var frameBeforeFill: [ObjectIdentifier: NSRect] = [:]

    /// 照系统设置执行双击标题栏：大图区的标题栏那一段、边栏上方那一段（v0.8 SB-205）都走这里
    @MainActor static func perform(on window: NSWindow) {
        switch action() {
        case .minimize: window.performMiniaturize(nil)
        case .none: break
        case .zoom: window.performZoom(nil)
        case .fill: fill(window)
        }
    }

    /// “填充”：铺满所在屏幕的可用区域（不进全屏）；已经铺满时恢复原来的大小
    @MainActor private static func fill(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let target = screen.visibleFrame
        let key = ObjectIdentifier(window)
        if isFilled(window.frame, in: target), let previous = frameBeforeFill[key] {
            frameBeforeFill[key] = nil
            window.setFrame(previous, display: true, animate: true)
        } else {
            frameBeforeFill[key] = window.frame
            window.setFrame(target, display: true, animate: true)
        }
    }

    /// 窗口是否已经铺满可用区域（允许 2 点误差）
    static func isFilled(_ frame: NSRect, in target: NSRect) -> Bool {
        abs(frame.minX - target.minX) <= 2 && abs(frame.minY - target.minY) <= 2
            && abs(frame.width - target.width) <= 2 && abs(frame.height - target.height) <= 2
    }
}
