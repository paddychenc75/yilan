import CoreGraphics
import CoreVideo
import Foundation
import Testing
@testable import Yilan

@Suite("照片短片 · 画面与转场", .serialized)
struct MovieRendererTests {
    private func source(_ name: String, rotation: Int = 0, month: String = "2020 / 08") throws -> MoviePhoto {
        let item = try MetaFixtures.item(MetaFixtures.sample.appendingPathComponent(name))
        return MoviePhoto(item: item, month: month, rotation: rotation)
    }

    private func plan(_ photos: [MoviePhoto], _ effect: ViewingEffect, width: Int = 640,
                      reduced: Bool = false, month: Bool = false, caption: String = "") -> MoviePlan {
        MoviePlan(photos: photos, interval: 2, width: width, height: width * 9 / 16, effect: effect,
                  reduceMotion: reduced, caption: caption, showMonth: month, score: nil, volume: 0)
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let bytes = try #require(image.dataProvider?.data)
        return bytes as Data
    }

    @Test("VX2-02、05：五种画面互异，换片有过渡，拖回同一时间的内容一致")
    func effects() throws {
        let photos = try [source("IMG_2052.jpg"), source("IMG_2031.heic"), source("aurora.jpg")]
        let keep = ProcessInfo.processInfo.environment["YILAN_MOVIE_SAMPLES"].map(URL.init(fileURLWithPath:))
        if let keep { try FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true) }
        var frames = Set<Data>()
        for effect in ViewingEffect.allCases {
            let movie = plan(photos, effect, width: 960, month: true, caption: "远岸 · Summer")
            let renderer = MovieRenderer(plan: movie)
            let first = try renderer.image(frame: 0)
            let start = try pixels(first)
            frames.insert(start)
            let transition = try pixels(renderer.image(frame: 64))
            let end = try pixels(renderer.image(frame: movie.frameCount - 1))
            #expect(start != transition && transition != end && start != end)
            let again = try pixels(renderer.image(frame: 64))
            #expect(transition == again)
            if let keep {
                let path = keep.appendingPathComponent("preview-\(PresentationScore(effect: effect).rawValue).png")
                try FrameComposition.png(first).write(to: path, options: .withoutOverwriting)
            }
        }
        #expect(frames.count == 5)
    }

    @Test("VX2-02、03：减弱动态保留相纸，题注与年月独立，邻片未印日期")
    func imprints() throws {
        let a = try source("IMG_2052.jpg"), b = try source("aurora.jpg")
        let otherMonth = try source("aurora.jpg", month: "1990 / 06")
        func render(_ next: MoviePhoto, frame: Int = 0, reduced: Bool = false, month: Bool = false,
                    caption: String = "") throws -> Data {
            let movie = plan([a, next], .paper, reduced: reduced, month: month, caption: caption)
            return try pixels(MovieRenderer(plan: movie).image(frame: frame))
        }
        let clean = try render(b)
        let date = try render(b, month: true)
        let title = try render(b, caption: "夏天")
        let both = try render(b, month: true, caption: "夏天")
        #expect(Set([clean, date, title, both]).count == 4)
        let hiddenNeighbor = try render(otherMonth, month: true)
        #expect(date == hiddenNeighbor)
        let reduced = try render(b, reduced: true)
        #expect(clean == reduced)
        let turn = try render(b, frame: 64)
        let quiet = try render(b, frame: 64, reduced: true)
        #expect(turn != quiet)
    }

    @Test("VX2-04、05：仅一张时不补其他邻片，照片转向保留，无效帧和视频拒绝渲染")
    func inputBoundaries() throws {
        let original = try source("IMG_2052.jpg")
        let rotated = try source("IMG_2052.jpg", rotation: 1)
        let movie = plan([rotated], .hall)
        let renderer = MovieRenderer(plan: movie)
        let first = try pixels(renderer.image(frame: 0))
        let last = try pixels(renderer.image(frame: movie.frameCount - 1))
        let horizontal = try pixels(MovieRenderer(plan: plan([original], .hall)).image(frame: 0))
        #expect(first == last && first != horizontal)
        #expect(throws: CocoaError.self) { try renderer.image(frame: -1) }
        #expect(throws: CocoaError.self) { try renderer.image(frame: movie.frameCount) }
        let video = try source("river.mp4")
        #expect(throws: CocoaError.self) { try MovieRenderer(plan: plan([video], .plain)).image(frame: 0) }
        let broken = try source("broken.jpg")
        do {
            _ = try MovieRenderer(plan: plan([broken], .plain)).image(frame: 0)
            Issue.record("损坏照片应提示出错文件名")
        } catch {
            #expect(error.localizedDescription.contains("broken.jpg"))
            #expect((error as NSError).userInfo[NSUnderlyingErrorKey] is DecodeFailure)
        }
    }

    @Test("VX2-05：检查 BGRA 内存行跨度，多格式首帧及本机可用 RAW")
    func pixelBuffers() throws {
        var photos = try [source("mountains.svg"), source("gears.gif"), source("scan_003.tif")]
        for name in MetaFixtures.rawSamples {
            let item = try MetaFixtures.item(MetaFixtures.raw.appendingPathComponent(name))
            photos.append(MoviePhoto(item: item, month: "", rotation: 0))
        }
        let movie = plan(photos, .plain, width: 656)
        let renderer = MovieRenderer(plan: movie)
        var candidate: CVPixelBuffer?
        let attributes = [kCVPixelBufferBytesPerRowAlignmentKey: 256] as CFDictionary
        let status = CVPixelBufferCreate(nil, movie.width, movie.height, kCVPixelFormatType_32BGRA, attributes, &candidate)
        try #require(status == kCVReturnSuccess)
        let buffer = try #require(candidate)
        for index in photos.indices {
            let frame = movie.fps * movie.interval * index + 17
            let reference = try renderer.image(frame: frame)
            let data = try pixels(reference)
            try renderer.render(frame: frame, into: buffer)
            try #require(CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let base = try #require(CVPixelBufferGetBaseAddress(buffer))
            let width = movie.width * 4
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let equal = data.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) in
                (0..<movie.height).allSatisfy { row in
                    memcmp(ptr.baseAddress! + reference.bytesPerRow * row, base + stride * row, width) == 0
                }
            }
            #expect(equal, "\(photos[index].item.name)")
        }
    }
}
