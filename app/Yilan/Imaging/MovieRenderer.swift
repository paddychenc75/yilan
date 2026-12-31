import AppKit
import CoreImage
import CoreText
import CoreVideo

/// 短片里有一张照片打不开。调用方据此跳过它，不让整部失败（VX1-02）
struct MoviePhotoUnreadable: LocalizedError, CustomNSError {
    let item: MediaItem
    let underlying: any Error
    var errorDescription: String? { String(localized: "无法打开“\(item.name)”") }
    var errorUserInfo: [String: Any] {
        [NSUnderlyingErrorKey: underlying, NSLocalizedDescriptionKey: errorDescription ?? ""]
    }
}

/// 每个预览或编码任务独占一个实例，串行使用。位置只由帧号决定，拖动后不依赖上次渲染的画面。
/// 以 1920 × 1080 为设计坐标系，原点在左下。照片只来自本次冻结的清单，邻片也不向浏览器取图。
final class MovieRenderer {
    let plan: MoviePlan
    let canvas = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    private var photos: [Int: CGImage] = [:]
    var projections: [Int: CIImage] = [:]
    private var mounts: [Int: CGImage] = [:]
    private var still: (index: Int, marks: [PhotoDateCue.Level], image: CGImage)?
    private var cue: (index: Int, value: PhotoDateCue)?
    private var brights: [Int: Bool] = [:]
    let perspective = CIContext(options: [.cacheIntermediates: false, .memoryTarget: 128])
    lazy var cameraBody: CGImage? = {
        let body = NSImage(named: "ViewerCamera")?.copy() as? NSImage
        return body?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }()

    init(plan: MoviePlan) {
        self.plan = plan
    }

    /// 与预览共用同一张不透明 sRGB 位图。直接拷贝像素时不能假定编码器行跨度等于宽度 × 4。
    func render(frame index: Int, into buffer: CVPixelBuffer) throws {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetWidth(buffer) == plan.width, CVPixelBufferGetHeight(buffer) == plan.height else {
            throw CocoaError(.fileWriteUnknown)
        }
        let frame = try image(frame: index)
        guard CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { throw CocoaError(.fileWriteUnknown) }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let target = CGContext(data: base, width: plan.width, height: plan.height, bitsPerComponent: 8,
                                     bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space, bitmapInfo: format) else {
            throw CocoaError(.fileWriteUnknown)
        }
        target.setBlendMode(.copy)
        target.draw(frame, in: CGRect(x: 0, y: 0, width: plan.width, height: plan.height))
    }

    func image(frame index: Int) throws -> CGImage {
        try Task.checkCancellation()
        guard plan.width > 0, plan.height > 0, plan.interval > 0, index >= 0, index < plan.frameCount else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let frames = plan.fps * plan.interval
        let slide = index / frames
        let elapsed = CGFloat(index % frames) / CGFloat(plan.fps)
        let length: CGFloat = switch plan.effect {
        case .paper: 1.2
        case .projector: ProjectorPass.duration
        case .camera: 0.48
        case .hall, .plain: 0.32
        }
        let t = slide == 0 ? 1 : min(1, elapsed / min(plan.reduceMotion ? 0.16 : length, CGFloat(plan.interval)))
        let progress: CGFloat = switch plan.effect {
        case .paper: SuspendedLayout.eased(t)
        case .camera, .projector: t
        case .hall, .plain: t * t * (3 - 2 * t)
        }
        let now = Double(slide * plan.interval) + Double(elapsed)
        let titles: (leaving: PhotoDateCue.Level?, current: PhotoDateCue.Level?) =
            plan.effect == .plain ? cue(at: slide).titles(at: now) : (nil, nil)
        let marks = plan.effect == .hall ? cue(at: slide).wall(at: now) : [titles.leaving, titles.current].compactMap { $0 }
        if t == 1, let still, still.index == slide, still.marks == marks { return still.image }
        return try autoreleasepool {
            let result = try compose(slide, progress: progress, wall: plan.effect == .hall ? marks : [], titles: titles)
            // 停留期间日期也不变的帧完全相同，连 4K 也只合成一次。过渡帧不入缓存。
            if t == 1 { still = (slide, marks, result) }
            return result
        }
    }

    /// 从第一张起把每张的日期记一遍，和放映时顺着放的结果一样。拖到任何一帧都不依赖上次画的画面
    private func cue(at slide: Int) -> PhotoDateCue {
        if let cue, cue.index == slide { return cue.value }
        var value = PhotoDateCue()
        for (i, photo) in plan.photos.prefix(slide + 1).enumerated() {
            value.turn(to: photo.date, url: photo.item.url, at: Double(i * plan.interval),
                       hold: PhotoDateCue.hold(plan.interval), reduced: plan.reduceMotion)
        }
        cue = (slide, value)
        return value
    }

    private func title(_ c: CGContext, _ level: PhotoDateCue.Level?, index: Int) throws {
        guard let level else { return }
        let input = try photo(index), rect = fitted(input, in: canvas)
        // 按合成好的画面量，字落在照片外的模糊边上时也对
        let bright = try brights[index] ?? DateMark.isBright(mounted(index, size: canvas.size), photo: canvas, area: DateMark.Title(level.date, photo: rect, screen: canvas).sample)
        brights[index] = bright
        DateMark.title(c, level, photo: rect, screen: canvas, bright: bright)
    }

    private func compose(_ slide: Int, progress p: CGFloat, wall: [PhotoDateCue.Level],
                         titles: (leaving: PhotoDateCue.Level?, current: PhotoDateCue.Level?)) throws -> CGImage {
        guard let c = CGContext(data: nil, width: plan.width, height: plan.height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: space, bitmapInfo: format) else {
            throw CocoaError(.fileWriteOutOfSpace)
        }
        c.scaleBy(x: CGFloat(plan.width) / canvas.width, y: CGFloat(plan.height) / canvas.height)
        c.interpolationQuality = p == 1 ? .high : .medium
        // 展墙不循环，拖动时只留起终点及此次运动可能露出的相邻展位。
        let reach = plan.effect == .paper ? 2 : plan.effect == .hall ? 1 : 0
        let first = p < 1 ? slide - 1 : slide
        let needed = (first - reach)...(slide + reach)
        mounts = mounts.filter { needed.contains($0.key) }
        photos = photos.filter { needed.contains($0.key) }
        projections = projections.filter { needed.contains($0.key) }
        let moving = !plan.reduceMotion && p < 1
        let current = p < 0.5 ? first : slide
        let labelAlpha = abs(2 * p - 1)
        switch plan.effect {
        case .plain:
            // 和各特效一样，余边用同一张画面的柔色补满，成片不留死黑。
            if p < 1 {
                c.draw(try mounted(first, size: canvas.size), in: canvas)
                c.setAlpha(p)
            }
            c.draw(try mounted(slide, size: canvas.size), in: canvas)
            c.setAlpha(1)
            try title(c, titles.leaving, index: slide - 1)
            try title(c, titles.current, index: slide)
        case .paper, .hall:
            try galleryMovie(c, position: moving ? CGFloat(first) + p : CGFloat(current), current: current,
                             opacity: labelAlpha, suspended: plan.effect == .paper, wall: wall)
        case .camera:
            try cameraMovie(c, index: current, turn: moving ? p : 1)
        case .projector:
            try projectorMovie(c, from: moving ? first : current, to: moving ? slide : current,
                               elapsed: Double(p) * ProjectorPass.duration)
        }
        // 减弱动态时保留短暂明暗变化，取消位移、旋转及机械快门。
        if p < 1, plan.effect != .plain, plan.reduceMotion {
            c.setFillColor(color(0x000000, (1 - labelAlpha) * 0.23))
            c.fill(canvas)
        }
        guard let result = c.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }

    /// 先旋转再适配。小尺寸柔色底只在比例不同时绘制，不会把原片拉伸到画框。
    func mounted(_ index: Int, size: CGSize) throws -> CGImage {
        let scale = CGFloat(plan.width) / canvas.width
        let w = max(1, Int((size.width * scale).rounded())), h = max(1, Int((size.height * scale).rounded()))
        if let cached = mounts[index], cached.width == w, cached.height == h { return cached }
        let input = try photo(index)
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        let rect = fitted(input, in: bounds)
        guard let c = bitmap(w, h) else { throw CocoaError(.fileWriteOutOfSpace) }
        c.setFillColor(color(0))
        c.fill(bounds)
        if plan.ambientBackground && (rect.minX > 0.25 || rect.minY > 0.25) {
            haze(c, input: input, fit: rect.size, in: bounds)
        }
        c.interpolationQuality = .high
        c.draw(input, in: rect)
        // 放映机的日期和照片一起曝在片上，随它移动、回焦、明暗
        if plan.effect == .projector, let date = plan.photos[index].date {
            c.scaleBy(x: scale, y: scale)
            let gate = CGRect(origin: .zero, size: size)
            DateMark.exposure(c, date, photo: fitted(input, in: gate), gate: gate)
        }
        guard let image = c.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        if plan.effect == .paper || plan.effect == .hall {
            // 投影纹理持有成品，释放原图，避免保留五张 4K 解码源。
            photos[index] = nil
        } else {
            mounts[index] = image
        }
        return image
    }

    /// 与窗口里的 EffectPhoto.haze 相同：镜像延伸、贴边轻模糊、向外重模糊并略暗。
    private func haze(_ c: CGContext, input: CGImage, fit: CGSize, in bounds: CGRect) {
        let side = EffectHaze.side, margin = EffectHaze.margin
        let full = Int(side + 2 * margin)
        guard let mini = bitmap(full, full) else { return }
        mini.interpolationQuality = .medium
        for tile in EffectHaze.tiles(fit, in: bounds.size) {
            mini.saveGState()
            mini.translateBy(x: tile.rect.midX + margin, y: tile.rect.midY + margin)
            mini.scaleBy(x: tile.flipX ? -1 : 1, y: tile.flipY ? -1 : 1)
            mini.draw(input, in: CGRect(x: -tile.rect.width / 2, y: -tile.rect.height / 2,
                                        width: tile.rect.width, height: tile.rect.height))
            mini.restoreGState()
        }
        guard let field = mini.makeImage() else { return }
        let base = CIImage(cgImage: field).clampedToExtent()
        let crop = CGRect(x: margin, y: margin, width: side, height: side)
        func soft(_ radius: CGFloat) -> CGImage? {
            perspective.createCGImage(base.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius]), from: crop)
        }
        guard let far = soft(EffectHaze.far), let near = soft(EffectHaze.near) else { return }
        let end = EffectHaze.isHorizontal(fit, in: bounds.size)
            ? CGPoint(x: bounds.maxX, y: 0) : CGPoint(x: 0, y: bounds.maxY)
        func ramp(_ stops: [EffectHaze.Stop]) {
            let colors = stops.map { color(0, $0.alpha) } as CFArray
            guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: stops.map { $0.at }) else { return }
            c.drawLinearGradient(gradient, start: .zero, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        c.saveGState()
        defer { c.restoreGState() }
        c.interpolationQuality = .high
        c.draw(far, in: bounds)
        c.saveGState()
        c.beginTransparencyLayer(in: bounds, auxiliaryInfo: nil)
        c.draw(near, in: bounds)
        c.setBlendMode(.destinationIn)
        ramp(EffectHaze.seam(fit, in: bounds.size))
        c.endTransparencyLayer()
        c.restoreGState()
        ramp(EffectHaze.shade(fit, in: bounds.size))
    }

    private func bitmap(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: 0, space: space, bitmapInfo: format)
    }

    func photo(_ index: Int) throws -> CGImage {
        try Task.checkCancellation()
        if let image = photos[index] { return image }
        let source = plan.photos[index]
        let limit = max(plan.width, plan.height)
        let image: CGImage
        do {
            image = try Self.decode(source.item, limit: limit)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MoviePhotoUnreadable(item: source.item, underlying: error)
        }
        let rotated = source.rotation == 0 ? image : try WallpaperRenderer.rotate(image, clockwiseQuarterTurns: source.rotation)
        photos[index] = rotated
        return rotated
    }

    /// 导出前先用小尺寸逐张试开，一次找出全部打不开的，不必做到一半才发现。几张同时查，取消时立刻停
    static func unreadable(_ items: [MediaItem]) async throws -> Set<URL> {
        try await withThrowingTaskGroup(of: URL?.self) { group in
            var rest = items.makeIterator(), bad = Set<URL>()
            func check(_ item: MediaItem) {
                group.addTask(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return autoreleasepool { (try? decode(item, limit: 256)) == nil ? item.url : nil }
                }
            }
            for _ in 0..<4 { if let item = rest.next() { check(item) } }
            while let result = try await group.next() {
                if let result { bad.insert(result) }
                if let item = rest.next() { check(item) }
            }
            return bad
        }
    }

    private static func decode(_ item: MediaItem, limit: Int) throws -> CGImage {
        switch item.format {
        case .raw:
            return try WallpaperRenderer.rawImage(item, maxLongSide: limit, cameraPreview: false)
        case .svg:
            return try ImageDecoder.decodeSVG(item, maxPixel: limit).image
        case .standard, .gif:
            return try ImageDecoder.decodeStill(item, maxPixel: limit).image
        case .video:
            throw CocoaError(.fileReadUnsupportedScheme)
        }
    }

    func fitted(_ image: CGImage, in area: CGRect) -> CGRect {
        let scale = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height))
        let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
        return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
    }

    func color(_ rgb: Int, _ alpha: CGFloat = 1) -> CGColor {
        FrameComposition.color(rgb, alpha: alpha)
    }

    func backdrop(_ c: CGContext, center: Int, edge: Int) {
        let colors = [color(center), color(edge)] as CFArray
        let gradient = CGGradient(colorsSpace: space, colors: colors, locations: nil)!
        let point = CGPoint(x: 960, y: 610)
        c.drawRadialGradient(gradient, startCenter: point, startRadius: 50, endCenter: point,
                             endRadius: 1030, options: [.drawsAfterEndLocation, .drawsBeforeStartLocation])
    }

    /// 只在主相纸显示题注。长片名按排版宽度截短，确保不会盖住日期。
    func text(_ c: CGContext, _ string: String, x: CGFloat, y: CGFloat, width: CGFloat,
                      size: CGFloat, ink: Int, font: String = "Menlo") {
        guard !string.isEmpty, width > size else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: CTFontCreateWithName(font as CFString, size, nil), .foregroundColor: color(ink)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attrs))
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
        guard let clipped = CTLineCreateTruncatedLine(line, width, .end, token) else { return }
        let bounds = CTLineGetBoundsWithOptions(clipped, [.useGlyphPathBounds])
        c.textMatrix = .identity
        c.textPosition = CGPoint(x: x - bounds.midX, y: y - bounds.midY)
        CTLineDraw(clipped, c)
    }
}
