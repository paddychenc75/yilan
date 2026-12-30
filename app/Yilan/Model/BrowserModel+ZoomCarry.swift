import CoreGraphics
import Foundation

/// 换图保持放大带过去的东西（v0.7 ZM，技术方案第五部分 3.4；v0.8 去掉过，v0.8.2 按用户反馈恢复）
struct ZoomCarry: Equatable, Sendable {
    /// 每个原图像素对应的屏幕像素数，1 = 100%
    var scale: CGFloat
    /// 画面区中心对着照片上的哪个点，横、纵各 0…1（按显示方向，ZM-04）
    var anchor: CGPoint
}

/// 模型里存的那一份：记下存的时候“保持放大”开关关过几次，关过以后旧的就作废（ZM-23）
struct ZoomCarryState: Equatable, Sendable {
    var carry: ZoomCarry
    var epoch: Int
}

/// 保持放大的位置换算（纯函数）。reference 是画面区（适应窗口时图片可以占的区域），“窗口中心”指它的中心
enum ZoomGeometry {
    /// 画面外框中心应该放在视图的哪里，才能让画面区中心对着 anchor。imageSize 是按显示方向、放大后的尺寸
    static func center(anchor: CGPoint, imageSize: CGSize, in reference: CGRect) -> CGPoint {
        CGPoint(x: reference.midX + (0.5 - anchor.x) * imageSize.width,
                y: reference.midY + (0.5 - anchor.y) * imageSize.height)
    }

    /// 反过来：画面区中心现在对着照片的哪个点（夹到 0…1）
    static func anchor(frame: CGRect, in reference: CGRect) -> CGPoint {
        func part(_ v: CGFloat, _ origin: CGFloat, _ length: CGFloat) -> CGFloat {
            length > 0 ? min(1, max(0, (v - origin) / length)) : 0.5
        }
        return CGPoint(x: part(reference.midX, frame.minX, frame.width),
                       y: part(reference.midY, frame.minY, frame.height))
    }
}

extension BrowserModel {
    /// 换图时要带过去的比例和位置；nil = 换图回到适应窗口。开关关着、幻灯片进行中都是 nil（ZM-18、ZM-23）
    var zoomCarry: ZoomCarry? {
        guard settings.keepZoom, slideshow == nil, let state = zoomCarryState,
              state.epoch == settings.keepZoomOffCount else { return nil }
        return state.carry
    }

    /// 大图区换上新画面时带过去的比例和位置；nil = 回到适应窗口。幻灯片里没有；
    /// 临时查看 RAW 的 JPEG ↔ RAW 按切换那一下的（PR-233，不看开关），其余按保持放大
    var stageCarry: ZoomCarry? {
        slideshow != nil ? nil : peekToggled ? peekCarry : zoomCarry
    }

    /// 换图之前调（select 里，换 current 之前）：按“正要离开的这一张”更新 zoomCarry。
    /// 放大着 → 记下比例和位置；适应窗口 → 清掉；视频、动图、出错卡片、还不知道原图尺寸的占位图 → 不动（ZM-10、ZM-11、ZM-27）
    func captureZoomCarry() {
        guard settings.keepZoom, slideshow == nil, viewMode == .gallery, let stageView else { return }
        switch stageView.zoomSnapshot {
        case .zoomed(let carry): zoomCarryState = ZoomCarryState(carry: carry, epoch: settings.keepZoomOffCount)
        case .fit: zoomCarryState = nil
        case .notApplicable: break
        }
    }

    /// 换文件夹、进图标视图、开始幻灯片时调（ZM-15、ZM-16、ZM-18）
    func clearZoomCarry() {
        if zoomCarryState != nil { zoomCarryState = nil }
    }

    /// 放大着换到一张还没解码好的图：占位缩略图要按原图尺寸摆才能套用比例（ZM-08 的 ②）。
    /// 先看拍摄信息索引里读好的宽高，没有就后台读一次文件头。不保持放大、不是静态照片、读不出来时返回 nil
    func carriedPixelSize(for item: MediaItem) async -> CGSize? {
        guard carriesZoom(to: item) else { return nil }
        if let size = Self.pixelSize(captureRecords[item.url]) { return size }
        let record = await CaptureReader.read(item, embeddedFallback: false)
        return Self.pixelSize(record)
    }

    /// 换到这一项时要不要套用记着的比例：只有静态照片（视频、动图不放大，ZM-10）
    func carriesZoom(to item: MediaItem) -> Bool {
        zoomCarry != nil && item.kind == .image && item.format != .gif
    }

    private static func pixelSize(_ record: CaptureRecord?) -> CGSize? {
        guard let w = record?.displayWidth, let h = record?.displayHeight, w > 0, h > 0 else { return nil }
        return CGSize(width: w, height: h)
    }
}
