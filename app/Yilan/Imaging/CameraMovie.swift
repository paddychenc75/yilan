import CoreGraphics
import Foundation

extension MovieRenderer {
    func cameraMovie(_ c: CGContext, index: Int, month: String, opacity: CGFloat, turn: CGFloat) throws {
        guard let cameraBody else { throw CocoaError(.fileReadNoSuchFile) }
        let previous = turn < 0.5 ? index : max(0, index - 1)
        let next = turn < 0.5 ? min(index + 1, plan.photos.count - 1) : index
        let mechanism = CameraMechanism(previous: previous + 1, next: next + 1, turn: turn,
                                        origin: CGFloat(previous) * 15, target: CGFloat(next) * 15,
                                        reduced: plan.reduceMotion)
        let body = CameraMechanism.body
        let screen = CameraMechanism.screen
        let image = try mounted(index, size: screen.size)
        let scale = CameraMechanism.scale(in: canvas.size)
        backdrop(c, center: 0x394845, edge: 0x0c1111)
        c.saveGState()
        c.translateBy(x: canvas.midX - body.midX * scale, y: canvas.midY - body.midY * scale)
        c.scaleBy(x: scale, y: scale)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -12), blur: 32, color: color(0x000000, 0.65))
        c.draw(cameraBody, in: body)
        c.restoreGState()
        let window = CGRect(x: screen.minX, y: body.height - screen.maxY, width: screen.width, height: screen.height)
        c.saveGState()
        c.addPath(CGPath(roundedRect: window, cornerWidth: 9, cornerHeight: 9, transform: nil))
        c.clip()
        c.draw(image, in: window)
        c.restoreGState()
        c.translateBy(x: 0, y: body.height)
        c.scaleBy(x: 1, y: -1)
        mechanism.draw(in: c)
        c.restoreGState()

        if !month.isEmpty {
            c.saveGState()
            c.setAlpha(opacity)
            c.setShadow(offset: .zero, blur: 8, color: color(0x000000))
            text(c, month, x: canvas.midX, y: 31, width: 780, size: 25, ink: 0xfff5e0)
            c.restoreGState()
        }
    }
}
