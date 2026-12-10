import Darwin
import Foundation

struct APFSTopology: Sendable {
    struct Container: Identifiable, Sendable {
        let id: String
        let capacity: UInt64?
        let used: UInt64?
        let stores: [Store]
        let volumes: [Volume]
    }

    struct Store: Identifiable, Sendable {
        let id: String
        let physicalDisk: String?
        let capacity: UInt64?
    }

    struct Volume: Identifiable, Sendable {
        let id: String
        let name: String?
        let mount: String?
        let mounted: Bool?
        var mountKnown: Bool { mounted != nil }
        let used: UInt64?
    }

    let containers: [Container]

    static func decode(_ data: Data, physicalDisk: (String) -> String?) -> Self? {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let entries = root["Containers"] as? [[String: Any]] else { return nil }
        func bytes(_ value: Any?) -> UInt64? {
            guard let value = value as? NSNumber, value.doubleValue.isFinite, value.doubleValue >= 0 else { return nil }
            return value.uint64Value
        }
        let containers = entries.compactMap { row -> Container? in
            guard let id = row["ContainerReference"] as? String else { return nil }
            let stores = (row["PhysicalStores"] as? [[String: Any]] ?? []).compactMap { entry -> Store? in
                guard let part = entry["DeviceIdentifier"] as? String else { return nil }
                return Store(id: part, physicalDisk: physicalDisk(part), capacity: bytes(entry["Size"]))
            }
            let volumes = (row["Volumes"] as? [[String: Any]] ?? []).compactMap { entry -> Volume? in
                guard let volume = entry["DeviceIdentifier"] as? String else { return nil }
                let mount = entry["MountPoint"] as? String
                return Volume(id: volume, name: entry["Name"] as? String, mount: mount.flatMap { $0.isEmpty ? nil : $0 },
                              mounted: mount.map { !$0.isEmpty } ?? (entry["Mounted"] as? Bool),
                              used: bytes(entry["CapacityInUse"]))
            }
            let capacity = bytes(row["CapacityCeiling"])
            let remaining = bytes(row["CapacityFree"])
            let used = bytes(row["CapacityInUse"]) ?? capacity.flatMap { total in
                remaining.flatMap { $0 <= total ? total - $0 : nil }
            }
            return Container(id: id, capacity: capacity, used: used, stores: stores, volumes: volumes)
        }
        return entries.isEmpty || !containers.isEmpty ? Self(containers: containers) : nil
    }

    static func read() -> Self? {
        guard let data = diskutil(["apfs", "list", "-plist"]) else { return nil }
        return decode(data, physicalDisk: DeviceReader.wholeDisk)
    }

    private static func diskutil(_ arguments: [String]) -> Data? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = output
        do { try process.run() } catch { return nil }
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 4, execute: deadline)
        defer { deadline.cancel() }
        var buffer = Data()
        let limit = 2_097_152
        while buffer.count <= limit {
            guard let data = try? output.fileHandleForReading.read(upToCount: 32_768), !data.isEmpty else { break }
            buffer.append(data)
        }
        if buffer.count > limit, process.isRunning { process.terminate() }
        process.waitUntilExit()
        return process.terminationStatus == 0 && buffer.count <= limit ? buffer : nil
    }
}

struct ScanSize: Equatable, Sendable {
    var logical: UInt64 = 0
    var allocated: UInt64 = 0

    mutating func add(_ value: Self) {
        let (logical, logicalOverflow) = self.logical.addingReportingOverflow(value.logical)
        let (allocated, allocatedOverflow) = self.allocated.addingReportingOverflow(value.allocated)
        self.logical = logicalOverflow ? UInt64.max : logical
        self.allocated = allocatedOverflow ? UInt64.max : allocated
    }
}

struct SpaceEntry: Identifiable, Equatable, Sendable {
    let path: String
    let size: ScanSize
    var id: String { path }
}

enum SpaceOrder: String, CaseIterable, Identifiable, Sendable {
    case allocated, logical, name
    var id: Self { self }

    func title(_ lang: AppLanguage) -> String {
        switch self {
        case .allocated: lang("磁盘块占用", "Allocated blocks")
        case .logical: lang("逻辑大小", "Logical size")
        case .name: lang("名称", "Name")
        }
    }

    func precedes(_ first: SpaceEntry, _ second: SpaceEntry) -> Bool {
        switch self {
        case .allocated:
            if first.size.allocated != second.size.allocated { return first.size.allocated > second.size.allocated }
        case .logical:
            if first.size.logical != second.size.logical { return first.size.logical > second.size.logical }
        case .name:
            let comparison = first.path.localizedStandardCompare(second.path)
            if comparison != .orderedSame { return comparison == .orderedAscending }
        }
        return first.path < second.path
    }
}

struct SpaceSearch: Sendable {
    let keyword: String
    let order: SpaceOrder
    static let displayLimit = 200

    init?(keyword: String, order: SpaceOrder) {
        let cleaned = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        self.keyword = cleaned
        self.order = order
    }
}

struct SpaceMatches: Sendable {
    let request: SpaceSearch
    var count = 0
    var entries: [SpaceEntry] = []

    mutating func add(_ entry: SpaceEntry) {
        count += 1
        keep(entry, in: &entries, order: request.order, limit: SpaceSearch.displayLimit)
    }
}

struct SpaceScanReport: Sendable {
    var matches: SpaceMatches?
    var total = ScanSize()
    var folders: [SpaceEntry] = []
    var files: [SpaceEntry] = []
    var logicalFolders: [SpaceEntry] = []
    var logicalFiles: [SpaceEntry] = []
    var types: [String: ScanSize] = [:]
    var visited = 0
    var permissionOrIOErrors = 0
    var symlinks = 0
    var duplicateLinks = 0
    var otherVolume = 0
    var limited = 0
    var cancelled = false
}

final class SpaceScanControl: @unchecked Sendable {
    private let condition = NSCondition()
    private var paused = false
    private var cancelled = false

    func setPaused(_ value: Bool) {
        condition.lock()
        paused = value
        condition.broadcast()
        condition.unlock()
    }

    func cancel() {
        condition.lock()
        cancelled = true
        condition.broadcast()
        condition.unlock()
    }

    func proceed() -> Bool {
        condition.lock()
        defer { condition.unlock() }
        while paused && !cancelled { condition.wait() }
        return !cancelled
    }
}

struct SpaceScanProgress: Sendable {
    let visited: Int
    let total: ScanSize
}

final class SpaceScanner {
    private struct Inode: Hashable {
        let disk: dev_t
        let number: ino_t
    }

    private let control: SpaceScanControl
    private let publish: (SpaceScanProgress) -> Void
    private let search: SpaceSearch?
    private var report = SpaceScanReport()
    private var seenLinks: Set<Inode> = []
    private var rootDevice: dev_t = 0
    private var lastPublish = ContinuousClock.now
    private let limit = 150

    init(control: SpaceScanControl, search: SpaceSearch? = nil, progress: @escaping (SpaceScanProgress) -> Void = { _ in }) {
        self.control = control
        self.search = search
        self.publish = progress
        report.matches = search.map { SpaceMatches(request: $0) }
    }

    func read(_ root: URL) throws -> SpaceScanReport {
        guard control.proceed() else { report.cancelled = true; return report }
        let descriptor = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0 else {
            let code = errno
            close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        rootDevice = attributes.st_dev
        _ = visit(descriptor, relative: "", depth: 0)
        return report
    }

    private func visit(_ descriptor: Int32, relative: String, depth: Int) -> ScanSize {
        guard let directory = fdopendir(descriptor) else {
            close(descriptor)
            report.permissionOrIOErrors += 1
            return ScanSize()
        }
        defer { closedir(directory) }
        var subtotal = ScanSize()
        while report.visited % 16 != 0 || control.proceed() {
            errno = 0
            guard let item = readdir(directory) else {
                if errno != 0 { report.permissionOrIOErrors += 1 }
                return subtotal
            }
            withUnsafePointer(to: &item.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { name in
                    guard let component = String(validatingUTF8: name) else { report.limited += 1; return }
                    guard component != ".", component != ".." else { return }
                    report.visited += 1
                    let path = relative.isEmpty ? component : relative + "/" + component
                    let fileType = Int32(item.pointee.d_type)
                    let matches = search.map { path.localizedCaseInsensitiveContains($0.keyword) } ?? false
                    if search != nil, fileType != DT_UNKNOWN && fileType != DT_DIR && fileType != DT_LNK && !matches { return }
                    subtotal.add(inspect(descriptor, name: name, component: component, relative: path, depth: depth, matches: matches))
                }
            }
            if report.visited % 16 == 0 && lastPublish.duration(to: .now) >= .milliseconds(180) {
                publish(SpaceScanProgress(visited: report.visited, total: report.total))
                lastPublish = .now
            }
        }
        report.cancelled = true
        return subtotal
    }

    private func inspect(_ parent: Int32, name: UnsafePointer<CChar>, component: String, relative: String, depth: Int,
                         matches: Bool) -> ScanSize {
        var metadata = stat()
        guard fstatat(parent, name, &metadata, AT_SYMLINK_NOFOLLOW) == 0 else {
            report.permissionOrIOErrors += 1
            return ScanSize()
        }
        let mode = metadata.st_mode & S_IFMT
        if mode == S_IFLNK { report.symlinks += 1; return ScanSize() }
        if metadata.st_dev != rootDevice { report.otherVolume += 1; return ScanSize() }
        if mode == S_IFDIR {
            guard depth < 96 else { report.limited += 1; return ScanSize() }
            let child = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard child >= 0 else { report.permissionOrIOErrors += 1; return ScanSize() }
            var checked = stat()
            guard fstat(child, &checked) == 0, checked.st_dev == rootDevice, checked.st_ino == metadata.st_ino else {
                close(child)
                report.permissionOrIOErrors += 1
                return ScanSize()
            }
            let size = visit(child, relative: relative, depth: depth + 1)
            if search != nil { return size }
            let entry = SpaceEntry(path: relative, size: size)
            keep(entry, in: &report.folders, order: .allocated, limit: limit)
            keep(entry, in: &report.logicalFolders, order: .logical, limit: limit)
            return size
        }
        guard mode == S_IFREG else { return ScanSize() }
        let blocks = UInt64(clamping: metadata.st_blocks)
        let size = ScanSize(logical: UInt64(clamping: metadata.st_size), allocated: min(blocks, UInt64.max / 512) * 512)
        if search != nil {
            if matches { report.matches?.add(SpaceEntry(path: relative, size: size)) }
            return ScanSize()
        }
        if metadata.st_nlink > 1 {
            let inode = Inode(disk: metadata.st_dev, number: metadata.st_ino)
            if seenLinks.contains(inode) { report.duplicateLinks += 1; return ScanSize() }
            guard seenLinks.count < 250_000 else { report.limited += 1; return ScanSize() }
            seenLinks.insert(inode)
        }
        report.total.add(size)
        let fileExtension = (component as NSString).pathExtension.lowercased()
        let category = fileExtension.isEmpty || fileExtension.count > 20
            ? "" : (report.types[fileExtension] != nil || report.types.count < 500 ? fileExtension : "*")
        report.types[category, default: ScanSize()].add(size)
        let entry = SpaceEntry(path: relative, size: size)
        keep(entry, in: &report.files, order: .allocated, limit: limit)
        keep(entry, in: &report.logicalFiles, order: .logical, limit: limit)
        return size
    }
}

private func keep(_ entry: SpaceEntry, in list: inout [SpaceEntry], order: SpaceOrder, limit: Int) {
    func before(_ other: SpaceEntry) -> Bool { order.precedes(entry, other) }
    if list.count == limit, let last = list.last, !before(last) { return }
    var lower = 0
    var upper = list.count
    while lower < upper {
        let mid = (lower + upper) / 2
        if before(list[mid]) { upper = mid } else { lower = mid + 1 }
    }
    list.insert(entry, at: lower)
    if list.count > limit { list.removeLast() }
}

actor APFSInventory {
    static let shared = APFSInventory()
    private var lastRead: ContinuousClock.Instant?
    private var cached: APFSTopology?
    private var pending: Task<APFSTopology?, Never>?

    func read(force: Bool = false) async -> APFSTopology? {
        if let pending { return await pending.value }
        if !force, let lastRead, lastRead.duration(to: .now) < .seconds(90) { return cached }
        let task = Task.detached(priority: .utility) { APFSTopology.read() }
        pending = task
        let value = await task.value
        cached = value
        lastRead = .now
        pending = nil
        return value
    }
}
