import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class HistoryViewModel: ObservableObject {
    @Published private(set) var result = HistoryResult()
    @Published private(set) var message: String?
    @Published private(set) var updated: Date?
    @Published private(set) var working = false
    private let store: HistoryStore
    private var request = 0

    init(store: HistoryStore) { self.store = store }

    func refresh(_ metric: HistoryMetric, _ range: HistoryRange) async {
        request += 1
        let expected = request
        let now = Date()
        working = true
        message = nil
        defer { if request == expected { working = false } }
        do {
            let incoming = try await store.query(metric, range: range, now: now)
            guard request == expected, !Task.isCancelled else { return }
            result = incoming
            updated = now
        } catch {
            guard request == expected else { return }
            result = HistoryResult()
            message = error.localizedDescription
        }
    }

    func export(_ range: HistoryRange, _ lang: AppLanguage) {
        let save = NSSavePanel()
        save.allowedContentTypes = [.commaSeparatedText]
        save.nameFieldStringValue = "OpenNative Monitor \(Date().formatted(.iso8601.year().month().day())).csv"
        save.title = lang("导出历史数据", "Export monitoring history")
        save.begin { [weak self] response in
            guard response == .OK, let url = save.url, let self else { return }
            Task { @MainActor in
                self.message = nil
                do {
                    try await self.store.export(range: range, to: url)
                    self.message = lang("CSV 已保存。", "CSV saved.")
                } catch {
                    self.message = error.localizedDescription
                }
            }
        }
    }
}

struct HistoryPage: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var model: HistoryViewModel
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme

    private var metric: HistoryMetric { preferences.historyMetric }
    private var range: HistoryRange { preferences.historyRange }
    private var palette: MonitorPalette { MonitorPalette(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(lang("历史记录", "History")).font(.system(size: 29, weight: .semibold)).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { pickers; Spacer(); actions }
                VStack(alignment: .leading, spacing: 10) { pickers; actions }
            }
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Text(metric.title(lang)).font(.headline)
                    Spacer()
                    Text(range.title(lang)).font(.caption).foregroundStyle(.secondary)
                }
                historyPlot

            }
            .padding(15)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border) }
            MetricRow(lang("实际数据库占用", "Allocated database space"), MetricFormat.bytes(model.result.bytes, language: lang))
            MetricRow(lang("此范围有效样本", "Samples in range"), model.result.count.formatted(.number.locale(lang.locale)))
            if let updated = model.updated {
                MetricRow(lang("上次读取", "Last refresh"), lang.date(updated, date: .omitted, time: .standard))
            }
            Text(lang("约每 5 秒选取实测快照，每 10 秒批量写入。暂停、睡眠及缺失区间保留断点。CSV 导出本范围全部指标。",
                      "A measured snapshot is selected about every 5 s and batched every 10 s. Pauses, sleep and missing samples leave gaps. CSV includes all metrics for the range."))
                .font(.caption).foregroundStyle(.secondary)
            if let message = model.message { Text(message).font(.caption).foregroundStyle(.secondary) }
            Spacer(minLength: 0)
        }
        .padding(21)
        .task(id: "\(metric.rawValue):\(range.rawValue)") {
            await model.refresh(metric, range)
        }
    }

    private var pickers: some View {
        HStack(spacing: 12) {
            Picker(lang("指标", "Metric"), selection: $preferences.historyMetric) {
                ForEach(HistoryMetric.allCases) { Text($0.title(lang)).tag($0) }
            }
            .fixedSize()
            Picker(lang("时间", "Range"), selection: $preferences.historyRange) {
                ForEach(HistoryRange.allCases) { Text($0.title(lang)).tag($0) }
            }
            .fixedSize()
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                Task { await model.refresh(metric, range) }
            } label: { Label(lang("刷新", "Refresh"), systemImage: "arrow.clockwise") }
            .disabled(model.working)
            Button {
                model.export(range, lang)
            } label: { Label(lang("导出 CSV", "Export CSV"), systemImage: "square.and.arrow.up") }
        }
        .buttonStyle(.bordered)
    }

    private var historyPlot: some View {
        let end = model.updated ?? .now
        let duration = Double(range.rawValue)
        let cadence: Double = switch metric {
        case .ssdTemp, .smartWarnings: 65
        case .cpuTemp, .gpuTemp, .fan, .cpuPower, .gpuPower, .anePower, .chipPower,
             .systemPower, .eClock, .pClock, .gClock: 12
        default: 8
        }
        let bucket = Double(range.bucket)
        let start = end.addingTimeInterval(-duration)
        var segment = 0
        var previous: HistoryPoint?
        let points = model.result.points.map { point -> PlotReading in
            let earlierBucket = previous.map { Int($0.date.timeIntervalSince(start) / bucket) }
            let currentBucket = Int(point.date.timeIntervalSince(start) / bucket)
            let missingBucket = earlierBucket.map { currentBucket - $0 > 1 && cadence <= bucket } ?? false
            if previous?.segment != point.segment || missingBucket { segment += 1 }
            previous = point
            return PlotReading(date: point.date, value: point.mean, segment: segment,
                               minimum: point.minimum, maximum: point.maximum, count: point.count)
        }
        let scale = (metric == .cpu || metric == .gpu || metric == .memory) ? 100.0 : nil
        let plot = PlotSeries(id: metric.title(lang), color: palette.mint, points: points,
                              maximumGap: max(cadence, bucket * 1.5),
                              hoverTolerance: max(cadence / 2, bucket * 0.5))
        return MetricPlot(series: [plot], end: end, duration: duration, ceiling: scale, height: 172,
                          categorical: metric.categorical, precision: { metric.display($0, lang) },
                          format: { metric.display($0, lang) })
    }

}
