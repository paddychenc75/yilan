import AppKit
import SwiftUI

// 访达标签的显示（v0.6 TG1，设计稿 314、316、317、318、324）。只读，写标签还没做

/// 色点的样子
struct TagDotStyle: Equatable {
    /// 色点直径（不含描边）
    var diameter: CGFloat
    /// 外面一圈深色描边
    var stroke: CGFloat
    var strokeColor: Color
    /// 每多一个色点加宽多少（后一个压住前一个的部分 = 直径 + 描边 × 2 − step）
    var step: CGFloat

    /// 缩略图右上角（设计稿 314）：直径 8，外面一圈 1.5 的 #0A0A0C 85% 描边（整体 11），每多一个加宽 5
    static let thumbnail = TagDotStyle(diameter: 8, stroke: 1.5, strokeColor: Color(red: 10 / 255, green: 10 / 255, blue: 12 / 255).opacity(0.85), step: 5)
    /// 信息行、信息条（设计稿 316）：直径 10，1pt #000 40% 描边，每个压住前一个 4
    static let infoRow = TagDotStyle(diameter: 10, stroke: 1, strokeColor: .black.opacity(0.4), step: 8)

    var outer: CGFloat { diameter + stroke * 2 }

    func width(_ count: Int) -> CGFloat { count == 0 ? 0 : outer + step * CGFloat(count - 1) }

    /// 放得下几个（spec TG1-04：按 3 → 2 → 1 → 不显示 依次减少）
    func fitting(_ wanted: Int, in available: CGFloat) -> Int {
        var n = min(wanted, 3)
        while n > 0, width(n) > available { n -= 1 }
        return n
    }
}

/// 叠放的色点：colors 从左到右，左边的压在上面（和访达一样，最后一个标签在最左，实验 T1）
struct TagDots: View {
    let colors: [TagColor]
    var style: TagDotStyle = .thumbnail
    var shadow = false

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(Array(colors.enumerated()), id: \.offset) { i, color in
                Circle()
                    .fill(color.color)
                    .frame(width: style.diameter, height: style.diameter)
                    .padding(style.stroke)
                    .background(Circle().fill(style.strokeColor))
                    .offset(x: style.step * CGFloat(i))
                    .zIndex(Double(colors.count - i))
            }
        }
        .frame(width: style.width(colors.count), height: style.outer, alignment: .leading)
        .shadow(color: shadow ? .black.opacity(0.35) : .clear, radius: 1, y: 0.5)
        .accessibilityHidden(true)
    }
}

/// 信息面板「标签」一组里的一个胶囊（设计稿 317、318）：高 22，白 9% 底；色点 9 或空心圆圈 + 名字 11.5pt
struct TagCapsule: View {
    let tag: FinderTag

    var body: some View {
        HStack(spacing: 6) {
            TagMark(color: tag.color, size: 9)
            Text(verbatim: tag.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white).lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(Capsule().fill(Color.white.opacity(0.09)))
        .fixedSize()
    }
}

/// 有颜色的是实心色点，没颜色的是空心圆圈
struct TagMark: View {
    let color: TagColor?
    var size: CGFloat = 10
    /// 选中的筛选胶囊上：色点外加一圈白边（设计稿 324）
    var ring = false

    var body: some View {
        if let color {
            Circle().fill(color.color).frame(width: size, height: size)
                .overlay { if ring { Circle().strokeBorder(.white, lineWidth: 1.5).padding(-2) } }
        } else {
            Circle().strokeBorder(Color.white.opacity(0.7), lineWidth: 1).frame(width: size, height: size)
                .overlay { if ring { Circle().strokeBorder(.white, lineWidth: 1.5).padding(-2) } }
        }
    }
}

/// 图标视图格子里叠放的色点（AppKit 版，画法同 TagDots）
final class TagDotsView: NSView {
    private(set) var colors: [TagColor] = []

    override var isFlipped: Bool { true }

    func setColors(_ colors: [TagColor]) {
        guard colors != self.colors else { return }
        self.colors = colors
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let style = TagDotStyle.thumbnail
        let stroke = NSColor(red: 10 / 255, green: 10 / 255, blue: 12 / 255, alpha: 0.85)
        // 右边的先画，左边的后画、压在上面
        for (i, color) in colors.enumerated().reversed() {
            let x = style.step * CGFloat(i)
            let outer = NSRect(x: x, y: 0, width: style.outer, height: style.outer)
            stroke.setFill()
            NSBezierPath(ovalIn: outer).fill()
            color.nsColor.setFill()
            NSBezierPath(ovalIn: outer.insetBy(dx: style.stroke, dy: style.stroke)).fill()
        }
    }
}
