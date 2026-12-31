#if DEBUG
import SwiftUI

/// 只用于 Xcode 和离屏核对。素材、选片和取帧都在内存中，不依赖媒体库或用户偏好。
struct YilanCatalog: View {
    private static let samples = [
        "雨后山色", "日落海湾", "松林小径", "沿岸公路", "海上灯塔", "远山如黛",
        "云层之间", "河畔晨光", "雪山来信", "静谧湖泊", "夜航", "岛屿之南",
        "倒映的山", "潮汐", "城市漫游", "山顶日出", "沉入暮色", "岛上的风"
    ]
    private static let orders = ["顺序播放", "顺序循环", "随机播放", "随机循环"]
    private static let symbols = ["arrow.right", "repeat", "shuffle", "repeat.circle"]

    @State private var clips = YilanCatalog.samples
    @State private var query = ""
    @State private var scope = "全部"
    @State private var selected: Set<String> = ["日落海湾", "松林小径", "海上灯塔"]
    @State private var order = 1
    @State private var light = true
    @State private var reduced = false
    @State private var filename = true
    @State private var timecode = false
    @State private var frame = 3
    @State private var saved: Int?
    @State private var favorites: Set<Int> = [3]

    private var visible: [String] {
        clips.filter { clip in
            (query.isEmpty || clip.localizedCaseInsensitiveContains(query)) &&
            (scope == "全部" || selected.contains(clip) == (scope == "已选"))
        }
    }

    var body: some View {
        VStack(spacing: 20) {
            header.frame(height: 44)
            HStack(alignment: .top, spacing: 18) {
                selection.frame(width: 272)
                still.frame(width: 468)
                options.frame(width: 288)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Look.paper)
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(width: 1120, height: 720)
        .background {
            YilanColor.surfaceCanvas
            if light {
                RadialGradient(colors: [Look.jade.opacity(0.12), .clear], center: .topLeading,
                               startRadius: 0, endRadius: 660)
            }
        }
        .environment(\.viewerReduceMotion, reduced)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 14) {
            WelcomeMark(time: WelcomeCard.duration, size: 36)
            YilanWordmark(size: 22)
            YilanDivider(axis: .vertical)
            Text(verbatim: "原生组件画廊").font(.system(size: 16, weight: .medium))
                .foregroundStyle(Look.paper.opacity(0.8))
            Spacer()
            swatch("纸白", Look.paper)
            swatch("玉青", Look.jade)
            swatch("墨绿", Look.ink)
            swatch("石墨", Look.sidebarBase)
            swatch("警示红", Look.warningButton)
        }
    }

    private func swatch(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).overlay(Circle().strokeBorder(Look.actionRim)).frame(width: 14, height: 14)
            caption(name)
        }
    }

    private func title(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 16, weight: .semibold)).frame(height: 24)
    }

    private func caption(_ text: String) -> some View {
        Text(verbatim: text).font(.system(size: 12)).foregroundStyle(Look.paper.opacity(0.7))
    }

    private var selection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                title("素材选择")
                Spacer()
                caption("\(visible.count) 段视频")
            }
            YilanSearchField(text: $query, prompt: "查找素材")
            YilanSegments("筛选", options: ["全部", "已选", "未选"], selection: $scope) { $0 }
            YilanScrollView(edge: 20) {
                VStack(spacing: 2) {
                    ForEach(visible, id: \.self) { clip in
                        YilanChoiceRow(title: clip, symbol: "film", selected: selected.contains(clip)) {
                            if !selected.insert(clip).inserted { selected.remove(clip) }
                        }
                    }
                }
            }
            .overlay {
                if visible.isEmpty { caption("没有匹配的素材") }
            }
            YilanDivider()
            HStack {
                caption("已选 \(selected.count) 段")
                Spacer()
                Button { selected.formUnion(visible) } label: { Text(verbatim: "全选") }
                    .buttonStyle(YilanActionStyle(.secondary, height: 30, minWidth: 60))
                    .disabled(visible.allSatisfy(selected.contains))
            }
        }
        .padding(20)
        .modifier(YilanPanel(radius: 20))
    }

    private var still: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                title("视频取帧")
                Spacer()
                caption("日落海湾.mov")
            }
            CatalogLandscape(frame: frame)
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 10) {
                        if filename { Text(verbatim: "日落海湾") }
                        if timecode { Text(verbatim: timestamp).monospacedDigit() }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .padding(16)
                    .shadow(color: .black, radius: 4)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel(Text(verbatim: "日落海湾，\(timestamp)"))
            HStack(spacing: 5) {
                ForEach(0..<7, id: \.self) { index in
                    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                    Button { frame = index } label: {
                        CatalogLandscape(frame: index)
                            .clipShape(shape)
                            .overlay(shape.strokeBorder(index == frame ? Look.paper : Look.itemRim,
                                                        lineWidth: index == frame ? 2 : 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "第 \(index + 1) 帧"))
                    .accessibilityAddTraits(frame == index ? .isSelected : [])
                }
            }
            .frame(height: 42)
            HStack(spacing: 6) {
                Text(verbatim: timestamp).font(.system(size: 13, weight: .medium, design: .monospaced))
                Spacer()
                YilanIconButton(symbol: "backward.frame", label: "上一帧") { frame -= 1 }.disabled(frame == 0)
                YilanIconButton(symbol: "forward.frame", label: "下一帧") { frame += 1 }.disabled(frame == 6)
                YilanDivider(axis: .vertical).padding(.horizontal, 6)
                YilanIconButton(symbol: favorites.contains(frame) ? "star.fill" : "star",
                                label: "收藏这一帧", selected: favorites.contains(frame)) {
                    if !favorites.insert(frame).inserted { favorites.remove(frame) }
                }
            }
            YilanDivider()
            HStack(spacing: 18) {
                caption("画面标注")
                Toggle(isOn: $filename) { Text(verbatim: "文件名") }
                Toggle(isOn: $timecode) { Text(verbatim: "时间码") }
            }
            .toggleStyle(YilanCheckboxStyle())
            HStack(spacing: 10) {
                if let saved { caption("已选第 \(saved + 1) 帧") }
                Spacer()
                Button {
                    saved = nil
                    frame = 3
                } label: { Text(verbatim: "重置") }
                    .buttonStyle(YilanActionStyle(.secondary))
                Button { saved = frame } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "photo")
                        Text(verbatim: "选取这一帧")
                    }
                }
                .buttonStyle(YilanActionStyle(.primary))
                .disabled(saved == frame)
            }
        }
        .padding(20)
        .modifier(YilanPanel(radius: 20))
    }

    private var timestamp: String { String(format: "00:04:%02d", 9 + frame) }

    private var options: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 3) {
                title("放映顺序").padding(.bottom, 9)
                ForEach(Self.orders.indices, id: \.self) { index in
                    YilanChoiceRow(title: Self.orders[index], symbol: Self.symbols[index], selected: order == index,
                                   height: 36) { order = index }
                }
            }
            YilanDivider()
            VStack(alignment: .leading, spacing: 6) {
                title("显示").padding(.bottom, 6)
                Toggle(isOn: $light) { Text(verbatim: "环境光").frame(maxWidth: .infinity, alignment: .leading) }
                Toggle(isOn: $reduced) { Text(verbatim: "减弱动态效果").frame(maxWidth: .infinity, alignment: .leading) }
            }
            .toggleStyle(YilanToggleStyle())
            Spacer(minLength: 0)
            YilanDivider()
            VStack(alignment: .leading, spacing: 10) {
                title("移除所选素材")
                caption("只从预览列表移除，保留原文件。")
                HStack(spacing: 8) {
                    Button { clips = Self.samples } label: { Text(verbatim: "恢复") }
                        .buttonStyle(YilanActionStyle(.secondary))
                        .disabled(clips == Self.samples)
                    Button {
                        clips.removeAll { selected.contains($0) }
                        selected.removeAll()
                    } label: { Text(verbatim: "移除 \(selected.count) 段") }
                    .buttonStyle(YilanActionStyle(.destructive, expand: true))
                    .disabled(selected.isEmpty)
                }
                .padding(.top, 6)
            }
        }
        .padding(20)
        .modifier(YilanPanel(radius: 20))
    }
}

/// 程序绘制的独立样片，预览、缩略图与工具响应使用同一个帧号。
private struct CatalogLandscape: View {
    let frame: Int

    var body: some View {
        Canvas { context, size in
            let t = CGFloat(frame) / 6
            // 预览和底片用同一份画布等比填充，圆形与轮廓不随容器拉伸。
            let scale = max(size.width / 440, size.height / 300)
            context.translateBy(x: (size.width - 440 * scale) / 2, y: (size.height - 300 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            let sky = Gradient(colors: [Color(hex: 0x497A89), Color(hex: 0xF3B68B), Color(hex: 0xFFE4B0)])
            context.fill(Path(CGRect(x: 0, y: 0, width: 440, height: 300)),
                         with: .linearGradient(sky, startPoint: .zero, endPoint: CGPoint(x: 0, y: 172)))
            let sun = CGPoint(x: 293 - 42 * t, y: 74 + 65 * t)
            let light = Gradient(colors: [Color(hex: 0xFFD290).opacity(0.82), .clear])
            context.fill(Path(CGRect(x: 0, y: 0, width: 440, height: 180)),
                         with: .radialGradient(light, center: sun, startRadius: 12, endRadius: 125))
            context.fill(Path(ellipseIn: CGRect(x: sun.x - 16, y: sun.y - 16, width: 32, height: 32)),
                         with: .color(Color(hex: 0xFFF3D0)))
            let sea = Gradient(colors: [Color(hex: 0xC19B85), Color(hex: 0x376A73), Color(hex: 0x112E36)])
            context.fill(Path(CGRect(x: 0, y: 171, width: 440, height: 129)),
                         with: .linearGradient(sea, startPoint: CGPoint(x: 0, y: 171), endPoint: CGPoint(x: 0, y: 300)))
            for i in 0..<80 {
                let y = CGFloat(i)
                let x = sun.x + (4 + y * 0.38) * sin(7.23 * y + t)
                let ripple = CGRect(x: x - 9, y: 172 + 1.6 * y, width: 16 + 13 * cos(3.6 * y), height: 1)
                context.fill(Path(ripple), with: .color(Color(hex: 0xFFE6BA).opacity(0.76 - Double(i) / 115)))
            }
            let colors: [UInt32] = [0xA98D80, 0x726E69, 0x445D5B, 0x273F40, 0x102727]
            for (i, color) in colors.enumerated() {
                let left = i.isMultiple(of: 2)
                let depth = CGFloat(i)
                let base = 172 + depth * depth * 6
                let reach = 340 - 44 * depth + (left ? -50 : 50) * t
                var line = Path()
                line.move(to: CGPoint(x: left ? 0 : 440, y: base))
                for step in 0...160 {
                    let ratio = CGFloat(step) / 160
                    let x = reach * ratio
                    let wave = sin(x * 0.041 + depth) * 16 + cos(x * 0.106) * 6 + sin(x * 0.72) * 1.4
                    let height = (71 + 9 * depth + wave) * (1 - ratio)
                    line.addLine(to: CGPoint(x: left ? x : 440 - x, y: base - height))
                }
                line.closeSubpath()
                context.fill(line, with: .color(Color(hex: color)))
            }
        }
    }
}

#Preview("一览 · 原生组件") { YilanCatalog() }
#endif
