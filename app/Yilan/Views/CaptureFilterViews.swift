import SwiftUI

/// 筛选面板里「拍摄信息」一组（v0.7 FL，设计稿 415–419 的 .fgrp / .frow / .fbody / .fli）：
/// 读取中是一行进度；读完是五个分区，各占收起的一行，点一下在原地展开（同一时间只展开一个）。
/// 哪个分区展开、「还有 N 项」、哪些月份展开都是视图自己的状态，面板一出现就重置（FL-30）
struct CaptureFilterGroup: View {
    let table: FactsTable
    let type: MediaFilter
    /// 生效的条件（暂时不起作用的值不在里面，FL-122、FL-123）
    let filter: BrowseFilter
    let facets: FilterFacets
    let progress: BrowserModel.CaptureProgress?
    let onToggle: (CaptureValue) -> Void
    let onMonth: ([Int32]) -> Void
    /// 展开一个分区、排好之后：参数是它在滚动内容里的位置（FilterScroll.space），面板按它滚到露出来（FL-32）
    var onExpand: (CGRect) -> Void = { _ in }

    @State private var open: CapturePartition?
    /// 刚点开、还等着排好位置再滚的分区（FL-32）
    @State private var pendingScroll: CapturePartition?
    @State private var showAll: Set<CapturePartition> = []
    @State private var openMonths: Set<Int32> = []
    /// 打开面板那一刻定下来的：拍摄日期按月折叠（超过 14 天），面板开着期间不变（FL-58、FL-116）
    @State private var byMonth: Bool?

    private var values: PartitionValues { table.available[type] ?? PartitionValues() }

    var body: some View {
        let partitions = CapturePanel.partitions(values, effective: filter)
        if progress != nil || !partitions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("拍摄信息", comment: "筛选面板：一组的小标题（英文全大写显示）")
                        .textCase(.uppercase)
                        .font(.system(size: 10.5, weight: .semibold)).tracking(0.63).foregroundStyle(Theme.text3)
                    Spacer()
                    if progress == nil, filter.activeCaptureKinds > 0 {
                        Text("\(filter.activeCaptureKinds) 项生效", comment: "筛选面板「拍摄信息」小标题右边：生效的分区数")
                            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(Theme.text2)
                    }
                }
                VStack(spacing: 0) {
                    if let progress {
                        CaptureLoadingRow(progress: progress)
                    } else {
                        ForEach(Array(partitions.enumerated()), id: \.element) { index, p in
                            if index > 0 { divider }
                            partition(p).id(p)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.055)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .onAppear {
                // 截图（--shot-capture-open）：面板出来后照点一下那一行的路子展开，滚动也走 FL-32 的同一条路
                if let p = ShotHooks.captureOpen.flatMap(CapturePartition.init), open == nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { if open == nil { toggle(p) } }
                }
                if byMonth == nil { byMonth = values.days.count > CapturePanel.dayLimit }
                // 有选中的天的月份自动展开（FL-61）
                openMonths = Set(CapturePanel.months(Array(values.days)).filter { m in m.days.contains(where: filter.captureDay.days.contains) }.map(\.id))
            }
        }
    }

    /// 点一下分区那一行：展开（同一时间只展开一个）或收起；展开时滚到露出来（FL-32）
    private func toggle(_ p: CapturePartition) {
        withAnimation(.easeOut(duration: 0.15)) { open = open == p ? nil : p }
        pendingScroll = open
    }

    private var divider: some View { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }

    @ViewBuilder
    private func partition(_ p: CapturePartition) -> some View {
        VStack(spacing: 0) {
            CaptureRowHeader(title: p.title, value: CapturePanel.value(p, filter, table: table), open: open == p) { toggle(p) }
            if open == p {
                partitionBody(p)
                    .padding(EdgeInsets(top: 2, leading: 11, bottom: 11, trailing: 10))
            }
        }
        // 展开后的位置排好了（布局的值是最终的，不跟着展开动画走）才滚（FL-32）
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(FilterScroll.space)) } action: { frame in
            guard pendingScroll == p, open == p else { return }
            pendingScroll = nil
            onExpand(frame)
        }
    }
}

/// 收起的一行（.frow）：左边分区名，右边当前选了什么（没选是灰色的「不限」），最右小箭头（展开时转向下）
struct CaptureRowHeader: View {
    let title: String
    let value: String?
    let open: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(verbatim: title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
                Spacer(minLength: 8)
                Group {
                    if let value { Text(verbatim: value).fontWeight(.medium).foregroundStyle(.white) } else { Text("不限").foregroundStyle(Theme.text3) }
                }
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(open ? Color.white : Theme.text3)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .frame(width: 11, height: 11)
            }
            .padding(.leading, 11)
            .padding(.trailing, 9)
            .frame(height: 31)
            .background(hover ? Color.white.opacity(0.07) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityValue(Text(verbatim: value ?? String(localized: "不限")))
    }
}

/// 读取中的一行（.fload）：「正在读取拍摄信息…」、进度条、「320 / 1,200」（FL-04）
struct CaptureLoadingRow: View {
    let progress: BrowserModel.CaptureProgress

    var body: some View {
        HStack(spacing: 9) {
            Text("正在读取拍摄信息…", comment: "筛选面板：拍摄信息还没读完").font(.system(size: 12)).foregroundStyle(Theme.text2)
                .lineLimit(1).fixedSize()
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(Color.white.opacity(0.6))
                        .frame(width: geo.size.width * CGFloat(progress.done) / CGFloat(max(progress.total, 1)))
                }
            }
            .frame(height: 3)
            Text(verbatim: "\(Formatting.count(progress.done)) / \(Formatting.count(progress.total))")
                .font(Theme.mono(10.5)).foregroundStyle(Theme.text3).fixedSize()
        }
        .padding(.horizontal, 11)
        .frame(height: 31)
    }
}

// MARK: - 展开后的内容

extension CaptureFilterGroup {
    @ViewBuilder
    fileprivate func partitionBody(_ p: CapturePartition) -> some View {
        switch p {
        case .day: dayList
        case .camera: nameList(.camera)
        case .lens: nameList(.lens)
        case .focal: focalChips
        case .orientation: orientationChips
        }
    }

    private var noInfo: String { String(localized: "无记录", comment: "筛选面板：每个分区末尾的选项") }

    // MARK: 拍摄日期（FL-56 至 FL-62）

    /// 列出的天：当前类型下有的，加上选中、但哪个类型下都没有文件了的（FL-22）
    private var listedDays: [Int32] {
        let all = table.available[.all]?.days ?? []
        return Array(values.days.union(filter.captureDay.days.filter { !all.contains($0) })).sorted()
    }

    @ViewBuilder
    private var dayList: some View {
        let days = listedDays
        let withYear = CapturePanel.spansYears(days)
        let selected = filter.captureDay.days
        VStack(spacing: 0) {
            if byMonth == true {
                ForEach(CapturePanel.months(days)) { month in
                    let isOpen = openMonths.contains(month.id)
                    CaptureListRow(check: CapturePanel.check(month, selected: selected), disclosure: isOpen,
                                   title: DayText.month(month.id),
                                   count: month.days.reduce(0) { $0 + (facets.dayCounts[$1] ?? 0) },
                                   onDisclosure: { openMonths.formSymmetricDifference([month.id]) }) { onMonth(month.days) }
                    if isOpen {
                        ForEach(month.days, id: \.self) { day in
                            CaptureListRow(check: selected.contains(day) ? .all : .none, indent: true,
                                           title: DayText.full(day, withYear: withYear), count: facets.dayCounts[day] ?? 0) {
                                onToggle(.day(day))
                            }
                        }
                    }
                }
            } else {
                ForEach(days, id: \.self) { day in
                    CaptureListRow(check: selected.contains(day) ? .all : .none, title: DayText.full(day, withYear: withYear),
                                   count: facets.dayCounts[day] ?? 0) { onToggle(.day(day)) }
                }
            }
            if values.noDay || filter.captureDay.none {
                CaptureListRow(check: filter.captureDay.none ? .all : .none, title: noInfo, count: facets.noDayCount,
                               dimTitle: true) { onToggle(.dayNone) }
            }
        }
    }

    // MARK: 相机、镜头（FL-46 至 FL-52）

    @ViewBuilder
    private func nameList(_ p: CapturePartition) -> some View {
        let isCamera = p == .camera
        let criterion = isCamera ? filter.camera : filter.lens
        let ids = isCamera ? table.cameraIDs : table.lensIDs
        let names = isCamera ? table.cameraNames : table.lensNames
        let counts = isCamera ? facets.cameraCounts : facets.lensCounts
        let order = CapturePanel.order(isCamera ? values.cameras : values.lenses, names: names)
        let selectedIDs = Set(criterion.names.compactMap { ids[$0] })
        let (rows, more) = CapturePanel.rows(order: order, selected: selectedIDs, expanded: showAll.contains(p))
        // 选中、但当前类型下没有的（文件删光了）：数量 0，留到取消（FL-22）
        let shown = Set(order)
        let gone = criterion.names.filter { ids[$0].map { !shown.contains($0) } ?? true }.sorted()
        VStack(spacing: 0) {
            ForEach(rows, id: \.self) { id in
                let name = names[Int(id)]
                CaptureListRow(check: selectedIDs.contains(id) ? .all : .none, title: name, count: counts[id] ?? 0) {
                    onToggle(isCamera ? .camera(name) : .lens(name))
                }
            }
            ForEach(gone, id: \.self) { key in
                let name = criterion.display[key] ?? key
                CaptureListRow(check: .all, title: name, count: 0) { onToggle(isCamera ? .camera(name) : .lens(name)) }
            }
            if more > 0 || showAll.contains(p) && order.count > CapturePanel.listLimit {
                CaptureMoreRow(more: more) { showAll.formSymmetricDifference([p]) }
            }
            let noneOn = criterion.none
            if (isCamera ? values.noCamera : values.noLens) || noneOn {
                CaptureListRow(check: noneOn ? .all : .none, title: noInfo,
                               count: isCamera ? facets.noCameraCount : facets.noLensCount, dimTitle: true) {
                    onToggle(isCamera ? .cameraNone : .lensNone)
                }
            }
        }
    }

    // MARK: 焦距、方向（FL-53、FL-63）：胶囊，固定顺序，只列当前类型下有的

    private var focalChips: some View {
        let all = table.available[.all]?.bands ?? []
        let bands = FocalBand.allCases.filter { values.bands.contains($0) || (filter.focal.bands.contains($0) && !all.contains($0)) }
        return FlowLayout(spacing: 6) {
            ForEach(bands, id: \.self) { band in
                let count = facets.bandCounts[band] ?? 0
                FilterChip(title: Text(verbatim: band.chipTitle), count: Formatting.count(count),
                           selected: filter.focal.bands.contains(band), enabled: true, dimmed: count == 0) { onToggle(.band(band)) }
            }
            if values.noBand || filter.focal.none {
                FilterChip(title: Text(verbatim: noInfo), count: Formatting.count(facets.noBandCount),
                           selected: filter.focal.none, enabled: true, dimmed: facets.noBandCount == 0) { onToggle(.bandNone) }
            }
        }
    }

    private var orientationChips: some View {
        let all = table.available[.all]?.orientations ?? []
        let list = Orientation.allCases.filter {
            values.orientations.contains($0) || (filter.orientation.selected.contains($0) && !all.contains($0))
        }
        return FlowLayout(spacing: 6) {
            ForEach(list, id: \.self) { o in
                let count = facets.orientationCounts[o] ?? 0
                FilterChip(title: Text(Image(systemName: o.symbol)) + Text(verbatim: " " + o.title), count: Formatting.count(count),
                           selected: filter.orientation.selected.contains(o), enabled: true, dimmed: count == 0) {
                    onToggle(.orientation(o))
                }
            }
        }
    }
}

extension Orientation {
    /// 胶囊前的小图标（设计稿 land / port / sq）
    var symbol: String {
        switch self {
        case .landscape: "rectangle"
        case .portrait: "rectangle.portrait"
        case .square: "square"
        }
    }
}

// MARK: - 列表的一行（.fli）

/// 勾选框 + 名字 + 数量；数量是 0 的变淡、仍可以点（FL-35）。名字放不下从中间省略，悬停提示全名（FL-48）
struct CaptureListRow: View {
    let check: CapturePanel.MonthCheck
    var indent = false
    /// 不为 nil：月份前的小箭头（true = 展开）
    var disclosure: Bool? = nil
    let title: String
    let count: Int
    var dimTitle = false
    var onDisclosure: () -> Void = {}
    let action: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Button(action: action) { CaptureCheckbox(check: check) }.buttonStyle(.plain)
            if let disclosure {
                Button(action: onDisclosure) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.text3)
                        .rotationEffect(.degrees(disclosure ? 90 : 0))
                        .frame(width: 10, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, -2)
            }
            Button(action: disclosure == nil ? action : onDisclosure) {
                HStack(spacing: 8) {
                    Text(verbatim: title)
                        .font(.system(size: 12))
                        .foregroundStyle(dimTitle ? Theme.text2 : .white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(verbatim: Formatting.count(count)).font(Theme.mono(10.5)).foregroundStyle(Theme.text3).fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: title))
        }
        .padding(.leading, indent ? 23 : 0)
        .frame(height: 27)
        .opacity(count == 0 && check == .none ? 0.38 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(check == .all ? [.isButton, .isSelected] : .isButton)
    }
}

/// 勾选框（.cb）：14 × 14，圆角 4.5；选中强调色加勾，部分选中强调色加横线（FL-60）
struct CaptureCheckbox: View {
    let check: CapturePanel.MonthCheck

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .fill(check == .none ? Color.clear : Theme.accent)
            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                .strokeBorder(Color.white.opacity(check == .none ? 0.3 : 0), lineWidth: 1)
            if check != .none {
                Image(systemName: check == .all ? "checkmark" : "minus")
                    .font(.system(size: 8, weight: .heavy))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: 14, height: 14)
        .contentShape(Rectangle())
    }
}

/// 「还有 N 项」/「收起」（FL-50、FL-51）：蓝色，前面一个小箭头
struct CaptureMoreRow: View {
    let more: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: more > 0 ? "chevron.down" : "chevron.up")
                    .font(.system(size: 8.5, weight: .semibold))
                    .frame(width: 14)
                Text(more > 0 ? String(localized: "还有 \(more) 项", comment: "筛选面板：相机、镜头长列表没列出来的个数")
                     : String(localized: "收起", comment: "筛选面板：相机、镜头长列表展开后"))
                    .font(.system(size: 12, weight: .medium))
                Spacer()
            }
            .foregroundStyle(Theme.link)
            .frame(height: 27)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
