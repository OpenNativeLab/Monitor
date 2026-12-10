import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ReportPage: View {
    let store: HistoryStore
    @Environment(\.appLanguage) private var lang
    @State private var range = HistoryRange.hour
    @State private var summary: SystemReport?
    @State private var working = false
    @State private var request = 0
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ArchiveTitle(lang("系统运行报告", "System report"))
            Picker(lang("时间范围", "Range"), selection: $range) {
                ForEach(SystemReport.ranges) { Text($0.title(lang)).tag($0) }
            }
            .pickerStyle(.segmented)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions; Spacer() }
                VStack(alignment: .leading, spacing: 6) { actions }
            }
            if let message { Text(message).foregroundStyle(.secondary).textSelection(.enabled) }
            if let summary {
                reportContent(summary)
            } else if working {
                ProgressView().controlSize(.small)
            }
        }
        .padding(21)
        .task(id: range) { await refresh() }
    }

    @ViewBuilder private var actions: some View {
        Button { Task { await refresh() } } label: {
            Label(lang("生成报告", "Generate report"), systemImage: "arrow.clockwise")
        }.disabled(working)
        Button { save(csv: false) } label: {
            Label(lang("导出文本", "Export text"), systemImage: "doc.text")
        }.disabled(summary == nil || working)
        Button { save(csv: true) } label: {
            Label(lang("导出 CSV", "Export CSV"), systemImage: "square.and.arrow.up")
        }.disabled(summary == nil || working)
    }

    @ViewBuilder private func reportContent(_ report: SystemReport) -> some View {
        ArchivePanel(lang("样本覆盖率", "Sample coverage")) {
            Text(lang.date(report.interval.start) + " – " + lang.date(report.interval.end))
                .font(.caption).foregroundStyle(.secondary)
            ProgressView(value: report.coverage)
                .accessibilityLabel(lang("样本覆盖率", "Sample coverage"))
            MetricRow(lang("连续采样覆盖", "Time covered by snapshots"), report.coverage.formatted(.percent.precision(.fractionLength(1))))
            MetricRow(lang("记录快照", "Recorded snapshots"), report.samples.formatted(.number.locale(lang.locale)))
            MetricRow(lang("缺失时间", "Missing time"), formatDuration(report.missing) + " · " +
                        lang("\(report.gaps) 段", "\(report.gaps) gaps"))
            if !report.largestGaps.isEmpty {
                DisclosureGroup(lang("最长的缺失区间", "Longest missing intervals")) {
                    ForEach(report.largestGaps) { gap in
                        MetricRow(lang.date(gap.start) + " – " +
                                  lang.date(gap.end), formatDuration(gap.seconds))
                    }
                }
            }
        }
        ArchivePanel(lang("使用率、温度与功耗", "Utilization, temperature and power")) {
            ForEach(SystemReport.averageMetrics) { metric in
                let stats = report.statistics[metric] ?? ReportStatistic()
                MetricRow(metric.title(lang), metric.display(stats.average, lang) + " / " + metric.display(stats.maximum, lang))
                Text(lang("平均 / 峰值 · \(stats.count) 个有效样本", "Mean / peak · \(stats.count) valid samples"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        ArchivePanel(lang("内存压力、Swap 与磁盘容量", "Memory pressure, swap and disk capacity")) {
            ForEach([1, 2, 4, 0], id: \.self) { value in
                MetricRow(HistoryMetric.memoryPressure.display(Double(value), lang), report.pressure[value, default: 0].formatted(.number.locale(lang.locale)))
            }
            Divider()
            ForEach(SystemReport.otherMetrics) { metric in
                let stats = report.statistics[metric] ?? ReportStatistic()
                MetricRow(metric.title(lang), metric.display(stats.first, lang) + " → " + metric.display(stats.last, lang))
                MetricRow(lang("区间变化", "Period change"), metric.display(stats.change, lang))
            }
        }
        ArchivePanel(lang("累计流量", "Network totals")) {
            MetricRow(lang("下载", "Downloaded"), report.networkSeconds > 0 ? MetricFormat.bytes(UInt64(report.networkIn), language: lang) : lang.unavailable)
            MetricRow(lang("上传", "Uploaded"), report.networkSeconds > 0 ? MetricFormat.bytes(UInt64(report.networkOut), language: lang) : lang.unavailable)
            MetricRow(lang("计数器有效采样时长", "Comparable counter time"), formatDuration(report.networkSeconds))
            Text(lang("仅计算所选范围内完整且可比较的计数窗口。", "Totals include complete, comparable counter windows inside the range."))
                .font(.caption).foregroundStyle(.secondary)
        }
        ArchivePanel(lang("应用排行", "Application rankings")) {
            ranking(report.cpuRank, title: lang("观测 CPU 时间", "Observed CPU time")) {
                $0.cpuSeconds.map(formatDuration) ?? lang.unavailable
            }
            Divider()
            ranking(report.memoryRank, title: lang("平均成员足迹之和", "Mean summed footprints")) {
                $0.averageMemory.map { MetricFormat.bytes(UInt64($0), language: lang) } ?? lang.unavailable
            }
        }
        ArchivePanel(lang("异常事件", "Diagnostic events")) {
            MetricRow(lang("总数", "Total"), report.eventTotal.formatted(.number.locale(lang.locale)))
            ForEach(report.eventCounts.indices, id: \.self) { index in
                let tally = report.eventCounts[index]
                MetricRow(tally.kind.title(lang) + " · " + tally.phase.title(lang), tally.count.formatted(.number.locale(lang.locale)))
            }
        }
    }

    @ViewBuilder private func ranking(_ rows: [ApplicationAggregate], title: String,
                                      format: @escaping (ApplicationAggregate) -> String) -> some View {
        Text(title).fontWeight(.medium)
        if rows.isEmpty { Text(lang.unavailable).foregroundStyle(.secondary) }
        ForEach(rows) { row in MetricRow(row.identity.name, format(row)) }
    }

    @MainActor private func refresh() async {
        request += 1
        let token = request
        working = true
        message = nil
        summary = nil
        defer { if token == request { working = false } }
        do {
            let incoming = try await store.report(range: range)
            guard token == request, !Task.isCancelled else { return }
            summary = incoming
        } catch {
            guard token == request, !Task.isCancelled else { return }
            message = lang.operationError(error.localizedDescription)
        }
    }

    private func save(csv: Bool) {
        guard let summary else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = csv ? [.commaSeparatedText] : [.plainText]
        panel.nameFieldStringValue = "OpenNative Monitor report.\(csv ? "csv" : "txt")"
        panel.title = csv ? lang("导出 CSV 报告", "Export CSV report") : lang("导出文本报告", "Export text report")
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    try await store.export(summary, text: csv ? nil : lang, to: url)
                    message = lang("报告已保存。", "Report saved.")
                } catch {
                    message = lang.operationError(error.localizedDescription)
                }
            }
        }
    }
}
