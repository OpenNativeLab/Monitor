import Foundation

struct ReportStatistic: Sendable {
    private(set) var count = 0
    private(set) var total = 0.0
    private(set) var maximum: Double?
    private(set) var first: Double?
    private(set) var last: Double?

    var average: Double? { count > 0 ? total / Double(count) : nil }
    var change: Double? {
        guard count >= 2, let first, let last else { return nil }
        return last - first
    }

    mutating func add(_ value: Double) {
        count += 1
        total += value
        maximum = max(maximum ?? value, value)
        if first == nil { first = value }
        last = value
    }
}

struct ReportDates: Identifiable, Sendable {
    let start: Date
    let end: Date
    var id: Date { start }
    var seconds: Double { end.timeIntervalSince(start) }
}

struct ReportEventCount: Sendable {
    let kind: DiagnosticKind
    let phase: EventPhase
    let count: Int
}

struct SystemReport: Sendable {
    static let ranges: [HistoryRange] = [.hour, .day, .week]
    static let averageMetrics: [HistoryMetric] = [.cpu, .gpu, .cpuTemp, .gpuTemp, .ssdTemp, .cpuPower,
                                                  .gpuPower, .anePower, .chipPower, .systemPower]
    static let otherMetrics: [HistoryMetric] = [.swap, .diskFree]
    let interval: ReportDates
    var statistics: [HistoryMetric: ReportStatistic] = [:]
    var pressure: [Int: Int] = [:]
    var samples = 0
    var gaps = 0
    var largestGaps: [ReportDates] = []
    var missing: TimeInterval = 0
    var networkIn = 0.0
    var networkOut = 0.0
    var networkSeconds = 0.0
    var eventCounts: [ReportEventCount] = []
    var cpuRank: [ApplicationAggregate] = []
    var memoryRank: [ApplicationAggregate] = []
    var coverage: Double { interval.seconds > 0 ? max(0, 1 - missing / interval.seconds) : 0 }
    var eventTotal: Int { eventCounts.reduce(0) { $0 + $1.count } }

    mutating func addGap(from: Date, to: Date) {
        let gap = ReportDates(start: max(from, interval.start), end: min(to, interval.end))
        guard gap.seconds > 0 else { return }
        missing += gap.seconds
        gaps += 1
        if largestGaps.count < 10 || gap.seconds > (largestGaps.last?.seconds ?? 0) {
            largestGaps.append(gap)
            largestGaps.sort { $0.seconds > $1.seconds }
            if largestGaps.count > 10 { largestGaps.removeLast() }
        }
    }

    func text(_ lang: AppLanguage) -> String {
        func count(_ samples: Int) -> String { lang("\(samples) 个有效样本", "\(samples) valid samples") }
        var lines = [
            lang("OpenNative Monitor 系统运行报告", "OpenNative Monitor system report"),
            "\(lang.date(interval.start)) – \(lang.date(interval.end))",
            lang("总体样本覆盖率", "Overall sample coverage") + "  " + coverage.formatted(.percent.precision(.fractionLength(1))),
            lang("缺失时间", "Missing time") + "  " + formatDuration(missing) + "  (\(gaps))",
            lang("快照", "Snapshots") + "  \(samples)"
        ]
        for metric in Self.averageMetrics {
            let stats = statistics[metric] ?? ReportStatistic()
            lines.append("\(metric.title(lang))  \(lang("平均", "Mean")) \(metric.display(stats.average, lang))  \(lang("峰值", "Peak")) \(metric.display(stats.maximum, lang))  ·  \(count(stats.count))")
        }
        lines.append(lang("内存压力（快照数）", "Memory pressure (snapshots)"))
        for value in [1, 2, 4, 0] {
            lines.append("  " + HistoryMetric.memoryPressure.display(Double(value), lang) + "  \(pressure[value, default: 0])")
        }
        for metric in Self.otherMetrics {
            let stats = statistics[metric] ?? ReportStatistic()
            lines.append("\(metric.title(lang))  \(metric.display(stats.first, lang)) → \(metric.display(stats.last, lang))  Δ \(metric.display(stats.change, lang))  ·  \(count(stats.count))")
        }
        let download = networkSeconds > 0 ? MetricFormat.bytes(UInt64(networkIn), language: lang) : lang.unavailable
        let upload = networkSeconds > 0 ? MetricFormat.bytes(UInt64(networkOut), language: lang) : lang.unavailable
        lines.append(lang("网络累计（下载 / 上传）", "Network totals (download / upload)") + "  \(download) / \(upload)")
        lines.append(lang("网络有效计数时长", "Comparable network counter time") + "  " + formatDuration(networkSeconds))
        lines.append(lang("异常事件", "Diagnostic events") + "  \(eventTotal)")
        lines += eventCounts.map { "  \($0.kind.title(lang)) · \($0.phase.title(lang))  \($0.count)" }
        lines.append(lang("应用排行（观测 CPU 时间）", "Application ranking (observed CPU time)"))
        lines += cpuRank.map { "  \($0.identity.name)  \($0.cpuSeconds.map(formatDuration) ?? lang.unavailable)" }
        if cpuRank.isEmpty { lines.append("  " + lang.unavailable) }
        lines.append(lang("应用排行（平均成员足迹之和）", "Application ranking (mean summed footprints)"))
        lines += memoryRank.map { "  \($0.identity.name)  \($0.averageMemory.map { MetricFormat.bytes(UInt64($0), language: lang) } ?? lang.unavailable)" }
        if memoryRank.isEmpty { lines.append("  " + lang.unavailable) }
        if !largestGaps.isEmpty {
            lines.append(lang("最长的缺失区间", "Longest missing intervals"))
            lines += largestGaps.map { "  \(lang.date($0.start)) – \(lang.date($0.end))  \(formatDuration($0.seconds))" }
        }
        lines.append(lang("平均值使用有效采样。流量仅累计时间范围内完整、可比较的计数器区间。应用排行来自保留的分钟数据。",
                          "Means use valid observations. Network totals cover complete, comparable counter windows inside the range. Application ranks use retained minute buckets."))
        return lines.joined(separator: "\n") + "\n"
    }

    func csv() -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var rows: [[String]] = [["section", "metric", "unit", "count", "value", "average", "peak", "first", "last", "change",
                                 "start_utc", "end_utc", "detail"]]
        func field(_ value: Double?) -> String { value.map { String($0) } ?? "" }
        func add(_ section: String, _ metric: String, unit: String = "", count: Int? = nil, value: Double? = nil,
                 average: Double? = nil, peak: Double? = nil, first: Double? = nil, last: Double? = nil,
                 change: Double? = nil, dates: ReportDates? = nil, detail: String = "") {
            rows.append([section, metric, unit, count.map(String.init) ?? "", field(value), field(average), field(peak),
                         field(first), field(last), field(change), dates.map { iso.string(from: $0.start) } ?? "",
                         dates.map { iso.string(from: $0.end) } ?? "", detail])
        }
        add("coverage", "snapshots", count: samples, dates: interval)
        add("coverage", "sampleCoverage", unit: "fraction", value: coverage)
        add("coverage", "missing", unit: "s", count: gaps, value: missing)
        for gap in largestGaps { add("coverage", "largestMissingInterval", unit: "s", value: gap.seconds, dates: gap) }
        for metric in Self.averageMetrics {
            let stats = statistics[metric] ?? ReportStatistic()
            add("system", metric.rawValue, unit: metric.unit, count: stats.count, average: stats.average, peak: stats.maximum)
        }
        for metric in Self.otherMetrics {
            let stats = statistics[metric] ?? ReportStatistic()
            add("system", metric.rawValue, unit: metric.unit, count: stats.count, first: stats.first, last: stats.last, change: stats.change)
        }
        for value in [1, 2, 4, 0] {
            add("pressure", [1: "normal", 2: "warning", 4: "critical"][value] ?? "missing", count: pressure[value, default: 0])
        }
        add("network", "received", unit: "B", value: networkSeconds > 0 ? networkIn : nil)
        add("network", "sent", unit: "B", value: networkSeconds > 0 ? networkOut : nil)
        add("network", "comparableTime", unit: "s", value: networkSeconds)
        add("events", "all", count: eventTotal)
        for result in eventCounts { add("events", result.kind.rawValue, count: result.count, detail: result.phase.rawValue) }
        for app in cpuRank { add("application_cpu", "cpuTime", unit: "s", count: app.cpuSamples, value: app.cpuSeconds, detail: app.identity.name) }
        for app in memoryRank {
            add("application_memory", "memory", unit: "B", count: app.memorySamples, average: app.averageMemory,
                peak: app.memoryPeak, detail: app.identity.name)
        }
        return rows.map { row in
            row.enumerated().map { index, field in
                let value = index == 12 && "=+-@\t\r".contains(field.first ?? " ") ? "'" + field : field
                return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: ",")
        }.joined(separator: "\n") + "\n"
    }
}

func formatDuration(_ duration: TimeInterval) -> String {
    let seconds = Int(max(0, duration.rounded()))
    let (hours, remainder) = seconds.quotientAndRemainder(dividingBy: 3600)
    let (minutes, tail) = remainder.quotientAndRemainder(dividingBy: 60)
    return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, tail) : String(format: "%d:%02d", minutes, tail)
}
