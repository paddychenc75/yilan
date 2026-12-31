import SwiftUI

// 玻璃悬停提示（v0.7 设计稿 .tip.gt；画板 421、422、442、457）：
// 取代系统 `.help` 的小黄框，和筛选摘要的条件列表（画板 420）同一套厚玻璃。
//
// 用法：
// 1. 被悬停的控件上加 `.glassTip(GlassTipContent(title: "播放实况", detail: "2.8 秒"), shown: hovering, alignment: .leading)`，
//    `shown` 由控件自己的悬停状态给（这样截图钩子摆出的悬停态也会出提示）；
// 2. 提示不画在控件里，而是通过偏好值交给 RootView 最上层的 `glassTipLayer()` 统一画：
//    不会被信息面板、缩略图栏盖住或裁掉，也能按整个窗口算位置、不出窗口边。
//
// 出现方式照条件列表（规格没写延迟）：鼠标一停上去就出，移开就消失；0.12 秒淡入淡出，
// 系统开了「减弱动态效果」时不做动画。读屏：控件上加 accessibilityHint，念整句提示。

/// 提示里的字：前面白字，后面灰色的数量或秒数（设计稿 .tip kbd）
struct GlassTipContent: Equatable, Sendable {
    var title: String
    var detail: String? = nil

    /// 读屏念的整句
    var spoken: String { detail.map { "\(title) \($0)" } ?? title }
}

/// 提示和控件怎么对齐（都在控件下方 8）
enum GlassTipAlignment: Sendable {
    /// 左缘对齐控件左缘（实况标记、「正在看 RAW」小标）
    case leading
    /// 右缘对齐控件右缘（小漏斗、信息行的「RAW + JPEG」）
    case trailing
    case center
}

/// 提示放在哪（纯函数，测试用）
enum GlassTipPlacement {
    /// 和控件的间距
    static let gap: CGFloat = 8
    /// 离窗口边至少留这么多
    static let margin: CGFloat = 8

    /// anchor：控件在窗口里的位置；size：提示本身的大小；container：窗口内容区的大小。
    /// 默认放在控件下方，下面放不下时放到上方；左右按对齐方式摆，超出窗口时往里挪，离边至少 8
    static func frame(anchor: CGRect, size: CGSize, container: CGSize, alignment: GlassTipAlignment) -> CGRect {
        let width = min(size.width, max(0, container.width - margin * 2))
        var x: CGFloat
        switch alignment {
        case .leading: x = anchor.minX
        case .trailing: x = anchor.maxX - width
        case .center: x = anchor.midX - width / 2
        }
        x = min(max(x, margin), container.width - margin - width)
        var y = anchor.maxY + gap
        if y + size.height > container.height - margin {
            y = max(margin, anchor.minY - gap - size.height)
        }
        return CGRect(x: x, y: y, width: width, height: size.height)
    }
}

/// 提示本身（设计稿 .tip：高 26、圆角 8、左右 9、字 12 常规；后面的灰字 11 中粗、白 44%，间距 8；厚玻璃，1pt 描边）
struct GlassTipView: View {
    let content: GlassTipContent

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: content.title)
                .font(.system(size: YilanMetrics.smallLabelSize))
                .foregroundStyle(.white)
            if let detail = content.detail {
                Text(verbatim: detail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(YilanColor.textTertiary)
                    .monospacedDigit()
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
        .padding(.horizontal, 9)
        .frame(height: 26)
        .thickGlass(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// 一条要显示的提示：哪个控件、写什么、怎么对齐
struct GlassTipRequest: Identifiable {
    let id: UUID
    let content: GlassTipContent
    let alignment: GlassTipAlignment
    let anchor: Anchor<CGRect>
}

struct GlassTipKey: PreferenceKey {
    static let defaultValue: [GlassTipRequest] = []
    static func reduce(value: inout [GlassTipRequest], nextValue: () -> [GlassTipRequest]) {
        value.append(contentsOf: nextValue())
    }
}

private struct GlassTipSource: ViewModifier {
    let content: GlassTipContent
    let shown: Bool
    let alignment: GlassTipAlignment
    let hint: Bool
    @State private var id = UUID()

    func body(content view: Content) -> some View {
        view
            .anchorPreference(key: GlassTipKey.self, value: .bounds) { anchor in
                shown && !content.title.isEmpty
                    ? [GlassTipRequest(id: id, content: content, alignment: alignment, anchor: anchor)] : []
            }
            .modifier(OptionalHint(text: hint ? content.spoken : nil))
    }
}

private struct OptionalHint: ViewModifier {
    let text: String?
    func body(content: Content) -> some View {
        if let text { content.accessibilityHint(Text(verbatim: text)) } else { content }
    }
}

extension View {
    /// 鼠标停在这个控件上时显示玻璃提示（见文件开头）。
    /// accessibilityHint：读屏把提示当作提示念出来；控件的 accessibilityLabel 已经是这句话时传 false，免得念两遍
    func glassTip(_ content: GlassTipContent, shown: Bool, alignment: GlassTipAlignment = .leading,
                  accessibilityHint: Bool = true) -> some View {
        modifier(GlassTipSource(content: content, shown: shown, alignment: alignment, hint: accessibilityHint))
    }

    /// 这一块里的提示都不出：给只用来量尺寸、看不见的副本用（它也会收到同样的悬停状态）
    func glassTipsSuppressed() -> some View {
        transformPreference(GlassTipKey.self) { $0 = [] }
    }

    /// 画全部玻璃提示的一层：加在窗口内容最外层（RootView）
    func glassTipLayer() -> some View {
        overlayPreferenceValue(GlassTipKey.self) { requests in
            GlassTipLayer(requests: requests)
        }
    }
}

private struct GlassTipLayer: View {
    let requests: [GlassTipRequest]
    @ViewerReduceMotion private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                ForEach(requests) { request in
                    GlassTipPositioner(anchor: proxy[request.anchor], alignment: request.alignment).callAsFunction {
                        GlassTipView(content: request.content)
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: requests.map(\.id))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 把提示摆到 GlassTipPlacement 算出的位置（占满整个窗口，只放一个子视图）
private struct GlassTipPositioner: Layout {
    let anchor: CGRect
    let alignment: GlassTipAlignment

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let tip = subviews.first else { return }
        let size = tip.sizeThatFits(.unspecified)
        let frame = GlassTipPlacement.frame(anchor: anchor, size: size, container: bounds.size, alignment: alignment)
        tip.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                  proposal: ProposedViewSize(width: frame.width, height: frame.height))
    }
}
