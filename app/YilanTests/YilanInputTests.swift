import AppKit
import SwiftUI
import Testing
@testable import Yilan

@MainActor @Suite("一览输入与开关")
struct YilanInputTests {
    @MainActor private final class Search {
        var value = "胶片  2026"
        var edits = 0
    }

    @Test("清空与 Esc 清除当前输入后可继续输入，再按 Esc 才离开，空框不重复写回")
    func clearSearch() {
        let search = Search()
        let query = Binding(get: { search.value }, set: {
            search.value = $0
            search.edits += 1
        })
        #expect(YilanSearchField.clear(query) == .field)
        #expect(search.value.isEmpty && search.edits == 1)
        #expect(YilanSearchField.clear(query) == nil)
        #expect(search.edits == 1)
        search.value = " "
        #expect(YilanSearchField.clear(query) == .field)
        #expect(search.value.isEmpty && search.edits == 2)
    }

    @Test("切换输入、清除入口、禁用及中英文提示不改变搜索框高度")
    func searchSize() {
        for value in ["", "2026 · 海岸", String(repeating: "a", count: 120)] {
            for enabled in [true, false] {
                let search = YilanSearchField(text: .constant(value), prompt: "查找文件夹 / Search folders")
                    .disabled(!enabled).frame(width: 184)
                #expect(NSHostingView(rootView: search).fittingSize == CGSize(width: 184, height: 32))
            }
        }
    }

    private struct SearchHost: View {
        let sidebar: Bool
        @Binding var query: String
        @FocusState private var focused: Bool

        init(sidebar: Bool, query: Binding<String>) {
            self.sidebar = sidebar
            _query = query
        }

        var body: some View {
            YilanSearchField(text: $query, prompt: sidebar ? "查找文件夹 / Search folders" : "搜索 / Search",
                             placement: sidebar ? .sidebar($focused) : .settings($focused))
        }
    }

    @Test("侧栏和设置共用外部焦点，保留各自高度，切换布局或禁用不清空查询")
    func windowSearch() {
        let search = Search()
        let query = Binding(get: { search.value }, set: {
            search.value = $0
            search.edits += 1
        })
        for sidebar in [true, false] {
            for value in ["", " ", String(repeating: "海岸", count: 40)] {
                search.value = value
                let control = SearchHost(sidebar: sidebar, query: query).frame(width: 184)
                let size = CGSize(width: 184, height: sidebar ? 31 : 28)
                #expect(NSHostingView(rootView: control).fittingSize == size)
                #expect(NSHostingView(rootView: control.labelsHidden().disabled(true)).fittingSize == size)
                #expect(search.value == value && search.edits == 0)
            }
        }
    }

    @Test("系统开关和复选框保持 32 点行高，隐藏标签后仍容纳完整控件")
    func toggleSizes() {
        for value in [true, false] {
            let control = Toggle("环境光", isOn: .constant(value))
            let toggle = control.toggleStyle(YilanToggleStyle())
            let box = control.toggleStyle(YilanCheckboxStyle())
            #expect(NSHostingView(rootView: toggle.frame(width: 168)).fittingSize.height == 32)
            #expect(NSHostingView(rootView: box.frame(width: 168)).fittingSize.height == 32)
            let nativeSwitch = NSHostingView(rootView: control.toggleStyle(.switch).controlSize(.small).labelsHidden()).fittingSize
            let nativeBox = NSHostingView(rootView: control.toggleStyle(.checkbox).labelsHidden()).fittingSize
            for scheme in [ColorScheme.light, .dark] {
                let switchOnly = toggle.labelsHidden().environment(\.colorScheme, scheme).disabled(true)
                let checkOnly = box.labelsHidden().environment(\.colorScheme, scheme)
                let s = NSHostingView(rootView: switchOnly).fittingSize
                let c = NSHostingView(rootView: checkOnly).fittingSize
                #expect(s.width >= max(32, nativeSwitch.width) && s.height >= max(20, nativeSwitch.height))
                #expect(c.width >= max(16, nativeBox.width) && c.height >= max(20, nativeBox.height))
            }
        }
    }

    @Test("混合值在显示、隐藏标签和切换禁用时不改写各项")
    func mixedValues() {
        @MainActor final class Option {
            var value: Bool
            init(_ value: Bool) { self.value = value }
        }
        let options = [Option(false), Option(true)]
        let sources = options.map { option in Binding(get: { option.value }, set: { option.value = $0 }) }
        let control = Toggle("时间码", sources: sources, isOn: \.self)
        let toggle = control.toggleStyle(YilanToggleStyle()).labelsHidden()
        let box = control.toggleStyle(YilanCheckboxStyle()).disabled(true)
        #expect(NSHostingView(rootView: toggle).fittingSize.width >= 32)
        #expect(NSHostingView(rootView: box.frame(width: 168)).fittingSize.height == 32)
        #expect(!options[0].value && options[1].value)
    }
}
