import AppKit
import SwiftUI
import Testing
@testable import Yilan

@MainActor @Suite("确认框组件")
struct YilanDialogTests {
    private func size(_ view: some View, width: CGFloat = 1000) -> CGSize {
        NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 900))
    }

    @Test("VA5-79：宽 400，窗口窄时左右各留 16")
    func width() {
        let card = Color.clear.frame(maxWidth: .infinity).frame(height: 20).modifier(YilanDialogCard())
        #expect(size(card) == CGSize(width: 432, height: 56))
        #expect(size(card, width: 380).width == 380)
    }

    @Test("VA5-80：清单每行 30，超过 5 行在框里滚动")
    func list() {
        func height(_ count: Int, more: Int = 0) -> CGFloat {
            size(YilanDialogList(items: Array(0..<count), more: more) { YilanDialogFile(name: "\($0).jpg", detail: "没有权限") }, width: 364).height.rounded()
        }
        // 上边距 14，每行 30，行间线 1。整数算式会被 #expect 拆开按 Int 比较，这里直接写结果
        #expect(height(1) == 44)
        #expect(height(5) == 168)
        #expect(height(4, more: 3) == height(5))
        #expect(height(9) == 164)
    }

    @Test("原来断开的两行接成一段：中文直接接，英文补空格")
    func joined() {
        #expect("可以恢复，\n也可以撤销。".yilanJoined == "可以恢复，也可以撤销。")
        #expect("Restore it,\nor undo.".yilanJoined == "Restore it, or undo.")
        #expect("一行".yilanJoined == "一行")
    }

    @Test("VA5-85：小号清除键能点 24，标签上 18 × 22")
    func clearHit() {
        #expect(size(YilanClearButton(label: "清除") {}) == CGSize(width: 24, height: 24))
        #expect(size(YilanClearButton(label: "清除", size: 14, hit: CGSize(width: 18, height: 22)) {}) == CGSize(width: 18, height: 22))
    }

    @Test("VA5-84：短片导出的四种情况都在宽 280 的小框里，失败原因最多 4 行")
    func movieCard() {
        for phase in [MovieSession.Phase.writing, .stopping, .failed("磁盘空间不足。"), .saved(URL(fileURLWithPath: "/tmp/a.mp4"))] {
            #expect(size(MovieExportCard(phase: phase, progress: 0.4, name: "a.mp4")).width == 296)
        }
        let long = size(MovieExportCard(phase: .failed(String(repeating: "很长的原因。", count: 80)), progress: 0, name: "a.mp4"))
        #expect(long.height < 160)
    }
}
