import SwiftUI
import ServiceManagement

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, appearance, menu, mini, sampling, history, alerts, devices, about
    var id: Self { self }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .general: lang("通用", "General")
        case .appearance: lang("外观与布局", "Appearance & layout")
        case .menu: lang("菜单栏", "Menu bar")
        case .mini: lang("迷你监控", "Mini monitor")
        case .sampling: lang("采样与性能", "Sampling & performance")
        case .history: lang("历史数据", "History data")
        case .alerts: lang("异常通知", "Notifications")
        case .devices: lang("设备与传感器", "Devices & sensors")
        case .about: lang("关于软件", "About")
        }
    }
}

struct SettingsPage: View {
    @ObservedObject var preferences: Preferences
    @ObservedObject var delivery: AlertDelivery
    let monitor: Monitor
    let store: HistoryStore
    var resetWindow: () -> Void = {}
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    @State var category = SettingsCategory.general
    @State private var diagnostic = DiagnosticKind.cpu
    @State private var footprint: UInt64?

    private var palette: MonitorPalette { MonitorPalette(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 9) {
                OpenNativeAppIcon(size: 34)
                ArchiveTitle(lang("设置", "Settings"))
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    categoryList.frame(width: 158)
                    content.frame(maxWidth: 660, alignment: .topLeading)
                }
                .frame(minWidth: 615, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 12) {
                    Picker(lang("分类", "Category"), selection: $category) {
                        ForEach(SettingsCategory.allCases) { Text($0.title(lang)).tag($0) }
                    }.fixedSize()
                    content
                }
            }
            .frame(maxWidth: 850, alignment: .topLeading)
        }
        .padding(21)
        .onAppear {
            preferences.refreshLoginStatus()
            delivery.refresh()
        }
        .task(id: category) {
            if category == .about || category == .history { footprint = await store.allocatedBytes() }
        }
    }

    private var categoryList: some View {
        VStack(spacing: 3) {
            ForEach(SettingsCategory.allCases) { value in
                Button { category = value } label: {
                    Text(value.title(lang)).lineLimit(2)
                        .font(.system(size: 12, weight: category == value ? .semibold : .regular))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(category == value ? palette.mint.opacity(0.16) : .clear,
                                    in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(category == value ? [.isSelected] : [])
            }
        }
        .padding(6)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(palette.border) }
    }

    private var content: some View {
        group(category.title(lang)) {
            switch category {
            case .general: general
            case .appearance: appearance
            case .menu: menuSettings
            case .mini: miniSettings
            case .sampling: sampling
            case .history: history
            case .alerts: notificationSettings
            case .devices: deviceSettings
            case .about: storageInfo
            }
        }
    }

    @ViewBuilder private var general: some View {
        setting(lang("语言", "Language")) {
            Picker("", selection: $preferences.language) {
                ForEach(AppLanguage.allCases) { language in
                    Text(language == .system ? lang("跟随系统语言", "System language") : language.label).tag(language)
                }
            }.labelsHidden()
        }
        settingToggle(lang("登录时启动", "Launch at login"), isOn: Binding(
            get: { preferences.loginStatus == .enabled || preferences.loginStatus == .requiresApproval },
            set: preferences.setLoginEnabled
        ))
        if preferences.loginStatus == .requiresApproval {
            Button(lang("在系统设置中批准登录项", "Approve in System Settings")) { SMAppService.openSystemSettingsLoginItems() }
        }
        if let error = preferences.loginError { Text(lang.operationError(error)).font(.caption).foregroundStyle(.red) }
        settingToggle(lang("记录常规应用启动和退出", "Log regular app launches and exits"), isOn: $preferences.logApplications)
        note(lang("运行记录只保留可识别的常规应用名称和本地事件时间。", "Activity keeps identifiable regular app names and local event timestamps."))
    }

    @ViewBuilder private var appearance: some View {
        setting(lang("看板外观", "Theme")) {
            Picker("", selection: $preferences.appearance) {
                ForEach(DashboardAppearance.allCases) { Text($0.title(lang)).tag($0) }
            }.labelsHidden()
        }
        setting(lang("侧栏模式", "Sidebar")) {
            Picker("", selection: $preferences.sidebar) {
                ForEach(SidebarMode.allCases) { Text($0.title(lang)).tag($0) }
            }.labelsHidden()
        }
        setting(lang("总览密度", "Overview density")) {
            Picker("", selection: $preferences.density) {
                ForEach(OverviewDensity.allCases) { Text($0.title(lang)).tag($0) }
            }.labelsHidden()
        }
        Divider()
        Text(lang("显示与排序", "Visible cards and order")).fontWeight(.medium)
        ForEach(Array(preferences.cardOrder.enumerated()), id: \.element) { index, page in
            setting(page.title(lang)) {
                HStack(spacing: 8) {
                    Toggle(lang("显示", "Show"), isOn: Binding(
                        get: { !preferences.hiddenCards.contains(page) },
                        set: { if $0 { preferences.hiddenCards.remove(page) } else { preferences.hiddenCards.insert(page) } }
                    ))
                    .labelsHidden()
                    .accessibilityLabel(page.title(lang))
                    Button { preferences.moveCard(page, by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(index == 0)
                        .accessibilityLabel(lang("上移", "Move up") + " " + page.title(lang))
                    Button { preferences.moveCard(page, by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(index == preferences.cardOrder.count - 1)
                        .accessibilityLabel(lang("下移", "Move down") + " " + page.title(lang))
                }
            }
        }
        Divider()
        Text(lang("侧栏模块", "Sidebar modules")).fontWeight(.medium)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), alignment: .leading)], spacing: 8) {
            ForEach(DashboardSection.customizable) { page in
                Toggle(page.title(lang), isOn: Binding(get: { !preferences.hidden.contains(page) },
                                                       set: { preferences.setVisible(page, visible: $0) }))
            }
        }
        Button(lang("恢复默认布局与窗口大小", "Restore default layout and window size")) {
            preferences.resetLayout()
            resetWindow()
        }
    }

    @ViewBuilder private var menuSettings: some View {
        setting(lang("菜单栏模式", "Menu bar mode")) {
            Picker("", selection: $preferences.statusMode) {
                ForEach(StatusMode.allCases) { Text($0.title(lang)).tag($0) }
            }.labelsHidden()
        }
        setting(lang("监控弹窗尺寸", "Popover size")) {
            Picker("", selection: $preferences.menuSize) {
                ForEach(MenuDashboardSize.allCases) { Text($0.title(lang)).tag($0) }
            }.labelsHidden()
        }
        settingToggle(lang("菜单栏按指标着色", "Color menu bar values"), isOn: $preferences.colorStatus)
        Divider()
        Text(lang("自定义菜单栏指标", "Custom menu bar metrics")).fontWeight(.medium)
        note(lang("最多四项，顺序优先于后续指标。", "Choose up to four. Earlier metrics take priority when space is limited."))
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 178), alignment: .leading)], spacing: 8) {
            ForEach(StatusMetric.allCases) { metric in
                Toggle(metric.title(lang), isOn: Binding(get: { preferences.statusMetrics.contains(metric) },
                                                         set: { preferences.set(metric, visible: $0) }))
                    .disabled(!preferences.statusMetrics.contains(metric) && preferences.statusMetrics.count == 4)
            }
        }
        ForEach(Array(preferences.statusOrder.enumerated()), id: \.element) { index, metric in
            setting(metric.title(lang)) {
                HStack(spacing: 8) {
                    Button { preferences.moveStatus(metric, by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(index == 0)
                        .accessibilityLabel(lang("上移", "Move up") + " " + metric.title(lang))
                    Button { preferences.moveStatus(metric, by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(index == preferences.statusOrder.count - 1)
                        .accessibilityLabel(lang("下移", "Move down") + " " + metric.title(lang))
                }
            }
        }
        Button(lang("恢复默认菜单栏", "Restore menu defaults")) { preferences.resetMenuAppearance() }
    }

    @ViewBuilder private var miniSettings: some View {
        setting(lang("布局", "Layout")) {
            Picker("", selection: $preferences.mini.layout) {
                ForEach(MiniLayout.allCases) { Text($0.title(lang)).tag($0) }
            }.labelsHidden()
        }
        settingToggle(lang("窗口置顶", "Always on top"), isOn: $preferences.mini.floats)
        settingToggle(lang("显示实时走势", "Show live trend"), isOn: Binding(
            get: { preferences.mini.trend }, set: { preferences.mini.showsTrend = $0 }
        ))
        setting(lang("不透明度", "Opacity")) {
            HStack(spacing: 7) {
                Slider(value: $preferences.mini.opacity, in: 0.4...1).frame(width: 125)
                Text(MetricFormat.percent(preferences.mini.alpha, language: lang)).font(.caption.monospacedDigit())
                    .frame(width: 42, alignment: .trailing)
            }
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 175), alignment: .leading)], spacing: 8) {
            ForEach(MiniConfiguration.availableMetrics) { metric in
                Toggle(metric.title(lang), isOn: Binding(get: { preferences.mini.metrics.contains(metric) },
                                                         set: { preferences.mini.set(metric, enabled: $0) }))
                    .disabled(preferences.mini.metrics == [metric])
            }
        }
        MiniSettingsPreview(monitor: monitor, configuration: preferences.mini)
        Button(lang("恢复迷你监控默认值", "Restore mini defaults")) { preferences.mini = MiniConfiguration() }
    }

    @ViewBuilder private var sampling: some View {
        setting(lang("刷新间隔", "Refresh interval")) {
            Picker("", selection: $preferences.interval) {
                ForEach([1, 2, 5], id: \.self) { Text(lang("\($0) 秒", "\($0) s")).tag($0) }
            }.labelsHidden()
        }
        note(lang("系统统计由一个采集服务更新。进程约每 15 秒采集一次。设备页可见时约每 45 秒刷新，显示器配置变化会触发刷新。",
                  "One service samples the system. Processes refresh about every 15 s. The Devices page refreshes about every 45 s and on display changes."))
        Button(lang("恢复默认采样间隔", "Restore default interval")) { preferences.interval = 1 }
    }

    @ViewBuilder private var history: some View {
        setting(lang("保留时间", "Retention")) {
            Picker("", selection: $preferences.retention) {
                ForEach([1, 7, 30], id: \.self) { Text(lang("\($0) 天", "\($0) d")).tag($0) }
            }.labelsHidden()
        }
        note(lang("清理时使用所选天数。7 天图表会标明保留期以外的缺失观测。", "Cleanup uses the selected period. Seven-day charts show gaps outside retention."))
        MetricRow(lang("数据库占用", "Database footprint"), footprint.map { MetricFormat.bytes($0, language: lang) })
        Divider()
        setting(lang("电价 / kWh（0 表示关闭）", "Price / kWh (0 disables)")) {
            TextField("", value: $preferences.energyPrice, format: .number.precision(.fractionLength(0...5)))
                .accessibilityLabel(lang("电价", "Price")).frame(width: 95)
        }
        setting(lang("货币代码", "Currency code")) {
            TextField("USD", text: $preferences.currency).frame(width: 66)
        }
        Button(lang("关闭电费估算", "Disable cost estimate")) { preferences.energyPrice = 0; preferences.currency = "USD" }
    }

    @ViewBuilder private var deviceSettings: some View {
        settingToggle(lang("读取外接 NVMe SMART", "Read external NVMe SMART"), isOn: $preferences.externalHealth)
        note(lang("设备页读取可识别的接口、分辨率、电池与存储信息，使用有限字段。温度、整机功耗及封装功耗来自独立来源。",
                  "The Devices page reads selected display, interface, battery and storage fields. System and package power use independent sensors."))
        Button(lang("恢复设备默认值", "Restore device defaults")) { preferences.externalHealth = true }
    }

    @ViewBuilder private var notificationSettings: some View {
        settingToggle(lang("启用异常通知", "Enable alert notifications"), isOn: $preferences.alerts.enabled)
        note(authorizationTitle)
        HStack {
            if delivery.authorization == .notDetermined {
                Button(lang("请求通知权限", "Request permission"), action: { delivery.request(lang) })
            }
            Button(lang("测试通知", "Test notification")) { delivery.test(lang) }
        }
        if let error = delivery.error { note(error) }
        ForEach(AlertKind.allCases) { kind in ruleEditor(kind) }
        Button(lang("恢复默认通知规则", "Restore default rules")) { preferences.alerts = AlertConfiguration() }
        Divider()
        Text(lang("系统诊断规则", "System diagnostic rules")).font(.headline)
        setting(lang("诊断指标", "Metric")) {
            Picker("", selection: $diagnostic) {
                ForEach(DiagnosticKind.allCases) { Text($0.title(lang)).tag($0) }
            }.labelsHidden()
        }
        diagnosticEditor(diagnostic)
        Button(lang("恢复默认诊断规则", "Restore default diagnostic rules")) { preferences.diagnosticRules = DiagnosticConfiguration() }
    }

    @ViewBuilder private func diagnosticEditor(_ kind: DiagnosticKind) -> some View {
        let rule = Binding(get: { preferences.diagnosticRules[kind] }, set: { preferences.diagnosticRules[kind] = $0 })
        settingToggle(lang("启用此诊断", "Enable this diagnostic"), isOn: rule.enabled)
        numberField(lang("注意阈值", "Attention threshold"), rule.warning, unit: kind.unit)
        numberField(lang("严重阈值", "Severe threshold"), rule.severe, unit: kind.unit)
        numberField(lang("注意持续时间", "Attention duration"), rule.hold, unit: "s")
        numberField(lang("严重持续时间", "Severe duration"), rule.severeHold, unit: "s")
        settingToggle(lang("确认后发送通知", "Notify after confirmation"), isOn: rule.notify)
        if rule.wrappedValue.notify { numberField(lang("通知冷却时间", "Notification cooldown"), rule.cooldown, unit: "s") }
        let thresholds = rule.wrappedValue
        if kind.rule.below ? thresholds.severe > thresholds.warning : thresholds.severe < thresholds.warning {
            note(lang("阈值顺序不正确，当前使用默认值。", "Invalid threshold ordering uses the default rule."))
        }
        note(lang("启用确认通知后，同指标使用诊断规则通知。触发证据保存在异常事件页。",
                  "When enabled, confirmed diagnostics send the notification for that metric. Evidence is kept in Events."))
    }

    @ViewBuilder private var storageInfo: some View {
        MetricRow(lang("版本", "Version"), Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        MetricRow(lang("构建号", "Build"), Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        Text(Bundle.main.bundleURL.path).font(.caption.monospaced()).textSelection(.enabled)
        MetricRow(lang("数据库占用", "Database footprint"), footprint.map { MetricFormat.bytes($0, language: lang) })
        Text(store.url.path).font(.caption.monospaced()).textSelection(.enabled)
    }

    private func setting<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 7) {
            Text(title).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            control().fixedSize(horizontal: true, vertical: false)
        }
    }

    private func settingToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        setting(title) { Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).accessibilityLabel(title) }
    }

    private func note(_ title: String) -> some View {
        Text(title).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var authorizationTitle: String {
        switch delivery.authorization {
        case .authorized, .provisional: lang("通知已授权", "Notifications allowed")
        case .denied: lang("通知已关闭，可在系统设置中重新开启", "Notifications are disabled in System Settings")
        case .notDetermined: lang("通知权限待授权", "Notification permission pending")
        @unknown default: lang.unavailable
        }
    }

    private func binding(_ kind: AlertKind) -> Binding<AlertRule> {
        Binding(get: { preferences.alerts[kind] }, set: { preferences.alerts[kind] = $0 })
    }

    private func ruleEditor(_ kind: AlertKind) -> some View {
        let rule = binding(kind)
        return VStack(alignment: .leading, spacing: 7) {
            Toggle(kind.metric.title(lang), isOn: rule.enabled).fontWeight(.medium)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 13) { threshold(kind, rule); timing(rule) }
                VStack(alignment: .leading, spacing: 8) { threshold(kind, rule); timing(rule) }
            }
            .disabled(!rule.wrappedValue.enabled)
        }
        .padding(10)
        .background(palette.canvas, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func threshold(_ kind: AlertKind, _ rule: Binding<AlertRule>) -> some View {
        if kind == .memoryPressure {
            Picker(lang("阈值", "Threshold"), selection: rule.threshold) {
                Text(lang("偏高", "Warning")).tag(2.0)
                Text(lang("严重", "Critical")).tag(4.0)
            }
            .fixedSize()
        } else if kind == .thermal {
            Picker(lang("阈值", "Threshold"), selection: rule.threshold) {
                Text(lang("偏高", "Fair")).tag(1.0)
                Text(lang("严重", "Serious")).tag(2.0)
                Text(lang("临界", "Critical")).tag(3.0)
            }
            .fixedSize()
        } else {
            numberField(lang("阈值", "Threshold"), rule.threshold, unit: kind.metric.unit)
        }
    }

    private func timing(_ rule: Binding<AlertRule>) -> some View {
        HStack(spacing: 12) {
            numberField(lang("持续", "Hold"), rule.duration, unit: "s")
            numberField(lang("冷却", "Cooldown"), rule.cooldown, unit: "s")
        }
    }

    private func numberField(_ title: String, _ value: Binding<Double>, unit: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, value: value, format: .number.precision(.fractionLength(0...1)))
                .labelsHidden()
                .font(.caption.monospacedDigit())
                .frame(width: 49)
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.border) }
    }
}

private struct MiniSettingsPreview: View {
    @ObservedObject var monitor: Monitor
    let configuration: MiniConfiguration
    @Environment(\.appLanguage) private var lang

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(lang("实时预览", "Live preview")).font(.caption.weight(.medium))
            MiniMonitorContent(state: monitor.state, configuration: configuration, openDashboard: {}).tiles
                .opacity(configuration.alpha)
        }
    }
}
