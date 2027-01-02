import SwiftUI

struct CameraEffectStage: View {
    let model: BrowserModel
    let frame: MechanismFrame
    let size: CGSize
    @ViewerReduceMotion private var reduced
    @State private var dialMoved = false
    @State private var dialAngle: CGFloat = 0
    @State private var dialStart: CGFloat?
    @State private var hovered: Int?
    @State private var settled: Frame?
    @State private var change: Change?
    @State private var angle: CGFloat?

    private typealias Frame = MechanismFrame

    private struct Change {
        let start: ContinuousClock.Instant
        let previous: Frame
        let from: CGFloat
        let duration: Double

        var progress: CGFloat {
            let t = start.duration(to: .now).components
            return min(1, max(0, (Double(t.seconds) + Double(t.attoseconds) * 1e-18) / duration))
        }
    }

    var body: some View {
        let k = CameraMechanism.scale(in: size)
        let body = CameraMechanism.body
        let trigger = CameraMechanism.shutter
        ZStack(alignment: .topLeading) {
            Image("ViewerCamera").resizable()
                .frame(width: body.width * k, height: body.height * k)
                .shadow(color: .black.opacity(0.6), radius: 22, y: 12)
                .allowsHitTesting(false)
            TimelineView(.animation(minimumInterval: 1 / 60, paused: change == nil || reduced)) { _ in
                mechanism(settled ?? frame, scale: k)
            }
            .allowsHitTesting(false).accessibilityHidden(true)
            if model.slideshow == nil {
                Button { model.focusCameraPhoto() } label: {
                    RoundedRectangle(cornerRadius: 16 * k)
                        .fill(.white.opacity(hovered == 0 ? 0.14 : 0))
                        .frame(width: trigger.width * k, height: trigger.height * k)
                        .frame(minHeight: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text("快门，查看大图")).accessibilityLabel(Text("快门，查看大图"))
                .onHover { hovered = $0 ? 0 : nil }
                .position(x: trigger.midX * k, y: max(15, trigger.midY * k))
            }
            dial(k).position(x: CameraMechanism.dial.x * k, y: CameraMechanism.dial.y * k)
            keys(k).position(x: CameraMechanism.keys.midX * k, y: CameraMechanism.keys.midY * k)
        }
        .frame(width: body.width * k, height: body.height * k)
        .onChange(of: frame, initial: true) { update(frame) }
        .onChange(of: reduced) { dialAngle = 0; change = nil }
        .task(id: change?.start) {
            guard let active = change else { return }
            try? await Task.sleep(until: active.start.advanced(by: .seconds(active.duration)), clock: .continuous)
            guard !Task.isCancelled, active.start == change?.start else { return }
            change = nil
        }
    }

    private func update(_ frame: Frame) {
        let prior = settled
        settled = frame
        guard let prior, prior.url != frame.url else { return }
        let direction: CGFloat
        if model.effectNeighbor(-1)?.url == prior.url && model.effectNeighbor(1)?.url == prior.url {
            direction = CGFloat(model.browseDirection)
        } else if model.effectNeighbor(-1)?.url == prior.url {
            direction = 1
        } else if model.effectNeighbor(1)?.url == prior.url {
            direction = -1
        } else {
            direction = frame.number < prior.number ? -1 : 1
        }
        let source = angle ?? CGFloat(prior.number - 1) * 15
        let start = movement(prior).angle
        angle = source + direction * 15
        guard !reduced else { change = nil; return }
        let automatic = model.slideshowFade(for: frame.url) != nil
        let duration = automatic ? CameraMechanism.duration : (change == nil ? 0.27 : 0.15)
        change = Change(start: .now, previous: prior, from: start, duration: duration)
    }

    private func movement(_ frame: Frame) -> CameraMechanism {
        let end = angle ?? CGFloat(frame.number - 1) * 15
        return CameraMechanism(previous: change?.previous.number ?? frame.number, next: frame.number,
                               turn: change?.progress ?? 1, origin: (change?.from ?? end) + dialAngle,
                               target: end + dialAngle, reduced: reduced)
    }

    private func mechanism(_ frame: Frame, scale k: CGFloat) -> some View {
        let action = movement(frame)
        let window = CameraMechanism.screen
        let shown = action.turn < 0.5 ? (change?.previous ?? frame) : frame
        let ambient = model.settings.ambientBackground && !ShotHooks.ambientOff
        let date = model.presentationDate(for: shown.url)
        return ZStack(alignment: .topLeading) {
            shown.photo.mounted(CGSize(width: window.width * k, height: window.height * k), ambient: ambient,
                                video: model.effectVideoOwner(for: shown.url, in: .camera),
                                motion: model.effectMotion(for: shown.url, in: .camera), still: model.effectStill(for: shown.url))
                .clipShape(RoundedRectangle(cornerRadius: 9 * k))
                .position(x: window.midX * k, y: window.midY * k)
            Canvas { context, _ in
                context.withCGContext { c in
                    c.scaleBy(x: k, y: k)
                    if let date {
                        // 日期在照片上、快门帘下面
                        let fit = shown.photo.printSize(window.size)
                        let screen = CGRect(origin: .zero, size: window.size)
                        c.saveGState()
                        c.translateBy(x: window.minX, y: window.maxY)
                        c.scaleBy(x: 1, y: -1)
                        c.clip(to: screen)
                        DateMark.digits(c, date, photo: CGRect(x: screen.midX - fit.width / 2, y: screen.midY - fit.height / 2,
                                                               width: fit.width, height: fit.height),
                                        screen: screen, unit: max(1, 10 / max(1, DateMark.digitHeight * k)))
                        c.restoreGState()
                    }
                    action.draw(in: c)
                }
            }
            .compositingGroup()   // 快门帘单独合成：直接盖在动图上时，动图每一帧都会在显卡那边多存一份
        }
        .frame(width: CameraMechanism.body.width * k, height: CameraMechanism.body.height * k)
    }

    private func keys(_ k: CGFloat) -> some View {
        let box = CameraMechanism.keys
        return HStack(spacing: 0) {
            ForEach([-1, 1], id: \.self) { step in
                Button { step < 0 ? model.previous() : model.next() } label: {
                    Color.white.opacity(hovered == step ? 0.15 : 0)
                        .frame(width: box.width * k / 2, height: box.height * k)
                        .frame(minHeight: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 ? step : nil }
                .accessibilityLabel(step < 0 ? Text("上一张") : Text("下一张"))
            }
        }
        .clipShape(Capsule())
    }

    private func dial(_ k: CGFloat) -> some View {
        Circle()
            .strokeBorder(.white.opacity(hovered == 2 ? 0.32 : 0), lineWidth: 4 * k)
            .frame(width: 300 * k, height: 300 * k)
            .contentShape(Circle())
            .onHover { hovered = $0 ? 2 : nil }
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                if hypot(value.translation.width, value.translation.height) >= 4 { dialMoved = true }
                let here = atan2(value.location.y - 150 * k, value.location.x - 150 * k)
                if let start = dialStart {
                    let delta = atan2(sin(here - start), cos(here - start))
                    if abs(delta) > 0.42 {
                        dialMoved = true
                        delta > 0 ? model.next() : model.previous()
                        dialStart = here
                        dialAngle = 0
                    } else { dialAngle = delta * 35 }
                } else { dialStart = here }
            }.onEnded { value in
                if !dialMoved && hypot(value.translation.width, value.translation.height) < 4 {
                    value.location.x < 150 * k ? model.previous() : model.next()
                }
                dialMoved = false
                dialStart = nil
                dialAngle = 0
            })
            .accessibilityElement().accessibilityLabel(Text("拨盘"))
            .accessibilityValue(Text(verbatim: String(model.slideshowPosition)))
            .accessibilityAdjustableAction { $0 == .increment ? model.next() : model.previous() }
    }
}
