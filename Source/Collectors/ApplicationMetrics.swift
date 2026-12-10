import Darwin
import Foundation

struct ApplicationIdentity: Hashable, Codable, Sendable {
    let id: String
    let name: String
    let bundleID: String?
    let isApplication: Bool

    static func resolve(path: String?, pid: pid_t, start: UInt64, name: () -> String) -> Self {
        guard let path else {
            return Self(id: "pid:\(pid):\(start)", name: name(), bundleID: nil, isApplication: false)
        }
        var directory = URL(fileURLWithPath: path).deletingLastPathComponent()
        var application: URL?
        while directory.path != "/" {
            if directory.pathExtension.lowercased() == "app" { application = directory }
            directory.deleteLastPathComponent()
        }
        if let application {
            let bundle = Bundle(url: application)
            let title = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? application.deletingPathExtension().lastPathComponent
            return Self(id: application.path, name: title, bundleID: bundle?.bundleIdentifier, isApplication: true)
        }
        return Self(id: path, name: URL(fileURLWithPath: path).lastPathComponent, bundleID: nil, isApplication: false)
    }
}

struct ApplicationReading: Identifiable {
    var id: String { identity.id }
    let identity: ApplicationIdentity
    var members: [ProcessReading] = []
    var cpu: Double?
    var cpuSeconds: Double?
    var lifetimeSeconds: Double?
    var observedSeconds: Double?
    var memory: UInt64 = 0
}

struct ApplicationSnapshot {
    let applications: [ApplicationReading]
    let topCPU: [ProcessReading]
    let topMemory: [ProcessReading]
}

final class ApplicationReader {
    private struct CachedIdentity {
        let start: UInt64
        let name: String
        let application: ApplicationIdentity
        let path: String?
    }

    private var identities: [pid_t: CachedIdentity] = [:]
    private var groups: [String: ApplicationIdentity] = [:]
    private var previous: (time: TimeInterval, counters: [pid_t: ProcessCounters])?

    func reset() { previous = nil }

    func read(_ counters: [pid_t: ProcessCounters]?, at time: TimeInterval) -> ApplicationSnapshot? {
        let baseline = previous
        previous = counters.map { (time, $0) }
        guard let counters else { return nil }
        identities = identities.filter { counters[$0.key]?.start == $0.value.start }
        var applications: [String: ApplicationReading] = [:]
        var processes: [ProcessReading] = []
        processes.reserveCapacity(counters.count)
        let clock = mach_absolute_time()
        let ratio = ProcessCounters.nanosecondsPerTick
        for (pid, current) in counters {
            let identity = identities[pid] ?? identify(pid, start: current.start)
            let elapsed = time - (baseline?.time ?? time)
            let cpu: Double?
            if elapsed > 0, elapsed <= 30, let old = baseline?.counters[pid] {
                cpu = current.cpu(since: old, elapsed: elapsed)
            } else {
                cpu = nil
            }
            let lifetime = current.cpuSeconds
            let age = current.start > 0 && clock >= current.start
                ? ratio.map { Double(clock - current.start) * $0 / 1_000_000_000 } : nil
            let process = ProcessReading(id: pid, name: identity.name, cpu: cpu, memory: current.footprint,
                                         lifetimeSeconds: lifetime, start: current.start, runningSeconds: age,
                                         executable: identity.path)
            var group = applications.removeValue(forKey: identity.application.id)
                ?? ApplicationReading(identity: identity.application)
            if let cpu {
                group.cpu = (group.cpu ?? 0) + cpu
                group.cpuSeconds = (group.cpuSeconds ?? 0) + cpu * elapsed
                // At least one member with the same PID and start time spans this interval.
                group.observedSeconds = elapsed
            }
            if let lifetime { group.lifetimeSeconds = (group.lifetimeSeconds ?? 0) + lifetime }
            group.memory += current.footprint
            group.members.append(process)
            applications[group.id] = group
            processes.append(process)
        }
        groups = groups.filter { applications[$0.value.id] != nil }
        return ApplicationSnapshot(
            applications: Array(applications.values),
            topCPU: Array(processes.filter { $0.cpu != nil }.sorted {
                if $0.cpu == $1.cpu { return $0.id < $1.id }
                return ($0.cpu ?? 0) > ($1.cpu ?? 0)
            }.prefix(5)),
            topMemory: Array(processes.sorted {
                if $0.memory == $1.memory { return $0.id < $1.id }
                return $0.memory > $1.memory
            }.prefix(5))
        )
    }

    private func identify(_ pid: pid_t, start: UInt64) -> CachedIdentity {
        var buffer = [CChar](repeating: 0, count: 4096)
        let bytes = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        let path = bytes > 0 ? String(cString: buffer) : nil
        let name = path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? processName(pid)
        // Bundle metadata is read once per executable path while its application is observed.
        let application: ApplicationIdentity
        if let path, let saved = groups[path] {
            application = saved
        } else {
            application = ApplicationIdentity.resolve(path: path, pid: pid, start: start) { name }
        }
        if let path, groups.count < 4096 { groups[path] = application }
        let entry = CachedIdentity(start: start, name: name, application: application, path: path)
        identities[pid] = entry
        return entry
    }
}

enum ApplicationResource: String, CaseIterable, Identifiable {
    case cpu, memory, cpuTime
    var id: Self { self }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .cpu: "CPU"
        case .memory: lang("内存", "Memory")
        case .cpuTime: lang("累计 CPU 时间", "CPU time")
        }
    }

    func rank(_ reading: ApplicationReading) -> Double {
        switch self {
        case .cpu: reading.cpu ?? -1
        case .memory: Double(reading.memory)
        case .cpuTime: reading.lifetimeSeconds ?? -1
        }
    }
}

struct ApplicationAggregate: Identifiable, Sendable {
    let identity: ApplicationIdentity
    var id: String { identity.id }
    var cpuSamples = 0
    var cpuSum = 0.0
    var cpuPeak: Double?
    var cpuSeconds: Double?
    var memorySamples = 0
    var memorySum = 0.0
    var memoryPeak = 0.0
    var cpuOutliers = 0
    var memoryOutliers = 0
    var observedSeconds: Double?

    var averageCPU: Double? { cpuSamples == 0 ? nil : cpuSum / Double(cpuSamples) }
    var averageMemory: Double? { memorySamples == 0 ? nil : memorySum / Double(memorySamples) }

    mutating func add(_ reading: ApplicationReading, physicalMemory: UInt64) {
        if let cpu = reading.cpu {
            cpuSamples += 1
            cpuSum += cpu
            cpuPeak = max(cpuPeak ?? cpu, cpu)
            if cpu >= 1 { cpuOutliers += 1 }
        }
        if let delta = reading.cpuSeconds { cpuSeconds = (cpuSeconds ?? 0) + delta }
        if let duration = reading.observedSeconds { observedSeconds = (observedSeconds ?? 0) + duration }
        memorySamples += 1
        memorySum += Double(reading.memory)
        memoryPeak = max(memoryPeak, Double(reading.memory))
        if physicalMemory > 0, Double(reading.memory) >= Double(physicalMemory) * 0.25 { memoryOutliers += 1 }
    }
}

struct ApplicationBucket: Identifiable, Sendable {
    let date: Date
    let aggregate: ApplicationAggregate
    var id: Date { date }
}

struct ApplicationHistory: Sendable {
    let rankings: [ApplicationAggregate]
    let buckets: [ApplicationBucket]
    var lifecycle: [RunEvent] = []
}

struct ProcessIdentity: Hashable, Sendable {
    let pid: pid_t
    let start: UInt64
}

struct ProcessHistory {
    static let duration: TimeInterval = 900
    static let limit = 64
    private struct Datum {
        let identity: ProcessIdentity
        let cpu: Double?
        let memory: UInt64
    }
    private struct Frame {
        let date: Date
        let time: TimeInterval
        let segment: Int
        let entries: [Datum]
    }
    struct Observation {
        let date: Date
        let segment: Int
        let cpu: Double?
        let memory: UInt64?
    }

    private var frames: [Frame] = []

    mutating func record(_ applications: [ApplicationReading]?, date: Date, time: TimeInterval, segment: Int) {
        let entries = applications?.flatMap { app in
            app.members.compactMap { process -> Datum? in
                guard process.start > 0 else { return nil }
                return Datum(identity: process.historyID, cpu: process.cpu, memory: process.memory)
            }
        } ?? []
        frames.removeAll { time - $0.time > Self.duration || $0.time > time }
        if frames.count >= Self.limit { frames.removeFirst(frames.count - Self.limit + 1) }
        frames.append(Frame(date: date, time: time, segment: segment, entries: entries))
    }

    func observations(for identity: ProcessIdentity) -> [Observation] {
        guard identity.start > 0 else { return [] }
        return frames.map { frame in
            let record = frame.entries.first { $0.identity == identity }
            return Observation(date: frame.date, segment: frame.segment, cpu: record?.cpu, memory: record?.memory)
        }
    }
}

struct ApplicationSurge: Sendable {
    let id: String
    let title: String
    let change: Double
    let representative: ProcessReading?
    let observations: Int
}

struct ApplicationSurgeTracker {
    private struct Baseline {
        let cpu: Double?
        let memory: Double
        let cpuRise: Int
        let memoryRise: Int
    }
    private var baselines: [String: Baseline] = [:]
    private(set) var current: [DiagnosticKind: ApplicationSurge] = [:]

    mutating func accept(_ apps: [ApplicationReading]) {
        var next: [String: Baseline] = [:]
        current.removeAll(keepingCapacity: true)
        for app in apps where app.identity.isApplication {
            let memory = Double(app.memory) / 1_048_576
            let old = baselines[app.id]
            let cpuChange = old?.cpu.flatMap { baseline in app.cpu.map { ($0 - baseline) * 100 } }
            let memoryChange = old.map { memory - $0.memory }
            let cpuRise = cpuChange.map { $0 >= 25 ? min(2, (old?.cpuRise ?? 0) + 1) : 0 } ?? 0
            let memoryRise = memoryChange.map { $0 >= 128 ? min(2, (old?.memoryRise ?? 0) + 1) : 0 } ?? 0
            if let cpuChange {
                register(.appCPU, change: cpuChange, app: app, observations: max(1, cpuRise), process: app.members.max { ($0.cpu ?? -1) < ($1.cpu ?? -1) })
            }
            if let memoryChange {
                register(.appMemory, change: memoryChange, app: app, observations: max(1, memoryRise), process: app.members.max { $0.memory < $1.memory })
            }
            // A rising observation keeps the earlier baseline until the usage falls back or the app disappears.
            let cpuBaseline: Double? = if let value = app.cpu, let old = old?.cpu, value - old >= 0.25 { old } else { app.cpu }
            let memoryBaseline = old.map { memory - $0.memory >= 128 ? $0.memory : memory } ?? memory
            next[app.id] = Baseline(cpu: cpuBaseline, memory: memoryBaseline, cpuRise: cpuRise, memoryRise: memoryRise)
        }
        baselines = next
    }

    private mutating func register(_ kind: DiagnosticKind, change: Double, app: ApplicationReading, observations: Int, process: ProcessReading?) {
        if current[kind].map({ change > $0.change }) ?? true {
            current[kind] = ApplicationSurge(id: app.id, title: app.identity.name, change: change, representative: process, observations: observations)
        }
    }
}
