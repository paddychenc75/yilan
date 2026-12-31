import AVFoundation
import Foundation
import IOKit.pwr_mgt
import Testing
@testable import Yilan

/// 测试自己建的小容量磁盘映像，挂在临时目录里，用完推出并删掉。推出后挂载目录跟着消失，和拔盘一样
nonisolated final class TestVolume: @unchecked Sendable {
    let root: URL
    let url: URL
    private var device: String?

    init(size: String, format: String = "HFS+") throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("yilan-volume-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let name = "YILAN" + String(UUID().uuidString.prefix(5))
        url = root.appendingPathComponent(name)
        let image = root.appendingPathComponent("disk.dmg")
        try #require(try Self.run(["create", "-size", size, "-fs", format, "-volname", name, image.path]).0 == 0)
        let attached = try Self.run(["attach", "-nobrowse", "-mountroot", root.path, image.path])
        try #require(attached.0 == 0)
        device = attached.1.split(separator: "\n").first?.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init)
        try #require(FileManager.default.fileExists(atPath: url.path))
    }

    /// 直接断开，不等正在写的文件
    func pull() {
        guard let device else { return }
        self.device = nil
        _ = try? Self.run(["detach", device, "-force"])
    }

    func close() {
        pull()
        try? FileManager.default.removeItem(at: root)
    }

    func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).filter { ![".fseventsd", ".Trashes", ".DS_Store"].contains($0) && !$0.hasPrefix(".HFS+") && !$0.hasPrefix(".journal") }
    }

    private static func run(_ args: [String]) throws -> (Int32, String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, text)
    }
}

@MainActor
@Suite("EX2、EX5：原片安全，目标盘断开和写满", .serialized)
struct ExportSafetyTests {
    /// 内容、修改时间，加上访达标签等附加信息
    private func snapshot(_ folder: URL) throws -> [String: String] {
        var result = try T5.snapshot(folder)
        for name in result.keys {
            let path = folder.appendingPathComponent(name).path
            let size = listxattr(path, nil, 0, 0)
            var names = [CChar](repeating: 0, count: max(size, 1))
            listxattr(path, &names, size, 0)
            for key in names.split(separator: 0).map({ String(decoding: $0.map(UInt8.init(bitPattern:)), as: UTF8.self) }).sorted() {
                var data = [UInt8](repeating: 0, count: max(0, getxattr(path, key, nil, 0, 0, 0)))
                getxattr(path, key, &data, data.count, 0, 0)
                result[name]! += "|\(key)=\(data)"
            }
        }
        return result
    }

    /// 五类都有：原图、配对的 RAW、星级小文件、签名图、同名旧成品
    private func material() throws -> URL {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"])
        let files = FileManager.default
        try files.copyItem(at: MetaFixtures.sample.appendingPathComponent("aurora.jpg"), to: folder.appendingPathComponent("aurora.ARW"))
        try Data("<x:xmpmeta xmlns:x='adobe:ns:meta/'/>".utf8).write(to: folder.appendingPathComponent("aurora.xmp"))
        let mark = try #require(CGContext(data: nil, width: 200, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        mark.fill(CGRect(x: 20, y: 20, width: 120, height: 30))
        try FrameComposition.png(try #require(mark.makeImage())).write(to: folder.appendingPathComponent("签名.png"))
        for name in ["aurora", "IMG_2034", "IMG_2052"] {
            try Data("旧成品 \(name)".utf8).write(to: folder.appendingPathComponent(name + " " + String(localized: "相框") + ".jpg"))
        }
        try Data("旧短片".utf8).write(to: folder.appendingPathComponent("old.mp4"))
        for (i, name) in try files.contentsOfDirectory(atPath: folder.path).enumerated() {
            let path = folder.appendingPathComponent(name).path
            try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000 + Double(i))], ofItemAtPath: path)
        }
        try (folder.appendingPathComponent("aurora.jpg") as NSURL).setResourceValue(["红色"], forKey: .tagNamesKey)
        return folder
    }

    private func photos(_ folder: URL) throws -> [MediaItem] {
        try FolderScanner.scan(folder: folder).filter { ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"].contains($0.name) }
    }

    private func session(_ items: [MediaItem]) async throws -> FrameSession {
        let session = FrameSession(memory: FrameMemory(directory: nil))
        session.start(items)
        try #require(await T5.waitFor { session.step == .editing })
        return session
    }

    private func confirm(_ session: FrameSession) async throws {
        session.checkBatch()
        try #require(await T5.waitFor { session.step == .confirm })
        try #require(session.problems.isEmpty)
    }

    @Test("EX2：相框预览、停止、导出、失败重试后，原图、配对、星级小文件、签名、同名旧文件的内容、时间和标签都没变")
    func framesKeepOriginals() async throws {
        let folder = try material()
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try snapshot(folder)
        #expect(before.count == 10 && before["aurora.jpg"]?.contains("_kMDItemUserTags") == true)
        func check(_ step: String) throws {
            let now = try snapshot(folder)
            for (name, value) in before { #expect(now[name] == value, "\(step)：\(name)") }
        }
        let session = try await session(try photos(folder))
        session.importSignature(folder.appendingPathComponent("签名.png"))
        try #require(await T5.waitFor { !session.importing })
        try #require(session.design.signature.png != nil && session.notice == nil)
        for source in session.sources {
            let decoded = try await source.decode(limit: 1200)
            _ = try await source.compose(decoded, design: session.design, limit: 1200)
        }
        try check("预览")
        try await confirm(session)
        session.write(in: folder)
        session.stop()
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.saved.isEmpty && session.cancelled.count == 3)
        try check("停止")
        #expect(try snapshot(folder).count == before.count)
        var count = 0
        session.write(in: folder) { source, design, png, destination in
            count += 1
            if count > 1 { throw FrameGrabber.Failure.write(.diskFull) }
            return try await source.export(design: design, png: png, folder: destination)
        }
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.saved.count == 1 && session.failed.count == 2)
        try check("写到一半失败")
        session.write(in: folder)
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.saved.count == 3 && session.failed.isEmpty)
        try check("重试")
        #expect(try snapshot(folder).count == before.count + 3)
    }

    private func movie(_ folder: URL) throws -> (BrowserModel, MovieSession) {
        let m = try T5.model(folder)
        m.setViewMode(.grid, remember: false)
        m.openMovie()
        let session = try #require(m.movieRequest)
        session.muted = true
        session.height = 720
        session.interval = 2
        return (m, session)
    }

    @Test("EX2：短片预览、取消、同名失败、重试后，同样五类文件都没变")
    func movieKeepsOriginals() async throws {
        let folder = try material()
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try snapshot(folder)
        let (m, session) = try movie(folder)
        defer { m.closeMovie(session) }
        for time in [0.0, 2.5] {
            session.seek(to: time)
            try #require(await T5.waitFor { session.image != nil })
        }
        #expect(try snapshot(folder) == before)
        let url = folder.appendingPathComponent("new.mp4")
        session.write(to: url)
        try #require(await T5.waitFor { session.progress > 0.02 })
        session.cancelWriting()
        try #require(await T5.waitFor { !session.writing })
        #expect(session.phase == .editing)
        #expect(try snapshot(folder) == before)
        session.write(to: folder.appendingPathComponent("old.mp4"))
        try #require(await T5.waitFor { !session.writing })
        guard case .failed = session.phase else { Issue.record("同名应报失败"); return }
        #expect(try snapshot(folder) == before)
        session.backToEditing()
        session.write(to: url)
        try #require(await T5.waitFor { !session.writing })
        #expect(session.phase == .saved(url))
        var now = try snapshot(folder)
        #expect(now.removeValue(forKey: "new.mp4") != nil && now == before)
        #expect(!(try FileManager.default.contentsOfDirectory(atPath: folder.path)).contains { $0.hasPrefix(".yilan") })
    }

    // MARK: 真的写满、真的断开

    @Test("EX5：盘真的写满，相框报空间不足、不留半截文件，换位置接着导剩下的")
    func framesDiskFull() async throws {
        let folder = try material()
        let volume = try TestVolume(size: "4m")
        defer { volume.close(); try? FileManager.default.removeItem(at: folder) }
        // 留一点点空间，一张成品都放不下
        let filler = volume.url.appendingPathComponent("filler")
        let free = try #require(try FileManager.default.attributesOfFileSystem(forPath: volume.url.path)[.systemFreeSize] as? Int)
        try Data(count: max(0, free - 60_000)).write(to: filler)
        let names = try volume.names()
        let session = try await session(try photos(folder))
        try await confirm(session)
        session.write(in: volume.url)
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.destinationFull && session.saved.isEmpty && session.failed.count == 3)
        #expect(session.failed.values.allSatisfy { $0 == String(localized: "frame.export.diskFull") })
        #expect(try volume.names().sorted() == names.sorted())
        let other = folder.appendingPathComponent("换个位置")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        session.write(in: other)
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.saved.count == 3 && session.failed.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.path).count == 3)
    }

    @Test("EX5：相框导到一半盘断开，写明失败，已存的不重做，换位置接着导剩下的")
    func framesDiskPulled() async throws {
        let folder = try material()
        let volume = try TestVolume(size: "60m")
        defer { volume.close(); try? FileManager.default.removeItem(at: folder) }
        let session = try await session(try photos(folder))
        try await confirm(session)
        var count = 0
        session.write(in: volume.url) { source, design, png, destination in
            count += 1
            if count == 2 { volume.pull() }
            return try await source.export(design: design, png: png, folder: destination)
        }
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.saved.count == 1 && session.failed.count == 2)
        #expect(session.failed.values.allSatisfy { $0 == BrowserModel.folderVanishedText })
        #expect(!FileManager.default.fileExists(atPath: volume.url.path))
        let other = folder.appendingPathComponent("换个位置")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        session.write(in: other)
        try #require(await T5.waitFor { session.step == .report })
        #expect(session.saved.count == 3 && session.failed.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.path).count == 2)
    }

    @Test("VX1-02：导到一半照片所在的盘断开，接好后重试或返回编辑再导，照片一张不少", arguments: [true, false])
    func photosDiskPulled(_ retry: Bool) async throws {
        let names = ["aurora.jpg", "IMG_2034.jpg", "IMG_2052.jpg"]
        let folder = try MetaFixtures.copy([]), photos = try MetaFixtures.copy(names)
        // 真推出磁盘映像要好几秒，短片早做完了。把整个文件夹挪开，对读照片来说和断开一样，而且当场生效
        let away = photos.deletingLastPathComponent().appendingPathComponent(photos.lastPathComponent + "-断开")
        defer { for url in [folder, photos, away] { try? FileManager.default.removeItem(at: url) } }
        let (m, session) = try movie(photos)
        defer { m.closeMovie(session) }
        // 断开前要还没读到后面的照片：做长一点
        session.interval = 10
        session.height = 1440
        let url = folder.appendingPathComponent("a.mp4")
        session.write(to: url)
        try #require(await T5.waitFor { session.progress > 0.02 })
        try FileManager.default.moveItem(at: photos, to: away)
        for _ in 0..<20 where session.writing { _ = await T5.waitFor { !session.writing } }
        guard case .failed = session.phase else { Issue.record("应报失败：\(session.phase)，跳过 \(session.unreadable.count)"); return }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        try #require(!session.unreadable.isEmpty)
        try FileManager.default.moveItem(at: away, to: photos)
        session.interval = 2
        session.height = 720
        if !retry {
            session.backToEditing()
            #expect(session.photos.count == 3 && session.exportNote == nil)
        }
        session.write(to: url)
        try #require(await T5.waitFor { !session.writing })
        #expect(session.phase == .saved(url) && session.photos.map(\.item.name).sorted() == names.sorted() && session.exportNote == nil)
        let seconds = try await AVURLAsset(url: url).load(.duration).seconds
        #expect(abs(seconds - 6) < 0.1)
    }

    /// 这个程序现在有没有不让 Mac 自动睡眠
    private func staysAwake() -> Bool {
        var table: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&table) == kIOReturnSuccess,
              let all = table?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
        return (all[NSNumber(value: getpid())] ?? []).contains { ($0[kIOPMAssertionNameKey] as? String)?.contains("Exporting movie") == true }
    }

    @Test("导出从试开照片起就不让 Mac 自动睡眠，做完、取消、失败都放开")
    func awakeWhileExporting() async throws {
        let folder = try MetaFixtures.copy(["aurora.jpg", "IMG_2034.jpg"])
        defer { try? FileManager.default.removeItem(at: folder) }
        let (m, session) = try movie(folder)
        defer { m.closeMovie(session) }
        #expect(!staysAwake())
        for way in 0..<3 {
            session.write(to: folder.appendingPathComponent("a.mp4"))
            // 还没让出主线程，照片一张都没查
            #expect(staysAwake() && session.progress == 0)
            if way == 1 { session.cancelWriting() }
            try #require(await T5.waitFor { !session.writing })
            #expect(await T5.waitFor { !staysAwake() }, "\(way)")
            // 第一次做完、第二次取消、第三次同名失败
            if way == 0 { try FileManager.default.removeItem(at: folder.appendingPathComponent("a.mp4")) }
            if way == 1 { try Data("旧".utf8).write(to: folder.appendingPathComponent("a.mp4")) }
        }
        guard case .failed = session.phase else { Issue.record("同名应报失败"); return }
    }

    @Test("EX5：短片导到一半盘写满或断开，写明失败、不留半截文件，换位置能重新导出", arguments: [true, false])
    func movieDisk(_ full: Bool) async throws {
        let folder = try material()
        let volume = try TestVolume(size: full ? "4m" : "60m")
        defer { volume.close(); try? FileManager.default.removeItem(at: folder) }
        let filler = volume.url.appendingPathComponent("filler")
        if full {
            let free = try #require(try FileManager.default.attributesOfFileSystem(forPath: volume.url.path)[.systemFreeSize] as? Int)
            try Data(count: max(0, free - 100_000)).write(to: filler)
        }
        let names = try volume.names().sorted()
        let (m, session) = try movie(folder)
        defer { m.closeMovie(session) }
        // 断开前要还没导完：做长一点
        if !full { session.interval = 10; session.height = 2160 }
        session.write(to: volume.url.appendingPathComponent("a.mp4"))
        if !full {
            try #require(await T5.waitFor { session.progress > 0.05 })
            volume.pull()
        }
        for _ in 0..<20 where session.writing { _ = await T5.waitFor { !session.writing } }
        guard case .failed(let reason) = session.phase else { Issue.record("应报失败：\(session.phase)"); return }
        print(full ? "写满" : "断盘", "时短片写的原因：", reason)
        #expect(full ? !reason.isEmpty : reason == BrowserModel.folderVanishedText)
        if full { #expect(try volume.names().sorted() == names) } else { #expect(!FileManager.default.fileExists(atPath: volume.url.path)) }
        session.backToEditing()
        session.interval = 2
        session.height = 720
        let url = folder.appendingPathComponent("b.mp4")
        session.write(to: url)
        try #require(await T5.waitFor { !session.writing })
        #expect(session.phase == .saved(url))
        #expect(try await AVURLAsset(url: url).load(.isPlayable))
    }
}
