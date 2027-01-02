import SwiftUI

struct HallEffectStage: View {
    let model: BrowserModel
    let image: CGImage?
    let size: CGSize
    @ViewerReduceMotion private var reduced
    @State private var previous = PrintRoll()
    @State private var drag: CGFloat = 0

    var body: some View {
        let wall = HallLayout(size: size)
        let roll = previous.updating(slots: model.effectPrints, direction: model.browseDirection,
                                     image: image, rotation: model.stageRotation) { item in
            ThumbnailStore.large.cached(item)?.image ?? ThumbnailStore.shared.cached(item)?.image
        }
        let duration = model.slideshowFade(for: roll.front?.item.url) ?? 0.24
        ZStack {
            ForEach(roll.cards) { card in
                panel(card, wall: wall)
                    .transition(.asymmetric(insertion: .offset(x: CGFloat(card.side) * size.width * 0.32),
                                            removal: .identity))
                    .task(id: card.item) {
                        guard let thumb = await ThumbnailStore.large.thumbnail(for: card.item)?.image,
                              !Task.isCancelled else { return }
                        previous.install(thumb, for: card.item)
                    }
            }
            // 固定手势命中区，松手后不让刚刚退到侧面的照片收到同一次点击。
            Color.clear.frame(width: wall.frame.width, height: wall.frame.height)
                .contentShape(Rectangle())
                .gesture(swipe(wall))
                .onTapGesture(count: 2) { if model.slideshow == nil { model.zoom(.toggle) } }
                .allowsHitTesting(model.current?.kind != .video)
                .zIndex(2)
        }
        .animation(reduced ? nil : .easeInOut(duration: duration), value: roll.front?.id)
        .onChange(of: reduced) { drag = 0 }
        .onChange(of: roll, initial: true) { previous = roll }
    }

    @ViewBuilder
    private func panel(_ card: PrintRoll.Card, wall: HallLayout) -> some View {
        if let bitmap = card.image {
            let front = card.side == 0
            let photo = EffectPhoto(image: bitmap, rotation: card.rotation)
            let ambient = model.settings.ambientBackground && !ShotHooks.ambientOff
            let video = front ? model.effectVideoOwner(for: card.item.url, in: .hall) : nil
            let motion = front ? model.effectMotion(for: card.item.url, in: .hall) : nil
            let position = CGFloat(card.side) + drag
            Button {
                guard !front, model.effectNeighbor(card.side) == card.item else { return }
                card.side < 0 ? model.previous() : model.next()
            } label: {
                photo.mounted(wall.frame, ambient: ambient, video: video, motion: motion, still: model.effectStill(for: card.item.url))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.28)) }
                    .shadow(color: .black.opacity(0.45), radius: 16, y: 9)
                    .background {
                        photo.mounted(wall.frame, ambient: ambient).scaleEffect(x: 1, y: -1)
                            .mask(LinearGradient(colors: [.white.opacity(0.20), .clear],
                                                 startPoint: .top, endPoint: .init(x: 0.5, y: 0.18)))
                            .offset(y: wall.frame.height + 6).allowsHitTesting(false)
                    }
                    .transaction { $0.animation = nil }
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!front)
            .accessibilityHidden(front)
            .accessibilityLabel(Text(verbatim: card.item.name))
            .modifier(HallMovement(layout: wall, side: position))
            .zIndex(wall.pose(position).zIndex)
        } else {
            // 未命中缓存的空展位仍要挂载缩略图任务。
            Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
        }
    }

    private func swipe(_ wall: HallLayout) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { gesture in
                guard !reduced else { return }
                let distance = max(1, wall.pose(1).offset.x)
                drag = max(-0.5, min(0.5, gesture.translation.width / distance))
            }
            .onEnded { gesture in
                let t = gesture.translation
                if abs(t.width) > max(28, abs(t.height)) {
                    t.width < 0 ? model.next() : model.previous()
                }
                withAnimation(reduced ? nil : .easeOut(duration: 0.18)) { drag = 0 }
            }
    }
}

/// 几何插值在位图之外。邻片、中央和反射共用同一张照片，不做透明度交叉淡入。
nonisolated private struct HallMovement: ViewModifier, Animatable {
    let layout: HallLayout
    var side: CGFloat
    var animatableData: CGFloat {
        get { side }
        set { side = newValue }
    }

    func body(content: Content) -> some View {
        let pose = layout.pose(side)
        content
            .overlay { RoundedRectangle(cornerRadius: 7).fill(.black.opacity(pose.shade)).allowsHitTesting(false) }
            .rotation3DEffect(.degrees(pose.angle), axis: (0, 1, 0), perspective: layout.frame.width * pose.scale / pose.depth)
            .scaleEffect(pose.scale)
            .offset(x: pose.offset.x, y: pose.offset.y)
    }
}
