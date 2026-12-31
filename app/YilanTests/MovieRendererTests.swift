import CoreGraphics
import CoreVideo
import Foundation
import Testing
@testable import Yilan

@Suite("照片短片 · 画面与转场", .serialized)
struct MovieRendererTests {
    private func source(_ name: String, rotation: Int = 0, date: Double? = nil, style: PhotoDateStyle = .month) throws -> MoviePhoto {
        let item = try MetaFixtures.item(MetaFixtures.sample.appendingPathComponent(name))
        return MoviePhoto(item: item, date: PhotoDate(clock: date, style: style), rotation: rotation)
    }

    private func plan(_ photos: [MoviePhoto], _ effect: ViewingEffect, width: Int = 640,
                      reduced: Bool = false, caption: String = "") -> MoviePlan {
        MoviePlan(photos: photos, interval: 2, width: width, height: width * 9 / 16, effect: effect,
                  reduceMotion: reduced, caption: caption, score: nil, volume: 0)
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let bytes = try #require(image.dataProvider?.data)
        return bytes as Data
    }

    @Test("VX2-02、05：五种画面互异，换片有过渡，拖回同一时间的内容一致")
    func effects() throws {
        let photos = try [source("IMG_2052.jpg", date: Self.may), source("IMG_2031.heic", date: Self.may), source("aurora.jpg", date: Self.october)]
        let keep = ProcessInfo.processInfo.environment["YILAN_MOVIE_SAMPLES"].map(URL.init(fileURLWithPath:))
        if let keep { try FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true) }
        var frames = Set<Data>()
        for effect in ViewingEffect.allCases {
            let movie = plan(photos, effect, width: 960, caption: "远岸 · Summer")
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

    /// 2020-05-09 23:59:59、2025-10-18 00:00:00（当地时间）
    private static let may = 1_589_068_799.0, october = 1_760_745_600.0

    @Test("VA6-42、VX2-03：题注与日期独立，每张相纸写自己的，减弱动态保留相纸")
    func imprints() throws {
        let clean = [try source("IMG_2052.jpg"), try source("aurora.jpg")]
        let dated = [try source("IMG_2052.jpg", date: Self.may), try source("aurora.jpg", date: Self.october)]
        // 停在第二张时，左边那张露出右半，它的日期跟着它
        let other = [try source("IMG_2052.jpg", date: Self.october), dated[1]]
        func render(_ photos: [MoviePhoto], frame: Int = 0, reduced: Bool = false, caption: String = "") throws -> Data {
            try pixels(MovieRenderer(plan: plan(photos, .paper, width: 1920, reduced: reduced, caption: caption)).image(frame: frame))
        }
        let long = String(repeating: "海边的夏天 ", count: 30)
        let results = [try render(clean), try render(dated), try render(clean, caption: "夏天"), try render(dated, caption: "夏天"),
                       try render(dated, caption: long)]
        #expect(Set(results).count == results.count)
        #expect(try render(dated, frame: 119) != render(other, frame: 119))
        #expect(try render(clean) == render(clean, reduced: true))
        #expect(try render(clean, frame: 64) != render(clean, frame: 64, reduced: true))
    }

    /// 两张同样大小的图里有哪些像素不同，返回外框（左上原点）
    private func changed(_ a: CGImage, _ b: CGImage) throws -> CGRect {
        let x = try pixels(a), y = try pixels(b), row = a.bytesPerRow
        var box = CGRect.null
        for j in 0..<a.height where x[j * row..<(j + 1) * row] != y[j * row..<(j + 1) * row] {
            for i in 0..<a.width where x[j * row + i * 4..<j * row + i * 4 + 3] != y[j * row + i * 4..<j * row + i * 4 + 3] {
                box = box.union(CGRect(x: i, y: j, width: 1, height: 1))
            }
        }
        return box
    }

    @Test("VA6-40、41、45：相机和放映机的日期只动照片右下角，换片时跟着自己的照片；没有拍摄时间不留痕迹；环幕和无特效先不画")
    func dateMarks() throws {
        func frame(_ dates: [Double?], _ effect: ViewingEffect, _ index: Int, reduced: Bool = false) throws -> CGImage {
            let photos = [try source("IMG_2052.jpg", date: dates[0], style: .day), try source("aurora.jpg", date: dates[1], style: .day)]
            return try MovieRenderer(plan: plan(photos, effect, width: 1920, reduced: reduced)).image(frame: index)
        }
        let none: [Double?] = [nil, nil], first: [Double?] = [Self.may, nil], second: [Double?] = [nil, Self.october]
        let last = 119
        for effect in [ViewingEffect.camera, .projector] {
            let box = try changed(frame(none, effect, 0), frame(first, effect, 0))
            #expect(box.minX > 700 && box.minY > 800 && box.width < 420 && box.height < 100, "\(effect) \(box)")
            // 停在第二张时没有第一张的日期，停在第一张时没有第二张的
            #expect(try changed(frame(none, effect, last), frame(first, effect, last)).isNull)
            #expect(try changed(frame(none, effect, 0), frame(second, effect, 0)).isNull)
            #expect(try !changed(frame(none, effect, last), frame(second, effect, last)).isNull)
            for reduced in [false, true] {
                // 刚换片时还是第一张
                #expect(try changed(frame(none, effect, 60, reduced: reduced), frame(second, effect, 60, reduced: reduced)).isNull)
            }
        }
    }

    @Test("VA6-45 至 48：环幕写在照片上方的墙上，无特效换月时出现一次再淡出；拖到哪一帧都一样")
    func wallAndTitle() throws {
        func movie(_ dates: [Double?], _ effect: ViewingEffect, reduced: Bool = false) throws -> MovieRenderer {
            let names = ["IMG_2052.jpg", "aurora.jpg", "IMG_2052.jpg"]
            let photos = try zip(names, dates).map { try source($0, date: $1, style: .month) }
            return MovieRenderer(plan: plan(photos, effect, width: 1920, reduced: reduced))
        }
        let none: [Double?] = [nil, nil, nil], dates: [Double?] = [Self.may, Self.may, Self.october]
        let frames = plan([try source("aurora.jpg")], .plain, width: 1920).frameCount
        let blank = try movie(none, .hall), wall = try movie(dates, .hall)
        let first = try changed(blank.image(frame: 0), wall.image(frame: 0))
        // 位图里 y 从上往下：整行字在照片上沿以上
        #expect(first.maxY < 134 && first.minX > 345 && first.maxX < 960, "\(first)")
        // 同一个月换片途中，墙上的字一点不动
        for f in [frames - 1, frames + 3, frames + 6, frames + 20] {
            #expect(try changed(blank.image(frame: f), wall.image(frame: f)) == first, "\(f)")
        }
        // 换月：先暗后亮，停稳以后还在变，不能用停稳时缓存的那一帧
        let gone = try changed(blank.image(frame: 2 * frames + 9), wall.image(frame: 2 * frames + 9))
        #expect(gone.isNull, "\(gone)")
        let settled = try wall.image(frame: 2 * frames + 40)
        #expect(try !changed(wall.image(frame: 2 * frames + 14), settled).isNull)
        #expect(try !changed(blank.image(frame: 2 * frames + 40), settled).isNull)

        let clean = try movie(none, .plain), title = try movie(dates, .plain)
        #expect(try changed(clean.image(frame: 0), title.image(frame: 0)).isNull)
        let shown = try changed(clean.image(frame: 30), title.image(frame: 30))
        #expect(shown.minY > 600 && shown.maxX < 1100, "\(shown)")
        #expect(try changed(clean.image(frame: frames + 30), title.image(frame: frames + 30)).isNull)
        #expect(try !changed(clean.image(frame: 2 * frames + 30), title.image(frame: 2 * frames + 30)).isNull)
        // 倒着拖回来和顺着放一样
        let again = try movie(dates, .plain)
        _ = try again.image(frame: 2 * frames + 30)
        #expect(try changed(again.image(frame: 30), title.image(frame: 30)).isNull)
    }

    @Test("VA6-47：窄照片先缩字，缩到六成还放不下就移到画面左下角；最小窗口年份不小于 12")
    func titlePlacement() throws {
        let date = try #require(PhotoDate(clock: Self.october, style: .day)), screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        func spot(_ width: CGFloat, chinese: Bool = false) -> DateMark.Title {
            DateMark.Title(date, photo: CGRect(x: 960 - width / 2, y: 0, width: width, height: 1080), screen: screen, chinese: chinese)
        }
        let wide = spot(1440)
        #expect(wide.size == 104 && wide.x == 292 && wide.yearMiddle - wide.middle == 80)
        let tall = spot(104 + wide.width * 0.8)
        #expect(abs(tall.size - 83.2) < 0.01 && tall.area.width < 1000 && tall.x + tall.width <= tall.area.maxX - 51.9)
        let narrow = spot(104 + wide.width * 0.59)
        #expect(narrow.size == 104 && narrow.area == screen && narrow.x == 52)
        let u = CGFloat(640) / 1920
        let small = DateMark.Title(date, photo: CGRect(x: 0, y: 6, width: 640, height: 427), screen: CGRect(x: 0, y: 0, width: 640, height: 440), unit: u, chinese: true)
        #expect(small.yearSize == 12 && small.yearMiddle - small.middle >= small.size * 0.42 + 9 - 0.01)
        // 宽 1200 以上的 16:9 窗口碰不到控制条，更小就要让（VA6-52）
        #expect(DateMark.Title(date, photo: CGRect(x: 0, y: 0, width: 1280, height: 720), screen: CGRect(x: 0, y: 0, width: 1280, height: 720),
                               unit: 1280 / 1920, chinese: true).ink.minY >= StageLayout.barGap + SlideshowBar.height)
        #expect(small.ink.minY < StageLayout.barGap + SlideshowBar.height)
    }

    @Test("VA6-47：转过方向的照片，亮度按画面上看到的那一块算")
    func brightness() throws {
        // 左下角白、其余黑
        let c = try #require(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        c.setFillColor(gray: 1, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 50, height: 50))
        let image = try #require(c.makeImage())
        let flat = CGRect(x: 10, y: 10, width: 200, height: 100), tall = CGRect(x: 10, y: 10, width: 100, height: 200)
        func corners(_ turns: Int, _ photo: CGRect) -> [Bool] {
            [(photo.minX, photo.minY), (photo.minX, photo.maxY - 40), (photo.maxX - 40, photo.maxY - 40), (photo.maxX - 40, photo.minY)].map {
                DateMark.isBright(image, turns: turns, photo: photo, area: CGRect(x: $0.0, y: $0.1, width: 40, height: 40))
            }
        }
        // 左下、左上、右上、右下；顺时针每转一次，亮角往后挪一个
        #expect(corners(0, flat) == [true, false, false, false])
        #expect(corners(1, tall) == [false, true, false, false])
        #expect(corners(2, flat) == [false, false, true, false])
        #expect(corners(3, tall) == [false, false, false, true])
    }

    @Test("VA6-40：横图、转成竖图、放不下的窄图都落在照片或屏幕里")
    func digitsPlacement() throws {
        let date = try #require(PhotoDate(clock: Self.october, style: .day))
        let screen = CGRect(x: 0, y: 0, width: 1164, height: 626)
        func box(_ photo: CGRect) throws -> CGRect {
            func draw(_ on: Bool) throws -> CGImage {
                let c = try #require(CGContext(data: nil, width: 1164, height: 626, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
                if on { DateMark.digits(c, date, photo: photo, screen: screen) }
                return try #require(c.makeImage())
            }
            return try changed(draw(false), draw(true))
        }
        let tall = CGRect(x: 391, y: 0, width: 382, height: 626)
        let inside = try box(tall)
        #expect(tall.contains(inside) && inside.maxX > tall.maxX - 40, "\(inside)")
        let narrow = try box(CGRect(x: 541, y: 0, width: 82, height: 626))
        #expect(screen.contains(narrow) && narrow.maxX > screen.maxX - 40, "\(narrow)")
        let flat = try box(CGRect(x: 0, y: 293, width: 1164, height: 40))
        #expect(screen.contains(flat) && flat.minY > 500, "\(flat)")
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
        #expect(throws: MoviePhotoUnreadable.self) { try MovieRenderer(plan: plan([video], .plain)).image(frame: 0) }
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
            photos.append(MoviePhoto(item: item, rotation: 0))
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
