import Foundation

/// 悬影预览和导出的镜头轨道。位置相对当前展位，左为负，右为正。
nonisolated struct SuspendedLayout {
    struct Pose {
        let offset: CGPoint
        let angle: Double
        let roll: Double
        let scale: CGFloat
        let shade: Double
        let blur: CGFloat
        let depth: CGFloat
        let zIndex: Double
    }

    private let size: CGSize
    let frame: CGSize
    let photoRect: CGRect
    let clipWidth: CGFloat

    init(size: CGSize) {
        self.size = size
        let width = max(0, min(size.width * 0.57, size.height * 0.94))
        frame = CGSize(width: width, height: width / 1.45)
        let border = min(1, width / 240)
        let edge = width * 0.0145 + border
        let foot = width * 0.028 + border
        photoRect = CGRect(x: edge, y: edge, width: width - edge * 2, height: frame.height - foot - edge)
        clipWidth = min(width * 0.03, max(7, size.width * 0.009))
    }

    private typealias Station = (x: CGFloat, y: CGFloat, scale: CGFloat, yaw: CGFloat, roll: CGFloat)
    private static let stops: [Station] = [
        (-0.90, -0.050, 1.42,  28, -3.0),
        (-0.50, -0.085, 0.36,  17, -2.0),
        (-0.475, 0.030, 0.62,  24,  1.5),
        (0, 0, 1, 0, 0),
        (0.466, -0.048, 0.61, -25, -1.5),
        (0.55,   0.085, 0.39, -13,  2.0),
        (0.91,   0.050, 1.34, -32,  2.0)
    ]

    static func eased(_ progress: CGFloat) -> CGFloat {
        let x = min(1, max(0, progress))
        return x * x * x * (10 - 15 * x + 6 * x * x)
    }

    func pose(_ side: CGFloat) -> Pose {
        let r = min(3, max(-3, side))
        let i = min(5, Int(floor(r)) + 3)
        let f = r + 3 - CGFloat(i)
        let start = Self.stops[i], end = Self.stops[i + 1]
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * f }
        let turn = abs(r) < 1 ? sin(.pi * f) : 0
        let sign: CGFloat = r < 0 ? -1 : 1
        let scale = mix(start.scale, end.scale) + turn * (r < 0 ? 0.27 : -0.17)
        let yaw = mix(start.yaw, end.yaw) + turn * (r < 0 ? -13 : 8)
        let roll = mix(start.roll, end.roll) + sin(2 * .pi * f) * 1.5
        let x = (mix(start.x, end.x) + sign * turn * 0.042) * size.width
        let y = (mix(start.y, end.y) + sign * turn * 0.026) * size.height
        let delta = abs(scale - 1)
        return Pose(offset: CGPoint(x: x, y: y), angle: Double(yaw), roll: Double(roll),
                    scale: scale, shade: Double(min(0.62, delta * 0.85)),
                    blur: max(0, delta - 0.09) * 4, depth: max(1, size.width * 1.3),
                    zIndex: Double(scale * 65))
    }
}
