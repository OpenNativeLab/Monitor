import Foundation

struct PowerObservation: Sendable {
    let date: Date
    let monotonic: TimeInterval
    let cadence: TimeInterval
    let watts: Double?
}

struct EnergyWindow: Identifiable, Sendable {
    let start: Date
    let end: Date
    var id: Date { start }
    private(set) var coveredSeconds = 0.0
    private(set) var wattSeconds = 0.0
    private(set) var peak: Double?
    private(set) var samples = 0

    var wattHours: Double? { coveredSeconds > 0 ? wattSeconds / 3600 : nil }
    var mean: Double? { coveredSeconds > 0 ? wattSeconds / coveredSeconds : nil }
    var coverage: Double { min(1, coveredSeconds / max(1, end.timeIntervalSince(start))) }

    mutating func sample(_ row: PowerObservation) {
        guard row.date >= start, row.date <= end, let watts = Self.valid(row.watts) else { return }
        peak = max(peak ?? watts, watts)
        samples += 1
    }

    mutating func integrate(_ earlier: PowerObservation, _ later: PowerObservation) {
        guard let a = Self.valid(earlier.watts), let b = Self.valid(later.watts) else { return }
        let wall = later.date.timeIntervalSince(earlier.date)
        let active = later.monotonic - earlier.monotonic
        guard active > 0, active <= max(earlier.cadence, later.cadence) + 1.4,
              wall > 0, abs(wall - active) < 1 else { return }
        let lower = max(start, earlier.date)
        let upper = min(end, later.date)
        let seconds = upper.timeIntervalSince(lower)
        guard seconds > 0 else { return }
        func value(at point: Date) -> Double {
            a + (b - a) * point.timeIntervalSince(earlier.date) / wall
        }
        wattSeconds += seconds * (value(at: lower) + value(at: upper)) / 2
        coveredSeconds += seconds
    }

    static func valid(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (0.01...500).contains(value) else { return nil }
        return value
    }
}

struct EnergyReport: Sendable {
    var hour: EnergyWindow
    var day: EnergyWindow
    var days: [EnergyWindow]
    var week: EnergyWindow

    init(now: Date, calendar: Calendar = .current) {
        hour = EnergyWindow(start: now.addingTimeInterval(-3600), end: now)
        day = EnergyWindow(start: now.addingTimeInterval(-86_400), end: now)
        let start = now.addingTimeInterval(-604_800)
        week = EnergyWindow(start: start, end: now)
        // Group the rolling week by local dates, including the two partial edge days.
        var cursor = start
        var buckets: [EnergyWindow] = []
        while cursor < now {
            let end = min(now, calendar.dateInterval(of: .day, for: cursor)?.end ?? now)
            guard end > cursor else { break }
            buckets.append(EnergyWindow(start: cursor, end: end))
            cursor = end
        }
        days = buckets
    }

    mutating func accept(_ sample: PowerObservation, after previous: PowerObservation?) {
        hour.sample(sample)
        day.sample(sample)
        week.sample(sample)
        for index in days.indices where sample.date >= days[index].start && sample.date <= days[index].end {
            days[index].sample(sample)
        }
        if let previous {
            hour.integrate(previous, sample)
            day.integrate(previous, sample)
            week.integrate(previous, sample)
            for index in days.indices where previous.date < days[index].end && sample.date > days[index].start {
                days[index].integrate(previous, sample)
            }
        }
    }
}

enum RunEventKind: String, Identifiable, CaseIterable, Sendable {
    case interfaceChange, sleep, wake, appLaunch, appExit, deviceConnected, deviceDisconnected, sampleGap
    var id: Self { self }
    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .interfaceChange: lang("网络接口变化", "Network interfaces changed")
        case .sleep: lang("系统进入睡眠", "System sleep")
        case .wake: lang("系统唤醒", "System wake")
        case .appLaunch: lang("应用启动", "App launched")
        case .appExit: lang("应用退出", "App exited")
        case .deviceConnected: lang("设备连接", "Device connected")
        case .deviceDisconnected: lang("设备断开", "Device disconnected")
        case .sampleGap: lang("采样间断", "Sampling gap")
        }
    }
}

struct RunEvent: Identifiable, Sendable {
    let id: Int64
    let date: Date
    let kind: RunEventKind
    let note: String?
}
