import SwiftUI

/// 在现有标题按钮内提示可展开，封面本身不增加按钮或读屏焦点。
struct YilanAlbumCover: View {
    let items: [MediaItem]
    var menuOpen = false
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.controlActiveState) private var window
    @ViewerReduceMotion private var reduced

    struct Pose: Equatable {
        let angle, scale, x, y: Double

        init(index: Int, expanded: Bool, reduced: Bool) {
            let raised = expanded && !reduced
            let side: Double = index == 0 ? 0 : index == 1 ? -1 : 1
            angle = side * (raised ? 15 : 9)
            x = side * (raised ? 8 : 4)
            y = index == 0 && !raised ? 2 : -1
            scale = raised ? (index == 0 ? 1.04 : 0.94) : 1
        }
    }

    var body: some View {
        let active = enabled && window != .inactive && (hovered || menuOpen)
        let duration = active ? YilanMetrics.coverExpandDuration : YilanMetrics.coverCollapseDuration
        ZStack {
            if items.isEmpty {
                Image("VacantFolder").resizable().scaledToFit()
            } else {
                ForEach(Array(items.prefix(3).enumerated().reversed()), id: \.element.url) { index, item in
                    let pose = Pose(index: index, expanded: active, reduced: reduced)
                    StackThumbnail(item: item)
                        .scaleEffect(0.57 * pose.scale)
                        .frame(width: 39, height: 27)
                        .rotationEffect(.degrees(pose.angle))
                        .offset(x: pose.x, y: pose.y)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: 52, height: 34)
        .contentShape(Rectangle())
        .brightness(active && (items.isEmpty || reduced) ? 0.08 : 0)
        .animation(reduced || !enabled ? nil : .easeOut(duration: duration), value: active)
        .onHover { hovered = $0 }
        .onDisappear { hovered = false }
        .accessibilityHidden(true)
    }
}

/// 确认框里叠放的一张小缩略图（单项删除确认框顶部也用它，设计稿 449）
struct StackThumbnail: View {
    let item: MediaItem
    var size = CGSize(width: 68, height: 46)
    /// 叠片里带白边；单独放一张时只有一圈细线
    var framed = true
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color(red: 28 / 255, green: 29 / 255, blue: 33 / 255)
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            }
        }
        .modifier(YilanPhotoFrame(size: size, framed: framed))
        .task(id: item) {
            image = ThumbnailStore.shared.cached(item)?.image
            guard image == nil else { return }
            let result = await ThumbnailStore.shared.thumbnail(for: item)
            guard !Task.isCancelled else { return }
            image = result?.image
        }
    }
}

/// 确认框里照片的裁切、圆角、描边和阴影
struct YilanPhotoFrame: ViewModifier {
    let size: CGSize
    var framed = true

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: YilanMetrics.thumbnailRadius, style: .continuous)
        content
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay(shape.stroke(Color.white.opacity(framed ? 0.85 : 0.32), lineWidth: framed ? 1.5 : 1))
            .shadow(color: .black.opacity(framed ? 0.45 : 0.3), radius: framed ? 7 : 4, y: framed ? 6 : 3)
    }
}
