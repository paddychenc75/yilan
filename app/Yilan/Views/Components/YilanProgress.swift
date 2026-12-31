import SwiftUI

/// 不知道要多久的等待。尺寸由所在的提示条或面板决定，旁边已有任务名时可省略标题。
struct YilanProgress: View {
    private let title: LocalizedStringKey?

    init(_ title: LocalizedStringKey? = nil) { self.title = title }

    var body: some View {
        if let title { ProgressView(title) } else { ProgressView() }
    }
}

/// 知道进度时的进度线（VA5-83）：高 4，两端圆。提示条、进度框、短片导出都用它，宽度由外面定。
/// 任务名和进度由旁边的文字读，这条线读屏跳过。
struct YilanProgressBar: View {
    let fraction: Double
    @ViewerReduceMotion private var reduced
    private var contrast = ViewerContrast()

    init(value: Double, total: Double = 1) { fraction = Self.fraction(value, of: total) }

    /// 总量无效或读数不是数时按 0 算，越界限制在 0 到 1
    static func fraction(_ value: Double, of total: Double) -> Double {
        guard value.isFinite, total.isFinite, total > 0 else { return 0 }
        return min(1, max(0, value / total))
    }

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(contrast.increased ? Color.white.opacity(0.38) : YilanColor.progressTrack)
                .overlay(alignment: .leading) {
                    Capsule().fill(YilanColor.control).frame(width: proxy.size.width * fraction)
                }
                .clipShape(Capsule())
        }
        .frame(height: 4)
        .animation(reduced ? nil : .linear(duration: 0.15), value: fraction)
        .accessibilityHidden(true)
    }
}
