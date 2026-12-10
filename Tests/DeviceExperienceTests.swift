import Foundation
import XCTest

final class DeviceExperienceTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_800_000_000)

    private func power(_ offset: Double, _ watts: Double?, monotonic: Double? = nil) -> PowerObservation {
        PowerObservation(date: epoch.addingTimeInterval(offset), monotonic: monotonic ?? offset,
                         cadence: 10, watts: watts)
    }

    func testPowerInitializationRecoveryAndNoMissingValueAsZero() {
        XCTAssertEqual(PackageSamplingPolicy.delay(after: .initializing, normal: 10), 2)
        XCTAssertEqual(PackageSamplingPolicy.delay(after: .available, normal: 10), 10)
        XCTAssertFalse(PackageSamplingPolicy.shouldReopen(.initializing, failures: 4, elapsed: 100))
        XCTAssertFalse(PackageSamplingPolicy.shouldReopen(.failed, failures: 2, elapsed: 80))
        XCTAssertFalse(PackageSamplingPolicy.shouldReopen(.unavailable, failures: 4, elapsed: 12))
        XCTAssertTrue(PackageSamplingPolicy.shouldReopen(.failed, failures: 3, elapsed: 60))
        let unavailable = pm_silicon_read(nil, 5)
        XCTAssertTrue(unavailable.chipWatts.isNaN)
        XCTAssertEqual(unavailable.packageStatus, Int32(PM_POWER_UNAVAILABLE))
        let state = HardwareMetrics()
        XCTAssertNil(state.chipWatts)
        XCTAssertEqual(state.packageDisplay(.english, paused: false), "Preparing baseline")
    }

    func testEnergyRejectsMissingPowerAndClockJumpAndClipsValidIntervals() throws {
        var interval = EnergyWindow(start: epoch, end: epoch.addingTimeInterval(15))
        interval.integrate(power(-5, 10), power(5, 30))
        XCTAssertEqual(interval.coveredSeconds, 5)
        XCTAssertEqual(try XCTUnwrap(interval.wattHours), 125 / 3600, accuracy: 0.00001)
        interval.integrate(power(5, 30), power(10, nil))
        interval.integrate(power(10, nil), power(15, 10))
        interval.integrate(power(5, 30), power(15, 10, monotonic: 100))
        interval.integrate(power(5, 30), power(25, 10))
        XCTAssertEqual(interval.coveredSeconds, 5)
        XCTAssertEqual(interval.mean, 25)
        interval.sample(power(8, nil))
        interval.sample(power(9, 41))
        XCTAssertEqual(interval.samples, 1)
        XCTAssertEqual(interval.peak, 41)
    }

    func testPowerArchivePreservesGapsAndRuntimeEvents() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(url: folder.appendingPathComponent("measurements.sqlite3"))
        store.recordPower(power(0, 10))
        store.recordPower(power(10, 20))
        store.recordPower(power(15, nil))
        store.recordPower(power(20, 25))
        store.endSegment()
        store.recordRunEvent(.sleep, date: epoch.addingTimeInterval(21))
        store.recordRunEvent(.wake, date: epoch.addingTimeInterval(22))
        store.recordPower(power(25, 25))
        store.recordPower(power(35, 35))
        store.finish()
        let now = epoch.addingTimeInterval(35)
        let report = try await store.energy(now: now)
        XCTAssertEqual(report.hour.coveredSeconds, 20)
        XCTAssertEqual(report.hour.samples, 5)
        XCTAssertEqual(report.hour.mean, 22.5)
        XCTAssertEqual(try XCTUnwrap(report.week.wattHours), 450 / 3600, accuracy: 0.00001)
        XCTAssertEqual(report.day.peak, 35)
        let events = try await store.runEvents(kind: nil, now: now)
        XCTAssertEqual(events.map(\.kind), [.wake, .sleep])
        let sleep = try await store.runEvents(kind: .sleep, now: now)
        XCTAssertEqual(sleep.count, 1)
    }

    func testConservativeBatteryPowerAndDisplayVendor() {
        XCTAssertEqual(BatteryReading.terminalPower(millivolts: 12_000, milliamps: 1_000), 12)
        XCTAssertEqual(BatteryReading.terminalPower(millivolts: 12_000, milliamps: Int64(UInt32.max) - 999), -12)
        XCTAssertNil(BatteryReading.terminalPower(millivolts: 12_000, milliamps: 30_001))
        XCTAssertNil(BatteryReading.terminalPower(millivolts: nil, milliamps: 1_000))
        XCTAssertEqual(DisplayReading.manufacturer(0x0610), "Apple")
        XCTAssertNil(DisplayReading.manufacturer(0))
    }

    func testMiniFrameSurvivesDisplayRemovalAndRetainsOnscreenOrigin() {
        let main = CGRect(x: 0, y: 0, width: 1000, height: 680)
        let detached = CGRect(x: -1200, y: 600, width: 290, height: 210)
        let frame = WindowPlacement.fit(detached, displays: [main], fallback: main)
        XCTAssertTrue(main.contains(frame))
        XCTAssertEqual(frame.size, detached.size)
        let side = CGRect(x: -1280, y: 0, width: 1280, height: 820)
        XCTAssertEqual(WindowPlacement.fit(detached, displays: [main, side], fallback: main), detached)
        let tall = CGRect(x: 400, y: 30, width: 400, height: 1000)
        XCTAssertTrue(main.contains(WindowPlacement.fit(tall, displays: [main], fallback: main)))
    }
}
