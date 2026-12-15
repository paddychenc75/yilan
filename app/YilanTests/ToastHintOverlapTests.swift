import Foundation
import Testing
@testable import Yilan

// 顶部提示条和提示卡片不叠在一起（DR-50，2026-12-15 验收时补）：两者在同一个位置，新的替换旧的
// （照 0.7 VX-75“星级提示顶掉铺满的提示”和 showToast 里“新的替换旧的”的做法）；卡片之间照旧一次一张、排队（0.3 U2-03）

@Suite("顶部提示条和提示卡片：新的替换旧的，不叠在一起（DR-50）", .serialized)
@MainActor
struct ToastHintOverlapTests {
    private func model() throws -> (BrowserModel, URL) {
        let root = try FV.root()
        let dir = try FV.folder(root, "张三", [("aurora.jpg", "aurora.jpg")])
        return (try T5.model(dir), root)
    }

    @Test("评星后出了“已在旁边创建 .xmp”卡片，马上拖放出提示条：卡片立刻让开，只剩提示条；提示条消失后卡片不再回来")
    func toastReplacesCard() throws {
        let (m, root) = try model()
        defer { FV.cleanup(root) }
        m.enqueueHint(.sidecarCreated("aurora.xmp", isRaw: false))
        #expect(m.hint != nil)
        m.showToast(symbol: "folder", text: "已拷贝 2 项到“目标”", duration: 4)
        #expect(m.hint == nil && m.toast?.text == "已拷贝 2 项到“目标”")
        m.hideToast()
        #expect(m.hint == nil)
    }

    @Test("提示条显示着时出卡片：提示条立刻消失，只剩卡片")
    func cardReplacesToast() throws {
        let (m, root) = try model()
        defer { FV.cleanup(root) }
        m.showToast(symbol: "folder", text: "已移动 1 项到“精修”", duration: 4)
        m.enqueueHint(.sidecarCreated("aurora.xmp", isRaw: false))
        #expect(m.toast == nil && m.hint == .sidecarCreated("aurora.xmp", isRaw: false))
    }

    @Test("排着的卡片等提示条消失后再出，不和提示条叠在一起；缩略图栏上方的提示条不在一个位置，不影响卡片")
    func queuedCardWaits() throws {
        let (m, root) = try model()
        defer { FV.cleanup(root) }
        m.enqueueHint(.shortcutsChanged)
        m.enqueueHint(.sidecarCreated("aurora.xmp", isRaw: false))
        m.showToast(symbol: "info.circle", text: "已清除星级", duration: 4)
        #expect(m.hint == nil && m.toast != nil)
        m.hideToast()
        #expect(m.hint == .sidecarCreated("aurora.xmp", isRaw: false))
        m.showToast(symbol: "checkmark", text: "已另存为副本", bottom: true, duration: 4)
        #expect(m.hint == .sidecarCreated("aurora.xmp", isRaw: false) && m.toast?.bottom == true)
    }
}
