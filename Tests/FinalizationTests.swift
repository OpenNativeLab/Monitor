import AppKit
import Darwin
import Foundation
import SQLite3
import XCTest

final class FinalizationTests: XCTestCase {
    @MainActor func testBrandedMenuDefaultWidthAndExistingMode() {
        let suite = "com.parkmonitor.menubar-brand-test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(Preferences(defaults: defaults).statusMode, .labeled)
        defaults.set(StatusMode.standard.rawValue, forKey: "statusMode")
        XCTAssertEqual(Preferences(defaults: defaults).statusMode, .standard)

        let items = StatusMode.labeled.items(inOrder: [.disk, .memory])
        XCTAssertEqual(items, [.cpu, .gpu, .memory])
        var state = MonitorState()
        state.isPaused = false
        state.cpu = 0.19
        state.gpu = 0.28
        state.memory = MemoryUsage(total: 100, application: 50, wired: 20,
                                   compressed: 16, cached: 8, free: 6, swap: nil, pressure: nil)
        for language in AppLanguage.allCases {
            let values = items.map { $0.menuValue(in: state, language: language, compact: true) }
            let status = LabeledMenuTitle.make(items: items, readings: values)
            let label = status.string.replacingOccurrences(of: "\u{2007}", with: "")
            XCTAssertEqual(label, "CPU 19%  GPU 28%  RAM 86%")
        }

        let narrow = LabeledMenuTitle.make(items: items, readings: ["0%", "9%", "1%"])
        let wide = LabeledMenuTitle.make(items: items, readings: ["100%", "100%", "100%"])
        XCTAssertEqual(narrow.size().width, wide.size().width, accuracy: 1)
        XCTAssertLessThan(LabeledMenuTitle.statusLength(iconWidth: 20), 224)
        let paused = LabeledMenuTitle.make(items: items, readings: ["—", "—", "—"])
        XCTAssertLessThan(paused.size().width + 20, LabeledMenuTitle.statusLength(iconWidth: 20))
    }

    func testSupportedSystemLanguagesAndEnglishFallback() {
        XCTAssertEqual(AppLanguage.systemLanguage("en-GB"), .english)
        XCTAssertEqual(AppLanguage.systemLanguage("zh-CN"), .chinese)
        XCTAssertEqual(AppLanguage.systemLanguage("zh_Hant_HK"), .traditionalChinese)
        XCTAssertEqual(AppLanguage.systemLanguage("zh-TW"), .traditionalChinese)
        XCTAssertEqual(AppLanguage.systemLanguage("ko-KR"), .korean)
        XCTAssertEqual(AppLanguage.systemLanguage("ja-JP"), .japanese)
        XCTAssertEqual(AppLanguage.systemLanguage("fr-CA"), .english)
        XCTAssertEqual(AppLanguage.systemLanguage(nil), .english)

        for lang in [AppLanguage.traditionalChinese, .korean, .japanese] {
            XCTAssertEqual(lang("缺失翻译 \(12)", "Missing translation \(12)"), "Missing translation 12")
        }
        XCTAssertEqual(AppLanguage.japanese("已知 \(19)", "Core \(19)"), "コア 19")
        XCTAssertEqual(AppLanguage.korean("已知 \(19)", "Core \(19)"), "코어 19")
        XCTAssertEqual(AppLanguage.korean("测试 \("x{1}") \("y")", "Missing \("x{1}") \("y")"), "Missing x{1} y")
        XCTAssertEqual(AppLanguage.traditionalChinese("内存", "Memory"), "記憶體")
    }

    @MainActor func testAllLanguagePreferencesAndNotificationText() {
        let suite = "com.parkmonitor.locale-test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = Preferences(defaults: defaults)
        XCTAssertEqual(preferences.language, .system)
        let expectations: [(AppLanguage, String, String)] = [
            (.english, "English", "Allow notifications in the system prompt first."),
            (.chinese, "简体中文", "请先在系统提示中授权通知。"),
            (.traditionalChinese, "繁體中文", "請先在系統提示中授權通知。"),
            (.korean, "한국어", "먼저 시스템 확인 창에서 알림을 허용하세요."),
            (.japanese, "日本語", "先にシステムの確認画面で通知を許可してください。")
        ]
        let alerts = AlertDelivery()
        for (language, label, message) in expectations {
            preferences.language = language
            let reopened = Preferences(defaults: defaults)
            XCTAssertEqual(reopened.language, language)
            XCTAssertEqual(reopened.language.label, label)
            alerts.test(reopened.language)
            XCTAssertEqual(alerts.error, message)
        }
        preferences.language = .system
        XCTAssertEqual(Preferences(defaults: defaults).language, .system)
    }

    func testPopoverSizeFitsSmallScreenAndOffsetDisplay() {
        let display = CGRect(x: -1600, y: -200, width: 1440, height: 884)
        let anchor = CGRect(x: -258, y: 684, width: 85, height: 22)
        let standard = MenuDashboardSize.standard.contentSize(visible: display, anchor: anchor)
        XCTAssertEqual(standard.width, 680)
        XCTAssertEqual(standard.height, 825)

        let narrow = CGRect(x: 1910, y: 315, width: 360, height: 480)
        let narrowAnchor = CGRect(x: 2100, y: 795, width: 30, height: 20)
        let wide = MenuDashboardSize.wide.contentSize(visible: narrow, anchor: narrowAnchor)
        XCTAssertEqual(wide.width, 332)
        XCTAssertEqual(wide.height, 458)
        XCTAssertLessThan(wide.width, narrow.width)
        XCTAssertLessThan(wide.height, narrow.height)

        let bottom = CGRect(x: 1950, y: 315, width: 20, height: 25)
        XCTAssertEqual(MenuDashboardSize.compact.contentSize(visible: narrow, anchor: bottom).height, 433)
    }

    @MainActor func testMenuPreferencesPreserveOrderAndMigratePreviousKeys() {
        let suite = "com.parkmonitor.final-test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["GPU", "CPU", "GPU", "内存"], forKey: "statusMetrics")
        let initial = Preferences(defaults: defaults)
        XCTAssertEqual(initial.statusOrder, [.gpu, .cpu, .memory])
        XCTAssertEqual(initial.menuSize, .standard)
        initial.moveStatus(.memory, by: -1)
        initial.menuSize = .wide
        initial.menuRange = .hour
        initial.menuRanking = .memory
        initial.colorStatus = true
        let reopened = Preferences(defaults: defaults)
        XCTAssertEqual(StatusMode.custom.items(inOrder: reopened.statusOrder), [.gpu, .memory, .cpu])
        XCTAssertEqual(reopened.menuSize, .wide)
        XCTAssertEqual(reopened.menuRange, .hour)
        XCTAssertEqual(reopened.menuRanking, .memory)
        XCTAssertTrue(reopened.colorStatus)
        XCTAssertEqual(StatusMode.sensors.items(inOrder: reopened.statusOrder), [.cpuTemp, .gpuTemp, .systemPower])
    }

    func testMenuChartKeepsActualValueAndTimeWithoutJoiningArchiveToLive() {
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        let liveDate = end.addingTimeInterval(-1)
        let archiveDate = end.addingTimeInterval(-82)
        let recorded = [MenuArchivedSample(date: archiveDate, segment: 0, cpu: 47.123, gpu: nil, memory: 41)]
        let live = [
            MetricPoint(time: 9, cpu: 0.43123, gpu: 0.02, memory: 0.58, network: nil, date: liveDate, freshGPU: true),
            MetricPoint(time: 10, cpu: 0.42, gpu: 0.02, memory: 0.6, network: nil, date: end)
        ]
        let hour = MenuTrendFrame(live: live, archived: recorded, range: .hour)
        XCTAssertEqual(hour.cpu.first?.date, archiveDate)
        XCTAssertEqual(hour.cpu.first?.value, 47.123)
        XCTAssertEqual(hour.cpu.last?.date, end)
        XCTAssertEqual(hour.gpu.count, 2)
        XCTAssertNil(hour.gpu.first?.value)
        XCTAssertEqual(hour.gpu.last?.date, liveDate)
        XCTAssertNotEqual(hour.cpu[0].segment, hour.cpu[1].segment)
        let recent = MenuTrendFrame(live: live, archived: recorded, range: .minute)
        XCTAssertEqual(recent.cpu.count, 2)
        XCTAssertEqual(PlotReading.nearest(to: liveDate, in: recent.cpu, within: 1)?.value ?? 0, 43.123, accuracy: 0.001)
    }

    func testSearchFindsNamesOutsideUsageRankingAndDoesNotFollowLinks() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("scope")
        let nested = root.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        for index in 0..<165 {
            try Data(repeating: 7, count: 17).write(to: root.appendingPathComponent("common-\(index)"))
        }
        let small = nested.appendingPathComponent("Needle.txt")
        try Data().write(to: small)
        try FileManager.default.linkItem(at: small, to: nested.appendingPathComponent("needle-alias"))
        let outside = base.appendingPathComponent("needle-outside.txt")
        try Data().write(to: outside)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("needle-link"), withDestinationURL: outside)
        let ranked = try SpaceScanner(control: SpaceScanControl()).read(root)
        XCTAssertFalse(ranked.logicalFiles.contains { $0.path.lowercased().contains("needle") })
        let query = try XCTUnwrap(SpaceSearch(keyword: " needle ", order: .name))
        let results = try SpaceScanner(control: SpaceScanControl(), search: query).read(root)
        XCTAssertEqual(results.matches?.count, 2)
        XCTAssertEqual(Set(results.matches?.entries.map(\.path) ?? []), ["nested/Needle.txt", "nested/needle-alias"])
        XCTAssertEqual(results.symlinks, 1)
        XCTAssertTrue(results.files.isEmpty)
    }

    func testFirstLaunchRetentionCreatesEmptyLocalHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = directory.appendingPathComponent("com.parkmonitor.app/history.sqlite3")
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = HistoryStore(url: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let lease = try CaptureLease(database: url)
        store.updateRetention(7)
        store.finish()
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let inventory = try await store.inventory()
        XCTAssertEqual(inventory.samples, 0)
        XCTAssertEqual(inventory.processMinutes, 0)
        XCTAssertEqual(inventory.events, 0)
        XCTAssertEqual(inventory.powerSamples, 0)
        XCTAssertNil(inventory.first)
        withExtendedLifetime(lease) {}
    }

    func testCaptureLeaseRefusesSecondInstanceAndLeavesDatabaseUnchanged() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = folder.appendingPathComponent("history.sqlite3")
        var first: CaptureLease? = try CaptureLease(database: db)
        XCTAssertNotNil(first)
        try withExtendedLifetime(first) { XCTAssertThrowsError(try CaptureLease(database: db)) }
        first = nil
        let reopened = try CaptureLease(database: db)
        XCTAssertFalse(FileManager.default.fileExists(atPath: db.path))
        withExtendedLifetime(reopened) {}
    }

    func testRetryAfterDatabaseLockDoesNotDuplicateSamplesOrPower() async throws {
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let url = fixture.appendingPathComponent("history.sqlite3")
        let store = HistoryStore(url: url)
        _ = try await store.inventory()
        var blocker: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &blocker), SQLITE_OK)
        defer { sqlite3_close(blocker) }
        XCTAssertEqual(sqlite3_exec(blocker, "BEGIN IMMEDIATE", nil, nil, nil), SQLITE_OK)
        let start = Date.now.addingTimeInterval(-25)
        let reading = PowerObservation(date: start, monotonic: 10, cadence: 10, watts: 20)
        store.record(HistorySample(date: start, values: [.cpu: 19, .gpu: 32, .memory: 50]), at: 10)
        store.recordPower(reading)
        store.recordPower(reading)
        store.recordPower(PowerObservation(date: start.addingTimeInterval(10), monotonic: 20, cadence: 10, watts: 40))
        store.finish()
        XCTAssertEqual(sqlite3_exec(blocker, "ROLLBACK", nil, nil, nil), SQLITE_OK)
        store.finish()
        let inventory = try await store.inventory()
        let energy = try await store.energy()
        let chart = try await store.menuTrend()
        XCTAssertEqual(inventory.samples, 1)
        XCTAssertEqual(inventory.powerSamples, 2)
        XCTAssertEqual(energy.hour.samples, 2)
        XCTAssertEqual(energy.hour.coveredSeconds, 10)
        XCTAssertEqual(energy.hour.mean, 30)
        XCTAssertEqual(chart.first?.cpu, 19)
        XCTAssertEqual(chart.first?.gpu, 32)
    }

    func testRetentionWindowsOnIndependentDatabase() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("history.sqlite3")
        let store = HistoryStore(url: url)
        _ = try await store.inventory()
        var seed: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &seed), SQLITE_OK)
        defer { sqlite3_close(seed) }
        let now = Date()
        for days in [0.5, 3, 13, 29, 31] {
            let date = now.timeIntervalSince1970 - days * 86400
            let sql = """
                INSERT INTO samples(t,segment,cpu) VALUES(\(date),'fixture',50);
                INSERT INTO power_observations(t,mono,cadence,segment,watts) VALUES(\(date),\(date),10,'fixture',12);
                INSERT INTO run_events(t,kind) VALUES(\(date),'sampleGap');
                """
            XCTAssertEqual(sqlite3_exec(seed, sql, nil, nil, nil), SQLITE_OK)
        }
        for (range, count, activities) in [(30, 4, 3), (7, 2, 2), (1, 1, 1)] {
            store.updateRetention(range, now: now)
            let current = try await store.inventory()
            XCTAssertEqual(current.samples, count)
            XCTAssertEqual(current.powerSamples, count)
            XCTAssertEqual(current.events, activities)
        }
        let result = try await store.integrity()
        XCTAssertEqual(result, ["ok"])
    }
}
