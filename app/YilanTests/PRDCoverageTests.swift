import AppKit
import SwiftUI
import Testing
@testable import Yilan

/// 不抢用户的焦点，只对 SwiftUI 说自己是当前窗口
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}

/// 发版前验收核对里“补自动测试就能定”的 11 条，每条后面的数字是 prd.md 的行号
@MainActor
@Suite("0.9 验收补测：来回切换后范围、筛选和勾选都不变", .serialized)
struct PRDCoverageTests {
    private let photos = ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg", "IMG_2052.jpg"]

    private func make(_ names: [String]? = nil, folders: [String] = []) async throws -> (BrowserModel, URL) {
        let root = try GridFolderFixture.make(subfolders: folders, photos: names ?? photos)
        let m = try GridFolderFixture.model(root)
        m.slideshowRuntime.clock.manual = 0
        m.slideshowRuntime.sleepBlocker = FakeSleepBlocker()
        m.choosePresentationOrder(.sequential)
        m.setSlideshowInterval(3)
        try #require(await T5.waitFor { m.ratingsLoaded })
        return (m, root)
    }

    private func item(_ m: BrowserModel, _ name: String) throws -> MediaItem { try #require(m.allItems.first { $0.name == name }) }

    private func pick(_ m: BrowserModel, _ names: [String]) throws {
        m.beginPicking()
        for name in names { m.gridClick(try item(m, name).url, command: true, shift: false) }
    }

    /// 直接写好星级（不走按键，免得选中跟着跳）
    private func rate(_ m: BrowserModel, _ stars: [String: Int]) throws {
        for (name, value) in stars { m.ratings[try item(m, name).url] = value }
        m.ratingsDidChange()
    }

    private func onlyStars(_ m: BrowserModel, _ value: Int) {
        var filter = BrowseFilter()
        filter.rating.mode = .stars(value)
        m.setBrowseFilter(filter)
    }

    private func press(_ m: BrowserModel, _ code: UInt16, _ mods: NSEvent.ModifierFlags = [], _ chars: String = "") throws {
        #expect(m.handleKey(try GridFolderFixture.key(code, mods, chars)), "按键 \(code) 没人接")
    }

    private func names(_ session: MovieSession) -> [String] { session.photos.map(\.item.name) }

    private func movieNames(_ m: BrowserModel) throws -> [String] {
        m.openMovie()
        let session = try #require(m.movieRequest)
        defer { m.closeMovie(session) }
        #expect(session.duration == Double(session.photos.count * 3))
        return names(session)
    }

    @Test("342：排序和分组来回换，清除筛选后都还在；打开一张再返回网格，勾选和焦点都在")
    func sortSurvivesClear() async throws {
        let (m, root) = try await make(folders: ["交付"])
        defer { GridFolderFixture.cleanup(root) }
        try rate(m, ["aurora.jpg": 5, "IMG_2034.jpg": 4])
        try pick(m, ["aurora.jpg", "IMG_2034.jpg"])
        let picked = m.grid.selection
        for (key, ascending, group) in [(SortKey.name, false, DateGrouping.day), (.name, true, .day),
                                        (.rating, false, .day), (.rating, false, .none), (.captureTime, true, .day)] {
            m.applySort(.init(key: key, ascending: ascending))
            m.applyDateGrouping(group)
            onlyStars(m, 5)
            #expect(m.items.map(\.name) == ["aurora.jpg"])
            m.clearFilterWithToast()
            #expect(!m.chosenFilter.isActive && m.items.count == 4)
            #expect(m.sortOrder == .init(key: key, ascending: ascending) && m.dateGrouping == group)
            #expect(m.grid.selection.union(m.hiddenPicks) == picked && m.isPicking)
        }
        m.moveGridFocus(.init(selection: m.grid.selection, focus: try item(m, "IMG_2034.jpg").url))
        let before = m.grid
        m.openFromGrid(try #require(m.items.last).url)
        #expect(!m.isGrid)
        m.backToOverview()
        #expect(m.grid.selection == before.selection && m.isPicking)
        #expect(m.grid.focus == before.focus)
        #expect(m.sortOrder.key == .captureTime && m.dateGrouping == .day)
    }

    @Test("VA4-02：换文件夹清空勾选，回到上一级时焦点在刚离开的文件夹上；排序和分组还在", arguments: [true, false])
    func subfolderRoundTrip(_ history: Bool) async throws {
        let (m, root) = try await make(folders: ["交付"])
        defer { GridFolderFixture.cleanup(root) }
        m.settings.lastViewMode = .grid
        m.applySort(.init(key: .name, ascending: false))
        m.applyDateGrouping(.day)
        try pick(m, ["aurora.jpg", "IMG_2034.jpg"])
        let child = try #require(m.subfolders.first)
        m.enterFolder(child)
        await m.scanTask?.value
        try #require(m.folderURL?.lastPathComponent == "交付")
        if history { m.goBack() } else { m.goEnclosingFolder() }
        await m.scanTask?.value
        try #require(await T5.waitFor { m.items.count == 4 })
        #expect(m.isGrid && m.sortOrder == .init(key: .name, ascending: false) && m.dateGrouping == .day)
        #expect(!m.isPicking && m.selectedItems.isEmpty)
        #expect(m.grid.focus?.lastPathComponent == child.url.lastPathComponent)
    }

    @Test("362、387：勾着三张、筛着四星以上看图，五种特效来回切、重复点当前特效，范围、星级、筛选和返回的地方都不变")
    func effectsKeepState() async throws {
        let (m, root) = try await make()
        defer { GridFolderFixture.cleanup(root) }
        let stars = ["aurora.jpg": 5, "harbor_night.png": 4, "IMG_2034.jpg": 4, "IMG_2052.jpg": 2]
        try rate(m, stars)
        onlyStars(m, 4)
        try pick(m, ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"])
        let grid = m.grid, filter = m.chosenFilter, folder = m.folderURL, ratings = m.ratings
        let shown = try item(m, "harbor_night.png")
        m.openFromGrid(shown.url)
        try #require(await T5.waitFor { m.displayedItem == shown && m.displayed != nil })
        for effect in [ViewingEffect.hall, .hall, .paper, .camera, .camera, .projector, .plain, .plain] {
            m.chooseViewingEffect(effect)
            #expect(m.presentedViewingEffect == effect && m.current == shown && m.folderURL == folder)
            #expect(m.previewSelection?.selection == grid.selection && m.slideshow == nil)
            #expect(m.presentationPlan().list.map(\.name) == ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"])
            #expect(m.chosenFilter == filter && m.ratings == ratings && m.items.count == 3)
        }
        m.backToOverview()
        #expect(m.isPicking && m.grid.selection == grid.selection && m.chosenFilter == filter)
    }

    @Test("363：勾三张，经空格、F、⇧F、换特效、换视图、随机看过以后，短片还是那三张、9 秒")
    func movieRange() async throws {
        let (m, root) = try await make()
        defer { GridFolderFixture.cleanup(root) }
        let picked = ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"]
        try pick(m, picked)
        #expect(try movieNames(m) == picked)
        try press(m, KeyCode.space, [], " ")
        #expect(!m.isGrid && m.previewSelection != nil)
        #expect(try movieNames(m) == picked)
        try press(m, 3, [], "f")
        #expect(try movieNames(m) == picked)
        try press(m, 3, .shift, "F")
        #expect(try movieNames(m) == picked)
        if m.fillWindow { m.toggleFillWindow() }
        m.next()
        for effect in [ViewingEffect.camera, .camera, .plain] {
            m.chooseViewingEffect(effect)
            #expect(try movieNames(m) == picked)
        }
        m.toggleViewMode()
        #expect(m.isGrid && m.isPicking)
        #expect(try movieNames(m) == picked)
        m.setViewMode(.grid)
        #expect(try movieNames(m) == picked)
        // 随机放映时导出：一轮的实际顺序，仍是这三张
        m.choosePresentationOrder(.random)
        m.startPresentation()
        try #require(await T5.waitFor { m.slideshow?.phase == .timing })
        m.openMovie()
        let session = try #require(m.movieRequest)
        #expect(Set(names(session)) == Set(picked) && session.photos.count == 3 && session.duration == 9)
        #expect(session.orderName(.grid) == String(localized: "本轮随机顺序"))
        m.closeMovie(session)
        m.stopSlideshow()
    }

    @Test("394：筛四星以上放映，把正在放的降到两星，这张留着、放映不断；退出回网格，它还在，勾选不变")
    func demoteWhilePlaying() async throws {
        let (m, root) = try await make()
        defer { GridFolderFixture.cleanup(root) }
        try rate(m, ["aurora.jpg": 5, "harbor_night.png": 4, "IMG_2034.jpg": 4, "IMG_2052.jpg": 1])
        onlyStars(m, 4)
        try pick(m, ["aurora.jpg", "IMG_2034.jpg"])
        let picked = m.grid.selection
        // 网格里翻页只动焦点
        try press(m, KeyCode.pageDown)
        try press(m, KeyCode.pageUp)
        #expect(m.grid.selection == picked)
        m.startPresentation()
        try #require(await T5.waitFor { m.slideshow?.phase == .timing })
        let demoted = try item(m, "aurora.jpg")
        try #require(m.current == demoted)
        m.rateCurrent(2, fromKeyboard: false)
        await m.ratingWriter.waitUntilIdle()
        try #require(await T5.waitFor { m.pendingRatingWrites == 0 })
        #expect(m.ratings[demoted.url] == 2 && m.current == demoted && m.slideshow != nil)
        #expect(m.items.contains { $0.url == demoted.url } && m.slideshowTotal == 2)
        m.stopSlideshow()
        #expect(m.isGrid && m.isPicking && m.grid.selection == picked)
        #expect(m.items.map(\.name) == ["aurora.jpg", "harbor_night.png", "IMG_2034.jpg"])
        #expect(!m.items.contains { $0.name == "IMG_2052.jpg" })
    }

    @Test("416：步长选 25，照片 100% 到 125% 再回 100%；视频仍按自己的倍率，网格大小和相框成品不变")
    func zoomStep() async throws {
        let settings = AppSettings.shared, old = settings.photoZoomStep, gridSize = settings.gridSize
        defer { settings.photoZoomStep = old }
        let columns = GridMetrics(size: settings.gridSize, width: 1280).columns
        func stage(_ upscale: Bool) -> (ImageStageView, () -> ZoomState?) {
            final class Box { var zoom: ZoomState? }
            let view = ImageStageView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800)), box = Box()
            view.layout()
            view.onZoomChanged = { box.zoom = $0 }
            let context = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let image = context.makeImage()!
            view.setContent(.init(url: URL(fileURLWithPath: upscale ? "/tmp/a.jpg" : "/tmp/a.mp4"), image: image, pixelSize: CGSize(width: 6000, height: 4000),
                                  frames: [], frameDurations: [], allowsUpscale: upscale, identity: ObjectIdentifier(image), keepsZoom: true))
            return (view, { box.zoom })
        }
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try await FrameSource.load(try MetaFixtures.item(folder.appendingPathComponent("aurora.jpg")))
        var videos: [[Int]] = [], frames: [CGSize] = []
        for step in [PhotoZoomStep.presets, .quarter] {
            settings.photoZoomStep = step
            let (photo, zoom) = stage(true)
            photo.apply(.actualSize)
            if step == .quarter {
                photo.apply(.zoomIn)
                #expect(zoom()?.percent == 125)
                photo.apply(.zoomOut)
                #expect(zoom()?.percent == 100)
            }
            let (video, state) = stage(false)
            video.apply(.actualSize)
            var seen = [state()?.percent ?? 0]
            for action in [ZoomCommand.Action.zoomIn, .zoomIn, .zoomOut] { video.apply(action); seen.append(state()?.percent ?? 0) }
            videos.append(seen)
            frames.append(try await source.compose(source.thumbnail, design: FrameDesign(), limit: 380).pixelSize)
            #expect(settings.gridSize == gridSize && GridMetrics(size: settings.gridSize, width: 1280).columns == columns)
        }
        #expect(videos[0] == videos[1] && videos[0] == [100, 125, 156, 125])
        #expect(frames[0] == frames[1])
    }

    private struct Resizable: View {
        let model: BrowserModel
        var body: some View { RootView(model: model).frame(maxWidth: .infinity, maxHeight: .infinity) }
    }

    private func window(_ m: BrowserModel, _ size: CGSize) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: Resizable(model: m))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    @Test("423：窗口拉宽、拉窄，网格和看图时勾选、筛选、焦点都在，返回仍是原来那一项")
    func resizing() async throws {
        let (m, root) = try await make()
        defer { GridFolderFixture.cleanup(root) }
        try rate(m, ["aurora.jpg": 5, "harbor_night.png": 4, "IMG_2034.jpg": 4])
        onlyStars(m, 4)
        try pick(m, ["aurora.jpg", "IMG_2034.jpg"])
        let grid = m.grid, filter = m.chosenFilter
        let window = window(m, CGSize(width: 1280, height: 800))
        defer { window.close() }
        for preview in [false, true] {
            if preview { m.openFromGrid(try item(m, "harbor_night.png").url) }
            for width: CGFloat in [1280, 640, 900, 1600, 640, 1280] {
                window.setContentSize(CGSize(width: width, height: width < 800 ? 440 : 800))
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(80))
                #expect((preview ? m.previewSelection : m.grid)?.selection == grid.selection, "宽 \(width)")
                #expect(m.chosenFilter == filter && m.items.count == 3 && m.isGrid != preview)
                if preview { #expect(m.current?.name == "harbor_night.png") } else { #expect(m.grid.focus == grid.focus) }
            }
        }
        m.backToOverview()
        #expect(m.isPicking && m.grid.selection == grid.selection && m.items.contains { $0.name == "harbor_night.png" })
    }

    @Test("428：依次勾 C、A、B，空格看过后直接导出是 A、B、C；放到 B 时导出 B、C、A；两侧没有别的照片；退出后勾选和暂留都在")
    func pickOrder() async throws {
        let (m, root) = try await make()
        defer { GridFolderFixture.cleanup(root) }
        try rate(m, ["aurora.jpg": 5, "harbor_night.png": 4, "IMG_2034.jpg": 4, "IMG_2052.jpg": 4])
        onlyStars(m, 4)
        let a = "aurora.jpg", b = "IMG_2034.jpg", c = "IMG_2052.jpg"
        try pick(m, [c, a, b])
        let picked = m.grid.selection
        // B 降到两星：不符合筛选了，但还勾着，先留在原位
        m.ratings[try item(m, b).url] = 2
        m.stickyBatch.insert(try item(m, b).url)
        m.ratingsDidChange()
        try #require(m.items.contains { $0.name == b })
        try press(m, KeyCode.space, [], " ")
        #expect(!m.isGrid)
        #expect(try movieNames(m) == [a, b, c])
        m.backToOverview()
        #expect(m.grid.selection == picked && m.items.contains { $0.name == b })
        m.startPresentation()
        try #require(await T5.waitFor { m.slideshow?.phase == .timing })
        m.slideshowAdvance()
        try #require(await T5.waitFor { m.slideshow?.phase == .timing && m.current?.name == b })
        #expect(try movieNames(m) == [b, c, a])
        #expect(m.slideshowTotal == 3)
        #expect(!(m.visibleStripItems + m.suspendedPrints.map(\.item) + m.effectPrints.map(\.item)).contains { $0.name == "harbor_night.png" })
        m.stopSlideshow()
        #expect(m.isPicking && m.grid.selection == picked)
        #expect(m.items.contains { $0.name == b })
    }

    @Test("429：导出中按 Esc 先回到编辑，再按才关；Tab 只在这个窗口里走；输入片名时字母不触发看图快捷键")
    func movieKeyboard() async throws {
        let (m, root) = try await make()
        defer { GridFolderFixture.cleanup(root) }
        m.openMovie()
        let session = try #require(m.movieRequest)
        session.muted = true
        var closed = 0
        let size = CGSize(width: 1280, height: 800)
        let host = NSHostingView(rootView: MovieEditor(model: m, session: session, available: size, reveal: {}) {
            closed += 1
            m.closeMovie(session)
        })
        let window = KeyWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        // 排到最后面、全透明：不排上屏幕，SwiftUI 不处理焦点变化
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        func send(_ code: UInt16, _ chars: String) async throws {
            window.sendEvent(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                          context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)))
            try await Task.sleep(for: .milliseconds(120))
        }
        // Tab 连走二十次，焦点始终在这个窗口的内容里，底下的选中不动
        let before = m.grid
        for _ in 0..<20 {
            try await send(KeyCode.tab, "\t")
            if let view = window.firstResponder as? NSView {
                #expect(view.window === window)
            }
        }
        #expect(m.grid == before && m.movieRequest === session)
        // 片名：真的往输入框里打字
        func field(_ view: NSView) -> NSTextField? {
            if let text = view as? NSTextField, text.isEditable { return text }
            return view.subviews.lazy.compactMap(field).first
        }
        let input = try #require(field(host))
        #expect(window.makeFirstResponder(input))
        try await Task.sleep(for: .milliseconds(100))
        let old = session.name
        for (code, chars) in [(UInt16(5), "g"), (3, "f"), (49, " "), (18, "1")] { try await send(code, chars) }
        #expect(session.name != old && session.name.contains("gf 1"))
        #expect(m.isGrid && m.grid == before && m.slideshow == nil && m.ratings.values.allSatisfy { $0 == 0 })
        // 第一下 Esc 只结束输入
        try await send(KeyCode.escape, "\u{1b}")
        #expect(closed == 0 && m.movieRequest === session)
        #expect(await T5.waitFor { !(window.firstResponder is NSTextView) })
        session.interval = 10
        session.write(to: root.appendingPathComponent("out.mp4"))
        #expect(session.writing)
        try await send(KeyCode.escape, "\u{1b}")
        try #require(await T5.waitFor { !session.writing })
        #expect(session.phase == .editing && closed == 0 && m.movieRequest === session)
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("out.mp4").path))
        try await send(KeyCode.escape, "\u{1b}")
        try await Task.sleep(for: .milliseconds(120))
        #expect(closed == 1 && m.movieRequest == nil && m.isGrid && m.grid == before)
    }

    // MARK: 画面

    private func drawing(_ width: Int, _ height: Int, _ paint: (CGContext) -> Void) throws -> CGImage {
        let c = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        paint(c)
        return try #require(c.makeImage())
    }

    private func gradient(_ c: CGContext, _ top: [CGFloat], _ bottom: [CGFloat]) {
        let g = CGGradient(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colorComponents: bottom + [1] + top + [1], locations: [0, 1], count: 2)!
        c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: c.height), options: [])
    }

    private func luminance(_ c: NSColor) -> Double {
        let c = c.usingColorSpace(.sRGB)!
        func l(_ v: CGFloat) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * l(c.redComponent) + 0.7152 * l(c.greenComponent) + 0.0722 * l(c.blueComponent)
    }

    /// 一块文字区里最亮的底：每一列取中间值（字的笔画不到一半），再取各列里最亮的
    private func background(_ b: NSBitmapImageRep, _ rect: CGRect) -> Double {
        let k = CGFloat(b.pixelsWide) / b.size.width
        return stride(from: rect.minX, to: rect.maxX, by: 3).map { x in
            let column = stride(from: rect.minY, to: rect.maxY, by: 1).compactMap { b.colorAt(x: Int(x * k), y: Int($0 * k)) }.map(luminance).sorted()
            return column.isEmpty ? 0 : column[column.count / 2]
        }.max() ?? 1
    }

    @Test("388：晴天、夜景、极光、纯白四张图上，文件名、位置计数、筛选条件和实际画出来的底都 ≥ 4.5∶1")
    func contrast() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "harbor_night.png"])
        defer { try? FileManager.default.removeItem(at: folder) }
        try FrameComposition.png(drawing(1500, 1000) { gradient($0, [0.35, 0.65, 1], [1, 0.97, 0.88]) }).write(to: folder.appendingPathComponent("sunny.png"))
        try FrameComposition.png(drawing(1500, 1000) { $0.setFillColor(.white); $0.fill(CGRect(x: 0, y: 0, width: 1500, height: 1000)) })
            .write(to: folder.appendingPathComponent("white.png"))
        let m = try T5.model(folder)
        m.setFilter(.images)
        m.hideToast()
        m.setViewMode(.gallery)
        let size = CGSize(width: 1280, height: 800)
        for i in m.items.indices {
            m.select(i)
            try #require(await T5.waitFor { m.displayed != nil && m.displayedItem == m.current })
            let window = window(m, size)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(900))
            let host = try #require(window.contentView)
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let name = m.items[i].name
            func ratio(_ color: Color, _ rect: CGRect) -> Double {
                let bg = background(bitmap, rect), text = luminance(NSColor(color))
                return (max(text, bg) + 0.05) / (min(text, bg) + 0.05)
            }
            let title = ratio(Look.jade, CGRect(x: 552, y: 12, width: 120, height: 32))
            let file = ratio(Look.paper, CGRect(x: 600, y: 682, width: 330, height: 28))
            #expect(title >= 4.5 && file >= 4.5, "\(name) 筛选 \(title)、文件名 \(file)")
        }
        // 位置计数在放映条上。系统玻璃离屏画不出来，这里用真机合成画面里量到的底色：
        // 玻璃压在纯白、晴天、极光、夜景上依次是 181、177、104、25 的灰，再压上放映条自己的那层黑
        for glass: CGFloat in [181, 177, 104, 25] {
            let grey = NSColor(srgbRed: glass / 255, green: glass / 255, blue: glass / 255, alpha: 1)
            let k = 1 - SlideshowBar.shade
            let under = NSColor(srgbRed: grey.redComponent * k, green: grey.greenComponent * k, blue: grey.blueComponent * k, alpha: 1)
            #expect(1.05 / (luminance(under) + 0.05) >= 4.5, "玻璃 \(glass)")
            // 菜单打开、底片打开、静音时是纯白字，底下多一层按钮自己的青绿
            let jade = try #require(NSColor(YilanColor.selection).usingColorSpace(.sRGB)), a = jade.alphaComponent
            let lit = NSColor(srgbRed: jade.redComponent * a + under.redComponent * (1 - a), green: jade.greenComponent * a + under.greenComponent * (1 - a),
                              blue: jade.blueComponent * a + under.blueComponent * (1 - a), alpha: 1)
            #expect(1.05 / (luminance(lit) + 0.05) >= 4.5, "选中，玻璃 \(glass)")
            // 放视频时计数下面那行时间
            #expect((luminance(NSColor(YilanColor.textPrimary)) + 0.05) / (luminance(under) + 0.05) >= 4.5, "时间，玻璃 \(glass)")
        }
    }

    @Test("453：十张明暗、方向各异的照片套取色框和参数框，逐张预览和成品一致；移出一张后只导出九张")
    func tenFrames() async throws {
        let folder = try MetaFixtures.copy([]), output = try MetaFixtures.copy([])
        defer { try? FileManager.default.removeItem(at: folder); try? FileManager.default.removeItem(at: output) }
        let sizes = [(1200, 800), (800, 1200), (1000, 1000), (1600, 600), (600, 1500)]
        for n in 0..<10 {
            let (w, h) = sizes[n % 5], light = CGFloat(n) / 9, hue = CGFloat(n) / 10
            let color = NSColor(hue: hue, saturation: 0.6, brightness: 0.12 + 0.86 * light, alpha: 1).usingColorSpace(.sRGB)!
            let top = [color.redComponent, color.greenComponent, color.blueComponent]
            try FrameComposition.png(drawing(w, h) { gradient($0, top, top.map { $0 * 0.6 }) }).write(to: folder.appendingPathComponent("p\(n).png"))
        }
        let before = try T5.snapshot(folder)
        /// 缩到同样大小逐点比，返回平均差（0–255）
        func difference(_ a: CGImage, _ b: CGImage) throws -> Double {
            func pixels(_ image: CGImage) throws -> [UInt8] {
                var data = [UInt8](repeating: 0, count: 64 * 64 * 4)
                let c = try #require(CGContext(data: &data, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                c.interpolationQuality = .high
                c.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
                return data
            }
            let x = try pixels(a), y = try pixels(b)
            return zip(x, y).map { abs(Double($0) - Double($1)) }.reduce(0, +) / Double(x.count)
        }
        for style in [9, 10, 11, 12, 13] {
            let session = FrameSession(memory: FrameMemory(directory: nil))
            session.png = true
            session.start(try FolderScanner.scan(folder: folder))
            try #require(await T5.waitFor { session.step == .editing })
            try #require(session.sources.count == 10)
            session.design = FrameDesign(style: style)
            var previews: [URL: CGImage] = [:]
            for i in session.sources.indices {
                session.index = i
                let source = try #require(session.current)
                previews[source.id] = try await source.compose(try await source.decode(limit: 2400), design: session.design, limit: 2600).image
            }
            if style < 12 { #expect(Set(session.sources.map(\.sample)).count >= 8) }   // 取色框各用各的颜色
            let removed = session.sources[7]
            session.remove(removed)
            session.checkBatch()
            try #require(await T5.waitFor { session.step == .confirm })
            try #require(session.problems.isEmpty)
            let target = output.appendingPathComponent("\(style)")
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            session.write(in: target)
            for _ in 0..<6 where session.step != .report { _ = await T5.waitFor { session.step == .report } }
            #expect(session.saved.count == 9 && session.failed.isEmpty && session.saved[removed.id] == nil)
            #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).count == 9)
            var made: [URL: CGImage] = [:]
            for source in session.sources {
                let url = try #require(session.saved[source.id])
                let file = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
                made[source.id] = try #require(CGImageSourceCreateImageAtIndex(file, 0, nil))
            }
            for source in session.sources {
                let own = try difference(try #require(previews[source.id]), try #require(made[source.id]))
                #expect(own < 3, "款式 \(style) \(source.name) 预览和成品差 \(own)")
                let others = try session.sources.filter { $0.id != source.id }.map { try difference(try #require(previews[source.id]), try #require(made[$0.id])) }
                #expect(own < (others.min() ?? 0), "款式 \(style) \(source.name) 和别的成品更像")
            }
        }
        #expect(try T5.snapshot(folder) == before)
    }
}
