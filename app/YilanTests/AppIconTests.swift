import AppKit
import ImageIO
import SwiftUI
import Testing
@testable import Yilan

@Suite("VA1-10 应用图标与欢迎页")
@MainActor
struct AppIconTests {
    @Test("从测试宿主的应用包读取系统图标和旧系统使用的 icns")
    func packagedIcon() throws {
        let bundle = Bundle.main
        #expect(bundle.object(forInfoDictionaryKey: "CFBundleIconName") as? String == "AppIcon")
        let file = try #require(bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String)
        let name = (file as NSString).deletingPathExtension
        let url = try #require(bundle.url(forResource: name, withExtension: "icns"))
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let sizes = try (0..<CGImageSourceGetCount(source)).map { index in
            let frame = try #require(CGImageSourceCreateImageAtIndex(source, index, nil))
            #expect(frame.width == frame.height)
            return frame.width
        }
        #expect(sizes.contains { $0 >= 128 })
        #expect(NSApp.applicationIconImage?.isValid == true)
    }

    @Test("欢迎页图标在紧凑和常规窗口都保持原尺寸与透明圆角", arguments: [48, 100])
    func welcomeIcon(size: Int) throws {
        let renderer = ImageRenderer(content: WelcomeIcon(size: CGFloat(size)))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(image.width == 2 * size && image.height == 2 * size)
        let bitmap = NSBitmapImageRep(cgImage: image)
        #expect(bitmap.colorAt(x: 0, y: 0)?.alphaComponent == 0)
        #expect(bitmap.colorAt(x: size, y: size)?.alphaComponent == 1)
    }
}
