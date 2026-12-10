import Foundation
import XCTest

final class ProductExperienceTests: XCTestCase {
    @MainActor
    func testNavigationKeepsAnalysisReachableAndMigratesDisplayPreferences() {
        let defaults = UserDefaults(suiteName: "com.parkmonitor.product-tests.\(UUID())")!
        defaults.set(["cpu", "diagnostics", "events", "reports"], forKey: "hiddenDashboardSections")
        defaults.set(["gpu", "cpu", "processes"], forKey: "overviewCardOrder")
        let preferences = Preferences(defaults: defaults)
        XCTAssertEqual(preferences.hidden, [.cpu])
        XCTAssertEqual(DashboardSection.sidebarGroups[1], [.applications, .diagnostics, .events, .diskAnalysis,
                                                            .history, .reports, .energy, .activity, .dataManagement])
        XCTAssertTrue(DashboardSection.sidebarGroups[0].contains(.devices))
        XCTAssertEqual(preferences.cardOrder.prefix(2), [.gpu, .cpu])
        XCTAssertTrue(preferences.cardOrder.contains(.power))
        XCTAssertFalse(preferences.cardOrder.contains(.processes))
        XCTAssertEqual(DashboardSection.power.destination, .sensors)
        preferences.sidebar = .icons
        preferences.density = .detailed
        preferences.mini.layout = .vertical
        preferences.mini.opacity = 0.72
        preferences.mini.floats = true
        let restored = Preferences(defaults: defaults)
        XCTAssertEqual(restored.sidebar, .icons)
        XCTAssertEqual(restored.density, .detailed)
        XCTAssertEqual(restored.mini.layout, .vertical)
        XCTAssertEqual(restored.mini.alpha, 0.72)
        XCTAssertTrue(restored.mini.floats)
        restored.resetLayout()
        XCTAssertEqual(restored.sidebar, .expanded)
        XCTAssertEqual(restored.density, .compact)
        XCTAssertEqual(restored.cardOrder, DashboardSection.overviewCards)
    }

    func testMiniConfigurationAndMenuModelsHandleUnavailableMetrics() {
        var config = MiniConfiguration()
        XCTAssertFalse(config.floats)
        XCTAssertEqual(config.metrics, [.cpu, .gpu, .memory, .disk])
        config.opacity = 0.1
        XCTAssertEqual(config.alpha, 0.4)
        config.selection = [StatusMetric.fan.rawValue]
        config.set(.fan, enabled: false)
        XCTAssertEqual(config.metrics, [.fan])
        config.set(.systemPower, enabled: true)
        config.set(.fan, enabled: false)
        XCTAssertEqual(config.metrics, [.systemPower])
        XCTAssertEqual(StatusMetric.systemPower.value(in: MonitorState(), language: .english, compact: true), "—")
        XCTAssertEqual(StatusMode.trend.items([]), [.cpu])
        XCTAssertEqual(StatusMode.custom.items(Set(StatusMetric.allCases)).count, 4)
        XCTAssertEqual(HistoryMetric.cpuTemp.display(44, .english), "44.0 °C")
        XCTAssertEqual(HistoryMetric.smartWarnings.display(0, .english), "No warnings")
    }

    func testOverviewBalancesWideRowsAndAdaptsToNarrowWidth() {
        XCTAssertEqual(OverviewDensity.compact.balancedRows(cardCount: 7, width: 984, spacing: 12), [4, 3])
        XCTAssertEqual(OverviewDensity.compact.balancedRows(cardCount: 7, width: .infinity, spacing: 12), [4, 3])
        XCTAssertEqual(OverviewDensity.compact.balancedRows(cardCount: 7, width: 357, spacing: 12), [2, 2, 2, 1])
        XCTAssertEqual(OverviewDensity.detailed.balancedRows(cardCount: 3, width: 357, spacing: 12), [1, 1, 1])
        XCTAssertEqual(OverviewDensity.compact.balancedRows(cardCount: 0, width: 984, spacing: 12), [])
    }

    func testPlotPreservesSegmentBreaksAndProhibitsHoverAcrossMissingSamples() {
        let epoch = Date(timeIntervalSince1970: 1_800_000_000)
        let first = PlotReading(date: epoch, value: 23)
        let second = PlotReading(date: epoch.addingTimeInterval(2), value: 30)
        let missing = PlotReading(date: epoch.addingTimeInterval(4), value: nil)
        let resumed = PlotReading(date: epoch.addingTimeInterval(30), value: 35, segment: 1)
        XCTAssertTrue(second.connects(to: first, within: 3))
        XCTAssertFalse(missing.connects(to: second, within: 3))
        XCTAssertFalse(resumed.connects(to: second, within: 100))
        let points = [first, second, missing, resumed]
        XCTAssertEqual(PlotReading.nearest(to: epoch.addingTimeInterval(2.1), in: points, within: 2)?.value, 30)
        XCTAssertNil(PlotReading.nearest(to: missing.date, in: points, within: 3))
        XCTAssertNil(PlotReading.nearest(to: epoch.addingTimeInterval(12), in: points, within: 3))
        XCTAssertNil(PlotReading.nearest(to: missing.date, in: [], within: 3))
    }

    func testProcessHistoryUsesStartIdentityAndKeepsMissingFrames() {
        let app = ApplicationIdentity(id: "group", name: "Application", bundleID: nil, isApplication: true)
        let first = ProcessReading(id: 30, name: "Previous", cpu: 0.5, memory: 480, start: 12)
        let reused = ProcessReading(id: 30, name: "Replacement", cpu: 0.2, memory: 980, start: 66)
        let epoch = Date(timeIntervalSince1970: 1_800_000_000)
        var history = ProcessHistory()
        history.record([ApplicationReading(identity: app, members: [first])], date: epoch, time: 1, segment: 0)
        history.record(nil, date: epoch.addingTimeInterval(15), time: 16, segment: 0)
        history.record([ApplicationReading(identity: app, members: [reused])], date: epoch.addingTimeInterval(30), time: 31, segment: 1)
        XCTAssertEqual(history.observations(for: first.historyID).map(\.memory), [480, nil, nil])
        XCTAssertEqual(history.observations(for: reused.historyID).map(\.memory), [nil, nil, 980])
        XCTAssertEqual(history.observations(for: reused.historyID).map(\.segment), [0, 0, 1])
        history.record(nil, date: epoch.addingTimeInterval(1_030), time: 1_031, segment: 2)
        XCTAssertEqual(history.observations(for: reused.historyID).count, 1)
        XCTAssertNil(history.observations(for: reused.historyID).first?.memory)
    }
}
