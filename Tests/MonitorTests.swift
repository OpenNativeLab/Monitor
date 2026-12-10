import Combine
import Darwin
import Foundation
import XCTest

final class MonitorTests: XCTestCase {
    func testCPUUsageAndCounterWrap() throws {
        let first = CPULoadTicks(user: .max - 1, system: 100, nice: 10, idle: 400)
        let second = CPULoadTicks(user: 2, system: 120, nice: 11, idle: 475)
        XCTAssertEqual(try XCTUnwrap(second.usage(since: first)), 0.25, accuracy: 0.0001)
        XCTAssertNil(first.usage(since: first))
        let beforeReset = CPULoadTicks(user: 4000, system: 100, nice: 10, idle: 9000)
        XCTAssertNil(second.usage(since: beforeReset))
    }

    func testMemoryUsageExcludesCacheAndSwap() {
        let memory = MemoryUsage(total: 1024, application: 300, wired: 200, compressed: 12,
                                 cached: 256, free: 128, swap: 1024, pressure: .critical)
        XCTAssertEqual(memory.used, 640)
        XCTAssertEqual(memory.otherUsed, 128)
        XCTAssertEqual(memory.fraction, 0.625)
        XCTAssertEqual(memory.pressure, .critical)
        XCTAssertNil(MemoryPressure(rawValue: 0))
    }

    func testCounterChangesAndProcessIdentity() throws {
        let first = ["en0": IOCounters(received: 12_000, sent: 8_000),
                     "en2": IOCounters(received: 2_000, sent: 4_000)]
        let second = ["en2": IOCounters(received: 4_000, sent: 4_000),
                      "en0": IOCounters(received: 16_000, sent: 10_000)]
        let delta = counterDelta(current: second, previous: first)
        let speed = try XCTUnwrap(Throughput(delta: delta, elapsed: 2))
        XCTAssertEqual(speed.incoming, 3_000)
        XCTAssertEqual(speed.outgoing, 1_000)
        XCTAssertNil(counterDelta(current: first, previous: second))
        let ethernet = try XCTUnwrap(second["en0"])
        XCTAssertNil(counterDelta(current: ["en0": ethernet], previous: first))
        XCTAssertNil(Throughput(delta: delta, elapsed: 0))
        let idle = try XCTUnwrap(Throughput(delta: counterDelta(current: first, previous: first), elapsed: 1))
        XCTAssertEqual(idle.incoming, 0)
        XCTAssertEqual(idle.outgoing, 0)

        let old = ProcessCounters(start: 12, ticks: 500_000_000, footprint: 700)
        let same = ProcessCounters(start: 12, ticks: 3_000_000_000, footprint: 710)
        let reused = ProcessCounters(start: 13, ticks: 3_000_000_000, footprint: 700)
        XCTAssertEqual(same.cpu(since: old, elapsed: 2, nanosecondsPerTick: 1), 1.25)
        XCTAssertNil(reused.cpu(since: old, elapsed: 2, nanosecondsPerTick: 1))
    }

    @MainActor
    func testTimerPauseResumeAndHistoryAfterGap() async throws {
        let fixture = SamplingFixture()
        let monitor = Monitor(read: fixture.read, now: fixture.nextTime)
        defer { monitor.pause() }

        monitor.resume()
        monitor.resume()
        try await waitForHistory(monitor) { $0.time == 101 && $0.cpu != nil }
        XCTAssertEqual(monitor.state.history.map(\.time), [100, 101])
        XCTAssertEqual(try XCTUnwrap(monitor.state.cpu), 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(monitor.state.sessionNetwork?.received, 100)

        monitor.pause()
        let lastCPU = monitor.state.cpu
        try await Task.sleep(for: .milliseconds(1150))
        XCTAssertEqual(monitor.state.time, 101)
        XCTAssertEqual(monitor.state.cpu, lastCPU)

        fixture.jump(to: 164)
        monitor.resume()
        try await waitForHistory(monitor) { $0.time == 164 }
        XCTAssertEqual(monitor.state.history.map(\.time), [100, 101, 164])
        XCTAssertNotEqual(monitor.state.history.first?.segment, monitor.state.history.last?.segment)
        XCTAssertNil(monitor.state.cpu)
        XCTAssertNil(monitor.state.network)
        XCTAssertEqual(monitor.state.sessionNetwork?.received, 100)
        try await waitForHistory(monitor) { $0.time == 165 && $0.cpu != nil }
        XCTAssertEqual(monitor.state.sessionNetwork?.received, 200)
    }

    @MainActor
    func testChangesRefreshFrequencyAndDisablesDetailScans() async throws {
        let fixture = SamplingFixture()
        let monitor = Monitor(read: fixture.read, now: fixture.nextTime)
        monitor.setInterval(2)
        monitor.resume()
        defer { monitor.pause() }
        try await waitForHistory(monitor) { $0.time == 100 }
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertEqual(monitor.state.time, 100)
        try await waitForHistory(monitor) { $0.time == 101 }

        XCTAssertFalse(fixture.didCollectDetails)
        monitor.setDashboardVisible(true)
        try await waitForHistory(monitor) { $0.gpu != nil }
        XCTAssertTrue(fixture.didCollectDetails)
        monitor.setDashboardVisible(false)
        monitor.setInterval(1)
        try await waitForHistory(monitor) { $0.gpu == nil }
    }

    @MainActor
    private func waitForHistory(_ monitor: Monitor, condition: @escaping (MonitorState) -> Bool) async throws {
        if condition(monitor.state) { return }
        let reached = expectation(description: "matching monitor state")
        let subscription = monitor.$state.filter(condition).first().sink { _ in reached.fulfill() }
        await fulfillment(of: [reached], timeout: 4)
        subscription.cancel()
        XCTAssertTrue(condition(monitor.state))
    }

    func testLiveSystemCounters() async throws {
        let collector = SystemMetrics()
        let first = collector.read(detail: true, scan: true)
        try await Task.sleep(for: .seconds(1))
        let second = collector.read(detail: true, scan: true)
        let cpu = try XCTUnwrap(second.cpu?.usage(since: XCTUnwrap(first.cpu)))
        let memory = try XCTUnwrap(second.memory)
        let disk = try XCTUnwrap(second.disk)
        let details = try XCTUnwrap(second.details)
        XCTAssertTrue((0...1).contains(cpu))
        XCTAssertLessThanOrEqual(memory.used, memory.total)
        XCTAssertEqual(disk.used + disk.available, disk.total)
        if let cores = details.cores {
            XCTAssertEqual(cores.count, ProcessInfo.processInfo.processorCount)
        }
        let device = DeviceInfo()
        print("Device: \(device.model ?? "?"), \(device.chip ?? "?"), core classes: \(device.cores.sorted { $0.key < $1.key })")
        print("Live CPU=\(cpu), cores=\(details.cores?.count ?? 0), GPU=\(String(describing: second.gpu)), disk throughput=\(String(describing: second.diskRate)), external volumes=\(String(describing: details.volumes?.count)), readable app groups=\(second.applications?.applications.count ?? 0)")
        print("Live memory bytes: physical=\(memory.total) used=\(memory.used) app=\(memory.application) wired=\(memory.wired) compressed=\(memory.compressed) cache=\(memory.cached) swap=\(String(describing: memory.swap)) pressure=\(memory.pressure.map(AppLanguage.english.pressure) ?? "?")")
        print("Live disk bytes: total=\(disk.total) used=\(disk.used) available=\(disk.available)")
        if let current = second.network, let previous = first.network {
            let speed = Throughput(delta: counterDelta(current: current, previous: previous), elapsed: 1)
            print("Live interfaces: \(current.keys.sorted()), rates: \(String(describing: speed))")
        }
    }

    func testLiveProcessCPUClockMatchesGetrusage() throws {
        let id = getpid()
        let first = try XCTUnwrap(DetailReader.processCounters(id))
        let before = processCPUSeconds()
        let end = DispatchTime.now() + .milliseconds(120)
        while DispatchTime.now() < end { _ = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }
        let elapsedCPU = processCPUSeconds() - before
        let second = try XCTUnwrap(DetailReader.processCounters(id))
        let measuredCPU = try XCTUnwrap(second.cpu(since: first, elapsed: 1))
        XCTAssertGreaterThan(elapsedCPU, 0.025)
        XCTAssertEqual(measuredCPU, elapsedCPU, accuracy: 0.015)
        print("Process clock check: raw ticks=\(second.ticks - first.ticks), ns/tick=\(String(describing: ProcessCounters.nanosecondsPerTick)), converted=\(measuredCPU)s, getrusage=\(elapsedCPU)s")
    }

    func testSQLiteBatchesAggregatesExportsAndRetainsOnlyValidDates() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(url: folder.appendingPathComponent("test.sqlite3"))
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        store.record(HistorySample(date: end.addingTimeInterval(-10), values: [.cpu: 11, .cpuTemp: 47]), at: 1)
        store.record(HistorySample(date: end.addingTimeInterval(-5), values: [.cpu: 31, .gpu: 9]), at: 6)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url.path))
        store.record(HistorySample(date: end, values: [.cpu: 21, .gpu: .nan]), at: 11)
        let cpu = try await store.query(.cpu, range: .fiveMinutes, now: end)
        XCTAssertEqual(cpu.count, 3)
        XCTAssertEqual(cpu.minimum, 11)
        XCTAssertEqual(cpu.maximum, 31)
        XCTAssertEqual(cpu.average, 21)
        XCTAssertGreaterThan(cpu.bytes, 0)
        let gpu = try await store.query(.gpu, range: .fiveMinutes, now: end)
        XCTAssertEqual(gpu.count, 1)
        store.endSegment()
        store.record(HistorySample(date: end.addingTimeInterval(3), values: [.cpu: 91]), at: 30)
        store.finish()
        let later = end.addingTimeInterval(4)
        for range in HistoryRange.allCases {
            let query = try await store.query(.cpu, range: range, now: later)
            XCTAssertEqual(query.count, 4)
            XCTAssertEqual(Set(query.points.map(\.segment)).count, 2)
        }
        let csv = folder.appendingPathComponent("export.csv")
        try await store.export(range: .fiveMinutes, to: csv, now: later)
        try await store.export(range: .fiveMinutes, to: csv, now: later)
        let lines = try String(contentsOf: csv, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 5)
        XCTAssertTrue(lines[0].hasPrefix("timestamp_utc,cpu,gpu,"))
        XCTAssertTrue(lines[1].contains(",11.0,,"))
        store.updateRetention(1, now: end.addingTimeInterval(2 * 86_400))
        let pruned = try await store.query(.cpu, range: .week, now: end.addingTimeInterval(2 * 86_400))
        XCTAssertEqual(pruned.count, 0)
    }

    func testAlertsRequireContinuousBreachAndRespectCooldownAndDisabling() {
        var config = AlertConfiguration(enabled: true)
        for item in AlertKind.allCases { config[item].enabled = false }
        config[.cpu] = AlertRule(enabled: true, threshold: 90, duration: 4, cooldown: 10)
        config[.diskFree] = AlertRule(enabled: true, threshold: 9, duration: 4, cooldown: 10)
        var engine = AlertEvaluator()
        func check(_ time: Double, _ values: [HistoryMetric: Double] = [.cpu: 98, .diskFree: 8]) -> [AlertKind] {
            engine.evaluate(configuration: config, values: values, time: time, maxGap: 3).map(\.kind)
        }
        XCTAssertEqual(check(0), [])
        XCTAssertEqual(check(2), [])
        XCTAssertEqual(check(4), [.cpu, .diskFree])
        XCTAssertEqual(check(6), [])
        XCTAssertEqual(check(8, [.diskFree: 10]), [])
        XCTAssertEqual(check(12), [])
        XCTAssertEqual(check(14), [])
        XCTAssertEqual(check(16), [.cpu, .diskFree])
        engine.resetContinuity()
        XCTAssertEqual(check(100), [])
        config.enabled = false
        XCTAssertEqual(check(105), [])
    }

    @MainActor
    func testSleepStopsSamplingAndWakeStartsNewSegment() async throws {
        let fixture = SamplingFixture()
        let monitor = Monitor(read: fixture.read, now: fixture.nextTime)
        var discontinuities = 0
        monitor.onDiscontinuity = { discontinuities += 1 }
        monitor.resume()
        defer { monitor.pause() }
        try await waitForHistory(monitor) { $0.time == 100 }
        let firstSegment = monitor.state.history.last?.segment
        monitor.willSleep()
        try await Task.sleep(for: .milliseconds(1150))
        XCTAssertEqual(monitor.state.time, 100)
        XCTAssertEqual(discontinuities, 1)
        fixture.jump(to: 115)
        monitor.didWake()
        try await waitForHistory(monitor) { $0.time == 115 }
        XCTAssertNotEqual(monitor.state.history.last?.segment, firstSegment)
        XCTAssertNil(monitor.state.cpu)
    }

    private func processCPUSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }
}

private final class SamplingFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var time: TimeInterval = 100
    private var reads: UInt32 = 0
    private var collectedDetails = false

    var didCollectDetails: Bool { lock.withLock { collectedDetails } }

    func jump(to value: TimeInterval) {
        lock.withLock { time = value }
    }

    func nextTime() -> TimeInterval {
        lock.withLock { time }
    }

    func read(detail: Bool, scan: Bool) -> RawMetrics {
        lock.withLock {
            reads += 1
            time += 1
            collectedDetails = collectedDetails || detail
            let ticks = reads * 10
            return RawMetrics(cpu: CPULoadTicks(user: ticks, system: ticks, nice: 0, idle: ticks),
                              memory: nil, disk: nil,
                              network: ["en0": IOCounters(received: UInt64(reads) * 100, sent: 0)],
                              details: detail ? DetailMetrics(cores: nil, volumes: nil) : nil,
                              gpu: detail ? 0.25 : nil)
        }
    }
}
