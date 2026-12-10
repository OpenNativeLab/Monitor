import Foundation

struct TemperatureSensor: Identifiable {
    let id: String
    let tier: CoreKind
    let celsius: Double
}

struct FanSensor: Identifiable {
    let id: Int
    let rpm: Double?
    let maximum: Double?
}

enum PackagePowerState: Int, Equatable {
    case unavailable = 0, initializing, unsupported, failed, available

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .unavailable: lang("暂时不可用", "Temporarily unavailable")
        case .initializing: lang("建立计数基线", "Preparing baseline")
        case .unsupported: lang("此配置不支持", "Unsupported on this configuration")
        case .failed: lang("采集异常", "Sensor read error")
        case .available: lang("有效", "Available")
        }
    }
}

struct PackageSamplingPolicy {
    static func delay(after status: PackagePowerState, normal: TimeInterval) -> TimeInterval {
        status == .initializing ? min(2, normal) : normal
    }

    static func shouldReopen(_ status: PackagePowerState, failures: Int, elapsed: TimeInterval) -> Bool {
        (status == .failed || status == .unavailable) && failures >= 3 && elapsed >= 60
    }
}

struct HardwareMetrics {
    var cpuTemperature: Double?
    var gpuTemperature: Double?
    var cpuSensors: [TemperatureSensor] = []
    var gpuSensors: [TemperatureSensor] = []
    var gpuSensorKeys: [String] { gpuSensors.map(\.id) }
    var measuredAt: TimeInterval?
    var measurementDate: Date?
    var powerCadence: TimeInterval?
    var packageState = PackagePowerState.initializing

    func packageDisplay(_ lang: AppLanguage, paused: Bool) -> String {
        if paused { return lang("采样已暂停", "Sampling paused") }
        guard let chipWatts else { return packageState.title(lang) }
        return HistoryMetric.chipPower.display(chipWatts, lang)
    }
    var storageMeasuredAt: TimeInterval?
    var fanCount: Int?
    var fans: [FanSensor] = []
    var cpuWatts: Double?
    var gpuWatts: Double?
    var aneWatts: Double?
    var chipWatts: Double?
    var systemWatts: Double?
    var efficiencyMHz: Double?
    var performanceMHz: Double?
    var gpuMHz: Double?
    var ssdTemperature: Double?
    var smartWarnings: Int?
    var ssdHealth: StorageSMART?
    var sessionSSDRead: UInt64?
    var sessionSSDWrite: UInt64?
}

// Accessed only on the sampling queue. Each optional field represents a separately probed source.
final class HardwareReader {
    private let baseM4 = readSysctlString("machdep.cpu.brand_string") == "Apple M4"
    private var bridge: OpaquePointer?
    private var sampledAt: TimeInterval?
    private var storageAt: TimeInterval?
    private var attempts = 0
    private var bridgeOpenedAt: TimeInterval?
    private lazy var packageSupported: Bool = {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return baseM4 && os.majorVersion == 27 && os.minorVersion == 2
    }()
    private var cached = HardwareMetrics()
    private var ssdReads = StorageCounter()
    private var ssdWrites = StorageCounter()

    deinit { if let bridge { pm_hardware_close(bridge) } }

    func reset() {
        sampledAt = nil
        storageAt = nil
        attempts = 0
        cached = HardwareMetrics()
        if let bridge { pm_hardware_reset(bridge) }
        ssdReads.interrupt()
        ssdWrites.interrupt()
    }

    func read(at time: TimeInterval, detailed: Bool) -> HardwareMetrics {
        let spacing: TimeInterval = detailed ? 5 : 10
        let nextDelay = PackageSamplingPolicy.delay(after: cached.packageState, normal: spacing)
        if let sampledAt, time - sampledAt >= 0, time - sampledAt < nextDelay - 0.12 { return cached }
        if packageSupported, let opened = bridgeOpenedAt,
           PackageSamplingPolicy.shouldReopen(cached.packageState, failures: attempts, elapsed: time - opened) {
            if let bridge { pm_hardware_close(bridge) }
            bridge = nil
        }
        if bridge == nil {
            bridge = pm_hardware_open(baseM4, packageSupported)
            bridgeOpenedAt = time
            attempts = 0
        }
        sampledAt = time
        let silicon = pm_silicon_read(bridge, time)
        var reading = HardwareMetrics()
        reading.measuredAt = time
        reading.measurementDate = Date()
        reading.powerCadence = spacing
        reading.packageState = packageSupported
            ? PackagePowerState(rawValue: Int(silicon.packageStatus)) ?? .failed : .unsupported
        if reading.packageState == .available || reading.packageState == .initializing { attempts = 0 }
        else { attempts = min(4, attempts + 1) }
        reading.cpuWatts = valid(silicon.cpuWatts, in: 0...150)
        reading.gpuWatts = valid(silicon.gpuWatts, in: 0...150)
        reading.aneWatts = valid(silicon.aneWatts, in: 0...150)
        reading.chipWatts = silicon.chipWatts > 0 ? valid(silicon.chipWatts, in: 0...150) : nil
        reading.efficiencyMHz = valid(silicon.efficiencyMHz, in: 50...10_000)
        reading.performanceMHz = valid(silicon.performanceMHz, in: 50...10_000)
        reading.gpuMHz = valid(silicon.gpuMHz, in: 50...10_000)

        if baseM4 {
            let cpuKeys: [(CoreKind, [String])] = [
                (.efficiency, ["Te05", "Te0S", "Te09", "Te0H"]),
                (.performance, ["Tp01", "Tp05", "Tp09", "Tp0D"])
            ]
            for (kind, keys) in cpuKeys {
                reading.cpuSensors += keys.compactMap { key in
                    smc(key, in: 1...125).map { TemperatureSensor(id: key, tier: kind, celsius: $0) }
                }
            }
            reading.cpuTemperature = mean(reading.cpuSensors.map(\.celsius))
            let gpuKeys = ["Tg0G", "Tg0H", "Tg0K", "Tg0L", "Tg0d", "Tg0e", "Tg0j", "Tg0k"]
            let gpu = gpuKeys.compactMap { key in smc(key, in: 1...125).map { (key, $0) } }
            reading.gpuSensors = gpu.map { TemperatureSensor(id: $0.0, tier: .unknown, celsius: $0.1) }
            reading.gpuTemperature = mean(gpu.map(\.1))
        }
        reading.systemWatts = smc("PSTR", in: 0.01...500)
        if let count = smc("FNum", in: 0...9), count.rounded() == count {
            reading.fanCount = Int(count)
            reading.fans = (0..<Int(count)).map { i in
                FanSensor(id: i, rpm: smc("F\(i)Ac", in: 0...20_000), maximum: smc("F\(i)Mx", in: 100...20_000))
            }
        }
        if storageAt.map({ time - $0 >= 60 }) ?? true {
            storageAt = time
            reading.storageMeasuredAt = time
            let storage = pm_storage_health()
            reading.ssdTemperature = valid(storage.celsius, in: 0...145)
            reading.smartWarnings = storage.warningBits >= 0 ? Int(storage.warningBits) : nil
            reading.ssdHealth = StorageSMART(storage)
            reading.sessionSSDRead = ssdReads.accept(reading.ssdHealth?.bytesRead, source: storage.source)
            reading.sessionSSDWrite = ssdWrites.accept(reading.ssdHealth?.bytesWritten, source: storage.source)
        } else {
            reading.storageMeasuredAt = cached.storageMeasuredAt
            reading.ssdTemperature = cached.ssdTemperature
            reading.smartWarnings = cached.smartWarnings
            reading.ssdHealth = cached.ssdHealth
            reading.sessionSSDRead = cached.sessionSSDRead
            reading.sessionSSDWrite = cached.sessionSSDWrite
        }
        cached = reading
        return reading
    }

    private func smc(_ key: String, in range: ClosedRange<Double>) -> Double? {
        valid(pm_smc_read(bridge, key), in: range)
    }

    private func valid(_ value: Double, in range: ClosedRange<Double>) -> Double? {
        value.isFinite && range.contains(value) ? value : nil
    }

    private func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

struct StorageSMART: Sendable, Equatable {
    let bytesRead: UInt64?
    let bytesWritten: UInt64?
    let mediaErrors: UInt64?
    let availableSpare: Int?

    init?(_ reading: PMStorageHealth) {
        guard reading.warningBits >= 0 else { return nil }
        bytesRead = reading.bytesRead > 0 ? reading.bytesRead : nil
        bytesWritten = reading.bytesWritten > 0 ? reading.bytesWritten : nil
        mediaErrors = reading.mediaErrorsValid ? reading.mediaErrors : nil
        availableSpare = reading.availableSpare >= 0 ? Int(reading.availableSpare) : nil
    }
}

struct StorageCounter {
    private var drive: UInt64?
    private var last: UInt64?
    private var sum: UInt64?

    mutating func interrupt() { last = nil }

    mutating func accept(_ value: UInt64?, source: UInt64) -> UInt64? {
        guard let value, source != 0 else { interrupt(); return nil }
        if drive != source {
            drive = source
            last = nil
            sum = nil
        }
        if let last, value >= last {
            let (total, overflow) = (sum ?? 0).addingReportingOverflow(value - last)
            if !overflow { sum = total }
        }
        last = value
        return sum
    }
}
