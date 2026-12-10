import Darwin
import Foundation
import SQLite3
import XCTest

final class ResourceIntelligenceTests: XCTestCase {
    func testRangeVolumeMappingRetainsVerifiedPartitionsAndUnknownEdges() throws {
        let container: [String: Any] = [
            "ContainerReference": "disk7",
            "CapacityCeiling": 1000,
            "CapacityFree": 410,
            "PhysicalStores": [["DeviceIdentifier": "disk1s2", "Size": 850], ["DeviceIdentifier": "disk2s2"]],
            "Volumes": [
                ["DeviceIdentifier": "disk7s1", "Name": "Work", "MountPoint": "/Volumes/Test", "CapacityInUse": 315],
                ["DeviceIdentifier": "disk7s2", "Name": "Archive", "Mounted": false],
                ["DeviceIdentifier": "disk7s3"]
            ]
        ]
        let fixture = try PropertyListSerialization.data(fromPropertyList: ["Containers": [container]], format: .xml, options: 0)
        let parsed = try XCTUnwrap(APFSTopology.decode(fixture) { $0 == "disk1s2" ? "disk1" : nil })
        let item = try XCTUnwrap(parsed.containers.first)
        XCTAssertEqual(item.capacity, 1000)
        XCTAssertEqual(item.used, 590)
        XCTAssertEqual(item.stores.map(\.physicalDisk), ["disk1", nil])
        XCTAssertEqual(item.volumes.map(\.mount), ["/Volumes/Test", nil, nil])
        XCTAssertEqual(item.volumes.map(\.mountKnown), [true, true, false])
        XCTAssertNil(APFSTopology.decode(Data("unavailable".utf8)) { _ in nil })
    }

    func testFolderScanSkipsOutOfScopeSymlinksAndCountsHardLinksOnce() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let selected = directory.appendingPathComponent("Selected")
        let child = selected.appendingPathComponent("Library")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        try Data(repeating: 7, count: 10).write(to: directory.appendingPathComponent("Outside"))
        let sparse = child.appendingPathComponent("Sparse.dat")
        XCTAssertTrue(FileManager.default.createFile(atPath: sparse.path, contents: nil))
        let handle = try FileHandle(forWritingTo: sparse)
        try handle.truncate(atOffset: 16 * 1024 * 1024)
        try handle.close()
        try FileManager.default.linkItem(at: sparse, to: child.appendingPathComponent("Alias.dat"))
        try FileManager.default.createSymbolicLink(at: selected.appendingPathComponent("OutsideRef"),
                                                 withDestinationURL: directory.appendingPathComponent("Outside"))
        try FileManager.default.createSymbolicLink(at: child.appendingPathComponent("Cycle"), withDestinationURL: selected)

        let result = try SpaceScanner(control: SpaceScanControl()).read(selected)
        XCTAssertEqual(result.total.logical, 16 * 1024 * 1024)
        XCTAssertLessThan(result.total.allocated, result.total.logical)
        XCTAssertEqual(result.duplicateLinks, 1)
        XCTAssertEqual(result.symlinks, 2)
        XCTAssertEqual(result.files.count, 1)
        XCTAssertEqual(result.folders.first?.path, "Library")
        XCTAssertEqual(result.types["dat"], result.total)
        XCTAssertFalse(result.cancelled)

        let control = SpaceScanControl()
        control.cancel()
        XCTAssertTrue(try SpaceScanner(control: control).read(selected).cancelled)
        XCTAssertThrowsError(try SpaceScanner(control: SpaceScanControl()).read(child.appendingPathComponent("Cycle")))
    }

    func testNVMeHealthDecodingAndSessionOnlyUsesComparableCounterDeltas() throws {
        var bytes = [UInt8](repeating: 0, count: 512)
        bytes[0] = 4
        bytes[1] = 43
        bytes[2] = 1
        bytes[3] = 96
        bytes[32] = 7
        bytes[48] = 3
        bytes[56] = 1
        bytes[160] = 2
        let health = bytes.withUnsafeBufferPointer { pm_nvme_decode_health($0.baseAddress, UInt32($0.count)) }
        let smart = try XCTUnwrap(StorageSMART(health))
        XCTAssertEqual(health.warningBits, 4)
        XCTAssertEqual(health.celsius, 25.85, accuracy: 0.01)
        XCTAssertEqual(smart.bytesRead, 3_584_000)
        XCTAssertNil(smart.bytesWritten)
        XCTAssertEqual(smart.availableSpare, 96)
        XCTAssertEqual(smart.mediaErrors, 2)
        XCTAssertNil(StorageSMART(pm_nvme_decode_health(nil, 512)))

        var session = StorageCounter()
        XCTAssertNil(session.accept(20, source: 1))
        XCTAssertEqual(session.accept(30, source: 1), 10)
        session.interrupt()
        XCTAssertEqual(session.accept(70, source: 1), 10)
        XCTAssertEqual(session.accept(71, source: 1), 11)
        XCTAssertEqual(session.accept(1, source: 1), 11)
        XCTAssertNil(session.accept(2, source: 2))
    }

    func testPeripheralsCompareOnlyReadableObservations() {
        let item = PeripheralReading(id: 7, name: "Test accessory", vendor: nil, bus: .usb)
        var changes = PeripheralEvents()
        XCTAssertTrue(changes.accept(usb: [], thunderbolt: nil).isEmpty)
        XCTAssertEqual(changes.accept(usb: [item], thunderbolt: nil).first?.0, .deviceConnected)
        XCTAssertTrue(changes.accept(usb: [item], thunderbolt: nil).isEmpty)
        XCTAssertTrue(changes.accept(usb: nil, thunderbolt: nil).isEmpty)
        XCTAssertTrue(changes.accept(usb: [], thunderbolt: nil).isEmpty)
        _ = changes.accept(usb: [item], thunderbolt: nil)
        XCTAssertEqual(changes.accept(usb: [], thunderbolt: nil).first?.0, .deviceDisconnected)
    }

    func testSurgeNeedsIndependentObservationsAndRetainsAppEvidence() {
        let identity = ApplicationIdentity(id: "/Apps/Test.app", name: "Test", bundleID: nil, isApplication: true)
        var tracker = ApplicationSurgeTracker()
        var engine = DiagnosticEngine()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        var rules = DiagnosticConfiguration()
        rules[.appCPU].hold = 5
        rules[.appMemory].hold = 5
        func group(cpu: Double, memory: UInt64) -> ApplicationReading {
            ApplicationReading(identity: identity, members: [ProcessReading(id: 42, name: "Worker", cpu: cpu, memory: memory)],
                               cpu: cpu, memory: memory)
        }
        tracker.accept([group(cpu: 0.1, memory: 6)])
        tracker.accept([group(cpu: 1.4, memory: 900 * 1_048_576)])
        _ = engine.evaluate(DiagnosticInput(values: [:], surges: tracker.current), date: base, at: 0, rules: rules)
        let single = engine.evaluate(DiagnosticInput(values: [:], surges: tracker.current), date: base.addingTimeInterval(5), at: 5, rules: rules)
        XCTAssertTrue(single.events.isEmpty)
        tracker.accept([group(cpu: 1.4, memory: 900 * 1_048_576)])
        let repeated = engine.evaluate(DiagnosticInput(values: [:], surges: tracker.current), date: base.addingTimeInterval(10), at: 10, rules: rules)
        XCTAssertEqual(Set(repeated.events.map(\.kind)), [.appCPU, .appMemory])
        XCTAssertEqual(repeated.events.first { $0.kind == .appCPU }?.application, "Test")
        XCTAssertEqual(repeated.events.first { $0.kind == .appMemory }?.samples.topMemory?.pid, 42)

        rules[.appCPU].enabled = false
        let disabled = engine.evaluate(DiagnosticInput(values: [:], surges: tracker.current), date: base.addingTimeInterval(15), at: 15, rules: rules)
        XCTAssertEqual(disabled.readings.first { $0.kind == .appCPU }?.enabled, false)
        XCTAssertNotNil(disabled.events.first { $0.kind == .appCPU }?.end)
    }

    func testHistoryRangeBackupCleanupAndApplicationRuntime() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = HistoryStore(url: directory.appendingPathComponent("Session.sqlite3"))
        let date = Date().addingTimeInterval(-720)
        let app = ApplicationIdentity(id: "/Apps/Test.app", name: "Test", bundleID: nil, isApplication: true)
        let reading = ApplicationReading(identity: app, cpu: 1.2, cpuSeconds: 18, observedSeconds: 15, memory: 64 * 1024)
        history.record(HistorySample(date: date, values: [.cpu: 10]), at: 1, applications: [reading])
        history.record(HistorySample(date: date.addingTimeInterval(5), values: [.cpu: 15]), at: 6)
        history.record(HistorySample(date: date.addingTimeInterval(10), values: [.cpu: 30]), at: 11)
        history.recordRunEvent(.appLaunch, note: app.name, app: app.id, date: date)
        history.finish()

        let report = try await history.inventory()
        XCTAssertEqual(report.samples, 3)
        XCTAssertEqual(report.covered, 10, accuracy: 0.001)
        XCTAssertEqual(report.processMinutes, 1)
        let appReport = try await history.applicationHistory(range: .hour, id: app.id)
        XCTAssertEqual(appReport.buckets.first?.aggregate.observedSeconds, 15)
        XCTAssertEqual(appReport.buckets.first?.aggregate.averageCPU, 1.2)
        XCTAssertEqual(appReport.buckets.first?.aggregate.cpuSeconds, 18)
        XCTAssertEqual(appReport.lifecycle.map(\.kind), [.appLaunch])

        let export = directory.appendingPathComponent("Slice.csv")
        try await history.export(from: date.addingTimeInterval(4), through: date.addingTimeInterval(6), to: export)
        let rows = try String(contentsOf: export, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(rows.count, 2)
        let backupURL = directory.appendingPathComponent("Backup.sqlite3")
        try await history.backup(to: backupURL)
        try await history.clearHistory(before: date.addingTimeInterval(7))
        let backup = HistoryStore(url: backupURL)
        let activeInventory = try await history.inventory()
        let savedInventory = try await backup.inventory()
        let verified = try await backup.integrity()
        XCTAssertEqual(activeInventory.samples, 1)
        XCTAssertEqual(savedInventory.samples, 3)
        XCTAssertEqual(verified, ["ok"])
    }

    func testConfirmedDiagnosticNotificationsOptInAndCooldown() throws {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        var policy = DiagnosticNotices(started: base)
        var rules = DiagnosticConfiguration()
        rules[.cpu].notify = true
        rules[.cpu].cooldown = 30

        func event(offset: TimeInterval) -> DiagnosticEvent {
            let date = base.addingTimeInterval(offset)
            return DiagnosticEvent(id: UUID(), kind: .cpu, start: date, lastObserved: date, triggerValue: 97,
                                   triggerThreshold: 95, triggerLevel: .severe, peakLevel: .severe, samples: .init())
        }
        let first = event(offset: 1)
        XCTAssertTrue(policy.accept([event(offset: -10)], rules: rules, enabled: true, time: 1).isEmpty)
        XCTAssertEqual(policy.accept([first], rules: rules, enabled: true, time: 10).map(\.id), [first.id])
        XCTAssertTrue(policy.accept([first], rules: rules, enabled: true, time: 50).isEmpty)
        XCTAssertTrue(policy.accept([event(offset: 12)], rules: rules, enabled: true, time: 25).isEmpty)
        XCTAssertEqual(policy.accept([event(offset: 38)], rules: rules, enabled: true, time: 45).count, 1)
    }

    func testOneNotificationPerBreachAndCooldownAppliesToNewEpisode() {
        var configuration = AlertConfiguration(enabled: true)
        for item in AlertKind.allCases { configuration[item].enabled = false }
        configuration[.cpu] = AlertRule(enabled: true, threshold: 70, duration: 2, cooldown: 4)
        var evaluator = AlertEvaluator()
        func at(_ time: Double, value: Double) -> Int {
            evaluator.evaluate(configuration: configuration, values: [.cpu: value], time: time, maxGap: 3).count
        }
        XCTAssertEqual(at(0, value: 90), 0)
        XCTAssertEqual(at(2, value: 90), 1)
        for time in [4.0, 6.0, 8.0] { XCTAssertEqual(at(time, value: 90), 0) }
        XCTAssertEqual(at(10, value: 31), 0)
        XCTAssertEqual(at(12, value: 84), 0)
        XCTAssertEqual(at(14, value: 84), 1)
    }
}
