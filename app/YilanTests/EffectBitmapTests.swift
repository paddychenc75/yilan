import AppKit
import SwiftUI
import Testing
@testable import Yilan

/// 特效用的画面先缩小再上屏（VA2-25），和这一轮点测反馈的几处控件（VA5-98 至 100）
@MainActor
@Suite("特效画面和点测反馈")
struct EffectBitmapTests {
    private func image(_ width: Int, _ height: Int, bits: Int = 8, space: CFString = CGColorSpace.displayP3, alpha: Bool = false) throws -> CGImage {
        let info = (bits == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
            | (alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue
        let c = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: 0,
                                       space: CGColorSpace(name: space)!, bitmapInfo: info))
        c.setFillColor(CGColor(srgbRed: 0.8, green: 0.3, blue: 0.1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try #require(c.makeImage())
    }

    @Test("需要的像素按窗口和屏幕倍数算，往上取整档")
    func limit() {
        #expect(EffectBitmap.limit(CGSize(width: 1200, height: 800), scale: 2) == 2560)
        #expect(EffectBitmap.limit(CGSize(width: 1000, height: 1280), scale: 2) == 2560)
        #expect(EffectBitmap.limit(CGSize(width: 640, height: 300), scale: 1) == 1024)
        #expect(EffectBitmap.limit(.zero, scale: 2) == 512)
    }

    @Test("16 位或明显过大的才重画，小图和刚好够用的原样用")
    func needsWork() throws {
        #expect(EffectBitmap.needsWork(try image(400, 300, bits: 16), limit: 2560))
        #expect(EffectBitmap.needsWork(try image(4000, 300), limit: 2560))
        #expect(!EffectBitmap.needsWork(try image(3000, 300), limit: 2560))
        #expect(!EffectBitmap.needsWork(try image(400, 300), limit: 2560))
    }

    @Test("重画后是 8 位、比例不变、不放大，色彩空间和透明保留")
    func render() throws {
        let big = try #require(EffectBitmap.render(try image(3000, 2000, bits: 16), limit: 1536))
        #expect(big.width == 1536 && big.height == 1024 && big.bitsPerComponent == 8)
        #expect(big.colorSpace?.name == CGColorSpace.displayP3)
        let small = try #require(EffectBitmap.render(try image(300, 200, bits: 16, alpha: true), limit: 1536))
        #expect(small.width == 300 && small.height == 200)
        #expect(small.alphaInfo == .premultipliedFirst)
        // 重画前后各取一个点，都换算成 sRGB 再比
        func pixel(_ image: CGImage) throws -> [Int] {
            var rgba = [UInt8](repeating: 0, count: 4)
            try rgba.withUnsafeMutableBytes { buffer in
                let c = try #require(CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                c.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return rgba.map(Int.init)
        }
        let before = try pixel(try image(300, 200, bits: 16, alpha: true)), after = try pixel(small)
        #expect(zip(before, after).allSatisfy { abs($0 - $1) <= 1 }, "\(before) \(after)")
        #expect(before[0] > before[1] && before[1] > before[2])
    }

    @Test("没画好先用缩略图，画好后换成新的；换窗口大小时不退回缩略图，换照片时不会串图")
    func store() async throws {
        let store = EffectBitmapStore()
        let a = URL(fileURLWithPath: "/a.raw"), b = URL(fileURLWithPath: "/b.raw")
        let raw = try image(3000, 2000, bits: 16), thumb = try image(600, 400), other = try image(3000, 2000, bits: 16)
        let first = EffectBitmapStore.Request(url: a, image: raw, limit: 1536)
        #expect(store.image(for: first) { thumb } === thumb)
        #expect(store.image(for: first) { nil } === raw)
        await store.prepare(first)
        let ready = try #require(store.image(for: first) { thumb })
        #expect(ready.width == 1536 && ready.bitsPerComponent == 8)
        #expect(store.image(for: .init(url: a, image: raw, limit: 2048)) { thumb } === ready)
        #expect(store.image(for: .init(url: b, image: other, limit: 1536)) { thumb } === thumb)
        #expect(store.image(for: .init(url: b, image: thumb, limit: 1536)) { nil } === thumb)
        // 翻到下一张再翻回来，直接是画好的那份；最多留几份
        await store.prepare(.init(url: b, image: other, limit: 1536))
        #expect(store.image(for: first) { thumb } === ready)
        for n in 0..<EffectBitmapStore.keep {
            await store.prepare(.init(url: URL(fileURLWithPath: "/n\(n).raw"), image: other, limit: 1536))
        }
        #expect(store.image(for: first) { thumb } === thumb)
        #expect(store.image(for: .init(url: b, image: nil, limit: 1536)) { thumb } == nil)
    }

    @Test("换款式、颜色和参数不用等，拖边宽和改署名才稍等")
    func frameDesignChange() {
        let base = FrameDesign()
        var next = base; next.style = 11
        #expect(!base.isContinuousChange(to: next))
        next.tint = 2; next.fields = [1]
        #expect(!base.isContinuousChange(to: next))
        next.edge = 120
        #expect(base.isContinuousChange(to: next))
        next = base; next.signature.text = "P"
        #expect(base.isContinuousChange(to: next))
    }

    @Test("VA5-98 外层设了玉青主色，次要按钮的字还是白的")
    func secondaryLabel() throws {
        func green(_ role: YilanActionStyle.Role) throws -> Bool {
            let view = Button("复原复原") {}.buttonStyle(YilanActionStyle(role)).frame(width: 120, height: 40)
                .environment(\.colorScheme, .dark).tint(YilanColor.control)
            let host = NSHostingView(rootView: view)
            host.appearance = NSAppearance(named: .darkAqua)
            host.frame = CGRect(x: 0, y: 0, width: 120, height: 40)
            host.layoutSubtreeIfNeeded()
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            var found = false, drawn = false
            for x in 0..<rep.pixelsWide { for y in 0..<rep.pixelsHigh {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else { continue }
                drawn = true
                if c.greenComponent - c.redComponent > 0.12 { found = true }
            } }
            #expect(drawn)
            return found
        }
        #expect(try !green(.secondary))
        #expect(try green(.primary))
    }

    @Test("VA5-99、100 返回键整颗 36，小箭头能点 28 × 28")
    func hitSizes() {
        #expect(NSHostingView(rootView: YilanBackButton {}).fittingSize == CGSize(width: 36, height: 36))
        #expect(YilanMetrics.smallHit == 28)
        let arrow = YilanIconButton(symbol: "chevron.left", label: "上一张", diameter: YilanMetrics.smallHit, glyph: 11) {}
        #expect(NSHostingView(rootView: arrow).fittingSize == CGSize(width: 28, height: 28))
    }

    @MainActor @Test("存着的缩小图不留住原来的大图：翻走以后大图能放掉，翻回来仍先用缩小图")
    func releasesSource() async throws {
        let store = EffectBitmapStore()
        let url = URL(fileURLWithPath: "/a.raw")
        weak var big: CGImage?
        do {
            let context = try #require(CGContext(data: nil, width: 4000, height: 3000, bitsPerComponent: 16, bytesPerRow: 0,
                                                 space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            let image = try #require(context.makeImage())
            big = image
            await store.prepare(.init(url: url, image: image, limit: 1536))
        }
        for _ in 0..<50 where big != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(big == nil)
        let again = try #require(CGContext(data: nil, width: 4000, height: 3000, bitsPerComponent: 16, bytesPerRow: 0,
                                           space: CGColorSpace(name: CGColorSpace.displayP3)!,
                                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        #expect(store.image(for: .init(url: url, image: again, limit: 1536), thumbnail: { nil })?.width == 1536)
    }
}
