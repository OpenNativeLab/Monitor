import Foundation
import UserNotifications

enum AlertKind: String, CaseIterable, Identifiable, Codable {
    case cpu, gpu, memoryPressure, swap, diskFree, cpuTemp, gpuTemp, thermal

    var id: Self { self }
    var metric: HistoryMetric { HistoryMetric(rawValue: rawValue) ?? .cpu }

    var defaultRule: AlertRule {
        let threshold: Double = switch self {
        case .cpu, .gpu: 90
        case .memoryPressure: 2
        case .swap: 8
        case .diskFree: 15
        case .cpuTemp, .gpuTemp: 85
        case .thermal: 2
        }
        return AlertRule(enabled: true, threshold: threshold, duration: 45, cooldown: 600)
    }

    func breached(_ value: Double, threshold: Double) -> Bool {
        self == .diskFree ? value <= threshold : value >= threshold
    }
}

struct AlertRule: Codable, Equatable {
    var enabled: Bool
    var threshold: Double
    var duration: Double
    var cooldown: Double
}

struct AlertConfiguration: Codable, Equatable {
    var enabled = false
    var rules: [AlertKind: AlertRule] = [:]

    subscript(_ kind: AlertKind) -> AlertRule {
        get { rules[kind] ?? kind.defaultRule }
        set { rules[kind] = newValue }
    }
}

struct AlertEvent {
    let kind: AlertKind
    let value: Double
}

struct AlertEvaluator {
    private struct Incident {
        var began: Double
        var last: Double
        var delivered = false
    }

    private var incidents: [AlertKind: Incident] = [:]
    private var lastNotice: [AlertKind: Double] = [:]
    private var previousConfiguration: AlertConfiguration?

    mutating func resetContinuity() { incidents.removeAll() }

    mutating func evaluate(configuration: AlertConfiguration, values: [HistoryMetric: Double],
                           time: Double, maxGap: Double) -> [AlertEvent] {
        if configuration != previousConfiguration {
            resetContinuity()
            previousConfiguration = configuration
        }
        guard configuration.enabled else { return [] }
        var result: [AlertEvent] = []
        for kind in AlertKind.allCases {
            let rule = configuration[kind]
            guard rule.enabled, rule.threshold.isFinite,
                  let value = values[kind.metric], value.isFinite,
                  kind.breached(value, threshold: rule.threshold) else {
                incidents[kind] = nil
                continue
            }
            var incident = incidents[kind] ?? Incident(began: time, last: time)
            if time < incident.last || time - incident.last > maxGap {
                incident.began = time
                incident.delivered = false
            }
            incident.last = time
            if !incident.delivered, time - incident.began >= max(1, rule.duration),
               lastNotice[kind].map({ time - $0 >= max(1, rule.cooldown) }) ?? true {
                incident.delivered = true
                lastNotice[kind] = time
                result.append(AlertEvent(kind: kind, value: value))
            }
            incidents[kind] = incident
        }
        return result
    }
}

@MainActor
final class AlertDelivery: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    @Published private(set) var error: String?
    @Published private(set) var lastDelivered: Date?
    private var evaluator = AlertEvaluator()
    private var diagnosticNotices = DiagnosticNotices(started: .now)

    func connect() {
        UNUserNotificationCenter.current().delegate = self
        refresh()
    }

    func refresh() {
        Task {
            authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
    }

    func request(_ language: AppLanguage) {
        Task {
            error = nil
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            } catch {
                self.error = language.operationError(error.localizedDescription)
            }
            authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
    }

    func resetContinuity() { evaluator.resetContinuity() }

    func accept(_ state: MonitorState, sample: HistorySample, config: AlertConfiguration,
                cadence: Int, language: AppLanguage) {
        guard allowsNotifications, let time = state.time else {
            evaluator.resetContinuity()
            return
        }
        let events = evaluator.evaluate(configuration: config, values: sample.values, time: time,
                                        maxGap: max(2.5, Double(cadence) * 2.25))
        for event in events {
            let title = language("OpenNative Monitor 异常提醒", "OpenNative Monitor alert")
            let body = "\(event.kind.metric.title(language)) · \(event.kind.metric.display(event.value, language))"
            deliver(title: title, body: body, language: language)
        }
    }

    func acceptDiagnostics(_ readings: [DiagnosticReading], rules: DiagnosticConfiguration, enabled: Bool,
                           language: AppLanguage) {
        let events = diagnosticNotices.accept(readings.compactMap(\.evidence), rules: rules,
                                              enabled: enabled && allowsNotifications, time: ProcessInfo.processInfo.systemUptime)
        for event in events {
            let title = language("OpenNative Monitor 诊断提醒", "OpenNative Monitor diagnostic alert")
            let body = event.kind.title(language) + " · " + event.kind.format(event.triggerValue, language)
                + (event.application.map { " · " + $0 } ?? "")
            deliver(title: title, body: body, language: language)
        }
    }

    func test(_ language: AppLanguage) {
        guard allowsNotifications else {
            error = language("请先在系统提示中授权通知。", "Allow notifications in the system prompt first.")
            return
        }
        deliver(title: "OpenNative Monitor", body: language("这是一条本地测试通知。", "This is a local test notification."), language: language)
    }

    private var allowsNotifications: Bool {
        authorization == .authorized || authorization == .provisional
    }

    private func deliver(title: String, body: String, language: AppLanguage) {
        Task {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            do {
                try await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
                )
                lastDelivered = .now
                error = nil
            } catch {
                self.error = language.operationError(error.localizedDescription)
            }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                           willPresent notification: UNNotification,
                                           withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

extension AlertKind {
    var relatedDiagnostic: DiagnosticKind {
        switch self {
        case .cpu: .cpu
        case .gpu: .gpu
        case .memoryPressure: .memory
        case .swap: .swap
        case .diskFree: .diskSpace
        case .cpuTemp: .cpuHeat
        case .gpuTemp: .gpuHeat
        case .thermal: .thermal
        }
    }
}

struct DiagnosticNotices {
    let started: Date
    private var seen: [DiagnosticKind: UUID] = [:]
    private var delivered: [DiagnosticKind: TimeInterval] = [:]

    mutating func accept(_ events: [DiagnosticEvent], rules: DiagnosticConfiguration, enabled: Bool,
                         time: TimeInterval) -> [DiagnosticEvent] {
        var notices: [DiagnosticEvent] = []
        for event in events where event.phase == .active && event.start >= started && seen[event.kind] != event.id {
            seen[event.kind] = event.id
            let rule = rules[event.kind]
            guard enabled, rule.enabled, rule.notify else { continue }
            let cooldown = rule.cooldown.isFinite ? min(86_400, max(1, rule.cooldown)) : 600
            guard delivered[event.kind].map({ time - $0 >= cooldown }) ?? true else { continue }
            delivered[event.kind] = time
            notices.append(event)
        }
        return notices
    }
}
