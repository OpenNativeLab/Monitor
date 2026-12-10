import SwiftUI

struct MiniMonitorView: View {
    let monitor: Monitor
    @ObservedObject var preferences: Preferences
    let openDashboard: () -> Void

    var body: some View {
        if preferences.miniVisible {
            LiveMiniMonitor(monitor: monitor, configuration: preferences.mini, openDashboard: openDashboard)
                .environment(\.appLanguage, preferences.language)
                .environment(\.locale, Locale(identifier: preferences.language.rawValue))
        }
    }
}

private struct LiveMiniMonitor: View {
    @ObservedObject var monitor: Monitor
    let configuration: MiniConfiguration
    let openDashboard: () -> Void

    var body: some View {
        MiniMonitorContent(state: monitor.state, configuration: configuration, openDashboard: openDashboard)
    }
}

struct MiniMonitorContent: View {
    let state: MonitorState
    let configuration: MiniConfiguration
    let openDashboard: () -> Void
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme

    private var palette: MonitorPalette { MonitorPalette(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 5) {
                    if state.isPaused { Image(systemName: "pause.circle.fill") }
                    else { OpenNativeMark() }
                    Text(state.isPaused ? lang("已暂停", "Paused") : lang("实时监控", "Live"))
                }
                .font(.caption.weight(.semibold)).foregroundStyle(palette.mint)
                Spacer(minLength: 4)
                if configuration.floats {
                    Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                        .accessibilityLabel(lang("窗口置顶", "Always on top"))
                }
                Button(action: openDashboard) { Image(systemName: "rectangle.on.rectangle") }
                    .buttonStyle(.bordered)
                    .help(lang("打开完整看板", "Open full dashboard"))
                    .accessibilityLabel(lang("打开完整看板", "Open full dashboard"))
            }
            .padding(.horizontal, 11).padding(.top, 8)
            .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    tiles
                    if configuration.trend { trend }
                }
                .padding(.horizontal, 10).padding(.bottom, 10)
            }
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.canvas)
    }

    @ViewBuilder var tiles: some View {
        if configuration.layout == .strip {
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(configuration.metrics) { metric in cell(metric, compact: true).frame(width: 76) }
                }
            }
            .scrollIndicators(.hidden)
        } else {
            let columns: [GridItem] = switch configuration.layout {
            case .vertical: [GridItem(.flexible())]
            case .grid: Array(repeating: GridItem(.flexible(), spacing: 6), count: 2)
            default: [GridItem(.adaptive(minimum: 86), spacing: 6)]
            }
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(configuration.metrics) { metric in cell(metric, compact: false) }
            }
        }
    }

    private func cell(_ metric: StatusMetric, compact: Bool) -> some View {
        Group {
            if configuration.layout == .vertical {
                HStack(spacing: 8) {
                    label(metric)
                    Spacer(minLength: 4)
                    reading(metric)
                }
                .frame(height: 32)
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    if compact {
                        Label(metric.symbol, systemImage: metric.icon)
                            .font(.caption2).foregroundStyle(.secondary)
                            .accessibilityLabel(metric.title(lang))
                    } else { label(metric) }
                    reading(metric)
                }
                .frame(height: compact ? 37 : 47)
            }
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(palette.border) }
        .accessibilityElement(children: .combine)
    }

    private var trend: some View {
        let eligible: [(StatusMetric, KeyPath<MetricPoint, Double?>, Color)] = [
            (.cpu, \.cpu, palette.blue), (.gpu, \.gpu, palette.violet), (.memory, \.memory, palette.mint),
            (.disk, \.diskFraction, palette.amber)
        ]
        let history = state.history.drop(while: { (state.time ?? $0.time) - $0.time > 60 })
        let selected = eligible.filter { configuration.metrics.contains($0.0) }
        let series = (selected.isEmpty ? Array(eligible.prefix(1)) : selected).map { metric, path, color in
            let points = history.compactMap { sample -> PlotReading? in
                guard metric != .gpu || sample.freshGPU else { return nil }
                return PlotReading(date: sample.date, value: sample[keyPath: path].map { $0 * 100 }, segment: sample.segment)
            }
            return PlotSeries(id: metric.symbol, color: color, points: points, maximumGap: 11)
        }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(lang("最近 60 秒", "Last 60 s")).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                ForEach(series) { item in
                    Label(item.id, systemImage: "circle.fill").foregroundStyle(item.color)
                }
            }.font(.caption2)
            MetricPlot(series: series, end: history.last?.date ?? .now, duration: 60, ceiling: 100,
                       height: 42, summary: false, showAxis: false, format: { MetricFormat.percent($0 / 100) })
        }
        .padding(6)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 7))
    }

    private func label(_ metric: StatusMetric) -> some View {
        Label(metric.title(lang), systemImage: metric.icon)
            .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
            .lineLimit(1).minimumScaleFactor(0.75)
    }

    private func reading(_ metric: StatusMetric) -> some View {
        let value = metric.value(in: state, language: lang, compact: true)
        return Text(value)
            .font(.system(size: configuration.layout == .horizontal ? 15 : 13, weight: .semibold).monospacedDigit())
            .foregroundStyle(value == "—" ? Color.secondary : Color.primary)
            .lineLimit(1).minimumScaleFactor(0.62)
            .accessibilityLabel(value == "—" ? lang.unavailable : value)
    }
}
