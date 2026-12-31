import CoreImage
import CoreText
import ImageIO
import UniformTypeIdentifiers

struct FrameSignature: Codable, Equatable, Sendable {
    var text = ""
    /// 只保存重新编码的像素，不保留文件地址、EXIF 或原始图片数据。
    var png: Data?
    var effect = 0
    var alignment = 1
    var size = 100.0
    var tone = 0
    var opacity = 100.0
    var active: Bool { png != nil || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    static func imported(_ url: URL) throws -> Data {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(src) as String?, [UTType.png.identifier, UTType.jpeg.identifier].contains(type),
              let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
              (1...16384).contains(w), (1...16384).contains(h), w * h <= 16_777_216,
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(w, h)] as CFDictionary),
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self) else { throw FrameProblem.signature }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard stride(from: 3, to: image.width * image.height * 4, by: 4).contains(where: { bytes[$0] > 0 }),
              let clean = ctx.makeImage() else { throw FrameProblem.signature }
        return try FrameComposition.png(clean)
    }
}

enum FrameProblem: LocalizedError {
    case signature, overflow, invisible, missing, tooLarge, changed, unsupported, encoding, invalid
    var errorDescription: String? {
        switch self {
        case .signature: String(localized: "签名图不可用，请选择有可见内容的 PNG 或 JPEG。")
        case .overflow: String(localized: "署名放不下，请缩小署名或加宽边框。")
        case .invisible: String(localized: "署名太淡，请调整深浅或不透明度。")
        case .missing: String(localized: "署名中有无法显示的字符，请修改文字或更换效果。")
        case .tooLarge: String(localized: "尺寸过大，无法按原始像素生成副本。")
        case .changed: String(localized: "原文件已更改或移走，请重新打开。")
        case .unsupported: String(localized: "此格式暂不支持加相框。")
        case .encoding: String(localized: "无法生成副本，请尝试其他格式。")
        case .invalid: String(localized: "无法读取原图，请检查文件。")
        }
    }
}

struct FrameDesign: Equatable, Sendable {
    var style = 12
    var edge = 100.0
    var tint = 0
    var fields = Set(0..<7)
    var signature = FrameSignature()

    static let groups = [String(localized: "展览留白"), String(localized: "拍立得"), String(localized: "胶片"),
                         String(localized: "照片取色"), String(localized: "拍摄参数")]
    static let names = [String(localized: "无界白"), String(localized: "美术馆"), String(localized: "双层卡纸"),
                        String(localized: "即影"), String(localized: "侧记"), String(localized: "叠影"),
                        String(localized: "齿孔"), String(localized: "反转片"), String(localized: "接触印样"),
                        String(localized: "拾色"), String(localized: "渐层"), String(localized: "柔焦"),
                        String(localized: "画册"), String(localized: "器材志"), String(localized: "侧栏")]
    static let tints = [String(localized: "跟随样式"), String(localized: "瓷白"), String(localized: "暖砂"),
                        String(localized: "石灰"), String(localized: "墨黑")]
    static let colors = [0, 0xfcfaf5, 0xe5d9c5, 0x787975, 0x1a1918]

    /// 边宽、署名会随拖动或打字连着变。款式、颜色和参数勾选都是点一下的事。
    func isContinuousChange(to next: FrameDesign) -> Bool {
        edge != next.edge || signature != next.signature
    }

    /// 自动色样和预览、导出的底色一致，只有「照片取色」一组跟随照片。
    func styleColor(sample: Int) -> Int {
        let bases = [0xfbfaf6, 0xf2ede4, 0xedeae4, 0xf9f8ef, 0xe5d1b0, 0xfffdf7, 0x121111, 0x201e1e,
                     0x10100f, sample, sample, sample, 0xf7f5ee, 0xfbfaf8, 0xded5c1]
        return bases[style]
    }
    static let labels = [String(localized: "相机"), String(localized: "镜头"), String(localized: "焦距"),
                         String(localized: "光圈"), String(localized: "快门"), String(localized: "感光度"), String(localized: "日期")]
    static let effects = [String(localized: "钢笔"), String(localized: "水墨"), String(localized: "衬线"),
                          String(localized: "疏排"), String(localized: "朱印"), String(localized: "压印")]
}

/// 以短边的千分之一为设计单位。照片区始终为转正后的原尺寸，边框向外扩。
struct FrameComposition {
    let design: FrameDesign
    let canvas: CGRect
    let photo: CGRect
    let unit: CGFloat

    init(size: CGSize, design: FrameDesign) {
        self.design = design
        let k = design.style, u = min(size.width, size.height) / 1000
        unit = u
        let edge = [75,82,84,46,50,58,116,85,77,96,94,105,52,63,52][k]
        let m = (Double(edge) * design.edge / 100).rounded()
        let t = k == 6 ? max(m * 0.37, 30) : m
        let extra = [0,99,0,140,50,125,0,30,33,0,0,0,100,70,0][k]
        let b = max(t + Double(extra), design.signature.active ? 82 : 0, k == 6 ? 43 : 0)
        let side = k == 4 ? max(111, (m * 1.4).rounded()) : k == 14 ? max(172, m) : 0
        photo = CGRect(origin: CGPoint(x: (m*u).rounded(), y: (b*u).rounded()), size: size)
        canvas = CGRect(x: 0, y: 0, width: size.width + ((2*m+side)*u).rounded(),
                        height: size.height + ((t+b)*u).rounded())
    }

    /// 建一次要几十毫秒，换款时反复用同一个。CIContext 可以跨线程使用。
    private static let blurContext = CIContext()

    static func color(_ rgb: Int, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(rgb >> 16 & 255)/255, green: CGFloat(rgb >> 8 & 255)/255,
                blue: CGFloat(rgb & 255)/255, alpha: alpha)
    }

    static func sample(_ image: CGImage) -> Int {
        var rgba = [UInt8](repeating: 0, count: 4)
        let ok = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let c = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        return ok ? (Int(rgba[0]) << 16) | (Int(rgba[1]) << 8) | Int(rgba[2]) : 0x484848
    }

    func checkOutputSize() throws {
        guard unit > 0, canvas.width <= 65535, canvas.height <= 65535,
              canvas.width * canvas.height <= 120_000_000 else { throw FrameProblem.tooLarge }
    }

    func draw(_ image: CGImage, capture: MediaMetadata.CaptureInfo? = nil, sample: Int,
              maxPixel: Int? = nil) throws -> CGImage {
        let scale = min(1, CGFloat(maxPixel ?? Int.max) / max(canvas.width, canvas.height))
        let w = max(1, Int((canvas.width * scale).rounded())), h = max(1, Int((canvas.height * scale).rounded()))
        guard unit > 0, w <= 65535, h <= 65535, w*h <= 120_000_000 else { throw FrameProblem.tooLarge }
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.name != nil ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw FrameProblem.tooLarge }
        c.scaleBy(x: CGFloat(w)/canvas.width, y: CGFloat(h)/canvas.height)
        c.interpolationQuality = .high
        let k = design.style, u = unit, p = photo
        let base = design.tint == 0 ? design.styleColor(sample: sample) : FrameDesign.colors[design.tint]
        let dark = CGFloat(base >> 16 & 255)*0.28 + CGFloat(base >> 8 & 255)*0.62 + CGFloat(base & 255)*0.1 < 137
        let ink = dark ? 0xfffaf2 : 0x221f1b
        c.setFillColor(Self.color(base))
        c.fill(canvas)
        if k == 10 && design.tint == 0,
           let g = CGGradient(colorsSpace: nil, colors: [Self.color(base), Self.color(0x121111, alpha: 0.62)] as CFArray, locations: nil) {
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: canvas.width * 0.24, y: canvas.height), options: [.drawsAfterEndLocation])
        }
        if k == 11 && design.tint == 0 {
            let ci = CIImage(cgImage: image)
            let small = ci.transformed(by: CGAffineTransform(scaleX: 256/ci.extent.width, y: 256/ci.extent.height))
            let blurred = small.clampedToExtent().applyingGaussianBlur(sigma: 18)
            if let backdrop = Self.blurContext.createCGImage(blurred, from: small.extent) {
                c.setAlpha(0.5)
                c.draw(backdrop, in: canvas)
                c.setAlpha(1)
            }
        }
        if [1,2,5,7].contains(k) {
            c.setStrokeColor(Self.color(k == 7 ? 0xe4b982 : 0xffffff, alpha: 0.84))
            c.setLineWidth(4*u)
            c.stroke(p.insetBy(dx: -5*u, dy: -5*u))
            if k == 2 {
                c.setLineWidth(2*u)
                c.setStrokeColor(Self.color(ink, alpha: 0.42))
                c.stroke(p.insetBy(dx: -21*u, dy: -21*u))
            } else if k == 5 {
                c.saveGState()
                c.translateBy(x: canvas.midX, y: canvas.midY)
                c.rotate(by: -0.027)
                c.setStrokeColor(Self.color(ink, alpha: 0.23))
                c.stroke(canvas.offsetBy(dx: -canvas.midX, dy: -canvas.midY).insetBy(dx: 20*u, dy: 20*u))
                c.restoreGState()
            }
        }
        if k == 6 {
            let d = canvas.height/14
            c.setFillColor(Self.color(ink))
            for x in [p.minX*0.46, canvas.maxX-p.minX*0.46] {
                for i in 0..<14 {
                    let r = CGRect(x: x-p.minX*0.22, y: d*(CGFloat(i)+0.28), width: p.minX*0.44, height: d*0.44)
                    c.addPath(CGPath(roundedRect: r, cornerWidth: 8*u, cornerHeight: 8*u, transform: nil))
                    c.fillPath()
                }
            }
        }
        if k == 4 {
            c.setFillColor(Self.color(ink, alpha: 0.3))
            c.fill(CGRect(x: p.maxX+19*u, y: p.minY, width: 2*u, height: p.height))
        }
        if k == 8 {
            let dx = p.width/23
            c.setFillColor(Self.color(ink))
            for i in 0..<23 {
                c.fill(CGRect(x: p.minX+(CGFloat(i)+0.14)*dx, y: p.minY*0.26, width: dx*0.64, height: p.minY*0.17))
            }
        }
        if (6...8).contains(k) {
            let legend = ["35 mm     01", "135     36     01", "01     400     02"][k-6]
            caption(legend, in: CGRect(x: p.minX, y: p.maxY, width: p.width, height: canvas.maxY-p.maxY),
                    context: c, size: 17*u, color: dark ? 0xecac54 : 0x844404)
        }
        c.draw(image, in: p)
        var lane = CGRect(x: p.minX+p.width*0.1, y: 0, width: p.width*0.8, height: p.minY)
        if k == 2 { lane.size.height -= 22*u }
        if k == 8 { lane = lane.insetBy(dx: 0, dy: lane.height*0.23).offsetBy(dx: 0, dy: p.minY*0.23) }
        if k >= 12, let capture {
            lane = captions(capture, context: c, ink: ink, lane: lane)
        }
        if k == 4 {
            c.translateBy(x: canvas.maxX, y: p.minY)
            c.rotate(by: .pi/2)
            lane = CGRect(x: p.height*0.12, y: 0, width: p.height*0.76, height: canvas.maxX-p.maxX-20*u)
        }
        if design.signature.active { try sign(context: c, lane: lane, dark: dark) }
        guard let result = c.makeImage() else { throw FrameProblem.encoding }
        return result
    }

    private func captions(_ info: MediaMetadata.CaptureInfo, context c: CGContext, ink: Int, lane: CGRect) -> CGRect {
        let values = [info.camera, info.lens, info.focalLength.map(InfoFormat.focalLength),
                      info.fNumber.map(InfoFormat.aperture), info.exposureTime.map(InfoFormat.shutter),
                      info.iso.map { "ISO \($0)" }, info.date]
        func fields(_ range: Range<Int>) -> String {
            range.filter { design.fields.contains($0) }.compactMap { values[$0] }.filter { !$0.isEmpty }.joined(separator: "    ")
        }
        let device = fields(0..<2), settings = fields(2..<7)
        guard !device.isEmpty || !settings.isEmpty else { return lane }
        let p = photo
        if design.style == 14 {
            c.saveGState()
            c.translateBy(x: canvas.maxX, y: p.minY)
            c.rotate(by: .pi/2)
            caption([device,settings].filter { !$0.isEmpty }.joined(separator: "\n"),
                    in: CGRect(x: 0, y: 0, width: p.height, height: canvas.maxX-p.maxX), context: c, size: 26*unit, color: ink)
            c.restoreGState()
            return lane
        }
        let split = design.style == 13 && !device.isEmpty && !settings.isEmpty
        let usable = CGRect(x: p.minX, y: p.minY*0.08, width: p.width, height: p.minY*0.84)
        if split {
            let span = p.width*(design.signature.active ? 0.33 : 0.47)
            let left = CGRect(x: p.minX, y: usable.minY, width: span, height: usable.height)
            caption(device, in: left, context: c, size: 27*unit, color: ink)
            // 没有署名时，机身镜头用不完的宽度让给右边，参数尽量排成一行
            let free = design.signature.active ? span : max(span, p.width - Self.textWidth(device, size: 27*unit) - p.width*0.04)
            let right = CGRect(x: p.maxX-free, y: usable.minY, width: free, height: usable.height)
            // 还是太窄时在两项之间换行，“ISO 25600”中间不断开
            let whole = { (text: String) in text.replacingOccurrences(of: "    ", with: "\t").replacingOccurrences(of: " ", with: "\u{A0}")
                .replacingOccurrences(of: "\t", with: "    ") }
            caption(Self.gearSettings(whole(fields(2..<6)), date: whole(fields(6..<7)), width: free, size: 22*unit),
                    in: right, context: c, size: 22*unit, color: ink, trailing: true)
            return lane.insetBy(dx: p.width*0.26, dy: 0)
        }
        let block = CGRect(x: p.minX, y: usable.minY, width: p.width*(design.signature.active ? 0.58 : 1), height: usable.height)
        caption([device,settings].filter { !$0.isEmpty }.joined(separator: "\n"), in: block,
                context: c, size: 28*unit, color: ink)
        return CGRect(x: p.minX+p.width*0.62, y: 0, width: p.width*0.38, height: p.minY)
    }

    static func textWidth(_ text: String, size: CGFloat) -> CGFloat {
        let attr = NSAttributedString(string: text, attributes: [
            .init(kCTFontAttributeName as String): CTFontCreateWithName("Baskerville" as CFString, size, nil)])
        return CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(attr), nil, nil, nil))
    }

    /// “器材志”右边的参数和日期：一行放得下就一行；放不下时日期整个换到第二行，日期和时间不拆开（0.9.1 B3）
    static func gearSettings(_ settings: String, date: String, width: CGFloat, size: CGFloat) -> String {
        let parts = [settings, date].filter { !$0.isEmpty }
        let line = parts.joined(separator: "    ")
        return textWidth(line, size: size) <= width ? line : parts.joined(separator: "\n")
    }

    private func caption(_ text: String, in rect: CGRect, context c: CGContext, size: CGFloat, color: Int,
                         trailing: Bool = false) {
        var scale: CGFloat = 1
        while scale <= 128 {
            // 靠右的一段有两行时，每一行都靠右
            var alignment = trailing ? CTTextAlignment.right : .left
            let paragraph = withUnsafeBytes(of: &alignment) { value in
                [CTParagraphStyleSetting(spec: .alignment, valueSize: value.count, value: value.baseAddress!)].withUnsafeBufferPointer {
                    CTParagraphStyleCreate($0.baseAddress!, 1)
                }
            }
            let attr = NSAttributedString(string: text, attributes: [
                .init(kCTParagraphStyleAttributeName as String): paragraph,
                .init(kCTFontAttributeName as String): CTFontCreateWithName("Baskerville" as CFString, size, nil),
                .init(kCTForegroundColorAttributeName as String): Self.color(color)])
            let fs = CTFramesetterCreateWithAttributedString(attr)
            let path = CGPath(rect: CGRect(x: 0, y: 0, width: rect.width*scale, height: rect.height*scale), transform: nil)
            let f = CTFramesetterCreateFrame(fs, CFRange(), path, nil)
            if CTFrameGetVisibleStringRange(f).length == attr.length {
                let lines = CTFrameGetLines(f) as! [CTLine]
                guard !lines.isEmpty else { return }
                var origins = [CGPoint](repeating: .zero, count: lines.count)
                CTFrameGetLineOrigins(f, CFRange(), &origins)
                var bounds = CGRect.null
                for (line, origin) in zip(lines, origins) {
                    let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                    bounds = bounds.union(box.offsetBy(dx: origin.x, dy: origin.y))
                }
                guard !bounds.isNull else { return }
                c.saveGState()
                c.translateBy(x: trailing ? rect.maxX - bounds.maxX/scale : rect.minX,
                              y: rect.midY - bounds.midY/scale)
                c.scaleBy(x: 1/scale, y: 1/scale)
                c.textMatrix = .identity
                CTFrameDraw(f, c)
                c.restoreGState()
                return
            }
            scale *= 1.2
        }
    }

    private func sign(context c: CGContext, lane: CGRect, dark: Bool) throws {
        let s = design.signature
        let height = min(lane.height*0.57, 56*unit)*s.size/100
        guard height > 0, s.opacity >= 15 else { throw FrameProblem.invisible }
        func position(_ width: CGFloat) throws -> CGRect {
            guard width <= lane.width, height <= lane.height*0.93 else { throw FrameProblem.overflow }
            return CGRect(x: lane.minX+(lane.width-width)*CGFloat(s.alignment)/2, y: lane.midY-height/2, width: width, height: height)
        }
        c.setAlpha(s.opacity/100)
        if let png = s.png {
            guard let src = CGImageSourceCreateWithData(png as CFData, nil),
                  let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw FrameProblem.signature }
            c.draw(img, in: try position(height*CGFloat(img.width)/CGFloat(img.height)))
            return
        }
        let seal = s.effect == 4
        guard seal || s.tone == 0 || (s.tone == 1) == dark else { throw FrameProblem.invisible }
        let fonts = ["SnellRoundhand", "BrushScriptMT", "Didot", "HelveticaNeue-Light", "STSongti-SC-Bold", "Baskerville-Bold"]
        let attr = NSAttributedString(string: s.text, attributes: [
            .init(kCTFontAttributeName as String): CTFontCreateWithName(fonts[s.effect] as CFString, height*0.78, nil),
            .init(kCTKernAttributeName as String): s.effect == 3 ? height*0.18 : 0,
            .init(kCTForegroundColorFromContextAttributeName as String): true])
        let line = CTLineCreateWithAttributedString(attr)
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            // 检查排版后实际采用的字体，保留正常的中英混排回退。LastResort 的方框也有非零字形编号。
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            let name = CTFontCopyPostScriptName(font) as String
            if name == "LastResort" || name == ".LastResort" { throw FrameProblem.missing }
            var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
            if glyphs.isEmpty { continue }
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            if glyphs.contains(0) { throw FrameProblem.missing }
        }
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard bounds.width > 0, bounds.height > 0 else { throw FrameProblem.missing }
        let ratio = min(1, height*0.79/bounds.height)
        let r = try position(bounds.width*ratio + (seal ? height*0.38 : 0))
        if seal {
            c.setFillColor(Self.color(0xb23829))
            c.fill(r)
            c.setLineWidth(height*0.018)
            c.setStrokeColor(Self.color(0xffefdb))
            c.stroke(r.insetBy(dx: height*0.06, dy: height*0.06))
        }
        c.translateBy(x: r.midX, y: r.midY)
        c.scaleBy(x: ratio, y: ratio)
        c.textMatrix = .identity
        if s.effect == 5 {
            c.setFillColor(Self.color(dark ? 0x161616 : 0xffffff))
            c.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY-height*0.05)
            CTLineDraw(line, c)
        }
        c.setFillColor(Self.color(seal || dark ? 0xfffaf2 : 0x221f1b))
        c.textPosition = CGPoint(x: -bounds.midX, y: -bounds.midY)
        CTLineDraw(line, c)
        if s.effect == 1 {
            c.fill(CGRect(x: -bounds.width/2, y: -height*0.46, width: bounds.width, height: height*0.03))
        }
    }

    static func png(_ image: CGImage) throws -> Data {
        let bytes = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
            throw FrameProblem.encoding
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw FrameProblem.encoding }
        return bytes as Data
    }
}
