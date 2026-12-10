import SwiftUI

struct PlotReading: Equatable {
    let date: Date
    let value: Double?
    var segment = 0
    var minimum: Double?
    var maximum: Double?
    var count = 1

    func connects(to previous: Self?, within gap: TimeInterval) -> Bool {
        guard let previous, previous.value != nil, value != nil, previous.segment == segment else { return false }
        let delta = date.timeIntervalSince(previous.date)
        return delta > 0 && delta <= gap
    }

    static func nearest(to date: Date, in readings: [Self], within gap: TimeInterval) -> Self? {
        let best = readings.min {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        }
        guard let best, best.value != nil, abs(best.date.timeIntervalSince(date)) <= gap else { return nil }
        return best
    }
}

struct PlotSeries: Identifiable {
    let id: String
    let color: Color
    let points: [PlotReading]
    let maximumGap: TimeInterval
    var hoverTolerance: TimeInterval? = nil

    var statistics: (minimum: Double, mean: Double, maximum: Double)? {
        var low = Double.infinity
        var high = -Double.infinity
        var count = 0
        var total = 0.0
        for point in points {
            guard let value = point.value else { continue }
            low = min(low, point.minimum ?? value)
            high = max(high, point.maximum ?? value)
            count += point.count
            total += value * Double(point.count)
        }
        return count > 0 ? (low, total / Double(count), high) : nil
    }
}

struct MetricPlot: View {
    let series: [PlotSeries]
    let end: Date
    let duration: TimeInterval
    var ceiling: Double? = nil
    var height: CGFloat = 124
    var summary = true
    var showAxis = true
    var categorical = false
    var fixedCeiling = false
    var floatingHover = false
    var precision: ((Double) -> String)? = nil
    let format: (Double) -> String

    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    @State private var hover: Double?

    private var start: Date { end.addingTimeInterval(-duration) }
    private let tickWidth = 69.0
    private var palette: MonitorPalette { MonitorPalette(dark: scheme == .dark) }

    var body: some View {
        let stats = series.map { ($0, summary || !fixedCeiling ? $0.statistics : nil) }
        let highest = stats.compactMap { $0.1?.maximum }.max() ?? 0
        let maximum = max(ceiling ?? 0, highest, 1)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                if showAxis {
                    VStack(alignment: .trailing, spacing: 0) {
                        axisValue(maximum)
                        Spacer(minLength: 0)
                        axisValue(maximum / 2)
                        Spacer(minLength: 0)
                        axisValue(0)
                    }
                    .frame(width: tickWidth, height: height)
                    .accessibilityHidden(true)
                }
                graph(maximum).frame(height: height)
                    .overlay(alignment: (hover ?? 0) < 0.5 ? .topTrailing : .topLeading) {
                        if floatingHover, let hover {
                            hoverReadings(hover)
                                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(palette.border) }
                                .padding(4).allowsHitTesting(false)
                        }
                    }
            }
            if showAxis {
                HStack {
                    axisDate(start)
                    Spacer(minLength: 5)
                    axisDate(start.addingTimeInterval(duration / 2))
                    Spacer(minLength: 5)
                    axisDate(end)
                }
                .padding(.leading, tickWidth + 7)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                if !floatingHover, let hover { hoverReadings(hover) }
            }
            if summary {
                ForEach(stats, id: \.0.id) { item, values in
                    if let values {
                        HStack(spacing: 7) {
                            Circle().fill(item.color).frame(width: 6, height: 6).accessibilityHidden(true)
                            Text(item.id).lineLimit(1)
                            Spacer(minLength: 2)
                            Text(categorical
                                 ? lang("低 \(format(values.minimum)) · 高 \(format(values.maximum))",
                                        "Min \(format(values.minimum)) · Max \(format(values.maximum))")
                                 : lang("低 \(format(values.minimum)) · 均 \(format(values.mean)) · 高 \(format(values.maximum))",
                                        "Min \(format(values.minimum)) · Avg \(format(values.mean)) · Max \(format(values.maximum))"))
                                .monospacedDigit().multilineTextAlignment(.trailing)
                        }
                        .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func graph(_ maximum: Double) -> some View {
        Canvas { context, size in
            let frame = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 2)
            var grid = Path()
            for y in [frame.minY, frame.midY, frame.maxY] {
                grid.move(to: CGPoint(x: frame.minX, y: y))
                grid.addLine(to: CGPoint(x: frame.maxX, y: y))
            }
            context.stroke(grid, with: .color(palette.border), lineWidth: 1)
            for item in series {
                draw(item, maximum: maximum, frame: frame, context: context)
            }
        }
        .overlay {
            if series.allSatisfy({ $0.points.allSatisfy { $0.value == nil } }) {
                Text(lang.unavailable).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .overlay {
            if showAxis {
                GeometryReader { geometry in
                    ZStack(alignment: .topLeading) {
                        if let hover {
                            Rectangle().fill(Color.secondary.opacity(0.65)).frame(width: 1)
                                .offset(x: hover * geometry.size.width)
                        }
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let point): hover = min(1, max(0, point.x / max(1, geometry.size.width)))
                                case .ended: hover = nil
                                }
                            }
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func draw(_ item: PlotSeries, maximum: Double, frame: CGRect, context: GraphicsContext) {
        func y(_ value: Double) -> Double { frame.maxY - frame.height * min(1, max(0, value / maximum)) }
        var line = Path()
        var whiskers = Path()
        var previous: PlotReading?
        for data in item.points {
            guard let value = data.value else { previous = nil; continue }
            let offset = data.date.timeIntervalSince(start)
            guard offset >= 0, offset <= duration else { continue }
            let x = frame.minX + frame.width * offset / duration
            let point = CGPoint(x: x, y: y(value))
            if data.connects(to: previous, within: item.maximumGap) {
                line.addLine(to: point)
            } else {
                line.move(to: point)
                context.fill(Path(ellipseIn: CGRect(x: x - 1.7, y: point.y - 1.7, width: 3.4, height: 3.4)),
                             with: .color(item.color))
            }
            if let low = data.minimum, let high = data.maximum, high > low {
                whiskers.move(to: CGPoint(x: x, y: y(low)))
                whiskers.addLine(to: CGPoint(x: x, y: y(high)))
            }
            previous = data
        }
        if !whiskers.isEmpty { context.stroke(whiskers, with: .color(item.color.opacity(0.38)), lineWidth: 1) }
        context.stroke(line, with: .color(item.color), style: StrokeStyle(lineWidth: showAxis ? 1.7 : 1.45, lineCap: .round))
    }

    private func axisValue(_ value: Double) -> some View {
        Text(format(value)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            .lineLimit(1).minimumScaleFactor(0.65)
    }

    private func axisDate(_ date: Date) -> Text {
        let labelsDays = duration >= 86_400
        return Text(lang.date(date, date: labelsDays ? .abbreviated : .omitted,
                              time: labelsDays ? .omitted : (duration <= 300 ? .standard : .shortened)))
    }

    private func hoverReadings(_ fraction: Double) -> some View {
        let at = start.addingTimeInterval(fraction * duration)
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(series) { item in
                if let reading = PlotReading.nearest(to: at, in: item.points,
                    within: item.hoverTolerance ?? min(20, item.maximumGap / 1.8)), let value = reading.value {
                    let timestamp = lang.date(reading.date, date: duration >= 86400 ? .abbreviated : .omitted, time: .standard)
                    let envelope = if let low = reading.minimum, let high = reading.maximum, !categorical, reading.count > 1 {
                        " · " + format(low) + " – " + format(high)
                    } else { "" }
                    Text(timestamp + "  " + item.id + "  " + (precision ?? format)(value) + envelope)
                } else {
                    Text(item.id + "  " + lang("此时段无有效样本", "No sample here"))
                }
            }
        }
        .font(.caption.monospacedDigit())
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(palette.canvas, in: RoundedRectangle(cornerRadius: 5))
    }
}
