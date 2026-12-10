import Foundation

enum DiagnosticLevel: Int, Codable, CaseIterable, Identifiable, Sendable {
    case unknown, normal, attention, severe
    var id: Self { self }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .unknown: lang("未知", "Unknown")
        case .normal: lang("正常", "Normal")
        case .attention: lang("注意", "Attention")
        case .severe: lang("严重", "Severe")
        }
    }
}

enum DiagnosticKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case cpu, gpu, memory, swap, diskSpace, diskIO, network, cpuHeat, gpuHeat, ssdHeat, thermal, appCPU, appMemory
    var id: Self { self }

    func title(_ lang: AppLanguage) -> String {
        let metric: HistoryMetric? = switch self {
        case .cpu: .cpu
        case .gpu: .gpu
        case .memory: .memoryPressure
        case .diskSpace: .diskFree
        case .thermal: .thermal
        case .cpuHeat: .cpuTemp
        case .gpuHeat: .gpuTemp
        case .ssdHeat: .ssdTemp
        case .diskIO, .network, .swap, .appCPU, .appMemory: nil
        }
        if let metric { return metric.title(lang) }
        switch self {
        case .diskIO: return lang("磁盘读写负载", "Disk I/O load")
        case .network: return lang("网络流量变化", "Network traffic change")
        case .swap: return lang("Swap 持续增长", "Sustained swap growth")
        case .appCPU: return lang("应用 CPU 占用突增", "App CPU surge")
        case .appMemory: return lang("应用内存占用突增", "App memory surge")
        default: return rawValue
        }
    }

    var unit: String {
        switch self {
        case .cpu, .gpu: "%"
        case .diskSpace: "GB"
        case .diskIO, .network: "MiB/s"
        case .swap, .appMemory: "MiB"
        case .appCPU: "pp"
        case .cpuHeat, .gpuHeat, .ssdHeat: "°C"
        case .memory, .thermal: ""
        }
    }

    func format(_ value: Double?, _ lang: AppLanguage) -> String {
        guard let value else { return lang.unavailable }
        switch self {
        case .memory: return HistoryMetric.memoryPressure.display(value, lang)
        case .thermal: return HistoryMetric.thermal.display(value, lang)
        case .cpuHeat, .gpuHeat, .ssdHeat: return HistoryMetric.cpuTemp.display(value, lang)
        default: return value.formatted(.number.precision(.fractionLength(0...1)).locale(lang.locale)) + " " + unit
        }
    }

    var rule: DiagnosticRule {
        switch self {
        case .cpu, .gpu: DiagnosticRule(warning: 80, severe: 95, hold: 60, severeHold: 120)
        case .memory: DiagnosticRule(warning: 2, severe: 4, hold: 30, severeHold: 15)
        case .swap: DiagnosticRule(warning: 256, severe: 768, hold: 0, severeHold: 0)
        case .diskSpace: DiagnosticRule(warning: 20, severe: 8, hold: 30, severeHold: 15, below: true)
        case .diskIO: DiagnosticRule(warning: 150, severe: 400, hold: 60, severeHold: 60)
        case .network: DiagnosticRule(warning: 5, severe: 20, hold: 30, severeHold: 30)
        case .cpuHeat, .gpuHeat: DiagnosticRule(warning: 85, severe: 95, hold: 60, severeHold: 30)
        case .ssdHeat: DiagnosticRule(warning: 65, severe: 75, hold: 60, severeHold: 30)
        case .thermal: DiagnosticRule(warning: 1, severe: 2, hold: 30, severeHold: 15)
        case .appCPU: DiagnosticRule(warning: 90, severe: 200, hold: 18, severeHold: 30)
        case .appMemory: DiagnosticRule(warning: 512, severe: 1536, hold: 18, severeHold: 30)
        }
    }
}

struct DiagnosticRule: Sendable {
    let warning: Double
    let severe: Double
    let hold: TimeInterval
    let severeHold: TimeInterval
    var below = false

    func thresholds(baseline: Double?) -> (warning: Double, severe: Double) {
        guard let baseline else { return (warning, severe) }
        return (max(warning, 4 * baseline, baseline + 4), max(severe, 8 * baseline, baseline + 15))
    }

    func crosses(_ value: Double, _ threshold: Double) -> Bool {
        below ? value <= threshold : value >= threshold
    }
}

struct DiagnosticReading: Identifiable, Sendable {
    let kind: DiagnosticKind
    let value: Double?
    let level: DiagnosticLevel
    let warning: Double?
    let severe: Double?
    let pending: Bool
    var enabled = true
    var warningHold: TimeInterval?
    var severeHold: TimeInterval?
    var evidence: DiagnosticEvent?
    var application: String?
    var id: DiagnosticKind { kind }

    static func unknown(_ kind: DiagnosticKind) -> Self {
        Self(kind: kind, value: nil, level: .unknown, warning: nil, severe: nil, pending: false)
    }
}

enum EventPhase: String, Codable, CaseIterable, Identifiable, Sendable {
    case active, recovered, missing
    var id: Self { self }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .active: lang("进行中", "Active")
        case .recovered: lang("已恢复", "Recovered")
        case .missing: lang("数据缺失", "Data missing")
        }
    }
}

struct EventProcess: Codable, Sendable {
    let pid: Int32
    let name: String
    let value: Double
    let date: Date
}

struct EventObservations: Codable, Sendable {
    private(set) var count = 0
    private(set) var sum = 0.0
    private(set) var peak: Double?
    private(set) var topCPU: EventProcess?
    private(set) var topMemory: EventProcess?

    var mean: Double? { count > 0 ? sum / Double(count) : nil }

    mutating func add(_ value: Double, kind: DiagnosticKind, date: Date,
                      cpu: ProcessReading?, memory: ProcessReading?) {
        count += 1
        sum += value
        if let existing = peak {
            peak = kind.rule.below ? min(existing, value) : max(existing, value)
        } else {
            peak = value
        }
        if let cpu, let usage = cpu.cpu, usage > (topCPU?.value ?? -1) {
            topCPU = EventProcess(pid: cpu.id, name: cpu.name, value: usage, date: date)
        }
        if let memory, Double(memory.memory) > (topMemory?.value ?? -1) {
            topMemory = EventProcess(pid: memory.id, name: memory.name, value: Double(memory.memory), date: date)
        }
    }
}

struct DiagnosticEvent: Identifiable, Codable, Sendable {
    let id: UUID
    let kind: DiagnosticKind
    let start: Date
    var end: Date?
    var lastObserved: Date
    let triggerValue: Double
    let triggerThreshold: Double
    let triggerLevel: DiagnosticLevel
    var peakLevel: DiagnosticLevel
    var phase: EventPhase = .active
    var hadMissingData = false
    var samples: EventObservations
    var application: String?

    var duration: TimeInterval { max(0, (end ?? lastObserved).timeIntervalSince(start)) }
}

struct DiagnosticInput: Sendable {
    let values: [DiagnosticKind: Double]
    let topCPU: ProcessReading?
    let topMemory: ProcessReading?
    let surges: [DiagnosticKind: ApplicationSurge]

    init(values: [DiagnosticKind: Double], topCPU: ProcessReading? = nil, topMemory: ProcessReading? = nil,
         surges: [DiagnosticKind: ApplicationSurge] = [:]) {
        self.values = values
        self.topCPU = topCPU
        self.topMemory = topMemory
        self.surges = surges
    }

    init(state: MonitorState, freshProcessSample: Bool, surges: [DiagnosticKind: ApplicationSurge] = [:]) {
        let mib = 1_048_576.0
        let values: [(DiagnosticKind, Double?)] = [
            (.cpu, HistoryMetric.cpu.value(from: state)), (.gpu, HistoryMetric.gpu.value(from: state)),
            (.memory, HistoryMetric.memoryPressure.value(from: state)), (.swap, HistoryMetric.swap.value(from: state).map { $0 * 1024 }),
            (.diskSpace, HistoryMetric.diskFree.value(from: state)),
            (.diskIO, state.diskIO.map { ($0.incoming + $0.outgoing) / mib }),
            (.network, state.network.map { max($0.incoming, $0.outgoing) / mib }),
            (.cpuHeat, state.hardware.cpuSensors.map(\.celsius).max() ?? state.hardware.cpuTemperature),
            (.gpuHeat, state.hardware.gpuSensors.map(\.celsius).max() ?? state.hardware.gpuTemperature),
            (.ssdHeat, state.hardware.ssdTemperature), (.thermal, HistoryMetric.thermal.value(from: state))
        ]
        self.init(values: Dictionary(uniqueKeysWithValues: values.compactMap { kind, value in
            value.flatMap { $0.isFinite ? (kind, $0) : nil }
        }), topCPU: freshProcessSample ? state.topCPU?.first : nil, topMemory: freshProcessSample ? state.topMemory?.first : nil, surges: surges)
    }
}

struct DiagnosticEvaluation {
    var readings: [DiagnosticReading] = []
    var events: [DiagnosticEvent] = []
}

struct DiagnosticEngine {
    private struct Candidate {
        let start: Date
        let time: TimeInterval
        let value: Double
        let threshold: Double
        var samples = EventObservations()
    }
    private struct Track {
        var source: String?
        var candidate: Candidate?
        var severe: Candidate?
        var event: DiagnosticEvent?
        var recovery: (date: Date, time: TimeInterval)?
    }

    private var tracks: [DiagnosticKind: Track] = [:]
    private var lastTime: TimeInterval?
    private var network: [(time: TimeInterval, value: Double)] = []
    private var swap: [(time: TimeInterval, value: Double)] = []
    private var heldNetworkBaseline: Double?
    private var lastRules: DiagnosticConfiguration?

    mutating func restore(_ events: [DiagnosticEvent]) {
        for event in events where event.end == nil { tracks[event.kind] = Track(event: event) }
    }

    mutating func interrupt() -> DiagnosticEvaluation {
        var result = DiagnosticEvaluation(readings: DiagnosticKind.allCases.map(DiagnosticReading.unknown))
        lastTime = nil
        network.removeAll(keepingCapacity: true)
        heldNetworkBaseline = nil
        swap.removeAll(keepingCapacity: true)
        for kind in DiagnosticKind.allCases {
            var track = tracks[kind] ?? Track()
            if let update = Self.missing(&track) { result.events.append(update) }
            tracks[kind] = track
        }
        return result
    }

    mutating func evaluate(_ input: DiagnosticInput, date: Date, at time: TimeInterval,
                           rules: DiagnosticConfiguration = .init()) -> DiagnosticEvaluation {
        var result = DiagnosticEvaluation()
        if let lastTime, time <= lastTime || time - lastTime > 8 {
            result.events = interrupt().events
        }
        if let lastRules, lastRules != rules {
            let changed = DiagnosticKind.allCases.filter { lastRules[$0] != rules[$0] }
            for kind in changed {
                if var event = tracks[kind]?.event {
                    event.phase = .missing
                    event.hadMissingData = true
                    event.end = event.lastObserved
                    result.events.append(event)
                }
                tracks[kind] = nil
            }
        }
        lastRules = rules
        lastTime = time
        let baseline = networkBaseline(input.values[.network], at: time)
        let swapGrowth = swapGrowth(input.values[.swap], at: time)

        for kind in DiagnosticKind.allCases {
            let configured = rules[kind]
            let rule = configured.rule(for: kind)
            let limits = rule.thresholds(baseline: kind == .network ? baseline : nil)
            var track = tracks[kind] ?? Track()
            let surge = input.surges[kind]
            if let source = surge?.id, track.source != source {
                if var event = track.event {
                    event.phase = .missing
                    event.end = event.lastObserved
                    event.hadMissingData = true
                    result.events.append(event)
                }
                track = Track(source: source)
            }
            let value = kind == .swap ? swapGrowth : surge?.change ?? input.values[kind]
            if configured.enabled, let value, kind != .network || baseline != nil {
                var reading = Self.evaluate(kind, value: value, date: date, time: time, input: input,
                                            rule: rule, limits: limits, track: &track, updates: &result.events)
                reading.warningHold = rule.hold
                reading.severeHold = rule.severeHold
                reading.evidence = track.event
                reading.application = surge?.title
                result.readings.append(reading)
            } else if !configured.enabled {
                if var event = track.event {
                    event.phase = .missing
                    event.hadMissingData = true
                    event.end = event.lastObserved
                    result.events.append(event)
                }
                var reading = DiagnosticReading.unknown(kind)
                reading.enabled = false
                result.readings.append(reading)
                track = Track()
            } else {
                if let event = Self.missing(&track) { result.events.append(event) }
                result.readings.append(.unknown(kind))
            }
            tracks[kind] = track
        }
        return result
    }

    private static func evaluate(_ kind: DiagnosticKind, value: Double, date: Date, time: TimeInterval,
                                 input: DiagnosticInput, rule: DiagnosticRule, limits: (warning: Double, severe: Double),
                                 track: inout Track, updates: inout [DiagnosticEvent]) -> DiagnosticReading {
        let surge = input.surges[kind]
        let cpu = kind == .appCPU ? surge?.representative : (kind == .appMemory ? nil : input.topCPU)
        let memory = kind == .appMemory ? surge?.representative : (kind == .appCPU ? nil : input.topMemory)
        let warning = rule.crosses(value, limits.warning)
        let severe = rule.crosses(value, limits.severe)
        if severe {
            if track.severe == nil { track.severe = Candidate(start: date, time: time, value: value, threshold: limits.severe) }
        } else {
            track.severe = nil
        }
        let hasIndependentObservations = surge.map { $0.observations >= 2 } ?? true
        let confirmedSevere = hasIndependentObservations && (track.severe.map { time - $0.time >= rule.severeHold } ?? false)
        var level = DiagnosticLevel.normal
        if warning {
            track.recovery = nil
            if var event = track.event {
                event.lastObserved = max(event.lastObserved, date)
                event.phase = .active
                event.samples.add(value, kind: kind, date: date, cpu: cpu, memory: memory)
                if confirmedSevere { event.peakLevel = .severe }
                track.event = event
                updates.append(event)
                level = confirmedSevere ? .severe : .attention
            } else {
                var candidate = track.candidate ?? Candidate(start: date, time: time, value: value, threshold: limits.warning)
                candidate.samples.add(value, kind: kind, date: date, cpu: cpu, memory: memory)
                track.candidate = candidate
                if hasIndependentObservations && (confirmedSevere || time - candidate.time >= rule.hold) {
                    level = confirmedSevere ? .severe : .attention
                    let trigger = confirmedSevere ? track.severe ?? candidate : candidate
                    let event = DiagnosticEvent(id: UUID(), kind: kind, start: candidate.start, lastObserved: date,
                                                triggerValue: trigger.value, triggerThreshold: trigger.threshold,
                                                triggerLevel: level, peakLevel: level, samples: candidate.samples, application: surge?.title)
                    track.event = event
                    track.candidate = nil
                    updates.append(event)
                }
            }
        } else {
            track.candidate = nil
            if var event = track.event {
                let recovery = track.recovery ?? (date, time)
                track.recovery = recovery
                if time - recovery.time >= 15 {
                    event.phase = .recovered
                    event.end = max(event.start, recovery.date)
                    updates.append(event)
                    track.event = nil
                    track.recovery = nil
                } else {
                    level = event.phase == .missing ? .unknown : .attention
                }
            }
        }
        return DiagnosticReading(kind: kind, value: value, level: level,
                                 warning: limits.warning, severe: limits.severe,
                                 pending: (warning && track.event == nil) || track.recovery != nil)
    }

    private static func missing(_ track: inout Track) -> DiagnosticEvent? {
        track.candidate = nil
        track.severe = nil
        track.recovery = nil
        guard var event = track.event, event.phase != .missing else { return nil }
        event.phase = .missing
        event.hadMissingData = true
        track.event = event
        return event
    }

    private mutating func networkBaseline(_ value: Double?, at time: TimeInterval) -> Double? {
        guard let value else {
            network.removeAll(keepingCapacity: true)
            heldNetworkBaseline = nil
            return nil
        }
        if let heldNetworkBaseline, let track = tracks[.network], track.candidate != nil || track.event?.phase == .active {
            return heldNetworkBaseline
        }
        network.removeAll { time - $0.time > 300 }
        let ordered = network.map(\.value).sorted()
        let baseline = ordered.count >= 12 && time - (network.first?.time ?? time) >= 60
            ? ordered[ordered.count / 2] : nil
        if let baseline, !DiagnosticKind.network.rule.crosses(value, DiagnosticKind.network.rule.thresholds(baseline: baseline).warning) {
            network.append((time, value))
        } else if baseline == nil {
            network.append((time, value))
        }
        heldNetworkBaseline = baseline
        return baseline
    }

    private mutating func swapGrowth(_ value: Double?, at time: TimeInterval) -> Double? {
        guard let value else {
            swap.removeAll(keepingCapacity: true)
            return nil
        }
        swap.append((time, value))
        // Retain the last point at or immediately before the five-minute boundary.
        if let baseline = swap.lastIndex(where: { time - $0.time >= 300 }), baseline > 0 {
            swap.removeFirst(baseline)
        }
        guard let first = swap.first, time - first.time >= 300 else { return nil }
        let bands = [0.0, 100.0, 200.0, 300.0].map { offset in
            swap.last(where: { $0.time <= first.time + offset })?.value ?? first.value
        }
        guard zip(bands, bands.dropFirst()).allSatisfy({ $1 - $0 >= 16 }), value >= bands[3] else { return 0 }
        return value - first.value
    }
}

struct DiagnosticSettings: Codable, Equatable, Sendable {
    var enabled = true
    var notify = false
    var cooldown: Double = 600
    var warning: Double
    var severe: Double
    var hold: Double
    var severeHold: Double

    init(_ rule: DiagnosticRule) {
        warning = rule.warning
        severe = rule.severe
        hold = rule.hold
        severeHold = rule.severeHold
    }

    func rule(for kind: DiagnosticKind) -> DiagnosticRule {
        let original = kind.rule
        let thresholds = [warning, severe]
        guard thresholds.allSatisfy({ $0.isFinite && (0...1_000_000).contains($0) }),
              original.below ? severe <= warning : warning <= severe,
              hold.isFinite, severeHold.isFinite else { return original }
        return DiagnosticRule(warning: warning, severe: severe,
                              hold: min(3600, max(0, hold)), severeHold: min(3600, max(0, severeHold)), below: original.below)
    }
}

struct DiagnosticConfiguration: Codable, Equatable, Sendable {
    private var overrides: [DiagnosticKind: DiagnosticSettings] = [:]

    subscript(kind: DiagnosticKind) -> DiagnosticSettings {
        get { overrides[kind] ?? DiagnosticSettings(kind.rule) }
        set { overrides[kind] = newValue }
    }
}

extension DiagnosticKind {
    func guidance(_ lang: AppLanguage) -> String {
        switch self {
        case .cpu, .appCPU:
            lang("对照占用排行和应用正在执行的任务，确认负载是否符合预期。", "Compare CPU leaders with the tasks they are running.")
        case .gpu:
            lang("对照高负载时段的渲染、视频或计算任务。进程排行依据 CPU 和内存。", "Check for rendering, video or compute work during the interval. Process rankings use CPU and memory.")
        case .memory, .swap, .appMemory:
            lang("对照应用内存排行，并检查内存压力和 Swap 是否同期上升。", "Compare app memory leaders and check whether pressure and swap rose together.")
        case .diskSpace:
            lang("在磁盘分析中检查已授权目录及容器可用容量。", "Use Disk analysis to review container space and a folder you select.")
        case .diskIO:
            lang("对照备份或大文件任务时段。进程 I/O 归因当前未知。", "Compare the interval with backup or large-file jobs. Per-process I/O attribution is unknown.")
        case .network:
            lang("对照接口切换、同步或下载时点。", "Compare interface changes and the timing of sync or download activity.")
        case .cpuHeat, .gpuHeat, .ssdHeat, .thermal:
            lang("对照温度、热状态和持续负载，确认设备散热条件。", "Compare temperature, thermal state and sustained load, and check the device's cooling conditions.")
        }
    }
}

extension DiagnosticKind {
    func possibleCauses(_ lang: AppLanguage) -> String {
        switch self {
        case .cpu, .appCPU: lang("长时间计算或并发后台任务", "Long computations or concurrent background work")
        case .gpu: lang("渲染、视频处理或 GPU 计算", "Rendering, video processing or GPU compute")
        case .memory, .swap, .appMemory: lang("并发应用、缓存或工作集增大", "Concurrent apps, caches or growing working sets")
        case .diskSpace: lang("文件、缓存或 APFS 快照占用", "Files, caches or APFS snapshots consuming capacity")
        case .diskIO: lang("备份、同步或批量读写", "Backup, sync or bulk I/O")
        case .network: lang("连接切换、同步或下载", "Connection changes, sync or downloads")
        case .cpuHeat, .gpuHeat, .ssdHeat, .thermal: lang("持续负载或散热条件变化", "Sustained load or changing cooling conditions")
        }
    }
}
