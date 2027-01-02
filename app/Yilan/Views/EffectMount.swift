import AVFoundation
import SwiftUI

/// 余边的柔色，窗口和导出共用。以画面边缘为轴向外镜像，贴边处颜色连续，越往外越模糊、略暗。
nonisolated enum EffectHaze {
    struct Tile {
        let rect: CGRect
        let flipX, flipY: Bool
    }

    /// 0 到 1 的位置和该处的不透明度
    struct Stop {
        let at, alpha: CGFloat
    }

    /// 先在小画布上模糊再放大。四周多铺一圈，模糊不会把画布外的黑色带进来。
    static let side: CGFloat = 96
    static let margin: CGFloat = 24
    static let far: CGFloat = 8
    static let near: CGFloat = 2
    private static let reach: CGFloat = 0.1
    private static let dim: CGFloat = 0.3

    static func isHorizontal(_ fit: CGSize, in size: CGSize) -> Bool { size.width - fit.width > size.height - fit.height }

    /// 画面居中，八个方向各一块镜像。极窄的画面把镜像拉长，仍从边缘颜色开始。
    static func tiles(_ fit: CGSize, in size: CGSize) -> [Tile] {
        func spans(_ length: CGFloat, _ total: CGFloat) -> [(start: CGFloat, length: CGFloat, flip: Bool)] {
            let center = side * min(1, length / max(1, total))
            let gap = (side - center) / 2
            let outer = max(center, gap + margin)
            return [(gap - outer, outer, true), (gap, center, false), (gap + center, outer, true)]
        }
        let columns = spans(fit.width, size.width)
        return spans(fit.height, size.height).flatMap { y in
            columns.map { x in
                // 相邻两块略微重叠，不露出拼缝。
                Tile(rect: CGRect(x: x.start, y: y.start, width: x.length, height: y.length).insetBy(dx: -0.25, dy: -0.25),
                     flipX: x.flip, flipY: y.flip)
            }
        }
    }

    private static func gap(_ fit: CGSize, in size: CGSize) -> CGFloat {
        let ratio = isHorizontal(fit, in: size) ? fit.width / max(1, size.width) : fit.height / max(1, size.height)
        return max(0, min(0.5, (1 - ratio) / 2))
    }

    /// 轻微模糊的一层只留在交界附近，往外渐变到重度模糊。
    static func seam(_ fit: CGSize, in size: CGSize) -> [Stop] {
        let edge = gap(fit, in: size)
        let start = max(0, edge - reach)
        let alpha = max(0, 1 - (edge - start) / reach)
        return [Stop(at: start, alpha: alpha), Stop(at: edge, alpha: 1),
                Stop(at: 1 - edge, alpha: 1), Stop(at: 1 - start, alpha: alpha)]
    }

    /// 交界处不压暗，到画框边缘才暗下来，主体自然突出。
    static func shade(_ fit: CGSize, in size: CGSize) -> [Stop] {
        let edge = gap(fit, in: size)
        return [Stop(at: 0, alpha: dim), Stop(at: edge, alpha: 0), Stop(at: 1 - edge, alpha: 0), Stop(at: 1, alpha: dim)]
    }
}

extension EffectPhoto {
    /// 画框保持不动，前景按旋转后的真实尺寸适配。只有比例不合时才需要柔色底。
    @MainActor
    func mounted(_ size: CGSize, ambient: Bool, video: EffectVideoOwner? = nil, motion: EffectMotion? = nil,
                 still: CGImage? = nil) -> some View {
        let fit = printSize(size)
        return ZStack {
            Color.black
            if ambient && (fit.width < size.width - 0.5 || fit.height < size.height - 0.5) {
                haze(fit, in: size)
            }
            if let motion {
                EffectMotionPhoto(motion: motion, rotation: rotation, size: fit)
            } else if let still {
                EffectPhoto(image: still, rotation: rotation).photo(fit)
            } else {
                photo(fit)
            }
            if let video {
                EffectVideo(owner: video, rotation: rotation)
                    .frame(width: fit.width, height: fit.height)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    @MainActor
    private func haze(_ fit: CGSize, in size: CGSize) -> some View {
        let side = EffectHaze.side
        let tiles = EffectHaze.tiles(fit, in: size)
        let across = EffectHaze.isHorizontal(fit, in: size)
        let field = ZStack {
            ForEach(tiles.indices, id: \.self) { i in
                photo(tiles[i].rect.size)
                    .scaleEffect(x: tiles[i].flipX ? -1 : 1, y: tiles[i].flipY ? -1 : 1)
                    .position(x: tiles[i].rect.midX, y: tiles[i].rect.midY)
            }
        }
        .frame(width: side, height: side)
        func ramp(_ stops: [EffectHaze.Stop]) -> LinearGradient {
            LinearGradient(stops: stops.map { .init(color: .black.opacity(Double($0.alpha)), location: $0.at) },
                           startPoint: across ? .leading : .top, endPoint: across ? .trailing : .bottom)
        }
        // 小画布整体放大，避免全分辨率高斯滤镜进入过片逐帧路径。
        return ZStack {
            field.blur(radius: EffectHaze.far)
            field.blur(radius: EffectHaze.near).mask { ramp(EffectHaze.seam(fit, in: size)) }
            ramp(EffectHaze.shade(fit, in: size))
        }
        .frame(width: side, height: side).clipped().drawingGroup()
        .scaleEffect(x: size.width / side, y: size.height / side)
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }
}
