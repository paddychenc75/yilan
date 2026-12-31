import SwiftUI

/// 工具栏按钮弹出的面板共用的尺寸和底色（VA5-69）。筛选画在窗口里，排序用系统弹窗，看起来是同一种。
enum YilanPopover {
    static let width: CGFloat = 320
    static let radius: CGFloat = 18
    static let padding = EdgeInsets(top: 14, leading: 16, bottom: 12, trailing: 16)
    static let arrow = CGSize(width: 26, height: 9)
    static let surface = Color(hex: 0x26292A).opacity(0.95)

    static func base(_ display: ViewerContrast) -> Color { display.solid ? display.panelBase : surface }

    /// 箭头中心从面板左边量。面板被窗口边挤开时，箭头跟着按钮走，但不压到圆角。
    static func tip(button: CGFloat, panelLeft: CGFloat, width: CGFloat = width) -> CGFloat {
        let edge = radius + arrow.width / 2
        return min(max(button - panelLeft, edge), width - edge)
    }
}

/// 圆角矩形，上边可以带一个箭头（tip 为 nil 时没有）。箭头画在内容范围外面，不占排版的高度。
struct YilanPopoverShape: InsettableShape {
    var tip: CGFloat?
    var inset: CGFloat = 0

    func inset(by amount: CGFloat) -> Self {
        var copy = self
        copy.inset += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let body = Path(roundedRect: rect.insetBy(dx: inset, dy: inset), cornerRadius: YilanPopover.radius - inset, style: .continuous)
        guard let tip else { return body }
        let half = YilanPopover.arrow.width / 2, height = YilanPopover.arrow.height
        let x = rect.minX + tip, y = rect.minY + inset
        var arrow = Path()
        arrow.move(to: CGPoint(x: x - half, y: y))
        arrow.addCurve(to: CGPoint(x: x, y: y - height), control1: CGPoint(x: x - half * 0.45, y: y), control2: CGPoint(x: x - half * 0.32, y: y - height))
        arrow.addCurve(to: CGPoint(x: x + half, y: y), control1: CGPoint(x: x + half * 0.32, y: y - height), control2: CGPoint(x: x + half * 0.45, y: y))
        arrow.addLine(to: CGPoint(x: x + half, y: y + 1))
        arrow.addLine(to: CGPoint(x: x - half, y: y + 1))
        arrow.closeSubpath()
        return body.union(arrow)
    }
}

/// 画在窗口里的面板和提示卡片的外壳
struct YilanPopoverSurface: ViewModifier {
    let tip: CGFloat?
    private var display = ViewerContrast()

    init(tip: CGFloat? = nil) { self.tip = tip }

    func body(content: Content) -> some View {
        let shape = YilanPopoverShape(tip: tip)
        content
            .background {
                shape.fill(YilanPopover.base(display))
                    .background { if !display.solid { shape.fill(.ultraThinMaterial) } }
                    .compositingGroup()
                    .lookShadow(Look.shadowMenu, in: shape)
            }
            .overlay(shape.strokeBorder(display.solid ? display.outline : Look.glassStroke, lineWidth: Look.glassStrokeWidth)
                .allowsHitTesting(false))
    }
}

/// 系统弹窗（`.popover`）里的内容用同一种底色，连箭头一起盖住（VA5-74）。放在内容的最外层。
struct YilanPopoverBackdrop: ViewModifier {
    private var display = ViewerContrast()

    func body(content: Content) -> some View {
        content
            .foregroundStyle(YilanColor.textPrimary)
            .background { YilanPopover.base(display).padding(-40).allowsHitTesting(false) }
            .preferredColorScheme(.dark)
    }
}

extension View {
    /// 弹出面板的标题：14 号半粗。筛选、排序、特效、放映选项、标签、相机预览图共用
    func yilanPopoverTitle() -> some View {
        font(.system(size: 14, weight: .semibold))
            .foregroundStyle(YilanColor.textPrimary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// 面板的标题行：标题、可选的补充信息、关闭键
struct YilanPopoverHeader<Detail: View>: View {
    let title: LocalizedStringKey
    let close: () -> Void
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        HStack(spacing: 8) {
            Text(title).yilanPopoverTitle()
            Spacer(minLength: 8)
            detail()
            YilanCloseButton(action: close)
                .padding(.trailing, -5)
        }
    }
}

/// 分区小标题，右边可以带当前值
struct YilanPopoverSection: View {
    let title: Text
    var value: Text?

    var body: some View {
        HStack(spacing: 8) {
            title.font(.system(size: YilanMetrics.labelSize, weight: .semibold)).foregroundStyle(YilanColor.textPrimary)
            Spacer(minLength: 0)
            value?.font(.system(size: YilanMetrics.smallLabelSize)).foregroundStyle(YilanColor.textSecondary)
        }
    }
}

/// 分段里要带个数、要能单独变灰时用这一组底和选中块，样子同系统分段 YilanSegments
struct YilanSegmentTrack: ViewModifier {
    func body(content: Content) -> some View {
        content.background(RoundedRectangle(cornerRadius: YilanMetrics.compactMenuRadius, style: .continuous).fill(YilanColor.choiceTrack))
    }
}

struct YilanSegmentThumb: View {
    private var display = ViewerContrast()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: YilanMetrics.compactMenuRadius, style: .continuous)
        shape.fill(YilanColor.actionPrimary)
            .overlay { if display.markSelection { shape.strokeBorder(.white, lineWidth: 2) } }
            .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
    }
}
