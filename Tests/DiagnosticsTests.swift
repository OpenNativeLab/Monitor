import Foundation
import SQLite3
import XCTest

final class DiagnosticsTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_800_000_000)

    func testSustainedDiagnosticEscalatesAndRecoversAsOneEventAfterMissingData() throws {
        var engine = DiagnosticEngine()
        let proc = ProcessReading(id: 30, name: "Example", cpu: 1.3, memory: 8_000)
        func tick(_ time: Int, _ value: Double?) -> DiagnosticEvaluation {
            engine.evaluate(DiagnosticInput(values: value.map { [.cpu: $0] } ?? [:], topCPU: proc, topMemory: proc),
                            date: epoch.addingTimeInterval(Double(time)), at: Double(time))
        }
        for time in stride(from: 0, through: 25, by: 5) {
            XCTAssertTrue(tick(time, 98).events.isEmpty)
        }
        XCTAssertTrue(tick(30, 15).events.isEmpty)
        for time in stride(from: 35, to: 95, by: 5) { XCTAssertTrue(tick(time, 98).events.isEmpty) }
        let opened = try XCTUnwrap(tick(95, 98).events.first)
        XCTAssertEqual(opened.start, epoch.addingTimeInterval(35))
        XCTAssertEqual(opened.triggerThreshold, 80)
        XCTAssertEqual(opened.peakLevel, .attention)
        XCTAssertEqual(opened.samples.count, 13)
        XCTAssertEqual(opened.samples.topCPU?.pid, 30)
        for time in stride(from: 100, to: 155, by: 5) {
            XCTAssertEqual(tick(time, 98).events.first?.id, opened.id)
        }
        let serious = try XCTUnwrap(tick(155, 98).events.first)
        XCTAssertEqual(serious.peakLevel, .severe)
        XCTAssertEqual(serious.id, opened.id)
        let missing = tick(160, nil)
        XCTAssertEqual(missing.events.first?.phase, .missing)
        XCTAssertEqual(missing.readings.first { $0.kind == .cpu }?.level, .unknown)
        XCTAssertTrue(tick(165, nil).events.isEmpty)
        XCTAssertEqual(tick(170, 86).events.first?.id, opened.id)
        for time in [175, 180, 185] { XCTAssertTrue(tick(time, 10).events.isEmpty) }
        let recovered = try XCTUnwrap(tick(190, 10).events.first)
        XCTAssertEqual(recovered.phase, .recovered)
        XCTAssertEqual(recovered.id, opened.id)
        XCTAssertTrue(recovered.hadMissingData)
        XCTAssertEqual(recovered.duration, 140)
        XCTAssertEqual(recovered.samples.peak, 98)
        XCTAssertLessThan(try XCTUnwrap(recovered.samples.mean), 98)
    }

    func testFixedRulesRecognizeSevereAndStayUnknownWithoutEvidence() {
        for kind in DiagnosticKind.allCases where kind != .swap && kind != .network {
            var engine = DiagnosticEngine()
            var result = DiagnosticEvaluation()
            for time in stride(from: 0, through: 125, by: 5) {
                result = engine.evaluate(DiagnosticInput(values: [kind: kind.rule.severe]),
                                         date: epoch.addingTimeInterval(Double(time)), at: Double(time))
            }
            XCTAssertEqual(result.readings.first { $0.kind == kind }?.level, .severe, kind.rawValue)
            XCTAssertTrue(result.readings.filter { $0.kind != kind }.allSatisfy { $0.level == .unknown })
        }
    }

    func testNetworkBaselineDoesNotAbsorbAnActiveEpisode() throws {
        var engine = DiagnosticEngine()
        func tick(_ time: Int, _ value: Double?) -> DiagnosticEvaluation {
            engine.evaluate(DiagnosticInput(values: value.map { [.network: $0] } ?? [:]),
                            date: epoch.addingTimeInterval(Double(time)), at: Double(time))
        }
        for time in stride(from: 0, through: 60, by: 5) {
            XCTAssertTrue(tick(time, 2).events.isEmpty)
        }
        for time in stride(from: 65, to: 95, by: 5) { XCTAssertTrue(tick(time, 10).events.isEmpty) }
        let first = try XCTUnwrap(tick(95, 10).events.first)
        XCTAssertEqual(first.triggerThreshold, 8)
        for time in stride(from: 100, through: 500, by: 5) {
            XCTAssertEqual(tick(time, 10).events.first?.id, first.id)
        }
        for time in [505, 510, 515] { XCTAssertTrue(tick(time, 2).events.isEmpty) }
        XCTAssertEqual(tick(520, 2).events.first?.phase, .recovered)
        XCTAssertEqual(tick(525, nil).readings.first { $0.kind == .network }?.level, .unknown)
    }

    func testSwapNeedsGrowthThroughoutTheWindow() {
        func evaluate(_ series: (Int) -> Double) -> DiagnosticEvaluation {
            var engine = DiagnosticEngine()
            var output = DiagnosticEvaluation()
            for time in stride(from: 0, through: 300, by: 5) {
                output = engine.evaluate(DiagnosticInput(values: [.swap: series(time)]),
                                         date: epoch.addingTimeInterval(Double(time)), at: Double(time))
            }
            return output
        }
        XCTAssertTrue(evaluate { $0 >= 200 ? 1_000 : 0 }.events.isEmpty)
        XCTAssertEqual(evaluate { Double($0) }.events.first?.kind, .swap)
        XCTAssertEqual(evaluate { Double($0) * 3 }.events.first?.peakLevel, .severe)
    }

    func testEventArchiveResumesAnUnclosedEpisodeAndFiltersByOverlap() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let database = folder.appendingPathComponent("history.sqlite3")
        defer { try? FileManager.default.removeItem(at: folder) }

        do {
            let store = HistoryStore(url: database)
            for time in stride(from: 0, through: 70, by: 5) {
                let date = epoch.addingTimeInterval(Double(time))
                store.record(HistorySample(date: date, values: [.cpu: 89]), at: Double(time),
                             diagnostic: DiagnosticInput(values: [.cpu: 89]))
            }
            store.finish()
            let active = try await store.events(from: epoch.addingTimeInterval(50), through: epoch.addingTimeInterval(70), phase: .missing)
            XCTAssertEqual(active.count, 1)
            XCTAssertNil(active.first?.end)
        }

        let store = HistoryStore(url: database)
        let prior = try await store.events(from: epoch, through: epoch.addingTimeInterval(100))
        XCTAssertEqual(prior.count, 1)
        for time in stride(from: 100, through: 130, by: 5) {
            let date = epoch.addingTimeInterval(Double(time))
            store.record(HistorySample(date: date, values: [.cpu: time <= 110 ? 89 : 10]), at: Double(time),
                         diagnostic: DiagnosticInput(values: [.cpu: time <= 110 ? 89 : 10]))
        }
        store.finish()
        let recovered = try await store.events(from: epoch.addingTimeInterval(110), through: epoch.addingTimeInterval(130),
                                               kind: .cpu, phase: .recovered, level: .attention)
        XCTAssertEqual(recovered.map(\.id), prior.map(\.id))
        XCTAssertTrue(try XCTUnwrap(recovered.first).hadMissingData)
        XCTAssertEqual(recovered.first?.end, epoch.addingTimeInterval(115))
        let later = try await store.events(from: epoch.addingTimeInterval(116), through: epoch.addingTimeInterval(200))
        XCTAssertTrue(later.isEmpty)
    }

    func testReportRetainsV12RowsAndUsesValidSamplesAndComparableNetwork() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = folder.appendingPathComponent("legacy.sqlite3")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(database.path, &db), SQLITE_OK)
        let columns = HistoryMetric.allCases.map { "\($0.rawValue) REAL" }.joined(separator: ",")
        let legacy = epoch.timeIntervalSince1970
        XCTAssertEqual(sqlite3_exec(db, """
            CREATE TABLE samples(id INTEGER PRIMARY KEY, t REAL NOT NULL, segment TEXT NOT NULL, \(columns));
            INSERT INTO samples(t,segment,cpu,memoryPressure,systemPower,swap,diskFree)
            VALUES(\(legacy - 20),'v12',10,1,4,1,50), (\(legacy - 15),'v12',20,2,NULL,2,49);
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let store = HistoryStore(url: database)
        store.record(HistorySample(date: epoch, values: [.cpu: 30, .systemPower: 10, .swap: 3, .diskFree: 48]), at: 10)
        var sample = HistorySample(date: epoch.addingTimeInterval(5), values: [.cpu: 40, .systemPower: .nan, .memoryPressure: 4])
        sample.network = NetworkWindow(start: epoch, bytesIn: 5_100, bytesOut: 237, seconds: 3)
        store.record(sample, at: 15)
        store.finish()
        let now = epoch.addingTimeInterval(5)
        for range in SystemReport.ranges {
            let result = try await store.report(range: range, now: now)
            XCTAssertEqual(result.samples, 4)
            XCTAssertEqual(result.statistics[.cpu]?.average, 25)
            XCTAssertEqual(result.statistics[.cpu]?.maximum, 40)
            XCTAssertEqual(result.statistics[.systemPower]?.count, 2)
            XCTAssertEqual(result.statistics[.systemPower]?.average, 7)
            XCTAssertEqual(result.statistics[.swap]?.change, 2)
            XCTAssertEqual(result.statistics[.diskFree]?.change, -2)
            XCTAssertEqual(result.pressure, [0: 1, 1: 1, 2: 1, 4: 1])
            XCTAssertEqual(result.networkSeconds, 3)
            XCTAssertEqual(result.networkIn, 5_100)
            XCTAssertEqual(result.networkOut, 237)
            XCTAssertEqual(result.missing, Double(range.rawValue) - 10, accuracy: 0.01)
            XCTAssertEqual(result.gaps, 2)
            XCTAssertTrue(result.text(.chinese).contains("内存压力"))
            XCTAssertTrue(result.text(.english).contains("Pressure") || result.text(.english).contains("Memory pressure"))
            XCTAssertTrue(result.csv().contains("systemPower"))
            let destination = folder.appendingPathComponent("report.csv")
            try await store.export(result, text: nil, to: destination)
            XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), result.csv())
        }
    }

    func testApplicationMinutesBoundStorageAndKeepRankingAndOutlierBuckets() async throws {
        let identity = ApplicationIdentity.resolve(path: "/Applications/Example.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper",
                                                   pid: 12, start: 40) { "Helper" }
        XCTAssertEqual(identity.id, "/Applications/Example.app")
        XCTAssertTrue(identity.isApplication)
        let hidden = ApplicationIdentity.resolve(path: nil, pid: 12, start: 41) { "Hidden" }
        XCTAssertEqual(hidden.id, "pid:12:41")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(url: folder.appendingPathComponent("history.sqlite3"))
        func app(_ index: Int) -> ApplicationReading {
            let item = index == 0 ? identity : ApplicationIdentity(id: "app\(index)", name: "App \(index)", bundleID: nil, isApplication: false)
            return ApplicationReading(identity: item, cpu: Double(index == 0 ? 2 : index) / (index == 0 ? 1 : 100),
                                      cpuSeconds: index == 0 ? 30 : 0.25, memory: UInt64(index * 1_000))
        }
        for second in [0, 15, 30, 45, 60, 75] {
            let date = epoch.addingTimeInterval(Double(second))
            store.record(HistorySample(date: date, values: [.cpu: 20]), at: Double(second), applications: (0..<100).map(app))
        }
        store.finish()
        let now = epoch.addingTimeInterval(76)
        let data = try await store.applicationHistory(range: .hour, id: identity.id, resource: .cpuTime, now: now)
        XCTAssertEqual(data.rankings.first?.id, identity.id)
        XCTAssertEqual(data.rankings.count, 24)
        XCTAssertEqual(data.buckets.count, 2)
        XCTAssertEqual(data.rankings.first?.cpuSeconds, 180)
        XCTAssertEqual(data.rankings.first?.averageCPU, 2)
        XCTAssertEqual(data.rankings.first?.cpuPeak, 2)
        XCTAssertEqual(data.rankings.first?.cpuOutliers, 6)
        let anomalies = try await store.applicationHistory(range: .hour, resource: .cpu, outliersOnly: true, now: now)
        XCTAssertEqual(anomalies.rankings.map(\.id), [identity.id])
        store.updateRetention(1, now: epoch.addingTimeInterval(2 * 86400))
        let empty = try await store.applicationHistory(range: .week, now: epoch.addingTimeInterval(2 * 86400))
        XCTAssertTrue(empty.rankings.isEmpty)
    }

    @MainActor func testArchiveSkipsRepeatedHardwareValuesAndDoesNotGuessMissingCounters() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = HistoryStore(url: folder.appendingPathComponent("history.sqlite3"))
        let archive = MonitoringArchive(store: store)
        for tick in [0, 5, 10] {
            var state = MonitorState()
            state.time = Double(tick)
            state.cpu = Double(tick) / 100
            state.hardware.chipWatts = 5
            state.hardware.measuredAt = tick == 10 ? 10 : 0
            archive.accept(state, date: epoch.addingTimeInterval(Double(tick)))
        }
        archive.interrupt()
        store.finish()
        let report = try await store.report(range: .hour, now: epoch.addingTimeInterval(10))
        XCTAssertEqual(report.samples, 3)
        XCTAssertEqual(report.statistics[.chipPower]?.count, 2)
        XCTAssertEqual(report.statistics[.chipPower]?.average, 5)
        XCTAssertEqual(report.networkSeconds, 0)
        XCTAssertEqual(report.pressure, [0: 3])
        XCTAssertTrue(archive.readings.allSatisfy { $0.level == .unknown })
    }

    @MainActor func testDisplayPreferencesAndNotificationTestAction() {
        let defaults = UserDefaults(suiteName: "com.parkmonitor.tests.\(UUID())")!
        let first = Preferences(defaults: defaults)
        first.moveCard(.gpu, by: -1)
        first.hiddenCards = [.sensors]
        first.appearance = .light
        first.liveRange = 300
        let second = Preferences(defaults: defaults)
        XCTAssertEqual(second.cardOrder.first, .gpu)
        XCTAssertEqual(second.hiddenCards, [.sensors])
        XCTAssertEqual(second.appearance, .light)
        XCTAssertEqual(second.liveRange, 300)
        second.resetLayout()
        XCTAssertEqual(second.cardOrder, DashboardSection.overviewCards)
        XCTAssertTrue(second.hiddenCards.isEmpty)
        XCTAssertEqual(second.appearance, .system)
        XCTAssertEqual(second.liveRange, 60)
        let alerts = AlertDelivery()
        alerts.test(.chinese)
        let chinese = alerts.error
        alerts.test(.english)
        XCTAssertNotEqual(chinese, alerts.error)
        XCTAssertEqual(alerts.authorization, .notDetermined)
        XCTAssertNil(alerts.lastDelivered)
    }
}
