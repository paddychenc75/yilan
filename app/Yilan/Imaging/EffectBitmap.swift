import CoreGraphics
import Foundation
import Observation

/// 特效舞台用的画面：缩到舞台实际需要的像素、每通道 8 位，在后台画好再交给界面。
/// 大图解码按整块屏幕取，RAW 常有 5120 像素、每通道 16 位，直接用会让主线程搬运上百 MB，切特效时停几百毫秒。
/// 只影响特效里的显示，原图、放大查看和导出都不经过这里。
nonisolated enum EffectBitmap {
    /// 舞台在这块屏幕上最多用到的长边。按 512 一档往上取，窗口稍微变大不用重画
    static func limit(_ size: CGSize, scale: CGFloat) -> Int {
        let need = max(size.width, size.height) * max(1, scale)
        guard need.isFinite, need > 0 else { return 512 }
        return Int((need / 512).rounded(.up)) * 512
    }

    /// 比需要的大出两成以上，或不是 8 位的，才值得重画
    static func needsWork(_ image: CGImage, limit: Int) -> Bool {
        image.bitsPerComponent > 8 || Double(max(image.width, image.height)) > Double(limit) * 1.2
    }

    static func render(_ image: CGImage, limit: Int) -> CGImage? {
        let long = max(image.width, image.height)
        guard long > 0 else { return nil }
        let k = min(1, Double(limit) / Double(long))
        let w = max(1, Int((Double(image.width) * k).rounded())), h = max(1, Int((Double(image.height) * k).rounded()))
        // 扩展范围和 HDR 的色彩空间在 8 位里会出色阶，换成广色域
        let own = image.colorSpace.flatMap { space in
            space.model == .rgb && space.name != nil && !CGColorSpaceUsesExtendedRange(space)
                && !CGColorSpaceUsesITUR_2100TF(space) ? space : nil
        }
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let info = CGBitmapInfo.byteOrder32Little.rawValue
            | (opaque ? CGImageAlphaInfo.noneSkipFirst : .premultipliedFirst).rawValue
        guard let space = own ?? CGColorSpace(name: CGColorSpace.displayP3),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
        else { return nil }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }
}

/// 画好的画面。换特效沿用同一份，换照片或窗口变大才重画。
@MainActor @Observable
final class EffectBitmapStore {
    struct Request: Equatable {
        let url: URL?
        let image: CGImage?
        let limit: Int

        static func == (a: Self, b: Self) -> Bool { a.url == b.url && a.image === b.image && a.limit == b.limit }
    }

    /// 画好的一张。原来的大图只弱引用：留住它的话，一张 16 位 RAW 就多占约 140 MB
    private struct Ready {
        let url: URL?
        weak var source: CGImage?
        let limit: Int
        let image: CGImage

        func matches(_ r: Request) -> Bool { url == r.url && limit == r.limit && source != nil && source === r.image }
    }

    /// 最近几张画好的，新的在后。来回翻时直接用，不再先闪一下缩略图；一张约 17 MB，5K 屏全屏约 70 MB
    private var ready: [Ready] = []
    static let keep = 4
    /// 总共最多占多少。正在看的那张不受限
    nonisolated static let maxBytes = 160 << 20
    /// 窗口里的那几份，内存紧张时一起收
    private static let live = NSHashTable<EffectBitmapStore>.weakObjects()

    init() { Self.live.add(self) }

    /// 系统内存紧张：只留正在看的那张
    static func trimMemory() { live.allObjects.forEach { $0.trim(count: 1) } }

    private func trim(count: Int = keep, bytes: Int = maxBytes) {
        var used = 0, kept: [Ready] = []
        for one in ready.reversed() {
            used += one.image.bytesPerRow * one.image.height
            guard kept.isEmpty || (kept.count < count && used <= bytes) else { break }
            kept.insert(one, at: 0)
        }
        if kept.count != ready.count { ready = kept }
    }

    /// 特效先垫的那张：有大缩略图用大的，没有就用小的，不直接搬 16 位的大图
    static func thumbnail(_ item: MediaItem) -> CGImage? {
        (ThumbnailStore.large.cached(item) ?? ThumbnailStore.shared.cached(item))?.image
    }

    /// 画好之前先用同一张的上一份，再用缩略图，都没有才用原来的大图。
    func image(for request: Request, thumbnail: () -> CGImage?) -> CGImage? {
        guard let source = request.image, EffectBitmap.needsWork(source, limit: request.limit) else { return request.image }
        if let hit = ready.last(where: { $0.url == request.url }) { return hit.image }
        return thumbnail() ?? source
    }

    func prepare(_ request: Request) async {
        // 正在看的挪到最后，收的时候留下它
        if let index = ready.lastIndex(where: { $0.url == request.url }), index != ready.count - 1 { ready.append(ready.remove(at: index)) }
        guard let source = request.image, EffectBitmap.needsWork(source, limit: request.limit), !ready.contains(where: { $0.matches(request) }) else { return }
        let limit = request.limit
        // 快速翻过去的不再画，免得几张大图同时占着内存
        let work = Task.detached(priority: .userInitiated) { Task.isCancelled ? nil : EffectBitmap.render(source, limit: limit) }
        let made = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        guard !Task.isCancelled, let made else { return }
        ready.removeAll { $0.url == request.url }
        ready.append(Ready(url: request.url, source: source, limit: limit, image: made))
        trim()
    }
}
