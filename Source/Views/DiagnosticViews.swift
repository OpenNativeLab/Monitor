import SwiftUI

struct ArchivePanel<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        let palette = MonitorPalette(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            if !title.isEmpty { Text(title).font(.headline).accessibilityAddTraits(.isHeader) }
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border) }
    }
}

struct ArchiveTitle: View {
    let title: String

    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title).font(.system(size: 27, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }
}

struct DiagnosticBadge: View {
    let level: DiagnosticLevel
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = MonitorPalette(dark: scheme == .dark)
        let color: Color = switch level {
        case .unknown: .secondary
        case .normal: palette.mint
        case .attention: palette.amber
        case .severe: scheme == .dark ? Color(red: 1, green: 0.51, blue: 0.49) : Color(red: 0.73, green: 0.13, blue: 0.14)
        }
        let icon: String = switch level {
        case .unknown: "questionmark.circle"
        case .normal: "checkmark.circle.fill"
        case .attention: "exclamationmark.circle.fill"
        case .severe: "exclamationmark.octagon.fill"
        }
        Label(level.title(lang), systemImage: icon)
            .font(.caption.weight(.semibold)).foregroundStyle(color)
            .fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.11), in: Capsule())
    }
}

struct DiagnosticsPage: View {
    @ObservedObject var archive: MonitoringArchive
    let openTimeline: () -> Void
    @Environment(\.appLanguage) private var lang

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                ArchiveTitle(lang("系统诊断", "System diagnostics"))
                Spacer()
                Button(action: openTimeline) {
                    Label(lang("事件时间线", "Event timeline"), systemImage: "clock.arrow.circlepath")
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 10)], spacing: 10) {
                ForEach([DiagnosticLevel.normal, .attention, .severe, .unknown]) { level in
                    HStack {
                        DiagnosticBadge(level: level)
                        Spacer()
                        Text(archive.readings.filter { $0.level == level }.count.formatted(.number.locale(lang.locale)))
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }
                    .padding(.horizontal, 9)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 12, alignment: .top)], spacing: 12) {
                ForEach(archive.readings) { item in
                    ArchivePanel("") {
                        HStack(alignment: .top) {
                            Text(item.kind.title(lang)).font(.headline)
                            Spacer(minLength: 4)
                            DiagnosticBadge(level: item.level)
                        }
                        Text(item.value.map { item.kind.format($0, lang) } ?? lang("等待有效数据", "Waiting for valid data"))
                            .font(.system(size: 21, weight: .semibold).monospacedDigit())
                        Text(rule(item))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let event = item.evidence {
                            MetricRow(lang("已确认异常时长", "Confirmed anomaly span"), formatDuration(event.duration))
                            if let proc = event.samples.topCPU {
                                MetricRow(lang("同期 CPU 进程", "Concurrent CPU process"), proc.name + " · " + MetricFormat.percent(proc.value, language: lang))
                            }
                            if let proc = event.samples.topMemory {
                                MetricRow(lang("同期内存进程", "Concurrent memory process"), proc.name + " · " + MetricFormat.bytes(UInt64(clamping: Int64(proc.value))))
                            }
                            Text(lang("可能原因", "Possible causes") + " · " + item.kind.possibleCauses(lang))
                                .font(.caption).foregroundStyle(.secondary)
                            Text(item.kind.guidance(lang)).font(.caption).foregroundStyle(.secondary)
                        } else if item.level == .unknown && item.enabled {
                            Text(lang("原因未知", "Cause unknown")).font(.caption).foregroundStyle(.secondary)
                        }
                        if let app = item.application { MetricRow(lang("相关应用", "Related app"), app) }
                        if item.pending {
                            Text(lang("正在确认持续时间或恢复。", "Checking duration or recovery."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Text(lang("规则使用本机观测值。磁盘规则衡量吞吐量。事件期间的进程排行只说明同时发生了什么。",
                      "Rules use local observations. Disk I/O uses throughput. Process rankings show activity observed during an event."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(21)
    }

    private func rule(_ item: DiagnosticReading) -> String {
        if !item.enabled { return lang("规则已停用", "Rule disabled") }
        let kind = item.kind
        let threshold = kind.rule
        let relation = threshold.below ? "≤" : "≥"
        let warning = kind.format(item.warning ?? threshold.warning, lang)
        let severe = kind.format(item.severe ?? threshold.severe, lang)
        if kind == .swap {
            return lang("5 分钟内分段持续增加。注意 \(relation) \(warning)，严重 \(relation) \(severe)。",
                        "Growth across three portions of 5 min. Attention \(relation) \(warning), severe \(relation) \(severe).")
        }
        if kind == .network, item.warning == nil {
            return lang("需要至少 60 秒的连续有效流量来建立基线。", "The baseline needs at least 60 s of comparable traffic.")
        }
        let hold = Int(item.warningHold ?? threshold.hold)
        let severeHold = Int(item.severeHold ?? threshold.severeHold)
        return lang("注意 \(relation) \(warning) · \(hold) 秒。严重 \(relation) \(severe) · \(severeHold) 秒。",
                    "Attention \(relation) \(warning) · \(hold) s. Severe \(relation) \(severe) · \(severeHold) s.")
    }
}

private struct EventFilters: Equatable {
    var kind: DiagnosticKind?
    var phase: EventPhase?
    var level: DiagnosticLevel?
    var preset: HistoryRange? = .day
    var from = Date.now.addingTimeInterval(-86400)
    var through = Date.now

    var dates: (Date, Date) {
        guard let preset else { return (from, through) }
        let end = Date.now
        return (end.addingTimeInterval(-Double(preset.rawValue)), end)
    }
}

struct EventTimelinePage: View {
    let store: HistoryStore
    @Environment(\.appLanguage) private var lang
    @State private var filters = EventFilters()
    @State private var events: [DiagnosticEvent] = []
    @State private var selected: UUID?
    @State private var error: String?
    @State private var loaded = false
    @State private var hasMore = false
    @State private var showingOlder = false
    @State private var query = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                ArchiveTitle(lang("异常事件时间线", "Event timeline"))
                Spacer()
                Button { Task { await refresh() } } label: {
                    Label(lang("刷新", "Refresh"), systemImage: "arrow.clockwise")
                }
            }
            ArchivePanel(lang("筛选", "Filters")) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { pickers }
                    VStack(alignment: .leading, spacing: 10) { pickers }
                }
                if filters.preset == nil {
                    ViewThatFits(in: .horizontal) {
                        HStack { datePickers }
                        VStack(alignment: .leading) { datePickers }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.secondary).textSelection(.enabled) }
            if events.isEmpty, error == nil {
                ArchivePanel("") {
                    Text(loaded ? lang("此范围没有匹配的事件。", "No matching events in this range.") : lang("正在读取…", "Loading…"))
                        .foregroundStyle(.secondary)
                }
            }
            LazyVStack(spacing: 8) {
                ForEach(events) { event in
                    ArchivePanel("") {
                        DisclosureGroup(isExpanded: Binding(get: { selected == event.id }, set: {
                            selected = $0 ? event.id : nil
                        })) {
                            EventDetails(event: event)
                        } label: {
                            HStack(alignment: .center, spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(event.kind.title(lang)).font(.headline)
                                    Text(lang.date(event.start))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(event.phase.title(lang)).font(.caption).foregroundStyle(.secondary)
                                DiagnosticBadge(level: event.peakLevel)
                            }
                        }
                    }
                }
            }
            if hasMore {
                Button(lang("加载更早事件", "Load earlier events")) {
                    Task { await refresh(append: true) }
                }
            }
        }
        .padding(21)
        .task(id: filters) {
            loaded = false
            selected = nil
            events = []
            showingOlder = false
            await refresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(12))
                if Task.isCancelled { break }
                if !showingOlder { await refresh() }
            }
        }
    }

    @ViewBuilder private var pickers: some View {
        Picker(lang("时间", "Range"), selection: $filters.preset) {
            ForEach(SystemReport.ranges) { Text($0.title(lang)).tag(Optional($0)) }
            Text(lang("自定义", "Custom")).tag(nil as HistoryRange?)
        }.fixedSize()
        Picker(lang("指标", "Metric"), selection: $filters.kind) {
            Text(lang("全部", "All")).tag(nil as DiagnosticKind?)
            ForEach(DiagnosticKind.allCases) { Text($0.title(lang)).tag(Optional($0)) }
        }.fixedSize()
        Picker(lang("状态", "Status"), selection: $filters.phase) {
            Text(lang("全部", "All")).tag(nil as EventPhase?)
            ForEach(EventPhase.allCases) { Text($0.title(lang)).tag(Optional($0)) }
        }.fixedSize()
        Picker(lang("级别", "Severity"), selection: $filters.level) {
            Text(lang("全部", "All")).tag(nil as DiagnosticLevel?)
            ForEach([DiagnosticLevel.attention, .severe]) { Text($0.title(lang)).tag(Optional($0)) }
        }.fixedSize()
    }

    @ViewBuilder private var datePickers: some View {
        DatePicker(lang("开始", "From"), selection: $filters.from, displayedComponents: [.date, .hourAndMinute])
        DatePicker(lang("结束", "Through"), selection: $filters.through, displayedComponents: [.date, .hourAndMinute])
    }

    @MainActor private func refresh(append: Bool = false) async {
        query += 1
        let token = query
        let snapshot = filters
        let dates = snapshot.dates
        guard dates.0 <= dates.1 else {
            events = []
            hasMore = false
            error = lang("开始时间须早于结束时间。", "Choose an end time after the start.")
            return
        }
        let cursor = append ? events.last.map { ($0.start, $0.id) } : nil
        do {
            let result = try await store.events(from: dates.0, through: dates.1, kind: snapshot.kind, phase: snapshot.phase,
                                                level: snapshot.level, before: cursor)
            guard query == token, filters == snapshot, !Task.isCancelled else { return }
            if append {
                events.append(contentsOf: result)
                showingOlder = true
            } else {
                events = result
                showingOlder = false
            }
            hasMore = result.count == 250
            error = nil
            loaded = true
        } catch {
            guard query == token, filters == snapshot, !Task.isCancelled else { return }
            self.error = lang.operationError(error.localizedDescription)
        }
    }
}

private struct EventDetails: View {
    let event: DiagnosticEvent
    @Environment(\.appLanguage) private var lang

    var body: some View {
        let kind = event.kind
        VStack(alignment: .leading, spacing: 7) {
            MetricRow(lang("开始", "Started"), lang.date(event.start, time: .standard))
            MetricRow(event.phase == .recovered ? lang("恢复", "Recovered") : lang("事件结束", "Ended"),
                      event.end.map { lang.date($0, time: .standard) } ?? lang.unavailable)
            if let application = event.application { MetricRow(lang("相关应用", "Related app"), application) }
            MetricRow(lang("最后一次异常观测", "Last abnormal observation"), lang.date(event.lastObserved, time: .standard))
            MetricRow(lang("已观测跨度", "Observed time span"), formatDuration(event.duration))
            MetricRow(lang("触发读数 / 阈值", "Trigger reading / threshold"),
                      kind.format(event.triggerValue, lang) + " / " + kind.format(event.triggerThreshold, lang))
            MetricRow(lang("触发级别", "Trigger severity"), event.triggerLevel.title(lang))
            Text(lang("已确认的是资源异常。原因需结合其余观测核实。", "The resource anomaly is confirmed. Its cause still needs corroboration."))
                .font(.caption).foregroundStyle(.secondary)
            Text(lang("可能原因", "Possible causes") + " · " + kind.possibleCauses(lang)).font(.caption).foregroundStyle(.secondary)
            Text(kind.guidance(lang)).font(.caption).foregroundStyle(.secondary)
            if kind == .memory || kind == .thermal {
                MetricRow(lang("最严重读数", "Highest state"), kind.format(event.samples.peak, lang))
                MetricRow(lang("平均状态代码", "Mean state code"),
                          event.samples.mean?.formatted(.number.precision(.fractionLength(0...2))) ?? lang.unavailable)
            } else {
                MetricRow(kind.rule.below ? lang("最低值", "Minimum") : lang("峰值", "Peak"), kind.format(event.samples.peak, lang))
                MetricRow(lang("平均值", "Mean"), kind.format(event.samples.mean, lang))
            }
            MetricRow(lang("有效异常样本", "Valid abnormal samples"), event.samples.count.formatted(.number.locale(lang.locale)))
            MetricRow(lang("触发指标发生数据缺失", "Missing trigger samples"),
                      event.hadMissingData ? lang("有", "Yes") : lang("无", "No"))
            Divider()
            process(lang("CPU 占用最高进程", "Highest CPU process"), event.samples.topCPU, value: { MetricFormat.percent($0, language: lang) })
            process(lang("内存占用最高进程", "Highest memory process"), event.samples.topMemory,
                    value: { MetricFormat.bytes(UInt64($0), language: lang) })
        }
        .padding(.top, 12)
        .textSelection(.enabled)
    }

    @ViewBuilder private func process(_ label: String, _ process: EventProcess?, value: (Double) -> String) -> some View {
        MetricRow(label, process.map { "\($0.name) · PID \($0.pid) · " + value($0.value) } ?? lang.unavailable)
        if let process {
            Text(lang.date(process.date, time: .standard)).font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}
