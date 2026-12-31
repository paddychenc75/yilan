import CoreGraphics
import CoreImage
import CoreText
import Foundation

/// 照片、相纸、题注和吊线共用同一个透视变换。局部坐标从左上开始，输出到 Quartz 左下原点。
private struct GalleryPlane {
    let frame: CGSize
    let center: CGPoint
    let scale, depth: CGFloat
    private let cr, sr, cy, sy: CGFloat

    init(canvas: CGRect, frame: CGSize, offset: CGPoint, scale: CGFloat, depth: CGFloat, yaw: Double, roll: Double = 0) {
        self.frame = frame
        center = CGPoint(x: canvas.midX + offset.x, y: canvas.midY - offset.y)
        self.scale = scale
        self.depth = depth
        cr = cos(roll * .pi / 180)
        sr = sin(roll * .pi / 180)
        cy = cos(yaw * .pi / 180)
        sy = sin(yaw * .pi / 180)
    }

    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let dx = (x - frame.width / 2) * scale
        let dy = (y - frame.height / 2) * scale
        let u = dx * cr - dy * sr
        let v = dx * sr + dy * cr
        let perspective = depth / max(1, depth + u * sy)
        return CGPoint(x: center.x + u * cy * perspective, y: center.y - v * perspective)
    }

    func corners(_ rect: CGRect) -> [CGPoint] {
        [point(rect.minX, rect.minY), point(rect.maxX, rect.minY),
         point(rect.maxX, rect.maxY), point(rect.minX, rect.maxY)]
    }

    func surface(_ rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: corners(rect))
        path.closeSubpath()
        return path
    }
}

extension MovieRenderer {
    /// 短片是一段有限的展墙，首尾不借用另一端补空位。交接时依镜头距离从后向前绘制。
    func galleryMovie(_ c: CGContext, position: CGFloat, current: Int, opacity: CGFloat,
                      suspended: Bool, wall: [PhotoDateCue.Level] = []) throws {
        c.saveGState()
        defer { c.restoreGState() }
        let reach = suspended ? 2 : 1
        let first = max(0, Int(floor(position)) - reach)
        let last = min(plan.photos.count - 1, Int(ceil(position)) + reach)
        guard first <= last else { throw CocoaError(.fileReadCorruptFile) }
        if suspended {
            hangingRoom(c)
            let layout = SuspendedLayout(size: canvas.size)
            let panels = (first...last).map { ($0, layout.pose(CGFloat($0) - position)) }
            for (i, pose) in panels.sorted(by: { $0.1.zIndex < $1.1.zIndex }) {
                let distance = abs(CGFloat(i) - position)
                guard distance < 2.5 else { continue }
                try hangingPrint(c, index: i, layout: layout, pose: pose,
                                 opacity: current == i ? opacity : 0, visibility: min(1, 5 - 2 * distance))
            }
        } else {
            backdrop(c, center: 0x3b3935, edge: 0x0a0a0a)
            let hall = HallLayout(size: canvas.size)
            // 日期写在墙上，照片从它前面转过去
            for level in wall {
                DateMark.wall(c, level, photo: CGRect(x: canvas.midX - hall.frame.width / 2, y: canvas.midY - hall.frame.height / 2,
                                                     width: hall.frame.width, height: hall.frame.height), top: canvas.maxY)
            }
            let panels = (first...last).map { ($0, hall.pose(CGFloat($0) - position)) }
            for (i, pose) in panels.sorted(by: { $0.1.zIndex < $1.1.zIndex }) {
                try galleryPanel(c, index: i, frame: hall.frame, pose: pose)
            }
        }
    }

    /// 每个展位只上传一次照片。仅对实际可见区投影，停稳时直接绘制正片像素。
    private func galleryImage(index: Int, plane: GalleryPlane, rect: CGRect,
                              blur: CGFloat) throws -> (image: CGImage, bounds: CGRect)? {
        let bounds = plane.surface(rect).boundingBox.intersection(canvas)
        guard !bounds.isEmpty else { return nil }
        let source: CIImage
        if let existing = projections[index] {
            source = existing
        } else {
            source = CIImage(cgImage: try mounted(index, size: rect.size))
            projections[index] = source
        }
        if plane.scale == 1, plane.center.x == canvas.midX, let image = source.cgImage {
            return (image, bounds)
        }
        try Task.checkCancellation()
        let unit = CGFloat(plan.width) / canvas.width
        let pixels = bounds.applying(CGAffineTransform(scaleX: unit, y: unit)).integral
        let region = pixels.applying(CGAffineTransform(scaleX: 1 / unit, y: 1 / unit))
        let points = plane.corners(rect).map {
            CIVector(x: $0.x * unit - pixels.minX, y: $0.y * unit - pixels.minY)
        }
        var projected = source.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": points[0], "inputTopRight": points[1],
            "inputBottomRight": points[2], "inputBottomLeft": points[3]
        ])
        if blur * unit > 0.25 {
            projected = projected.applyingFilter("CIGaussianBlur", parameters: ["inputRadius": blur * unit])
        }
        guard let image = perspective.createCGImage(projected, from: CGRect(origin: .zero, size: pixels.size)) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return (image, region)
    }

    private func galleryPanel(_ c: CGContext, index: Int, frame: CGSize, pose: HallLayout.Pose) throws {
        let plane = GalleryPlane(canvas: canvas, frame: frame, offset: pose.offset, scale: pose.scale,
                                 depth: pose.depth, yaw: pose.angle)
        let rect = CGRect(origin: .zero, size: frame)
        guard let panel = try galleryImage(index: index, plane: plane, rect: rect, blur: 0) else { return }
        let outline = plane.surface(rect)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -9), blur: 16, color: color(0, 0.45))
        c.draw(panel.image, in: panel.bounds)
        c.restoreGState()
        c.saveGState()
        c.addPath(outline)
        c.setFillColor(color(0, pose.shade))
        c.setLineWidth(1.5)
        c.setStrokeColor(color(0xffffff, 0.28))
        c.drawPath(using: .fillStroke)
        c.restoreGState()

        // 透视后底边并非水平。按底边斜率折返投影，倒影最亮处紧贴画框。
        let a = plane.point(0, frame.height), b = plane.point(frame.width, frame.height)
        let slope = (b.y - a.y) / max(1, b.x - a.x)
        let base = a.y - slope * a.x - 6
        let height = frame.height * 0.18 * pose.scale
        let reflection = CGRect(x: panel.bounds.minX, y: min(a.y, b.y) - height - 6,
                                width: panel.bounds.width, height: abs(b.y - a.y) + height).intersection(canvas)
        guard !reflection.isEmpty else { return }
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: reflection)
        c.setAlpha(0.20)
        c.beginTransparencyLayer(in: reflection, auxiliaryInfo: nil)
        c.saveGState()
        c.concatenate(CGAffineTransform(a: 1, b: 2 * slope, c: 0, d: -1, tx: 0, ty: 2 * base + 6))
        c.draw(panel.image, in: panel.bounds)
        c.restoreGState()
        c.setBlendMode(.destinationIn)
        if let fade = CGGradient(colorsSpace: nil, colors: [color(0), color(0, 0)] as CFArray, locations: nil) {
            let factor = height / (1 + slope * slope)
            c.drawLinearGradient(fade, start: CGPoint(x: 0, y: base),
                                 end: CGPoint(x: slope * factor, y: base - factor),
                                 options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        c.endTransparencyLayer()
    }
}

private extension MovieRenderer {
    func hangingRoom(_ c: CGContext) {
        let tones = [0x141616, 0x282721, 0x161716, 0x111212].map { color($0) }
        if let gradient = CGGradient(colorsSpace: nil, colors: tones as CFArray, locations: [0, 0.55, 0.83, 1]) {
            c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: canvas.maxY), end: .zero, options: [])
        }
        let light = CGPoint(x: canvas.midX, y: canvas.height * 0.89)
        pool(c, center: light, width: canvas.width * 1.24, height: canvas.height * 1.24, ink: color(0x817361, 0.48))
        let floor = CGPoint(x: canvas.midX, y: canvas.height * 0.05)
        pool(c, center: floor, width: canvas.width, height: canvas.height * 0.26, ink: color(0x958671, 0.15))
    }

    func pool(_ c: CGContext, center: CGPoint, width: CGFloat, height: CGFloat, ink: CGColor) {
        guard let gradient = CGGradient(colorsSpace: nil, colors: [ink, color(0, 0)] as CFArray, locations: nil) else { return }
        c.saveGState()
        c.translateBy(x: center.x, y: center.y)
        c.scaleBy(x: width / 2, y: height / 2)
        c.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
        c.restoreGState()
    }

    func hangingPrint(_ c: CGContext, index: Int, layout: SuspendedLayout, pose: SuspendedLayout.Pose,
                      opacity: CGFloat, visibility: CGFloat) throws {
        let frame = layout.frame
        let plane = GalleryPlane(canvas: canvas, frame: frame, offset: pose.offset, scale: pose.scale,
                                 depth: pose.depth, yaw: pose.angle, roll: pose.roll)
        let paper = plane.surface(CGRect(origin: .zero, size: frame))
        let bounds = paper.boundingBox
        guard bounds.intersects(canvas) else { return }
        c.saveGState()
        if visibility < 1 {
            c.setAlpha(visibility)
            c.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        defer {
            if visibility < 1 { c.endTransparencyLayer() }
            c.restoreGState()
        }
        pool(c, center: plane.point(frame.width / 2, frame.height * 1.21),
             width: bounds.width * 0.94, height: bounds.height * 0.15, ink: color(0, 0.6))

        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -bounds.width * 0.042),
                    blur: bounds.width * 0.033, color: color(0, 0.50))
        c.translateBy(x: 0, y: -2 * pose.scale)
        c.setFillColor(color(0xc9bfae))
        c.addPath(paper)
        c.fillPath()
        c.restoreGState()

        c.saveGState()
        c.addPath(paper)
        c.clip()
        let tones = [0xece6d8, 0xfaf8ed, 0xf5f2e9, 0xe2decf].map { color($0) }
        if let gradient = CGGradient(colorsSpace: nil, colors: tones as CFArray, locations: [0, 0.2, 0.78, 1]) {
            c.drawLinearGradient(gradient, start: plane.point(0, 0), end: plane.point(frame.width, frame.height),
                                 options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        c.setStrokeColor(color(0xffffff, 0.6))
        c.setLineWidth(2 * pose.scale)
        c.addPath(paper)
        c.strokePath()
        if let panel = try galleryImage(index: index, plane: plane, rect: layout.photoRect, blur: pose.blur * pose.scale) {
            c.saveGState()
            c.addPath(plane.surface(layout.photoRect))
            c.clip()
            c.draw(panel.image, in: panel.bounds)
            c.restoreGState()
        }
        let date = plan.photos[index].date
        if date != nil || (opacity > 0 && !plan.caption.isEmpty) {
            imprint(c, plane: plane, layout: layout, date: date, opacity: opacity)
        }
        c.setFillColor(color(0, pose.shade))
        c.fill(bounds)
        c.restoreGState()
        for x in [frame.width * 0.15, frame.width * 0.85] {
            hanger(c, plane: plane, x: x, width: layout.clipWidth, alpha: 1 - pose.shade)
        }
    }

    /// 每张相纸都写自己的日期，跟着相纸走。题注只印在当前这张，换片时淡出淡入。
    func imprint(_ c: CGContext, plane: GalleryPlane, layout: SuspendedLayout, date: PhotoDate?, opacity: CGFloat) {
        let photo = layout.photoRect
        let foot = layout.frame.height - photo.maxY
        let y = photo.maxY + foot / 2
        let a = plane.point(photo.minX, y), b = plane.point(photo.maxX, y)
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: a.x, y: a.y)
        c.rotate(by: atan2(b.y - a.y, b.x - a.x))
        c.scaleBy(x: hypot(b.x - a.x, b.y - a.y) / photo.width, y: plane.scale)
        let used = date.map { DateMark.note(c, $0, width: photo.width, foot: foot) }
        guard opacity > 0, !plan.caption.isEmpty else { return }
        // 日期先占右边。题注居中，放不下先往左让，再长就省略
        let font = "SnellRoundhand", size = foot * 0.73
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: plan.caption, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil)
        ]))
        let room = photo.width - (used.map { $0 + 34 } ?? 8)
        let need = min(DateMark.width(line) + 4, room)
        c.setAlpha(opacity)
        text(c, plan.caption, x: min(photo.width / 2, room - need / 2), y: 0, width: need, size: size, ink: 0x3c3931, font: font)
    }

    func hanger(_ c: CGContext, plane: GalleryPlane, x: CGFloat, width: CGFloat, alpha: CGFloat) {
        let top = plane.point(x, -plane.frame.height * 2.5)
        let anchor = plane.point(x, 0)
        c.saveGState()
        defer { c.restoreGState() }
        c.setAlpha(alpha)
        c.saveGState()
        c.move(to: top)
        c.addLine(to: anchor)
        c.setLineWidth(max(0.7, plane.scale))
        c.replacePathWithStrokedPath()
        c.clip()
        let wire = [color(0x453c31, 0.68), color(0xd2c6ac, 0.68)]
        if let gradient = CGGradient(colorsSpace: nil, colors: wire as CFArray, locations: nil) {
            c.drawLinearGradient(gradient, start: top, end: anchor, options: [])
        }
        c.restoreGState()

        let l = plane.point(x - width / 2, 0), r = plane.point(x + width / 2, 0)
        let w = hypot(r.x - l.x, r.y - l.y)
        let h = width * plane.scale / 0.78
        c.translateBy(x: anchor.x, y: anchor.y)
        c.rotate(by: atan2(r.y - l.y, r.x - l.x))
        let rect = CGRect(x: -w / 2, y: -h * 0.45, width: w, height: h)
        let clip = CGPath(roundedRect: rect, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -1), blur: 1, color: color(0, 0.34))
        c.setFillColor(color(0x625238))
        c.addPath(clip)
        c.fillPath()
        c.restoreGState()
        c.addPath(clip)
        c.clip()
        let brass = [0x493f2e, 0xd1b988, 0xa88d58, 0xe7d8b1, 0xb79c69, 0x625238, 0x413424].map { color($0) }
        if let gradient = CGGradient(colorsSpace: nil, colors: brass as CFArray,
                                     locations: [0, 0.12, 0.24, 0.36, 0.49, 0.90, 1]) {
            c.drawLinearGradient(gradient, start: CGPoint(x: rect.minX, y: 0), end: CGPoint(x: rect.maxX, y: 0), options: [])
        }
    }
}
