import SwiftUI

/// 特效取景窗里的动图。逐帧取解码时那一份，不另存。时间从大图显示出来算起，换特效、转屏都接着放。
nonisolated struct EffectMotion {
    let frames: [CGImage]
    /// 每一帧放到第几秒为止，最后一项是一遍的长度
    let ends: [Double]
    let start: Date

    init?(frames: [CGImage], durations: [Double], start: Date) {
        guard frames.count > 1, frames.count == durations.count, durations.allSatisfy({ $0 > 0 }) else { return nil }
        var total = 0.0
        ends = durations.map { total += $0; return total }
        self.frames = frames
        self.start = start
    }

    /// 这一刻该显示第几帧，以及这一帧是什么时候开始的
    func position(at date: Date) -> (index: Int, began: Date) {
        let length = ends[ends.count - 1]
        // 正好踩在换帧那一刻时，小数误差不能让它退回上一帧
        let elapsed = max(0, date.timeIntervalSince(start) + 1e-6)
        let round = (elapsed / length).rounded(.down) * length
        let index = ends.firstIndex { $0 > elapsed - round } ?? 0
        return (index, start.addingTimeInterval(round + (index == 0 ? 0 : ends[index - 1])))
    }
}

/// 只在该换帧的时刻刷新，不跟着屏幕每秒刷 60 次
nonisolated private struct EffectMotionSchedule: TimelineSchedule {
    let motion: EffectMotion

    func entries(from date: Date, mode: Mode) -> AnyIterator<Date> {
        var (index, next) = motion.position(at: date)
        return AnyIterator {
            defer {
                next += motion.ends[index] - (index == 0 ? 0 : motion.ends[index - 1])
                index = (index + 1) % motion.ends.count
            }
            return next
        }
    }
}

/// 和静止照片画法相同，只是隔一会儿换一帧。换片时的模糊、快门和遮挡照旧作用在它上面。
struct EffectMotionPhoto: View {
    let motion: EffectMotion
    let rotation: Int
    let size: CGSize

    var body: some View {
        TimelineView(EffectMotionSchedule(motion: motion)) { context in
            EffectPhoto(image: motion.frames[motion.position(at: context.date).index], rotation: rotation).photo(size)
        }
    }
}

extension BrowserModel {
    /// 只有正在显示的这一项、在当前特效的中央位置里才动。旁边的、正在退场的都用静止的第一帧
    func effectMotion(for url: URL?, in effect: ViewingEffect) -> EffectMotion? {
        guard presentedViewingEffect == effect, usesPrintStage, let current, current.url == url, current.kind == .image,
              displayedItem == stageItem, let displayed, displayed.isAnimated else { return nil }
        return EffectMotion(frames: displayed.frames, durations: displayed.frameDurations, start: displayedSince)
    }
}
