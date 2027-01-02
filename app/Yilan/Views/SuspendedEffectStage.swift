import AVFoundation
import SwiftUI

/// 只走最后一次请求的路程。打断时以镜头此刻的位置为起点，不等待旧动画结束。
nonisolated struct SuspendedFlight {
    let start: ContinuousClock.Instant
    let origin: CGFloat
    let target: CGFloat
    let duration: Double

    init?(from origin: CGFloat, to target: CGFloat, automatic: Bool, reduced: Bool,
          now: ContinuousClock.Instant = .now) {
        guard !reduced, abs(target - origin) > 0.0001 else { return nil }
        self.start = now
        self.target = target
        self.origin = min(target + 2, max(target - 2, origin))
        duration = automatic ? 1.2 : 0.44
    }

    func position(at now: ContinuousClock.Instant = .now) -> CGFloat {
        let t = start.duration(to: now).components
        let elapsed = Double(t.seconds) + Double(t.attoseconds) * 1e-18
        return origin + (target - origin) * SuspendedLayout.eased(CGFloat(elapsed / duration))
    }
}

struct SuspendedEffectStage: View {
    let model: BrowserModel
    let image: CGImage?
    let size: CGSize
    @ViewerReduceMotion private var reduced
    @State private var roll = PrintRoll()
    @State private var flight: SuspendedFlight?
    @State private var drag: CGFloat = 0

    var body: some View {
        let pending = roll.updating(slots: model.suspendedPrints, direction: model.browseDirection,
                                    image: image, rotation: model.stageRotation) { item in
            ThumbnailStore.large.cached(item)?.image ?? ThumbnailStore.shared.cached(item)?.image
        }
        let layout = SuspendedLayout(size: size)
        let ambient = model.settings.ambientBackground && !ShotHooks.ambientOff
        ZStack {
            if ambient { SuspendedRoom() }
            TimelineView(.animation(minimumInterval: 1 / 60, paused: flight == nil || reduced)) { _ in
                gallery(layout, ambient: ambient)
            }
            Color.clear.frame(width: layout.frame.width, height: layout.frame.height)
                .contentShape(Rectangle())
                .gesture(swipe)
                .onTapGesture(count: 2) { if model.slideshow == nil { model.zoom(.toggle) } }
                .allowsHitTesting(model.current?.kind != .video)
        }
        .frame(width: size.width, height: size.height)
        .onChange(of: pending, initial: true) { update(pending) }
        .onChange(of: reduced) { flight = nil; drag = 0 }
        .task(id: flight?.start) {
            guard let active = flight else { return }
            try? await Task.sleep(until: active.start.advanced(by: .seconds(active.duration)), clock: .continuous)
            guard !Task.isCancelled, active.start == flight?.start else { return }
            flight = nil
        }
    }

    private func update(_ next: PrintRoll) {
        let before = roll.front?.id
        roll = next
        guard let first = before, let last = next.front?.id else { flight = nil; return }
        guard first != last else { return }
        let now = ContinuousClock.now
        let origin = flight?.position(at: now) ?? CGFloat(first.position)
        // 跳到远处没有共同展位，直接落在目标，避免在空走廊中穿行。
        let jump = abs(last.position - first.position) > 2
        flight = SuspendedFlight(from: origin - drag, to: CGFloat(last.position),
                                 automatic: model.slideshowFade(for: last.url) != nil,
                                 reduced: reduced || jump, now: now)
        drag = 0
    }

    private func gallery(_ layout: SuspendedLayout, ambient: Bool) -> some View {
        let target = CGFloat(roll.front?.id.position ?? 0)
        let position = reduced ? target : (flight?.position() ?? target) - drag
        return ZStack {
            ForEach(roll.cards) { card in
                let side = CGFloat(card.id.position) - position
                let pose = layout.pose(side)
                ZStack {
                    if let image = card.image {
                        let photo = EffectPhoto(image: image, rotation: card.rotation)
                        Button {
                            choose(card)
                        } label: {
                            HangingPrint(photo: photo, date: model.presentationDate(for: card.item.url), layout: layout, ambient: ambient, pose: pose,
                                         video: card.side == 0 ? model.effectVideoOwner(for: card.item.url, in: .paper) : nil,
                                         motion: card.side == 0 ? model.effectMotion(for: card.item.url, in: .paper) : nil,
                                         still: model.effectStill(for: card.item.url))
                        }
                        .buttonStyle(.plain)
                        .allowsHitTesting(card.side != 0)
                        .accessibilityHidden(card.side == 0)
                        .accessibilityLabel(Text(verbatim: card.item.name))
                    } else {
                        Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
                    }
                }
                .offset(x: pose.offset.x, y: pose.offset.y)
                .zIndex(pose.zIndex)
                .task(id: card.item) {
                    guard let thumb = await ThumbnailStore.large.thumbnail(for: card.item)?.image,
                          !Task.isCancelled else { return }
                    roll.install(thumb, for: card.item)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .transaction { $0.animation = nil }
    }

    private func choose(_ card: PrintRoll.Card) {
        guard card.side != 0, model.effectNeighbor(card.side) == card.item else { return }
        if abs(card.side) == 1 {
            model.step(card.side)
        } else if let index = model.items.firstIndex(of: card.item) {
            model.select(index)
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard !reduced else { return }
                drag = min(0.65, max(-0.65, value.translation.width / max(1, size.width * 0.47)))
            }
            .onEnded { value in
                let t = value.translation
                let before = model.current
                if abs(t.width) > max(28, abs(t.height)) {
                    t.width < 0 ? model.next() : model.previous()
                }
                guard model.current == before, drag != 0 else { return }
                let target = CGFloat(roll.front?.id.position ?? 0)
                flight = SuspendedFlight(from: (flight?.position() ?? target) - drag, to: target,
                                         automatic: false, reduced: reduced)
                drag = 0
            }
    }
}

private struct HangingPrint: View {
    let photo: EffectPhoto
    let date: PhotoDate?
    let layout: SuspendedLayout
    let ambient: Bool
    let pose: SuspendedLayout.Pose
    let video: EffectVideoOwner?
    let motion: EffectMotion?
    let still: CGImage?

    var body: some View {
        let frame = layout.frame
        let rect = layout.photoRect
        let shape = RoundedRectangle(cornerRadius: 1.5)
        shape
            .fill(LinearGradient(colors: [Color(hex: 0xece6d8), Color(hex: 0xfaf8ed),
                                          Color(hex: 0xf5f2e9), Color(hex: 0xe2decf)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { shape.strokeBorder(.white.opacity(0.60)) }
            .overlay { photo.mounted(rect.size, ambient: ambient, video: video, motion: motion, still: still).position(x: rect.midX, y: rect.midY) }
            .overlay {
                DateMarkLayer(date: date) { c, date, size in
                    let foot = size.height - rect.maxY
                    c.translateBy(x: rect.minX, y: foot / 2)
                    DateMark.note(c, date, width: rect.width, foot: foot, smallest: 11)
                }
            }
            .frame(width: frame.width, height: frame.height)
            .background { shape.fill(Color(hex: 0xc9bfae)).offset(y: 2) }
            .shadow(color: .black.opacity(0.35), radius: 4, y: 4)
            .shadow(color: .black.opacity(0.50), radius: frame.width * 0.033, y: frame.width * 0.042)
            .overlay { shape.fill(.black.opacity(pose.shade)) }
            .blur(radius: video == nil ? pose.blur : 0)
            .overlay { hangers(frame) }
            .background {
                Ellipse().fill(.black.opacity(0.48))
                    .frame(width: frame.width * 0.8, height: frame.height * 0.075)
                    .blur(radius: frame.height * 0.036)
                    .offset(y: frame.height * 0.71).allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .rotationEffect(.degrees(pose.roll))
            .rotation3DEffect(.degrees(pose.angle), axis: (0, 1, 0), perspective: frame.width * pose.scale / pose.depth)
            .scaleEffect(pose.scale)
    }

    private func hangers(_ frame: CGSize) -> some View {
        let width = layout.clipWidth
        return ZStack(alignment: .topLeading) {
            ForEach([0.15, 0.85], id: \.self) { fraction in
                let x = frame.width * fraction
                Rectangle()
                    .fill(LinearGradient(colors: [Color(hex: 0x453c31), Color(hex: 0xd2c6ac)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 1, height: frame.height * 2.5)
                    .opacity(0.68).position(x: x, y: -frame.height * 1.25)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(LinearGradient(colors: [0x493f2e, 0xd1b988, 0xa88d58, 0xe7d8b1, 0xb79c69, 0x625238, 0x413424]
                        .map { Color(hex: UInt32($0)) }, startPoint: .leading, endPoint: .trailing))
                    .frame(width: width, height: width / 0.78)
                    .shadow(color: .black.opacity(0.34), radius: 1, y: 1)
                    .position(x: x, y: 0)
            }
        }
        .opacity(1 - pose.shade).allowsHitTesting(false)
    }
}

private struct SuspendedRoom: View {
    var body: some View {
        LinearGradient(colors: [Color(hex: 0x141616), Color(hex: 0x282721), Color(hex: 0x161716), Color(hex: 0x111212)],
                       startPoint: .top, endPoint: .bottom)
            .overlay {
                EllipticalGradient(colors: [Color(hex: 0x817361).opacity(0.48), .clear], center: .init(x: 0.5, y: 0.11),
                                   startRadiusFraction: 0, endRadiusFraction: 0.62)
            }
            .overlay {
                EllipticalGradient(colors: [.clear, .black.opacity(0.44)], center: .center,
                                   startRadiusFraction: 0.32, endRadiusFraction: 0.74)
            }
            .opacity(0.82)
            .mask(LinearGradient(stops: [.init(color: .white, location: 0.82), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
    }
}
