import CoreGraphics
import CoreText
import SwiftUI

/// 照片上的拍摄日期。放映窗口和导出短片都从这里画，样子只有一份（VX2-13）。
/// 坐标原点在左下。尺寸以 1920 × 1080 的画面为准，unit 是相对它的倍数。
nonisolated enum DateMark {
    static let film = "Menlo-Bold"
    static let hand = "BradleyHandITCTT-Bold"

    // MARK: 相机

    static let digitHeight: CGFloat = 25

    /// 照片自己的右下角。照片窄得放不下时移到屏幕右下角（VA6-40）
    static func digits(_ c: CGContext, _ date: PhotoDate, photo: CGRect, screen: CGRect, unit: CGFloat = 1) {
        let h = digitHeight * unit
        let (path, width) = digitPath(date, height: h)
        let right = 34 * unit, bottom = 30 * unit
        let area = corner(photo, in: screen, needs: CGSize(width: width + 2 * right, height: h + 2 * bottom))
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: area.maxX - right - width, y: area.minY + bottom)
        c.concatenate(CGAffineTransform(a: 1, b: 0, c: 0.09, d: 1, tx: 0, ty: 0))
        // 先铺一层很淡的暗影，再压一圈深色细边，亮照片上也读得出
        c.saveGState()
        shadow(c, blur: 20 * unit, color(0x1a0800, 0.8))
        c.setFillColor(color(0x3a1200))
        c.addPath(path)
        c.fillPath()
        c.restoreGState()
        c.setLineWidth(5 * unit)
        c.setLineJoin(.round)
        c.setStrokeColor(color(0x431400, 0.72))
        c.addPath(path)
        c.strokePath()
        c.setFillColor(color(0xff9a3d))
        c.addPath(path)
        c.fillPath()
    }

    /// 年、月、日之间空半个字，不用点和斜杠
    private static func digitPath(_ date: PhotoDate, height h: CGFloat) -> (CGPath, CGFloat) {
        let w = h * 0.54, gap = h * 0.22, space = h * 0.5
        let path = CGMutablePath()
        var x: CGFloat = 0
        for (i, part) in date.parts.enumerated() {
            if i > 0 { x += space }
            for digit in part.compactMap(\.wholeNumberValue) {
                path.addPath(segments(digit, width: w, height: h), transform: CGAffineTransform(translationX: x, y: 0))
                x += w + gap
            }
        }
        return (path, max(0, x - gap))
    }

    /// 七段数码，每段两头削尖
    private static func segments(_ digit: Int, width w: CGFloat, height h: CGFloat) -> CGPath {
        let lit = ["abcdef", "bc", "abged", "abgcd", "fgbc", "afgcd", "afgedc", "abc", "abcdefg", "abcdfg"][digit]
        let t = h * 0.15, e = t * 0.14, s = t / 2
        let l = s, r = w - s, lo = s, mid = h / 2, hi = h - s
        let path = CGMutablePath()
        func flat(_ y: CGFloat) {
            path.addLines(between: [CGPoint(x: l + e, y: y), CGPoint(x: l + e + s, y: y + s), CGPoint(x: r - e - s, y: y + s),
                                    CGPoint(x: r - e, y: y), CGPoint(x: r - e - s, y: y - s), CGPoint(x: l + e + s, y: y - s)])
            path.closeSubpath()
        }
        func upright(_ x: CGFloat, _ a: CGFloat, _ b: CGFloat) {
            path.addLines(between: [CGPoint(x: x, y: a + e), CGPoint(x: x + s, y: a + e + s), CGPoint(x: x + s, y: b - e - s),
                                    CGPoint(x: x, y: b - e), CGPoint(x: x - s, y: b - e - s), CGPoint(x: x - s, y: a + e + s)])
            path.closeSubpath()
        }
        for segment in lit {
            switch segment {
            case "a": flat(hi)
            case "b": upright(r, mid, hi)
            case "c": upright(r, lo, mid)
            case "d": flat(lo)
            case "e": upright(l, lo, mid)
            case "f": upright(l, mid, hi)
            default: flat(mid)
            }
        }
        return path
    }

    // MARK: 放映机

    static let filmSize: CGFloat = 26

    /// 曝在照片自己的右下角，不落到模糊边上（VA6-41）
    static func exposure(_ c: CGContext, _ date: PhotoDate, photo: CGRect, gate: CGRect, unit: CGFloat = 1) {
        let size = filmSize * unit
        let line = text(date.dotted, font: film, size: size, ink: 0xffc46b)
        let area = corner(photo, in: gate, needs: CGSize(width: width(line) + 80 * unit, height: 96 * unit))
        let point = CGPoint(x: area.maxX - 40 * unit - width(line), y: area.minY + 48 * unit)
        // 最后两层叠成深色细边，雪地和白墙上也读得出
        for (blur, ink) in [(CGFloat(16), color(0x140800, 0.7)), (5, color(0x3a1500, 0.95)), (5, color(0x3a1500, 0.95))] {
            c.saveGState()
            shadow(c, blur: blur * unit, ink)
            draw(c, line, left: point.x, middle: point.y)
            c.restoreGState()
        }
    }

    // MARK: 悬影

    /// 手写在相纸下边靠右。原点在白边左端的中线上，返回日期占的宽，题注据此让位（VA6-42）
    @discardableResult
    static func note(_ c: CGContext, _ date: PhotoDate, width room: CGFloat, foot: CGFloat, smallest: CGFloat = 0) -> CGFloat {
        // 小窗口里不小于 smallest，也不超出白边
        let size = min(foot * 0.98, max(foot * 0.84, smallest))
        let line = text(date.dotted, font: hand, size: size, ink: 0x3c3931)
        // 1080 高的画面里白边约 29.4，字离照片右沿 8
        draw(c, line, left: room - foot * 8 / 29.4 - width(line), middle: 0)
        return width(line) + 4
    }

    // MARK: 环幕

    static let wallFont = "PingFangSC-Light"

    /// 写在照片上方的展墙上（VA6-45）。photo 是中间照片，top 是画面上沿，都是左下原点。
    /// 1920 × 1080 时字号 80、中线离上沿 70；窗口里按照片上面空多少、照片多宽来缩
    static func wall(_ c: CGContext, _ level: PhotoDateCue.Level, photo: CGRect, top: CGFloat, chinese: Bool = PhotoDate.chinese) {
        let words = level.date.words(chinese: chinese), size = min((top - photo.maxY) * 0.6, photo.width / 15.24)
        guard size > 0 else { return }
        let year = (words.year, 0x8b8371), rest = (words.rest, 0xc9bea6)
        var x = photo.minX - size * 0.05
        // 中文先年后月，英文先月后年，年份总是暗一点
        for (string, ink) in chinese ? [year, rest] : [rest, year] {
            let line = text(string, font: wallFont, size: size, ink: ink)
            c.saveGState()
            c.setTextDrawingMode(.clip)
            put(c, line, x: x, middle: photo.maxY + size * 0.79, font: wallFont, size: size)
            // 离灯近的地方亮，往外变暗
            let tones = [color(ink, 0.5 * level.alpha), color(ink, 0.82 * level.alpha)]
            if let light = CGGradient(colorsSpace: nil, colors: tones as CFArray, locations: nil) {
                c.drawLinearGradient(light, start: CGPoint(x: photo.minX, y: 0), end: CGPoint(x: photo.midX, y: 0),
                                     options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            c.restoreGState()
            x += width(line) + size * 0.325
        }
    }

    // MARK: 无特效

    /// 字下面的平均亮度超过它就用深灰字，字后面垫一团亮雾
    static let titleBright: CGFloat = 0.6

    /// 无特效的字放在哪、多大（VA6-47）
    struct Title {
        /// 字和底限在这一块里：照片，或照片太窄时的整块画面
        let area: CGRect
        let x, middle, yearMiddle, size, yearSize, width: CGFloat
        /// 量亮度的那一块
        let sample: CGRect
        /// 月日笔画占的地方，控制条碰到它才让（VA6-52）
        let ink: CGRect

        init(_ date: PhotoDate, photo: CGRect, screen: CGRect, unit u: CGFloat = 1, chinese: Bool = PhotoDate.chinese) {
            let rest = date.words(chinese: chinese).rest
            let full = DateMark.width(DateMark.text(rest, font: wallFont, size: 104 * u, ink: 0))
            let fit = (photo.width - 104 * u) / max(full, 1)
            // 先缩小，最小缩到六成；还放不下就移到画面左下角，用原来的字号
            let roomy = fit >= 0.6 && photo.height >= 300 * u, scale = roomy ? min(1, fit) : 1
            area = roomy ? photo : screen
            x = area.minX + 52 * u
            size = 104 * u * scale
            yearSize = max(12, 34 * u)
            width = full * scale
            middle = area.minY + 150 * u
            yearMiddle = middle + max((28 + 52 * scale) * u, size * 0.42 + yearSize * 0.75)
            sample = CGRect(x: x, y: area.minY + 96 * u, width: width, height: 150 * u)
            let bounds = CTLineGetBoundsWithOptions(DateMark.text(rest, font: wallFont, size: size, ink: 0), [.useGlyphPathBounds])
            let base = middle - DateMark.digitMiddle(wallFont, size)
            ink = CGRect(x: x, y: base + bounds.minY, width: width, height: bounds.height)
        }
    }

    /// 换月时在照片左下出现一次（VA6-47）
    static func title(_ c: CGContext, _ level: PhotoDateCue.Level, photo: CGRect, screen: CGRect, bright: Bool, unit u: CGFloat = 1,
                      chinese: Bool = PhotoDate.chinese) {
        let spot = Title(level.date, photo: photo, screen: screen, unit: u, chinese: chinese)
        let words = level.date.words(chinese: chinese), ink = bright ? 0x1c2222 : 0xffffff
        c.saveGState()
        defer { c.restoreGState() }
        // 底只画在照片里
        c.saveGState()
        c.clip(to: spot.area)
        if bright {
            c.setAlpha(level.alpha)
            c.translateBy(x: spot.x + spot.width / 2, y: (spot.middle + spot.yearMiddle) / 2 - 8 * u)
            c.scaleBy(x: spot.width / 2 + 190 * u, y: 210 * u)
            glow(c, 0xf7f9f8, [(0, 0.6), (0.35, 0.52), (0.6, 0.3), (0.82, 0.08), (1, 0)])
        } else {
            c.setAlpha(level.alpha * 0.94)
            c.translateBy(x: spot.area.minX, y: spot.area.minY)
            c.scaleBy(x: 640 * u, y: 400 * u)
            glow(c, 0, [(0, 0.42), (0.5, 0.2), (1, 0)])
        }
        c.restoreGState()
        c.setAlpha(level.alpha * (bright ? 0.84 : 0.94))
        if !bright { shadow(c, blur: 14 * u, color(0, 0.4)) }
        let regular = "PingFangSC-Regular", font = bright ? regular : wallFont
        put(c, text(words.year, font: regular, size: spot.yearSize, ink: ink), x: spot.x + 5 * u, middle: spot.yearMiddle, font: regular, size: spot.yearSize)
        put(c, text(words.rest, font: font, size: spot.size, ink: ink), x: spot.x, middle: spot.middle, font: font, size: spot.size)
    }

    private static func glow(_ c: CGContext, _ rgb: Int, _ stops: [(CGFloat, CGFloat)]) {
        guard let light = CGGradient(colorsSpace: nil, colors: stops.map { color(rgb, $0.1) } as CFArray, locations: stops.map(\.0)) else { return }
        c.drawRadialGradient(light, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
    }

    /// 按数字的高度居中，年份和月份同一条基线。中文的“月”和英文的 p、y 不会把整行顶高
    private static func put(_ c: CGContext, _ line: CTLine, x: CGFloat, middle: CGFloat, font: String, size: CGFloat) {
        c.textMatrix = .identity
        c.textPosition = CGPoint(x: x, y: middle - digitMiddle(font, size))
        CTLineDraw(line, c)
    }

    private static func digitMiddle(_ font: String, _ size: CGFloat) -> CGFloat {
        CTLineGetBoundsWithOptions(text("0", font: font, size: size, ink: 0), [.useGlyphPathBounds]).midY
    }

    /// 照片上那一块亮不亮。area 和 photo 是同一套左下原点坐标，turns 是照片顺时针转了几个 90 度
    static func isBright(_ image: CGImage, turns: Int = 0, photo: CGRect, area: CGRect) -> Bool {
        let spot = area.intersection(photo)
        guard !spot.isEmpty, photo.width > 0, photo.height > 0 else { return false }
        var r = CGRect(x: (spot.minX - photo.minX) / photo.width, y: (photo.maxY - spot.maxY) / photo.height,
                       width: spot.width / photo.width, height: spot.height / photo.height)
        // 画面上的位置转回原图里的位置，左上原点
        switch ((turns % 4) + 4) % 4 {
        case 1: r = CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width)
        case 2: r = CGRect(x: 1 - r.maxX, y: 1 - r.maxY, width: r.width, height: r.height)
        case 3: r = CGRect(x: 1 - r.maxY, y: r.minX, width: r.height, height: r.width)
        default: break
        }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        guard let cut = image.cropping(to: CGRect(x: r.minX * w, y: r.minY * h, width: r.width * w, height: r.height * h)) else { return false }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        c.interpolationQuality = .high
        c.draw(cut, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (0.2126 * CGFloat(pixel[0]) + 0.7152 * CGFloat(pixel[1]) + 0.0722 * CGFloat(pixel[2])) / 255 > titleBright
    }

    // MARK: 公用

    /// 日期放在照片里。照片太窄或太扁放不下时，改用整块画面的角
    private static func corner(_ photo: CGRect, in screen: CGRect, needs: CGSize) -> CGRect {
        photo.width >= needs.width && photo.height >= needs.height ? photo : screen
    }

    private static func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor { FrameComposition.color(rgb, alpha: alpha) }

    /// Quartz 的阴影不跟着画布缩放，按当前倍数换算，4K 和预览才一样
    private static func shadow(_ c: CGContext, blur: CGFloat, _ ink: CGColor) {
        let m = c.ctm
        c.setShadow(offset: .zero, blur: blur * sqrt(abs(m.a * m.d - m.b * m.c)), color: ink)
    }

    private static func text(_ string: String, font: String, size: CGFloat, ink: Int) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color(ink)
        ]))
    }

    static func width(_ line: CTLine) -> CGFloat { CTLineGetTypographicBounds(line, nil, nil, nil) }

    private static func draw(_ c: CGContext, _ line: CTLine, left: CGFloat, middle: CGFloat) {
        let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
        c.textMatrix = .identity
        c.textPosition = CGPoint(x: left, y: middle - bounds.midY)
        CTLineDraw(line, c)
    }
}

/// 放映窗口里的日期层。画法和短片同一份，只把坐标翻成左下原点
struct DateMarkLayer<Mark>: View {
    let date: Mark?
    let draw: (CGContext, Mark, CGSize) -> Void

    var body: some View {
        if let date {
            Canvas { context, size in
                context.withCGContext { c in
                    c.translateBy(x: 0, y: size.height)
                    c.scaleBy(x: 1, y: -1)
                    draw(c, date, size)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
