import AppKit

/// 文件夹和媒体格子共用一个勾选标记。命中仍由整个格子处理。
final class PickBadge: NSView {
    private var picked = false
    private var focused = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func place(in box: CGRect) {
        frame = CGRect(x: box.maxX - 32, y: box.minY + 6, width: 26, height: 26)
    }

    func update(picking: Bool, picked: Bool, focused: Bool) {
        isHidden = !picking
        guard self.picked != picked || self.focused != focused else { return }
        self.picked = picked
        self.focused = focused
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let circle = bounds.insetBy(dx: 3, dy: 3)
        context.saveGState()
        context.setShadow(offset: .zero, blur: 4, color: NSColor.black.cgColor)
        context.setFillColor((picked ? NSColor(YilanColor.control) : NSColor.black.withAlphaComponent(0.2)).cgColor)
        context.fillEllipse(in: circle)
        context.restoreGState()
        context.setLineWidth(1)
        context.setStrokeColor((picked ? NSColor(YilanColor.selectionRing) : .white).cgColor)
        context.strokeEllipse(in: circle)
        if focused {
            context.setStrokeColor(NSColor(YilanColor.focus).cgColor)
            context.strokeEllipse(in: circle.insetBy(dx: -2, dy: -2))
        }
        if picked {
            context.setStrokeColor(NSColor(YilanColor.onPrimary).cgColor)
            context.setLineWidth(1.6)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.move(to: CGPoint(x: 8, y: 13))
            context.addLine(to: CGPoint(x: 12, y: 9))
            context.addLine(to: CGPoint(x: 18, y: 17))
            context.strokePath()
        }
    }
}
