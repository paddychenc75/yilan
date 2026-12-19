import AppKit
import Foundation
import Testing
@testable import Yilan

// v0.8 第六部分（技术方案 8.1）：列出的子文件夹：隐藏、包、符号链接、替身、“.”开头都不要；顺序 1、2、10、a、B；不读子文件夹里面；只有子文件夹 / 什么都没有（FT25、FT27）。甲

@Suite("打开文件夹时顺带列出子文件夹（GF-01 至 GF-06、GF-70、GF-71、GF-100 至 GF-102）")
@MainActor
struct FolderScannerSubfoldersTests {
    @Test("隐藏的、包、符号链接、替身、“.”开头的不列；按访达的顺序 1、2、10、a、B；照片照常")
    func filtersAndOrder() throws {
        let folder = try GridFolderFixture.make(subfolders: ["B", "10", "a", "2", "1"], photos: ["aurora.jpg"])
        defer { GridFolderFixture.cleanup(folder) }
        let fm = FileManager.default
        try fm.createDirectory(at: folder.appendingPathComponent(".cache"), withIntermediateDirectories: true)
        try fm.createDirectory(at: folder.appendingPathComponent("Tool.app"), withIntermediateDirectories: true)
        let hidden = folder.appendingPathComponent("系统藏起来的", isDirectory: true)
        try fm.createDirectory(at: hidden, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isHidden = true
        var h = hidden
        try h.setResourceValues(values)
        try fm.createSymbolicLink(at: folder.appendingPathComponent("链接"), withDestinationURL: folder.appendingPathComponent("1"))
        let alias = try folder.appendingPathComponent("2").bookmarkData(options: .suitableForBookmarkFile)
        try URL.writeBookmarkData(alias, to: folder.appendingPathComponent("替身"))
        let result = try FolderScanner.open(folder)
        #expect(result.subfolders.map(\.name) == ["1", "2", "10", "a", "B"])
        #expect(result.items.map(\.name) == ["aurora.jpg"])
        #expect(result.subfolders.allSatisfy { $0.fileID != nil })
    }

    @Test("没有读权限的子文件夹照样列出（GF-03）；不往子文件夹里面读，孙文件夹不列（GF-01、GF-04）")
    func noReadInside() throws {
        let folder = try GridFolderFixture.make(subfolders: ["锁着的", "开着的"], photos: [])
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("锁着的").path)
            GridFolderFixture.cleanup(folder)
        }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("开着的/孙"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.appendingPathComponent("锁着的").path)
        let result = try FolderScanner.open(folder)
        #expect(Set(result.subfolders.map(\.name)) == ["锁着的", "开着的"])
        #expect(result.items.isEmpty)
    }

    @Test("只有子文件夹：没有照片、有格子；什么都没有：两样都空（GF-65、GF-70）")
    func onlyOrNothing() throws {
        let only = try GridFolderFixture.make(subfolders: ["1"], photos: [])
        defer { GridFolderFixture.cleanup(only) }
        let r = try FolderScanner.open(only)
        #expect(r.items.isEmpty && r.subfolders.count == 1)
        let empty = try GridFolderFixture.make(subfolders: [], photos: [])
        defer { GridFolderFixture.cleanup(empty) }
        let e = try FolderScanner.open(empty)
        #expect(e.items.isEmpty && e.subfolders.isEmpty)
    }

    @Test("同步：新建的格子排进去不选中；改名的跟着改、仍然选中；删掉的从选中里去掉（GF-100、GF-101）")
    func syncFollowsChanges() async throws {
        let folder = try GridFolderFixture.make(subfolders: ["1", "2"], photos: ["aurora.jpg"])
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        m.gridClick(m.subfolders[1].url, command: false, shift: false)
        let fm = FileManager.default
        try fm.moveItem(at: folder.appendingPathComponent("2"), to: folder.appendingPathComponent("20 改名"))
        try fm.createDirectory(at: folder.appendingPathComponent("10"), withIntermediateDirectories: true)
        let scanned = try #require(FolderScanner.scanForSyncForTests(folder))
        m.syncSubfolders(scanned)
        #expect(m.subfolders.map(\.name) == ["1", "10", "20 改名"])
        #expect(m.grid.selection == [m.subfolders[2].url])
        try fm.removeItem(at: folder.appendingPathComponent("20 改名"))
        m.syncSubfolders(try #require(FolderScanner.scanForSyncForTests(folder)))
        #expect(m.grid.selection.isEmpty)
        #expect(m.subfolders.map(\.name) == ["1", "10"])
    }

    @Test("只有子文件夹，最后一个也被删了：换成空文件夹卡片；有照片进来画廊恢复能用（GF-69、GF-104）")
    func lastFolderGone() throws {
        let folder = try GridFolderFixture.make(subfolders: ["1"], photos: [])
        defer { GridFolderFixture.cleanup(folder) }
        let m = try GridFolderFixture.model(folder)
        #expect(m.galleryUnavailable && !m.showsEmptyFolderCard)
        m.syncSubfolders([])
        #expect(m.showsEmptyFolderCard && !m.galleryUnavailable)
    }
}

extension FolderScanner {
    /// 测试用：照同步那样重新列一次子文件夹
    static func scanForSyncForTests(_ folder: URL) -> [Subfolder]? {
        (try? scanFolder(folder))?.subfolders
    }
}
