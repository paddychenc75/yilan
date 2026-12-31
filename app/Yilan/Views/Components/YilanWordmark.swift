import SwiftUI

/// 只用于独立的品牌字样。窗口、菜单和句子中的应用名继续使用本地化文本。
struct YilanWordmark: View {
    let size: CGFloat
    var language: AppLanguage = LanguageSettings.runningLanguage()

    var body: some View {
        if language == .simplifiedChinese {
            Image("YilanWordmark")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: size * 2.36, height: size)
                .accessibilityLabel(Text("一览"))
        } else {
            Text("一览")
                .font(.system(size: size, weight: .semibold))
                .fixedSize()
        }
    }
}

#Preview("品牌字标") {
    VStack(spacing: 20) {
        ForEach([16, 22, 28] as [CGFloat], id: \.self) { size in
            YilanWordmark(size: size, language: .simplifiedChinese)
        }
    }
    .padding(32)
}
