import SwiftUI

/// 放映和短片共用的光闸、牵引和回焦。elapsed 是从换片开始经过的秒数。
nonisolated struct ProjectorPass {
    static let duration = 0.727
    let pull, shutter, blur, exposure: CGFloat
    let codeOpacity, haze: Double

    init(elapsed: Double) {
        func phase(_ start: Double, _ length: Double) -> Double {
            min(1, max(0, (elapsed - start) / length))
        }
        func ramp(_ progress: Double, _ points: [(Double, Double)]) -> Double {
            for (a, b) in zip(points, points.dropFirst()) where progress < b.0 {
                return a.1 + (b.1 - a.1) * (progress - a.0) / (b.0 - a.0)
            }
            return points.last?.1 ?? 0
        }

        let travel = UnitCurve.bezier(startControlPoint: .init(x: 0.55, y: 0.028), endControlPoint: .init(x: 0.22, y: 1))
        let focus = UnitCurve.bezier(startControlPoint: .init(x: 0.24, y: 0.62), endControlPoint: .init(x: 0.24, y: 1))
        let f = focus.value(at: phase(0.313, 0.414))
        pull = travel.value(at: phase(0.086, 0.278))
        shutter = ramp(phase(0, 0.648), [(0, 0), (0.166, 0.54), (0.32, 0.68), (0.527, 0.3), (0.733, 0.065), (1, 0)])
        blur = ramp(f, [(0, 3.4), (0.53, 0.57), (1, 0)])
        exposure = ramp(f, [(0, 0.87), (0.53, 0.996), (1, 1)])
        codeOpacity = ramp(phase(0, 0.483), [(0, 0.71), (0.23, 0.14), (0.54, 0.15), (1, 0.82)])
        haze = ramp(UnitCurve.easeInOut.value(at: phase(0, 0.644)), [(0, 0.52), (0.32, 0.21), (0.7, 0.87), (1, 1)])
    }
}

/// 片门固定为 35mm 胶片的 3:2，换片时不随照片横竖跳动。照片按原比例完整装入，余边由同一张画面的柔色补满。
nonisolated struct ProjectorLayout {
    let gate: CGSize
    let rim, lip: CGFloat
    static let ratio: CGFloat = 3 / 2

    init(size: CGSize) {
        let w = max(0, size.width), h = max(0, size.height)
        rim = min(44, w * 0.072, max(26, w * 0.034))
        lip = min(11, h * 0.046)
        let ratio = Self.ratio
        let width = min(w * 0.886, w * 0.96 - rim * 2, h * 0.9 * ratio)
        gate = CGSize(width: width, height: width / ratio)
    }
}

struct ProjectorEffectStage: View {
    let model: BrowserModel
    let frame: MechanismFrame
    let size: CGSize
    @ViewerReduceMotion private var reduced
    @State private var change: Change?
    @State private var lastStart: ContinuousClock.Instant?

    private typealias Frame = MechanismFrame

    private struct Change {
        let start: ContinuousClock.Instant
        let previous: EffectPhoto
        let previousURL: URL?
        let direction: CGFloat
        let duration: Double
        let fast: Bool

        var progress: Double {
            let t = start.duration(to: .now).components
            return min(1, max(0, (Double(t.seconds) + Double(t.attoseconds) * 1e-18) / duration))
        }
    }

    var body: some View {
        let layout = ProjectorLayout(size: size)
        let ambient = model.settings.ambientBackground && !ShotHooks.ambientOff
        ZStack {
            if ambient {
                // 暗场四周淡出，融进窗口的环境光，不露出矩形边。
                ProjectionRoom().mask { Rectangle().padding(28).blur(radius: 18) }
            } else {
                Color.black
            }
            TimelineView(.animation(minimumInterval: 1 / 60, paused: change == nil || reduced)) { _ in
                film(frame, layout: layout, ambient: ambient, change: reduced ? nil : change)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: frame) { before, after in
            // 同一张照片从缩略图换成原图时不重复过片。
            guard before.url != after.url, !reduced else { return }
            let now = ContinuousClock.now
            let fast = lastStart.map { $0.duration(to: now) < .milliseconds(310) } ?? false
            let automatic = model.slideshowFade(for: after.url) != nil
            let end = model.items.count - 1
            let wraps = end > 1 && abs(after.index - before.index) == end
            let forward = automatic || ((after.index > before.index) != wraps)
            change = Change(start: now, previous: before.photo, previousURL: before.url, direction: forward ? 1 : -1,
                            duration: fast ? 0.16 : ProjectorPass.duration * (automatic ? 1 : 0.67), fast: fast)
            lastStart = now
        }
        .onChange(of: reduced) { change = nil; lastStart = nil }
        .task(id: change?.start) {
            guard let active = change else { return }
            let deadline = active.start.advanced(by: .seconds(active.duration))
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled, active.start == change?.start else { return }
            change = nil
        }
    }

    /// 日期曝在片上，跟着自己的照片走。1080 高的画面里片门高 972
    private func exposure(_ photo: EffectPhoto, _ url: URL?) -> some View {
        DateMarkLayer(date: model.presentationDate(for: url)) { c, date, size in
            let fit = photo.printSize(size)
            DateMark.exposure(c, date, photo: CGRect(x: (size.width - fit.width) / 2, y: (size.height - fit.height) / 2,
                                                     width: fit.width, height: fit.height),
                              gate: CGRect(origin: .zero, size: size), unit: max(size.height / 972, 11 / DateMark.filmSize))
        }
    }

    private func film(_ frame: Frame, layout: ProjectorLayout, ambient: Bool, change: Change?) -> some View {
        let progress = change?.progress ?? 1
        let fast = change?.fast == true
        let pass = ProjectorPass(elapsed: (fast ? 1 : progress) * ProjectorPass.duration)
        let gate = layout.gate
        let video = model.effectVideoOwner(for: frame.url, in: .projector)
        let distance = gate.height * 1.04 * (change?.direction ?? 1)
        return ZStack {
            Canvas { context, bounds in
                context.withCGContext { c in
                    c.translateBy(x: 0, y: bounds.height)
                    c.scaleBy(x: 1, y: -1)
                    layout.drawMount(c, number: frame.index + 1, travel: pass.pull * (change?.direction ?? 1),
                                     codeOpacity: pass.codeOpacity)
                }
            }
            .frame(width: layout.mount.width, height: layout.mount.height)
            .shadow(color: Color(hex: 0xffb66c).opacity(ambient ? 0.32 * pass.haze : 0), radius: 39)
            .shadow(color: .black.opacity(0.72), radius: 4, y: 3)

            ZStack {
                Color(hex: 0x130d09)
                if let change, fast || pass.pull < 1 {
                    change.previous.mounted(gate, ambient: ambient, still: model.effectStill(for: change.previousURL))
                        .overlay { exposure(change.previous, change.previousURL) }
                        .blur(radius: fast ? 0 : 4 * pass.pull)
                        .offset(y: fast ? 0 : -distance * pass.pull)
                }
                frame.photo.mounted(gate, ambient: ambient, video: video, motion: model.effectMotion(for: frame.url, in: .projector),
                                    still: model.effectStill(for: frame.url))
                    .overlay { exposure(frame.photo, frame.url) }
                    .overlay(.black.opacity(1 - pass.exposure))
                    // AVPlayerLayer 保持硬件合成，不把整个视频送进离屏模糊。
                    .blur(radius: video == nil ? pass.blur : 0)
                    .offset(y: distance * (1 - pass.pull))
                    .opacity(fast ? progress : 1)
                if pass.shutter > 0 {
                    LinearGradient(colors: [Color(hex: 0x080705), Color(hex: 0x21140d), Color(hex: 0x130d09)],
                                   startPoint: .top, endPoint: .bottom).opacity(pass.shutter)
                }
            }
            .frame(width: gate.width, height: gate.height)
            .clipped()
        }
    }
}

private struct ProjectionRoom: View {
    var body: some View {
        ZStack {
            EllipticalGradient(stops: [
                .init(color: Color(hex: 0x402e20), location: 0.18),
                .init(color: Color(hex: 0x201710), location: 0.61),
                .init(color: Color(hex: 0x090806), location: 1)
            ], endRadiusFraction: 0.69)
            Canvas { context, size in
                // 固定位置的微尘。静止画面不启动时钟，收光时也不会逐帧闪烁。
                let warm = Color(hex: 0xffddae)
                for i in 1...135 {
                    let x = CGFloat(i * 103 % 421) / 421 * size.width
                    let y = CGFloat(i * i * 61 % 653) / 653 * size.height
                    let radius = CGFloat(2 + i % 7) * 0.31
                    let dot = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: dot),
                                 with: .radialGradient(Gradient(colors: [warm.opacity(0.19), .clear]),
                                                       center: CGPoint(x: x, y: y), startRadius: 0, endRadius: radius))
                }
            }
        }
    }
}
