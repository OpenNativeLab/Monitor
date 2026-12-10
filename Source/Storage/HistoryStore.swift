import Foundation
import SQLite3

enum HistoryMetric: String, CaseIterable, Identifiable {
    case cpu, gpu, memory, swap, diskFree, download, upload, diskRead, diskWrite
    case cpuTemp, gpuTemp, ssdTemp, fan, cpuPower, gpuPower, anePower, chipPower, systemPower, eClock, pClock, gClock
    case thermal, memoryPressure, smartWarnings

    var id: Self { self }

    func value(from state: MonitorState) -> Double? {
        switch self {
        case .cpu: state.cpu.map { $0 * 100 }
        case .gpu: state.gpu.map { $0 * 100 }
        case .memory: state.memory.map { $0.fraction * 100 }
        case .swap: state.memory?.swap.map { Double($0) / 1_073_741_824 }
        case .diskFree: state.disk.map { Double($0.available) / 1_000_000_000 }
        case .download: state.network?.incoming
        case .upload: state.network?.outgoing
        case .diskRead: state.diskIO?.incoming
        case .diskWrite: state.diskIO?.outgoing
        case .cpuTemp: state.hardware.cpuTemperature
        case .gpuTemp: state.hardware.gpuTemperature
        case .ssdTemp: state.hardware.ssdTemperature
        case .fan: state.hardware.fans.compactMap(\.rpm).max()
        case .cpuPower: state.hardware.cpuWatts
        case .gpuPower: state.hardware.gpuWatts
        case .anePower: state.hardware.aneWatts
        case .chipPower: state.hardware.chipWatts
        case .systemPower: state.hardware.systemWatts
        case .eClock: state.hardware.efficiencyMHz
        case .pClock: state.hardware.performanceMHz
        case .gClock: state.hardware.gpuMHz
        case .thermal: state.thermal.map { Double($0.rawValue) }
        case .memoryPressure: state.memory?.pressure.map { Double($0.rawValue) }
        case .smartWarnings: state.hardware.smartWarnings.map(Double.init)
        }
    }

    var categorical: Bool { self == .thermal || self == .memoryPressure || self == .smartWarnings }
}

enum HistoryRange: Int, CaseIterable, Identifiable {
    case fiveMinutes = 300, halfHour = 1800, hour = 3600, sixHours = 21600, day = 86400, week = 604800
    var id: Self { self }
    var bucket: Int {
        switch self {
        case .fiveMinutes: 5
        case .halfHour: 10
        case .hour: 15
        case .sixHours: 60
        case .day: 240
        case .week: 1200
        }
    }
}

struct HistorySample {
    let date: Date
    let values: [HistoryMetric: Double]
    var network: NetworkWindow?

    init(date: Date = .now, values: [HistoryMetric: Double]) {
        self.date = date
        self.values = values.filter { $0.value.isFinite }
    }

    init(state: MonitorState, date: Date = .now) {
        self.init(date: date, values: Dictionary(uniqueKeysWithValues: HistoryMetric.allCases.compactMap { metric in
            metric.value(from: state).map { (metric, $0) }
        }))
    }
}

struct HistoryPoint: Identifiable {
    let id: Int64
    let date: Date
    let segment: String
    let mean: Double
    let minimum: Double
    let maximum: Double
    let count: Int
}

struct HistoryResult {
    var points: [HistoryPoint] = []
    var count = 0
    var bytes: UInt64 = 0

    var average: Double? {
        let samples = points.reduce(0) { $0 + $1.count }
        guard samples > 0 else { return nil }
        return points.reduce(0) { $0 + $1.mean * Double($1.count) } / Double(samples)
    }
    var minimum: Double? { points.map(\.minimum).min() }
    var maximum: Double? { points.map(\.maximum).max() }
}

struct HistoryFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct NetworkWindow {
    let start: Date
    var bytesIn = 0.0
    var bytesOut = 0.0
    var seconds = 0.0
}

final class HistoryStore: @unchecked Sendable {
    static let persistInterval: TimeInterval = 10
    static let recordInterval: TimeInterval = 5

    private let queue = DispatchQueue(label: "com.parkmonitor.history", qos: .utility)
    let url: URL
    private var db: OpaquePointer?
    private var pending: [(row: HistorySample, segment: String)] = []
    private var segment = UUID().uuidString
    private var lastRecorded: TimeInterval?
    private var lastFlushed: TimeInterval?
    private var lastPruned: Date?
    private var retentionDays = 7
    private var failure: HistoryFailure?
    private var diagnostics = DiagnosticEngine()
    private var didRestoreEvents = false
    private var pendingPower: [(PowerObservation, String)] = []
    private var pendingEvents: [UUID: DiagnosticEvent] = [:]
    private var appMinute: Int64?
    private var currentApps: [String: ApplicationAggregate] = [:]
    private var pendingApps: [Int64: [ApplicationAggregate]] = [:]
    private let encode = JSONEncoder()
    private let decode = JSONDecoder()
    private let physicalMemory = ProcessInfo.processInfo.physicalMemory
    private static let metrics = HistoryMetric.allCases

    init(url: URL) { self.url = url }

    convenience init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        self.init(url: support.appendingPathComponent("com.parkmonitor.app/history.sqlite3"))
    }

    deinit { if let db { sqlite3_close(db) } }

    func record(_ sample: HistorySample, at monotonic: TimeInterval, diagnostic: DiagnosticInput? = nil,
                applications: [ApplicationReading]? = nil, rules: DiagnosticConfiguration = .init(),
                onDiagnostics: (@Sendable ([DiagnosticReading]) -> Void)? = nil) {
        queue.async { [self] in
            if let diagnostic {
                recordDiagnostics(diagnostic, date: sample.date, at: monotonic, rules: rules, publish: onDiagnostics)
            }
            if let applications { recordApplications(applications, date: sample.date) }
            guard !sample.values.isEmpty else { return }
            if let lastRecorded, monotonic - lastRecorded > 16 {
                attempt { try flush() }
                segment = UUID().uuidString
                self.lastRecorded = nil
                lastFlushed = nil
            }
            if lastFlushed == nil { lastFlushed = monotonic }
            if lastRecorded.map({ monotonic - $0 >= Self.recordInterval - 0.15 }) ?? true {
                // Bound unsaved memory even during persistent write failures.
                if pending.count >= 60 { pending.removeFirst(pending.count - 59) }
                pending.append((sample, segment))
                lastRecorded = monotonic
            }
            if let lastFlushed, monotonic - lastFlushed >= Self.persistInterval - 0.1 {
                self.lastFlushed = monotonic
                attempt { try flush(); try prune(now: sample.date) }
            }
        }
    }

    func endSegment(onDiagnostics: (@Sendable ([DiagnosticReading]) -> Void)? = nil) {
        queue.async { [self] in endSegmentNow(onDiagnostics) }
    }

    func finish() {
        queue.sync { endSegmentNow() }
    }

    func updateRetention(_ days: Int, now: Date = .now) {
        guard [1, 7, 30].contains(days) else { return }
        queue.async { [self] in
            retentionDays = days
            lastPruned = nil
            attempt { try prune(now: now) }
        }
    }

    func query(_ metric: HistoryMetric, range: HistoryRange, now: Date = .now) async throws -> HistoryResult {
        try await perform {
            if let failure = self.failure { throw failure }
            try self.open()
            let start = now.timeIntervalSince1970 - Double(range.rawValue)
            let column = metric.rawValue
            let average = metric.categorical ? "MAX(\(column))" : "AVG(\(column))"
            let statement = try self.prepare("""
                SELECT MIN(id), MAX(t), segment, \(average), MIN(\(column)), MAX(\(column)), COUNT(\(column))
                FROM samples WHERE t >= ? AND t <= ? AND \(column) IS NOT NULL
                GROUP BY segment, CAST((t - ?) / ? AS INTEGER) ORDER BY MAX(t), MIN(id)
                """)
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_double(statement, 1, start)
            sqlite3_bind_double(statement, 2, now.timeIntervalSince1970)
            sqlite3_bind_double(statement, 3, start)
            sqlite3_bind_int(statement, 4, Int32(range.bucket))
            var result = HistoryResult()
            while try self.stepRow(statement) {
                let count = Int(sqlite3_column_int64(statement, 6))
                let segment = sqlite3_column_text(statement, 2).map { String(cString: $0) } ?? ""
                result.points.append(HistoryPoint(id: sqlite3_column_int64(statement, 0),
                                                  date: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
                                                  segment: segment, mean: sqlite3_column_double(statement, 3),
                                                  minimum: sqlite3_column_double(statement, 4), maximum: sqlite3_column_double(statement, 5),
                                                  count: count))
                result.count += count
            }
            result.bytes = self.fileFootprint()
            return result
        }
    }

    func export(range: HistoryRange, to destination: URL, now: Date = .now) async throws {
        try await export(from: now.addingTimeInterval(-Double(range.rawValue)), through: now, to: destination)
    }

    func export(from: Date, through: Date, to destination: URL) async throws {
        guard from <= through else { throw HistoryFailure(message: "The start date must precede the end date.") }
        try await perform {
            try self.validateExportDestination(destination)
            if let failure = self.failure { throw failure }
            try self.open()
            let columns = Self.metrics.map(\.rawValue).joined(separator: ",")
            let statement = try self.prepare("SELECT t,\(columns) FROM samples WHERE t >= ? AND t <= ? ORDER BY t, id")
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_double(statement, 1, from.timeIntervalSince1970)
            sqlite3_bind_double(statement, 2, through.timeIntervalSince1970)
            let directory = destination.deletingLastPathComponent()
            let temporary = directory.appendingPathComponent(".parkmonitor-\(UUID().uuidString).csv")
            defer { try? FileManager.default.removeItem(at: temporary) }
            try Data("timestamp_utc,\(columns)\n".utf8).write(to: temporary)
            let handle = try FileHandle(forWritingTo: temporary)
            defer { try? handle.close() }
            try handle.seekToEnd()
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var lines = ""
            while try self.stepRow(statement) {
                let timestamp = iso.string(from: Date(timeIntervalSince1970: sqlite3_column_double(statement, 0)))
                let fields = (1...Self.metrics.count).map { index -> String in
                    let column = Int32(index)
                    return sqlite3_column_type(statement, column) == SQLITE_NULL ? "" : String(sqlite3_column_double(statement, column))
                }
                lines += timestamp + "," + fields.joined(separator: ",") + "\n"
                if lines.utf8.count >= 32_768 {
                    try handle.write(contentsOf: Data(lines.utf8))
                    lines.removeAll(keepingCapacity: true)
                }
            }
            try handle.write(contentsOf: Data(lines.utf8))
            try handle.close()
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: destination)
            }
        }
    }

    private func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }

    private func endSegmentNow(_ publish: (@Sendable ([DiagnosticReading]) -> Void)? = nil) {
        let output = diagnostics.interrupt()
        output.events.forEach { pendingEvents[$0.id] = $0 }
        publish?(output.readings)
        if !pending.isEmpty || !pendingPower.isEmpty || !pendingEvents.isEmpty || !pendingApps.isEmpty || !currentApps.isEmpty {
            rollApplications()
            attempt { try flush() }
        }
        segment = UUID().uuidString
        lastRecorded = nil
        lastFlushed = nil
    }

    private func attempt(_ operation: () throws -> Void) {
        do { try operation(); failure = nil }
        catch { failure = HistoryFailure(message: error.localizedDescription) }
    }

    private func open() throws {
        guard db == nil else { return }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let status = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil)
        do {
            guard status == SQLITE_OK else { throw error("Open") }
            sqlite3_busy_timeout(db, 2000)
            try exec("PRAGMA auto_vacuum=INCREMENTAL; PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA wal_autocheckpoint=48; PRAGMA cache_size=-512;")
            let columns = Self.metrics.map { "\($0.rawValue) REAL" }.joined(separator: ",")
            try exec("""
                CREATE TABLE IF NOT EXISTS samples(id INTEGER PRIMARY KEY, t REAL NOT NULL, segment TEXT NOT NULL, \(columns),
                    netStart REAL, netIn REAL, netOut REAL, netSeconds REAL);
                CREATE INDEX IF NOT EXISTS samples_time ON samples(t);
                """)
            try exec("""
                CREATE TABLE IF NOT EXISTS power_observations (
                    id INTEGER PRIMARY KEY, t REAL NOT NULL, mono REAL NOT NULL, cadence REAL NOT NULL,
                    segment TEXT NOT NULL, watts REAL
                );
                CREATE INDEX IF NOT EXISTS power_observations_time ON power_observations(t);
                CREATE TABLE IF NOT EXISTS run_events (
                    id INTEGER PRIMARY KEY, t REAL NOT NULL, kind TEXT NOT NULL, note TEXT
                );
                CREATE INDEX IF NOT EXISTS run_events_time ON run_events(t);
                """)
            try openArchive()
        } catch {
            if let db { sqlite3_close(db) }
            db = nil
            throw error
        }
    }

    private func flush() throws {
        guard !pending.isEmpty || !pendingPower.isEmpty || !pendingEvents.isEmpty || !pendingApps.isEmpty else { return }
        try open()
        try exec("BEGIN IMMEDIATE")
        do {
            let columns = Self.metrics.map(\.rawValue).joined(separator: ",")
            let arguments = Array(repeating: "?", count: Self.metrics.count + 6).joined(separator: ",")
            let insert = try prepare("INSERT INTO samples(t,segment,\(columns),netStart,netIn,netOut,netSeconds) VALUES(\(arguments))")
            defer { sqlite3_finalize(insert) }
            for (sample, segment) in pending {
                sqlite3_reset(insert)
                sqlite3_clear_bindings(insert)
                sqlite3_bind_double(insert, 1, sample.date.timeIntervalSince1970)
                sqlite3_bind_text(insert, 2, segment, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                for (index, metric) in Self.metrics.enumerated() {
                    if let value = sample.values[metric] { sqlite3_bind_double(insert, Int32(index + 3), value) }
                }
                if let network = sample.network, network.seconds > 0 {
                    let index = Int32(Self.metrics.count + 3)
                    sqlite3_bind_double(insert, index, network.start.timeIntervalSince1970)
                    sqlite3_bind_double(insert, index + 1, network.bytesIn)
                    sqlite3_bind_double(insert, index + 2, network.bytesOut)
                    sqlite3_bind_double(insert, index + 3, network.seconds)
                }
                guard sqlite3_step(insert) == SQLITE_DONE else { throw error("Insert") }
            }
            try flushArchive()
            try flushPower()
            try exec("COMMIT")
            pending.removeAll(keepingCapacity: true)
            pendingPower.removeAll(keepingCapacity: true)
            pendingEvents.removeAll(keepingCapacity: true)
            pendingApps.removeAll(keepingCapacity: true)
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    private func prune(now: Date) throws {
        if let lastPruned, now.timeIntervalSince(lastPruned) >= 0, now.timeIntervalSince(lastPruned) < 3600 { return }
        try open()
        let cutoff = now.timeIntervalSince1970 - Double(retentionDays * 86_400)
        try exec("BEGIN IMMEDIATE")
        do {
            for statement in ["DELETE FROM samples WHERE t < ?", "DELETE FROM power_observations WHERE t < ?"] {
                let row = try prepare(statement)
                defer { sqlite3_finalize(row) }
                sqlite3_bind_double(row, 1, cutoff)
                guard sqlite3_step(row) == SQLITE_DONE else { throw error("History retention") }
            }
            try pruneArchive(now: now)
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
        lastPruned = now
        try exec("PRAGMA incremental_vacuum(32)")
    }

    func allocatedBytes() async -> UInt64 {
        (try? await perform { self.fileFootprint() }) ?? 0
    }

    private func fileFootprint() -> UInt64 {
        ["", "-wal", "-shm"].reduce(0) { bytes, suffix in
            let file = URL(fileURLWithPath: url.path + suffix)
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            return bytes + UInt64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw error("Prepare")
        }
        return statement
    }

    private func stepRow(_ statement: OpaquePointer) throws -> Bool {
        switch sqlite3_step(statement) {
        case SQLITE_ROW: true
        case SQLITE_DONE: false
        default: throw error("Read")
        }
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error("SQLite") }
    }

    private func error(_ action: String) -> HistoryFailure {
        let context = db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "database unavailable"
        return HistoryFailure(message: "\(action) · \(context)")
    }
}

extension HistoryStore {
    private static let appColumns = "app,name,bundle,grouped,cpuCount,cpuSum,cpuPeak,cpuSeconds,memCount,memSum,memPeak,cpuOutliers,memOutliers,observedSeconds"
    private static let textLifetime = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let appMinuteLimit = 48
    private static let activeResourceSlots = 24

    private func openArchive() throws {
        let info = try prepare("PRAGMA table_info(samples)")
        var columns: Set<String> = []
        do {
            defer { sqlite3_finalize(info) }
            while try stepRow(info) { columns.insert(string(info, 1) ?? "") }
        }
        for column in ["netStart", "netIn", "netOut", "netSeconds"] where !columns.contains(column) {
            try exec("ALTER TABLE samples ADD COLUMN \(column) REAL")
        }
        try exec("""
            CREATE TABLE IF NOT EXISTS diagnostic_events(
                id TEXT PRIMARY KEY, kind TEXT NOT NULL, start REAL NOT NULL, end REAL,
                phase TEXT NOT NULL, level INTEGER NOT NULL, payload BLOB NOT NULL
            ) WITHOUT ROWID;
            CREATE UNIQUE INDEX IF NOT EXISTS one_open_diagnostic ON diagnostic_events(kind) WHERE end IS NULL;
            CREATE INDEX IF NOT EXISTS diagnostic_starts ON diagnostic_events(start);
            CREATE TABLE IF NOT EXISTS application_minutes(
                minute INTEGER NOT NULL, app TEXT NOT NULL, name TEXT NOT NULL, bundle TEXT, grouped INTEGER NOT NULL,
                cpuCount INTEGER NOT NULL, cpuSum REAL NOT NULL, cpuPeak REAL, cpuSeconds REAL,
                memCount INTEGER NOT NULL, memSum REAL NOT NULL, memPeak REAL NOT NULL,
                cpuOutliers INTEGER NOT NULL, memOutliers INTEGER NOT NULL, PRIMARY KEY (minute, app)
            ) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS application_by_id ON application_minutes(app, minute);
            """)
        try addArchiveColumn("observedSeconds", type: "REAL", table: "application_minutes")
        try addArchiveColumn("app", type: "TEXT", table: "run_events")
        try exec("""
            CREATE INDEX IF NOT EXISTS run_events_by_app_time ON run_events(app,t DESC) WHERE app IS NOT NULL;
            CREATE INDEX IF NOT EXISTS diagnostic_ends ON diagnostic_events(end) WHERE end IS NOT NULL;
            """)
    }

    private func addArchiveColumn(_ column: String, type: String, table: String) throws {
        let info = try prepare("PRAGMA table_info(\(table))")
        let exists: Bool
        do {
            defer { sqlite3_finalize(info) }
            var found = false
            while try stepRow(info) { if string(info, 1) == column { found = true; break } }
            exists = found
        }
        guard !exists else { return }
        // Schema changes must run with the PRAGMA cursor closed.
        try exec("ALTER TABLE \(table) ADD COLUMN \(column) \(type)")

    }

    private func recordDiagnostics(_ input: DiagnosticInput, date: Date, at time: TimeInterval,
                                   rules: DiagnosticConfiguration, publish: (@Sendable ([DiagnosticReading]) -> Void)?) {
        if !didRestoreEvents {
            attempt {
                try open()
                let active = try loadEvents(condition: "end IS NULL") { _ in }
                diagnostics.restore(active)
                for event in diagnostics.interrupt().events { pendingEvents[event.id] = event }
                didRestoreEvents = true
            }
        }
        guard didRestoreEvents else {
            publish?(DiagnosticKind.allCases.map(DiagnosticReading.unknown))
            return
        }
        let output = diagnostics.evaluate(input, date: date, at: time, rules: rules)
        for event in output.events {
            // Keep outstanding writes bounded if the store remains unavailable.
            if pendingEvents[event.id] == nil, pendingEvents.count >= 512,
               let oldest = pendingEvents.values.filter({ $0.end != nil }).min(by: { $0.start < $1.start }) {
                pendingEvents.removeValue(forKey: oldest.id)
            }
            pendingEvents[event.id] = event
        }
        publish?(output.readings)
    }

    private func recordApplications(_ readings: [ApplicationReading], date: Date) {
        let minute = Int64(floor(date.timeIntervalSince1970 / 60))
        if appMinute != minute {
            rollApplications()
            appMinute = minute
        }
        for reading in readings {
            currentApps[reading.id, default: ApplicationAggregate(identity: reading.identity)]
                .add(reading, physicalMemory: physicalMemory)
        }
    }

    private func rollApplications() {
        guard let appMinute, !currentApps.isEmpty else { return }
        let values = Array(currentApps.values)
        var chosen: [String: ApplicationAggregate] = [:]
        let cpu = values.sorted { lhs, rhs in
            if (lhs.cpuPeak ?? -1) == (rhs.cpuPeak ?? -1) { return lhs.id < rhs.id }
            return (lhs.cpuPeak ?? -1) > (rhs.cpuPeak ?? -1)
        }
        let memory = values.sorted {
            $0.memoryPeak != $1.memoryPeak ? $0.memoryPeak > $1.memoryPeak : $0.id < $1.id
        }
        for item in cpu.prefix(12) where item.cpuSamples > 0 { chosen[item.id] = item }
        for item in memory where chosen.count < Self.activeResourceSlots { chosen[item.id] = item }
        for item in memory where item.identity.isApplication && chosen.count < Self.appMinuteLimit {
            chosen[item.id] = item
        }
        if pendingApps.count >= 10, let oldest = pendingApps.keys.min(), pendingApps[appMinute] == nil {
            pendingApps.removeValue(forKey: oldest)
        }
        if pendingApps[appMinute] == nil {
            pendingApps[appMinute] = Array(chosen.values)
        } else {
            // A discontinuity can contribute multiple partial sets to one minute.
            pendingApps[appMinute]?.append(contentsOf: chosen.values)
        }
        currentApps.removeAll(keepingCapacity: true)
        self.appMinute = nil
    }

    private func flushArchive() throws {
        if !pendingEvents.isEmpty {
            let statement = try prepare("""
                INSERT INTO diagnostic_events(id,kind,start,end,phase,level,payload) VALUES(?,?,?,?,?,?,?)
                ON CONFLICT(id) DO UPDATE SET end=excluded.end,phase=excluded.phase,level=excluded.level,payload=excluded.payload
                """)
            defer { sqlite3_finalize(statement) }
            // Close a previous episode before persisting a later open one for the same rule.
            let events = pendingEvents.values.sorted { ($0.end != nil ? 0 : 1) < ($1.end != nil ? 0 : 1) }
            for event in events {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                bind(statement, 1, event.id.uuidString)
                bind(statement, 2, event.kind.rawValue)
                sqlite3_bind_double(statement, 3, event.start.timeIntervalSince1970)
                if let end = event.end { sqlite3_bind_double(statement, 4, end.timeIntervalSince1970) }
                bind(statement, 5, event.phase.rawValue)
                sqlite3_bind_int(statement, 6, Int32(event.peakLevel.rawValue))
                let payload = try encode.encode(event)
                _ = payload.withUnsafeBytes {
                    sqlite3_bind_blob(statement, 7, $0.baseAddress, Int32($0.count), Self.textLifetime)
                }
                guard sqlite3_step(statement) == SQLITE_DONE else { throw error("Save event") }
            }
        }
        if !pendingApps.isEmpty {
            let statement = try prepare("""
                INSERT INTO application_minutes(minute,\(Self.appColumns)) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                ON CONFLICT(minute,app) DO UPDATE SET name=excluded.name,bundle=excluded.bundle,grouped=excluded.grouped,
                    cpuCount=cpuCount+excluded.cpuCount,cpuSum=cpuSum+excluded.cpuSum,
                    cpuPeak=NULLIF(MAX(COALESCE(cpuPeak,-1),COALESCE(excluded.cpuPeak,-1)),-1),
                    cpuSeconds=CASE WHEN cpuSeconds IS NULL AND excluded.cpuSeconds IS NULL THEN NULL
                        ELSE COALESCE(cpuSeconds,0)+COALESCE(excluded.cpuSeconds,0) END,
                    memCount=memCount+excluded.memCount,memSum=memSum+excluded.memSum,memPeak=MAX(memPeak,excluded.memPeak),
                    cpuOutliers=cpuOutliers+excluded.cpuOutliers,memOutliers=memOutliers+excluded.memOutliers,
                    observedSeconds=CASE WHEN observedSeconds IS NULL AND excluded.observedSeconds IS NULL THEN NULL
                        ELSE COALESCE(observedSeconds,0)+COALESCE(excluded.observedSeconds,0) END
                """)
            defer { sqlite3_finalize(statement) }
            let cap = try prepare("""
                DELETE FROM application_minutes WHERE minute=? AND app NOT IN (
                    SELECT app FROM application_minutes WHERE minute=?
                    ORDER BY (cpuOutliers+memOutliers>0) DESC, grouped DESC,
                        (memPeak / MAX(1,?)) + COALESCE(cpuPeak,0) DESC, app LIMIT ?
                )
                """)
            defer { sqlite3_finalize(cap) }
            for (minute, records) in pendingApps {
                for record in records {
                    sqlite3_reset(statement)
                    sqlite3_clear_bindings(statement)
                    sqlite3_bind_int64(statement, 1, minute)
                    bind(statement, 2, record.id)
                    bind(statement, 3, record.identity.name)
                    if let bundle = record.identity.bundleID { bind(statement, 4, bundle) }
                    sqlite3_bind_int(statement, 5, record.identity.isApplication ? 1 : 0)
                    sqlite3_bind_int64(statement, 6, Int64(record.cpuSamples))
                    sqlite3_bind_double(statement, 7, record.cpuSum)
                    if let peak = record.cpuPeak { sqlite3_bind_double(statement, 8, peak) }
                    if let seconds = record.cpuSeconds { sqlite3_bind_double(statement, 9, seconds) }
                    sqlite3_bind_int64(statement, 10, Int64(record.memorySamples))
                    sqlite3_bind_double(statement, 11, record.memorySum)
                    sqlite3_bind_double(statement, 12, record.memoryPeak)
                    sqlite3_bind_int64(statement, 13, Int64(record.cpuOutliers))
                    sqlite3_bind_int64(statement, 14, Int64(record.memoryOutliers))
                    if let seconds = record.observedSeconds { sqlite3_bind_double(statement, 15, seconds) }
                    guard sqlite3_step(statement) == SQLITE_DONE else { throw error("Save application history") }
                }
                sqlite3_reset(cap)
                sqlite3_bind_int64(cap, 1, minute)
                sqlite3_bind_int64(cap, 2, minute)
                sqlite3_bind_double(cap, 3, Double(physicalMemory))
                sqlite3_bind_int(cap, 4, Int32(Self.appMinuteLimit))
                guard sqlite3_step(cap) == SQLITE_DONE else { throw error("Trim application history") }
            }
        }
    }

    private func pruneArchive(now: Date) throws {
        let cutoff = now.timeIntervalSince1970 - Double(retentionDays * 86_400)
        let applicationCutoff = max(cutoff, now.timeIntervalSince1970 - 7 * 86_400)
        let activityCutoff = max(cutoff, now.timeIntervalSince1970 - 14 * 86_400)
        for (sql, value) in [
            ("DELETE FROM diagnostic_events WHERE end < ?", cutoff),
            ("DELETE FROM run_events WHERE t < ?", activityCutoff),
            ("DELETE FROM application_minutes WHERE minute < ?", floor(applicationCutoff / 60))
        ] {
            let statement = try prepare(sql)
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_double(statement, 1, value)
            guard sqlite3_step(statement) == SQLITE_DONE else { throw error("Archive retention") }
        }
    }

    func events(from: Date, through: Date, kind: DiagnosticKind? = nil, phase: EventPhase? = nil,
                level: DiagnosticLevel? = nil, before: (Date, UUID)? = nil) async throws -> [DiagnosticEvent] {
        try await perform {
            if let failure = self.failure { throw failure }
            try self.open()
            // An open episode overlaps any later interval up to the query's end.
            var filter = "start <= ? AND (end IS NULL OR end >= ?)"
            if kind != nil { filter += " AND kind = ?" }
            if phase != nil { filter += " AND phase = ?" }
            if level != nil { filter += " AND level = ?" }
            if before != nil { filter += " AND (start,id) < (?,?)" }
            return try self.loadEvents(condition: filter, limit: 250) { statement in
                sqlite3_bind_double(statement, 1, through.timeIntervalSince1970)
                sqlite3_bind_double(statement, 2, from.timeIntervalSince1970)
                var index: Int32 = 3
                if let kind { self.bind(statement, index, kind.rawValue); index += 1 }
                if let phase { self.bind(statement, index, phase.rawValue); index += 1 }
                if let level { sqlite3_bind_int(statement, index, Int32(level.rawValue)); index += 1 }
                if let before {
                    sqlite3_bind_double(statement, index, before.0.timeIntervalSince1970)
                    self.bind(statement, index + 1, before.1.uuidString)
                }
            }
        }
    }

    private func loadEvents(condition: String, limit: Int = 20, configure: (OpaquePointer) -> Void) throws -> [DiagnosticEvent] {
        let statement = try prepare("SELECT payload FROM diagnostic_events WHERE \(condition) ORDER BY start DESC,id DESC LIMIT \(limit)")
        defer { sqlite3_finalize(statement) }
        configure(statement)
        var results: [DiagnosticEvent] = []
        while try stepRow(statement) {
            guard let bytes = sqlite3_column_blob(statement, 0) else { throw error("Read event") }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
            results.append(try decode.decode(DiagnosticEvent.self, from: data))
        }
        return results
    }

    func applicationHistory(range: HistoryRange, id: String? = nil, resource: ApplicationResource = .cpu,
                            outliersOnly: Bool = false, includeRankings: Bool = true, now: Date = .now) async throws -> ApplicationHistory {
        try await perform {
            if let failure = self.failure { throw failure }
            try self.open()
            let end = now.timeIntervalSince1970
            let start = end - Double(range.rawValue)
            let rankings = includeRankings ? try self.applicationRankings(from: start, to: end, resource: resource, outliersOnly: outliersOnly) : []
            guard let id else { return ApplicationHistory(rankings: rankings, buckets: []) }
            let minutes = range == .week ? 30 : (range == .day ? 5 : 1)
            let statement = try self.prepare("""
                SELECT \(Self.aggregateColumns), (minute / \(minutes)) * \(minutes)
                FROM application_minutes WHERE app=? AND minute BETWEEN ? AND ?
                GROUP BY minute / \(minutes) ORDER BY 15
                """)
            defer { sqlite3_finalize(statement) }
            self.bind(statement, 1, id)
            self.bindMinutes(statement, offset: 2, from: start, to: end)
            var buckets: [ApplicationBucket] = []
            while try self.stepRow(statement) {
                let date = Date(timeIntervalSince1970: sqlite3_column_double(statement, 14) * 60)
                buckets.append(ApplicationBucket(date: date, aggregate: self.appRow(statement)))
            }
            let sessionRow = try self.prepare("""
                SELECT id,t,kind,note FROM run_events WHERE app=? AND t BETWEEN ? AND ?
                  AND kind IN ('appLaunch','appExit') ORDER BY t DESC LIMIT 100
                """)
            defer { sqlite3_finalize(sessionRow) }
            self.bind(sessionRow, 1, id)
            sqlite3_bind_double(sessionRow, 2, start)
            sqlite3_bind_double(sessionRow, 3, end)
            return ApplicationHistory(rankings: rankings, buckets: buckets, lifecycle: try self.eventRows(sessionRow))
        }
    }

    private static let aggregateColumns = """
        app,MAX(name),MAX(bundle),MAX(grouped),SUM(cpuCount),SUM(cpuSum),MAX(cpuPeak),SUM(cpuSeconds),
        SUM(memCount),SUM(memSum),MAX(memPeak),SUM(cpuOutliers),SUM(memOutliers),SUM(observedSeconds)
        """

    private func applicationRankings(from: TimeInterval, to: TimeInterval,
                                     resource: ApplicationResource, outliersOnly: Bool = false) throws -> [ApplicationAggregate] {
        let ordering = switch resource {
        case .cpu: "SUM(cpuSum)/NULLIF(SUM(cpuCount),0)"
        case .memory: "SUM(memSum)/NULLIF(SUM(memCount),0)"
        case .cpuTime: "SUM(cpuSeconds)"
        }
        let filter = outliersOnly ? (resource == .memory ? "HAVING SUM(memOutliers)>0" : "HAVING SUM(cpuOutliers)>0") : ""
        let statement = try prepare("""
            SELECT \(Self.aggregateColumns) FROM application_minutes WHERE minute BETWEEN ? AND ?
            GROUP BY app \(filter) ORDER BY \(ordering) DESC, app LIMIT 100
            """)
        defer { sqlite3_finalize(statement) }
        bindMinutes(statement, offset: 1, from: from, to: to)
        var rows: [ApplicationAggregate] = []
        while try stepRow(statement) { rows.append(appRow(statement)) }
        return rows
    }

    private func appRow(_ row: OpaquePointer) -> ApplicationAggregate {
        let identity = ApplicationIdentity(id: string(row, 0) ?? "", name: string(row, 1) ?? "",
                                           bundleID: string(row, 2), isApplication: sqlite3_column_int(row, 3) == 1)
        return ApplicationAggregate(identity: identity, cpuSamples: Int(sqlite3_column_int64(row, 4)),
                                    cpuSum: sqlite3_column_double(row, 5), cpuPeak: number(row, 6), cpuSeconds: number(row, 7),
                                    memorySamples: Int(sqlite3_column_int64(row, 8)), memorySum: sqlite3_column_double(row, 9),
                                    memoryPeak: sqlite3_column_double(row, 10), cpuOutliers: Int(sqlite3_column_int64(row, 11)),
                                    memoryOutliers: Int(sqlite3_column_int64(row, 12)), observedSeconds: number(row, 13))
    }

    private func bindMinutes(_ row: OpaquePointer, offset: Int32, from: TimeInterval, to: TimeInterval) {
        sqlite3_bind_int64(row, offset, Int64(floor(from / 60)))
        sqlite3_bind_int64(row, offset + 1, Int64(floor(to / 60)))
    }

    private func bind(_ row: OpaquePointer, _ column: Int32, _ value: String) {
        sqlite3_bind_text(row, column, value, -1, Self.textLifetime)
    }

    private func string(_ row: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(row, column).map { String(cString: $0) }
    }

    private func number(_ row: OpaquePointer, _ column: Int32) -> Double? {
        sqlite3_column_type(row, column) == SQLITE_NULL ? nil : sqlite3_column_double(row, column)
    }

    func validateExportDestination(_ destination: URL) throws {
        let store = url.standardizedFileURL.resolvingSymlinksInPath().path
        let target = destination.standardizedFileURL.resolvingSymlinksInPath().path
        guard ![store, store + "-wal", store + "-shm", store + "-journal"].contains(target) else {
            throw HistoryFailure(message: "Choose a destination outside the database files.")
        }
    }
}

extension HistoryStore {
    func report(range: HistoryRange, now: Date = .now) async throws -> SystemReport {
        try await perform {
            if let failure = self.failure { throw failure }
            try self.open()
            let start = now.addingTimeInterval(-Double(range.rawValue))
            let lower = start.timeIntervalSince1970
            let upper = now.timeIntervalSince1970
            var output = SystemReport(interval: ReportDates(start: start, end: now))
            let metrics = SystemReport.averageMetrics + SystemReport.otherMetrics
            let columnNames = metrics.map(\.rawValue).joined(separator: ",")
            let statement = try self.prepare("""
                SELECT t,segment,memoryPressure,netStart,netIn,netOut,netSeconds,\(columnNames)
                FROM samples WHERE t BETWEEN ? AND ? ORDER BY t,id
                """)
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_double(statement, 1, lower - 8)
            sqlite3_bind_double(statement, 2, upper)
            var prior: (date: Date, segment: String)?
            var coveredUntil = start
            while try self.stepRow(statement) {
                let timestamp = sqlite3_column_double(statement, 0)
                let date = Date(timeIntervalSince1970: timestamp)
                let segment = self.string(statement, 1) ?? ""
                if let prior, segment == prior.segment, date.timeIntervalSince(prior.date) <= 8 {
                    output.addGap(from: coveredUntil, to: prior.date)
                } else {
                    output.addGap(from: coveredUntil, to: date)
                }
                coveredUntil = max(coveredUntil, date)
                prior = (date, segment)
                guard timestamp >= lower else { continue }
                output.samples += 1
                output.pressure[Int(self.number(statement, 2) ?? 0), default: 0] += 1
                if let networkStart = self.number(statement, 3), networkStart >= lower,
                   let comparable = self.number(statement, 6) {
                    output.networkIn += self.number(statement, 4) ?? 0
                    output.networkOut += self.number(statement, 5) ?? 0
                    output.networkSeconds += comparable
                }
                for (index, metric) in metrics.enumerated() {
                    if let value = self.number(statement, Int32(7 + index)) { output.statistics[metric, default: ReportStatistic()].add(value) }
                }
            }
            output.addGap(from: coveredUntil, to: now)
            let events = try self.prepare("""
                SELECT kind,phase,COUNT(*) FROM diagnostic_events
                WHERE start <= ? AND (end IS NULL OR end >= ?) GROUP BY kind,phase ORDER BY kind,phase
                """)
            defer { sqlite3_finalize(events) }
            sqlite3_bind_double(events, 1, upper)
            sqlite3_bind_double(events, 2, lower)
            while try self.stepRow(events) {
                guard let kind = self.string(events, 0).flatMap(DiagnosticKind.init(rawValue:)),
                      let phase = self.string(events, 1).flatMap(EventPhase.init(rawValue:)) else { continue }
                output.eventCounts.append(ReportEventCount(kind: kind, phase: phase, count: Int(sqlite3_column_int64(events, 2))))
            }
            output.cpuRank = Array(try self.applicationRankings(from: lower, to: upper, resource: .cpuTime)
                .filter { $0.cpuSeconds != nil }.prefix(10))
            output.memoryRank = Array(try self.applicationRankings(from: lower, to: upper, resource: .memory)
                .filter { $0.averageMemory != nil }.prefix(10))
            return output
        }
    }

    func export(_ report: SystemReport, text language: AppLanguage?, to destination: URL) async throws {
        try await perform {
            try self.validateExportDestination(destination)
            let contents = language.map(report.text) ?? report.csv()
            try contents.write(to: destination, atomically: true, encoding: .utf8)
        }
    }
}

extension HistoryStore {
    func recordPower(_ observation: PowerObservation) {
        guard observation.date.timeIntervalSince1970.isFinite, observation.monotonic.isFinite,
              observation.cadence.isFinite, observation.cadence > 0 else { return }
        queue.async { [self] in
            if pendingPower.count >= 60 { pendingPower.removeFirst() }
            pendingPower.append((observation, segment))
        }
    }

    private func flushPower() throws {
        guard !pendingPower.isEmpty else { return }
        let row = try prepare("""
            INSERT INTO power_observations(t,mono,cadence,segment,watts)
            SELECT ?1,?2,?3,?4,?5 WHERE NOT EXISTS(
                SELECT 1 FROM power_observations WHERE t=?1 AND mono=?2 AND segment=?4
            )
            """)
        defer { sqlite3_finalize(row) }
        for (point, segment) in pendingPower {
            sqlite3_reset(row)
            sqlite3_clear_bindings(row)
            sqlite3_bind_double(row, 1, point.date.timeIntervalSince1970)
            sqlite3_bind_double(row, 2, point.monotonic)
            sqlite3_bind_double(row, 3, point.cadence)
            bind(row, 4, segment)
            if let watts = EnergyWindow.valid(point.watts) { sqlite3_bind_double(row, 5, watts) }
            guard sqlite3_step(row) == SQLITE_DONE else { throw error("Save power observation") }
        }
    }

    func energy(now: Date = .now) async throws -> EnergyReport {
        try await perform {
            try self.open()
            var result = EnergyReport(now: now)
            let row = try self.prepare("""
                SELECT t,mono,cadence,segment,watts FROM power_observations
                WHERE t BETWEEN ? AND ? ORDER BY t,id
                """)
            defer { sqlite3_finalize(row) }
            sqlite3_bind_double(row, 1, result.week.start.timeIntervalSince1970 - 20)
            sqlite3_bind_double(row, 2, now.timeIntervalSince1970)
            var previous: PowerObservation?
            var segment: String?
            while try self.stepRow(row) {
                let currentID = self.string(row, 3)
                let observation = PowerObservation(date: Date(timeIntervalSince1970: sqlite3_column_double(row, 0)),
                    monotonic: sqlite3_column_double(row, 1), cadence: sqlite3_column_double(row, 2),
                    watts: self.number(row, 4))
                if segment == currentID, previous?.date == observation.date, previous?.monotonic == observation.monotonic { continue }
                result.accept(observation, after: segment == currentID ? previous : nil)
                previous = observation
                segment = currentID
            }
            return result
        }
    }

    func recordRunEvent(_ kind: RunEventKind, note: String? = nil, app: String? = nil, date: Date = .now) {
        queue.async { [self] in
            attempt {
                try open()
                let row = try prepare("INSERT INTO run_events(t,kind,note,app) VALUES(?,?,?,?)")
                defer { sqlite3_finalize(row) }
                sqlite3_bind_double(row, 1, date.timeIntervalSince1970)
                bind(row, 2, kind.rawValue)
                if let note { bind(row, 3, String(note.prefix(180))) }
                if let app { bind(row, 4, app) }
                guard sqlite3_step(row) == SQLITE_DONE else { throw error("Save system event") }
                if sqlite3_last_insert_rowid(db) % 32 == 0 {
                    let cutoff = try prepare("""
                        DELETE FROM run_events WHERE t < ? OR id IN (
                            SELECT id FROM run_events ORDER BY id DESC LIMIT -1 OFFSET 4096)
                        """)
                    defer { sqlite3_finalize(cutoff) }
                    sqlite3_bind_double(cutoff, 1, date.timeIntervalSince1970 - 14 * 86_400)
                    guard sqlite3_step(cutoff) == SQLITE_DONE else { throw error("System event retention") }
                }
            }
        }
    }

    func runEvents(kind: RunEventKind?, now: Date = .now) async throws -> [RunEvent] {
        try await perform {
            try self.open()
            let filter = kind == nil ? "" : " AND kind = ?"
            let row = try self.prepare("SELECT id,t,kind,note FROM run_events WHERE t BETWEEN ? AND ?\(filter) ORDER BY t DESC,id DESC LIMIT 250")
            defer { sqlite3_finalize(row) }
            sqlite3_bind_double(row, 1, now.timeIntervalSince1970 - 14 * 86_400)
            sqlite3_bind_double(row, 2, now.timeIntervalSince1970)
            if let kind { self.bind(row, 3, kind.rawValue) }
            return try self.eventRows(row)
        }
    }

    private func eventRows(_ row: OpaquePointer) throws -> [RunEvent] {
        var result: [RunEvent] = []
        while try stepRow(row) {
            guard let kind = string(row, 2).flatMap(RunEventKind.init(rawValue:)) else { continue }
            result.append(RunEvent(id: sqlite3_column_int64(row, 0),
                                   date: Date(timeIntervalSince1970: sqlite3_column_double(row, 1)),
                                   kind: kind, note: string(row, 3)))
        }
        return result
    }
}

struct HistoryInventory: Sendable {
    let databaseBytes: UInt64
    let walBytes: UInt64
    let samples: Int
    let processMinutes: Int
    let events: Int
    let powerSamples: Int
    let first: Date?
    let last: Date?
    let covered: TimeInterval
}

extension HistoryStore {
    func inventory() async throws -> HistoryInventory {
        try await perform {
            try self.open()
            func length(_ suffix: String) -> UInt64 {
                let file = URL(fileURLWithPath: self.url.path + suffix)
                return UInt64(clamping: (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
            let row = try self.prepare("""
                WITH observations AS (
                    SELECT t, t-LAG(t) OVER (PARTITION BY segment ORDER BY t,id) AS elapsed FROM samples
                )
                SELECT count(*),min(t),max(t),COALESCE(SUM(CASE WHEN elapsed>0 AND elapsed<=8 THEN elapsed ELSE 0 END),0),
                   (SELECT count(*) FROM application_minutes), (SELECT count(*) FROM diagnostic_events)+(SELECT count(*) FROM run_events),
                   (SELECT count(*) FROM power_observations WHERE watts IS NOT NULL) FROM observations
                """)
            defer { sqlite3_finalize(row) }
            guard try self.stepRow(row) else { throw self.error("Read storage inventory") }
            return HistoryInventory(databaseBytes: length(""), walBytes: length("-wal"),
                                    samples: Int(sqlite3_column_int64(row, 0)), processMinutes: Int(sqlite3_column_int64(row, 4)),
                                    events: Int(sqlite3_column_int64(row, 5)), powerSamples: Int(sqlite3_column_int64(row, 6)),
                                    first: self.number(row, 1).map { Date(timeIntervalSince1970: $0) },
                                    last: self.number(row, 2).map { Date(timeIntervalSince1970: $0) }, covered: sqlite3_column_double(row, 3))
        }
    }

    func integrity() async throws -> [String] {
        try await perform {
            try self.open()
            return try Self.integrity(self.db)
        }
    }

    private static func integrity(_ database: OpaquePointer?) throws -> [String] {
        var row: OpaquePointer?
        guard sqlite3_prepare_v2(database, "PRAGMA integrity_check", -1, &row, nil) == SQLITE_OK else {
            throw HistoryFailure(message: "Cannot check the database.")
        }
        defer { sqlite3_finalize(row) }
        var result: [String] = []
        while true {
            switch sqlite3_step(row) {
            case SQLITE_ROW:
                if let value = sqlite3_column_text(row, 0) { result.append(String(cString: value)) }
            case SQLITE_DONE: return result
            default: throw HistoryFailure(message: "Database integrity check failed.")
            }
        }
    }

    func backup(to destination: URL) async throws {
        try await perform {
            try self.validateExportDestination(destination)
            try self.open()
            try self.flush()
            let temporary = destination.deletingLastPathComponent().appendingPathComponent(".parkmonitor-\(UUID().uuidString).sqlite3")
            defer { try? FileManager.default.removeItem(at: temporary) }
            var copy: OpaquePointer?
            do {
                defer { sqlite3_close(copy) }
                guard sqlite3_open_v2(temporary.path, &copy, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
                      let work = sqlite3_backup_init(copy, "main", self.db, "main") else { throw self.error("Create backup") }
                let step = sqlite3_backup_step(work, -1)
                let finished = sqlite3_backup_finish(work)
                guard step == SQLITE_DONE, finished == SQLITE_OK, try Self.integrity(copy) == ["ok"] else {
                    throw HistoryFailure(message: "A verified database backup could not be created.")
                }
            }
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
    }

    func clearHistory(before cutoff: Date) async throws {
        guard cutoff <= .now, cutoff.timeIntervalSince1970.isFinite else {
            throw HistoryFailure(message: "Choose a cutoff date at or before now.")
        }
        try await perform {
            try self.open()
            self.rollApplications()
            try self.flush()
            try self.exec("BEGIN IMMEDIATE")
            do {
                let seconds = cutoff.timeIntervalSince1970
                let deletions = [
                    ("DELETE FROM samples WHERE t < ?", seconds),
                    ("DELETE FROM power_observations WHERE t < ?", seconds),
                    ("DELETE FROM run_events WHERE t < ?", seconds),
                    ("DELETE FROM application_minutes WHERE minute < ?", floor(seconds / 60)),
                    ("DELETE FROM diagnostic_events WHERE end < ?", seconds)
                ]
                for (sql, value) in deletions {
                    let row = try self.prepare(sql)
                    defer { sqlite3_finalize(row) }
                    sqlite3_bind_double(row, 1, value)
                    guard sqlite3_step(row) == SQLITE_DONE else { throw self.error("Clear earlier data") }
                }
                try self.exec("COMMIT")
            } catch {
                try? self.exec("ROLLBACK")
                throw error
            }
        }
    }
}

struct MenuArchivedSample: Sendable {
    let date: Date
    let segment: Int
    let cpu: Double?
    let gpu: Double?
    let memory: Double?
}

extension HistoryStore {
    func menuTrend(now: Date = .now) async throws -> [MenuArchivedSample] {
        try await perform {
            try self.open()
            // Keep the actual last archived observation in each slot, including its timestamp.
            let row = try self.prepare("""
                WITH stride AS (
                    SELECT MAX(id) AS latest FROM samples WHERE t BETWEEN ? AND ?
                    GROUP BY segment, CAST(t/20 AS INTEGER)
                )
                SELECT t,segment,cpu,gpu,memory FROM stride JOIN samples ON samples.id=stride.latest
                ORDER BY t,id
                """)
            defer { sqlite3_finalize(row) }
            sqlite3_bind_double(row, 1, now.timeIntervalSince1970 - 3600)
            sqlite3_bind_double(row, 2, now.timeIntervalSince1970)
            var readings: [MenuArchivedSample] = []
            var segments: [String: Int] = [:]
            while try self.stepRow(row) {
                let segment = self.string(row, 1) ?? ""
                let value = segments[segment, default: segments.count]
                segments[segment] = value
                readings.append(MenuArchivedSample(date: Date(timeIntervalSince1970: sqlite3_column_double(row, 0)),
                                                  segment: value, cpu: self.number(row, 2),
                                                  gpu: self.number(row, 3), memory: self.number(row, 4)))
            }
            return readings
        }
    }
}
