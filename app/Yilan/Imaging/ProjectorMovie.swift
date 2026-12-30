import CoreGraphics
import CoreText
import Foundation

extension MovieRenderer {
    /// 与窗口内的放映机共用片门、片号、牵引曲线。Quartz 的原点在左下角。
    func projectorMovie(_ c: CGContext, from: Int, to: Int, elapsed: Double) throws {
        c.saveGState()
        defer { c.restoreGState() }
        let layout = ProjectorLayout(size: canvas.size)
        let pass = ProjectorPass(elapsed: from == to || plan.reduceMotion ? ProjectorPass.duration : elapsed)
        let gate = CGRect(x: canvas.midX - layout.gate.width / 2, y: canvas.midY - layout.gate.height / 2,
                          width: layout.gate.width, height: layout.gate.height)
        backdrop(c, center: 0x402e20, edge: 0x090806)
        c.saveGState()
        c.translateBy(x: gate.minX - layout.rim, y: gate.minY - layout.lip)
        c.setShadow(offset: .zero, blur: 39, color: color(0xffb66c, 0.32 * pass.haze))
        c.setFillColor(color(0x130d09))
        c.fill(CGRect(origin: .zero, size: layout.mount))
        c.setShadow(offset: .zero, blur: 0, color: nil)
        layout.drawMount(c, number: to + 1, travel: pass.pull, codeOpacity: pass.codeOpacity)
        c.restoreGState()

        c.clip(to: gate)
        let distance = gate.height * 1.04
        if from != to && pass.pull < 1 {
            let prior = try mounted(from, size: gate.size)
            project(c, image: prior, in: gate.offsetBy(dx: 0, dy: distance * pass.pull), blur: 4 * pass.pull)
        }
        if pass.pull > 0 {
            let image = try mounted(to, size: gate.size)
            let position = gate.offsetBy(dx: 0, dy: distance * (pass.pull - 1))
            project(c, image: image, in: position, blur: pass.blur)
            if pass.exposure < 1 {
                c.setFillColor(color(0, 1 - pass.exposure))
                c.fill(position)
            }
        }
        if pass.shutter > 0 {
            c.setAlpha(pass.shutter)
            let blades = [color(0x080705), color(0x21140d), color(0x130d09)]
            if let gradient = CGGradient(colorsSpace: nil, colors: blades as CFArray, locations: nil) {
                c.drawLinearGradient(gradient, start: CGPoint(x: gate.midX, y: gate.maxY),
                                     end: CGPoint(x: gate.midX, y: gate.minY), options: [])
            }
        }
    }

    /// 只为离焦段生成低分辨率投影。最后一段混回原图，4K 停片不经过缩小或模糊。
    private func project(_ c: CGContext, image: CGImage, in rect: CGRect, blur: CGFloat) {
        let opacity = min(1, blur)
        let step = max(3.2, blur * 2.6)
        let width = max(1, Int(rect.width / step)), height = max(1, Int(rect.height / step))
        guard blur > 0.03, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let soft = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            c.draw(image, in: rect)
            return
        }
        soft.interpolationQuality = .medium
        soft.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let projected = soft.makeImage() else { c.draw(image, in: rect); return }
        if opacity < 1 { c.draw(image, in: rect) }
        c.saveGState()
        c.interpolationQuality = .medium
        c.setAlpha(opacity)
        c.draw(projected, in: rect)
        c.restoreGState()
    }
}

/// 主窗口和导出从同一片门几何绘制，边框位置以片门外缘的左下角为原点。
extension ProjectorLayout {
    var mount: CGSize { CGSize(width: gate.width + 2 * rim, height: gate.height + 2 * lip) }

    func drawMount(_ c: CGContext, number: Int, travel: CGFloat, codeOpacity: Double) {
        guard gate.width > 0, gate.height > 0 else { return }
        c.saveGState()
        defer { c.restoreGState() }
        let color = FrameComposition.color
        let outer = CGRect(origin: .zero, size: mount)
        let outline = CGPath(roundedRect: outer, cornerWidth: 5, cornerHeight: 5, transform: nil)
        c.addPath(outline)
        c.clip()
        let bronze = [0x161310, 0x281a10, 0x392417, 0x261911, 0x110f0d].map { color($0, 1) }
        if let gradient = CGGradient(colorsSpace: nil, colors: bronze as CFArray, locations: nil) {
            c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: outer.height), end: .zero, options: [])
        }
        let edge = color(0xfac191, 0.14), dark = color(0x070504, 1)
        let band = min(0.22, rim * 1.5 / outer.width)
        if let gradient = CGGradient(colorsSpace: nil, colors: [edge, dark, dark, edge] as CFArray,
                                     locations: [0, band, 1 - band, 1]) {
            c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: outer.width, y: 0), options: [])
        }
        c.setStrokeColor(color(0, 0.58))
        c.setLineWidth(6)
        c.addPath(outline)
        c.strokePath()
        c.setStrokeColor(color(0xfac191, 0.22))
        c.setLineWidth(2)
        c.addPath(outline)
        c.strokePath()
        if rim > 6 && lip > 4 {
            c.setStrokeColor(color(0xfac191, 0.15))
            c.setLineWidth(1)
            c.addPath(CGPath(roundedRect: outer.insetBy(dx: 3, dy: 3), cornerWidth: 2, cornerHeight: 2, transform: nil))
            c.strokePath()
        }
        let area = CGRect(origin: CGPoint(x: rim, y: lip), size: gate)
        c.saveGState()
        c.setShadow(offset: .zero, blur: 9, color: color(0xffce85, 0.28))
        c.setStrokeColor(color(0x926241, 0.52))
        c.setLineWidth(2)
        c.addPath(CGPath(roundedRect: area, cornerWidth: 4, cornerHeight: 4, transform: nil))
        c.strokePath()
        c.restoreGState()
        c.clip(to: CGRect(x: 0, y: lip, width: outer.width, height: gate.height))
        drawHoles(c, travel: travel)
        guard gate.height >= 120, rim >= 21 else { return }
        c.setAlpha(codeOpacity)
        for right in [false, true] {
            c.saveGState()
            c.translateBy(x: right ? area.maxX + rim * 0.245 : area.minX - rim * 0.245, y: area.midY)
            c.rotate(by: right ? -.pi / 2 : .pi / 2)
            drawCode(c, code: String(format: "%02d", number) + (right ? "A" : ""))
            c.restoreGState()
        }
    }

    private func drawHoles(_ c: CGContext, travel: CGFloat) {
        let color = FrameComposition.color
        let pitch = gate.height / 9
        let w = rim * 0.27
        let h = min(pitch * 0.47, max(9, gate.height * 0.024), 17)
        let colors = [0xbc9568, 0xffefd0, 0xd3b182].map { color($0, 1) }
        guard let lamp = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil) else { return }
        // 两侧与片芯同步移动三格，第三格稍亮的节奏在停片时闭合。
        for row in -3...11 {
            let y = (CGFloat(row) + 0.5 - travel * 3) * pitch
            guard y > -h, y < gate.height + h else { continue }
            let alpha = min(1, max(0, min(y, gate.height - y) / (gate.height * 0.03)))
            for x in [rim * 0.3, mount.width - rim * 0.3] {
                let rect = CGRect(x: x - w / 2, y: gate.height + lip - y - h / 2, width: w, height: h)
                let hole = CGPath(roundedRect: rect, cornerWidth: w * 0.19, cornerHeight: w * 0.19, transform: nil)
                c.saveGState()
                c.setAlpha(alpha)
                c.setFillColor(color(0xffaf54, 0.28))
                c.setShadow(offset: .zero, blur: w * 0.8, color: color(0xffaf54, 0.68))
                c.addPath(hole)
                c.fillPath()
                c.setShadow(offset: .zero, blur: 0, color: nil)
                c.setStrokeColor(color(0, 0.8))
                c.setLineWidth(2)
                c.addPath(hole)
                c.strokePath()
                c.addPath(hole)
                c.clip()
                c.setAlpha(alpha * (row.isMultiple(of: 3) ? 0.65 : 0.54))
                c.drawLinearGradient(lamp, start: CGPoint(x: x, y: rect.maxY), end: CGPoint(x: x, y: rect.minY), options: [])
                c.restoreGState()
            }
        }
    }

    private func drawCode(_ c: CGContext, code: String) {
        let pt = min(10, rim * 0.24, gate.height / 19)
        let edge = gate.height * 0.45
        let ink = FrameComposition.color(0xebb663, alpha: 0.72)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Menlo-Bold" as CFString, pt, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
            NSAttributedString.Key(kCTKernAttributeName as String): pt * 0.13
        ]
        c.textMatrix = .identity
        c.setFillColor(ink)
        for label in ["YILAN 35", code] {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: label, attributes: attrs))
            let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
            let x = label == code ? edge - bounds.maxX : -edge - bounds.minX
            c.textPosition = CGPoint(x: x, y: -bounds.midY)
            CTLineDraw(line, c)
            if label == code {
                c.move(to: CGPoint(x: x - pt * 0.7, y: 0))
                c.addLine(to: CGPoint(x: x - pt * 1.35, y: -pt * 0.35))
                c.addLine(to: CGPoint(x: x - pt * 1.35, y: pt * 0.35))
                c.fillPath()
            }
        }
        if gate.height >= 190 {
            let ticks = min(15, Int(gate.height / 54))
            for i in -ticks...ticks {
                c.fill(CGRect(x: CGFloat(i) * 2.6, y: -2, width: i.isMultiple(of: 3) ? 1.7 : 0.8, height: 4))
            }
        }
    }
}
