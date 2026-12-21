import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 修：放大后拖不到照片最外圈。第二轮起平时的布局里放大的画面只画在照片区里（画板 555、UI-138、UI-143），
// 拖动的范围以前还按整个大图视图算，照片最外圈左右各 68、上 64、下 132 拖不进看得见的地方。
// 现在按看得见的那块（StageLayout.zoomedClipInsets）限制：每一条边最远拖到这块的对应边上（ZoomPan.clamp）

/// 1280 × 800、平时的布局、不停靠、显示缩略图栏：看得见的那块 x 68…1212、y 64…668
private let normal1280 = StageLayout(size: CGSize(width: 1280, height: 800), mode: .normal, panelOpen: false)

private func clip(_ layout: StageLayout, strip: Bool = true) -> CGRect {
    layout.zoomedClip(stripVisible: strip, hasCurrent: true)
}

/// 纯色图（代码现场生成，不需要素材）
private func solid(_ w: Int, _ h: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.3, green: 0.5, blue: 0.7, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()!
}

private func content(_ name: String, _ w: Int, _ h: Int) -> ImageStageView.Content {
    let image = solid(max(1, w / 8), max(1, h / 8))
    return ImageStageView.Content(url: URL(fileURLWithPath: "/tmp/yilan-pan/\(name)"), image: image,
                                  pixelSize: CGSize(width: w, height: h), frames: [], frameDurations: [],
                                  allowsUpscale: false, identity: ObjectIdentifier(image), keepsZoom: true)
}

/// 照片现在在大图区里的外框（onImageFrame 回报的）
@MainActor
private final class FrameProbe {
    var frame: CGRect?
}

/// 按这个布局摆好的大图区（不上屏、不开窗口），四边和 RootView 给的一样
@MainActor
private func stage(_ layout: StageLayout, strip: Bool = true) -> (ImageStageView, FrameProbe) {
    let view = ImageStageView(frame: NSRect(origin: .zero, size: layout.size))
    view.fitInsets = layout.stageInsets(stripVisible: strip, hasCurrent: true)
    view.zoomClipInsets = layout.zoomedClipInsets(stripVisible: strip, hasCurrent: true)
    view.layout()
    let probe = FrameProbe()
    view.onImageFrame = { probe.frame = $0 }
    return (view, probe)
}

@Suite("放大时的拖动范围：纯函数")
struct ZoomPanClampTests {
    /// 200% 看 900 × 600：1800 × 1200
    private let zoomed = CGSize(width: 1800, height: 1200)

    private func frame(x: CGFloat, y: CGFloat, _ size: CGSize) -> CGRect {
        CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    @Test("1280 × 800 平时的布局：看得见的那块是 68…1212 × 64…668（左右 68、上 64、下 132）")
    func clipOf1280() {
        #expect(clip(normal1280) == CGRect(x: 68, y: 64, width: 1144, height: 604))
        // 收起缩略图栏：下 24
        #expect(clip(normal1280, strip: false) == CGRect(x: 68, y: 64, width: 1144, height: 712))
    }

    @Test("200% 看 900 × 600：左、上两条边最远拖到看得见的那块的左边 68、上边 64，不能更远")
    func leftAndTopEdges() {
        let c = clip(normal1280)
        let f = ZoomPan.clamp(frame(x: 5000, y: 5000, zoomed), clip: c, centerIn: c)
        #expect(f.minX == 68 && f.minY == 64)
        // 正好贴着：不动
        #expect(ZoomPan.clamp(frame(x: 68, y: 64, zoomed), clip: c, centerIn: c).origin == CGPoint(x: 68, y: 64))
        // 以前按整个视图算，只能拖到 0：最外圈 68、64 看不到
        #expect(f.minX != 0 && f.minY != 0)
    }

    @Test("200% 看 900 × 600：右、下两条边最远拖到看得见的那块的右边 1212、下边 668，不能更远")
    func rightAndBottomEdges() {
        let c = clip(normal1280)
        let f = ZoomPan.clamp(frame(x: -5000, y: -5000, zoomed), clip: c, centerIn: c)
        #expect(f.maxX == 1212 && f.maxY == 668)
        #expect(f.size == zoomed)
    }

    @Test("两条边中间的位置不动")
    func middleUnchanged() {
        let c = clip(normal1280)
        let f = frame(x: -100, y: -200, zoomed)
        #expect(ZoomPan.clamp(f, clip: c, centerIn: c) == f)
    }

    @Test("比看得见的那块小的方向在这块里居中（0.7 ZM-14），另一方向照常限制")
    func smallerAxisCentered() {
        let c = clip(normal1280)
        // 1200 × 200 的照片 200%：2400 × 400，纵向比 604 小
        let f = ZoomPan.clamp(frame(x: 5000, y: 0, CGSize(width: 2400, height: 400)), clip: c, centerIn: c)
        #expect(f.midY == c.midY && f.midY == 366)
        #expect(f.minX == 68)
        // 两个方向都小：整个在这块里居中
        let small = ZoomPan.clamp(frame(x: 0, y: 0, CGSize(width: 1000, height: 500)), clip: c, centerIn: c)
        #expect(small.midX == c.midX && small.midY == c.midY)
    }

    @Test("铺满、全屏：看得见的那块是整个视图（四边 0），照旧拖到视图边上")
    func edgelessIsWholeView() {
        for mode in [StageMode.fill, .fullScreen] {
            let l = StageLayout(size: CGSize(width: 1280, height: 800), mode: mode, panelOpen: false)
            let i = l.zoomedClipInsets(stripVisible: true, hasCurrent: true)
            #expect(i.top == 0 && i.left == 0 && i.bottom == 0 && i.right == 0)
            let c = clip(l)
            #expect(c == CGRect(x: 0, y: 0, width: 1280, height: 800))
            #expect(ZoomPan.clamp(frame(x: 5000, y: 5000, zoomed), clip: c, centerIn: c).origin == .zero)
            let far = ZoomPan.clamp(frame(x: -5000, y: -5000, zoomed), clip: c, centerIn: c)
            #expect(far.maxX == 1280 && far.maxY == 800)
        }
        // 铺满且让开信息面板：拖动照旧到整个视图的边，小的方向照旧在面板左边那块居中（行为不变）
        let avoid = StageLayout(size: CGSize(width: 1280, height: 800), mode: .fill, panelOpen: true)
        #expect(avoid.avoidsPanel)
        let c = clip(avoid)
        #expect(c == CGRect(x: 0, y: 0, width: 1280, height: 800))
        let area = StageLayout.rect(size: avoid.size, insets: avoid.stageInsets(stripVisible: true, hasCurrent: true))
        let f = ZoomPan.clamp(frame(x: -5000, y: 0, CGSize(width: 1800, height: 400)), clip: c, centerIn: area)
        #expect(f.maxX == 1280 && f.midY == area.midY)
    }

    @Test("窗口 < 900：左右照旧 32（停靠时离这一层边 48），上 64、下 132；窗口矮于 550 时下 116")
    func narrowAndShortWindows() {
        let narrow = StageLayout(size: CGSize(width: 720, height: 800), mode: .normal, panelOpen: false)
        #expect(clip(narrow) == CGRect(x: 32, y: 64, width: 656, height: 604))
        let c = clip(narrow)
        let left = ZoomPan.clamp(frame(x: 5000, y: 5000, zoomed), clip: c, centerIn: c)
        let right = ZoomPan.clamp(frame(x: -5000, y: -5000, zoomed), clip: c, centerIn: c)
        #expect(left.minX == 32 && left.minY == 64 && right.maxX == 688 && right.maxY == 668)
        // 停靠：这一层 880 − 232 = 648 宽，看图区离这一层 16，照片区离这一层 48
        let docked = StageLayout(size: CGSize(width: 648, height: 800), mode: .normal, panelOpen: false,
                                 stageInset: 16, windowWidth: 880)
        #expect(clip(docked) == CGRect(x: 48, y: 64, width: 552, height: 604))
        // 899 宽还是 32，900 宽变成 68
        #expect(clip(StageLayout(size: CGSize(width: 899, height: 660), mode: .normal, panelOpen: false)).minX == 32)
        #expect(clip(StageLayout(size: CGSize(width: 900, height: 660), mode: .normal, panelOpen: false)).minX == 68)
        // 矮窗：下 116
        let short = StageLayout(size: CGSize(width: 1280, height: 500), mode: .normal, panelOpen: false)
        #expect(clip(short) == CGRect(x: 68, y: 64, width: 1144, height: 500 - 64 - 116))
    }
}

@Suite("放大时的拖动范围：大图区（不上屏）", .serialized)
@MainActor
struct ZoomPanStageTests {
    @Test("1280 × 800、200% 看 900 × 600：拖到最右下、最左上，四条边都正好贴着照片区的边")
    func dragToAllEdges() throws {
        let (view, probe) = stage(normal1280)
        view.setContent(content("a.jpg", 900, 600))
        view.apply(.percent200)
        // 往右下拖到底：照片的左边、上边到照片区的左边、上边
        view.pan(dx: 100_000, dy: 100_000)
        var f = try #require(probe.frame)
        #expect(f.size == CGSize(width: 1800, height: 1200))
        #expect(f.minX == 68 && f.minY == 64)
        // 往左上拖到底：右边、下边到照片区的右边、下边
        view.pan(dx: -100_000, dy: -100_000)
        f = try #require(probe.frame)
        #expect(f.maxX == 1212 && f.maxY == 668)
    }

    @Test("⌘+ ⌘−、Z：放大、缩小以后照样限制在照片区里")
    func zoomCommandsClamp() throws {
        let (view, probe) = stage(normal1280)
        view.setContent(content("b.jpg", 900, 600))
        view.apply(.percent200)
        view.pan(dx: 100_000, dy: 100_000)
        view.apply(.zoomIn)
        var f = try #require(probe.frame)
        #expect(f.minX <= 68 && f.minY <= 64 && f.maxX >= 1212 && f.maxY >= 668)
        view.pan(dx: 100_000, dy: 100_000)
        f = try #require(probe.frame)
        #expect(f.minX == 68 && f.minY == 64)
        view.apply(.zoomOut)
        f = try #require(probe.frame)
        #expect(f.minX <= 68 && f.minY <= 64 && f.maxX >= 1212 && f.maxY >= 668)
        // Z：适应窗口，在照片区里居中（不受影响）
        view.apply(.toggle)
        f = try #require(probe.frame)
        #expect(abs(f.midX - 640) <= 0.5 && abs(f.midY - 366) <= 0.5)
    }

    @Test("临时看 RAW 带过来的位置（PR-233）：锚在左上角时照片左边、上边贴着照片区，不露出外圈")
    func carryClamped() throws {
        let (view, probe) = stage(normal1280)
        view.setContent(content("c.jpg", 900, 600), carry: nil)
        view.setContent(content("c.cr3", 900, 600), carry: ZoomCarry(scale: 2, anchor: .zero))
        var f = try #require(probe.frame)
        #expect(f.minX == 68 && f.minY == 64)
        view.setContent(content("c.jpg", 900, 600), carry: ZoomCarry(scale: 2, anchor: CGPoint(x: 1, y: 1)))
        f = try #require(probe.frame)
        #expect(f.maxX == 1212 && f.maxY == 668)
    }

    @Test("收起缩略图栏、拉窗口：拖动范围跟着照片区变（spec 第 5 节“可拖动范围跟着变”）")
    func insetsAndResize() throws {
        let (view, probe) = stage(normal1280)
        view.setContent(content("d.jpg", 900, 600))
        view.apply(.percent200)
        view.pan(dx: -100_000, dy: -100_000)
        // T 收起缩略图栏：下边从 132 变成 24
        view.zoomClipInsets = normal1280.zoomedClipInsets(stripVisible: false, hasCurrent: true)
        view.fitInsets = normal1280.stageInsets(stripVisible: false, hasCurrent: true)
        view.pan(dx: 0, dy: -100_000)
        var f = try #require(probe.frame)
        #expect(f.maxY == 776)
        // 再显示：照片不动（下边压在缩略图栏后面，不露空白）；再往上拖，下边最远到 668
        view.zoomClipInsets = normal1280.zoomedClipInsets(stripVisible: true, hasCurrent: true)
        view.fitInsets = normal1280.stageInsets(stripVisible: true, hasCurrent: true)
        f = try #require(probe.frame)
        #expect(f.maxY == 776)
        view.pan(dx: 0, dy: -100_000)
        f = try #require(probe.frame)
        #expect(f.maxY == 668)
        // 拉窄到 720：左右 32
        let narrow = StageLayout(size: CGSize(width: 720, height: 800), mode: .normal, panelOpen: false)
        view.frame = NSRect(origin: .zero, size: narrow.size)
        view.zoomClipInsets = narrow.zoomedClipInsets(stripVisible: true, hasCurrent: true)
        view.fitInsets = narrow.stageInsets(stripVisible: true, hasCurrent: true)
        view.layout()
        view.pan(dx: -100_000, dy: 0)
        f = try #require(probe.frame)
        #expect(f.maxX == 688)
        view.pan(dx: 100_000, dy: 0)
        f = try #require(probe.frame)
        #expect(f.minX == 32)
    }

    @Test("铺满：照旧拖到整个视图的边")
    func fillUnchanged() throws {
        let fill = StageLayout(size: CGSize(width: 1280, height: 800), mode: .fill, panelOpen: false)
        let (view, probe) = stage(fill)
        view.setContent(content("e.jpg", 900, 600))
        view.apply(.percent200)
        view.pan(dx: 100_000, dy: 100_000)
        var f = try #require(probe.frame)
        #expect(f.minX == 0 && f.minY == 0)
        view.pan(dx: -100_000, dy: -100_000)
        f = try #require(probe.frame)
        #expect(f.maxX == 1280 && f.maxY == 800)
    }
}
