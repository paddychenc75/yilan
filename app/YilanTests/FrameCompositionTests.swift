import AVFoundation
import Foundation
import ImageIO
import Testing
@testable import Yilan

@Suite("v0.9 相框、署名与副本")
struct FrameCompositionTests {
    @Test("MO5 换款时各组记住最后的样纸，未选的组展示第一张")
    func shelfChoice() {
        var selection = FrameShelfSelection()
        for group in FrameDesign.groups.indices {
            #expect(selection.lead(group) == group * 3)
            for variant in [2, 0, 1] { selection.remember(group * 3 + variant) }
        }
        for group in FrameDesign.groups.indices { #expect(selection.lead(group) == group * 3 + 1) }
    }

    @Test("FR3-03：只有放大后能移动，原图对照或缩窗不会拖走成品，重新放大从中心开始")
    func inspectionLimits() {
        var state = FrameInspection()
        let box = CGSize(width: 600, height: 400)
        let wide = CGSize(width: 12000, height: 700)
        let tall = CGSize(width: 700, height: 12000)
        let drag = CGSize(width: -700, height: 800)
        state.pan(image: wide, viewport: box, drag: drag)
        state.toggle()
        #expect(state.offset(image: wide, viewport: box) == .zero)
        state.pan(image: wide, viewport: box, drag: drag)
        #expect(state.offset(image: wide, viewport: box) == CGSize(width: -300, height: 0))
        #expect(state.offset(image: tall, viewport: box) == .zero)
        #expect(state.offset(image: wide, viewport: box) == CGSize(width: -300, height: 0))
        let narrow = CGSize(width: 320, height: 170)
        #expect(state.offset(image: wide, viewport: narrow) == CGSize(width: -160, height: 0))
        state.pan(image: tall, viewport: narrow, drag: drag)
        #expect(state.offset(image: tall, viewport: narrow) == CGSize(width: 0, height: 85))
        state.toggle()
        #expect(state.offset(image: tall, viewport: box) == .zero)
        state.toggle()
        #expect(state.offset(image: tall, viewport: box) == .zero)
    }

    @MainActor
    @Test("FR3-04：十五款复原只改当前面板，保留署名文字或手写图和样式编号")
    func resetFrameControls() {
        let session = FrameSession(memory: FrameMemory(directory: nil))
        for style in FrameDesign.names.indices {
            for signature in [FrameSignature(text: "林野 Lin", effect: 4, alignment: 2, size: 125),
                              FrameSignature(png: Data([1, 2]), size: 115, opacity: 75)] {
                let draft = FrameDesign(style: style, edge: 140, tint: 3, fields: [2], signature: signature)
                session.design = draft
                session.resetControls(signing: false)
                #expect(session.design == FrameDesign(style: style, signature: signature))
                session.design = draft
                session.resetControls(signing: true)
                var expected = draft
                expected.signature = FrameSignature(text: signature.text, png: signature.png)
                #expect(session.design == expected)
            }
        }
    }

    @Test("VA8-06：深、浅、取自主色的选中底色均有清晰的勾")
    func swatchContrast() {
        for rgb in [0xffffff, 0xfcfaf5, 0x787975, 0xff0000, 0x00ff00, 0x00ffff, 0xff00ff] {
            #expect(FrameSwatch.darkCheckmark(rgb))
        }
        for rgb in [0x000000, 0x1a1918, 0x0000ff, 0x444444] {
            #expect(!FrameSwatch.darkCheckmark(rgb))
        }
    }

    @MainActor
    @Test("FR6-04：进入视频选帧时第一帧还在跳转，保留传入帧的原始时基")
    func initialVideoFrameTime() {
        let source = CMTime(value: 2002, timescale: 30000)
        let pending = VideoStillPicker.preciseTime(source.seconds, current: .zero, start: source)
        #expect(pending.value == source.value && pending.timescale == source.timescale)
        let stepped = CMTime(value: 3003, timescale: 30000)
        let aligned = VideoStillPicker.preciseTime(stepped.seconds, current: stepped, start: source)
        #expect(aligned.value == stepped.value && aligned.timescale == stepped.timescale)
        let scrubbed = VideoStillPicker.preciseTime(6.506, current: stepped, start: source)
        #expect(abs(scrubbed.seconds - 6.506) < 0.000000001)
    }

    @Test("相框色样与成品共用样式底色，只有取色三款跟随照片")
    func automaticSwatch() {
        for index in FrameDesign.names.indices {
            let style = FrameDesign(style: index)
            #expect((style.styleColor(sample: 0) != style.styleColor(sample: 0xffffff)) == (9...11).contains(index))
        }
        #expect(FrameDesign(style: 12).styleColor(sample: 0) == 0xf7f5ee)
    }

    @Test("FR2、FR3：五类十五款均向外扩，不改变横竖图和全景的照片区")
    func geometry() {
        #expect(FrameDesign.groups.count == 5)
        #expect(Set(FrameDesign.names).count == 15)
        for size in [CGSize(width: 3000, height: 4000), CGSize(width: 4000, height: 3000),
                     CGSize(width: 1280,height: 720), CGSize(width: 640,height: 640), CGSize(width: 12000,height: 700)] {
            for style in FrameDesign.names.indices {
                for width in [40.0, 100, 200] {
                    let plan = FrameComposition(size: size, design: FrameDesign(style: style, edge: width))
                    #expect(plan.photo.size == size)
                    #expect(plan.canvas.contains(plan.photo))
                    #expect(plan.photo.minX > 0)
                    #expect(plan.photo.minY > 0)
                }
            }
        }
        let still = FrameComposition(size: CGSize(width: 1280, height: 720), design: FrameDesign(style: 12))
        #expect(still.canvas.size == CGSize(width: 1355, height: 867))
    }

    @Test("FR2、FR4、SG2：十五款均可合成，六种署名保留中文、空格与数字")
    func styles() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = try #require(FolderScanner.scan(folder: dir).first)
        let photo = try await FrameSource.load(item)
        let decoded = try await photo.decode(limit: 550)
        var variants = Set<Data>()
        for id in FrameDesign.names.indices {
            let design = FrameDesign(style: id, signature: FrameSignature(text: "林野 Lin 2026", effect: id%6))
            let copy = try await photo.compose(decoded, design: design, limit: 550)
            variants.insert(try FrameComposition.png(copy.image))
            #expect(copy.pixelSize == FrameComposition(size: photo.size, design: design).canvas.size)
        }
        #expect(variants.count == 15)
    }

    @Test("器材志：参数放得下就一行；放不下时日期整个换行，不把时间单独折下去（0.9.1 B3）")
    func gearSettings() {
        let settings = "35 mm    f/1.8    1/8000 s    ISO 25600", date = "2026-12-31 23:59"
        let line = "\(settings)    \(date)"
        let full = FrameComposition.textWidth(line, size: 22)
        #expect(FrameComposition.gearSettings(settings, date: date, width: full + 1, size: 22) == line)
        #expect(FrameComposition.gearSettings(settings, date: date, width: full - 1, size: 22) == "\(settings)\n\(date)")
        #expect(FrameComposition.gearSettings("", date: date, width: 1, size: 22) == date)
        #expect(FrameComposition.gearSettings(settings, date: "", width: 1, size: 22) == settings)
    }

    @Test("SG3、SG4：拒绝损坏、全透明、过长和不可见的签名")
    func signatureChecks() async throws {
        let dir = try MetaFixtures.copy(["broken.jpg", "aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: FrameProblem.self) { try FrameSignature.imported(dir.appendingPathComponent("broken.jpg")) }
        let ctx = try #require(CGContext(data: nil, width: 128, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let url = dir.appendingPathComponent("signature.png")
        ctx.clear(CGRect(x: 0,y: 0,width: 128,height: 32))
        try FrameComposition.png(#require(ctx.makeImage())).write(to: url)
        #expect(throws: FrameProblem.self) { try FrameSignature.imported(url) }
        ctx.setFillColor(CGColor(gray: 1, alpha: 0.5))
        ctx.fill(CGRect(x: 5,y: 5,width: 40,height: 20))
        try FrameComposition.png(#require(ctx.makeImage())).write(to: url)
        let signature = try FrameSignature.imported(url)
        #expect(!signature.isEmpty)
        let item = try #require(FolderScanner.scan(folder: dir).first { $0.name == "aurora.jpg" })
        let photo = try await FrameSource.load(item)
        for s in [FrameSignature(text: String(repeating: "W", count: 300)),
                  FrameSignature(text: "Lin", opacity: 10)] {
            let plan = FrameComposition(size: photo.size, design: FrameDesign(signature: s))
            #expect(throws: FrameProblem.self) { try plan.draw(photo.thumbnail.image, sample: photo.sample, maxPixel: 300) }
        }
    }

    @Test("SG5：仅在私有临时目录保存和忘记署名，旧草稿不影响存档")
    func memory() throws {
        let dir = try MetaFixtures.copy([])
        defer { try? FileManager.default.removeItem(at: dir) }
        let memory = FrameMemory(directory: dir)
        #expect(memory.read() == nil)
        var s = FrameSignature(text: "林野 Lin 2026", effect: 3)
        try memory.save(s)
        s.text = "未导出的名字"
        #expect(memory.read()?.text == "林野 Lin 2026")
        try memory.forget()
        #expect(memory.read() == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    @Test("FR6：视频选定一帧，不移动或写回原片，按同一方向、尺寸导出")
    func confirmedVideoFrame() async throws {
        let dir = try MetaFixtures.copy(["river.mp4"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = try #require(FolderScanner.scan(folder: dir).first)
        let original = try Data(contentsOf: item.url)
        // river.mp4 的 0 秒在空白剪辑内，预览需向后找到首个可显示画面。
        let first = try await FrameGrabber.grab(item.url, at: .zero)
        #expect(first.seconds >= 0 && first.seconds <= 0.25)
        #expect(FrameComposition.sample(first.image) != 0)
        let chosen = try await FrameGrabber.grab(item.url, at: CMTime(seconds: 6.506, preferredTimescale: 1000))
        let source = try await FrameSource.load(item, still: chosen)
        let preview = try await source.decode(limit: 2400)
        let full = try await source.decode(limit: nil)
        #expect(preview.image === chosen.image)
        #expect(full.image === chosen.image)
        #expect(source.size == CGSize(width: chosen.image.width, height: chosen.image.height))
        let result = try await source.export(design: FrameDesign(), png: true, folder: dir)
        #expect(result.pathExtension == "png")
        #expect(try Data(contentsOf: item.url) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 2)
    }

    @Test("EX1–3：JPEG 和 PNG 全尺寸输出，不带定位和原始 EXIF，不覆盖同名文件")
    func copies() async throws {
        let dir = try MetaFixtures.copy(["IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = try #require(FolderScanner.scan(folder: dir).first)
        let original = try Data(contentsOf: item.url)
        let source = try await FrameSource.load(item)
        let design = FrameDesign(style: 1)
        let expected = FrameComposition(size: source.size, design: design).canvas.size
        let first = try await source.export(design: design, png: false, folder: dir)
        let previous = try Data(contentsOf: first)
        let second = try await source.export(design: design, png: false, folder: dir)
        #expect(second.lastPathComponent == first.deletingPathExtension().lastPathComponent + " 2.jpg")
        let third = try await source.export(design: design, png: true, folder: dir)
        for url in [first, second, third] {
            let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any])
            #expect(props[kCGImagePropertyPixelWidth] as? Int == Int(expected.width))
            #expect(props[kCGImagePropertyPixelHeight] as? Int == Int(expected.height))
            #expect(props[kCGImagePropertyGPSDictionary] == nil)
            let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
            #expect(exif?[kCGImagePropertyExifDateTimeOriginal] == nil)
            #expect(exif?[kCGImagePropertyExifBodySerialNumber] == nil)
        }
        #expect(try Data(contentsOf: item.url) == original)
        #expect(try Data(contentsOf: first) == previous)
    }

    @Test("EX5：原片被替换后不继续导出旧预览")
    func changedSource() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = try #require(FolderScanner.scan(folder: dir).first)
        let source = try await FrameSource.load(item)
        try Data([1,2,3]).write(to: item.url, options: .atomic)
        await #expect(throws: FrameProblem.self) { try await source.export(design: FrameDesign(), png: false, folder: dir) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).count == 1)
    }

    @MainActor
    @Test("EX5-02：第二份写到一半磁盘已满，保留第一份，换目录只重试余项")
    func outOfSpaceRecovery() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "harbor_night.png"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default
        try fm.copyItem(at: dir.appendingPathComponent("aurora.jpg"), to: dir.appendingPathComponent("third.jpg"))
        let first = dir.appendingPathComponent("first")
        let next = dir.appendingPathComponent("next")
        for folder in [first, next] { try fm.createDirectory(at: folder, withIntermediateDirectories: false) }
        let session = FrameSession(memory: FrameMemory(directory: nil))
        session.start(try FolderScanner.scan(folder: dir))
        try #require(await T5.waitFor { session.step == .editing })
        try #require(session.sources.count == 3)
        session.checkBatch()
        try #require(await T5.waitFor { session.step == .confirm })
        var attempts = 0
        session.write(in: first) { source, design, png, destination in
            attempts += 1
            if attempts == 1 { return try await source.export(design: design, png: png, folder: destination) }
            return try FrameGrabber.write(Data(repeating: 1, count: 32), named: source.outputName(png: png), in: destination) {
                try $0.prefix(8).write(to: $1)
                throw CocoaError(.fileWriteOutOfSpace)
            }
        }
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.destinationFull && attempts == 2)
        #expect(session.failed.count == 2 && session.saved.count == 1)
        let saved = try #require(session.saved.values.first)
        #expect(try fm.contentsOfDirectory(atPath: first.path) == [saved.lastPathComponent])
        let before = try Data(contentsOf: saved)
        #expect(CGImageSourceCreateWithURL(saved as CFURL, nil) != nil)
        session.write(in: next)
        try #require(await T5.waitFor { session.step == .report })
        #expect(!session.destinationFull && session.failed.isEmpty && session.saved.count == 3)
        #expect(try fm.contentsOfDirectory(atPath: next.path).count == 2)
        #expect(try Data(contentsOf: saved) == before)
    }

    @MainActor
    @Test("EX4、SG5：取消后不记姓名，一项失败不阻塞后续，换目录重试只写失败项")
    func retryAndRemember() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "harbor_night.png", "gears.gif"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let items = try FolderScanner.scan(folder: dir)
        let file = try #require(items.first { $0.name == "aurora.jpg" })
        let storage = FrameMemory(directory: dir.appendingPathComponent("private"))
        let session = FrameSession(memory: storage)
        session.start(items)
        try #require(await T5.waitFor { session.step == .editing })
        #expect(session.skipped.count == 1)
        #expect(session.sources.count == 2)
        session.design.signature.text = "林野 Lin"
        session.remember = true
        session.checkBatch()
        try #require(await T5.waitFor { session.step == .confirm })
        #expect(session.problems.isEmpty)
        session.write(in: dir)
        session.stop()
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.saved.isEmpty)
        #expect(session.cancelled.count == 2)
        #expect(storage.read() == nil)
        let moved = dir.appendingPathComponent("moved.jpg")
        try FileManager.default.moveItem(at: file.url, to: moved)
        session.write(in: dir)
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.failed.count == 1)
        #expect(session.failed[file.id] != nil)
        #expect(session.saved.count == 1)
        #expect(storage.read()?.text == "林野 Lin")
        let previous = try #require(session.saved.values.first)
        let contents = try Data(contentsOf: previous)
        try FileManager.default.moveItem(at: moved, to: file.url)
        let other = dir.appendingPathComponent("retry")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        session.write(in: other)
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.failed.isEmpty && session.cancelled.isEmpty && !session.dirty)
        #expect(session.saved.count == 2)
        #expect(session.skipped.count == 1)
        #expect(try Data(contentsOf: previous) == contents)
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.path).count == 1)
        let exported = session.design
        session.forget()
        #expect(storage.read() == nil)
        #expect(!session.remember && !session.hasMemory)
        #expect(session.design == exported && !session.dirty)
    }
}

@MainActor
@Suite("FR1：单张、临时右键和网格批量入口")
struct FrameContextTests {
    @Test("FR1-05：进入编辑时撤销上一笔尚未完成的目录导航，马上退出仍停在原处")
    func cancelOldNavigation() async throws {
        let dir = try GridFolderFixture.make(subfolders: ["02"], photos: ["aurora.jpg"])
        defer { GridFolderFixture.cleanup(dir) }
        let model = try GridFolderFixture.model(dir)
        let original = model.folderURL
        let items = model.items
        model.open(model.subfolders[0].url, asFolder: true)
        let oldScan = try #require(model.scanTask)
        model.requestFrames(items)
        #expect(model.frameRequest != nil)
        model.frameBack()
        await oldScan.value
        #expect(model.frameRequest == nil && model.folderURL == original && model.items == items)
    }

    @Test("FR1-05：进编辑器保留宽窗偏好，窄窗先收抽屉，返回不改变选择和磁盘", arguments: [true, false])
    func frameSidebar(_ dock: Bool) throws {
        let dir = try GridFolderFixture.make(subfolders: ["02"], photos: ["aurora.jpg", "IMG_2034.jpg"])
        defer { GridFolderFixture.cleanup(dir) }
        let model = try GridFolderFixture.model(dir)
        model.sidebarLayoutChanged(windowWidth: 1500)
        model.sidebar.userWantsVisible = dock
        model.selectAllInGrid()
        let original = model.grid
        let snapshot = try FV.tree(dir)
        model.requestFrames(model.selectedItems)
        let request = try #require(model.frameRequest)
        request.session.step = .editing
        #expect(model.sidebarPresentation.docked == dock)
        #expect(!model.canSwitchView && !model.pressBackMouseButton() && !model.goEnclosingByGesture())
        #expect(model.floatingBarOverlayOpen)
        model.sidebarLayoutChanged(windowWidth: 720)
        model.toggleSidebar()
        #expect(model.sidebarPresentation.overlay)
        model.visitSidebarFolder(dir)
        #expect(!model.sidebarShown && model.frameRequest === request)
        model.toggleSidebar()
        model.frameBack()
        #expect(!model.sidebarShown && model.frameRequest === request)
        model.sidebarLayoutChanged(windowWidth: 1500)
        model.frameBack()
        #expect(model.frameRequest == nil && model.sidebarPresentation.docked == dock)
        #expect(model.grid == original && model.isGrid)
        #expect(try FV.tree(dir) == snapshot)
    }

    @Test("FR1-08：继续编辑丢弃待切换目标，放弃才打开指定目录，旧确认不会二次切走")
    func frameNavigation() async throws {
        let dir = try GridFolderFixture.make(subfolders: ["1", "2"], photos: ["aurora.jpg"])
        defer { GridFolderFixture.cleanup(dir) }
        let model = try GridFolderFixture.model(dir)
        let snapshot = try FV.tree(dir)
        let first = model.subfolders[0].url, second = model.subfolders[1].url
        let original = model.folderURL
        model.requestFrames(model.items)
        let request = try #require(model.frameRequest)
        request.session.step = .editing
        request.session.design.signature.text = "Lin"
        model.visitSidebarFolder(first)
        #expect(request.pendingExit == .navigate(first, asFolder: true, via: .sidebar))
        model.open(second, asFolder: true)
        #expect(request.pendingExit == .navigate(first, asFolder: true, via: .sidebar))
        #expect(model.folderURL == original && !model.canToggleSidebar)
        request.pendingExit = nil
        #expect(model.frameRequest === request && request.session.design.signature.text == "Lin")
        model.frameBack()
        #expect(request.pendingExit == .back)
        request.pendingExit = nil
        model.visitSidebarFolder(second)
        let action = try #require(request.pendingExit)
        request.pendingExit = nil
        model.finishFrame(request, exit: action)
        model.finishFrame(request, exit: .navigate(first, asFolder: true, via: .other))
        await model.scanTask?.value
        #expect(model.frameRequest == nil && model.folderURL == second)
        #expect(try FV.tree(dir) == snapshot)
    }

    @Test("FR1-08：选帧和写入时禁止切目录，未改动直接切换")
    func frameNavigationGuard() async throws {
        let dir = try GridFolderFixture.make(subfolders: ["02"], photos: ["aurora.jpg"])
        defer { GridFolderFixture.cleanup(dir) }
        let model = try GridFolderFixture.model(dir)
        let target = model.subfolders[0].url
        model.requestFrames(model.items)
        let request = try #require(model.frameRequest)
        for step in [FrameSession.Step.preparing, .video, .consent, .confirm, .checking, .writing, .report] {
            request.session.step = step
            model.open(target, asFolder: true)
            #expect(model.frameRequest === request && request.pendingExit == nil)
            #expect(!model.canToggleSidebar && !model.canOpenFromOutside)
        }
        request.session.step = .editing
        model.open(target, asFolder: true)
        await model.scanTask?.value
        #expect(model.frameRequest == nil && model.folderURL == target)
    }

    @Test("VA4-20：右键未选视频不改多选、焦点与锚点，加框只处理命中的视频")
    func temporaryVideo() throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "river.mp4"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try T5.model(dir)
        model.setViewMode(.grid)
        model.deselectAllInGrid()
        for item in model.items where item.kind == .image {
            model.gridClick(item.url, command: true, shift: false)
        }
        let prior = model.grid
        #expect(prior.selection.count == 2)
        let priorIndex = model.currentIndex
        let video = try #require(model.items.first { $0.kind == .video })
        let menu = try #require(model.withGridMenuTarget(video) { model.fileMenu(.gridItem) })
        #expect(menu.first { $0.action == .addFrame }?.title == String(localized: "选帧加框"))
        #expect(model.grid == prior)
        #expect(model.currentIndex == priorIndex)
        #expect(model.frameRequest == nil)
        model.performGridContextAction(.addFrame, target: video, selection: prior.selection)
        #expect(model.frameRequest?.items == [video])
        #expect(model.grid == prior)
    }

    @Test("混选按可见顺序加框，过期菜单不指向其他项目，空选与只有动图不提供加框")
    func batch() throws {
        let dir = try MetaFixtures.copy(["aurora.jpg", "river.mp4", "gears.gif"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = try T5.model(dir)
        model.setViewMode(.grid)
        model.deselectAllInGrid()
        #expect(model.frameActionTitle == nil)
        let gif = try #require(model.items.first { $0.format == .gif })
        model.gridClick(gif.url, command: false, shift: false)
        #expect(!model.fileMenu(.gridItem).contains { $0.action == .addFrame })
        let old = model.grid.selection
        model.selectAllInGrid()
        model.performGridContextAction(.addFrame, target: gif, selection: old)
        #expect(model.frameRequest == nil)
        #expect(model.frameActionTitle == String(localized: "加相框"))
        model.perform(.addFrame)
        #expect(model.frameRequest?.items == model.items)
    }

    @Test("FR6：两目录与五项媒体混选，目录只作逐项跳过记录，确认和结果数量一致")
    func folderSkips() async throws {
        let dir = try GridFolderFixture.make(subfolders: ["1 初选", "2 精修"],
            photos: ["aurora.jpg", "gears.gif", "mountains.svg", "broken.jpg", "river.mp4"])
        defer { GridFolderFixture.cleanup(dir) }
        let model = try GridFolderFixture.model(dir)
        model.selectAllInGrid()
        for folder in model.subfolders { model.gridClick(folder.url, command: true, shift: false) }
        let original = model.grid
        model.perform(.addFrame)
        let request = try #require(model.frameRequest)
        #expect(request.items.count == 5)
        #expect(request.skippedFolders.map(\.name) == ["1 初选", "2 精修"])
        #expect(request.skippedFolders.allSatisfy { !$0.reason.isEmpty })
        let editor = FrameSession(memory: FrameMemory(directory: nil))
        editor.start(request.items, skippedFolders: request.skippedFolders)
        try #require(await T5.waitFor { editor.step == .video })
        let video = try #require(editor.pending.first)
        let still = try await FrameGrabber.grab(video.url, at: .zero)
        editor.prepare(still)
        try #require(await T5.waitFor { editor.step == .editing })
        #expect(editor.sources.map { $0.item.name }.sorted() == ["aurora.jpg", "river.mp4"])
        editor.checkBatch()
        try #require(await T5.waitFor { editor.step == .confirm })
        #expect(editor.skippedCount == 5)
        #expect(editor.skippedFolders == request.skippedFolders)
        #expect(editor.skipped.values.allSatisfy { !$0.isEmpty })
        let output = dir.appendingPathComponent("output")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        editor.write(in: output)
        try #require(await T5.waitFor { editor.step == .report })
        #expect(editor.saved.count == 2)
        #expect(editor.saved.count + editor.skippedCount == original.selection.count)
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path).count == 2)
        #expect(model.grid == original)
    }

    @Test("FR1、FR6：只选目录无相框入口，临时命中照片不借用勾选的目录，全不支持直达结果")
    func folderOnlyAndSingleTarget() async throws {
        let dir = try GridFolderFixture.make(subfolders: ["初选"], photos: ["aurora.jpg", "gears.gif", "mountains.svg"])
        defer { GridFolderFixture.cleanup(dir) }
        let model = try GridFolderFixture.model(dir)
        let folder = try #require(model.subfolders.first)
        model.gridClick(folder.url, command: false, shift: false)
        let original = model.grid
        #expect(model.frameActionTitle == nil)
        model.perform(.addFrame)
        #expect(model.frameRequest == nil)
        let target = try #require(model.items.first { $0.name == "aurora.jpg" })
        model.performGridContextAction(.addFrame, target: target, selection: original.selection)
        let request = try #require(model.frameRequest)
        #expect(request.items == [target] && request.skippedFolders.isEmpty)
        #expect(model.grid == original)
        let editor = FrameSession(memory: FrameMemory(directory: nil))
        editor.start(model.items.filter { $0 != target }, skippedFolders: [FrameFolderSkip(id: folder.url)])
        try #require(await T5.waitFor { editor.step == .report })
        #expect(editor.current == nil && editor.skippedCount == 3 && editor.saved.isEmpty)
    }
}

extension FrameCompositionTests {
    /// 现场生成不同像素的配对照片及预览图，确认输出来自目标文件。
    private func jpeg(width: Int, height: Int) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height,
                                             bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.18, green: 0.64, blue: 0.6, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try FrameGrabber.jpegData(#require(context.makeImage()), stamp: nil)
    }

    @MainActor
    @Test("FR6-02：配对取 JPEG，实况只取照片，明确标注后各导出一张，原片和另一半保持原样")
    func pairedAndLiveSources() async throws {
        let folder = try MetaFixtures.copy([])
        let output = try MetaFixtures.copy([])
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: output)
        }
        try jpeg(width: 800, height: 600).write(to: folder.appendingPathComponent("A.JPG"))
        try jpeg(width: 1024, height: 768).write(to: folder.appendingPathComponent("A.ARW"))
        try jpeg(width: 540, height: 960).write(to: folder.appendingPathComponent("B.JPG"))
        try FileManager.default.copyItem(at: MetaFixtures.sample.appendingPathComponent("IMG_2036.mov"),
                                         to: folder.appendingPathComponent("B.MOV"))
        let original = try T5.snapshot(folder)
        let model = try pairModel(folder, reader: PairTestReader([:]), grid: true)
        model.selectAllInGrid()
        model.perform(.addFrame)
        let request = try #require(model.frameRequest)
        let session = FrameSession(memory: FrameMemory(directory: nil))
        session.start(request.items, viewer: model)
        try #require(await T5.waitFor { session.step == .editing })
        #expect(session.sources.map(\.name) == ["A.JPG", "B.JPG"])
        let pair = try #require(session.sources.first)
        let live = try #require(session.sources.last)
        let format = "JPEG"
        #expect(session.sourceDescription(pair) == String(localized: "配对 · 使用 \(format)"))
        #expect(session.sourceDescription(live) == String(localized: "实况 · 仅静态照片"))
        #expect(pair.size == CGSize(width: 800, height: 600))
        #expect(live.size == CGSize(width: 540, height: 960))
        #expect(live.still == nil)
        session.checkBatch()
        try #require(await T5.waitFor { session.step == .confirm })
        session.write(in: output)
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.saved.count == 2 && session.skippedCount == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path).count == 2)
        for source in [pair, live] {
            let url = try #require(session.saved[source.id])
            let file = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(file, 0, nil))
            #expect(CGSize(width: image.width, height: image.height) == FrameComposition(size: source.size, design: session.design).canvas.size)
        }
        #expect(try T5.snapshot(folder) == original)
    }

    @MainActor
    @Test("FR1-06：临时查看 RAW 后旋转，再加框明确采用 RAW 与原始方向，返回仍在临时转向")
    func rotatedRawPeek() async throws {
        let folder = try MetaFixtures.copy([])
        defer { try? FileManager.default.removeItem(at: folder) }
        try jpeg(width: 800, height: 600).write(to: folder.appendingPathComponent("A.JPG"))
        // 延用配对测试的替身，按 RAW 的扩展名走配对和临时查看，文件本身可由系统直接解码。
        try jpeg(width: 1200, height: 800).write(to: folder.appendingPathComponent("A.ARW"))
        let model = try pairModel(folder, reader: PairTestReader(["A.JPG": pcCam, "A.ARW": pcCam]))
        try #require(await T5.waitFor { model.displayedItem?.name == "A.JPG" && model.displayed != nil })
        model.perform(.peekOther)
        try #require(await T5.waitFor { model.displayedItem?.name == "A.ARW" && !model.peekLoading })
        model.rotate(1)
        model.perform(.addFrame)
        let request = try #require(model.frameRequest)
        let session = request.session
        session.start(request.items, viewer: model)
        try #require(await T5.waitFor { session.step == .editing })
        let source = try #require(session.current)
        #expect(source.name == "A.ARW")
        #expect(source.size == CGSize(width: 1200, height: 800))
        let format = "RAW"
        #expect(session.sourceDescription(source) == String(localized: "配对 · 使用 \(format)") + " · " + String(localized: "原始方向"))
        model.frameBack()
        #expect(model.frameRequest == nil && model.peekingOther && model.stageRotation == 1)
        #expect(model.stageItem == source.item && model.current?.name == "A.JPG")
    }

    @MainActor
    @Test("FR6-03：内嵌预览逐项同意，忽略迟到回调，拒绝项不写盘，成品使用完整预览尺寸")
    func embeddedPreviewConsent() async throws {
        let folder = try MetaFixtures.copy([])
        let output = try MetaFixtures.copy([])
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: output)
        }
        let pad = Data(repeating: 0x42, count: 4096)
        let tiny = try jpeg(width: 160, height: 120)
        let large = try jpeg(width: 1200, height: 800)
        let raw = pad + tiny + pad + large + pad
        try raw.write(to: folder.appendingPathComponent("A.x3f"))
        try raw.write(to: folder.appendingPathComponent("B.x3f"))
        try (pad + tiny + pad).write(to: folder.appendingPathComponent("C.x3f"))
        let original = try T5.snapshot(folder)
        let items = try FolderScanner.scan(folder: folder).sorted { $0.name < $1.name }
        try #require(items.count == 3)
        let session = FrameSession(memory: FrameMemory(directory: nil))
        session.start(items)
        try #require(await T5.waitFor { session.step == .consent })
        let source = try #require(session.previewOnly)
        #expect(source.id == items[0].url && source.embedded)
        #expect(source.size == CGSize(width: 1200, height: 800))
        #expect(source.thumbnail.image.width <= 240 && session.sources.isEmpty)
        session.resolvePreview(source.id, use: true)
        session.resolvePreview(source.id, use: true)
        try #require(await T5.waitFor { session.step == .consent })
        #expect(session.previewOnly?.id == items[1].url)
        session.resolvePreview(source.id, use: false)
        session.checkBatch()
        #expect(session.step == .consent && session.sources.count == 1 && session.skipped.isEmpty)
        session.resolvePreview(items[1].url, use: false)
        try #require(await T5.waitFor { session.step == .editing })
        #expect(session.skipped[items[1].url] == String(localized: "未使用相机预览图"))
        #expect(session.skipped[items[2].url] != nil && session.previewOnly == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        session.checkBatch()
        try #require(await T5.waitFor { session.step == .confirm })
        session.png = true
        session.write(in: output)
        try #require(await T5.waitFor { session.step == .report })
        let url = try #require(session.saved[source.id])
        #expect(try FileManager.default.contentsOfDirectory(atPath: output.path) == [url.lastPathComponent])
        let file = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(file, 0, nil))
        #expect(CGSize(width: image.width, height: image.height) == FrameComposition(size: source.size, design: session.design).canvas.size)
        #expect(try T5.snapshot(folder) == original)
    }

    /// 一张普通照片，后面几张系统读不了、只有内嵌预览的 RAW
    private func previewOnlyBatch(_ raws: Int) throws -> (folder: URL, items: [MediaItem]) {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        let context = try #require(CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.3, green: 0.5, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        let jpeg = try FrameGrabber.jpegData(#require(context.makeImage()), stamp: nil)
        let pad = Data(repeating: 0, count: 64)
        for i in 0..<raws { try (pad + jpeg + pad).write(to: folder.appendingPathComponent("R\(i).x3f")) }
        let items = try FolderScanner.scan(folder: folder)
        return (folder, items.filter { $0.format == .raw }.sorted { $0.name < $1.name } + items.filter { $0.format != .raw })
    }

    @Test("FR1-11、12：勾了“后面的也这样处理”，这次加框里不再问；下次重新问", arguments: [true, false])
    @MainActor func previewRest(use: Bool) async throws {
        let (folder, items) = try previewOnlyBatch(3)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try T5.snapshot(folder)
        let session = FrameSession(memory: FrameMemory(directory: nil))
        session.start(items)
        try #require(await T5.waitFor { session.step == .consent })
        #expect(session.position == 1 && session.selected.count == 4 && session.hasMoreRaw)
        session.resolvePreview(items[0].url, use: use, rest: true)
        try #require(await T5.waitFor { session.step == .editing })
        // 普通照片不受影响
        #expect(session.sources.map(\.id) == (use ? items.map(\.url) : [items[3].url]))
        #expect(session.skipped.count == (use ? 0 : 3))
        #expect(try T5.snapshot(folder) == original)

        let again = FrameSession(memory: FrameMemory(directory: nil))
        again.start(items)
        try #require(await T5.waitFor { again.step == .consent })
        again.resolvePreview(items[0].url, use: use)
        try #require(await T5.waitFor { again.step == .consent })
        #expect(again.previewOnly?.id == items[1].url && again.position == 2)
        again.resolvePreview(items[1].url, use: use)
        try #require(await T5.waitFor { again.step == .consent && again.position == 3 })
        // 后面只剩普通照片，不再给勾选
        #expect(!again.hasMoreRaw)
        again.stop()
    }

    @Test("FR1-14、15：点了停止先收尾，已导出的保留，结果里没做完的排在最前面")
    @MainActor func stopWriting() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        for i in 0..<2 { try FileManager.default.copyItem(at: folder.appendingPathComponent("aurora.jpg"), to: folder.appendingPathComponent("b\(i).jpg")) }
        let items = try FolderScanner.scan(folder: folder).sorted { $0.name < $1.name }
        let session = FrameSession(memory: FrameMemory(directory: nil))
        session.start(items)
        try #require(await T5.waitFor { session.step == .editing })
        session.checkBatch()
        try #require(await T5.waitFor { session.step == .confirm })
        #expect(!session.stopping && session.working == nil)
        var release = false
        session.write(in: folder) { source, _, _, folder in
            if source.id == items[1].url {
                while !release { try? await Task.sleep(for: .milliseconds(10)) }
            }
            return folder.appendingPathComponent("out-" + source.name)
        }
        try #require(await T5.waitFor { session.working?.id == items[1].url })
        #expect(session.progress == 1)
        session.stop()
        #expect(session.stopping && session.step == .writing)
        release = true
        try #require(await T5.waitFor { session.step == .report })
        #expect(!session.stopping && session.working == nil)
        #expect(session.saved.count == 2 && session.cancelled == [items[2].url])
        let rows = FrameResultList.rows(session, items: items)
        #expect(rows.map(\.name) == [items[2].name, "out-" + items[0].name, "out-" + items[1].name])
        #expect(FrameReportDialog.title(saved: 2, failed: 0) == String(localized: "导出了 \(2) 项"))
        #expect(FrameReportDialog.title(saved: 3, failed: 1) == String(localized: "导出了 \(3) 项，\(1) 项没成功"))
        #expect(FrameReportDialog.title(saved: 0, failed: 0) == String(localized: "没有导出副本"))
    }

    @Test("VA5-86：确认框和出错提示开着时，Esc 先关它，不退出加框")
    @MainActor func escapeClosesDialog() {
        let request = FrameSessionRequest(items: [], skippedFolders: [], resumeVideo: nil)
        #expect(!request.dismissDialog())
        request.pendingExit = .back
        request.session.notice = "t"
        #expect(request.dismissDialog() && request.pendingExit == nil && request.session.notice != nil)
        #expect(request.dismissDialog() && request.session.notice == nil)
    }

    @Test("SG2-02：六款署名允许正常混排回退，缺字方框在预检和写入前均拦截")
    func signatureFontFallback() async throws {
        let dir = try MetaFixtures.copy(["aurora.jpg"])
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = try #require(FolderScanner.scan(folder: dir).first)
        let source = try await FrameSource.load(item)
        for effect in FrameDesign.effects.indices {
            let mixed = FrameSignature(text: "林 e\u{301} かな 한 㐀", effect: effect)
            try await source.preflight(FrameDesign(style: 0, signature: mixed))
            // 未分配的 U+0378 夹在能显示的姓名中，其余文字会让整行边界仍然有效。
            let missing = FrameSignature(text: "林\u{0378}Jane", effect: effect)
            let design = FrameDesign(style: 0, signature: missing)
            await #expect(throws: FrameProblem.missing) { try await source.preflight(design) }
        }
        let unsupported = FrameDesign(style: 0, signature: FrameSignature(text: "林\u{10FFFE}Jane"))
        await #expect(throws: FrameProblem.missing) {
            try await source.export(design: unsupported, png: true, folder: dir)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == [item.url.lastPathComponent])
    }
}
