import AppKit
import SwiftUI

/// 设置 › 文件格式：每组一张卡片，一行一个格式。不用开关：macOS 没有“取消默认”，只有“设为默认”这一个方向，
/// 所以每行是一个「设为默认」按钮；已经是一览的行只显示状态。
/// RAW 有 8 种，默认收起成一行，点开才展开。
struct FormatsPane: View {
    @Bindable var model: DefaultHandlers
    @State private var rawExpanded = ShotHooks.formats == "raw"

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                Text("设为默认后，双击这种格式的文件就用一览打开。")
                    .font(.system(size: YilanMetrics.compactLabelSize))
                    .foregroundStyle(YilanColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("全部设为默认") { model.requestAll(on: true) }
                    .buttonStyle(YilanActionStyle.settings(.accent, height: 28, fontSize: 12.5))
                    .disabled(model.isBusy || model.allOn)
            }
            if let banner = model.banner {
                FormatsBanner(banner: banner, onStop: model.stop)
            }
            ForEach(HandlerFormat.Group.allCases) { group in
                groupView(group)
            }
            HStack(spacing: 8) {
                Text("想改回别的应用：在访达里选中文件，“显示简介 › 打开方式”。")
                    .font(.system(size: YilanMetrics.captionSize))
                    .foregroundStyle(YilanColor.textTertiary)
                Spacer(minLength: 0)
                if model.anyOn {
                    YilanLinkButton(String(localized: "全部交还给系统自带应用")) { model.requestAll(on: false) }
                        .disabled(model.isBusy)
                }
            }
            .padding(.horizontal, 4)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !model.isBusy { model.refresh() }
        }
        .onAppear { if !model.isBusy { model.refresh() } }
    }

    /// RAW 组收起时只显示一行摘要；这一组正在批量设置或有未改动提示时自动展开
    private func isCollapsed(_ group: HandlerFormat.Group) -> Bool {
        guard group == .raw, !rawExpanded else { return false }
        return !group.formats.contains { model.notes[$0] != nil }
    }

    private func groupView(_ group: HandlerFormat.Group) -> some View {
        let formats = group.formats
        let on = model.onCount(group)
        let collapsed = isCollapsed(group)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(group.title).font(.system(size: YilanMetrics.smallLabelSize, weight: .semibold)).foregroundStyle(YilanColor.textSecondary)
                Spacer(minLength: 0)
                if on < formats.count {
                    YilanLinkButton(String(localized: "本组全部设为默认")) { model.requestGroup(group) }
                        .disabled(model.isBusy)
                } else {
                    // 全设好后不消失，留一句灰字，让人知道这里有按组设置的入口
                    Text("本组已全部设为默认").font(.system(size: YilanMetrics.smallLabelSize)).foregroundStyle(YilanColor.textTertiary)
                }
            }
            .padding(.horizontal, 4)
            VStack(spacing: 0) {
                if group == .raw {
                    Button { rawExpanded.toggle() } label: {
                        HStack(spacing: 8) {
                            Text("相机 RAW").font(.system(size: YilanMetrics.labelSize, weight: .medium)).foregroundStyle(.white)
                            Text("索尼、佳能、尼康、富士等 \(formats.count) 种", comment: "文件格式页：RAW 组收起时的说明")
                                .font(.system(size: YilanMetrics.captionSize)).foregroundStyle(YilanColor.textTertiary)
                            Spacer(minLength: 0)
                            Text("\(on) 种默认用一览打开", comment: "文件格式页：RAW 组里几种由一览打开")
                                .font(.system(size: YilanMetrics.smallLabelSize)).foregroundStyle(YilanColor.textSecondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(YilanColor.textTertiary)
                                .rotationEffect(.degrees(collapsed ? 0 : 90))
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(YilanItemStyle(inset: 4, radius: 8))
                }
                if !collapsed {
                    ForEach(Array(formats.enumerated()), id: \.element) { index, format in
                        if index > 0 || group == .raw { YilanDivider().padding(.leading, 14) }
                        row(format)
                    }
                }
            }
            .settingsGroupBackground()
        }
    }

    private func row(_ format: HandlerFormat) -> some View {
        let isOn = model.isYilan(format)
        return HStack(spacing: 10) {
            Text(format.name).font(.system(size: YilanMetrics.labelSize, weight: .medium)).foregroundStyle(.white)
            Text(format.detail).font(.system(size: YilanMetrics.captionSize)).foregroundStyle(YilanColor.textTertiary)
            Spacer(minLength: 8)
            status(format, isOn: isOn)
                .font(.system(size: YilanMetrics.smallLabelSize))
                .lineLimit(1)
            if !isOn, model.notes[format] == nil || model.notes[format] == .unchanged {
                Button("设为默认") { Task { await model.setSwitch(format, on: true) } }
                    .buttonStyle(YilanActionStyle.settings(height: 24, fontSize: 11.5))
                    .disabled(model.isBusy)
                    .accessibilityLabel(Text("默认用一览打开 \(format.name)"))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(model.notes[format] == .busy ? Color.white.opacity(0.06) : .clear)
    }

    /// 行右边的状态：已经是一览就写「默认用一览打开」；不是就写现在由谁打开，后面跟「设为默认」按钮
    @ViewBuilder private func status(_ format: HandlerFormat, isOn: Bool) -> some View {
        switch model.notes[format] {
        case .justSet:
            Label { Text("已设为默认") } icon: { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                .labelStyle(TightLabelStyle())
                .foregroundStyle(Color(nsColor: .systemGreen))
        case .restored:
            HStack(spacing: 6) {
                Text("已交给").foregroundStyle(YilanColor.textTertiary)
                AppIcon(app: model.current[format])
                Text(verbatim: model.appName(format)).foregroundStyle(YilanColor.textSecondary)
            }
        case .unchanged:
            Text("未改动").foregroundStyle(Theme.yellow)
        case .busy:
            HStack(spacing: 6) {
                YilanProgress().controlSize(.mini)
                Text("正在设置…").foregroundStyle(YilanColor.textTertiary)
            }
        case .waiting:
            Text("等待中…").foregroundStyle(YilanColor.textTertiary)
        case nil:
            if isOn {
                Label { Text("默认用一览打开") } icon: { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                    .labelStyle(TightLabelStyle())
                    .foregroundStyle(YilanColor.textSecondary)
            } else if model.current[format] == nil {
                Text("没有应用", comment: "文件格式：这个格式没有应用能打开").foregroundStyle(YilanColor.textTertiary)
            } else {
                HStack(spacing: 6) {
                    AppIcon(app: model.current[format])
                    Text(verbatim: model.appName(format)).foregroundStyle(YilanColor.textSecondary)
                }
            }
        }
    }
}

/// 应用图标 14 × 14
private struct AppIcon: View {
    let app: AppRef?

    var body: some View {
        if let app {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .frame(width: 14, height: 14)
        }
    }
}

private struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.icon; configuration.title }
    }
}

/// 说明条：黄色（失败）、绿色（结果）、灰色（进行中，带「停止」）
private struct FormatsBanner: View {
    let banner: DefaultHandlers.Banner
    let onStop: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            switch banner.kind {
            case .warn: Image(systemName: "exclamationmark.triangle.fill")
            case .ok: Image(systemName: "checkmark.circle.fill")
            case .progress: YilanProgress().controlSize(.small)
            }
            Text(banner.text).fixedSize(horizontal: false, vertical: true)
            if banner.kind == .progress {
                Spacer(minLength: 0)
                Button("停止", action: onStop).buttonStyle(YilanActionStyle.settings(height: 24, fontSize: 11.5))
            }
        }
        .font(.system(size: YilanMetrics.smallLabelSize))
        .foregroundStyle(color)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
    }

    private var color: Color {
        switch banner.kind {
        case .warn: Color(hex: 0xFFE27A)
        case .ok: Color(hex: 0x7EE2A0)
        case .progress: YilanColor.textSecondary
        }
    }

    private var fill: Color {
        switch banner.kind {
        case .warn: Theme.yellow.opacity(0.12)
        case .ok: Color(nsColor: .systemGreen).opacity(0.12)
        case .progress: Color.white.opacity(0.07)
        }
    }
}

/// 批量之前的说明（PD-17）：会弹几次系统确认框，用户同意才开始
struct FormatsPlanSheet: View {
    let plan: DefaultHandlers.Plan
    let model: DefaultHandlers

    var body: some View {
        let n = plan.formats.count
        VStack(alignment: .leading, spacing: 0) {
            YilanDialogHead(.icon("doc.on.doc")) {
                Text(plan.turnOn ? "把 \(n) 种格式改成用一览打开？" : "把 \(n) 种格式交还给系统自带应用？")
                    .yilanDialogTitle()
                Text(plan.turnOn
                     ? "这 \(n) 种格式现在的默认应用是 \(appList)。只改“用哪个应用打开”，不动文件本身。"
                     : "图片和 RAW 交给“预览”，SVG 交给“Safari”，视频交给“QuickTime Player”。想用别的应用打开，可以之后在访达的“显示简介”里设置。")
                    .yilanDialogMessage()
                Text("macOS 会为每种格式各问你一次，共 \(n) 次。如果在某一次选择保留原来的应用，就停在那里，剩下的不再询问。")
                    .fontWeight(.semibold)
                    .yilanDialogMessage()
            }
            HStack(spacing: 6) {
                ForEach(HandlerFormat.Group.allCases) { group in
                    let count = plan.formats.filter { $0.group == group }.count
                    if count > 0 {
                        YilanTag(text: String(localized: "\(group.title) · \(count) 次", comment: "批量说明：这一组格式和要确认几次"), size: .large)
                    }
                }
            }
            .padding(.top, YilanDialogMetrics.gap)
            YilanDialogActions {
                Button("取消") { model.cancelPlan() }
                    .buttonStyle(YilanActionStyle.confirmation(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button("继续") { Task { await model.runPlan() } }
                    .buttonStyle(YilanActionStyle.confirmation(.primary))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .modifier(YilanDialogCard())
    }

    /// 现在由哪些应用打开（最多列 3 个，多了写「等」）
    private var appList: String {
        var names: [String] = []
        for f in plan.formats {
            let name = model.appName(f)
            if !names.contains(name) { names.append(name) }
        }
        let shown = names.prefix(3).joined(separator: String(localized: "、", comment: "列举应用名的分隔符"))
        return names.count > 3 ? String(localized: "\(shown) 等应用") : shown
    }
}
