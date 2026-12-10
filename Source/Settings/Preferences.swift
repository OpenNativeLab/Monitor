import Foundation
import ServiceManagement

enum StatusMetric: String, CaseIterable, Identifiable {
    // Keep the V1.1 preference keys.
    case cpu = "CPU", memory = "内存", disk = "磁盘", network = "网络"
    case gpu = "GPU", cpuTemp = "CPU temperature", gpuTemp = "GPU temperature", fan = "Fan", power = "Chip power"
    case systemPower = "System power", download = "Download", upload = "Upload"

    var id: Self { self }

    var metric: HistoryMetric? {
        switch self {
        case .cpu: .cpu
        case .memory: .memory
        case .gpu: .gpu
        case .cpuTemp: .cpuTemp
        case .gpuTemp: .gpuTemp
        case .fan: .fan
        case .power: .chipPower
        case .systemPower: .systemPower
        case .download: .download
        case .upload: .upload
        case .disk, .network: nil
        }
    }

    func title(_ lang: AppLanguage) -> String {
        metric?.title(lang) ?? (self == .disk ? lang("磁盘使用率", "Disk usage") : lang("网络速度", "Network speed"))
    }

    var symbol: String {
        switch self {
        case .cpu: "CPU"
        case .memory: "RAM"
        case .disk: "SSD"
        case .network: ""
        case .gpu: "GPU"
        case .cpuTemp: "CPU"
        case .gpuTemp: "GPU"
        case .fan: "F"
        case .power: "SoC"
        case .systemPower: "SYS"
        case .download: "↓"
        case .upload: "↑"
        }
    }

    var icon: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .network: "network"
        case .gpu: "square.stack.3d.up"
        case .cpuTemp, .gpuTemp: "thermometer.medium"
        case .fan: "fan"
        case .power: "bolt"
        case .systemPower: "power"
        case .download: "arrow.down"
        case .upload: "arrow.up"
        }
    }

    func value(in state: MonitorState, language: AppLanguage, compact: Bool) -> String {
        if state.isPaused && (self == .power || self == .systemPower) { return "—" }
        let reading: String
        switch self {
        case .cpu, .memory, .gpu:
            reading = metric?.value(from: state).map { MetricFormat.percent($0 / 100, language: language) } ?? "—"
        case .disk:
            reading = state.disk.map { MetricFormat.percent($0.fraction, language: language) } ?? "—"
        case .network:
            return state.network.map { "↓\(MetricFormat.speed($0.incoming, language: language)) ↑\(MetricFormat.speed($0.outgoing, language: language))" } ?? "↓— ↑—"
        default:
            let value = metric?.value(from: state)
            reading = value.map { metric?.display($0, language) ?? "—" } ?? "—"
        }
        return compact ? reading : "\(symbol) \(reading)"
    }
    func menuValue(in state: MonitorState, language: AppLanguage, compact: Bool) -> String {
        func rate(_ value: Double) -> String {
            let units: [(Double, String)] = [(1e9, "G"), (1e6, "M"), (1e3, "K"), (1, "B")]
            let (unit, symbol) = units.first { value >= $0.0 } ?? units[3]
            return (value / unit).formatted(.number.precision(.fractionLength(0...1)).locale(language.locale)) + symbol
        }
        switch self {
        case .network: return state.network.map { "↓\(rate($0.incoming)) ↑\(rate($0.outgoing))" } ?? "↓— ↑—"
        case .download, .upload:
            return symbol + (metric?.value(from: state).map(rate) ?? "—")
        default: return value(in: state, language: language, compact: compact)
        }
    }

}

enum StatusMode: String, CaseIterable, Identifiable {
    case compact, standard, trend, custom, labeled, sensors
    var id: Self { self }
    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .compact: lang("纯文字", "Text only")
        case .standard: lang("图标与数值", "Icons & values")
        case .trend: lang("迷你趋势", "Mini trend")
        case .custom: lang("自定义组合", "Custom")
        case .labeled: lang("CPU / GPU / RAM 标签", "CPU / GPU / RAM labels")
        case .sensors: lang("温度与功耗", "Temperatures & power")
        }
    }

    func items(_ selection: Set<StatusMetric>) -> [StatusMetric] {
        items(inOrder: StatusMetric.allCases.filter(selection.contains))
    }

    func items(inOrder selection: [StatusMetric]) -> [StatusMetric] {
        switch self {
        case .compact: [.cpu, .memory]
        case .standard: [.cpu, .gpu, .memory]
        case .trend: [.cpu]
        case .custom: Array(selection.prefix(4))
        case .labeled: [.cpu, .gpu, .memory]
        case .sensors: [.cpuTemp, .gpuTemp, .systemPower]
        }
    }
}

enum SidebarMode: String, CaseIterable, Identifiable {
    case expanded, icons, hidden
    var id: Self { self }
    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .expanded: lang("展开侧栏", "Expanded sidebar")
        case .icons: lang("仅显示图标", "Icon sidebar")
        case .hidden: lang("折叠侧栏", "Collapsed sidebar")
        }
    }
}

enum OverviewDensity: String, CaseIterable, Identifiable {
    case compact, detailed
    var id: Self { self }
    func title(_ lang: AppLanguage) -> String {
        self == .compact ? lang("紧凑", "Compact") : lang("详细", "Detailed")
    }
    var cardHeight: Double { self == .compact ? 127 : 159 }

    func balancedRows(cardCount: Int, width: Double, spacing: Double) -> [Int] {
        guard cardCount > 0 else { return [] }
        let minimum = self == .compact ? 152.0 : 188.0
        let capacity = (max(0, width) + spacing) / (minimum + spacing)
        let columns = Int(max(1, min(4, capacity)))
        let rows = (cardCount + columns - 1) / columns
        let base = cardCount / rows
        let extra = cardCount % rows
        return (0..<rows).map { $0 < extra ? base + 1 : base }
    }

}

enum MiniLayout: String, CaseIterable, Identifiable, Codable {
    case horizontal, vertical, grid, strip
    var id: Self { self }
    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .horizontal: lang("水平", "Horizontal")
        case .vertical: lang("垂直", "Vertical")
        case .grid: lang("双列", "Two columns")
        case .strip: lang("紧凑条", "Compact strip")
        }
    }
}

struct MiniConfiguration: Codable, Equatable {
    static let availableMetrics: [StatusMetric] = [.cpu, .gpu, .memory, .disk, .cpuTemp, .gpuTemp, .fan, .power, .systemPower, .download, .upload]
    var layout = MiniLayout.horizontal
    var floats = false
    var opacity = 1.0
    var showsTrend: Bool?
    var selection: [String] = [StatusMetric.cpu, .gpu, .memory, .disk].map(\.rawValue)

    var metrics: [StatusMetric] {
        let values = Self.availableMetrics.filter { selection.contains($0.rawValue) }
        return values.isEmpty ? [.cpu] : values
    }

    var trend: Bool { showsTrend ?? false }

    var alpha: Double { opacity.isFinite ? min(1, max(0.4, opacity)) : 1 }

    mutating func set(_ metric: StatusMetric, enabled: Bool) {
        guard Self.availableMetrics.contains(metric) else { return }
        if enabled {
            if !selection.contains(metric.rawValue) { selection.append(metric.rawValue) }
        } else if metrics.count > 1 {
            selection.removeAll { $0 == metric.rawValue }
        }
    }
}
enum DashboardAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .system: lang("跟随系统", "System")
        case .light: lang("浅色", "Light")
        case .dark: lang("深色", "Dark")
        }
    }
}

@MainActor
final class Preferences: ObservableObject {
    private let defaults: UserDefaults

    @Published var interval: Int { didSet { defaults.set(interval, forKey: "refreshInterval") } }
    @Published var language: AppLanguage { didSet { defaults.set(language.rawValue, forKey: "language") } }
    @Published var statusMode: StatusMode { didSet { defaults.set(statusMode.rawValue, forKey: "statusMode") } }
    @Published private(set) var statusOrder: [StatusMetric] {
        didSet { defaults.set(statusOrder.map(\.rawValue), forKey: "statusMetrics") }
    }
    var statusMetrics: Set<StatusMetric> { Set(statusOrder) }
    @Published var colorStatus: Bool { didSet { defaults.set(colorStatus, forKey: "colorStatus") } }
    @Published var menuSize: MenuDashboardSize { didSet { defaults.set(menuSize.rawValue, forKey: "menuDashboardSize") } }
    @Published var menuRange: MenuTrendRange { didSet { defaults.set(menuRange.rawValue, forKey: "menuTrendRange") } }
    @Published var menuRanking: MenuRankingResource { didSet { defaults.set(menuRanking.rawValue, forKey: "menuRanking") } }
    @Published var retention: Int { didSet { defaults.set(retention, forKey: "historyRetention") } }
    @Published var alerts: AlertConfiguration {
        didSet { defaults.set(try? JSONEncoder().encode(alerts), forKey: "alertConfiguration") }
    }
    @Published var diagnosticRules: DiagnosticConfiguration {
        didSet { defaults.set(try? JSONEncoder().encode(diagnosticRules), forKey: "diagnosticConfiguration") }
    }
    @Published var hidden: Set<DashboardSection> {
        didSet { defaults.set(hidden.map(\.rawValue).sorted(), forKey: "hiddenDashboardSections") }
    }
    @Published var collapsed: Set<DashboardSection> {
        didSet { defaults.set(collapsed.map(\.rawValue).sorted(), forKey: "collapsedDashboardCards") }
    }
    @Published var externalHealth: Bool { didSet { defaults.set(externalHealth, forKey: "externalStorageHealth") } }
    @Published var logApplications: Bool { didSet { defaults.set(logApplications, forKey: "logAppLifecycle") } }
    @Published var energyPrice: Double { didSet { defaults.set(energyPrice, forKey: "energyPrice") } }
    @Published var currency: String { didSet { defaults.set(currency, forKey: "energyCurrency") } }
    @Published var sidebar: SidebarMode { didSet { defaults.set(sidebar.rawValue, forKey: "sidebarMode") } }
    @Published var density: OverviewDensity { didSet { defaults.set(density.rawValue, forKey: "overviewDensity") } }
    @Published var mini: MiniConfiguration {
        didSet { defaults.set(try? JSONEncoder().encode(mini), forKey: "miniConfiguration") }
    }
    @Published var section = DashboardSection.overview
    @Published var dashboardVisible = true
    @Published var miniVisible = true
    @Published var historyRange: HistoryRange { didSet { defaults.set(historyRange.rawValue, forKey: "selectedHistoryRange") } }
    @Published var historyMetric: HistoryMetric { didSet { defaults.set(historyMetric.rawValue, forKey: "selectedHistoryMetric") } }
    @Published var hiddenCards: Set<DashboardSection> {
        didSet { defaults.set(hiddenCards.map(\.rawValue).sorted(), forKey: "hiddenOverviewCards") }
    }
    @Published var cardOrder: [DashboardSection] {
        didSet { defaults.set(cardOrder.map(\.rawValue), forKey: "overviewCardOrder") }
    }
    @Published var liveRange: Int { didSet { defaults.set(liveRange, forKey: "liveChartRange") } }
    @Published var appearance: DashboardAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: "dashboardAppearance") }
    }
    @Published private(set) var loginStatus = SMAppService.Status.notRegistered
    @Published private(set) var loginError: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        externalHealth = defaults.object(forKey: "externalStorageHealth") as? Bool ?? true
        logApplications = defaults.object(forKey: "logAppLifecycle") as? Bool ?? true
        energyPrice = defaults.double(forKey: "energyPrice")
        currency = defaults.string(forKey: "energyCurrency") ?? "USD"
        let savedInterval = defaults.integer(forKey: "refreshInterval")
        interval = [1, 2, 5].contains(savedInterval) ? savedInterval : 1
        let stored = defaults.stringArray(forKey: "statusMetrics")
        let selection = (stored ?? ["CPU", "内存"]).compactMap(StatusMetric.init(rawValue:))
        var unique: [StatusMetric] = []
        for item in selection where !unique.contains(item) && unique.count < 4 { unique.append(item) }
        statusOrder = unique
        colorStatus = defaults.bool(forKey: "colorStatus")
        menuSize = defaults.string(forKey: "menuDashboardSize").flatMap(MenuDashboardSize.init(rawValue:)) ?? .standard
        menuRange = MenuTrendRange(rawValue: defaults.integer(forKey: "menuTrendRange")) ?? .minute
        menuRanking = defaults.string(forKey: "menuRanking").flatMap(MenuRankingResource.init(rawValue:)) ?? .cpu
        statusMode = defaults.string(forKey: "statusMode").flatMap(StatusMode.init(rawValue:))
            ?? (stored == nil ? .standard : .custom)
        language = defaults.string(forKey: "language").flatMap(AppLanguage.init(rawValue:)) ?? .system
        let savedRetention = defaults.integer(forKey: "historyRetention")
        retention = [1, 7, 30].contains(savedRetention) ? savedRetention : 7
        alerts = defaults.data(forKey: "alertConfiguration")
            .flatMap { try? JSONDecoder().decode(AlertConfiguration.self, from: $0) } ?? AlertConfiguration()
        diagnosticRules = defaults.data(forKey: "diagnosticConfiguration")
            .flatMap { try? JSONDecoder().decode(DiagnosticConfiguration.self, from: $0) } ?? DiagnosticConfiguration()
        hidden = Set((defaults.stringArray(forKey: "hiddenDashboardSections") ?? []).compactMap(DashboardSection.init(rawValue:))
            .filter(DashboardSection.customizable.contains))
        sidebar = defaults.string(forKey: "sidebarMode").flatMap(SidebarMode.init(rawValue:)) ?? .expanded
        density = defaults.string(forKey: "overviewDensity").flatMap(OverviewDensity.init(rawValue:)) ?? .compact
        mini = defaults.data(forKey: "miniConfiguration").flatMap { try? JSONDecoder().decode(MiniConfiguration.self, from: $0) }
            ?? MiniConfiguration()
        collapsed = Set((defaults.stringArray(forKey: "collapsedDashboardCards") ?? []).compactMap(DashboardSection.init(rawValue:)))
        let cards = DashboardSection.overviewCards
        let previousHidden = defaults.stringArray(forKey: "hiddenDashboardSections") ?? []
        hiddenCards = Set((defaults.stringArray(forKey: "hiddenOverviewCards") ?? previousHidden)
            .compactMap(DashboardSection.init(rawValue:)).filter(cards.contains))
        var order: [DashboardSection] = []
        for card in (defaults.stringArray(forKey: "overviewCardOrder") ?? []).compactMap(DashboardSection.init(rawValue:))
            + cards where cards.contains(card) && !order.contains(card) {
            order.append(card)
        }
        cardOrder = order
        let seconds = defaults.integer(forKey: "liveChartRange")
        liveRange = [30, 60, 300].contains(seconds) ? seconds : 60
        appearance = defaults.string(forKey: "dashboardAppearance").flatMap(DashboardAppearance.init(rawValue:)) ?? .system
        historyRange = HistoryRange(rawValue: defaults.integer(forKey: "selectedHistoryRange")) ?? .fiveMinutes
        historyMetric = defaults.string(forKey: "selectedHistoryMetric").flatMap(HistoryMetric.init(rawValue:)) ?? .cpu
    }

    func set(_ metric: StatusMetric, visible: Bool) {
        if visible {
            guard statusOrder.count < 4, !statusOrder.contains(metric) else { return }
            statusOrder.append(metric)
        } else {
            statusOrder.removeAll { $0 == metric }
        }
    }

    func moveStatus(_ metric: StatusMetric, by offset: Int) {
        guard let index = statusOrder.firstIndex(of: metric), statusOrder.indices.contains(index + offset) else { return }
        statusOrder.swapAt(index, index + offset)
    }

    func resetMenuAppearance() {
        statusMode = .standard
        statusOrder = [.cpu, .memory]
        colorStatus = false
        menuSize = .standard
        menuRange = .minute
        menuRanking = .cpu
    }

    func setVisible(_ page: DashboardSection, visible: Bool) {
        if visible { hidden.remove(page) } else { hidden.insert(page) }
        if !visible && section == page { section = .overview }
    }

    func moveCard(_ card: DashboardSection, by delta: Int) {
        guard let index = cardOrder.firstIndex(of: card), cardOrder.indices.contains(index + delta) else { return }
        cardOrder.swapAt(index, index + delta)
    }

    func resetLayout() {
        hidden = []
        hiddenCards = []
        collapsed = []
        cardOrder = DashboardSection.overviewCards
        historyMetric = .cpu
        historyRange = .fiveMinutes
        appearance = .system
        liveRange = 60
        sidebar = .expanded
        density = .compact
    }

    func refreshLoginStatus() { loginStatus = SMAppService.mainApp.status }

    func setLoginEnabled(_ enabled: Bool) {
        let service = SMAppService.mainApp
        loginError = nil
        do {
            if enabled {
                if service.status == .notRegistered || service.status == .notFound { try service.register() }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            loginError = error.localizedDescription
        }
        refreshLoginStatus()
    }
}

enum MenuDashboardSize: String, CaseIterable, Identifiable {
    case compact, standard, wide
    var id: Self { self }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .compact: lang("紧凑", "Compact")
        case .standard: lang("标准", "Standard")
        case .wide: lang("宽屏", "Wide")
        }
    }

    func contentSize(visible: CGRect, anchor: CGRect) -> CGSize {
        let ideal: (CGFloat, CGFloat) = switch self {
        case .compact: (520, 680)
        case .standard: (680, 825)
        case .wide: (820, 920)
        }
        let below = max(0, min(visible.maxY, anchor.minY) - visible.minY)
        let above = max(0, visible.maxY - max(visible.minY, anchor.maxY))
        let available = max(below, above)
        return CGSize(width: max(1, min(ideal.0, visible.width - 28)),
                      height: max(1, min(ideal.1, min(available, visible.height) - 22)))
    }
}

enum MenuTrendRange: Int, CaseIterable, Identifiable {
    case minute = 60, fiveMinutes = 300, hour = 3600
    var id: Self { self }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .minute: lang("60 秒", "60 s")
        case .fiveMinutes: lang("5 分钟", "5 min")
        case .hour: lang("1 小时", "1 h")
        }
    }
}

enum MenuRankingResource: String, CaseIterable, Identifiable {
    case cpu, memory
    var id: Self { self }

    func title(_ lang: AppLanguage) -> String {
        self == .cpu ? "CPU" : lang("内存", "Memory")
    }
}
