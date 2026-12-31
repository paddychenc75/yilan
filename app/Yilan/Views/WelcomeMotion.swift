import SwiftUI

/// 1067 的叠片入场。时间来自欢迎页，两个画布共用同一帧，拖入或减弱动态时可直接落定。
struct WelcomeMotion {
    let time: Double

    private func unit(_ x: Double) -> Double { min(1, max(0, x)) }
    private func decay(_ x: Double) -> Double {
        let a = 1 - unit(x)
        return a * a * a
    }

    private func pulse(_ center: Double, _ width: Double) -> Double {
        let x = (time - center) / width
        return exp(-x * x)
    }

    var iconOpacity: Double { unit((time - 0.480) / 0.125) }
    var drawingOpacity: Double { 1 - unit((time - 0.525) / 0.205) }

    func shear(front: Bool) -> CGFloat {
        let delay = front ? 0.078 : 0.0
        let angle = front ? 16.0 : 22.0
        return (angle * decay((time - delay) / 0.480) - 3.6 * pulse(delay + 0.325, 0.122)) / 49
    }

    func lift(_ sheet: Int) -> CGFloat {
        guard time < 1.25 else { return 0 }
        let i = Double(sheet)
        return (90 - i * 17) * decay((time - 0.090 - 0.060 * i) / 0.750)
            - (sheet == 2 ? 7 : 13) * pulse(0.650 + 0.065 * i, 0.220)
    }

    private var progress: Double { unit((time - 0.125) / 1.120) }
    var intensity: Double { unit(progress * 7) * unit((1 - progress) * 5) }
    var travel: CGFloat { progress * progress * (3 - 2 * progress) }
}

/// 图标源稿与下方同色薄片的色标，独立于照片和系统强调色。
private extension Look {
    enum WelcomeArt {
        static let rim = Gradient(stops: [stop(0x92E0CD, 0, 0.015), stop(0x6DB9AF, 0.54, 0.10), stop(0x99DDCF, 1, 0.32)])
        static let back = Gradient(stops: [stop(0x8AB9AE, 0, 0.06), stop(0x74C4B1, 0.45, 0.18), stop(0x121717, 1, 0.10)])
        static let middle = Gradient(stops: [stop(0x80CFC0, 0, 0.17 * 0.75), stop(0x081312, 1, 0.30 * 0.75)])
        static let middleBase = Color(hex: 0x111917)
        static let frontBase = Color(hex: 0x101515)
        static let beam = Gradient(stops: [
            stop(0x3FC4B0, 0, 0), stop(0x3FC4B0, 0.41, 0.35), stop(0xC3FFF0, 0.74),
            stop(0xE3FFF1, 0.83), stop(0x7EE2BC, 1, 0)
        ])
        static let glow = Gradient(stops: [stop(0x75F5D2, 0, 0.48), stop(0x33BCAB, 0.45, 0.18), stop(0x128A80, 1, 0)])
        static let ceramic = Gradient(stops: [stop(0xF6F4F5, 0), stop(0xEAEAEC, 0.58), stop(0xC9CCCE, 1)])
        static let film = Gradient(stops: [
            stop(0xB5F6D9, 0), stop(0x4DAF97, 0.25), stop(0x087869, 0.52), stop(0x004748, 1)
        ])
        static let pool = Gradient(stops: [
            stop(0xDCFFD9, 0), stop(0x9AE1CB, 0.19), stop(0x44AAA3, 0.53), stop(0x05716E, 0.84), stop(0x003F40, 1)
        ])
        static let paper = Gradient(stops: [stop(0xDFE1E1, 0), stop(0xF7F7F6, 0.5), stop(0xE7EAEE, 1)])
        static let glint = Gradient(stops: [stop(0xEEFFF7, 0), stop(0x99FFCA, 1, 0)])
        static let range = Gradient(stops: [stop(0x9CBFBB, 0), stop(0xF7F7F6, 1, 0)])
        static let warmth = Gradient(stops: [stop(0xFFE5B4, 0, 0.65), stop(0xFFBC98, 1, 0)])
        static let sun = Color(hex: 0xFFFBEA)
        static let perforation = Color(hex: 0xF5F4F4)
        static let shade = Color(hex: 0x022126)
        static let edge = Color.white
        static let lip = Color(hex: 0xFCFFF8)
        static let shadow = Color.black.opacity(0.2)

        private static func stop(_ hex: UInt32, _ position: CGFloat, _ alpha: Double = 1) -> Gradient.Stop {
            .init(color: Color(hex: hex).opacity(alpha), location: position)
        }
    }
}

private typealias Art = Look.WelcomeArt

struct WelcomeMark: View {
    let time: Double
    let size: CGFloat

    var body: some View {
        let motion = WelcomeMotion(time: time)
        ZStack {
            // 256 像素应用图标两边各有 25 像素系统留白。展开和落定的可见轮廓等宽。
            WelcomeIcon(size: size * 256 / 206)
                .frame(width: size, height: size)
                .opacity(motion.iconOpacity)
            if motion.drawingOpacity > 0 {
                Canvas { context, bounds in
                    let scale = bounds.width / 320
                    context.scaleBy(x: scale, y: scale)
                    context.clip(to: Self.outline)
                    context.fill(Self.outline, with: .linearGradient(Art.ceramic,
                        startPoint: CGPoint(x: 70, y: 10), endPoint: CGPoint(x: 227, y: 283)))
                    Self.fold(in: context, front: false, shear: motion.shear(front: false), scale: scale)
                    Self.fold(in: context, front: true, shear: motion.shear(front: true), scale: scale)
                }
                .frame(width: size, height: size)
                .opacity(motion.drawingOpacity)
            }
        }
        .compositingGroup()
        .shadow(color: Art.shadow, radius: 14, y: 12)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// 前片和山影共用一个变换，后片带着片孔整体移动。两片固定于同一左下折点。
    private static func fold(in canvas: GraphicsContext, front: Bool, shear: CGFloat, scale: CGFloat) {
        var context = canvas
        context.concatenate(CGAffineTransform(a: 1, b: shear, c: 0, d: 1, tx: 0, ty: -corner.x * shear))
        let path = front ? frontPage : rearPage
        var shadow = context
        shadow.translateBy(x: front ? -2 : -3, y: -2)
        shadow.addFilter(.blur(radius: 6 * scale))
        shadow.opacity = front ? 0.15 : 0.14
        shadow.fill(path, with: .color(Art.shade))

        if front {
            context.fill(path, with: .linearGradient(Art.paper,
                startPoint: CGPoint(x: 150, y: 142), endPoint: CGPoint(x: 168, y: 232)))
            context.stroke(path, with: .color(Art.edge), lineWidth: 0.9)
            var picture = context
            picture.clip(to: path)
            for (ridge, opacity) in [(far, 0.43), (near, 0.64)] {
                let bounds = ridge.cgPath.boundingBoxOfPath
                picture.opacity = opacity
                picture.fill(ridge, with: .linearGradient(Art.range,
                    startPoint: CGPoint(x: bounds.midX, y: bounds.minY),
                    endPoint: CGPoint(x: bounds.midX, y: bounds.minY + 0.82 * bounds.height)))
            }
            picture.opacity = 1
            picture.translateBy(x: 228, y: 156.4)
            picture.fill(Path(CGRect(x: -19, y: -19, width: 38, height: 38)),
                         with: .radialGradient(Art.warmth, center: .zero, startRadius: 0, endRadius: 19))
            picture.fill(Path(ellipseIn: CGRect(x: -4.5, y: -4.5, width: 9, height: 9)), with: .color(Art.sun))
            context.fill(pool, with: .radialGradient(Art.pool,
                center: CGPoint(x: 237, y: 166), startRadius: 0, endRadius: 226))
            context.stroke(lip, with: .color(Art.lip), lineWidth: 0.95)
        } else {
            context.fill(path, with: .linearGradient(Art.film,
                startPoint: CGPoint(x: 127, y: 76), endPoint: CGPoint(x: 161, y: 165)))
            context.stroke(path, with: .color(Art.edge), lineWidth: 0.85)
            var reflection = context
            reflection.clip(to: path)
            reflection.translateBy(x: 109, y: 106)
            reflection.rotate(by: .degrees(-21))
            reflection.scaleBy(x: 35, y: 11)
            reflection.fill(Path(CGRect(x: -1, y: -1, width: 2, height: 2)),
                            with: .radialGradient(Art.glint, center: .zero, startRadius: 0, endRadius: 1))
            context.fill(perforations, with: .color(Art.perforation))
        }
    }

    // 清透版叠片的 320 × 320 坐标。两条前片曲线都多留一段出血，防止回弹时底部露白。
    private static let corner = CGPoint(x: 7, y: 270)
    private static let tip = CGPoint(x: 320, y: 72)
    private static let outline = Path(roundedRect: CGRect(x: 0, y: 0, width: 320, height: 320), cornerRadius: 80)
    private static let rearPage = Path { p in
        p.move(to: corner)
        p.addCurve(to: CGPoint(x: 80, y: 119), control1: CGPoint(x: 54, y: 233), control2: CGPoint(x: 52, y: 165))
        p.addCurve(to: CGPoint(x: 152, y: 95), control1: CGPoint(x: 100, y: 92), control2: CGPoint(x: 122, y: 93))
        p.addCurve(to: CGPoint(x: 286, y: 46), control1: CGPoint(x: 203, y: 99), control2: CGPoint(x: 253, y: 93))
        p.addCurve(to: CGPoint(x: 296, y: 126), control1: CGPoint(x: 304, y: 22), control2: CGPoint(x: 311, y: 96))
        p.addCurve(to: corner, control1: CGPoint(x: 265, y: 177), control2: CGPoint(x: 85, y: 281))
        p.closeSubpath()
    }
    private static let perforations = Path { p in
        let holes: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (158, 111.5, 15, 0.02), (185.4, 110.4, 13.6, -0.08), (210.9, 106.7, 13.5, -0.17),
            (235.7, 100, 13.4, -0.29), (260.7, 89.5, 14, -0.43)
        ]
        for (x, y, width, slope) in holes {
            let rect = CGRect(x: -width / 2, y: -5.5, width: width, height: 11)
            p.addPath(Path(roundedRect: rect, cornerRadius: 3.7),
                      transform: CGAffineTransform(a: 1, b: slope, c: 0, d: 1, tx: x, ty: y))
        }
    }
    private static let frontPage = Path { p in
        p.move(to: corner)
        p.addCurve(to: CGPoint(x: 152, y: 142), control1: CGPoint(x: 84, y: 248), control2: CGPoint(x: 78, y: 145))
        p.addCurve(to: tip, control1: CGPoint(x: 217, y: 146), control2: CGPoint(x: 293, y: 144))
        p.addLine(to: CGPoint(x: tip.x, y: 415))
        p.addLine(to: CGPoint(x: corner.x, y: 415))
        p.closeSubpath()
    }
    private static let far = Path { p in
        p.move(to: CGPoint(x: 81, y: 195))
        p.addCurve(to: CGPoint(x: 149, y: 165), control1: CGPoint(x: 104, y: 176), control2: CGPoint(x: 122, y: 178))
        p.addCurve(to: CGPoint(x: 225, y: 174), control1: CGPoint(x: 176, y: 152), control2: CGPoint(x: 190, y: 186))
        p.addLine(to: CGPoint(x: 225, y: 217))
        p.addLine(to: CGPoint(x: 81, y: 217))
        p.closeSubpath()
    }
    private static let near = Path { p in
        p.move(to: CGPoint(x: 70, y: 217))
        p.addQuadCurve(to: CGPoint(x: 115, y: 197), control: CGPoint(x: 93, y: 202))
        p.addCurve(to: CGPoint(x: 155, y: 188), control1: CGPoint(x: 139, y: 188), control2: CGPoint(x: 147, y: 189))
        p.addCurve(to: CGPoint(x: 218, y: 171), control1: CGPoint(x: 181, y: 184), control2: CGPoint(x: 202, y: 164))
        p.addQuadCurve(to: CGPoint(x: 252, y: 174), control: CGPoint(x: 238, y: 175))
        p.addLine(to: CGPoint(x: 252, y: 236))
        p.addLine(to: CGPoint(x: 70, y: 236))
        p.closeSubpath()
    }
    private static let lip = Path { p in
        p.move(to: corner)
        p.addCurve(to: tip, control1: CGPoint(x: 122, y: 259), control2: CGPoint(x: 282, y: 190))
    }
    private static let pool: Path = {
        var path = lip
        path.addLine(to: CGPoint(x: tip.x, y: 415))
        path.addLine(to: CGPoint(x: corner.x, y: 415))
        path.closeSubpath()
        return path
    }()
}

struct WelcomeSheets: View {
    let time: Double
    let recents: Bool

    /// 路径保留两端的出血。光沿第二道开放曲线的弧长走，封口不计入行程。
    private static let edges = [
        Path { p in
            p.move(to: CGPoint(x: -10, y: 683))
            p.addCurve(to: CGPoint(x: 308, y: 551), control1: CGPoint(x: 170, y: 666), control2: CGPoint(x: 148, y: 505))
            p.addCurve(to: CGPoint(x: 1010, y: 282), control1: CGPoint(x: 552, y: 625), control2: CGPoint(x: 876, y: 611))
        },
        Path { p in
            p.move(to: CGPoint(x: -10, y: 683))
            p.addCurve(to: CGPoint(x: 335, y: 592), control1: CGPoint(x: 166, y: 657), control2: CGPoint(x: 194, y: 559))
            p.addCurve(to: CGPoint(x: 1010, y: 344), control1: CGPoint(x: 628, y: 656), control2: CGPoint(x: 890, y: 572))
        },
        Path { p in
            p.move(to: CGPoint(x: -10, y: 683))
            p.addCurve(to: CGPoint(x: 1010, y: 400), control1: CGPoint(x: 372, y: 704), control2: CGPoint(x: 813, y: 608))
        }
    ]

    static func light(at fraction: CGFloat) -> CGPoint {
        if fraction <= 0 { return CGPoint(x: -10, y: 683) }
        if fraction >= 1 { return CGPoint(x: 1010, y: 344) }
        return edges[1].trimmedPath(from: 0, to: fraction).cgPath.currentPoint
    }

    var body: some View {
        Canvas { context, size in
            guard size.width > 0, size.height > 0 else { return }
            let motion = WelcomeMotion(time: time)
            let light = motion.intensity > 0 ? Self.light(at: motion.travel) : .zero
            let top = recents ? size.height * (size.height < 550 ? 0.41 : 0.29) : 0
            let sx = size.width / 1000, sy = (size.height - top) / 720
            for (index, path) in Self.edges.enumerated() {
                let y = top + sy * motion.lift(index)
                let edge = path.applying(CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: 0, ty: y))
                var face = edge
                let bottom = y + (index == 2 ? 741 : 742) * sy
                face.addLine(to: CGPoint(x: 1010 * sx, y: bottom))
                face.addLine(to: CGPoint(x: -10 * sx, y: bottom))
                face.closeSubpath()
                let bounds = face.cgPath.boundingBoxOfPath
                if index == 0 {
                    context.fill(face, with: Self.paint(Art.back, bounds, 0.35, 0, 0.59, 1))
                } else {
                    context.fill(face, with: .color(index == 1 ? Art.middleBase : Art.frontBase))
                }
                context.stroke(edge, with: Self.paint(Art.rim, bounds, 0, 1, 0.96, 0.42), lineWidth: index == 1 ? 1 : 0.95)
                if index == 1 {
                    context.fill(face, with: Self.paint(Art.middle, bounds, 0, 0, 0.25, 0.95))
                }
                guard motion.intensity > 0 else { continue }
                var beam = context
                beam.opacity = motion.intensity * (index == 1 ? 1 : index == 0 ? 0.56 : 0.30)
                var glow = beam
                glow.opacity *= 0.82
                glow.clip(to: face)
                glow.translateBy(x: light.x * sx, y: light.y * sy + y)
                glow.scaleBy(x: sx, y: sy * 0.68)
                glow.fill(Path(CGRect(x: -256, y: -256, width: 512, height: 512)),
                          with: .radialGradient(Art.glow, center: .zero, startRadius: 0, endRadius: 256))
                beam.stroke(edge, with: .linearGradient(Art.beam,
                    startPoint: CGPoint(x: (light.x - 280) * sx, y: 0),
                    endPoint: CGPoint(x: (light.x + 85) * sx, y: 0)), lineWidth: index == 1 ? 1.6 : 1)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// SVG 的渐变按包围盒归一化，宽高比变化时连同色带法向一起换算，描边仍保持点宽。
    private static func paint(_ gradient: Gradient, _ box: CGRect, _ x: CGFloat, _ y: CGFloat,
                              _ u: CGFloat, _ v: CGFloat) -> GraphicsContext.Shading {
        let start = CGPoint(x: box.minX + x * box.width, y: box.minY + y * box.height)
        let dx = u - x, dy = v - y
        let nx = dx / box.width, ny = dy / box.height
        let length = (dx * dx + dy * dy) / (nx * nx + ny * ny)
        let end = CGPoint(x: start.x + nx * length, y: start.y + ny * length)
        return .linearGradient(gradient, startPoint: start, endPoint: end)
    }
}
