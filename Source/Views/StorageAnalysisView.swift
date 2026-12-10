import AppKit
import SwiftUI

struct DiskAnalysisPage: View {
    let monitor: Monitor
    let store: HistoryStore
    @Environment(\.appLanguage) private var lang
    @State private var topology: APFSTopology?
    @State private var topologyLoaded = false
    @State private var root: URL?
    @State private var scan: SpaceScanControl?
    @State private var progress: SpaceScanProgress?
    @State private var report: SpaceScanReport?
    @State private var paused = false
    @State private var cancelling = false
    @State private var error: String?
    @State private var order = SpaceOrder.allocated
    @State private var search = ""
    @State private var searchReport: SpaceScanReport?
    @State private var searching = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArchiveTitle(lang("磁盘分析", "Disk analysis"))
            APFSPanel(topology: topology, loaded: topologyLoaded) {
                Task { await loadTopology(force: true) }
            }
            SSDPanel(monitor: monitor, store: store)
            ArchivePanel(lang("目录空间", "Directory space")) {
                HStack {
                    Button { selectFolder() } label: { Label(lang("选择目录并扫描…", "Choose folder and scan…"), systemImage: "folder") }
                        .disabled(scan != nil)
                    if let scan {
                        Button(paused ? lang("继续", "Resume") : lang("暂停", "Pause")) {
                            paused.toggle()
                            scan.setPaused(paused)
                        }.disabled(cancelling)
                        Button(lang("取消", "Cancel")) { cancelling = true; scan.cancel() }.disabled(cancelling)
                    }
                }
                if let root { Text(root.path).font(.caption.monospaced()).textSelection(.enabled) }
                if let error { Text(error).foregroundStyle(.secondary) }
                if scan != nil {
                    ProgressView()
                    if let progress {
                        MetricRow(lang("已检查项目", "Entries examined"), progress.visited.formatted(.number.locale(lang.locale)))
                        if !searching { MetricRow(lang("已统计磁盘块", "Allocated so far"), MetricFormat.bytes(progress.total.allocated, language: lang)) }
                    }
                }
                if let report {
                    if report.cancelled { Text(lang("已取消 · 局部结果", "Cancelled · partial results")).foregroundStyle(.secondary) }
                    MetricRow(lang("逻辑总量", "Logical total"), MetricFormat.bytes(report.total.logical, language: lang))
                    MetricRow(lang("磁盘块总量", "Allocated total"), MetricFormat.bytes(report.total.allocated, language: lang))
                    MetricRow(lang("权限或读取错误", "Permission or I/O errors"), report.permissionOrIOErrors.formatted(.number.locale(lang.locale)))
                    MetricRow(lang("跳过的符号链接 / 重复硬链接", "Symlinks / duplicate hard links skipped"),
                              "\(report.symlinks.formatted(.number.locale(lang.locale))) / \(report.duplicateLinks.formatted(.number.locale(lang.locale)))")
                    if report.otherVolume + report.limited > 0 {
                        MetricRow(lang("其他卷 / 达扫描限制", "Other volumes / safety limits"),
                                  "\(report.otherVolume.formatted(.number.locale(lang.locale))) / \(report.limited.formatted(.number.locale(lang.locale)))")
                    }
                }
                Text(lang("只检查选定目录的元数据。硬链接按 inode 计一次，计入首次遇到的目录。稀疏文件的两种大小分开显示。APFS 克隆可能共享块，独占空间不可从这些元数据确定。",
                          "Only metadata in the selected folder is examined. Hard links count once under the first path seen. Sparse files show both sizes. APFS clones may share blocks, so exclusive space cannot be determined from this metadata."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let root {
                searchControls(root)
                if let result = searchReport, let matches = result.matches {
                    let title = lang("匹配文件", "Matching files") + " · " + matches.count.formatted(.number.locale(lang.locale))
                    if result.cancelled {
                        Text(lang("搜索已取消 · 部分匹配", "Search cancelled · partial matches")).foregroundStyle(.secondary)
                    }
                    if result.permissionOrIOErrors > 0 || result.otherVolume > 0 || result.limited > 0 {
                        MetricRow(lang("未检查的路径", "Paths skipped"),
                                  (result.permissionOrIOErrors + result.otherVolume + result.limited).formatted(.number.locale(lang.locale)))
                    }
                    ranked(title, entries: matches.entries, sort: false)
                    if matches.count > matches.entries.count {
                        Text(lang("展示所选排序的前 \(matches.entries.count) 项。可缩小关键词范围。",
                                  "Showing the first \(matches.entries.count) matches in the selected order. Refine the search to narrow results."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let report { results(report) }
        }
        .padding(21)
        .task { await loadTopology() }
        .onDisappear { scan?.cancel() }
    }

    private func loadTopology(force: Bool = false) async {
        let value = await APFSInventory.shared.read(force: force)
        guard !Task.isCancelled else { return }
        topology = value
        topologyLoaded = true
    }

    private func selectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.prompt = lang("扫描此目录", "Scan this folder")
        panel.begin { answer in
            if answer == .OK, let url = panel.url { beginScan(url) }
        }
    }

    private func beginScan(_ url: URL, query: SpaceSearch? = nil) {
        let control = SpaceScanControl()
        if query == nil {
            root = url
            report = nil
            searchReport = nil
            search = ""
        } else { searchReport = nil }
        searching = query != nil
        error = nil
        progress = nil
        paused = false
        cancelling = false
        scan = control
        let update: @Sendable (SpaceScanProgress) -> Void = { update in
            Task { @MainActor in if scan === control { progress = update } }
        }
        let scanWork = Task.detached(priority: .utility) {
            let securityAccess = url.startAccessingSecurityScopedResource()
            defer { if securityAccess { url.stopAccessingSecurityScopedResource() } }
            return Result { try SpaceScanner(control: control, search: query, progress: update).read(url) }
        }
        Task {
            let result = await scanWork.value
            guard scan === control else { return }
            switch result {
            case .success(let report):
                if query == nil { self.report = report } else { searchReport = report }
            case .failure(let failure): error = lang.operationError(failure.localizedDescription)
            }
            scan = nil
            paused = false
            cancelling = false
        }
    }

    private func searchControls(_ root: URL) -> some View {
        let query = SpaceSearch(keyword: search, order: order)
        return ArchivePanel(lang("搜索所选目录", "Search selected folder")) {
            HStack {
                TextField(lang("输入文件名或相对路径", "Enter a filename or relative path"), text: $search)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { if let query, scan == nil { beginScan(root, query: query) } }
                Button(lang("搜索", "Search")) { if let query { beginScan(root, query: query) } }
                    .disabled(query == nil || scan != nil)
            }
            Picker(lang("排序", "Sort"), selection: $order) {
                ForEach(SpaceOrder.allCases) { Text($0.title(lang)).tag($0) }
            }.fixedSize()
            Text(lang("搜索检查所选目录内所有可读的文件路径。目录用量仍按硬链接只计一次。",
                      "Search checks all readable file paths in this folder. Folder usage still counts each hard-linked inode once."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func results(_ result: SpaceScanReport) -> some View {
        let useLogical = order == .logical
        ranked(lang("文件夹排行", "Largest folders"), entries: useLogical ? result.logicalFolders : result.folders)
        ranked(lang("文件排行", "Largest files"), entries: useLogical ? result.logicalFiles : result.files)
        ArchivePanel(lang("按文件类型", "By file type")) {
            ForEach(ordered(result.types.map { SpaceEntry(path: $0.key, size: $0.value) }), id: \.id) { item in
                let name = item.path == "" ? lang("无扩展名", "No extension") : (item.path == "*" ? lang("其他", "Other") : item.path)
                MetricRow(name, sizes(item.size))
            }
        }
        Text(lang("文件和文件夹各展示前 150 项。", "The usage lists show the top 150 files and folders."))
            .font(.caption).foregroundStyle(.secondary)
    }

    private func ordered(_ entries: [SpaceEntry]) -> [SpaceEntry] {
        entries.sorted(by: order.precedes)
    }

    private func ranked(_ title: String, entries: [SpaceEntry], sort: Bool = true) -> some View {
        ArchivePanel(title) {
            ForEach(sort ? ordered(entries) : entries) { item in
                HStack {
                    Text(item.path).lineLimit(2).help(item.path)
                    Spacer(minLength: 6)
                    Text(sizes(item.size)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Button {
                        if let root { NSWorkspace.shared.activateFileViewerSelecting([root.appendingPathComponent(item.path)]) }
                    } label: { Image(systemName: "arrow.up.forward.square") }
                    .help(lang("在 Finder 中显示", "Reveal in Finder"))
                    .accessibilityLabel(lang("在 Finder 中显示", "Reveal in Finder"))
                }
            }
        }
    }

    private func sizes(_ size: ScanSize) -> String {
        lang("逻辑", "Logical") + " " + MetricFormat.bytes(size.logical, language: lang) + " · "
            + lang("磁盘块", "Allocated") + " " + MetricFormat.bytes(size.allocated, language: lang)
    }
}

struct APFSPanel: View {
    let topology: APFSTopology?
    let loaded: Bool
    let reload: () -> Void
    @Environment(\.appLanguage) private var lang

    var body: some View {
        ArchivePanel(lang("APFS 物理盘、容器与卷", "APFS physical disks, containers and volumes")) {
            HStack {
                Spacer()
                Button(lang("刷新 APFS", "Refresh APFS"), action: reload)
            }
            if let topology {
                if topology.containers.isEmpty { Text(lang("系统未列出 APFS 容器", "No APFS containers reported")) }
                ForEach(topology.containers) { container in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(container.id).font(.headline.monospaced())
                        MetricRow(lang("容器容量", "Container capacity"), container.capacity.map { MetricFormat.bytes($0, language: lang) })
                        MetricRow(lang("容器已用", "Container used"), container.used.map { MetricFormat.bytes($0, language: lang) })
                        if container.stores.isEmpty { MetricRow(lang("物理位置", "Physical backing"), lang("未知", "Unknown")) }
                        ForEach(container.stores) { store in
                            MetricRow(lang("物理盘 / 分区", "Physical disk / partition"),
                                      (store.physicalDisk ?? lang("未知", "Unknown")) + " / " + store.id
                                      + (store.capacity.map { " · " + MetricFormat.bytes($0, language: lang) } ?? ""))
                        }
                        ForEach(container.volumes) { volume in
                            let state = volume.mounted == true ? lang("已挂载", "Mounted")
                                : (volume.mountKnown ? lang("未挂载", "Unmounted") : lang("挂载状态未知", "Mount state unknown"))
                            let value = [volume.used.map { MetricFormat.bytes($0, language: lang) }, state, volume.mount].compactMap { $0 }.joined(separator: " · ")
                            MetricRow((volume.name ?? lang.unavailable) + " · " + volume.id, value)
                        }
                    }
                    Divider()
                }
            } else {
                Text(loaded ? lang("APFS 对应关系未知。系统未提供盘卷映射。", "APFS relationship unknown. The system did not return a mapping.")
                    : lang("正在读取 APFS…", "Reading APFS…")).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SSDPanel: View {
    let monitor: Monitor
    let store: HistoryStore
    @Environment(\.appLanguage) private var lang
    @Environment(\.colorScheme) private var scheme
    @State private var hardware = HardwareMetrics()
    @State private var range = HistoryRange.hour
    @State private var points: [PlotReading] = []
    @State private var end = Date.now

    var body: some View {
        ArchivePanel(lang("内置固态硬盘", "Internal SSD")) {
            if hardware.ssdHealth == nil {
                Text(lang("当前无法读取 NVMe SMART 日志。", "No NVMe SMART log is readable at present.")).font(.caption).foregroundStyle(.secondary)
            }
            MetricRow(lang("累计读取", "Lifetime host reads"), hardware.ssdHealth?.bytesRead.map { MetricFormat.bytes($0, language: lang) })
            MetricRow(lang("累计写入", "Lifetime host writes"), hardware.ssdHealth?.bytesWritten.map { MetricFormat.bytes($0, language: lang) })
            MetricRow(lang("本次运行观测读取", "Observed reads this session"), hardware.sessionSSDRead.map { MetricFormat.bytes($0, language: lang) })
            MetricRow(lang("本次运行观测写入", "Observed writes this session"), hardware.sessionSSDWrite.map { MetricFormat.bytes($0, language: lang) })
            MetricRow(lang("可用备用空间", "Available spare"), hardware.ssdHealth?.availableSpare.map { "\($0)%" })
            MetricRow(lang("介质完整性错误", "Media integrity errors"), hardware.ssdHealth?.mediaErrors?.formatted(.number.locale(lang.locale)))
            MetricRow(lang("SMART 临界警告", "SMART critical warnings"),
                      hardware.smartWarnings.map { HistoryMetric.smartWarnings.display(Double($0), lang) })
            HStack {
                Text(lang("SSD 温度历史", "SSD temperature history")).fontWeight(.semibold)
                Spacer()
                Picker(lang("时间", "Range"), selection: $range) {
                    ForEach(SystemReport.ranges) { Text($0.title(lang)).tag($0) }
                }
            }
            MetricPlot(series: [PlotSeries(id: "SSD", color: MonitorPalette(dark: scheme == .dark).mint,
                                          points: points, maximumGap: range == .hour ? 90 : Double(range.bucket) * 1.8)],
                       end: end, duration: Double(range.rawValue), height: 110, summary: true,
                       format: { HistoryMetric.ssdTemp.display($0, lang) })
            Text(lang("读写为 NVMe 报告的主机数据单位。本次运行仅累计同一控制器、连续有效观测的增量。",
                      "Read and write totals are NVMe host data units. Session totals use consecutive valid readings from the same controller."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .onReceive(monitor.$state.removeDuplicates { $0.hardware.storageMeasuredAt == $1.hardware.storageMeasuredAt }) {
            hardware = $0.hardware
        }
        .task(id: range) {
            repeat {
                let bounds = Date()
                if let history = try? await store.query(.ssdTemp, range: range, now: bounds), !Task.isCancelled {
                    var segments: [String: Int] = [:]
                    var next: [PlotReading] = []
                    for row in history.points {
                        let segment = segments[row.segment, default: segments.count]
                        segments[row.segment] = segment
                        next.append(PlotReading(date: row.date, value: row.mean, segment: segment, minimum: row.minimum,
                                                maximum: row.maximum, count: row.count))
                    }
                    points = next
                    end = bounds
                }
                try? await Task.sleep(for: .seconds(60))
            } while !Task.isCancelled
        }
    }
}
