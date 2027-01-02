import SwiftUI

struct ViewingEffectsMenu: View {
    let model: BrowserModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: ViewingEffect?

    private let effects = ViewingEffect.menuOrder

    var body: some View {
        VStack(alignment: .leading, spacing: YilanOptionLayout.spacing) {
            Text("特效").yilanPopoverTitle().padding(.horizontal, 10).padding(.vertical, 5)
            ForEach(effects) { effect in
                let current = model.presentedViewingEffect == effect
                YilanChoiceRow(title: effect.title, symbol: effect.symbol, selected: current) {
                    model.chooseViewingEffect(effect)
                    dismiss()
                }
                // 系统没开“键盘导航”时按钮接不到焦点，由这一行自己接（VA5-48）
                .focusable(!NSApp.isFullKeyboardAccessEnabled)
                .focusEffectDisabled()
                .focused($focus, equals: effect)
                .onKeyPress(keys: [.return, .space], phases: .down) { _ in
                    model.chooseViewingEffect(effect)
                    dismiss()
                    return .handled
                }
            }
        }
        .padding(9).frame(width: 220)
        .modifier(YilanPopoverBackdrop())
        .onAppear { focus = model.presentedViewingEffect }
        .onMoveCommand { direction in
            guard direction == .up || direction == .down else { return }
            let index = effects.firstIndex(of: focus ?? model.presentedViewingEffect) ?? 0
            focus = effects[(index + (direction == .up ? -1 : 1) + effects.count) % effects.count]
        }
        .onExitCommand { dismiss() }
    }
}

struct ViewingEffectStage: View {
    let model: BrowserModel
    let image: CGImage?
    @State private var bitmaps = EffectBitmapStore()
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // 视频的垫底图本来就小，而且要和视频画面逐点对齐，不重画。动图直接用解码好的那几帧，不多占一份
            let asIs = model.current?.kind == .video || (model.displayedItem == model.stageItem && model.displayed?.isAnimated == true)
            let request = EffectBitmapStore.Request(url: model.stageItem?.url, image: asIs ? nil : self.image,
                                                    limit: EffectBitmap.limit(size, scale: displayScale))
            let image = asIs ? self.image : bitmaps.image(for: request) {
                model.stageItem.flatMap(EffectBitmapStore.thumbnail)
            }
            ZStack {
                switch model.presentedViewingEffect {
                case .camera, .projector:
                    MechanismStage(model: model, image: image, size: size)
                        .id(model.folderURL)
                case .paper:
                    SuspendedEffectStage(model: model, image: image, size: size)
                        .id(model.folderURL)
                        .clipped()
                case .hall:
                    // 侧片贴近边界，往外多留 40 点再裁，阴影才不会被切出直边。
                    HallEffectStage(model: model, image: image, size: size)
                        .id(model.folderURL)
                        .frame(width: size.width, height: size.height)
                        .background { WallDateLayer(model: model, size: size) }
                        .padding(40).clipped().padding(-40)
                case .plain: EmptyView()
                }
            }
            .task(id: request) { await bitmaps.prepare(request) }
            // 相机不裁边：机身几乎占满这一块，阴影要自然淡出，裁掉会留下一条直边。
            // 环幕和悬影的侧片会滑出边界，各自裁在里面。
            .frame(width: size.width, height: size.height)
        }
    }
}

/// 机身上的照片、编号和旋转总是一起更新。按文件夹隔离，切到播放或失败状态时销毁。
struct MechanismFrame: Equatable {
    let photo: EffectPhoto
    let url: URL?
    let index: Int
    let number: Int

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.url == rhs.url && lhs.index == rhs.index && lhs.number == rhs.number
            && lhs.photo.rotation == rhs.photo.rotation && lhs.photo.image === rhs.photo.image
    }
}

private struct MechanismStage: View {
    let model: BrowserModel
    let image: CGImage?
    let size: CGSize
    @State private var retained: MechanismFrame?

    var body: some View {
        let pending = image.map {
            MechanismFrame(photo: EffectPhoto(image: $0, rotation: model.stageRotation),
                           url: model.current?.url, index: model.currentIndex ?? 0, number: model.slideshowPosition)
        }
        if let frame = pending ?? retained {
            Group {
                if model.presentedViewingEffect == .camera {
                    CameraEffectStage(model: model, frame: frame, size: size)
                } else {
                    ProjectorEffectStage(model: model, frame: frame, size: size)
                }
            }
            .onChange(of: pending, initial: true) { if let pending { retained = pending } }
        }
    }
}

struct EffectPhoto {
    let image: CGImage
    let rotation: Int
    private var angle: Angle { .degrees(Double(rotation) * 90) }

    func printSize(_ size: CGSize) -> CGSize {
        let portrait = !rotation.isMultiple(of: 2)
        let w = CGFloat(portrait ? image.height : image.width)
        let h = CGFloat(portrait ? image.width : image.height)
        let scale = max(0, min(size.width / w, size.height / h))
        return CGSize(width: w * scale, height: h * scale)
    }

    func photo(_ size: CGSize) -> some View {
        let swap = !rotation.isMultiple(of: 2)
        return Image(decorative: image, scale: 1)
            .resizable().interpolation(.high)
            .frame(width: swap ? size.height : size.width, height: swap ? size.width : size.height)
            .rotationEffect(angle)
            .frame(width: size.width, height: size.height)
    }
}
