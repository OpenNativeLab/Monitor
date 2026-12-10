import SwiftUI

struct DevicesPage: View {
    let monitor: Monitor
    @Environment(\.appLanguage) private var lang
    @State private var snapshot: DeviceSnapshot?
    @State private var paused = false
    @State private var topology: APFSTopology?

    init(monitor: Monitor) {
        self.monitor = monitor
        _snapshot = State(initialValue: monitor.state.devices)
        _paused = State(initialValue: monitor.state.isPaused)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                ArchiveTitle(lang("设备", "Devices"))
                Spacer()
                Button {
                    monitor.refreshDevices()
                    Task { topology = await APFSInventory.shared.read(force: true) }
                } label: { Label(lang("刷新", "Refresh"), systemImage: "arrow.clockwise") }
                    .disabled(paused)
            }
            if let snapshot {
                Text(lang("上次读取", "Last read") + " " + lang.date(snapshot.date, time: .standard))
                    .font(.caption).foregroundStyle(.secondary)
                displays(snapshot.displays)
                if let battery = snapshot.battery { batteryPanel(battery) }
                peripherals(snapshot)
                storage(snapshot)
            } else {
                Text(paused ? lang("监控已暂停", "Monitoring paused") : lang("等待设备采样", "Waiting for device observations"))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(21)
        .task { topology = await APFSInventory.shared.read() }
        .onReceive(monitor.$state.removeDuplicates { $0.devices?.date == $1.devices?.date && $0.isPaused == $1.isPaused }) {
            snapshot = $0.devices
            paused = $0.isPaused
        }
    }

    private func displays(_ readings: [DisplayReading]) -> some View {
        ArchivePanel(lang("显示器", "Displays")) {
            if readings.isEmpty { Text(lang("暂未读取到显示器", "No readable displays")).foregroundStyle(.secondary) }
            ForEach(readings) { display in
                VStack(alignment: .leading, spacing: 6) {
                    Label(display.name ?? lang.unavailable, systemImage: "display").font(.headline)
                    MetricRow(lang("连接", "Connection"), display.builtIn ? lang("内置", "Built in") : lang("外接", "External"))
                    MetricRow(lang("品牌", "Vendor"), display.vendor)
                    MetricRow(lang("产品型号代码", "Model code"), display.model)
                    MetricRow(lang("当前像素分辨率", "Current pixel resolution"),
                              display.width.flatMap { width in display.height.map { "\(width) × \($0)" } })
                    MetricRow(lang("当前刷新率", "Current refresh rate"),
                              display.refresh.map { $0.formatted(.number.precision(.fractionLength(0...2))) + " Hz" })
                    MetricRow(lang("HDR / EDR", "HDR / EDR"), edr(display))
                }
                .padding(.vertical, 6)
            }
            if !readings.isEmpty {
                Text(lang("HDR 根据 macOS 报告的当前扩展动态范围与潜在能力显示。",
                          "HDR status reflects the current and potential extended dynamic range macOS reports."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func edr(_ display: DisplayReading) -> String? {
        guard let potential = display.potentialEDR, let current = display.currentEDR, potential >= 1, current >= 1 else { return nil }
        if current > 1.01 { return lang("当前提供扩展动态范围", "EDR currently available") }
        if potential > 1.01 { return lang("具备扩展范围，当前 1×", "EDR capable, currently 1×") }
        return lang("macOS 当前报告标准范围", "macOS reports standard range")
    }

    private func peripherals(_ data: DeviceSnapshot) -> some View {
        ArchivePanel(lang("外接设备", "Peripherals")) {
            bus("USB", readings: data.usb)
            Divider()
            bus("Thunderbolt", readings: data.thunderbolt)
        }
    }

    @ViewBuilder private func bus(_ title: String, readings: [PeripheralReading]?) -> some View {
        Text(title).fontWeight(.semibold)
        if let readings, !readings.isEmpty {
            ForEach(readings) { item in
                MetricRow(item.name ?? item.bus.rawValue,
                          [item.vendor, lang("已连接", "Connected")].compactMap { $0 }.joined(separator: " · "))
            }
        } else {
            Text(readings == nil ? lang.unavailable : lang("没有可识别的设备", "No identified devices"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func storage(_ data: DeviceSnapshot) -> some View {
        ArchivePanel(lang("外接存储", "External storage")) {
            if let disks = data.storage, !disks.isEmpty {
                ForEach(disks) { disk in
                    Text(disk.name).fontWeight(.semibold)
                    MetricRow(lang("磁盘容量", "Disk capacity"), disk.capacity.map { MetricFormat.bytes($0, language: lang) })
                    MetricRow(lang("接口", "Interconnect"), disk.bus)
                    let mapped = topology?.containers.filter { container in container.stores.contains { $0.physicalDisk == disk.id } }
                    MetricRow(lang("APFS 容器", "APFS containers"),
                              mapped.flatMap { $0.isEmpty ? nil : $0.map(\.id).joined(separator: ", ") } ?? lang("未知", "Unknown"))
                    if let smart = disk.smart {
                        MetricRow(lang("累计主机读取", "Lifetime host reads"), smart.bytesRead.map { MetricFormat.bytes($0, language: lang) })
                        MetricRow(lang("累计主机写入", "Lifetime host writes"), smart.bytesWritten.map { MetricFormat.bytes($0, language: lang) })
                        MetricRow(lang("可用备用空间", "Available spare"), smart.availableSpare.map { "\($0)%" })
                        MetricRow(lang("介质完整性错误", "Media integrity errors"), smart.mediaErrors?.formatted(.number.locale(lang.locale)))
                    }
                    MetricRow(lang("NVMe SMART 临界警告", "NVMe SMART critical warnings"),
                              disk.warningBits.map { HistoryMetric.smartWarnings.display(Double($0), lang) })
                    MetricRow(lang("SSD 温度", "SSD temperature"),
                              disk.temperature.map { HistoryMetric.ssdTemp.display($0, lang) })
                }
            } else {
                Text(data.storage == nil ? lang.unavailable : lang("未发现可识别的外接物理盘", "No identified external physical disks"))
                    .foregroundStyle(.secondary)
            }
            Divider()
            Text(lang("已挂载卷", "Mounted volumes")).fontWeight(.semibold)
            if let volumes = data.mounted, !volumes.isEmpty {
                ForEach(volumes) { volume in
                    MetricRow(volume.name, volume.capacity.map { cap in
                        let free = volume.available.map { MetricFormat.bytes($0, language: lang) } ?? lang.unavailable
                        return free + " / " + MetricFormat.bytes(cap, language: lang)
                    })
                }
            } else {
                Text(data.mounted == nil ? lang.unavailable : lang("没有已挂载的外接卷", "No mounted external volumes"))
                    .foregroundStyle(.secondary)
            }
            Text(lang("物理盘与卷分别列出。SMART 字段仅显示设备可读取的健康日志。",
                      "Physical disks and mounted volumes are listed separately. SMART reflects readable health logs."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func batteryPanel(_ battery: BatteryReading) -> some View {
        ArchivePanel(lang("电池", "Battery")) {
            MetricRow(lang("电量", "Charge"), battery.level.map { MetricFormat.percent($0, language: lang) })
            MetricRow(lang("充电", "Charging"), battery.charging.map { $0 ? lang("是", "Yes") : lang("否", "No") })
            MetricRow(lang("供电来源", "Power source"), battery.onAC.map { $0 ? lang("接通电源", "AC power") : lang("电池", "Battery") })
            MetricRow(lang("循环次数", "Cycle count"), battery.cycles.map { $0.formatted(.number.locale(lang.locale)) })
            MetricRow(lang("健康状态", "Health"), battery.health)
            MetricRow(lang("电池端功率", "Battery terminal power"), battery.watts.map { HistoryMetric.systemPower.display($0, lang) })
            Text(lang("电池端功率依据同次读取的电池电压和有符号电流计算。", "Battery terminal power uses the measured battery voltage and signed current."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct EnergyPage: View {
    let store: HistoryStore
    @ObservedObject var preferences: Preferences
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    @State private var result: EnergyReport?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                ArchiveTitle(lang("能耗", "Energy"))
                Spacer()
                Button { Task { await refresh() } } label: { Label(lang("刷新", "Refresh"), systemImage: "arrow.clockwise") }
            }
            Text(lang("整机功耗传感器估算 · 仅合计连续、有效的已测时段",
                      "System power sensor estimate · covers continuous, valid observations"))
                .foregroundStyle(.secondary).font(.callout)
            if let error { Text(error).foregroundStyle(.secondary) }
            if let result {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 10) { estimates(result) }
                        .frame(minWidth: 500)
                    VStack(spacing: 10) { estimates(result) }
                }
                ArchivePanel(lang("最近 7 天", "Last 7 days")) {
                    weeklyPlot(result)
                    MetricRow(lang("有效时段耗电量", "Energy in covered time"), energy(result.week.wattHours))
                    MetricRow(lang("覆盖率", "Coverage"), coverage(result.week))
                    if validPrice { MetricRow(lang("估算电费", "Estimated cost"), cost(result.week)) }
                    Text(lang("图中每点为该本地日期内有采样覆盖时段的耗电量。边界日期可能只涵盖部分时段。V1.5 起记录可用于积分的采样时间。",
                              "Points sum covered intervals on each local date. Edge dates can be partial. Integration uses timestamped observations recorded from V1.5 onward."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if validPrice {
                Text(lang("电价 ", "Rate ") + preferences.energyPrice.formatted(.currency(code: currency)) + " / kWh")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(21)
        .task { await refresh() }
    }

    private var validPrice: Bool { preferences.energyPrice.isFinite && (0.000001...10_000).contains(preferences.energyPrice) }
    private var currency: String {
        let code = preferences.currency.uppercased()
        return code.utf8.count == 3 && code.utf8.allSatisfy { (65...90).contains($0) } ? code : "USD"
    }

    private func energy(_ wh: Double?) -> String? {
        wh.map { value in
            value.formatted(.number.precision(.fractionLength(0...3))) + " Wh  ·  "
            + (value / 1000).formatted(.number.precision(.fractionLength(0...5))) + " kWh"
        }
    }

    private func cost(_ window: EnergyWindow) -> String? {
        window.wattHours.map { ($0 / 1000 * preferences.energyPrice).formatted(.currency(code: currency)) }
    }

    private func coverage(_ window: EnergyWindow) -> String {
        if window.coverage > 0 && window.coverage < 0.0001 {
            return "<" + 0.0001.formatted(.percent.precision(.fractionLength(2)))
        }
        return window.coverage.formatted(.percent.precision(.fractionLength(0...2)))
    }

    @ViewBuilder private func estimates(_ report: EnergyReport) -> some View {
        estimate(lang("最近 1 小时", "Last hour"), report.hour)
        estimate(lang("最近 24 小时", "Last 24 hours"), report.day)
    }

    private func estimate(_ title: String, _ window: EnergyWindow) -> some View {
        ArchivePanel(title) {
            Text(lang("加权平均功耗", "Weighted mean")).font(.caption).foregroundStyle(.secondary)
            Text(window.mean.map { HistoryMetric.systemPower.display($0, lang) } ?? lang.unavailable)
                .font(.system(size: 24, weight: .semibold).monospacedDigit())
            MetricRow(lang("峰值功耗", "Peak watts"), window.peak.map { HistoryMetric.systemPower.display($0, lang) })
            MetricRow(lang("耗电量", "Energy"), energy(window.wattHours))
            MetricRow(lang("有效覆盖率", "Valid coverage"), coverage(window))
            MetricRow(lang("有效采样点", "Valid observations"), window.samples.formatted(.number.locale(lang.locale)))
            if validPrice { MetricRow(lang("估算电费", "Estimated cost"), cost(window)) }
        }
    }

    private func weeklyPlot(_ report: EnergyReport) -> some View {
        let points = report.days.map { day in
            PlotReading(date: day.start.addingTimeInterval(day.end.timeIntervalSince(day.start) / 2), value: day.wattHours)
        }
        let palette = MonitorPalette(dark: scheme == .dark)
        return MetricPlot(series: [PlotSeries(id: lang("每日耗电量", "Daily Wh"), color: palette.mint,
                    points: points, maximumGap: 90_000, hoverTolerance: 43_200)],
                    end: report.week.end, duration: 604_800, height: 132, summary: false,
                    format: { $0.formatted(.number.precision(.fractionLength(0...2))) + " Wh" })
    }

    @MainActor private func refresh() async {
        do {
            let next = try await store.energy()
            guard !Task.isCancelled else { return }
            result = next
            error = nil
        } catch { self.error = lang.operationError(error.localizedDescription) }
    }
}

struct RunEventsPage: View {
    let store: HistoryStore
    @Environment(\.appLanguage) private var lang
    @State private var kind: RunEventKind?
    @State private var events: [RunEvent] = []
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ArchiveTitle(lang("运行记录", "Activity"))
            HStack {
                Picker(lang("类型", "Type"), selection: $kind) {
                    Text(lang("全部", "All")).tag(nil as RunEventKind?)
                    ForEach(RunEventKind.allCases) { Text($0.title(lang)).tag(Optional($0)) }
                }.fixedSize()
                Spacer()
                Button { Task { await refresh() } } label: { Label(lang("刷新", "Refresh"), systemImage: "arrow.clockwise") }
            }
            Text(lang("最多显示近 14 天的 250 条记录。应用事件仅包含可识别的常规窗口应用名称。",
                      "Shows up to 250 entries from the last 14 days. App events contain the names of identifiable regular apps."))
                .font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.secondary) }
            if events.isEmpty {
                ArchivePanel("") { Text(lang("暂无匹配记录", "No matching activity")).foregroundStyle(.secondary) }
            }
            LazyVStack(spacing: 6) {
                ForEach(events) { event in
                    ArchivePanel("") {
                        MetricRow(event.kind.title(lang), lang.date(event.date, time: .standard))
                        if let note = event.note { Text(note).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                    }
                }
            }
        }
        .padding(21)
        .task(id: kind) { await refresh() }
    }

    @MainActor private func refresh() async {
        let selection = kind
        do {
            let incoming = try await store.runEvents(kind: selection)
            guard !Task.isCancelled, kind == selection else { return }
            events = incoming
            error = nil
        } catch { self.error = lang.operationError(error.localizedDescription) }
    }
}
