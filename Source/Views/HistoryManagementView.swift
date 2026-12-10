import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct HistoryManagementPage: View {
    let store: HistoryStore
    @ObservedObject var preferences: Preferences
    @Environment(\.appLanguage) private var lang
    @State private var details: HistoryInventory?
    @State private var from = Date.now.addingTimeInterval(-86_400)
    @State private var through = Date.now
    @State private var cutoff = Date.now.addingTimeInterval(-86_400)
    @State private var confirmClear = false
    @State private var busy = false
    @State private var outcome: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            ArchiveTitle(lang("历史数据管理", "History data management"))
            if let outcome { Text(outcome).textSelection(.enabled).foregroundStyle(.secondary) }
            inventory
            ArchivePanel(lang("自定义时间范围导出", "Export a custom time range")) {
                DatePicker(lang("从", "From"), selection: $from, in: ...Date.now)
                DatePicker(lang("到", "Through"), selection: $through, in: ...Date.now)
                Button { chooseExport(backup: false) } label: { Label(lang("导出 CSV…", "Export CSV…"), systemImage: "square.and.arrow.up") }
                    .disabled(busy || from > through)
            }
            ArchivePanel(lang("备份与校验", "Backup and validation")) {
                ViewThatFits(in: .horizontal) {
                    HStack { backupActions }
                    VStack(alignment: .leading) { backupActions }
                }
                .disabled(busy)
                Text(lang("备份保存为新的 SQLite 文件，保存前自动检查完整性。", "A new SQLite backup is checked for integrity before saving."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ArchivePanel(lang("保留与清理", "Retention and cleanup")) {
                Picker(lang("自动保留", "Retain automatically"), selection: $preferences.retention) {
                    ForEach([1, 7, 30], id: \.self) { Text(lang("\($0) 天", "\($0) days")).tag($0) }
                }.fixedSize()
                DatePicker(lang("在此前记录", "Records before"), selection: $cutoff, in: ...Date.now)
                Button(lang("清除较早记录…", "Clear earlier records…"), role: .destructive) { confirmClear = true }
                    .disabled(busy)
                Text(lang("清除范围包括监控数据、能耗、应用历史与已结束事件。应用和磁盘内容不会被修改。",
                          "Cleanup covers metrics, energy, application history and closed events. Apps and scanned files are unaffected."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(21)
        .task { await loadInventory() }
        .alert(lang("确认清除较早记录？", "Clear earlier records?"), isPresented: $confirmClear) {
            Button(lang("清除", "Clear"), role: .destructive) {
                let date = cutoff
                perform {
                    try await store.clearHistory(before: date)
                    return lang("较早记录已清除", "Earlier records cleared")
                }
            }
            Button(lang("取消", "Cancel"), role: .cancel) { }
        } message: {
            Text(lang("清除 \(lang.date(cutoff, time: .standard)) 之前的历史。此操作无法撤销。",
                      "Clear records before \(lang.date(cutoff, time: .standard)). This cannot be undone."))
        }
    }

    private var inventory: some View {
        ArchivePanel(lang("本机数据库", "Local database")) {
            Text(store.url.path).font(.caption.monospaced()).textSelection(.enabled)
            MetricRow(lang("数据库", "Database"), details.map { MetricFormat.bytes($0.databaseBytes, language: lang) })
            MetricRow(lang("预写日志 WAL", "Write-ahead log"), details.map { MetricFormat.bytes($0.walBytes, language: lang) })
            MetricRow(lang("系统样本", "System samples"), details.map { $0.samples.formatted(.number.locale(lang.locale)) })
            MetricRow(lang("应用分钟记录", "App-minute rows"), details.map { $0.processMinutes.formatted(.number.locale(lang.locale)) })
            MetricRow(lang("有效整机功耗样本", "Valid system power samples"), details.map { $0.powerSamples.formatted(.number.locale(lang.locale)) })
            MetricRow(lang("异常与运行事件", "Diagnostic and activity events"), details.map { $0.events.formatted(.number.locale(lang.locale)) })
            MetricRow(lang("首条 / 末条记录", "First / last record"), details.flatMap { item in
                guard let first = item.first, let last = item.last else { return nil }
                return lang.date(first, time: .standard) + " / " + lang.date(last, time: .standard)
            })
            MetricRow(lang("有效采样覆盖时长", "Covered sample time"), details.map { formatDuration($0.covered) })
            Text(lang("覆盖时长只合计同一采样段内相邻的有效历史记录。", "Coverage sums nearby valid archived samples in the same segment."))
                .font(.caption).foregroundStyle(.secondary)
            Button(lang("刷新", "Refresh")) { Task { await loadInventory() } }.disabled(busy)
        }
    }

    @ViewBuilder private var backupActions: some View {
        Button(lang("保存数据库备份…", "Save database backup…")) { chooseExport(backup: true) }
        Button(lang("验证完整性", "Check integrity")) {
            perform {
                let result = try await store.integrity()
                return result == ["ok"] ? lang("数据库完整性检查通过", "Database integrity check passed") : result.joined(separator: "\n")
            }
        }
    }

    private func loadInventory() async {
        do {
            let inventory = try await store.inventory()
            if !Task.isCancelled { details = inventory }
        } catch {
            if !Task.isCancelled { outcome = lang.operationError(error.localizedDescription) }
        }
    }

    private func chooseExport(backup: Bool) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = backup ? "OpenNative Monitor Backup.sqlite3" : "OpenNative Monitor History.csv"
        panel.allowedContentTypes = backup ? [UTType(filenameExtension: "sqlite3") ?? .data] : [.commaSeparatedText]
        let dates = (from, through)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            perform {
                let hasAccess = url.startAccessingSecurityScopedResource()
                defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
                if backup {
                    try await store.backup(to: url)
                    return lang("已保存并校验备份", "Verified backup saved")
                }
                try await store.export(from: dates.0, through: dates.1, to: url)
                return lang("已导出所选时间范围", "Selected range exported")
            }
        }
    }

    private func perform(_ work: @escaping @MainActor () async throws -> String) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                outcome = try await work()
                await loadInventory()
            } catch {
                outcome = lang.operationError(error.localizedDescription)
            }
        }
    }
}
