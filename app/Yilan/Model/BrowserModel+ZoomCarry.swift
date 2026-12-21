import CoreGraphics
import Foundation

/// 换画面时带过去的比例和位置。0.7 换图保持放大（ZM）用过；v0.8 ZM3 去掉了那个功能（切到另一张一律适应窗口，ZM-40），
/// 现在只剩临时查看 RAW 的 JPEG ↔ RAW 原地对比用它（PR-233）
struct ZoomCarry: Equatable, Sendable {
    /// 每个原图像素多少点；1 = 100%
    var scale: CGFloat
    /// 画面区中心对着照片上的哪个点，横、纵各 0…1（按显示方向，ZM-04）
    var anchor: CGPoint
}

/// 带过去的位置换算（纯函数）。reference 是画面区（适应窗口时图片可以占的区域），「窗口中心」指它的中心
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
    /// 大图区换上新画面时带过去的比例和位置；nil = 回到适应窗口。
    /// 只有临时查看 RAW 切过 JPEG ↔ RAW 时有（PR-233，同一项里两个文件对比）；幻灯片里没有。
    /// 切到别的文件时 endPeek 把它清掉，所以任何方式换图（← →、滚轮、缩略图、翻页键、Home / End、“前往”菜单、
    /// 删除或移走后的下一张、评星后跳下一张）新的一张都是适应窗口（v0.8 ZM-40、ZM-41、ZM-42）
    var stageCarry: ZoomCarry? {
        slideshow == nil && peekToggled ? peekCarry : nil
    }
}
