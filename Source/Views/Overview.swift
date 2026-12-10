import Combine
import SwiftUI

struct OverviewPage: View {
    let monitor: Monitor
    @ObservedObject var preferences: Preferences
    let device: DeviceInfo
    let archive: MonitoringArchive

    var body: some View {
        OverviewContent(state: monitor.state, device: device, density: preferences.density,
                        cards: preferences.cardOrder.filter { !preferences.hiddenCards.contains($0) },
                        setDensity: { preferences.density = $0 }, select: { preferences.section = $0 },
                        liveRange: preferences.liveRange, cadence: preferences.interval,
                        monitor: monitor, archive: archive)
            .id(preferences.language)
    }
}

struct OverviewContent: View {
    let state: MonitorState
    let device: DeviceInfo
    let density: OverviewDensity
    let cards: [DashboardSection]
    let setDensity: (OverviewDensity) -> Void
    let select: (DashboardSection) -> Void
    var leaders: [ApplicationReading] = []
    var diagnostics: [DiagnosticReading] = []
    var liveRange = 60
    var cadence = 1
    var monitor: Monitor?
    var archive: MonitoringArchive?
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme

    private var palette: MonitorPalette { MonitorPalette(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if let monitor {
                OverviewValue(initial: HeroReading(state), updates: monitor.$state.map(HeroReading.init).removeDuplicates()) { hero($0) }
            } else { hero(HeroReading(state)) }
            HStack {
                Text(lang("实时指标", "Live metrics")).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    ForEach(OverviewDensity.allCases) { mode in
                        Button { setDensity(mode) } label: {
                            if mode == density { Label(mode.title(lang), systemImage: "checkmark") }
                            else { Text(mode.title(lang)) }
                        }
                    }
                    Divider()
                    Button(lang("调整卡片…", "Customize cards…")) { select(.settings) }
                } label: {
                    Label(density.title(lang), systemImage: "square.grid.2x2")
                }
                .fixedSize()
                .accessibilityLabel(lang("总览显示密度", "Overview density"))
            }
            OverviewCardLayout(density: density, spacing: 12) {
                ForEach(cards) { page in
                    if let monitor {
                        OverviewValue(initial: reading(page, state: state),
                                      updates: monitor.$state.map { reading(page, state: $0) }.removeDuplicates()) { value in
                            OverviewCardTile(page: page, density: density, value: value, select: select).equatable()
                        }
                    } else {
                        OverviewCardTile(page: page, density: density, value: reading(page, state: state), select: select)
                    }
                }
            }
            if let monitor {
                let stream = monitor.$state
                    .removeDuplicates { chartKey($0) == chartKey($1) }
                    .map { OverviewTrend($0, range: liveRange, cadence: cadence) }
                OverviewValue(initial: OverviewTrend(state, range: liveRange, cadence: cadence), updates: stream) {
                    utilization($0)
                }
                .id(liveRange * 10 + cadence)
            } else { utilization(OverviewTrend(state, range: liveRange, cadence: cadence)) }
            OverviewSummaryLayout(spacing: 12) {
                if let monitor {
                    OverviewValue(initial: HardwareReading(state), updates: monitor.$state.map(HardwareReading.init).removeDuplicates()) {
                        hardwareStatus($0)
                    }
                } else { hardwareStatus(HardwareReading(state)) }
                if let archive {
                    OverviewValue(initial: Self.counts(archive.readings), updates: archive.$readings.map(Self.counts).removeDuplicates()) {
                        diagnosticsSummary($0)
                    }
                } else { diagnosticsSummary(Self.counts(diagnostics)) }
                if let monitor {
                    let stream = monitor.$state
                        .removeDuplicates { $0.applicationScanTime == $1.applicationScanTime }
                        .map { OverviewLeader.ranking($0.applications ?? []) }
                        .removeDuplicates()
                    OverviewValue(initial: OverviewLeader.ranking(state.applications ?? []), updates: stream) {
                        topApps($0)
                    }
                } else { topApps(leaders.map(OverviewLeader.init)) }
            }
            if cards.isEmpty {
                Button(lang("显示总览卡片…", "Show overview cards…")) { select(.settings) }
                    .buttonStyle(.bordered)
            }
        }
        .padding(21)
    }

    private func chartKey(_ reading: MonitorState) -> (Int?, Bool, Int?) {
        let interval = max(2, cadence, liveRange / 100)
        return (reading.time.map { Int($0 / Double(interval)) }, reading.isPaused, reading.history.last?.segment)
    }

    private func utilization(_ trend: OverviewTrend) -> some View {
        ArchivePanel(lang("实时综合走势", "Live system trends")) {
            HStack(spacing: 10) {
                Label("CPU", systemImage: "circle.fill").foregroundStyle(palette.blue)
                Label("GPU", systemImage: "circle.fill").foregroundStyle(palette.violet)
                Label(lang("内存", "Memory"), systemImage: "circle.fill").foregroundStyle(palette.mint)
            }
            .font(.caption2.weight(.semibold))
            MetricPlot(series: [PlotSeries(id: "CPU", color: palette.blue, points: trend.cpu, maximumGap: trend.gap),
                                PlotSeries(id: "GPU", color: palette.violet, points: trend.gpu, maximumGap: max(12, trend.gap)),
                                PlotSeries(id: lang("内存", "Memory"), color: palette.mint, points: trend.memory, maximumGap: trend.gap)],
                       end: trend.end, duration: Double(liveRange), ceiling: 100,
                       height: density == .compact ? 126 : 168, summary: density == .detailed, fixedCeiling: true,
                       precision: { $0.formatted(.number.precision(.fractionLength(2))) + " %" },
                       format: { MetricFormat.percent($0 / 100, language: lang) })
        }
    }

    private func hardwareStatus(_ hardware: HardwareReading) -> some View {
        ArchivePanel(lang("硬件状态", "Hardware")) {
            MetricRow("CPU", HistoryMetric.cpuTemp.display(hardware.cpu, lang))
            MetricRow("GPU", HistoryMetric.gpuTemp.display(hardware.gpu, lang))
            MetricRow(lang("风扇", "Fan"), hardware.fanCount == 0 ? lang("设备报告 0 个", "Device reports none")
                      : HistoryMetric.fan.display(hardware.fan, lang))
            MetricRow(lang("整机功耗", "System power"), hardware.paused ? lang("已暂停", "Paused")
                      : HistoryMetric.systemPower.display(hardware.watts, lang))
            if let date = hardware.date {
                Text(lang("采样", "Sampled") + " " + lang.date(date, date: .omitted, time: .standard))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Button(lang("查看传感器", "View sensors")) { select(.sensors) }
                .buttonStyle(.link)
        }
    }

    private static func counts(_ readings: [DiagnosticReading]) -> [DiagnosticLevel: Int] {
        readings.isEmpty ? [:] : Dictionary(grouping: readings, by: \.level).mapValues(\.count)
    }

    private func diagnosticsSummary(_ counts: [DiagnosticLevel: Int]) -> some View {
        ArchivePanel(lang("系统诊断", "Diagnostics")) {
            ForEach(DiagnosticLevel.allCases) { level in
                MetricRow(level.title(lang), counts.isEmpty ? nil : (counts[level] ?? 0).formatted(.number.locale(lang.locale)))
            }
            Button(lang("查看诊断", "View diagnostics")) { select(.diagnostics) }
                .buttonStyle(.link)
        }
    }

    private func topApps(_ leaders: [OverviewLeader]) -> some View {
        ArchivePanel(lang("CPU 占用最高的应用", "Top CPU users")) {
            if leaders.isEmpty {
                Text(lang("等待进程采样", "Waiting for process observations")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(leaders) { app in
                MetricRow(app.name, app.cpu.map { MetricFormat.percent($0, language: lang) })
                    .help(app.name)
            }
            Button(lang("查看进程与应用", "View processes and apps")) { select(.applications) }
                .buttonStyle(.link)
        }
    }

    private func hero(_ reading: HeroReading) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                OpenNativeAppIcon(size: 44)
                VStack(alignment: .leading, spacing: 5) {
                    Text(lang("系统总览", "System overview"))
                        .font(.system(size: 29, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.72)
                        .accessibilityAddTraits(.isHeader)
                    Text(lang("设备名称", "Computer name") + "  " + (device.name ?? lang.unavailable))
                        .font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        .lineLimit(1).help(device.model ?? "")
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 6) {
                    Label(reading.paused ? lang("已暂停", "Paused") : lang("监控中", "Live"),
                          systemImage: reading.paused ? "pause.circle.fill" : "circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(reading.paused ? palette.amber : palette.mint)
                    Text(reading.thermal.map { lang("热状态 · ", "Thermal · ") + lang.thermal($0) }
                         ?? lang("热状态不可用", "Thermal unavailable"))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Rectangle().fill(palette.border).frame(height: 1)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 113), spacing: 10, alignment: .leading)], spacing: 10) {
                deviceField(lang("Mac 型号标识", "Mac model identifier"), device.model ?? lang.unavailable)
                deviceField(lang("芯片", "Chip"), device.chip ?? lang.unavailable)
                deviceField(lang("物理内存", "Physical memory"), MetricFormat.memory(device.memory, language: lang))
                deviceField(lang("系统版本", "System"), device.system)
                deviceField(lang("运行时间", "Uptime"), MetricFormat.uptime(reading.uptime, lang))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(palette.border) }
    }

    private func deviceField(_ title: String, _ reading: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(reading).font(.caption.weight(.semibold)).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func reading(_ page: DashboardSection, state: MonitorState) -> OverviewReading {
        func metric(_ key: HistoryMetric) -> String { key.display(key.value(from: state), lang) }
        switch page {
        case .cpu:
            return OverviewReading(value: state.cpu.map { MetricFormat.percent($0, language: lang) } ?? "—",
                           caption: lang("总使用率", "Total usage"), secondary: metric(.cpuTemp), emphasis: .blue, progress: state.cpu)
        case .gpu:
            return OverviewReading(value: state.gpu.map { MetricFormat.percent($0, language: lang) } ?? "—",
                           caption: lang("设备使用率", "Device usage"), secondary: metric(.gpuTemp), emphasis: .violet, progress: state.gpu)
        case .memory:
            return OverviewReading(value: state.memory.map { MetricFormat.percent($0.fraction, language: lang) } ?? "—",
                           caption: state.memory.map { MetricFormat.memory($0.used, language: lang) + " / " + MetricFormat.memory($0.total, language: lang) } ?? lang.unavailable,
                           secondary: state.memory?.pressure.map(lang.pressure), emphasis: .mint, progress: state.memory?.fraction)
        case .storage:
            return OverviewReading(value: state.disk.map { MetricFormat.percent($0.fraction, language: lang) } ?? "—",
                           caption: state.disk.map { lang("可用 ", "Free ") + MetricFormat.bytes($0.available, language: lang) } ?? lang.unavailable,
                           secondary: lang("SSD 温度 ", "SSD temp ") + metric(.ssdTemp), emphasis: .amber, progress: state.disk?.fraction)
        case .network:
            return OverviewReading(value: state.network.map { MetricFormat.speed($0.incoming, language: lang) } ?? "—",
                           caption: lang("下载", "Download"), secondary: lang("上传 ", "Upload ") + metric(.upload), emphasis: .blue)
        case .sensors:
            return OverviewReading(value: state.hardware.cpuTemperature.map { HistoryMetric.cpuTemp.display($0, lang) } ?? "—",
                           caption: lang("CPU 传感器均值", "CPU sensor mean"), secondary: lang("GPU ", "GPU ") + metric(.gpuTemp), emphasis: .amber)
        default:
            return OverviewReading(value: !state.isPaused ? state.hardware.systemWatts.map { HistoryMetric.systemPower.display($0, lang) } ?? "—" : "—",
                           caption: lang("整机功耗", "System power"), secondary: lang("封装 ", "Package ") +
                           state.hardware.packageDisplay(lang, paused: state.isPaused), emphasis: .violet)
        }
    }

}

private enum OverviewTint: Equatable {
    case blue, violet, mint, amber
    func color(_ palette: MonitorPalette) -> Color {
        switch self {
        case .blue: palette.blue
        case .violet: palette.violet
        case .mint: palette.mint
        case .amber: palette.amber
        }
    }
}

private struct OverviewReading: Equatable {
    let value: String
    let caption: String
    let secondary: String?
    let emphasis: OverviewTint
    var progress: Double? = nil
}


private struct OverviewCardTile: View, Equatable {
    let page: DashboardSection
    let density: OverviewDensity
    let value: OverviewReading
    let select: (DashboardSection) -> Void
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    private var palette: MonitorPalette { MonitorPalette(dark: scheme == .dark) }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.page == rhs.page && lhs.density == rhs.density && lhs.value == rhs.value
    }

    var body: some View {
        Button { select(page) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: page.icon).foregroundStyle(value.emphasis.color(palette))
                        .frame(width: 24, height: 24)
                        .background(value.emphasis.color(palette).opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                    Text(page == .sensors ? lang("温度", "Temperature") : page.title(lang))
                        .font(.caption.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(value.value).font(.system(size: density == .compact ? 28 : 31, weight: .semibold))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.52)
                    .foregroundStyle(value.value == "—" ? Color.secondary : Color.primary)
                Text(value.caption).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                if density == .detailed || page == .network || page == .power || page == .sensors {
                    Text(value.secondary ?? " ").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
                Spacer(minLength: 0)
                if let progress = value.progress {
                    Canvas { context, size in
                        let bounds = CGRect(origin: .zero, size: size)
                        context.fill(Path(roundedRect: bounds, cornerRadius: 1.5), with: .color(palette.border))
                        let fill = CGRect(x: 0, y: 0, width: size.width * min(1, max(0, progress)), height: size.height)
                        context.fill(Path(roundedRect: fill, cornerRadius: 1.5), with: .color(value.emphasis.color(palette)))
                    }.frame(height: 3).accessibilityHidden(true)
                } else { Color.clear.frame(height: 3).accessibilityHidden(true) }
            }
            .padding(12)
            .frame(height: density.cardHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(lang("打开详细监控", "Open detailed monitoring"))
    }
}

private struct OverviewCardLayout: Layout {
    let density: OverviewDensity
    let spacing: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? 780
        let rows = density.balancedRows(cardCount: subviews.count, width: width, spacing: spacing).count
        return CGSize(width: width, height: Double(rows) * density.cardHeight + Double(max(0, rows - 1)) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var index = 0
        var y = bounds.minY
        for count in density.balancedRows(cardCount: subviews.count, width: bounds.width, spacing: spacing) {
            let width = (bounds.width - Double(count - 1) * spacing) / Double(count)
            var x = bounds.minX
            for _ in 0..<count {
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: width, height: density.cardHeight))
                x += width + spacing
                index += 1
            }
            y += density.cardHeight + spacing
        }
    }
}

struct AboutPage: View {
    let store: HistoryStore
    @Environment(\.appLanguage) private var lang
    @State private var bytes: UInt64?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                OpenNativeAppIcon(size: 42)
                ArchiveTitle(lang("关于软件", "About"))
            }
            ArchivePanel("OpenNative Monitor") {
                MetricRow(lang("开发者", "Developer"), "OpenNativeLab")
                MetricRow(lang("版本", "Version"), Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
                MetricRow(lang("构建号", "Build number"), Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
                path(lang("当前应用路径", "Running app path"), Bundle.main.bundleURL.path)
            }
            ArchivePanel(lang("本地数据", "Local data")) {
                MetricRow(lang("实际数据库占用", "Allocated database space"), bytes.map { MetricFormat.bytes($0, language: lang) })
                path(lang("数据库路径", "Database path"), store.url.path)
                Button { Task { bytes = await store.allocatedBytes() } } label: {
                    Label(lang("刷新大小", "Refresh size"), systemImage: "arrow.clockwise")
                }
            }
        }
        .padding(21)
        .task { bytes = await store.allocatedBytes() }
    }

    private func path(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.caption.monospaced()).textSelection(.enabled)
        }
    }
}

private struct OverviewValue<Value: Equatable, Updates: Publisher, Content: View>: View
where Updates.Output == Value, Updates.Failure == Never {
    @State private var value: Value
    let updates: Updates
    let content: (Value) -> Content

    init(initial: Value, updates: Updates, @ViewBuilder content: @escaping (Value) -> Content) {
        _value = State(initialValue: initial)
        self.updates = updates
        self.content = content
    }

    var body: some View {
        content(value).onReceive(updates) { if value != $0 { value = $0 } }
    }
}

private struct HeroReading: Equatable {
    let paused: Bool
    let thermal: ProcessInfo.ThermalState?
    let uptime: TimeInterval?

    init(_ state: MonitorState) {
        paused = state.isPaused
        thermal = state.thermal
        uptime = state.uptime.map { floor($0 / 60) * 60 }
    }
}

private struct HardwareReading: Equatable {
    let cpu: Double?
    let gpu: Double?
    let fanCount: Int?
    let fan: Double?
    let watts: Double?
    let date: Date?
    let paused: Bool

    init(_ state: MonitorState) {
        let hardware = state.hardware
        cpu = hardware.cpuTemperature
        gpu = hardware.gpuTemperature
        fanCount = hardware.fanCount
        fan = hardware.fans.compactMap(\.rpm).max()
        watts = hardware.systemWatts
        date = hardware.measurementDate
        paused = state.isPaused
    }
}

private struct OverviewLeader: Identifiable, Equatable {
    let id: String
    let name: String
    let cpu: Double?

    init(_ reading: ApplicationReading) {
        id = reading.id
        name = reading.identity.name
        cpu = reading.cpu
    }

    static func ranking(_ readings: [ApplicationReading]) -> [Self] {
        readings.filter { $0.cpu != nil }.sorted {
            let first = $0.cpu ?? 0
            let second = $1.cpu ?? 0
            return first == second ? $0.id < $1.id : first > second
        }.prefix(4).map(Self.init)
    }
}

private struct OverviewSummaryLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 805
        let columns = width >= 805 ? max(1, subviews.count) : 1
        let cell = max(0, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        let heights = subviews.map { $0.sizeThatFits(.init(width: cell, height: nil)).height }
        let height = columns == 1 ? heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * spacing : heights.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width
        let columns = width >= 805 ? max(1, subviews.count) : 1
        let cell = max(0, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        let cellProposal = ProposedViewSize(width: cell, height: nil)
        var x = bounds.minX
        var y = bounds.minY
        for item in subviews {
            item.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: cellProposal)
            if columns == 1 { y += item.sizeThatFits(cellProposal).height + spacing }
            else { x += cell + spacing }
        }
    }
}

private struct OverviewTrend: Equatable {
    let cpu: [PlotReading]
    let gpu: [PlotReading]
    let memory: [PlotReading]
    let end: Date
    let gap: TimeInterval

    init(_ state: MonitorState, range: Int, cadence: Int) {
        let limit = state.history.last?.time ?? 0
        let interval = Double(max(1, range / 100))
        gap = max(Double(cadence) * 2 + 0.25, interval * 2.1)
        end = state.history.last?.date ?? .now
        var cpu = OverviewSeries(bucket: interval, sourceGap: Double(cadence) * 2 + 0.25)
        var gpu = OverviewSeries(bucket: interval, sourceGap: 12)
        var ram = OverviewSeries(bucket: interval, sourceGap: Double(cadence) * 2 + 0.25)
        for sample in state.history.drop(while: { limit - $0.time > Double(range) }) {
            cpu.add(sample.cpu, sample)
            if sample.freshGPU { gpu.add(sample.gpu, sample) }
            ram.add(sample.memory, sample)
        }
        self.cpu = cpu.points
        self.gpu = gpu.points
        self.memory = ram.points
    }
}

private struct OverviewSeries {
    let bucket: Double
    let sourceGap: Double
    private var lastTime: Double?
    private var lastSegment: Int?
    private var displaySegment = 0
    private var pointsStorage: [PlotReading] = []
    var points: [PlotReading] { pointsStorage }

    init(bucket: Double, sourceGap: Double) {
        self.bucket = bucket
        self.sourceGap = sourceGap
    }

    mutating func add(_ fraction: Double?, _ sample: MetricPoint) {
        guard let fraction else {
            if lastTime != nil {
                pointsStorage.append(PlotReading(date: sample.date, value: nil, segment: displaySegment))
                displaySegment += 1
            }
            lastTime = nil
            return
        }
        if lastSegment != sample.segment || (lastTime.map { sample.time - $0 > sourceGap } ?? false) {
            displaySegment += 1
        }
        lastSegment = sample.segment
        let value = fraction * 100
        let key = floor(sample.time / bucket)
        if let lastTime, let previous = pointsStorage.last, previous.segment == displaySegment,
           floor(lastTime / bucket) == key, bucket > 1 {
            let count = previous.count + 1
            let mean = ((previous.value ?? value) * Double(previous.count) + value) / Double(count)
            pointsStorage[pointsStorage.count - 1] = PlotReading(date: sample.date, value: mean, segment: displaySegment,
                                                                  minimum: min(previous.minimum ?? value, value),
                                                                  maximum: max(previous.maximum ?? value, value), count: count)
        } else {
            pointsStorage.append(PlotReading(date: sample.date, value: value, segment: displaySegment, minimum: value, maximum: value))
        }
        lastTime = sample.time
    }
}
