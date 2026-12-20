import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// 环境光（氛围）小图：v0.8 规格 UI-127，就是 0.7 的算法（2026-12-20 负责人选了“铺满窗口，顶底压暗”，画板 565）。
/// 把当前文件的缩略图缩到 96 像素宽，边缘向外延伸后高斯模糊 4.5、饱和 × 1.7、RGB × 0.5（Core Image 默认的线性工作空间）。
/// 界面上直接拉伸铺满看图那一层（AmbientBackdrop），不做实时模糊；换图时只是摆放一张现成的小图
enum AmbientRenderer {
    /// 默认设置（工作空间是线性光，和 0.7 一样；0.8 第二轮改成 sRGB 的做法 2026-12-20 作废）
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// 小图宽（像素）
    static let width: CGFloat = 96
    /// 模糊半径（小图像素）：设计稿窗口约 1740 点宽时模糊 80 点，对应 96 像素宽的小图约 4.5
    static let blurRadius: Float = 4.5
    /// 饱和度
    static let saturation: Float = 1.7
    /// 亮度：RGB 整体乘 0.5（设计稿 brightness(.5)）
    static let dim: CGFloat = 0.5

    /// 输入缩略图，输出已经模糊好的小图（96 像素宽，高按比例）
    static func render(_ source: CGImage) -> CGImage? {
        let input = CIImage(cgImage: source)
        let scale = width / max(input.extent.width, 1)
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let extent = small.extent

        // 先把边缘向外延伸再模糊，裁回原尺寸时边上不发黑
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = small.clampedToExtent()
        blur.radius = blurRadius

        let color = CIFilter.colorControls()
        color.inputImage = blur.outputImage
        color.saturation = saturation

        let darken = CIFilter.colorMatrix()
        darken.inputImage = color.outputImage
        darken.rVector = CIVector(x: dim, y: 0, z: 0, w: 0)
        darken.gVector = CIVector(x: 0, y: dim, z: 0, w: 0)
        darken.bVector = CIVector(x: 0, y: 0, z: dim, w: 0)

        guard let output = darken.outputImage?.cropped(to: extent) else { return nil }
        return context.createCGImage(output, from: extent)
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
