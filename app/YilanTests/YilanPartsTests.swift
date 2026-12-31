import AppKit
import SwiftUI
import Testing
@testable import Yilan

@MainActor
@Suite("第三批组件的尺寸和状态（VA5-91 至 VA5-97）")
struct YilanPartsTests {
    private func size(_ view: some View) -> CGSize { NSHostingView(rootView: view).fittingSize }

    @Test("VA5-97 横线粗 1，竖线 1 × 16，浮在照片上的 24%，提高对比度 38%")
    func divider() {
        #expect(size(YilanDivider(axis: .vertical)) == CGSize(width: 1, height: 16))
        #expect(size(YilanDivider().frame(width: 100)).height == 1)
        #expect(NSColor(YilanColor.divider).alphaComponent == 0.12)
        #expect(NSColor(YilanColor.dividerOverPhoto).alphaComponent == 0.24)
        #expect(NSColor(YilanColor.dividerHighContrast).alphaComponent == 0.38)
    }

    @Test("VA5-93 胶囊高 26，前面有没有图形、选没选中都不改高度，选中和变淡不改宽度")
    func chips() {
        func chip(_ mark: FilterChip.Mark = .none, selected: Bool = false, dimmed: Bool = false, enabled: Bool = true, exclusive: Bool = false) -> CGSize {
            size(FilterChip(title: Text(verbatim: "旅行"), mark: mark, count: "36", selected: selected, enabled: enabled,
                            dimmed: dimmed, exclusive: exclusive) {})
        }
        let plain = chip()
        #expect(plain.height == 26)
        #expect(chip(selected: true) == plain && chip(dimmed: true) == plain && chip(enabled: false) == plain)
        #expect(chip(selected: true, exclusive: true) == plain)
        #expect(chip(.dot(.orange)).width == plain.width + 16 && chip(.ring) == chip(.dot(.orange)))
        #expect(Look.disabledOpacity == 0.46)
    }

    @Test("VA5-94 标签高 16 和 20，定宽的上下对齐；文字链接高 24，底往外多 6")
    func tags() {
        #expect(size(YilanTag(text: "RAW")).height == 16)
        #expect(size(YilanTag(text: "v0.9.0", size: .large)).height == 20)
        #expect(size(YilanTag(text: "JPEG", width: 40)) == size(YilanTag(text: "MOV", width: 40)))
        #expect(size(SettingsNewTag()).height == 16)
        #expect(size(PreviewTag(text: "预览", fill: 0.28, stroke: true)) == size(PreviewTag(text: "预览")))
        let text = size(Text(verbatim: "清除筛选").font(.system(size: 12, weight: .medium)))
        let link = size(YilanLinkButton("清除筛选") {})
        #expect(link.height == 24 && abs(link.width - text.width) <= 1)
    }

    @Test("VA5-95 播放键直径 36，播放、暂停、白底都一样大")
    func play() {
        for playing in [true, false] {
            for quiet in [true, false] {
                #expect(size(YilanPlayButton(playing: playing, label: "播放", quiet: quiet) {}) == CGSize(width: 36, height: 36))
            }
        }
    }

    @Test("VA5-96 一行提示高 16，放不下就折行，读屏时出错的先读“错误”")
    func notes() {
        let note = YilanInlineNote("名字不能空着。", tone: .error)
        #expect(size(note).height == 16)
        #expect(note.spoken == "错误，名字不能空着。" || note.spoken == "Error, 名字不能空着。")
        #expect(YilanInlineNote("磁盘没有接上。", tone: .warning).spoken == "磁盘没有接上。")
        let long = YilanInlineNote(String(repeating: "很长的说明", count: 12), tone: .warning).frame(width: 200)
        #expect(size(long).height > 40)
    }

    @Test("VA5-97 空文件夹的按钮不超过 250，窗口窄时上下排，都放得下")
    func emptyFolder() {
        // 英文的提示一行宽 297；主窗口最窄 640，这里已经比真实的窄得多
        let narrow: CGFloat = T5.ui("中", "英") == "英" ? 300 : 260
        for width: CGFloat in [narrow, 320, 480, 900] {
            for name in ["旅行", String(repeating: "很长的文件夹名", count: 8)] {
                let card = EmptyFolderCard(parentName: name, hasOtherFiles: true, size: CGSize(width: width, height: 600), onBack: {}, onOpen: {})
                #expect(size(card).width <= max(width, 252), "\(width) \(name.count)")
            }
        }
        func height(_ width: CGFloat) -> CGFloat {
            size(EmptyFolderCard(parentName: "旅行", hasOtherFiles: true, size: CGSize(width: width, height: 600), onBack: {}, onOpen: {})).height
        }
        #expect(height(narrow) > height(480))
        #expect(EmptyFolderCard.buttonLimit == 250)
    }
}
