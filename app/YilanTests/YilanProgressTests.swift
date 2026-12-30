import AppKit
import SwiftUI
import Testing
@testable import Yilan

@MainActor @Suite("一览进度指示")
struct YilanProgressTests {
    @Test("总量无效或读数不是数时按 0 算，越界限制在 0 到 1，不虚报完成")
    func fraction() {
        #expect(YilanProgressBar.fraction(0, of: 9) == 0)
        #expect(YilanProgressBar.fraction(3, of: 12) == 0.25)
        #expect(YilanProgressBar.fraction(10, of: 9) == 1)
        #expect(YilanProgressBar.fraction(-0.2, of: 1) == 0)
        for total in [0, -1, Double.infinity, -.infinity, .nan] { #expect(YilanProgressBar.fraction(0.5, of: total) == 0) }
        for value in [Double.infinity, -.infinity, .nan] { #expect(YilanProgressBar.fraction(value, of: 1) == 0) }
    }

    @Test("VA5-83：进度线高 4，宽度由外面定；忙碌指示保留系统尺寸")
    func layout() {
        func size(_ view: some View) -> CGSize { NSHostingView(rootView: view).fittingSize }
        #expect(size(YilanProgressBar(value: 0.4).frame(width: 240)) == CGSize(width: 240, height: 4))
        for control in [ControlSize.mini, .small, .regular] {
            #expect(size(YilanProgress().controlSize(control)) == size(ProgressView().controlSize(control)))
        }
        let title: LocalizedStringKey = "正在读取照片…"
        #expect(size(YilanProgress(title)) == size(ProgressView(title)))
    }
}
