import Combine
import Darwin
import Foundation

struct MetricPoint {
    let time: TimeInterval
    let cpu: Double?
    let gpu: Double?
    let memory: Double?
    let network: Throughput?
    var segment: Int = 0
    var date = Date.now
    var cores: [Double?]?
    var diskFraction: Double?
    var freshGPU = false
    var freshDisk = false
    var freshHardware = false
    var freshSSD = false
    var diskIO: Throughput?
    var ssdTemperature: Double?
    var fan: Double?
    var cpuWatts: Double?
    var gpuWatts: Double?
    var aneWatts: Double?
    var cpuTemperature: Double?
    var gpuTemperature: Double?
    var chipWatts: Double?
    var systemWatts: Double?
}

struct MonitorState {
    static let historyDuration: TimeInterval = 300

    var isPaused = true
    var time: TimeInterval?
    var cpu: Double?
    var memory: MemoryUsage?
    var disk: DiskSpace?
    var network: Throughput?
    var interfaces: [String]?
    var sessionNetwork: IOCounters?
    var networkDelta: IOCounters?
    var networkSeconds: TimeInterval?
    var cores: [Double?]?
    var gpu: Double?
    var diskIO: Throughput?
    var externalVolumes: [ExternalVolume]?
    var topCPU: [ProcessReading]?
    var topMemory: [ProcessReading]?
    var applications: [ApplicationReading]?
    var applicationScanTime: TimeInterval?
    var devices: DeviceSnapshot?
    var connection: NetworkConnection?
    var hardware = HardwareMetrics()
    var thermal: ProcessInfo.ThermalState?
    var uptime: TimeInterval?
    var history: [MetricPoint] = []
}

@MainActor
final class Monitor: ObservableObject {
    @Published private(set) var state = MonitorState()
    private(set) var processHistory = ProcessHistory()

    private let queue = DispatchQueue(label: "com.parkmonitor.sampling", qos: .utility)
    private let read: (Bool, Bool) -> RawMetrics
    private let now: () -> TimeInterval
    private let resetReader: () -> Void
    private let backgroundProcesses: Bool
    var onSample: ((MonitorState) -> Void)?
    var onDiscontinuity: (() -> Void)?
    var onSamplingGap: ((TimeInterval) -> Void)?
    var onPeripheralEvent: ((RunEventKind, String) -> Void)?
    private var sleeping = false
    private var segment = 0
    private var timer: Timer?
    private var interval: TimeInterval = 1
    private var generation = 0
    private var sampling = false
    private var dashboardVisible = false
    private var previous: (time: TimeInterval, metrics: RawMetrics)?
    private var lastScan: TimeInterval?
    private var inventoryAt: TimeInterval?
    private var networkAt: TimeInterval?
    private var peripheralAt: TimeInterval?
    private var peripherals = PeripheralEvents()
    private var devicesVisible = false
    private var storageHealth = true
    private var inventoryGeneration = 0

    convenience init() {
        let metrics = SystemMetrics()
        self.init(read: metrics.read, now: Self.monotonicTime, reset: metrics.reset, backgroundProcesses: true)
    }

    init(read: @escaping (Bool, Bool) -> RawMetrics, now: @escaping () -> TimeInterval, reset: @escaping () -> Void = {}, backgroundProcesses: Bool = false) {
        self.read = read
        self.now = now
        resetReader = reset
        self.backgroundProcesses = backgroundProcesses
    }

    nonisolated private static func monotonicTime() -> TimeInterval {
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    func setInterval(_ seconds: Int) {
        guard [1, 2, 5].contains(seconds), interval != Double(seconds) else { return }
        interval = Double(seconds)
        if timer != nil { schedule() }
    }

    func setDashboardVisible(_ visible: Bool) {
        guard visible != dashboardVisible else { return }
        dashboardVisible = visible
        previous?.metrics.details = nil
        if visible, timer != nil { sample() }
    }

    func setDevicesVisible(_ visible: Bool, storageHealth: Bool) {
        guard visible != devicesVisible || self.storageHealth != storageHealth else { return }
        devicesVisible = visible
        self.storageHealth = storageHealth
        inventoryGeneration += 1
        if visible { refreshDevices() }
    }

    func refreshDevices() {
        inventoryAt = nil
        if devicesVisible, timer != nil { sample() }
    }

    func resume() {
        guard state.isPaused else { return }
        var next = state
        next.isPaused = false
        next.cpu = nil
        next.network = nil
        next.networkDelta = nil
        next.networkSeconds = nil
        next.cores = nil
        next.diskIO = nil
        next.topCPU = nil
        next.topMemory = nil
        next.applications = nil
        next.applicationScanTime = nil
        next.hardware = HardwareMetrics()
        state = next
        guard !sleeping else { return }
        schedule()
        sample()
    }

    func pause() {
        guard !state.isPaused else { return }
        stopSampling()
        var next = state
        next.isPaused = true
        next.hardware = HardwareMetrics()
        state = next
    }

    func willSleep() {
        guard !sleeping else { return }
        sleeping = true
        stopSampling()
        state.hardware = HardwareMetrics()
    }

    func didWake() {
        guard sleeping else { return }
        sleeping = false
        if !state.isPaused {
            schedule()
            sample()
        }
    }

    private func stopSampling() {
        timer?.invalidate()
        timer = nil
        generation += 1
        segment += 1
        previous = nil
        lastScan = nil
        inventoryAt = nil
        networkAt = nil
        peripheralAt = nil
        peripherals = PeripheralEvents()
        let resetReader = resetReader
        queue.async { resetReader() }
        onDiscontinuity?()
    }

    func toggle() {
        if state.isPaused {
            resume()
        } else {
            pause()
        }
    }

    private func schedule() {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] firedTimer in
            MainActor.assumeIsolated {
                guard let self, self.timer === firedTimer else {
                    firedTimer.invalidate()
                    return
                }
                self.sample()
            }
        }
        timer.tolerance = 0.1 * interval
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func sample() {
        guard !sampling else { return }
        sampling = true
        let generation = generation
        let read = read
        let now = now
        let detailed = dashboardVisible
        let scanSpacing = backgroundProcesses ? 14.9 : max(1.9, interval - 0.1)
        let scans = (backgroundProcesses || detailed) && (lastScan.map { now() - $0 >= scanSpacing } ?? true)
        let stamp = now()
        let inspect = devicesVisible && (inventoryAt.map { stamp - $0 >= 45 } ?? true)
        let checkNetwork = backgroundProcesses && (networkAt.map { stamp - $0 >= 15 } ?? true)
        let checkPeripherals = backgroundProcesses && (peripheralAt.map { stamp - $0 >= 30 } ?? true)
        let displayInfo = inspect ? DisplayReading.readScreens() : []
        let storageHealth = storageHealth
        let inventoryGeneration = inventoryGeneration
        queue.async { [weak self] in
            let time = now()
            let metrics = read(detailed, scans)
            let devices = inspect ? DeviceReader.read(displays: displayInfo, storageHealth: storageHealth) : nil
            let connection = checkNetwork ? NetworkConnection.read() : nil
            let usb = checkPeripherals ? (inspect ? devices?.usb : DeviceReader.usb()) : nil
            let thunderbolt = checkPeripherals ? (inspect ? devices?.thunderbolt : DeviceReader.thunderbolt()) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.sampling = false
                guard self.generation == generation, self.timer != nil else {
                    if self.timer != nil { self.sample() }
                    return
                }
                var result = metrics
                if !self.dashboardVisible { result.details = nil }
                let acceptedDevices = self.devicesVisible && inventoryGeneration == self.inventoryGeneration ? devices : nil
                if acceptedDevices != nil { self.inventoryAt = time }
                if checkNetwork { self.networkAt = time }
                self.accept(result, time: time, scanned: scans && (self.backgroundProcesses || self.dashboardVisible),
                            devices: acceptedDevices, connection: connection, checkedNetwork: checkNetwork)
                if checkPeripherals {
                    self.peripheralAt = time
                    for (kind, title) in self.peripherals.accept(usb: usb, thunderbolt: thunderbolt) {
                        self.onPeripheralEvent?(kind, title)
                    }
                }
            }
        }
    }

    private func accept(_ metrics: RawMetrics, time: TimeInterval, scanned: Bool, devices: DeviceSnapshot?,
                        connection: NetworkConnection?, checkedNetwork: Bool) {
        var next = state
        next.time = time
        if let devices { next.devices = devices }
        if checkedNetwork { next.connection = connection }
        next.uptime = ProcessInfo.processInfo.systemUptime
        next.thermal = ProcessInfo.processInfo.thermalState
        next.memory = metrics.memory
        next.disk = metrics.disk
        next.interfaces = metrics.network?.keys.sorted()
        next.cpu = nil
        next.network = nil
        next.networkDelta = nil
        next.networkSeconds = nil
        next.cores = nil
        next.diskIO = metrics.diskRate
        next.gpu = metrics.gpu
        next.hardware = metrics.hardware ?? HardwareMetrics()

        var reset = false
        if let previous {
            let elapsed = time - previous.time
            if elapsed <= 0 || elapsed > max(2.5, interval * 2.25) {
                reset = true
                onSamplingGap?(elapsed)
                peripherals = PeripheralEvents()
                peripheralAt = nil
                segment += 1
                lastScan = nil
                next.diskIO = nil
                let unsupportedPackage = next.hardware.packageState == .unsupported
                next.hardware = HardwareMetrics()
                if unsupportedPackage { next.hardware.packageState = .unsupported }
                next.topCPU = nil
                next.topMemory = nil
                next.applications = nil
                next.applicationScanTime = nil
                let resetReader = resetReader
                queue.async { resetReader() }
                onDiscontinuity?()
            } else {
                if let old = previous.metrics.cpu { next.cpu = metrics.cpu?.usage(since: old) }
                if let current = metrics.network, let old = previous.metrics.network {
                    let delta = counterDelta(current: current, previous: old)
                    next.network = Throughput(delta: delta, elapsed: elapsed)
                    next.networkDelta = delta
                    next.networkSeconds = delta == nil ? nil : elapsed
                    // Keep comparable interfaces in the session total during link changes.
                    for (name, counters) in current {
                        guard let previous = old[name], let change = counters.delta(since: previous) else { continue }
                        let total = next.sessionNetwork ?? IOCounters(received: 0, sent: 0)
                        next.sessionNetwork = IOCounters(received: total.received + change.received,
                                                         sent: total.sent + change.sent)
                    }
                }
                if let current = metrics.details?.cores, let old = previous.metrics.details?.cores,
                   current.count == old.count {
                    next.cores = zip(current, old).map { $0.usage(since: $1) }
                }
            }
        }

        if !dashboardVisible {
            next.externalVolumes = nil
        } else if let volumes = metrics.details?.volumes {
            next.externalVolumes = volumes
        }
        let date = Date()
        if scanned && !reset {
            lastScan = time
            next.applicationScanTime = time
            next.applications = metrics.applications?.applications
            next.topCPU = metrics.applications?.topCPU
            next.topMemory = metrics.applications?.topMemory
            processHistory.record(next.applications, date: date, time: time, segment: segment)
        }
        let old = previous?.metrics
        let cutoff = time - MonitorState.historyDuration
        next.history.removeAll { $0.time < cutoff || $0.time > time }
        if next.history.count >= 360 { next.history.removeFirst(next.history.count - 359) }
        next.history.append(MetricPoint(
            time: time, cpu: next.cpu, gpu: next.gpu, memory: next.memory?.fraction, network: next.network,
            segment: segment, date: date, cores: next.cores, diskFraction: next.disk?.fraction,
            freshGPU: metrics.gpuMeasuredAt != old?.gpuMeasuredAt,
            freshDisk: metrics.diskMeasuredAt != old?.diskMeasuredAt,
            freshHardware: next.hardware.measuredAt != old?.hardware?.measuredAt,
            freshSSD: next.hardware.storageMeasuredAt != old?.hardware?.storageMeasuredAt,
            diskIO: next.diskIO, ssdTemperature: next.hardware.ssdTemperature,
            fan: next.hardware.fans.compactMap(\.rpm).max(), cpuWatts: next.hardware.cpuWatts,
            gpuWatts: next.hardware.gpuWatts, aneWatts: next.hardware.aneWatts,
            cpuTemperature: next.hardware.cpuTemperature, gpuTemperature: next.hardware.gpuTemperature,
            chipWatts: next.hardware.chipWatts, systemWatts: next.hardware.systemWatts
        ))
        var baseline = metrics
        baseline.applications = nil
        previous = (time, baseline)
        state = next
        onSample?(next)
    }

}
