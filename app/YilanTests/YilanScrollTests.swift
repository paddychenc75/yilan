import AppKit
import SwiftUI
import Testing
@testable import Yilan

@MainActor @Suite("一览组件 · 系统纵向滚动")
struct YilanScrollTests {
    private func offscreenWindow(_ content: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: content.fittingSize),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        return window
    }

    private func findScroll(_ view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = findScroll(child) { return scroll }
        }
        return nil
    }

    @Test("短列表和溢出列表均按原生滚动区分配宽度，不额外预留滑块")
    func nativeWidth() {
        for height: CGFloat in [32, 120, 960] {
            let content = Color.clear.frame(width: 196, height: height)
            let native = ScrollView(.vertical) { content }.controlSize(.small)
            let wrapped = YilanScrollView { content }
            let size = NSHostingView(rootView: wrapped.frame(height: 120)).fittingSize
            #expect(size == NSHostingView(rootView: native.frame(height: 120)).fittingSize)
            #expect(size.width >= 196 && size.height == 120)
        }
    }

    @Test("紧凑滚动区不缩小内部系统按钮，外部定位不改变布局")
    func controlsAndPosition() {
        for controlSize in [ControlSize.mini, .regular, .large] {
            let button = Button("打开文件夹") {}.buttonStyle(.bordered).fixedSize()
            let native = ScrollView(.vertical) { button.controlSize(controlSize) }.controlSize(.small)
            let expected = NSHostingView(rootView: native.frame(height: 120)).fittingSize
            let position = Binding.constant(ScrollPosition(edge: .top))
            let wrapped = YilanScrollView(position: position) { button }.controlSize(controlSize)
            #expect(NSHostingView(rootView: wrapped.frame(height: 120)).fittingSize == expected)
        }
    }

    private struct ContentProbe: NSViewRepresentable {
        let observe: (EnvironmentValues) -> Void
        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) { observe(context.environment) }
    }

    @Test("多行内容继承外部控件尺寸、禁用滚动和文字方向")
    func contentEnvironment() async {
        @MainActor final class Sample {
            var controlSize: ControlSize?
            var scrollEnabled: Bool?
            var direction: LayoutDirection?
        }
        let sample = Sample()
        let view = YilanScrollView {
            Text(verbatim: "标题")
            ContentProbe { environment in
                sample.controlSize = environment.controlSize
                sample.scrollEnabled = environment.isScrollEnabled
                sample.direction = environment.layoutDirection
            }.frame(height: 32)
        }
        .controlSize(.large)
        .scrollDisabled(true)
        .scrollIndicators(.never)
        .environment(\.layoutDirection, .rightToLeft)
        .frame(width: 208, height: 120)
        let host = NSHostingView(rootView: view)
        let window = offscreenWindow(host)
        defer { window.close() }
        let measured = await T5.waitFor {
            host.layoutSubtreeIfNeeded()
            return sample.controlSize != nil
        }
        #expect(measured && sample.controlSize == .large)
        #expect(sample.scrollEnabled == false)
        #expect(sample.direction == .rightToLeft)
    }

    @Test("未绑定位置的列表保留 ScrollViewReader 的键盘跟随和指定分组置顶")
    func readerTargets() async throws {
        @MainActor final class Sample {
            var proxy: ScrollViewProxy?
            var viewport = CGRect.zero
        }
        let sample = Sample()
        let view = ScrollViewReader { proxy in
            YilanScrollView {
                VStack(spacing: 0) {
                    ForEach(0..<20, id: \.self) { index in
                        Text(verbatim: String(index)).frame(height: 32).id(index)
                    }
                }
            }
            .scrollIndicators(.never)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in
                sample.proxy = proxy
                sample.viewport = rect
            }
        }.frame(width: 208, height: 120)
        let host = NSHostingView(rootView: view)
        let window = offscreenWindow(host)
        defer { window.close() }
        try #require(await T5.waitFor {
            host.layoutSubtreeIfNeeded()
            return sample.viewport.height > 0
        })
        let proxy = try #require(sample.proxy)
        proxy.scrollTo(19)
        #expect(await T5.waitFor {
            host.layoutSubtreeIfNeeded()
            return sample.viewport.maxY >= 20 * 32 - 1
        })
        proxy.scrollTo(4, anchor: .top)
        #expect(await T5.waitFor {
            host.layoutSubtreeIfNeeded()
            return abs(sample.viewport.minY - 4 * 32) <= 1
        })
    }

    @Test("自动模式不占目录宽度，常显仍使用可拖动的系统滚动条")
    func nativeScroller() throws {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 210, height: 160))
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 960))
        for preference in [nil, "Always", "WhenScrolling", "Automatic"] {
            YilanScroller.configure(scroll, preference: preference)
            scroll.tile()
            let slider = try #require(scroll.verticalScroller)
            #expect(slider is YilanVerticalScroller)
            #expect(slider.controlSize == .small)
            let width = NSScroller.scrollerWidth(for: .small, scrollerStyle: scroll.scrollerStyle)
            #expect(slider.frame.width == width)
            #expect(slider.rect(for: .knob).width > 0)
            #expect(slider.rect(for: .knob).width < width)
            #expect(scroll.hasVerticalScroller && scroll.autohidesScrollers)
            if preference == "Always" {
                #expect(scroll.scrollerStyle == .legacy)
                #expect(scroll.contentSize.width < scroll.frame.width)
            } else {
                #expect(scroll.scrollerStyle == .overlay)
                #expect(scroll.contentSize.width == scroll.frame.width)
            }
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 800))
            YilanScroller.compact(scroll, preference: preference)
            #expect(scroll.verticalScroller === slider)
            #expect(scroll.contentView.bounds.origin.y == 800)
            scroll.contentView.scroll(to: .zero)
            #expect(scroll.contentView.bounds.origin.y == 0)
        }
    }

    @Test("两种显示模式均保留原生热区，替换滑块不改变位置")
    func nativeHitArea() throws {
        func hitColumns(_ slider: NSScroller) -> [Int] {
            let knob = slider.rect(for: .knob)
            return (0..<Int(slider.bounds.width)).filter { column in
                let point = NSPoint(x: CGFloat(column) + 0.5, y: knob.midY)
                return slider.testPart(slider.convert(point, to: nil)) == .knob
            }
        }

        for style: NSScroller.Style in [.legacy, .overlay] {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 160))
            scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 960))
            scroll.hasVerticalScroller = true
            scroll.scrollerStyle = style
            scroll.verticalScroller?.controlSize = .small
            scroll.tile()
            scroll.contentView.scroll(to: CGPoint(x: 0, y: 400))
            scroll.reflectScrolledClipView(scroll.contentView)
            let original = try #require(scroll.verticalScroller)
            let hits = hitColumns(original)
            let knob = original.rect(for: .knob)
            #expect(!hits.isEmpty)
            let preference = style == .legacy ? "Always" : "WhenScrolling"
            YilanScroller.compact(scroll, preference: preference)
            scroll.tile()
            let replacement = try #require(scroll.verticalScroller as? YilanVerticalScroller)
            #expect(replacement.rect(for: .knob) == knob)
            #expect(hitColumns(replacement) == hits)
            #expect(scroll.contentView.bounds.origin.y == 400)
        }
    }

    private final class HoverEvent: NSEvent {
        var area: NSTrackingArea?
        override var trackingArea: NSTrackingArea? { area }
    }

    @Test("常显滑块实际绘制 3 点，悬停增至 5 点，离开恢复，增强对比度保留原生宽度")
    func renderedWidth() throws {
        let rect = NSRect(x: 0, y: 0, width: 200, height: 160)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let scroll = NSScrollView(frame: rect)
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 960))
        YilanScroller.configure(scroll, preference: "Always")
        scroll.wantsLayer = true
        window.contentView = scroll
        scroll.tile()
        scroll.layoutSubtreeIfNeeded()
        let slider = try #require(scroll.verticalScroller as? YilanVerticalScroller)
        let event = HoverEvent()
        event.area = try #require(slider.trackingAreas.first {
            $0.owner as? NSScroller === slider && $0.options.contains(.enabledDuringMouseDrag)
        })
        let knob = slider.rect(for: .knob)
        for (step, target) in [3.0, 5.0, 3.0].enumerated() {
            if step == 1 { slider.mouseEntered(with: event) }
            if step == 2 { slider.mouseExited(with: event) }
            slider.displayIfNeeded()
            let image = try #require(slider.bitmapImageRepForCachingDisplay(in: slider.bounds))
            slider.cacheDisplay(in: slider.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / slider.bounds.width
            let y = Int(knob.midY * scale)
            let alpha = (0..<image.pixelsWide).map { image.colorAt(x: $0, y: y)?.alphaComponent ?? 0 }
            let peak = try #require(alpha.max())
            try #require(peak > 0)
            let drawn = CGFloat(alpha.filter { $0 > peak / 2 }.count) / scale
            if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                #expect(drawn >= knob.width - 1)
            } else {
                #expect(abs(drawn - min(target, knob.width)) <= 0.5)
            }
            #expect(slider.rect(for: .knob) == knob)
            // VA1-24：始终贴着系统滑块的外侧，变粗时只向内长
            if !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                let last = try #require(alpha.lastIndex { $0 > peak / 2 })
                #expect(abs(knob.maxX - CGFloat(last + 1) / scale) <= 0.5)
            }
        }
    }

    @Test("VA1-24：滚动区伸进右侧边距，滑块贴边，内容宽度和占位不变")
    func edgeScroller() async throws {
        let view = YilanScrollView(edge: 16) { Color.clear.frame(height: 960) }
            .frame(width: 200, height: 120).padding(.trailing, 16)
        let host = NSHostingView(rootView: view)
        let window = offscreenWindow(host)
        defer { window.close() }
        #expect(host.fittingSize == CGSize(width: 216, height: 120))
        let ok = await T5.waitFor {
            host.layoutSubtreeIfNeeded()
            guard let scroll = self.findScroll(host) else { return false }
            return scroll.verticalScroller is YilanVerticalScroller
                && (scroll.scrollerStyle == .legacy || scroll.documentView?.frame.width == 216)
        }
        try #require(ok)
        let scroll = try #require(findScroll(host))
        #expect(scroll.convert(scroll.bounds, to: host).maxX == 216)
        let slider = try #require(scroll.verticalScroller)
        #expect(slider.convert(slider.bounds, to: host).maxX == 216)
        // 接着鼠标时系统先按常驻滚动条排版，改成悬浮后内容要重新占满，右侧不能空一条
        guard scroll.scrollerStyle == .overlay else { return }
        scroll.scrollerStyle = .legacy
        host.needsLayout = true
        host.layoutSubtreeIfNeeded()
        NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        #expect(await T5.waitFor {
            host.layoutSubtreeIfNeeded()
            return scroll.scrollerStyle == .overlay && scroll.documentView?.frame.width == 216
        })
    }

    @Test("VA1-24：目录树的行留在边距以内，滚动条在边距里")
    func outlineEdge() throws {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 208, height: 160))
        let table = NSTableView()
        table.addTableColumn(NSTableColumn(identifier: .init("folder")))
        scroll.documentView = table
        YilanScroller.configure(scroll, preference: "WhenScrolling")
        YilanScroller.extend(scroll, edge: 8)
        scroll.tile()
        #expect(table.frame.width == 200)
        #expect(scroll.verticalScroller?.frame.maxX == 208)
    }

    @Test("SwiftUI 的实际滑块使用紧凑尺寸，隐藏再恢复时不改变内容宽度策略")
    func hostedScroller() async throws {
        func content(_ visible: Bool) -> some View {
            YilanScrollView {
                Color.clear.frame(height: 960)
            }
            .scrollIndicators(visible ? .automatic : .never)
            .frame(width: 224, height: 120)
        }
        let host = NSHostingView(rootView: content(true))
        let window = offscreenWindow(host)
        defer { window.close() }
        let always = UserDefaults.standard.string(forKey: "AppleShowScrollBars") == "Always"
        for visible in [true, false, true] {
            host.rootView = content(visible)
            let ready = await T5.waitFor {
                host.layoutSubtreeIfNeeded()
                guard let scroll = self.findScroll(host) else { return false }
                if !visible { return !scroll.hasVerticalScroller }
                return scroll.hasVerticalScroller && scroll.verticalScroller is YilanVerticalScroller
                    && scroll.verticalScroller?.controlSize == .small
                    && scroll.scrollerStyle == (always ? .legacy : .overlay)
            }
            try #require(ready)
            let scroll = try #require(findScroll(host))
            #expect(scroll.frame.width == 224)
            #expect(!scroll.hasHorizontalScroller)
            if visible, !always {
                #expect(scroll.contentSize.width == scroll.frame.width)
            }
        }
    }

    @Test("SwiftUI 已打开的长列表随偏好切换，自动与滚动时显示都不占列")
    func hostedPreferenceChanges() async throws {
        // 仅向该视图注入独立测试域，不修改用户的滚动条偏好。
        let suite = "YilanScrollTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "AppleShowScrollBars"
        defaults.set("Automatic", forKey: key)
        let host = NSHostingView(rootView: YilanScrollView {
            Color.clear.frame(height: 960)
        }.frame(width: 224, height: 120).defaultAppStorage(defaults))
        let window = offscreenWindow(host)
        defer { window.close() }
        for preference in ["Automatic", "Always", "WhenScrolling", "Always", "Automatic"] {
            defaults.set(preference, forKey: key)
            let always = preference == "Always"
            let ready = await T5.waitFor {
                host.layoutSubtreeIfNeeded()
                guard let scroll = self.findScroll(host), let slider = scroll.verticalScroller,
                      slider is YilanVerticalScroller, slider.controlSize == .small,
                      scroll.scrollerStyle == (always ? .legacy : .overlay)
                else { return false }
                return always ? scroll.contentSize.width < scroll.bounds.width
                              : scroll.contentSize.width == scroll.bounds.width
            }
            try #require(ready, "滚动条偏好 \(preference)")
            let scroll = try #require(findScroll(host))
            #expect(scroll.hasVerticalScroller && !scroll.hasHorizontalScroller)
            #expect(scroll.frame.width == 224)
        }
    }

    @Test("外部指定定位时，实际滚到指定位置")
    func externalPosition() async {
        @MainActor final class Offset {
            var y: CGFloat?
        }
        let observed = Offset()
        let position = Binding.constant(ScrollPosition(y: 280))
        let host = NSHostingView(rootView: YilanScrollView(position: position) {
            Color.clear.frame(width: 196, height: 960)
        }.onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y
        } action: { _, y in
            observed.y = y
        }.frame(width: 208, height: 120))
        let window = offscreenWindow(host)
        defer { window.close() }
        let positioned = await T5.waitFor {
            host.layoutSubtreeIfNeeded()
            return observed.y == 280
        }
        #expect(positioned, "目标 280，实际 \(String(describing: observed.y))")
    }
}
