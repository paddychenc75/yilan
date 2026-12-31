import SwiftUI

/// 顶部的提示卡片（VA5-72）：图标、标题、说明、按钮。底、圆角、关闭键同筛选和排序面板。
/// 只有“知道了”一个动作时不给 close，免得两个键做同一件事。
struct YilanNotice<Message: View, Actions: View>: View {
    let symbol: String
    var tint: Color = YilanColor.textPrimary
    let title: Text
    var close: (() -> Void)?
    @ViewBuilder let message: () -> Message
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            YilanNoticeIcon(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 5) {
                title.font(.system(size: YilanMetrics.labelSize, weight: .semibold)).foregroundStyle(YilanColor.textPrimary)
                    .padding(.trailing, close == nil ? 0 : 24)
                    .accessibilityAddTraits(.isHeader)
                message()
                    .font(.system(size: YilanMetrics.smallLabelSize))
                    .lineSpacing(3)
                    .foregroundStyle(YilanColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) { actions() }.padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 16))
        .modifier(YilanPopoverSurface())
        .overlay(alignment: .topTrailing) {
            if let close { YilanCloseButton(action: close).padding(10) }
        }
    }
}

struct YilanNoticeIcon: View {
    let symbol: String
    var tint: Color = YilanColor.textPrimary

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 34, height: 34)
            .background(RoundedRectangle(cornerRadius: YilanMetrics.choiceRadius, style: .continuous).fill(YilanColor.choiceTrack))
            .accessibilityHidden(true)
    }
}
