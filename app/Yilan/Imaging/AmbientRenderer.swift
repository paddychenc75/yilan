import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// 环境光（v0.8 第二轮界面 UI-50，设计稿 material.css `.aura`：照片大小的一张图，模糊 65、饱和 1.04、透明 32%）。
/// 把当前图片的小图（长边 96 像素）放在一块四周留了边的画布中间，做高斯模糊，让颜色往四周散开；透明度在界面上加。
/// 模糊半径按“这张照片在 1280 × 800 窗口的照片区里放到最大时的大小”换算成小图的像素，界面上按照片的实际大小拉伸，
/// 所以窗口大小变了色光跟着按比例缩放。界面上不做实时模糊，换图、开关信息面板时只是摆放一张现成的小图
enum AmbientRenderer {
    /// 在 sRGB（带伽马）里做模糊和饱和度，和设计稿 css 的 filter 一样。Core Image 默认在线性空间里算，
    /// 模糊散开的颜色看起来会远比设计稿宽、亮（离照片边一个模糊半径处约是 css 的 2.6 倍）
    private static let context = CIContext(options: [.cacheIntermediates: false,
                                                     .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])

    /// 小图长边的像素
    static let side: CGFloat = 96
    /// 换算模糊半径用的照片区：1280 × 800 窗口、边栏收起、缩略图栏显示时（UI-52：左右 32、上 64、下 132）
    static let nominalArea = CGSize(width: 1216, height: 604)
    /// 编辑模式照 0.7 的饱和度（0.7 是 1.7，这里的小图已经是 1.04）
    static let legacySaturationBoost: Double = 1.7 / Look.ambientSaturation

    /// 输入缩略图，输出已经模糊好的小图（照片在中间，长边 96 像素，四周各留 padding 像素让颜色散开）
    static func render(_ source: CGImage) -> CGImage? {
        let input = CIImage(cgImage: source)
        let w = max(input.extent.width, 1), h = max(input.extent.height, 1)
        let scale = side / max(w, h)
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let smallSize = CGSize(width: (w * scale).rounded(), height: (h * scale).rounded())
        let sigma = blurPixels(sourceSize: CGSize(width: w, height: h))
        let pad = (sigma * 3).rounded(.up)

        // 照片四周是透明的，模糊后颜色往外散开、越远越淡（和 css 的 filter: blur 一样）
        let canvas = CGRect(x: -pad, y: -pad, width: smallSize.width + 2 * pad, height: smallSize.height + 2 * pad)
        let placed = small.cropped(to: CGRect(origin: .zero, size: smallSize))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = placed
        blur.radius = Float(sigma)

        let color = CIFilter.colorControls()
        color.inputImage = blur.outputImage
        color.saturation = Float(Look.ambientSaturation)

        guard let output = color.outputImage?.cropped(to: canvas) else { return nil }
        return context.createCGImage(output, from: canvas)
    }

    /// 模糊半径（小图的像素）：65 点按照片在 nominalArea 里放到最大时，小图 1 像素对应多少点换算。
    /// 只看宽高比（输入是缩略图，不知道原图多大）：比照片区还小的照片显示得小，色光跟着按比例小，模糊也跟着窄一些
    static func blurPixels(sourceSize: CGSize) -> CGFloat {
        let w = max(sourceSize.width, 1), h = max(sourceSize.height, 1)
        let fit = min(nominalArea.width / w, nominalArea.height / h)
        let shownLong = max(w, h) * fit                 // 照片长边显示多少点
        let pointsPerPixel = max(shownLong / side, 0.01)
        return min(max(Look.ambientBlur / pointsPerPixel, 2), 40)
    }

    /// 小图（imageSize，带四周的边）摆在照片上时的大小：中间那块照片正好盖住 photo。
    /// 边的宽度从画布算：长边 = 96 + 2 × 边（两条边一样宽）。turns 为奇数时 photo 已经是转过的宽高，这里按没转的算
    static func placement(imageSize: CGSize, photo: CGRect, turns: Int) -> CGSize {
        let pad = max(0, (max(imageSize.width, imageSize.height) - side) / 2)
        let inner = CGSize(width: max(imageSize.width - 2 * pad, 1), height: max(imageSize.height - 2 * pad, 1))
        let shown = turns % 2 != 0 ? CGSize(width: photo.height, height: photo.width) : photo.size
        let sx = shown.width / inner.width, sy = shown.height / inner.height
        return CGSize(width: imageSize.width * sx, height: imageSize.height * sy)
    }
}
extension AmbientRenderer {
    /// 换文件夹后清掉 Core Image 留着的中间结果和渲染缓存（v0.8 内存：换 20 个文件夹后这一类多约 2 MB）
    static func clearCaches() {
        context.clearCaches()
    }
}

/// 环境光小图的内存缓存（每张 96 像素宽，约 27 KB）。记下放过的路径，换文件夹后可以只留当前文件夹的
@MainActor
final class AmbientCache {
    private let memory = NSCache<NSURL, CGImageBox>()
    private var keys: Set<URL> = []

    init(countLimit: Int = 200) {
        memory.countLimit = countLimit
    }

    func image(for url: URL) -> CGImage? {
        memory.object(forKey: url as NSURL)?.image
    }

    func store(_ image: CGImage, for url: URL) {
        memory.setObject(CGImageBox(image), forKey: url as NSURL)
        keys.insert(url)
    }

    func forget(_ urls: Set<URL>) {
        for url in urls { memory.removeObject(forKey: url as NSURL) }
        keys.subtract(urls)
    }

    /// 只留这个文件夹里的（换文件夹 2 秒后，和缩略图内存缓存一起清）
    func retainOnly(folder: String) {
        let drop = keys.filter { $0.deletingLastPathComponent().standardizedFileURL.path != folder }
        forget(drop)
    }

    /// 记着的路径数（测试用）
    var keyCount: Int { keys.count }
}
