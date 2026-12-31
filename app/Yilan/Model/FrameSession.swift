import AppKit
import Observation

/// 只记录进入编辑器时选中的目录名和原因，不创建媒体，不读取目录内容。
struct FrameFolderSkip: Identifiable, Equatable, Sendable {
    let id: URL
    let reason = String(localized: "文件夹不参与加框")
    var name: String { id.lastPathComponent }
}

/// 所选视频使用独立静帧。照片只保留小样，需要检查或导出时再从原件读取。
struct FrameSource: Identifiable, Sendable {
    let item: MediaItem
    let still: FrameGrabber.Frame?
    let capture: MediaMetadata.CaptureInfo?
    let thumbnail: DecodedImage
    let sample: Int
    var id: URL { item.url }
    var size: CGSize { thumbnail.pixelSize }
    var embedded: Bool { thumbnail.isCameraPreview }
    var name: String {
        guard let still else { return item.name }
        let stamp = Self.timestamp(still.seconds).replacingOccurrences(of: ":", with: "-")
        return item.url.deletingPathExtension().lastPathComponent + " " + stamp + ".png"
    }

    func outputName(png: Bool) -> String {
        (name as NSString).deletingPathExtension + " " + String(localized: "相框") + (png ? ".png" : ".jpg")
    }

    static func timestamp(_ seconds: Double) -> String {
        let ms = Int((max(0, seconds.isFinite ? seconds : 0) * 1000).rounded())
        return String(format: "%02d:%02d.%03d", ms/60000, ms/1000%60, ms%1000)
    }

    static func check(_ item: MediaItem) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: item.url.path)
        guard let size = attrs[.size] as? NSNumber, size.int64Value == item.fileSize,
              let date = attrs[.modificationDate] as? Date,
              abs(date.timeIntervalSince(item.modificationDate)) < 0.001,
              item.fileID == nil || item.fileID == (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
        else { throw FrameProblem.changed }
    }

    static func load(_ item: MediaItem, still: FrameGrabber.Frame? = nil,
                     cameraPreviewOnly: Bool = false) async throws -> Self {
        try check(item)
        let meta = await MetadataReader.read(item)
        let small: DecodedImage
        if let still {
            let img = still.image
            small = DecodedImage(image: RawFullDecode.scale(img, longSide: 240) ?? img,
                                 pixelSize: CGSize(width: img.width, height: img.height))
        } else if item.format == .raw && (cameraPreviewOnly || meta.pixelWidth == nil) {
            // 浏览时已确认只能显示相机预览的 RAW，不能因能读出 240 点小样就绕过确认。
            small = try await ImageDecoder.decode(item, variant: .cameraPreview(maxPixel: 240))
        } else if [.standard, .raw].contains(item.format) {
            do {
                small = try await ImageDecoder.decode(item, variant: .display(maxPixel: 240))
            } catch where item.format == .raw && !Task.isCancelled {
                small = try await ImageDecoder.decode(item, variant: .cameraPreview(maxPixel: 240))
            }
        } else { throw FrameProblem.unsupported }
        // 系统有时只提供文件头中的微型缩略图。按实际像素采用与内嵌 JPEG 相同的下限。
        if small.isCameraPreview && small.pixelSize.width * small.pixelSize.height < CGFloat(EmbeddedPreview.minArea) {
            throw FrameProblem.invalid
        }
        guard max(small.pixelSize.width, small.pixelSize.height) <= CGFloat(ImageDecoder.maxDecodePixel),
              small.pixelSize.width * small.pixelSize.height <= 120_000_000 else { throw FrameProblem.tooLarge }
        return FrameSource(item: item, still: still, capture: meta.capture, thumbnail: small, sample: FrameComposition.sample(small.image))
    }

    func decode(limit: Int?) async throws -> DecodedImage {
        try Self.check(item)
        if let still { return DecodedImage(image: still.image, pixelSize: size) }
        let variant: ImageDecoder.Variant = embedded ? .cameraPreview(maxPixel: limit) : limit.map {
            .display(maxPixel: $0)
        } ?? .full
        let decoded = try await ImageDecoder.decode(item, variant: variant)
        guard decoded.pixelSize == size else { throw FrameProblem.changed }
        if limit == nil && CGSize(width: decoded.image.width, height: decoded.image.height) != size { throw FrameProblem.tooLarge }
        return decoded
    }

    func compose(_ decoded: DecodedImage, design: FrameDesign, limit: Int?) async throws -> DecodedImage {
        try Task.checkCancellation()
        let plan = FrameComposition(size: size, design: design)
        let result = try plan.draw(decoded.image, capture: capture, sample: sample, maxPixel: limit)
        return DecodedImage(image: result, pixelSize: plan.canvas.size)
    }

    /// 核对实际成品的尺寸上限，但仅用缩略图验证文字、参数与署名的排版。
    func preflight(_ design: FrameDesign) async throws {
        try Task.checkCancellation()
        try Self.check(item)
        try FrameComposition(size: size, design: design).checkOutputSize()
        _ = try await compose(thumbnail, design: design, limit: 380)
    }

    func export(design: FrameDesign, png: Bool, folder: URL) async throws -> URL {
        try Task.checkCancellation()
        try FrameComposition(size: size, design: design).checkOutputSize()
        let full = try await decode(limit: nil)
        let composed = try await compose(full, design: design, limit: nil)
        try Task.checkCancellation()
        let data = try png ? FrameComposition.png(composed.image) : FrameGrabber.jpegData(composed.image, stamp: nil)
        try Self.check(item)
        try Task.checkCancellation()
        return try FrameGrabber.write(data, named: outputName(png: png), in: folder)
    }

    static func error(_ error: Error) -> String {
        // 结果框里另有一段说明怎么办，清单里只写原因
        if error as? FrameGrabber.Failure == .write(.diskFull) { return String(localized: "frame.export.diskFull") }
        if error as? FrameGrabber.Failure == .write(.vanished) { return BrowserModel.folderVanishedText }
        if let failure = error as? FrameGrabber.Failure { return BrowserModel.frameSaveFailureText(failure) }
        if let failure = error as? DecodeFailure { return failure.reason }
        return error.localizedDescription
    }
}

struct FrameMemory {
    let directory: URL?
    private var url: URL? { directory?.appendingPathComponent("signature-v1.json") }
    func read() -> FrameSignature? {
        guard let url, let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(FrameSignature.self, from: data),
              FrameDesign.effects.indices.contains(s.effect), (0...2).contains(s.tone),
              (0...2).contains(s.alignment), (1...100).contains(s.opacity), (1...200).contains(s.size)
        else { return nil }
        return s
    }
    func save(_ signature: FrameSignature) throws {
        guard let directory, let url else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(signature).write(to: url, options: .atomic)
    }
    func forget() throws {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}

@MainActor @Observable
final class FrameSession {
    enum Step { case preparing, video, consent, editing, checking, confirm, writing, report }
    var step = Step.preparing
    var design = FrameDesign()
    var sources: [FrameSource] = []
    var index = 0
    var current: FrameSource? { sources.indices.contains(index) ? sources[index] : nil }
    var pending: [MediaItem] = []
    private(set) var previewOnly: FrameSource?
    /// 勾了“后面的也这样处理”以后的决定，只在这一次加框里有效（FR1-12）
    private var restPreviews: Bool?
    /// 正在检查或导出的那一张，进度框里显示
    private(set) var working: FrameSource?
    /// 点了“停止”，正在写的那张还没收尾（FR1-14）
    private(set) var stopping = false
    private var pairs: [URL: GroupKind] = [:]
    private var cameraPreviews: Set<URL> = []
    private var rotatedItem: URL?
    var selected: [MediaItem] = []
    private(set) var skippedFolders: [FrameFolderSkip] = []
    var skipped: [URL: String] = [:]
    var skippedCount: Int { skipped.count + skippedFolders.count }
    var problems: [URL: String] = [:]
    var saved: [URL: URL] = [:]
    var failed: [URL: String] = [:]
    var cancelled: Set<URL> = []
    var progress = 0
    var total = 0
    var png = false
    var destination: URL?
    private(set) var destinationFull = false
    var notice: String?
    var remember = false
    var hasMemory = false
    var importing = false
    private var request = 0
    private var baseline = FrameDesign()
    private var wroteSignature = false
    private var job: Task<Void,Never>?
    let memory: FrameMemory
    var dirty: Bool { baseline != design || !failed.isEmpty || !cancelled.isEmpty }

    init(memory: FrameMemory = FrameMemory(directory: AppDefaults.dataDirectory)) {
        self.memory = memory
    }

    func start(_ items: [MediaItem], skippedFolders: [FrameFolderSkip] = [], viewer: BrowserModel? = nil) {
        guard selected.isEmpty else { return }
        if let s = memory.read() {
            hasMemory = true
            design.signature = s
            baseline = design
        }
        selected = items
        self.skippedFolders = skippedFolders
        // 只冻结本次用到的来源信息。临时查看 RAW 时，实际显示的文件是配对的另一半。
        if let viewer {
            if !viewer.isGrid, viewer.stageRotation != 0 { rotatedItem = viewer.stageItem?.url }
            for item in items {
                pairs[item.url] = viewer.grouping.group(forFile: item.url)?.kind
                if item.format == .raw && (viewer.cameraPreviewSeen.contains(item.url)
                    || (viewer.showingCameraPreview && item == viewer.displayedItem)) {
                    cameraPreviews.insert(item.url)
                }
            }
        }
        pending = items
        continuePreparation()
    }

    func sourceDescription(_ source: FrameSource) -> String? {
        var parts: [String] = []
        switch pairs[source.id] {
        case .rawPlusJPEG:
            let format = source.item.format == .raw ? "RAW" : source.item.formatName
            parts.append(String(localized: "配对 · 使用 \(format)"))
        case .livePhoto: parts.append(String(localized: "实况 · 仅静态照片"))
        case nil: break
        }
        if source.embedded { parts.append(String(localized: "相机预览图")) }
        if rotatedItem == source.id { parts.append(String(localized: "原始方向")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// 按当前待确认的文件接收一次决定，连点或上一张迟到的回调不能替下一张做决定。
    /// `rest`：后面只能用预览图的，也按这次的决定处理。
    func resolvePreview(_ id: URL, use: Bool, rest: Bool = false) {
        guard step == .consent, let source = previewOnly, source.id == id else { return }
        previewOnly = nil
        if rest { restPreviews = use }
        settle(source, use: use)
        continuePreparation()
    }

    private func settle(_ source: FrameSource, use: Bool) {
        if use {
            sources.append(source)
        } else {
            skipped[source.id] = String(localized: "未使用相机预览图")
        }
    }

    /// 等用户决定的是第几项（从 1 数），读之前已经从 pending 移走
    var position: Int { selected.count - pending.count }
    /// 后面还有没读的 RAW，才问要不要一起处理
    var hasMoreRaw: Bool { pending.contains { $0.format == .raw } }

    func prepare(_ still: FrameGrabber.Frame) {
        guard step == .video, pending.first?.kind == .video else { return }
        continuePreparation(still)
    }

    private func continuePreparation(_ still: FrameGrabber.Frame? = nil) {
        step = .preparing
        job = Task {
            var frame = still
            while let item = pending.first {
                if item.kind == .video && frame == nil {
                    step = .video
                    return
                }
                pending.removeFirst()
                do {
                    let source = try await FrameSource.load(item, still: frame, cameraPreviewOnly: cameraPreviews.contains(item.url))
                    try Task.checkCancellation()
                    if source.embedded, let restPreviews {
                        settle(source, use: restPreviews)
                        frame = nil
                        continue
                    }
                    if source.embedded {
                        previewOnly = source
                        step = .consent
                        return
                    }
                    sources.append(source)
                } catch {
                    if Task.isCancelled { return }
                    skipped[item.url] = FrameSource.error(error)
                }
                frame = nil
            }
            step = sources.isEmpty ? .report : .editing
        }
    }

    func skipVideos(all: Bool) {
        guard step == .video else { return }
        if all {
            for source in sources where source.still != nil {
                skipped[source.id] = String(localized: "未选取视频帧")
            }
            sources.removeAll { $0.still != nil }
        }
        let first = pending.first?.url
        for item in pending where item.kind == .video && (all || item.url == first) {
            skipped[item.url] = String(localized: "未选取视频帧")
        }
        pending.removeAll { $0.kind == .video && (all || $0.url == first) }
        continuePreparation()
    }

    func remove(_ source: FrameSource) {
        skipped[source.id] = String(localized: "已移出本批")
        sources.removeAll { $0.id == source.id }
        index = max(0, min(index, sources.count-1))
        if sources.isEmpty { step = .report }
    }

    func cancelImport() { request += 1; importing = false }

    /// 只复原当前面板的参数。照片、款式和本批的署名内容均保留。
    func resetControls(signing: Bool) {
        let signature = design.signature
        if signing {
            design.signature = FrameSignature(text: signature.text, png: signature.png)
        } else {
            design = FrameDesign(style: design.style, signature: signature)
        }
    }

    func clearSignature() {
        request += 1
        importing = false
        design.signature = FrameSignature()
        remember = false
    }

    func importSignature(_ url: URL) {
        request += 1
        let ticket = request
        importing = true
        Task {
            let result = await Task.detached { Result { try FrameSignature.imported(url) } }.value
            guard ticket == request else { return }
            importing = false
            switch result {
            case .success(let data):
                design.signature.png = data
                design.signature.text = ""
            case .failure(let error): notice = error.localizedDescription
            }
        }
    }

    func forget() {
        do {
            // 删除的是下次打开时的记忆，本次未导出的署名仍留在草稿里。
            try memory.forget()
            remember = false
            hasMemory = false
        } catch { notice = error.localizedDescription }
    }

    func stop() {
        job?.cancel()
        if step == .writing { stopping = true }
    }

    func checkBatch() {
        guard step == .editing, !sources.isEmpty, !importing else { return }
        step = .checking
        problems = [:]
        destinationFull = false
        saved = [:]
        failed = [:]
        cancelled = []
        progress = 0
        total = sources.count
        job = Task {
            defer { working = nil }
            for source in sources {
                working = source
                do { try await source.preflight(design) }
                catch { problems[source.id] = FrameSource.error(error) }
                if Task.isCancelled { step = .editing; return }
                progress += 1
            }
            step = .confirm
        }
    }

    /// 首次导出按原顺序逐张写入。重试无论是否换目录都只处理未完成项。
    func write(in folder: URL, export: @escaping @MainActor (FrameSource, FrameDesign, Bool, URL) async throws -> URL = {
        try await $0.export(design: $1, png: $2, folder: $3)
    }) {
        guard problems.isEmpty, !sources.isEmpty, !importing, step == .confirm || step == .report else { return }
        let queue = sources.filter { saved[$0.id] == nil && (step == .confirm || failed[$0.id] != nil || cancelled.contains($0.id)) }
        guard !queue.isEmpty else { return }
        if step == .confirm { wroteSignature = false }
        step = .writing
        stopping = false
        destination = folder
        destinationFull = false
        progress = 0
        total = queue.count
        job = Task {
            defer { working = nil; stopping = false }
            for source in queue {
                working = source
                let id = source.id
                failed[id] = nil
                cancelled.remove(id)
                if Task.isCancelled { cancelled.insert(id); continue }
                if destinationFull {
                    failed[id] = FrameSource.error(FrameGrabber.Failure.write(.diskFull))
                    continue
                }
                do {
                    saved[id] = try await export(source, design, png, folder)
                    if remember && design.signature.active && !wroteSignature {
                        wroteSignature = true
                        do {
                            try memory.save(design.signature)
                            hasMemory = true
                        } catch { notice = error.localizedDescription }
                    }
                } catch is CancellationError {
                    cancelled.insert(id)
                } catch {
                    failed[id] = FrameSource.error(error)
                    destinationFull = (error as? FrameGrabber.Failure) == .write(.diskFull)
                }
                progress += 1
            }
            if failed.isEmpty && cancelled.isEmpty { baseline = design }
            step = .report
        }
    }
}
