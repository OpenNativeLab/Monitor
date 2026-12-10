import Foundation

@MainActor
final class MonitoringArchive: ObservableObject {
    @Published private(set) var readings = DiagnosticKind.allCases.map(DiagnosticReading.unknown)
    private let store: HistoryStore
    private var recorded: (monotonic: TimeInterval, date: Date)?
    private var powerAt: TimeInterval?
    private var hardwareAt: TimeInterval?
    private var storageAt: TimeInterval?
    private var scanAt: TimeInterval?
    private var applicationSample: [ApplicationReading]?
    private var network: NetworkWindow?
    private var surge = ApplicationSurgeTracker()
    private var configuration = DiagnosticConfiguration()

    func updateRules(_ value: DiagnosticConfiguration) {
        guard configuration != value else { return }
        interrupt()
        configuration = value
    }
    private var generation = 0

    init(store: HistoryStore) { self.store = store }

    func accept(_ state: MonitorState, date: Date = .now) {
        guard let now = state.time else { return }
        if let recorded {
            let advance = now - recorded.monotonic
            if advance < 0 || abs(date.timeIntervalSince(recorded.date) - advance) > 8 {
                interrupt()
            }
        }
        if let measured = state.hardware.measuredAt, let stamp = state.hardware.measurementDate,
           let cadence = state.hardware.powerCadence, powerAt != measured {
            powerAt = measured
            store.recordPower(PowerObservation(date: stamp, monotonic: measured, cadence: cadence,
                                               watts: state.hardware.systemWatts))
        }
        if let delta = state.networkDelta, let elapsed = state.networkSeconds,
           let recorded, now > recorded.monotonic {
            var window = network ?? NetworkWindow(start: recorded.date)
            window.bytesIn += Double(delta.received)
            window.bytesOut += Double(delta.sent)
            window.seconds += elapsed
            network = window
        }
        if let scan = state.applicationScanTime, scan != scanAt {
            scanAt = scan
            applicationSample = state.applications
            surge.accept(state.applications ?? [])
        }
        guard recorded.map({ now - $0.monotonic >= HistoryStore.recordInterval - 0.15 }) ?? true else { return }
        var metrics = HistorySample(state: state, date: date).values
        if let measured = state.hardware.measuredAt, hardwareAt != measured {
            hardwareAt = measured
        } else {
            for metric in [HistoryMetric.cpuTemp, .gpuTemp, .fan, .cpuPower, .gpuPower, .anePower,
                           .chipPower, .systemPower, .eClock, .pClock, .gClock] { metrics.removeValue(forKey: metric) }
        }
        if let measured = state.hardware.storageMeasuredAt, storageAt != measured {
            storageAt = measured
        } else {
            metrics.removeValue(forKey: .ssdTemp)
            metrics.removeValue(forKey: .smartWarnings)
        }
        var sample = HistorySample(date: date, values: metrics)
        sample.network = network
        let input = DiagnosticInput(state: state, freshProcessSample: applicationSample != nil,
                                    surges: scanAt.map { now - $0 <= 20 } == true ? surge.current : [:])
        store.record(sample, at: now, diagnostic: input, applications: applicationSample, rules: configuration, onDiagnostics: publisher())
        recorded = (now, date)
        applicationSample = nil
        network = nil
    }

    func interrupt() {
        generation += 1
        readings = DiagnosticKind.allCases.map(DiagnosticReading.unknown)
        recorded = nil
        hardwareAt = nil
        powerAt = nil
        storageAt = nil
        scanAt = nil
        applicationSample = nil
        network = nil
        surge = ApplicationSurgeTracker()
        store.endSegment()
    }

    private func publisher() -> @Sendable ([DiagnosticReading]) -> Void {
        let current = generation
        return { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.generation == current else { return }
                self.readings = result
            }
        }
    }
}
