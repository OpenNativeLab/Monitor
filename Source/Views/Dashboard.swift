import SwiftUI

struct DashboardView: View {
    let monitor: Monitor
    @ObservedObject var preferences: Preferences
    let device: DeviceInfo
    let history: HistoryViewModel
    let delivery: AlertDelivery
    let archive: MonitoringArchive
    let store: HistoryStore
    let resetWindow: () -> Void
    var openMini: () -> Void = {}
    @Environment(\.colorScheme) private var colorScheme

    private var palette: MonitorPalette { MonitorPalette(dark: colorScheme == .dark) }
    private var lang: AppLanguage { preferences.language }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if preferences.sidebar != .hidden {
                sidebar
                Divider()
            }
            VStack(spacing: 0) {
                toolbar
                Divider()
                if preferences.dashboardVisible {
                    ScrollView {
                        Group {
                            switch preferences.section {
                            case .overview:
                                OverviewPage(monitor: monitor, preferences: preferences, device: device, archive: archive)
                            case .devices:
                                DevicesPage(monitor: monitor)
                            case .energy:
                                EnergyPage(store: store, preferences: preferences)
                            case .diskAnalysis:
                                DiskAnalysisPage(monitor: monitor, store: store)
                            case .dataManagement:
                                HistoryManagementPage(store: store, preferences: preferences)
                            case .activity:
                                RunEventsPage(store: store)
                            case .about:
                                AboutPage(store: store)
                            case .history:
                                HistoryPage(preferences: preferences, model: history)
                            case .settings:
                                SettingsPage(preferences: preferences, delivery: delivery, monitor: monitor, store: store, resetWindow: resetWindow)
                            case .diagnostics:
                                DiagnosticsPage(archive: archive) { preferences.section = .events }
                            case .applications:
                                ApplicationResourcesPage(monitor: monitor, store: store)
                            case .events:
                                EventTimelinePage(store: store)
                            case .reports:
                                ReportPage(store: store)
                            default:
                                LiveDashboardPage(monitor: monitor, preferences: preferences, device: device)
                            }
                        }
                        .frame(maxWidth: 1340)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .id(preferences.section)
                }
            }
        }
        .background(palette.canvas)
        .environment(\.appLanguage, lang)
        .environment(\.locale, lang.locale)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                OpenNativeMark().foregroundStyle(palette.mint)
                if preferences.sidebar == .expanded {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("OpenNative Monitor").font(.system(size: 13, weight: .semibold))
                        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                            Text("v" + version).font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.horizontal, preferences.sidebar == .expanded ? 8 : 7)
            ScrollView { sidebarItems }
                .scrollIndicators(.hidden)
        }
        .padding(9)
        .padding(.top, 4)
        .frame(width: preferences.sidebar == .expanded ? 170 : 51)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(palette.card)
    }

    private var sidebarItems: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(DashboardSection.sidebarGroups.indices, id: \.self) { index in
                let pages = DashboardSection.sidebarGroups[index].filter { !preferences.hidden.contains($0) }
                if !pages.isEmpty {
                    if preferences.sidebar == .expanded {
                        Text(DashboardSection.sidebarTitle(index, lang))
                            .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.leading, 8).padding(.top, index > 0 ? 9 : 1)
                            .padding(.bottom, 3)
                            .accessibilityAddTraits(.isHeader)
                    } else if index > 0 {
                        Divider().padding(.vertical, 4)
                    }
                    ForEach(pages) { page in sidebarButton(page) }
                }
            }
        }
    }

    private func sidebarButton(_ page: DashboardSection) -> some View {
        let selected = page == preferences.section.destination
        let expanded = preferences.sidebar == .expanded
        return Button { preferences.section = page } label: {
            HStack(spacing: 7) {
                Image(systemName: page.icon).frame(width: 15)
                if expanded { Text(page.title(lang)).lineLimit(1) }
            }
            .font(.system(size: 12, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? palette.mint : Color.primary.opacity(0.88))
            .frame(maxWidth: .infinity, alignment: expanded ? .leading : .center)
            .frame(height: 27)
            .padding(.horizontal, expanded ? 8 : 0)
            .background(selected ? palette.mint.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(page.title(lang))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .help(page.title(lang))
    }

    private var sidebarMenu: some View {
        Menu {
            ForEach(SidebarMode.allCases) { mode in
                Button { preferences.sidebar = mode } label: {
                    if preferences.sidebar == mode { Label(mode.title(lang), systemImage: "checkmark") }
                    else { Text(mode.title(lang)) }
                }
            }
            if preferences.sidebar == .hidden {
                ForEach(DashboardSection.sidebarGroups.indices, id: \.self) { index in
                    Section(DashboardSection.sidebarTitle(index, lang)) {
                        ForEach(DashboardSection.sidebarGroups[index].filter { !preferences.hidden.contains($0) }) { page in
                            Button { preferences.section = page } label: { Label(page.title(lang), systemImage: page.icon) }
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "sidebar.left").frame(width: 20)
        }
        .fixedSize()
        .accessibilityLabel(lang("侧栏与导航", "Sidebar & navigation"))
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            sidebarMenu
            Label(preferences.section.title(lang), systemImage: preferences.section.icon)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 3)
            if preferences.section.liveChart || preferences.section == .overview {
                Picker(lang("实时曲线范围", "Live chart range"), selection: $preferences.liveRange) {
                    Text(lang("\(30) 秒", "\(30) s")).tag(30)
                    Text(lang("\(60) 秒", "\(60) s")).tag(60)
                    Text(lang("5 分钟", "5 min")).tag(300)
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(lang("实时曲线范围", "Live chart range"))
            }
            Button(action: openMini) { Image(systemName: "macwindow") }
                .help(lang("打开迷你监控", "Open mini monitor"))
                .accessibilityLabel(lang("打开迷你监控", "Open mini monitor"))
            MonitorControls(monitor: monitor)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .background(palette.card)
    }
}

private struct MonitorControls: View {
    let monitor: Monitor
    @State private var paused = false
    @Environment(\.appLanguage) private var lang

    var body: some View {
        Button {
            monitor.toggle()
        } label: {
            Label(paused ? lang("恢复监控", "Resume") : lang("暂停监控", "Pause"),
                  systemImage: paused ? "play.fill" : "pause.fill")
        }
        .buttonStyle(.bordered)
        .onReceive(monitor.$state.map(\.isPaused).removeDuplicates()) { paused = $0 }
    }
}

private struct LiveDashboardPage: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var preferences: Preferences
    let device: DeviceInfo

    var body: some View {
        DashboardContent(state: monitor.state, device: device, section: preferences.section,
                         liveRange: preferences.liveRange, sampleCadence: preferences.interval)
    }
}

struct DashboardContent: View {
    let state: MonitorState
    let device: DeviceInfo
    let section: DashboardSection
    let liveRange: Int
    let sampleCadence: Int
    @State private var selectedCore = 0
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appLanguage) private var lang

    private var palette: MonitorPalette { MonitorPalette(dark: colorScheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArchiveTitle(section.title(lang))
            switch section {
            case .cpu: cpuCard
            case .gpu: gpuCard
            case .memory: memoryCard
            case .storage: diskCard
            case .network: networkCard
            case .sensors, .power: hardwareCard
            default: EmptyView()
            }
        }
        .padding(21)
    }

    private var cpuCard: some View {
        card(.cpu, "CPU", icon: "cpu", tint: palette.blue, value: state.cpu.map { MetricFormat.percent($0, language: lang) }) {
            chart([percentSeries("CPU", palette.blue, \.cpu)], ceiling: 100, precision: precisePercent)
            if let cores = state.cores {
                ForEach(CoreKind.allCases, id: \.self) { kind in
                    let matching = cores.indices.filter { (device.cores[$0] ?? .unknown) == kind }
                    if !matching.isEmpty {
                        Text(lang.core(kind))
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 65), spacing: 6)], spacing: 6) {
                            ForEach(matching, id: \.self) { index in
                                let usage = cores[index]
                                let tint = kind == .performance ? palette.blue : palette.mint
                                Button { selectedCore = index } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(lang("核心 \(index)", "Core \(index)")).font(.caption2).foregroundStyle(.secondary)
                                        Text(usage.map { MetricFormat.percent($0, language: lang) } ?? "—")
                                            .font(.caption.weight(.semibold).monospacedDigit())
                                        if let usage {
                                            GaugeBar(fraction: usage, tint: tint, track: palette.border, height: 3)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                    .padding(7)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(selectedCore == index ? tint.opacity(0.18) : palette.canvas,
                                                in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selectedCore == index ? [.isSelected] : [])
                            }
                        }
                    }
                }
            } else {
                MetricRow(lang("每核心使用率", "Per-core usage"), nil)
            }
            if let count = state.cores?.count ?? chartHistory.compactMap({ $0.cores?.count }).last, count > 0 {
                let core = min(selectedCore, count - 1)
                HStack {
                    Text(lang("独立核心曲线", "Per-core history")).font(.caption.weight(.semibold))
                    Spacer()
                    Picker(lang("逻辑核心", "Logical core"), selection: $selectedCore) {
                        ForEach(0..<count, id: \.self) { index in Text(lang("核心 \(index)", "Core \(index)")).tag(index) }
                    }.labelsHidden().fixedSize()
                }
                CoreHistoryPlot(history: chartHistory, core: core, range: liveRange, cadence: sampleCadence)
                    .equatable()
                note(lang("逐核心曲线只记录 CPU 等详细采样页面所观测的时段。",
                          "Core history includes observations made while detailed sampling was active."))
            }
            reading(.cpuTemp)
            reading(.eClock)
            reading(.pClock)
            reading(.cpuPower)
        }
    }

    private var gpuCard: some View {
        card(.gpu, "GPU", icon: "square.stack.3d.up", tint: palette.violet, value: state.gpu.map { MetricFormat.percent($0, language: lang) }) {
            chart([percentSeries("GPU", palette.violet, \.gpu, fresh: \.freshGPU, gap: 12)], ceiling: 100, precision: precisePercent)
            reading(.gpuTemp)
            reading(.gClock)
            reading(.gpuPower)
            note(lang("GPU 使用率来自驱动统计。频率为活动状态驻留时间加权值。",
                      "GPU usage comes from driver counters. Clock speed is weighted by active-state residency."))
        }
    }

    private var memoryCard: some View {
        card(.memory, lang("内存", "Memory"), icon: "memorychip", tint: palette.mint, value: state.memory.map { MetricFormat.percent($0.fraction, language: lang) }) {
            chart([percentSeries(lang("内存", "Memory"), palette.mint, \.memory)], ceiling: 100, precision: precisePercent)
            if let memory = state.memory {
                memoryComposition(memory)
            }
            MetricRow(lang("已用 / 物理内存", "Used / physical"), state.memory.map { "\(MetricFormat.memory($0.used, language: lang)) / \(MetricFormat.memory($0.total, language: lang))" })
            MetricRow(lang("应用内存", "App memory"), state.memory.map { MetricFormat.memory($0.application, language: lang) })
            MetricRow(lang("联动内存", "Wired memory"), state.memory.map { MetricFormat.memory($0.wired, language: lang) })
            MetricRow(lang("压缩内存", "Compressed memory"), state.memory.map { MetricFormat.memory($0.compressed, language: lang) })
            MetricRow(lang("其他系统占用", "Other system use"), state.memory.map { MetricFormat.memory($0.otherUsed, language: lang) })
            MetricRow(lang("缓存文件", "Cached files"), state.memory.map { MetricFormat.memory($0.cached, language: lang) })
            MetricRow(lang("交换内存", "Swap"), state.memory?.swap.map { MetricFormat.memory($0, language: lang) })
            MetricRow(lang("内存压力", "Memory pressure"), state.memory?.pressure.map(lang.pressure))
            note(lang("已用为扣除空闲页和可回收缓存后的估算。压力由 macOS 内核报告。", "Used memory excludes free pages and reclaimable cache. Pressure is reported by macOS."))
        }
    }

    private func memoryComposition(_ memory: MemoryUsage) -> some View {
        let segments: [(String, UInt64, Color)] = [
            (lang("应用", "Apps"), memory.application, palette.mint),
            (lang("联动", "Wired"), memory.wired, palette.blue),
            (lang("压缩", "Compressed"), memory.compressed, palette.violet),
            (lang("其他占用", "Other use"), memory.otherUsed, palette.amber),
            (lang("其余", "Remaining"), memory.total - memory.used, palette.border)
        ]
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    ForEach(segments, id: \.0) { segment in
                        Rectangle().fill(segment.2)
                            .frame(width: geometry.size.width * Double(segment.1) / Double(memory.total))
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 50), alignment: .leading)], spacing: 7) {
                ForEach(segments, id: \.0) { segment in
                    legend(segment.0, color: segment.2)
                }
            }
        }
    }

    private var diskCard: some View {
        card(.storage, lang("磁盘", "Storage"), icon: "internaldrive", tint: palette.amber, value: state.disk.map { MetricFormat.percent($0.fraction, language: lang) }) {
            if let disk = state.disk {
                GaugeBar(fraction: disk.fraction, tint: palette.amber, track: palette.border, height: 7)
                    .accessibilityHidden(true)
            }
            MetricRow(lang("启动盘容量", "Startup disk capacity"), state.disk.map { MetricFormat.bytes($0.total, language: lang) })
            MetricRow(lang("已用", "Used"), state.disk.map { MetricFormat.bytes($0.used, language: lang) })
            MetricRow(lang("可用", "Available"), state.disk.map { MetricFormat.bytes($0.available, language: lang) })
            note(lang("启动盘已用按总容量减可用空间计算。APFS 容器内的卷共享容量。", "Used is capacity less available space. APFS volumes share container capacity."))
            Divider()
            MetricRow(lang("读取", "Read"), state.diskIO.map { MetricFormat.speed($0.incoming, language: lang) })
            MetricRow(lang("写入", "Write"), state.diskIO.map { MetricFormat.speed($0.outgoing, language: lang) })
            chart([
                liveSeries(lang("读取", "Read"), palette.blue, fresh: \.freshDisk, gap: 12) { $0.diskIO?.incoming },
                liveSeries(lang("写入", "Write"), palette.amber, fresh: \.freshDisk, gap: 12) { $0.diskIO?.outgoing }
            ], format: { MetricFormat.speed($0, language: lang) }, precision: preciseRate)
            note(lang("读写为本机可读取计数的块设备合计。", "I/O totals cover block devices with readable counters."))
            reading(.ssdTemp)
            reading(.smartWarnings)
            note(lang("无警告表示设备未上报 NVMe 临界警告。完整健康评估还需检查磨损和介质错误等数据。",
                      "No warnings means the device reported no NVMe critical warnings. A full assessment also needs wear and media-error data."))
            Divider()
            Text(lang("外接存储", "External storage")).font(.system(size: 12, weight: .semibold))
            if let volumes = state.externalVolumes {
                if volumes.isEmpty { note(lang("未检测到已挂载的本地外接卷", "No mounted local external volumes")) }
                ForEach(volumes) { volume in
                    MetricRow(volume.name, volume.space.map {
                        lang("\(MetricFormat.bytes($0.available, language: lang)) 可用 / \(MetricFormat.bytes($0.total, language: lang))",
                             "\(MetricFormat.bytes($0.available, language: lang)) free / \(MetricFormat.bytes($0.total, language: lang))")
                    })
                }
            } else {
                note(lang.unavailable)
            }
        }
    }

    private var networkCard: some View {
        card(.network, lang("网络", "Network"), icon: "network", tint: palette.blue) {
            HStack {
                legend(lang("下载", "Download"), color: palette.blue)
                Text(state.network.map { MetricFormat.speed($0.incoming, language: lang) } ?? lang.unavailable)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                Spacer()
                legend(lang("上传", "Upload"), color: palette.mint)
                Text(state.network.map { MetricFormat.speed($0.outgoing, language: lang) } ?? lang.unavailable)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
            }
            chart([
                liveSeries(lang("下载", "Download"), palette.blue) { $0.network?.incoming },
                liveSeries(lang("上传", "Upload"), palette.mint) { $0.network?.outgoing }
            ], format: { MetricFormat.speed($0, language: lang) }, precision: preciseRate)
            MetricRow(lang("本次累计下载", "Session download"), state.sessionNetwork.map { MetricFormat.bytes($0.received, language: lang) })
            MetricRow(lang("本次累计上传", "Session upload"), state.sessionNetwork.map { MetricFormat.bytes($0.sent, language: lang) })
            MetricRow(lang("当前连接方式", "Connection type"), state.connection?.title(lang))
            MetricRow(lang("默认接口（IPv4 优先）", "Default interface (IPv4 first)"), state.connection?.interface)
            MetricRow(lang("局域网 IP", "Local IP addresses"),
                      state.connection.flatMap { $0.addresses.isEmpty ? nil : $0.addresses.joined(separator: "\n") })
            MetricRow(lang("计入接口", "Included interfaces"), state.interfaces.map { $0.isEmpty ? lang("无活动接口", "No active interfaces") : $0.joined(separator: " · ") })
            note(lang("统计 Wi-Fi、有线及蜂窝接口。VPN 隧道、桥接和回环接口排除。", "Wi-Fi, Ethernet and cellular interfaces. VPN tunnels, bridges and loopback are excluded."))
        }
    }

    private func reading(_ metric: HistoryMetric) -> some View {
        MetricRow(metric.title(lang), metric.display(metric.value(from: state), lang))
    }

    private var hardwareCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if section == .sensors {
                ArchivePanel(lang("温度", "Temperature")) {
                    chart([
                        hardwareSeries("CPU", palette.amber, \.cpuTemperature),
                        hardwareSeries("GPU", palette.violet, \.gpuTemperature),
                        liveSeries("SSD", palette.mint, fresh: \.freshSSD, gap: 75) { $0.ssdTemperature }
                    ], ceiling: 100, format: { HistoryMetric.cpuTemp.display($0, lang) })
                    reading(.cpuTemp)
                    reading(.gpuTemp)
                    reading(.ssdTemp)
                    reading(.thermal)
                    note(lang("CPU 温度为当前可读、已确认传感器的算术平均。SMC 键无逻辑核心编号。",
                              "CPU temperature is the arithmetic mean of readable, verified sensors. SMC keys have no logical-core assignment."))
                    DisclosureGroup(lang("逐传感器读数", "Sensor readings")) {
                        if state.hardware.cpuSensors.isEmpty && state.hardware.gpuSensors.isEmpty {
                            Text(lang.unavailable).foregroundStyle(.secondary)
                        }
                        ForEach(state.hardware.cpuSensors) { sensor in
                            MetricRow("\(lang.core(sensor.tier)) · \(sensor.id)", HistoryMetric.cpuTemp.display(sensor.celsius, lang))
                        }
                        ForEach(state.hardware.gpuSensors) { sensor in
                            MetricRow("GPU · \(sensor.id)", HistoryMetric.gpuTemp.display(sensor.celsius, lang))
                        }
                    }
                }
                ArchivePanel(lang("风扇转速", "Fan speed")) {
                    if state.hardware.fanCount == 0 {
                        Text(lang("此设备报告 0 个风扇", "Device reports zero fans")).foregroundStyle(.secondary)
                    } else {
                        chart([hardwareSeries(lang("最高当前转速", "Highest current speed"), palette.blue, \.fan)],
                              format: { HistoryMetric.fan.display($0, lang) }, height: 94)
                        if state.hardware.fans.isEmpty { reading(.fan) }
                        ForEach(state.hardware.fans) { fan in
                            MetricRow(lang("风扇 \(fan.id + 1) · 当前 / 最高", "Fan \(fan.id + 1) · current / max"),
                                      HistoryMetric.fan.display(fan.rpm, lang) + " / " + HistoryMetric.fan.display(fan.maximum, lang))
                        }
                    }
                }
            }
            ArchivePanel(lang("功耗", "Power")) {
                chart([
                    hardwareSeries("CPU", palette.blue, \.cpuWatts),
                    hardwareSeries("GPU", palette.violet, \.gpuWatts),
                    hardwareSeries("ANE", palette.amber, \.aneWatts),
                    hardwareSeries(lang("芯片", "Chip"), palette.mint, \.chipWatts),
                    hardwareSeries(lang("整机", "System"), .primary, \.systemWatts)
                ], format: { HistoryMetric.systemPower.display($0, lang) })
                ForEach([HistoryMetric.cpuPower, .gpuPower, .anePower, .systemPower]) { reading($0) }
                MetricRow(HistoryMetric.chipPower.title(lang), state.hardware.packageDisplay(lang, paused: state.isPaused))
                if let time = state.hardware.measurementDate {
                    MetricRow(state.isPaused ? lang("冻结样本 · 过期", "Frozen sample · stale") : lang("传感器采样时间", "Sensor sample time"),
                              lang.date(time, time: .standard))
                }
            }
            ArchivePanel(lang("频率与读数来源", "Clocks and measurement sources")) {
                reading(.eClock)
                reading(.pClock)
                reading(.gClock)
                reading(.smartWarnings)
                DisclosureGroup(lang("来源", "Sources")) {
                    MetricRow(lang("温度与风扇", "Temperatures and fans"), "AppleSMC")
                    MetricRow(lang("CPU 核心簇与 GPU 频率", "Cluster and GPU clocks"), "IOReport · IOKit")
                    MetricRow(lang("CPU、GPU、ANE 与芯片功耗", "CPU, GPU, ANE and package power"), "CLPC")
                    MetricRow(lang("整机功耗", "System power"), "AppleSMC · PSTR")
                    MetricRow(lang("内置 SSD 温度与警告位", "Internal SSD temperature and warning bits"), "NVMe SMART")
                    MetricRow(lang("系统热状态", "System thermal state"), "ProcessInfo")
                }
            }
        }
    }

    private func card<Content: View>(_ page: DashboardSection, _ title: String, icon: String, tint: Color, value: String? = nil,
                                     @ViewBuilder content: () -> Content) -> some View {
        ArchivePanel("") {
            HStack {
                Label(title, systemImage: icon).foregroundStyle(tint).font(.headline)
                Spacer()
                Text(value ?? "—").font(.system(size: 23, weight: .semibold).monospacedDigit())
            }
            content()
        }
    }

    private var chartHistory: ArraySlice<MetricPoint> {
        let cutoff = (state.time ?? 0) - Double(liveRange)
        return state.history.drop(while: { $0.time < cutoff })
    }

    private func liveSeries(_ name: String, _ color: Color, fresh: KeyPath<MetricPoint, Bool>? = nil,
                            gap: TimeInterval? = nil, value: (MetricPoint) -> Double?) -> PlotSeries {
        let samples = chartHistory.compactMap { sample -> PlotReading? in
            if let fresh, !sample[keyPath: fresh] { return nil }
            return PlotReading(date: sample.date, value: value(sample), segment: sample.segment)
        }
        return PlotSeries(id: name, color: color, points: samples, maximumGap: gap ?? Double(sampleCadence) * 2 + 0.25)
    }

    private func percentSeries(_ name: String, _ color: Color, _ key: KeyPath<MetricPoint, Double?>,
                               fresh: KeyPath<MetricPoint, Bool>? = nil, gap: TimeInterval? = nil) -> PlotSeries {
        liveSeries(name, color, fresh: fresh, gap: gap) { $0[keyPath: key].map { $0 * 100 } }
    }

    private func hardwareSeries(_ name: String, _ color: Color, _ key: KeyPath<MetricPoint, Double?>) -> PlotSeries {
        liveSeries(name, color, fresh: \.freshHardware, gap: 16) { $0[keyPath: key] }
    }

    private func chart(_ series: [PlotSeries], ceiling: Double? = nil,
                       format: @escaping (Double) -> String = { MetricFormat.percent($0 / 100) },
                       precision: ((Double) -> String)? = nil,
                       height: CGFloat = 130) -> some View {
        MetricPlot(series: series, end: chartHistory.last?.date ?? .now, duration: Double(liveRange),
                   ceiling: ceiling, height: height, precision: precision, format: format)
    }

    private func precisePercent(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2))) + " %"
    }

    private func preciseRate(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2))) + " B/s"
    }

    private func legend(_ title: String, color: Color) -> some View {
        Label { Text(title) } icon: { Circle().fill(color).frame(width: 6, height: 6) }
            .font(.system(size: 10)).foregroundStyle(.secondary)
    }

    private func note(_ content: String) -> some View {
        Text(content).font(.system(size: 10)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }


}

private struct GaugeBar: View {
    let fraction: Double
    let tint: Color
    let track: Color
    let height: CGFloat

    var body: some View {
        GeometryReader { bounds in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(tint).frame(width: bounds.size.width * fraction)
            }
        }
        .frame(height: height)
    }
}


private struct CoreHistoryPlot: View, Equatable {
    let history: ArraySlice<MetricPoint>
    let core: Int
    let range: Int
    let cadence: Int
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appLanguage) private var lang

    private var frame: Double { ((history.last?.time ?? 0) / 2).rounded(.down) }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.core == rhs.core && lhs.range == rhs.range && lhs.cadence == rhs.cadence
            && lhs.frame == rhs.frame && lhs.history.last?.segment == rhs.history.last?.segment
    }

    var body: some View {
        let points = history.map { sample in
            let cores = sample.cores ?? []
            let value = cores.indices.contains(core) ? cores[core].map { $0 * 100 } : nil
            return PlotReading(date: sample.date, value: value, segment: sample.segment)
        }
        let color = MonitorPalette(dark: scheme == .dark).blue
        return MetricPlot(series: [PlotSeries(id: lang("核心 \(core)", "Core \(core)"),
                                               color: color, points: points, maximumGap: Double(cadence) * 2 + 0.25)],
                          end: history.last?.date ?? .now, duration: Double(range), ceiling: 100, height: 86,
                          precision: { $0.formatted(.number.precision(.fractionLength(2))) + " %" },
                          format: { MetricFormat.percent($0 / 100, language: lang) })
    }
}
