import AppKit
import Foundation
import Testing
@testable import Yilan

@Suite("视图切换动画的起点和终点（spec V2-03）")
struct ViewSwitchGeometryTests {
    let area = CGRect(x: 32, y: 64, width: 1216, height: 604)   // 1280 × 800 窗口、带缩略图栏时的图片区

    @Test("大图区：比图片区大的位图缩小到放得下，居中")
    func galleryFitsLargeImage() {
        let r = ViewSwitchGeometry.galleryRect(area: area, pixelSize: CGSize(width: 4000, height: 3000), aspect: 1.333, allowsUpscale: false)
        // 高度顶满：604 / 3000 → 宽 805.3
        #expect(r.height == 604)
        #expect(abs(r.width - 806) <= 1)
        #expect(abs(r.midX - area.midX) <= 1 && abs(r.midY - area.midY) <= 1)
    }

    @Test("大图区：小位图不放大（1 像素 = 1 点），矢量图可以放大")
    func galleryDoesNotUpscaleBitmaps() {
        let small = CGSize(width: 300, height: 200)
        let r = ViewSwitchGeometry.galleryRect(area: area, pixelSize: small, aspect: 1.5, allowsUpscale: false)
        #expect(r.size == small)
        #expect(r.origin == CGPoint(x: 490, y: 266))
        let svg = ViewSwitchGeometry.galleryRect(area: area, pixelSize: small, aspect: 1.5, allowsUpscale: true)
        #expect(svg.height == 604 && svg.width == 906)
    }

    @Test("不知道原图尺寸：按缩略图比例铺满图片区（和占位缩略图一样）")
    func galleryUnknownSize() {
        let r = ViewSwitchGeometry.galleryRect(area: area, pixelSize: nil, aspect: 2, allowsUpscale: false)
        #expect(r.width == 1208 && r.height == 604)
    }

    @Test("图片区 = 窗口减四边留白")
    func galleryArea() {
        let a = ViewSwitchGeometry.galleryArea(size: CGSize(width: 1280, height: 800),
                                               insets: NSEdgeInsets(top: 64, left: 32, bottom: 132, right: 32))
        #expect(a == area)
    }

    @Test("放映回到卷过的网格，按保存的可见锚点定位，换过片也不从首行重新预测")
    func restoredAnchor() {
        let metrics = GridMetrics(size: .m, width: 1280)
        let cell = metrics.cellFrame(at: 80)
        let scroll = cell.minY - 130
        let neighbor = metrics.cellFrame(at: 81)
        let rect = ViewSwitchGeometry.predictedGridRect(index: 81, count: 200, metrics: metrics, viewportHeight: 800,
                                                        aspect: 1.5, anchor: (80, cell.minY, scroll))
        #expect(rect == metrics.thumbnailRect(aspect: 1.5).offsetBy(dx: neighbor.minX, dy: neighbor.minY - scroll))
    }

    @Test("网格：第一行不用滚，3:2 外框里的转场只取原图（VA4-06）")
    func gridFirstRow() {
        let metrics = GridMetrics(size: .m, width: 1280)
        let r = ViewSwitchGeometry.predictedGridRect(index: 1, count: 40, metrics: metrics, viewportHeight: 800, aspect: 1.5)
        let cell = metrics.cellFrame(at: 1)
        #expect(r == CGRect(x: cell.minX + 8, y: cell.minY + 8, width: 160, height: 107))
        let portrait = ViewSwitchGeometry.predictedGridRect(index: 1, count: 40, metrics: metrics, viewportHeight: 800, aspect: 2.0 / 3)
        #expect(portrait == CGRect(x: cell.minX + 53, y: cell.minY + 8, width: 71, height: 107))
        #expect(cell.minY == GridMetrics.topInset)
    }

    @Test("网格：靠下的一张，预测的落点就是滚到它完整可见后的位置（spec SEL-03）")
    func gridScrolledRow() {
        let metrics = GridMetrics(size: .m, width: 1280)
        let index = 60, height: CGFloat = 800
        let r = ViewSwitchGeometry.predictedGridRect(index: index, count: 100, metrics: metrics, viewportHeight: height, aspect: 1.5)
        let cell = metrics.cellFrame(at: index)
        let offset = GridMetrics.revealOffset(for: cell, current: 0, viewportHeight: height,
                                              contentHeight: metrics.contentHeight(count: 100))
        #expect(offset == cell.maxY + 68 - height)
        #expect(r.minY == cell.minY + 8 - (offset ?? 0))
        // 落点在顶部栏和信息条之间
        #expect(r.minY >= 64 && r.maxY <= height - 68)
    }

    @Test("VA4-06：上下与左右延色分别取各自的原图边缘")
    @MainActor
    func edgeSamples() throws {
        for rows in [true, false] {
            let context = try #require(CGContext(data: nil, width: 90, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(rows ? CGRect(x: 0, y: 85, width: 90, height: 5) : CGRect(x: 0, y: 0, width: 5, height: 90))
            context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            context.fill(rows ? CGRect(x: 0, y: 0, width: 90, height: 5) : CGRect(x: 85, y: 0, width: 5, height: 90))
            let input = try #require(context.makeImage())
            let thumb = Thumbnail(image: input, duration: nil)
            let samples = try #require(thumb.gridEdges(horizontalBands: rows))
            let repeated = try #require(thumb.gridEdges(horizontalBands: rows))
            #expect(repeated.leading === samples.leading)
            #expect(repeated.trailing === samples.trailing)
            let bytes = samples.leading.bytesPerRow * samples.leading.height + samples.trailing.bytesPerRow * samples.trailing.height
            #expect(bytes <= GridEdgeSamples.reservedBytes)
            let first = NSBitmapImageRep(cgImage: samples.leading)
            let last = NSBitmapImageRep(cgImage: samples.trailing)
            #expect(first.pixelsWide == (rows ? 18 : 1))
            #expect(last.pixelsHigh == (rows ? 1 : 12))
            let a = try #require(first.colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB))
            let b = try #require(last.colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB))
            #expect(a.redComponent > 0.9 && a.blueComponent < 0.1)
            #expect(b.blueComponent > 0.9 && b.redComponent < 0.1)
            let other = try #require(thumb.gridEdges(horizontalBands: !rows))
            #expect(other.leading.width == (rows ? 1 : 18))
            #expect(other.trailing.height == (rows ? 12 : 1))
        }
    }

    @Test("VA4-06：色带交给图层后不延长原缩略图的生命周期")
    @MainActor
    func gridEdgeLifetime() throws {
        weak var source: CGImage?
        let samples = try autoreleasepool {
            let context = try #require(CGContext(data: nil, width: 480, height: 640, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let thumb = Thumbnail(image: context.makeImage(), duration: nil)
            source = thumb.image
            return try #require(thumb.gridEdges(horizontalBands: false))
        }
        #expect(source == nil)
        #expect(samples.leading.width == 1 && samples.trailing.height == 12)
        let failed = Thumbnail(image: nil, duration: nil)
        #expect(failed.gridEdges(horizontalBands: false) == nil)
    }

    @Test("VA4-06、VA4-10：延色区域和勾选圈可点按或框选，转场隐藏圈，外侧留白仍可起框")
    @MainActor
    func gridEdgesHitTest() async throws {
        let model = try T5.model(try MetaFixtures.copy(["river.mp4"]))
        defer { model.video.stop() }
        let file = try #require(model.items.first)
        let thumbnail = await ThumbnailStore.shared.thumbnail(for: file)
        try #require(thumbnail?.image != nil)
        let metrics = GridMetrics(size: .default, width: 1280)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 250))
        let cell = GridCellView(frame: CGRect(origin: .zero, size: metrics.cellFrame(at: 0).size))
        host.addSubview(cell)
        cell.configure(item: file, metrics: metrics, selected: true, rating: 0, dimmed: false)
        cell.setPicking(true, focused: true)
        cell.layoutSubtreeIfNeeded()
        let tile = metrics.tileRect
        let badge = try #require(cell.subviews.compactMap { $0 as? PickBadge }.first)
        #expect(tile.contains(badge.frame) && !badge.isHidden)
        let edge = CGPoint(x: tile.midX, y: tile.minY + 2)
        #expect(!cell.thumbnailFrame.contains(edge))
        for point in [edge, CGPoint(x: badge.frame.midX, y: badge.frame.midY)] {
            #expect(cell.hitTest(cell.convert(point, to: host)) === cell)
            #expect(cell.touches(CGRect(origin: point, size: CGSize(width: 1, height: 1))))
        }
        #expect(cell.hitTest(cell.convert(.zero, to: host)) == nil)
        cell.setThumbnailHidden(true)
        cell.layoutSubtreeIfNeeded()
        #expect(badge.isHidden)
        cell.setPicking(true, focused: false)
        #expect(badge.isHidden)
        cell.setThumbnailHidden(false)
        #expect(!badge.isHidden)
        cell.setPicking(false, focused: false)
        cell.layoutSubtreeIfNeeded()
        #expect(badge.isHidden)
        cell.needsLayout = false   // 仅检查这次焦点更新是否再次触发整格布局
        cell.setPicking(false, focused: true)
        #expect(!cell.needsLayout)
    }

    @Test("网格：已经完整可见时不滚；滚到底不越界")
    func revealRules() {
        let metrics = GridMetrics(size: .m, width: 1280)
        let content = metrics.contentHeight(count: 12)
        #expect(GridMetrics.revealOffset(for: metrics.cellFrame(at: 0), current: 0, viewportHeight: 800, contentHeight: content) == nil)
        // 内容比窗口还矮：怎么都不滚
        #expect(GridMetrics.revealOffset(for: metrics.cellFrame(at: 11), current: 0, viewportHeight: 800, contentHeight: content) == nil)
        // 最后一行：底下留出信息条的空
        let big = metrics.contentHeight(count: 100)
        let last = metrics.cellFrame(at: 99)
        let y = GridMetrics.revealOffset(for: last, current: 0, viewportHeight: 800, contentHeight: big)
        #expect(y == last.maxY + 68 - 800)
        // 要求的位置超过内容底端：停在底端
        let beyond = CGRect(x: 24, y: big - 40, width: 176, height: 162)
        #expect(GridMetrics.revealOffset(for: beyond, current: 0, viewportHeight: 800, contentHeight: big) == big - 800)
    }

    @Test("网格排版和预测用的是同一套位置")
    @MainActor
    func layoutMatchesMetrics() {
        let layout = GridLayout()
        layout.metrics = GridMetrics(size: .l, width: 1100)
        layout.count = 37
        for i in [0, 5, 36] { #expect(layout.frame(at: i) == layout.metrics.cellFrame(at: i)) }
        #expect(layout.collectionViewContentSize.height == layout.metrics.contentHeight(count: 37))
    }

    @Test("矩形不在窗口里、没有面积：不做放大")
    func usable() {
        let size = CGSize(width: 1280, height: 800)
        #expect(ViewSwitchGeometry.isUsable(CGRect(x: 10, y: 10, width: 100, height: 80), in: size))
        #expect(!ViewSwitchGeometry.isUsable(CGRect(x: 10, y: 900, width: 100, height: 80), in: size))
        #expect(!ViewSwitchGeometry.isUsable(CGRect(x: 10, y: 10, width: 0, height: 80), in: size))
    }
}
