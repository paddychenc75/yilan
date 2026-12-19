import AppKit
import Testing
@testable import Yilan

// 2026-12-20 实测发现：边栏列表的 draggingEnded 调了 super，NSTableView 没有这个方法，松手时抛“不认识的方法”，
// 系统中止这次拖动，拖动源收不到“拖动结束”，照片、文件夹格子一直是拖动中的淡样子，之后也拖不动（FT29、FT31、DR-04）。
// 这里直接调一次 draggingEnded：再调 super 的话会抛异常，这条测试不会报失败，而是卡住到 run-tests.sh 超时，
// 日志里有“-[Yilan.SidebarOutlineView draggingEnded:]: unrecognized selector”（2026-12-20 把 super 加回去实测过）

@Suite("边栏拖放收尾")
@MainActor
struct SidebarDragEndTests {
    @Test("拖动在边栏上结束：只收掉插入线和放置高亮，不抛异常")
    func draggingEndedDoesNotThrow() {
        let outline = SidebarOutlineView(frame: CGRect(x: 0, y: 0, width: 220, height: 400))
        var left = 0
        outline.onDropLeft = { left += 1 }
        outline.draggingEnded(FakeDraggingInfo())
        #expect(left == 1)
    }
}

/// 只为调 draggingEnded 用的拖动信息，各项都给最简单的值
private final class FakeDraggingInfo: NSObject, NSDraggingInfo {
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .generic }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { NSPasteboard(name: NSPasteboard.Name("yilan-test-drag-end")) }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 0 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination: Bool = false
    var numberOfValidItemsForDrop: Int = 0
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}
