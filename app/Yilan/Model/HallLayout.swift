import Foundation

/// 环幕预览与导出共用同一面展墙。换片时只变相框的位置，尺寸不跟着照片比例跳。
nonisolated struct HallLayout {
    struct Pose {
        let offset: CGPoint
        let angle: Double
        let scale: CGFloat
        let shade: Double
        let depth: CGFloat
        let zIndex: Double
    }

    let frame: CGSize
    private let tilt: CGFloat
    private let distance: CGFloat
    private let wing: CGFloat = 0.77

    init(size: CGSize) {
        let width = max(0, min(size.width * 0.635, size.height * 1.2))
        frame = CGSize(width: width, height: width / 1.5)
        let gap = min(width * 0.055, 42)
        let edge = max(0, (size.width - width) / 2 - gap)
        // 近端比远端宽，按透视后的总宽度留足两侧空间。超宽窗不用把侧片摊平。
        let span = width * wing
        let cosine = edge / max(1, span * 1.075)
        tilt = acos(min(cos(42 * .pi / 180), cosine))
        let far = span / 2 * cos(tilt) / (1 + wing / (2 * 1.57) * sin(tilt))
        distance = width / 2 + gap + far
    }

    /// -1 左、0 中、1 右。交接中间值和两侧刚进场的位置也按同一条轨迹计算。
    func pose(_ side: CGFloat) -> Pose {
        let sign: CGFloat = side < 0 ? -1 : 1
        let t = min(1, abs(side))
        let smooth = t * t * (3 - 2 * t)
        let away = max(0, abs(side) - 1)
        let x = distance * (t + away) + sin(t * 2 * .pi) * frame.width * 0.026
        return Pose(offset: CGPoint(x: sign * x, y: smooth * frame.height * 0.023),
                    angle: Double(-sign * tilt * smooth * 180 / .pi),
                    scale: 1 - (1 - wing) * smooth, shade: Double(smooth * 0.325),
                    depth: max(1, frame.width * 1.57), zIndex: Double(1 - abs(side)))
    }
}
