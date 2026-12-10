import SwiftUI

struct AppMessage: ExpressibleByStringInterpolation {
    let key: String
    let arguments: [String]

    init(stringLiteral value: String) {
        key = value
        arguments = []
    }

    init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key
        arguments = stringInterpolation.arguments
    }

    struct StringInterpolation: StringInterpolationProtocol {
        var key = ""
        var arguments: [String] = []

        init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity)
            arguments.reserveCapacity(interpolationCount)
        }

        mutating func appendLiteral(_ literal: String) { key += literal }

        mutating func appendInterpolation<T>(_ value: T) {
            key += "{\(arguments.count)}"
            arguments.append(String(describing: value))
        }
    }

    func render(_ template: String) -> String {
        guard !arguments.isEmpty else { return template }
        var result = template
        let matches = Self.expression.matches(in: template, range: NSRange(template.startIndex..., in: template))
        for match in matches.reversed() {
            guard let digits = Range(match.range(at: 1), in: template),
                  let index = Int(template[digits]), arguments.indices.contains(index),
                  let range = Range(match.range, in: result) else { continue }
            result.replaceSubrange(range, with: arguments[index])
        }
        return result
    }

    private static let expression = try! NSRegularExpression(pattern: #"\{([0-9]+)\}"#)
}

private final class TranslationBundleMarker: NSObject {}

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case english = "en"
    case chinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case korean = "ko"
    case japanese = "ja"

    var id: Self { self }

    static func systemLanguage(_ identifier: String?) -> Self {
        let code = (identifier ?? "").lowercased().replacingOccurrences(of: "_", with: "-")
        let parts = code.split(separator: "-")
        switch parts.first {
        case "zh":
            if parts.contains("hant") { return .traditionalChinese }
            if parts.contains("hans") { return .chinese }
            return parts.contains(where: { ["tw", "hk", "mo"].contains($0) }) ? .traditionalChinese : .chinese
        case "ja": return .japanese
        case "ko": return .korean
        default: return .english
        }
    }

    var resolved: Self { self == .system ? Self.systemLanguage(Locale.preferredLanguages.first) : self }
    var locale: Locale { Locale(identifier: resolved.rawValue) }

    var label: String {
        switch self {
        case .system: self("跟随系统语言", "System language")
        case .english: "English"
        case .chinese: "简体中文"
        case .traditionalChinese: "繁體中文"
        case .korean: "한국어"
        case .japanese: "日本語"
        }
    }

    func callAsFunction(_ chinese: AppMessage, _ english: AppMessage) -> String {
        let current = resolved
        if current == .chinese { return chinese.render(chinese.key) }
        if current == .traditionalChinese, let template = Self.catalog[current.rawValue]?[chinese.key] {
            return chinese.render(template)
        }
        let template = Self.catalog[current.rawValue]?[english.key] ?? english.key
        return english.render(template)
    }

    private static let catalog: [String: [String: String]] = {
        let bundle = Bundle(for: TranslationBundleMarker.self)
        guard let url = bundle.url(forResource: "Translations", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [String: String]].self, from: data)) ?? [:]
    }()

    var unavailable: String { self("不可用", "Unavailable") }

    func date(_ value: Date, date: Date.FormatStyle.DateStyle = .abbreviated,
              time: Date.FormatStyle.TimeStyle = .shortened) -> String {
        value.formatted(Date.FormatStyle(date: date, time: time).locale(locale))
    }

    func operationError(_ detail: String) -> String {
        self("无法完成此操作。", "Could not complete this operation.") + "\n" + detail
    }

    func thermal(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: self("正常", "Nominal")
        case .fair: self("偏高", "Fair")
        case .serious: self("严重", "Serious")
        case .critical: self("临界", "Critical")
        @unknown default: unavailable
        }
    }

    func pressure(_ state: MemoryPressure) -> String {
        switch state {
        case .normal: self("正常", "Normal")
        case .warning: self("偏高", "Warning")
        case .critical: self("严重", "Critical")
        }
    }

    func core(_ kind: CoreKind) -> String {
        switch kind {
        case .performance: self("性能核心", "Performance cores")
        case .efficiency: self("能效核心", "Efficiency cores")
        case .unknown: self("分类不可用", "Core class unavailable")
        }
    }
}

private struct AppLanguageKey: EnvironmentKey { static let defaultValue = AppLanguage.system }

extension EnvironmentValues {
    var appLanguage: AppLanguage {
        get { self[AppLanguageKey.self] }
        set { self[AppLanguageKey.self] = newValue }
    }
}

enum DashboardSection: String, CaseIterable, Identifiable {
    case overview, diagnostics, applications, events, reports, cpu, gpu, memory, storage, network, sensors, processes, history, settings, about, power, devices, energy, activity, diskAnalysis, dataManagement
    var id: Self { self }
    static let overviewCards: [Self] = [.cpu, .gpu, .memory, .storage, .network, .sensors, .power]
    static let sidebarGroups: [[Self]] = [[.overview, .cpu, .gpu, .memory, .storage, .network, .sensors, .devices],
                                          [.applications, .diagnostics, .events, .diskAnalysis, .history, .reports, .energy, .activity, .dataManagement],
                                          [.settings, .about]]
    static func sidebarTitle(_ index: Int, _ lang: AppLanguage) -> String {
        switch index {
        case 0: lang("系统监控", "Monitoring")
        case 1: lang("系统分析", "Analysis")
        default: lang("软件管理", "Management")
        }
    }

    var destination: Self { self == .power ? .sensors : self }
    var liveDetail: Bool { self == .cpu || self == .storage || self == .sensors || self == .power }
    var liveChart: Bool {
        switch self {
        case .cpu, .gpu, .memory, .storage, .network, .sensors: true
        default: false
        }
    }
    static var customizable: [Self] { [.cpu, .gpu, .memory, .storage, .network, .sensors] }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .overview: lang("系统总览", "Overview")
        case .diagnostics: lang("系统诊断", "Diagnostics")
        case .applications: lang("进程与应用", "Processes & apps")
        case .events: lang("异常事件", "Events")
        case .reports: lang("运行报告", "Reports")
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: lang("内存", "Memory")
        case .storage: lang("存储", "Storage")
        case .network: lang("网络", "Network")
        case .sensors: lang("温度与功耗", "Thermals & power")
        case .processes: lang("进程排行", "Processes")
        case .history: lang("历史记录", "History")
        case .settings: lang("设置", "Settings")
        case .about: lang("关于软件", "About")
        case .devices: lang("设备", "Devices")
        case .energy: lang("能耗", "Energy")
        case .activity: lang("运行记录", "Activity")
        case .diskAnalysis: lang("磁盘分析", "Disk analysis")
        case .dataManagement: lang("历史数据管理", "Data management")
        case .power: lang("功耗", "Power")
        }
    }

    var icon: String {
        switch self {
        case .overview: "rectangle.grid.2x2"
        case .diskAnalysis: "internaldrive"
        case .dataManagement: "externaldrive.badge.checkmark"
        case .diagnostics: "stethoscope"
        case .applications: "square.stack"
        case .events: "clock.arrow.circlepath"
        case .reports: "doc.text"
        case .cpu: "cpu"
        case .gpu: "square.stack.3d.up"
        case .memory: "memorychip"
        case .storage: "internaldrive"
        case .network: "network"
        case .sensors: "thermometer.medium"
        case .processes: "list.bullet.rectangle"
        case .history: "clock"
        case .settings: "gearshape"
        case .about: "info.circle"
        case .devices: "display.2"
        case .energy: "bolt.horizontal.circle"
        case .activity: "list.bullet.rectangle"
        case .power: "bolt"
        }
    }
}

extension HistoryMetric {
    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .cpu: lang("CPU 使用率", "CPU usage")
        case .gpu: lang("GPU 使用率", "GPU usage")
        case .memory: lang("内存使用率", "Memory usage")
        case .diskFree: lang("启动盘可用空间", "Startup disk free")
        case .download: lang("网络下载", "Network download")
        case .upload: lang("网络上传", "Network upload")
        case .diskRead: lang("磁盘读取", "Disk read")
        case .diskWrite: lang("磁盘写入", "Disk write")
        case .swap: lang("交换内存", "Swap")
        case .cpuTemp: lang("CPU 温度", "CPU temperature")
        case .gpuTemp: lang("GPU 温度", "GPU temperature")
        case .ssdTemp: lang("SSD 温度", "SSD temperature")
        case .fan: lang("最高实测风扇转速", "Highest measured fan speed")
        case .cpuPower: lang("CPU 功耗", "CPU power")
        case .gpuPower: lang("GPU 功耗", "GPU power")
        case .anePower: lang("ANE 功耗", "ANE power")
        case .chipPower: lang("芯片功耗", "Chip power")
        case .systemPower: lang("整机功耗", "System power")
        case .eClock: lang("能效核心簇频率", "Efficiency cluster clock")
        case .pClock: lang("性能核心簇频率", "Performance cluster clock")
        case .gClock: lang("GPU 频率", "GPU clock")
        case .thermal: lang("系统热状态", "Thermal state")
        case .memoryPressure: lang("内存压力", "Memory pressure")
        case .smartWarnings: lang("SSD SMART 警告", "SSD SMART warning")
        }
    }

    var unit: String {
        switch self {
        case .cpu, .gpu, .memory: "%"
        case .cpuTemp, .gpuTemp, .ssdTemp: "°C"
        case .cpuPower, .gpuPower, .anePower, .chipPower, .systemPower: "W"
        case .eClock, .pClock, .gClock: "MHz"
        case .swap: "GiB"
        case .diskFree: "GB"
        case .download, .upload, .diskRead, .diskWrite: "B/s"
        case .fan: "RPM"
        case .thermal, .memoryPressure, .smartWarnings: ""
        }
    }

    func display(_ value: Double?, _ lang: AppLanguage) -> String {
        guard let value, value.isFinite else { return lang.unavailable }
        switch self {
        case .download, .upload, .diskRead, .diskWrite: return MetricFormat.speed(value, language: lang)
        case .cpuTemp, .gpuTemp, .ssdTemp:
            return "\(value.formatted(.number.precision(.fractionLength(1)).locale(lang.locale))) °C"
        case .thermal: return ProcessInfo.ThermalState(rawValue: Int(value)).map(lang.thermal) ?? lang.unavailable
        case .memoryPressure: return MemoryPressure(rawValue: Int(value)).map(lang.pressure) ?? lang.unavailable
        case .smartWarnings:
            return value == 0 ? lang("无警告", "No warnings") :
                lang("警告 ", "Warning ") + String(format: "0x%02X", Int(value))
        default:
            let precision = self == .fan || self == .eClock || self == .pClock || self == .gClock ? 0 : 2
            return "\(value.formatted(.number.precision(.fractionLength(0...precision)).locale(lang.locale))) \(unit)"
        }
    }
}

extension HistoryRange {
    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .fiveMinutes: lang("5 分钟", "5 minutes")
        case .halfHour: lang("30 分钟", "30 minutes")
        case .hour: lang("1 小时", "1 hour")
        case .sixHours: lang("6 小时", "6 hours")
        case .day: lang("24 小时", "24 hours")
        case .week: lang("7 天", "7 days")
        }
    }
}
