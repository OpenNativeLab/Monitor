import AppKit
import SwiftUI

private enum ApplicationViewMode: String, CaseIterable, Identifiable {
    case current, processes, history, outliers
    var id: Self { self }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .current: lang("应用分组", "Grouped apps")
        case .processes: lang("独立进程", "Processes")
        case .history: lang("资源历史", "Resource history")
        case .outliers: lang("高占用记录", "High usage")
        }
    }
}

private struct ApplicationRequest: Equatable {
    var range = HistoryRange.hour
    var resource = ApplicationResource.cpu
    var selected: String?
    var mode = ApplicationViewMode.current
}

struct ApplicationResourcesPage: View {
    let monitor: Monitor
    let store: HistoryStore
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    @State private var request = ApplicationRequest()
    @State private var applications: [ApplicationReading]?
    @State private var paused = false
    @State private var search = ""
    @State private var selectedProcess: ProcessReading?
    @State private var currentScan: Date?
    @State private var sortByName = false
    @State private var rankings: [ApplicationAggregate] = []
    @State private var buckets: [ApplicationBucket] = []
    @State private var lifecycle: [RunEvent] = []
    @State private var selected: ApplicationIdentity?
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ArchiveTitle(lang("应用资源分析", "Application resources"))
            Picker(lang("显示", "View"), selection: $request.mode) {
                ForEach(ApplicationViewMode.allCases) { Text($0.title(lang)).tag($0) }
            }
            .fixedSize()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { controls; Spacer() }
                VStack(alignment: .leading, spacing: 8) { controls }
            }
            if let error { Text(error).foregroundStyle(.secondary).textSelection(.enabled) }
            if let selected { details(selected) }
            switch request.mode {
            case .current: currentList
            case .processes: processList
            case .history, .outliers: if selected == nil { historicalList }
            }
            Text(lang("约每 15 秒观察一次可读取的进程。一个逻辑核心满载为 100%。嵌入的辅助进程按外层应用归类，独立进程单列。分组内存为成员足迹之和，未对共享页去重；单进程列报告该进程的内核物理足迹。",
                      "Readable processes are sampled about every 15 s. One full logical core equals 100%. Embedded helpers are grouped with the outer app. Standalone processes are listed separately. Grouped memory sums member footprints without deduplicating shared pages. Individual figures use the kernel’s per-process footprint."))
                .font(.caption).foregroundStyle(.secondary)
            if request.mode != .current || selected != nil {
                Text(lang("每分钟最多保留 48 组，优先保留高占用者和可识别应用，最长 7 天。累计 CPU 时间和运行时长仅涵盖入库观测。缺失分钟留空。",
                          "Minute history keeps up to 48 groups for 7 days, prioritizing resource leaders and identifiable apps. CPU and running time cover matching identities in retained observations. Missing minutes are left blank."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(21)
        .sheet(isPresented: Binding(get: { selectedProcess != nil }, set: { if !$0 { selectedProcess = nil } })) {
            if let selectedProcess {
                ScrollView { processDetails(selectedProcess).padding(16) }
                    .frame(minWidth: 365, idealWidth: 585, minHeight: 375, idealHeight: 580)
            }
        }
        .onReceive(monitor.$state.removeDuplicates {
            $0.applicationScanTime == $1.applicationScanTime && $0.isPaused == $1.isPaused
        }) { state in
            paused = state.isPaused
            applications = state.applications
            currentScan = state.history.last?.date ?? currentScan
            if let selectedProcess, let current = state.applications?.lazy.flatMap(\.members)
                .first(where: { $0.historyID == selectedProcess.historyID }) {
                self.selectedProcess = current
            }
        }
        .onChange(of: request.mode) { _ in
            choose(nil)
            selectedProcess = nil
        }
        .task(id: request) {
            rankings = []
            buckets = []
            lifecycle = []
            error = nil
            loading = true
            await refreshHistory()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if Task.isCancelled { break }
                await refreshHistory()
            }
        }
    }

    @ViewBuilder private var controls: some View {
        Picker(lang("资源类型", "Resource"), selection: $request.resource) {
            ForEach(ApplicationResource.allCases) { Text($0.title(lang)).tag($0) }
        }.fixedSize()
        if request.mode == .current || request.mode == .processes {
            TextField(lang("搜索名称或 PID", "Search name or PID"), text: $search)
                .textFieldStyle(.roundedBorder).frame(minWidth: 130, idealWidth: 165, maxWidth: 230)
            Toggle(lang("按名称", "By name"), isOn: $sortByName)
                .toggleStyle(.checkbox)
        }
        if request.mode == .history || request.mode == .outliers || selected != nil {
            Picker(lang("时间", "Range"), selection: $request.range) {
                ForEach(SystemReport.ranges) { Text($0.title(lang)).tag($0) }
            }.fixedSize()
            Button {
                Task { await refreshHistory() }
            } label: { Label(lang("刷新", "Refresh"), systemImage: "arrow.clockwise") }
        }
    }

    private var currentList: some View {
        ArchivePanel(lang("当前观测", "Current sample")) {
            if let applications, !applications.isEmpty {
                let ordered = applications.filter { app in
                    matches(app.identity.name) || matches(app.identity.bundleID ?? "") || app.members.contains(where: matchesProcess)
                }.sorted { lhs, rhs in
                    if sortByName { return lhs.identity.name.localizedStandardCompare(rhs.identity.name) == .orderedAscending }
                    let l = request.resource.rank(lhs)
                    let r = request.resource.rank(rhs)
                    return l == r ? lhs.id < rhs.id : l > r
                }
                if paused { Text(lang("监控已暂停", "Monitoring paused")).font(.caption).foregroundStyle(.secondary) }
                if ordered.isEmpty { Text(lang("没有匹配项", "No matching results")).foregroundStyle(.secondary) }
                LazyVStack(spacing: 3) {
                    ForEach(ordered) { app in
                        row(app.identity, cpu: app.cpu, memory: Double(app.memory), time: app.lifetimeSeconds, members: app.members.count)
                    }
                }
            } else {
                Text(lang("等待可用的进程采样。", "Waiting for readable process samples.")).foregroundStyle(.secondary)
            }
        }
    }

    private var processList: some View {
        ArchivePanel(lang("独立进程", "Individual processes")) {
            let rows = applications?.flatMap(\.members).filter(matchesProcess).sorted { lhs, rhs in
                if sortByName { return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending }
                let l = rank(lhs)
                let r = rank(rhs)
                return l != r ? l > r : lhs.id < rhs.id
            } ?? []
            if rows.isEmpty { Text(lang("暂无匹配的可读取进程。", "No matching readable processes.")).foregroundStyle(.secondary) }
            LazyVStack(spacing: 3) {
                ForEach(rows) { processRow($0) }
            }
        }
    }

    private func matches(_ text: String) -> Bool {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || text.localizedCaseInsensitiveContains(term)
    }

    private func matchesProcess(_ process: ProcessReading) -> Bool {
        matches(process.name) || matches(String(process.id)) || matches(process.executable ?? "")
    }

    private func rank(_ reading: ProcessReading) -> Double {
        switch request.resource {
        case .cpu: reading.cpu ?? -1
        case .memory: Double(reading.memory)
        case .cpuTime: reading.lifetimeSeconds ?? -1
        }
    }

    private func processRow(_ process: ProcessReading) -> some View {
        Button {
            selectedProcess = selectedProcess?.historyID == process.historyID ? nil : process
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "terminal").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(process.name).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Text("PID \(process.id)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Text(resourceValue(cpu: process.cpu, memory: Double(process.memory), time: process.lifetimeSeconds))
                    .monospacedDigit().lineLimit(1)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }
            .padding(6).background(MonitorPalette(dark: scheme == .dark).canvas, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(process.executable ?? process.name)
        .accessibilityAddTraits(selectedProcess?.historyID == process.historyID ? [.isSelected] : [])
    }

    private func processDetails(_ process: ProcessReading) -> some View {
        let observations = monitor.processHistory.observations(for: process.historyID)
        let end = currentScan ?? observations.last?.date ?? .now
        let running = applications?.contains(where: { $0.members.contains { $0.historyID == process.historyID } }) ?? false
        let tint = MonitorPalette(dark: scheme == .dark)
        return ArchivePanel(process.name) {
            HStack {
                Text(running ? lang("最新进程样本", "Latest process sample") : lang("最后一次观测", "Last observation"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(lang("关闭进程详情", "Close process detail")) { selectedProcess = nil }
            }
            if let path = process.executable {
                Text(path).font(.caption2.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            MetricRow("PID", String(process.id))
            MetricRow("CPU", process.cpu.map { MetricFormat.percent($0, language: lang) })
            MetricRow(lang("内核物理足迹", "Kernel physical footprint"), MetricFormat.bytes(process.memory, language: lang))
            MetricRow(lang("运行时长", "Runtime"), process.runningSeconds.map(formatDuration))
            MetricRow(lang("累计 CPU 时间", "CPU time"), process.lifetimeSeconds.map(formatDuration))
            Text(lang("最近 15 分钟 · 当前会话", "Last 15 minutes · this session"))
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if observations.contains(where: { $0.memory != nil }) {
                let cpu = observations.map { PlotReading(date: $0.date, value: $0.cpu.map { $0 * 100 }, segment: $0.segment) }
                let memory = observations.map { PlotReading(date: $0.date, value: $0.memory.map(Double.init), segment: $0.segment) }
                MetricPlot(series: [PlotSeries(id: "CPU", color: tint.blue, points: cpu, maximumGap: 27)],
                           end: end, duration: ProcessHistory.duration, ceiling: 100, height: 85,
                           format: { $0.formatted(.number.precision(.fractionLength(0...2))) + " %" })
                MetricPlot(series: [PlotSeries(id: lang("进程足迹", "Process footprint"), color: tint.mint, points: memory,
                                                maximumGap: 27)], end: end, duration: ProcessHistory.duration, height: 85,
                           precision: { "\(Int64($0)) B" }, format: { MetricFormat.bytes(UInt64($0), language: lang) })
            } else {
                Text(lang("此进程暂无可验证的历史样本。", "No verified history samples for this process."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var historicalList: some View {
        let rows = request.mode == .outliers ? rankings.filter { outlierCount($0) > 0 } : rankings
        return ArchivePanel(request.mode == .outliers ? lang("高占用样本", "High-usage samples") : lang("区间排行", "Period ranking")) {
            if request.mode == .outliers {
                Text(lang("CPU ≥ 100%（至少一个逻辑核心），或应用内存 ≥ 物理内存的 25%。",
                          "CPU ≥ 100% (one full logical core), or app memory ≥ 25% of physical RAM."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if rows.isEmpty {
                Text(loading ? lang("正在读取…", "Loading…") : lang("此时间范围暂无匹配记录。", "No matching records in this range."))
                    .foregroundStyle(.secondary)
            }
            LazyVStack(spacing: 3) {
                ForEach(rows) { app in
                    row(app.identity, cpu: app.averageCPU, memory: app.averageMemory, time: app.cpuSeconds,
                        outliers: request.mode == .outliers ? outlierCount(app) : nil)
                }
            }
        }
    }

    private func row(_ app: ApplicationIdentity, cpu: Double?, memory: Double?, time: Double?, outliers: Int? = nil, members: Int? = nil) -> some View {
        Button {
            choose(app == selected ? nil : app)
        } label: {
            HStack(spacing: 9) {
                ApplicationIcon(identity: app)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if let members {
                        Text(lang("\(members) 个进程", "\(members) processes"))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 5)
                if let outliers {
                    Text(lang("\(outliers) 次", "\(outliers) samples")).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                }
                Text(resourceValue(cpu: cpu, memory: memory, time: time)).monospacedDigit().lineLimit(1)
                Image(systemName: selected == app ? "chevron.up" : "chevron.right")
                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(selected == app ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected == app ? [.isSelected] : [])
        .help(app.name + " · " + (app.bundleID ?? app.id))
    }

    private func choose(_ app: ApplicationIdentity?) {
        if selected != app { selectedProcess = nil }
        selected = app
        request.selected = app?.id
    }

    private func outlierCount(_ app: ApplicationAggregate) -> Int {
        switch request.resource {
        case .cpu, .cpuTime: app.cpuOutliers
        case .memory: app.memoryOutliers
        }
    }

    private func resourceValue(cpu: Double?, memory: Double?, time: Double?) -> String {
        switch request.resource {
        case .cpu: cpu.map { MetricFormat.percent($0, language: lang) } ?? lang.unavailable
        case .memory: memory.map { MetricFormat.bytes(UInt64($0), language: lang) } ?? lang.unavailable
        case .cpuTime: time.map(formatDuration) ?? lang.unavailable
        }
    }

    private func details(_ identity: ApplicationIdentity) -> some View {
        let current = applications?.first { $0.id == identity.id }
        let values = buckets.map(\.aggregate)
        let cpuCount = values.reduce(0) { $0 + $1.cpuSamples }
        let memCount = values.reduce(0) { $0 + $1.memorySamples }
        let cpuAverage = cpuCount > 0 ? values.reduce(0) { $0 + $1.cpuSum } / Double(cpuCount) : nil
        let memAverage = memCount > 0 ? values.reduce(0) { $0 + $1.memorySum } / Double(memCount) : nil
        let times = values.compactMap(\.cpuSeconds)
        let observedCPU = times.isEmpty ? nil : times.reduce(0, +)
        let observed = values.compactMap(\.observedSeconds)
        let processUptime = current?.members.compactMap(\.runningSeconds).max()
        return ArchivePanel(identity.name) {
            if !identity.id.hasPrefix("pid:") {
                Text(identity.id).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            }
            if let id = identity.bundleID { MetricRow(lang("应用标识", "Bundle ID"), id) }
            HStack {
                Text(request.resource.title(lang)).fontWeight(.medium)
                Spacer()
                Button(lang("关闭详情", "Close detail")) { choose(nil) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], spacing: 9) {
                if request.resource == .cpuTime {
                    detailValue(lang("当前进程存活期", "Running process lifetimes"), current.flatMap(\.lifetimeSeconds).map(formatDuration) ?? lang.unavailable)
                    detailValue(lang("所选区间观测累计", "Observed in selected range"), observedCPU.map(formatDuration) ?? lang.unavailable)
                } else {
                    detailValue(lang("当前", "Current"), resourceValue(cpu: current?.cpu, memory: current.map { Double($0.memory) }, time: nil))
                    detailValue(lang("区间平均", "Period mean"), resourceValue(cpu: cpuAverage, memory: memAverage, time: nil))
                    detailValue(lang("区间峰值", "Period peak"), resourceValue(cpu: values.compactMap(\.cpuPeak).max(),
                                                                     memory: values.map(\.memoryPeak).max(), time: nil))
                }
            }
            MetricRow(lang("在采样中连续观察到的时长", "Observed running time"),
                      observed.isEmpty ? nil : formatDuration(observed.reduce(0, +)))
            MetricRow(lang("当前最长成员运行时长", "Longest running member now"), processUptime.map(formatDuration))
            if !lifecycle.isEmpty {
                DisclosureGroup(lang("应用启动与退出", "App launches and exits")) {
                    ForEach(lifecycle) { event in MetricRow(event.kind.title(lang), lang.date(event.date, time: .standard)) }
                }
            }
            if !buckets.isEmpty {
                bucketChart
                let anomalies = buckets.filter { outlierCount($0.aggregate) > 0 }.suffix(12)
                if !anomalies.isEmpty {
                    DisclosureGroup(lang("最近高占用区间", "Recent high-usage buckets")) {
                        ForEach(Array(anomalies.reversed())) { bucket in
                            MetricRow(lang.date(bucket.date),
                                      lang("\(outlierCount(bucket.aggregate)) 次", "\(outlierCount(bucket.aggregate)) samples"))
                        }
                    }
                }
            } else {
                Text(loading ? lang("正在读取历史…", "Loading history…") : lang("所选区间暂无此应用的分钟历史。", "No retained minutes for this app in the range."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let members = current?.members, !members.isEmpty {
                DisclosureGroup(lang("当前所属进程（\(members.count)）", "Current processes (\(members.count))")) {
                    ForEach(members.sorted { rank($0) > rank($1) }) { process in
                        processRow(process)
                    }
                }
            }
        }
    }

    private var bucketChart: some View {
        let end = Date()
        let interval = request.range == .week ? 1800.0 : request.range == .day ? 300.0 : 60.0
        let points = buckets.map { bucket -> PlotReading in
            let aggregate = bucket.aggregate
            let value: Double? = switch request.resource {
            case .cpu: aggregate.averageCPU.map { $0 * 100 }
            case .memory: aggregate.averageMemory
            case .cpuTime: aggregate.cpuSeconds
            }
            return PlotReading(date: bucket.date, value: value)
        }
        return MetricPlot(series: [PlotSeries(id: request.resource.title(lang), color: MonitorPalette(dark: scheme == .dark).mint,
                                               points: points, maximumGap: interval * 1.1, hoverTolerance: interval / 2)],
                          end: end, duration: Double(request.range.rawValue), height: 118, summary: false,
                          format: { amount in
                              resourceValue(cpu: amount / 100, memory: amount, time: amount)
                          })
    }

    private func detailValue(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.body.weight(.semibold).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    @MainActor private func refreshHistory() async {
        let snapshot = request
        if snapshot.selected == nil, snapshot.mode == .current || snapshot.mode == .processes { return }
        do {
            let result = try await store.applicationHistory(range: snapshot.range, id: snapshot.selected, resource: snapshot.resource,
                                                            outliersOnly: snapshot.mode == .outliers, includeRankings: snapshot.selected == nil)
            guard snapshot == request, !Task.isCancelled else { return }
            buckets = result.buckets
            if snapshot.selected == nil { rankings = result.rankings }
            lifecycle = result.lifecycle
            error = nil
            loading = false
        } catch {
            guard snapshot == request, !Task.isCancelled else { return }
            self.error = lang.operationError(error.localizedDescription)
            loading = false
        }
    }
}


private struct ApplicationIcon: View {
    let identity: ApplicationIdentity
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 128
        return cache
    }()

    var body: some View {
        Group {
            if let icon = icon() {
                Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: identity.isApplication ? "app" : "terminal").foregroundStyle(.secondary)
            }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }

    private func icon() -> NSImage? {
        guard identity.isApplication else { return nil }
        let key = identity.id as NSString
        if let cached = Self.cache.object(forKey: key) { return cached }
        let image = NSWorkspace.shared.icon(forFile: identity.id)
        Self.cache.setObject(image, forKey: key)
        return image
    }
}
