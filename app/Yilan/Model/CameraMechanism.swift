import CoreGraphics
import CoreText
import Foundation

/// 机身源图坐标，原点在左上。窗口和短片使用同一套光闸、表盘与计数窗。
nonisolated struct CameraMechanism {
    static let body = CGRect(x: 0, y: 0, width: 1727, height: 911)
    static let screen = CGRect(x: 98, y: 194, width: 1164, height: 626)
    static let dial = CGPoint(x: 1468, y: 412)
    static let keys = CGRect(x: 1358, y: 604, width: 220, height: 88)
    static let shutter = CGRect(x: 1391, y: 0, width: 154, height: 59)
    static let duration = 0.48
    static func scale(in size: CGSize) -> CGFloat {
        max(0, min(size.width / body.width, size.height / body.height) * 0.96)
    }

    let previous: Int
    let next: Int
    let turn: CGFloat
    let angle: CGFloat
    let exposure: CGFloat
    let direction: CGFloat

    /// 计数从 1 开始。拨轮采用连续刻度，跨过最后一张只转一格。
    init(previous: Int, next: Int, turn: CGFloat, origin: CGFloat, target: CGFloat, reduced: Bool) {
        let t: CGFloat = reduced ? 1 : min(1, max(0, turn))
        self.turn = t
        self.previous = previous
        self.next = next
        direction = target < origin ? -1 : 1
        let ease = 1 - pow(1 - t, 3) + 0.065 * sin(.pi * t)
        angle = reduced ? 0 : origin + (target - origin) * ease
        exposure = t > 0 && t < 1 ? pow(sin(.pi * t), 3) : 0
    }

    func draw(in c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        curtain(c)
        trigger(c)
        rocker(c)
        counter(c)
        wheel(c)
    }

    private func ink(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }

    private func metal(_ c: CGContext, _ path: CGPath, _ colors: [Int], horizontal: Bool = false) {
        guard let gradient = CGGradient(colorsSpace: nil, colors: colors.map { ink($0) } as CFArray,
                                        locations: nil) else { return }
        let rect = path.boundingBoxOfPath
        c.saveGState()
        c.addPath(path)
        c.clip()
        c.drawLinearGradient(gradient, start: rect.origin,
                             end: CGPoint(x: horizontal ? rect.maxX : rect.minX + rect.width * 0.18,
                                          y: horizontal ? rect.minY : rect.maxY),
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }

    private func curtain(_ c: CGContext) {
        guard exposure > 0 else { return }
        let frame = Self.screen
        let center = frame.minY + frame.height * (turn * 1.6 - 0.3)
        let tones = [ink(0, 0), ink(0x0a0c0b, 0.09), ink(0x0a0b0b, 0.42),
                     ink(0x1d201e, 0.30), ink(0, 0)]
        c.saveGState()
        c.clip(to: frame)
        c.setFillColor(ink(0x070a09, exposure * 0.14))
        c.fill(frame)
        if let gradient = CGGradient(colorsSpace: nil, colors: tones as CFArray, locations: nil) {
            c.setAlpha(exposure)
            c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: center - 200),
                                 end: CGPoint(x: 0, y: center + 200), options: [])
        }
        c.restoreGState()
    }

    private func trigger(_ c: CGContext) {
        let outer = Self.shutter.offsetBy(dx: 0, dy: exposure * 3)
        let frame = CGPath(roundedRect: outer, cornerWidth: 17, cornerHeight: 17, transform: nil)
        metal(c, frame, [0x363630, 0xf4f1e4, 0x99978c, 0xddd9c5, 0x464642], horizontal: true)
        let cap = CGPath(roundedRect: outer.insetBy(dx: 8, dy: 6), cornerWidth: 13, cornerHeight: 13, transform: nil)
        metal(c, cap, [0x65120d, 0xf05135, 0xb72d1e, 0xd84227, 0x6a0a05], horizontal: true)
        c.saveGState()
        c.addPath(cap)
        c.clip()
        let tones = [ink(0xffedd6, 0.6), ink(0xffc0a0, 0.08), ink(0, 0), ink(0x150000, 0.52)]
        if let light = CGGradient(colorsSpace: nil, colors: tones as CFArray, locations: nil) {
            c.drawLinearGradient(light, start: .init(x: 0, y: outer.minY + 6),
                                 end: .init(x: 0, y: outer.maxY - 6), options: [])
        }
        c.restoreGState()
        c.addPath(cap)
        c.setLineWidth(2)
        c.setStrokeColor(ink(0x4a2e26))
        c.strokePath()
    }

    private func rocker(_ c: CGContext) {
        let box = Self.keys
        let surface = CGPath(roundedRect: box, cornerWidth: 44, cornerHeight: 44, transform: nil)
        metal(c, surface, [0x6d706a, 0x353936, 0x202321, 0x121615])
        c.setFillColor(ink(0x050707))
        c.fill(CGRect(x: box.midX - 3, y: box.minY, width: 6, height: box.height))
        c.setLineWidth(4.5)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.setStrokeColor(ink(0xeee8d8))
        for side: CGFloat in [-1, 1] {
            let x = box.midX + 54 * side
            c.move(to: CGPoint(x: x - 5 * side, y: box.midY - 13))
            c.addLine(to: CGPoint(x: x + 7 * side, y: box.midY))
            c.addLine(to: CGPoint(x: x - 5 * side, y: box.midY + 13))
            c.strokePath()
        }
    }

    private func counter(_ c: CGContext) {
        let box = CGRect(x: 1388, y: 743, width: 160, height: 58)
        let digits = max(3, String(next).count, turn < 1 ? String(previous).count : 0)
        let width = min(29, (box.width - 10) / CGFloat(digits))
        let size = min(43, width * 1.49)
        let font = CTFontCreateWithName("Menlo" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink(0xf7bb6f)
        ]
        func number(_ value: Int) -> [Character] {
            Array(String(repeating: "0", count: max(0, digits - String(value).count)) + String(value))
        }
        let before = number(previous), after = number(next)
        func paint(_ digit: Character, _ x: CGFloat, _ y: CGFloat) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(digit), attributes: attributes))
            let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
            c.textPosition = CGPoint(x: x - bounds.midX, y: y - bounds.midY)
            CTLineDraw(line, c)
        }
        c.saveGState()
        c.clip(to: box)
        c.translateBy(x: box.midX, y: box.midY)
        c.scaleBy(x: 1, y: -1)
        c.textMatrix = .identity
        c.setShadow(offset: .zero, blur: 7, color: ink(0xff922c, 0.4))
        for i in 0..<digits {
            let x = (CGFloat(i) - CGFloat(digits - 1) / 2) * width
            if before[i] == after[i] || turn == 1 {
                paint(after[i], x, 0)
            } else {
                let t = min(1, max(0, (turn - CGFloat(digits - 1 - i) * 0.022) / 0.8))
                let position = t * t * (3 - 2 * t)
                paint(before[i], x, direction * 54 * position)
                paint(after[i], x, direction * 54 * (position - 1))
            }
        }
        c.restoreGState()
    }

    private func wheel(_ c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: Self.dial.x, y: Self.dial.y)
        func disc(_ r: CGFloat) -> CGPath {
            CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
        }
        metal(c, disc(150), [0xf2f1e5, 0x89857e, 0xeee8d8, 0x55544f, 0xc3beb1, 0x746f69])
        c.rotate(by: angle * .pi / 180)
        metal(c, disc(141), [0x89857e, 0xe5dfd1, 0x55544f, 0xefe9d8, 0x746f69, 0xebe7da, 0x4f4f49])
        c.setLineCap(.butt)
        func marks(count: Int, inner: CGFloat, outer: CGFloat, width: CGFloat, color: CGColor) {
            c.setLineWidth(width)
            c.setStrokeColor(color)
            c.saveGState()
            for _ in 0..<count {
                c.move(to: CGPoint(x: 0, y: -inner))
                c.addLine(to: CGPoint(x: 0, y: -outer))
                c.rotate(by: 2 * .pi / CGFloat(count))
            }
            c.strokePath()
            c.restoreGState()
        }
        marks(count: 120, inner: 130, outer: 141, width: 2.1, color: ink(0x151511, 0.75))
        c.rotate(by: .pi / 120)
        marks(count: 120, inner: 130, outer: 141, width: 1.6, color: ink(0xfffef8, 0.56))
        c.rotate(by: -.pi / 120)
        metal(c, disc(129), [0x303532, 0x0c0d0d])
        marks(count: 24, inner: 111, outer: 128, width: 2.5, color: ink(0xeee5cf))
        metal(c, disc(106), [0x212825, 0x474b44, 0x181c1b, 0x30322e, 0x141615, 0x484941, 0x1b211e])
        c.setStrokeColor(ink(0xe7eedc, 0.085))
        c.setLineWidth(1)
        for i in stride(from: 7, through: 103, by: 3) {
            c.addPath(disc(CGFloat(i)))
        }
        c.strokePath()
        c.setFillColor(ink(0xfcbd69))
        c.fillEllipse(in: CGRect(x: -6, y: -96, width: 12, height: 12))
    }
}
