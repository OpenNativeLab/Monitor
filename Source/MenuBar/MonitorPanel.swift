import AppKit
import Combine
import SwiftUI

enum MetricFormat {
    static func percent(_ value: Double, language: AppLanguage = .system) -> String {
        value.formatted(.percent.precision(.fractionLength(0)).locale(language.locale))
    }

    static func bytes(_ bytes: UInt64, language: AppLanguage = .system) -> String {
        decimalBytes(bytes, locale: language.locale)
    }

    private static func decimalBytes(_ bytes: UInt64, locale: Locale) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB", "EB"]
        var amount = Double(bytes)
        var unit = 0
        while amount >= 1000, unit < units.count - 1 {
            amount /= 1000
            unit += 1
        }
        let precision = unit == 0 ? 0 : 2
        return amount.formatted(.number.precision(.fractionLength(0...precision)).locale(locale)) + " " + units[unit]
    }

    static func memory(_ bytes: UInt64, language: AppLanguage = .system) -> String {
        let value = Double(bytes) / 1_073_741_824
        return "\(value.formatted(.number.precision(.fractionLength(0...2)).locale(language.locale))) GiB"
    }

    static func speed(_ bytes: Double, language: AppLanguage = .system) -> String {
        let (value, unit): (Double, String)
        switch bytes {
        case 1_000_000_000...: (value, unit) = (bytes / 1_000_000_000, "GB/s")
        case 1_000_000...: (value, unit) = (bytes / 1_000_000, "MB/s")
        case 1_000...: (value, unit) = (bytes / 1_000, "KB/s")
        default: (value, unit) = (bytes, "B/s")
        }
        return "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(unit)"
    }

    static func uptime(_ seconds: TimeInterval?, _ lang: AppLanguage) -> String {
        guard let seconds else { return lang.unavailable }
        let minutes = Int(seconds) / 60
        let days = minutes / 1440
        let hours = minutes / 60 % 24
        return days > 0 ? lang("\(days) 天 \(hours) 小时", "\(days) d \(hours) h") :
            lang("\(hours) 小时 \(minutes % 60) 分", "\(hours) h \(minutes % 60) m")
    }
}

enum LabeledMenuTitle {
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)

    static func make(items: [StatusMetric], readings: [String],
                     accent: ((StatusMetric) -> NSColor)? = nil) -> NSAttributedString {
        let title = NSMutableAttributedString(string: "")
        for (item, reading) in zip(items, readings) {
            var attributes: [NSAttributedString.Key: Any] = [.font: font]
            if let accent { attributes[.foregroundColor] = accent(item) }
            let separator = title.length == 0 ? "" : "  "
            let padding = String(repeating: "\u{2007}", count: max(0, 4 - reading.count))
            title.append(NSAttributedString(string: separator + item.symbol + " " + padding + reading,
                                            attributes: attributes))
        }
        return title
    }

    static func statusLength(iconWidth: CGFloat) -> CGFloat {
        let widest = make(items: StatusMode.labeled.items(inOrder: []),
                          readings: ["100%", "100%", "100%"])
        return ceil(widest.size().width + iconWidth + 12)
    }
}

struct MonitorPalette {
    let dark: Bool
    var canvas: Color { dark ? Color(red: 0.063, green: 0.078, blue: 0.10) : Color(red: 0.94, green: 0.956, blue: 0.97) }
    var card: Color { dark ? Color(red: 0.10, green: 0.12, blue: 0.15) : .white }
    var border: Color { dark ? .white.opacity(0.09) : Color(red: 0.85, green: 0.89, blue: 0.93) }
    var blue: Color { dark ? Color(red: 0.41, green: 0.76, blue: 1) : Color(red: 0.07, green: 0.39, blue: 0.69) }
    var mint: Color { dark ? Color(red: 0.36, green: 0.88, blue: 0.70) : Color(red: 0.0, green: 0.45, blue: 0.33) }
    var violet: Color { dark ? Color(red: 0.77, green: 0.66, blue: 1) : Color(red: 0.42, green: 0.29, blue: 0.67) }
    var amber: Color { dark ? Color(red: 1, green: 0.74, blue: 0.40) : Color(red: 0.59, green: 0.32, blue: 0.02) }
}

struct MetricRow: View {
    @Environment(\.appLanguage) private var lang
    let label: String
    let value: String?

    init(_ label: String, _ value: String?) {
        self.label = label
        self.value = value
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(value ?? lang.unavailable)
                .fontWeight(.medium)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value ?? lang.unavailable)
    }
}

struct MonitorPanel: View {
    let monitor: Monitor
    @ObservedObject var preferences: Preferences
    let size: CGSize
    let device: DeviceInfo
    let archive: MonitoringArchive
    let store: HistoryStore
    let openDashboard: () -> Void
    let openMini: () -> Void
    let openSettings: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var lang: AppLanguage { preferences.language }

    private var palette: MonitorPalette { MonitorPalette(dark: scheme == .dark) }

    var body: some View {
        VStack(spacing: 0) {
            header
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            ScrollView {
                MenuDashboardBody(monitor: monitor, archive: archive, store: store, range: $preferences.menuRange,
                                  ranking: $preferences.menuRanking, columns: size.width >= 408 ? 3 : 2)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(minHeight: 0, maxHeight: .infinity)
            .accessibilityIdentifier("menu-dashboard-scroll")
            Divider()
            footer
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("menu-dashboard-footer")
        }
        .frame(width: size.width, height: size.height)
        .background(palette.canvas)
        .environment(\.appLanguage, lang)
        .environment(\.locale, lang.locale)
    }

    private var header: some View {
        HStack(spacing: 11) {
            OpenNativeAppIcon(size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text("OpenNative Monitor").font(.system(size: 18, weight: .semibold))
                Text([device.model, device.chip, MetricFormat.memory(device.memory, language: lang)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(size.width < 450 ? 2 : 1)
            }
            Spacer(minLength: 3)
            MenuRunStatus(monitor: monitor, badge: true)
            Button(action: openSettings) { Image(systemName: "gearshape") }
                .buttonStyle(.bordered)
                .help(lang("设置", "Settings"))
                .accessibilityLabel(lang("设置", "Settings"))
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                dashboardButton
                Spacer(minLength: 3)
                secondaryButtons
            }
            VStack(spacing: 6) {
                dashboardButton
                HStack(spacing: 6) { secondaryButtons }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(palette.card)
    }

    private var dashboardButton: some View {
        Button(action: openDashboard) {
            Label(lang("打开完整看板", "Full dashboard"), systemImage: "rectangle.on.rectangle")
                .lineLimit(1)
        }.buttonStyle(.borderedProminent).tint(palette.mint)
            .foregroundStyle(palette.dark ? .black : .white)
    }

    @ViewBuilder private var secondaryButtons: some View {
        Button(action: openMini) {
            Label(lang("迷你监控", "Mini monitor"), systemImage: "macwindow")
        }.buttonStyle(.bordered)
        MenuRunStatus(monitor: monitor, badge: false)
        Button(action: openSettings) {
            Label(lang("设置", "Settings"), systemImage: "gearshape").labelStyle(.iconOnly)
        }.buttonStyle(.bordered)
            .help(lang("设置", "Settings"))
        Button(lang("退出", "Quit")) { NSApp.terminate(nil) }.buttonStyle(.bordered)
    }
}

private struct MenuRunStatus: View {
    let monitor: Monitor
    let badge: Bool
    @State private var paused = true
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = MonitorPalette(dark: scheme == .dark)
        Group {
            if badge {
                Label(paused ? lang("已暂停", "Paused") : lang("实时", "Live"),
                      systemImage: paused ? "pause.circle" : "circle.fill")
                    .font(.caption2.weight(.semibold)).fixedSize()
                    .foregroundStyle(paused ? palette.amber : palette.mint)
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background((paused ? palette.amber : palette.mint).opacity(0.13), in: Capsule())
            } else {
                Button { monitor.toggle() } label: {
                    Label(paused ? lang("恢复", "Resume") : lang("暂停", "Pause"),
                          systemImage: paused ? "play.fill" : "pause.fill")
                }.buttonStyle(.bordered)
            }
        }
        .onReceive(monitor.$state.map(\.isPaused).removeDuplicates()) { paused = $0 }
    }
}

struct MenuDashboardBody: View {
    let monitor: Monitor
    let archive: MonitoringArchive
    let store: HistoryStore
    @Binding var range: MenuTrendRange
    @Binding var ranking: MenuRankingResource
    let columns: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MenuMetrics(monitor: monitor, columns: columns)
            MenuTrend(monitor: monitor, store: store, range: $range)
            MenuStatusCards(monitor: monitor, archive: archive)
            MenuNetwork(monitor: monitor)
            MenuRankings(monitor: monitor, ranking: $ranking)
        }
    }
}

private struct MenuMetrics: View {
    @ObservedObject var monitor: Monitor
    let columns: Int
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let s = monitor.state
        let palette = MonitorPalette(dark: scheme == .dark)
        let halted = s.isPaused
        let fraction: (Double?) -> String? = { halted ? nil : $0.map { MetricFormat.percent($0, language: lang) } }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
            MenuTile(title: "CPU", icon: "cpu", value: fraction(s.cpu), progress: halted ? nil : s.cpu, tint: palette.blue)
            MenuTile(title: "GPU", icon: "square.stack.3d.up", value: fraction(s.gpu), progress: halted ? nil : s.gpu, tint: palette.violet)
            MenuTile(title: lang("内存", "Memory"), icon: "memorychip", value: fraction(s.memory?.fraction),
                     progress: halted ? nil : s.memory?.fraction, tint: palette.mint)
            MenuTile(title: lang("SSD 剩余", "SSD available"), icon: "internaldrive",
                     value: halted ? nil : s.disk.map { MetricFormat.bytes($0.available, language: lang) }, tint: palette.blue)
            MenuTile(title: lang("CPU 温度", "CPU temperature"), icon: "thermometer.medium",
                     value: halted ? nil : s.hardware.cpuTemperature.map { HistoryMetric.cpuTemp.display($0, lang) }, tint: palette.amber)
            MenuTile(title: lang("整机功耗", "System power"), icon: "bolt",
                     value: halted ? nil : s.hardware.systemWatts.map { HistoryMetric.systemPower.display($0, lang) }, tint: palette.amber)
        }
    }
}

private struct MenuTile: View {
    let title: String
    let icon: String
    let value: String?
    var progress: Double? = nil
    let tint: Color
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = MonitorPalette(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(tint).lineLimit(1)
            Text(value ?? lang.unavailable)
                .font(.system(size: value == nil ? 17 : 27, weight: .semibold).monospacedDigit())
                .foregroundStyle(value == nil ? .secondary : .primary)
                .lineLimit(1).minimumScaleFactor(0.58)
            if let progress { MenuMeter(value: progress, tint: tint) }
            else { Color.clear.frame(height: 3).accessibilityHidden(true) }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(palette.border) }
        .accessibilityElement(children: .combine)
    }
}

private struct MenuMeter: View {
    let value: Double
    let tint: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            let rounded = Path(roundedRect: bounds, cornerRadius: 1.5)
            context.fill(rounded, with: .color(MonitorPalette(dark: scheme == .dark).border))
            let width = min(1, max(0, value)) * size.width
            if width > 0 {
                context.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: width, height: size.height), cornerRadius: 1.5),
                             with: .color(tint))
            }
        }.frame(height: 3).accessibilityHidden(true)
    }
}

private struct MenuStatusCards: View {
    @ObservedObject var monitor: Monitor
    let archive: MonitoringArchive
    @Environment(\.appLanguage) private var lang

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 9) { hardware; diagnosis }
                .frame(minWidth: 478)
            VStack(spacing: 9) { hardware; diagnosis }
        }
    }

    private var hardware: some View {
        let s = monitor.state
        let h = s.hardware
        return ArchivePanel(lang("硬件状态", "Hardware")) {
            MetricRow("CPU", temperature(h.cpuTemperature))
            MetricRow("GPU", temperature(h.gpuTemperature))
            MetricRow("SSD", temperature(h.ssdTemperature))
            MetricRow(lang("风扇转速", "Fan speed"), h.fanCount == 0 ? lang("无风扇", "Fanless")
                      : h.fans.compactMap(\.rpm).max().map { HistoryMetric.fan.display($0, lang) })
            MetricRow(lang("芯片功耗", "Chip power"), h.packageDisplay(lang, paused: s.isPaused))
            MetricRow(lang("系统热状态", "System thermal state"), s.isPaused ? nil : s.thermal.map(lang.thermal))
        }
    }

    private var diagnosis: some View {
        let s = monitor.state
        let h = s.hardware
        let present = [h.cpuTemperature != nil, h.gpuTemperature != nil, h.ssdTemperature != nil,
                       h.fanCount != nil, h.chipWatts != nil, h.systemWatts != nil].filter { $0 }.count
        return ArchivePanel(lang("诊断摘要", "Diagnostics")) {
            MetricRow(lang("内存压力", "Memory pressure"), s.isPaused ? nil : s.memory?.pressure.map(lang.pressure))
            MetricRow(HistoryMetric.swap.title(lang), s.isPaused ? nil : s.memory?.swap.map { MetricFormat.memory($0, language: lang) })
            MetricRow(lang("磁盘占用率", "Disk usage"), s.isPaused ? nil : s.disk.map { MetricFormat.percent($0.fraction, language: lang) })
            MenuDiagnosticCount(archive: archive, paused: s.isPaused)
            MetricRow(lang("可读传感器", "Readable sensors"), s.isPaused ? nil : "\(present) / 6")
            MetricRow(present == 0 ? lang("上次读取尝试", "Last read attempt") : lang("传感器采样时间", "Sensor sample time"),
                      h.measurementDate.map { lang.date($0, date: .omitted, time: .standard) })
        }
    }

    private func temperature(_ value: Double?) -> String? { value.map { HistoryMetric.cpuTemp.display($0, lang) } }
}

private struct MenuDiagnosticCount: View {
    @ObservedObject var archive: MonitoringArchive
    let paused: Bool
    @Environment(\.appLanguage) private var lang

    var body: some View {
        let known = archive.readings.filter { $0.enabled && $0.level != .unknown }
        let active = known.filter { $0.level == .attention || $0.level == .severe }.count
        MetricRow(lang("当前异常", "Active anomalies"), paused || known.isEmpty ? nil : active.formatted(.number.locale(lang.locale)))
    }
}

private struct MenuNetwork: View {
    @ObservedObject var monitor: Monitor
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let network = monitor.state.isPaused ? nil : monitor.state.network
        let palette = MonitorPalette(dark: scheme == .dark)
        ArchivePanel(lang("网络速度", "Network throughput")) {
            HStack(spacing: 12) {
                speed(lang("下载", "Download"), icon: "arrow.down", rate: network?.incoming, tint: palette.blue)
                Divider().frame(height: 31)
                speed(lang("上传", "Upload"), icon: "arrow.up", rate: network?.outgoing, tint: palette.violet)
            }
        }
    }

    private func speed(_ label: String, icon: String, rate: Double?, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(label, systemImage: icon).font(.caption).foregroundStyle(tint)
            Text(rate.map { MetricFormat.speed($0, language: lang) } ?? lang.unavailable)
                .font(.system(size: 18, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MenuRankings: View {
    private struct Entry: Identifiable, Equatable {
        let id: String
        let name: String
        let value: Double
    }

    let monitor: Monitor
    @Binding var ranking: MenuRankingResource
    @State private var cpu: [Entry] = []
    @State private var memory: [Entry] = []
    @State private var paused = true
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = MonitorPalette(dark: scheme == .dark)
        let entries = ranking == .cpu ? cpu : memory
        let maximum = ranking == .cpu ? max(1, entries.first?.value ?? 1)
            : max(1, Double(monitor.state.memory?.total ?? 0), entries.first?.value ?? 1)
        ArchivePanel("") {
            HStack {
                Text(lang("应用资源排行", "Application resources")).font(.headline)
                Spacer(minLength: 3)
                MenuChoices(options: MenuRankingResource.allCases, selection: $ranking,
                            label: lang("资源类型", "Resource")) { $0.title(lang) }
                    .frame(maxWidth: 128)
            }
            if paused || entries.isEmpty {
                Text(paused ? lang("采样已暂停", "Sampling paused") : lang("等待应用采样", "Waiting for app observations"))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(entries) { entry in
                    VStack(spacing: 3) {
                        HStack {
                            Text(entry.name).lineLimit(1).help(entry.name)
                            Spacer(minLength: 5)
                            Text(ranking == .cpu ? MetricFormat.percent(entry.value, language: lang) : MetricFormat.bytes(UInt64(entry.value), language: lang))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }.font(.caption)
                        MenuMeter(value: entry.value / maximum, tint: ranking == .cpu ? palette.blue : palette.mint)
                    }
                }
                Text(ranking == .cpu ? lang("一个逻辑核心满载为 100%。", "One fully used logical core equals 100%.")
                    : lang("应用分组按成员足迹求和，共享页未去重。", "Group totals sum member footprints and may share pages."))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .onReceive(monitor.$state.removeDuplicates {
            $0.applicationScanTime == $1.applicationScanTime && $0.isPaused == $1.isPaused
        }) { state in
            paused = state.isPaused
            let apps = state.applications ?? []
            cpu = leaders(apps) { $0.cpu }
            memory = leaders(apps) { Double($0.memory) }
        }
    }

    private func leaders(_ apps: [ApplicationReading], value: (ApplicationReading) -> Double?) -> [Entry] {
        let candidates = apps.compactMap { item -> Entry? in
            guard item.identity.isApplication else { return nil }
            return value(item).map { Entry(id: item.id, name: item.identity.name, value: $0) }
        }
        return Array(candidates.sorted {
            $0.value == $1.value ? $0.id < $1.id : $0.value > $1.value
        }.prefix(5))
    }
}

struct MenuTrendFrame: Equatable {
    let end: Date
    let cpu: [PlotReading]
    let gpu: [PlotReading]
    let memory: [PlotReading]

    init(live: [MetricPoint], archived: [MenuArchivedSample], range: MenuTrendRange, now: Date = .now) {
        end = live.last?.date ?? now
        let start = end.addingTimeInterval(-Double(range.rawValue))
        let firstLive = live.first?.date ?? end
        let ready = range == .hour ? archived.filter { $0.date >= start && $0.date < firstLive } : []
        let boundary = (ready.map(\.segment).max() ?? 0) + 1
        var cpu = ready.map { PlotReading(date: $0.date, value: $0.cpu, segment: $0.segment) }
        var gpu = ready.map { PlotReading(date: $0.date, value: $0.gpu, segment: $0.segment) }
        var memory = ready.map { PlotReading(date: $0.date, value: $0.memory, segment: $0.segment) }
        for row in live where row.date >= start && row.date <= end {
            let segment = boundary + row.segment
            cpu.append(PlotReading(date: row.date, value: row.cpu.map { 100 * $0 }, segment: segment))
            if row.freshGPU || row.gpu == nil {
                gpu.append(PlotReading(date: row.date, value: row.gpu.map { 100 * $0 }, segment: segment))
            }
            memory.append(PlotReading(date: row.date, value: row.memory.map { 100 * $0 }, segment: segment))
        }
        self.cpu = cpu
        self.gpu = gpu
        self.memory = memory
    }
}

struct MenuTrend: View {
    let monitor: Monitor
    let store: HistoryStore
    @Binding var range: MenuTrendRange
    @State private var archived: [MenuArchivedSample] = []
    @State private var frame: MenuTrendFrame?
    @State private var historyStatus = HistoryStatus.idle
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme

    private enum HistoryStatus { case idle, loading, loaded, unavailable }

    var body: some View {
        let current = frame ?? MenuTrendFrame(live: [], archived: [], range: range)
        let palette = MonitorPalette(dark: scheme == .dark)
        let liveGap = 12.0
        let gap = range == .hour ? 32.0 : liveGap
        ArchivePanel("") {
            ViewThatFits(in: .horizontal) {
                HStack { chartTitle; Spacer(minLength: 4); selector }
                VStack(alignment: .leading, spacing: 5) { chartTitle; selector }
            }
            HStack(spacing: 10) {
                Label("CPU", systemImage: "circle.fill").foregroundStyle(palette.blue)
                Label("GPU", systemImage: "circle.fill").foregroundStyle(palette.violet)
                Label(lang("内存", "Memory"), systemImage: "circle.fill").foregroundStyle(palette.mint)
            }.font(.caption2.weight(.semibold))
            MetricPlot(series: [
                PlotSeries(id: "CPU", color: palette.blue, points: current.cpu, maximumGap: gap,
                           hoverTolerance: range == .hour ? 15 : 6),
                PlotSeries(id: "GPU", color: palette.violet, points: current.gpu, maximumGap: gap,
                           hoverTolerance: range == .hour ? 15 : 6),
                PlotSeries(id: lang("内存", "Memory"), color: palette.mint, points: current.memory,
                           maximumGap: gap, hoverTolerance: range == .hour ? 15 : 6)
            ], end: current.end, duration: Double(range.rawValue), ceiling: 100, height: 139, summary: false,
                fixedCeiling: true, floatingHover: true, precision: { $0.formatted(.number.precision(.fractionLength(2)).locale(lang.locale)) + "%" },
                format: { MetricFormat.percent($0 / 100, language: lang) })
            if range == .hour && historyStatus == .loading {
                Text(lang("正在读取最近一小时历史…", "Loading the last hour…")).font(.caption).foregroundStyle(.secondary)
            }
            if range == .hour && historyStatus == .unavailable {
                Text(lang("历史暂不可用，显示现有实时样本。", "History unavailable. Showing the live samples on hand."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onReceive(monitor.$state.removeDuplicates { lhs, rhs in
            lhs.isPaused == rhs.isPaused && lhs.history.last?.segment == rhs.history.last?.segment
                && lhs.time.map { Int($0 / 2) } == rhs.time.map { Int($0 / 2) }
        }) { state in
            update(state)
        }
        .task(id: range) {
            let selected = range
            archived = []
            update(monitor.state)
            guard selected == .hour else { historyStatus = .idle; return }
            historyStatus = .loading
            while !Task.isCancelled {
                do {
                    let points = try await store.menuTrend()
                    guard !Task.isCancelled, range == selected else { return }
                    archived = points
                    historyStatus = .loaded
                    update(monitor.state)
                } catch {
                    guard !Task.isCancelled, range == selected else { return }
                    historyStatus = .unavailable
                }
                try? await Task.sleep(for: .seconds(45))
            }
        }
    }

    private var chartTitle: some View { Text(lang("实时综合走势", "Live trends")).font(.headline) }

    private var selector: some View {
        MenuChoices(options: MenuTrendRange.allCases, selection: $range,
                    label: lang("时间范围", "Time range")) { $0.title(lang) }
            .frame(maxWidth: 228)
    }

    private func update(_ state: MonitorState) {
        let result = MenuTrendFrame(live: state.history, archived: archived, range: range)
        if frame != result { frame = result }
    }
}

private struct MenuChoices<Choice: Hashable>: View {
    let options: [Choice]
    @Binding var selection: Choice
    let label: String
    let title: (Choice) -> String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = MonitorPalette(dark: scheme == .dark)
        HStack(spacing: 3) {
            ForEach(options, id: \.self) { item in
                Button { selection = item } label: {
                    Text(title(item)).font(.caption2.weight(selection == item ? .semibold : .medium))
                        .foregroundStyle(selection == item ? palette.mint : .secondary)
                        .lineLimit(1).minimumScaleFactor(0.72)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4).padding(.horizontal, 4)
                        .background(selection == item ? palette.mint.opacity(0.14) : .clear,
                                    in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == item ? .isSelected : [])
            }
        }
        .padding(3)
        .background(palette.canvas, in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(palette.border) }
        .accessibilityElement(children: .contain).accessibilityLabel(label)
    }
}
