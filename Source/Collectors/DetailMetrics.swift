import Darwin
import Foundation
import IOKit
import IOKit.storage

enum CoreKind: String, CaseIterable {
    case performance = "性能核心"
    case efficiency = "能效核心"
    case unknown = "分类不可用"
}

struct DeviceInfo {
    let name = Host.current().localizedName
    let model = readSysctlString("hw.model")
    let chip = readSysctlString("machdep.cpu.brand_string")
    let memory = ProcessInfo.processInfo.physicalMemory
    let system: String = {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }()
    let cores: [Int: CoreKind] = {
        let root = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard root != 0 else { return [:] }
        defer { IOObjectRelease(root) }
        var children: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(root, kIODeviceTreePlane, &children) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(children) }
        var topology: [Int: CoreKind] = [:]
        while case let child = IOIteratorNext(children), child != 0 {
            defer { IOObjectRelease(child) }
            guard let data = registryProperty(child, "cluster-type") as? Data,
                  let index = (registryProperty(child, "logical-cpu-id") as? NSNumber)?.intValue else { continue }
            switch data.first {
            case 80: topology[index] = .performance
            case 69: topology[index] = .efficiency
            default: continue
            }
        }
        guard Set(topology.keys) == Set(0..<ProcessInfo.processInfo.processorCount) else { return [:] }
        return topology
    }()
}

struct ExternalVolume: Identifiable {
    let url: URL
    let name: String
    let space: DiskSpace?
    var id: URL { url }
}

struct ProcessCounters {
    let start: UInt64
    let ticks: UInt64
    let footprint: UInt64

    var cpuSeconds: Double? {
        Self.nanosecondsPerTick.map { Double(ticks) * $0 / 1_000_000_000 }
    }

    func cpu(since old: Self, elapsed: TimeInterval,
             nanosecondsPerTick: Double? = Self.nanosecondsPerTick) -> Double? {
        guard let nanosecondsPerTick, elapsed.isFinite, elapsed > 0, start == old.start, ticks >= old.ticks else { return nil }
        return Double(ticks - old.ticks) * nanosecondsPerTick / (elapsed * 1_000_000_000)
    }

    static let nanosecondsPerTick: Double? = {
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { return nil }
        return Double(timebase.numer) / Double(timebase.denom)
    }()
}

struct ProcessReading: Identifiable, Sendable {
    let id: pid_t
    let name: String
    let cpu: Double?
    let memory: UInt64
    var lifetimeSeconds: Double?
    var start: UInt64 = 0
    var runningSeconds: Double?
    var executable: String?
    var historyID: ProcessIdentity { ProcessIdentity(pid: id, start: start) }
}

struct DetailMetrics {
    let cores: [CPULoadTicks]?
    let volumes: [ExternalVolume]?
}

func processName(_ id: pid_t) -> String {
    var name = [UInt8](repeating: 0, count: 1024)
    let count = name.withUnsafeMutableBytes { proc_name(id, $0.baseAddress, UInt32($0.count)) }
    return count > 0 ? String(decoding: name.prefix { $0 != 0 }, as: UTF8.self) : "PID \(id)"
}

private func registryProperty(_ entry: io_registry_entry_t, _ name: String) -> Any? {
    IORegistryEntryCreateCFProperty(entry, name as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
}

private func forEachService(_ className: String, visit: (io_service_t) -> Void) -> Bool {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS else {
        return false
    }
    defer { IOObjectRelease(iterator) }
    while case let service = IOIteratorNext(iterator), service != 0 {
        defer { IOObjectRelease(service) }
        visit(service)
    }
    return true
}

final class DetailReader {
    private var processIDs: [pid_t] = []

    func read(host: host_t, scan: Bool) -> DetailMetrics {
        DetailMetrics(cores: readCores(host), volumes: scan ? readVolumes() : nil)
    }

    private func readCores(_ host: host_t) -> [CPULoadTicks]? {
        var count: natural_t = 0
        var data: processor_info_array_t?
        var length: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &data, &length) == KERN_SUCCESS,
              let data else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: data)),
                          vm_size_t(Int(length) * MemoryLayout<integer_t>.stride))
        }
        let states = Int(CPU_STATE_MAX)
        guard count > 0, Int(length) >= Int(count) * states else { return nil }
        return (0..<Int(count)).map { index in
            let start = index * states
            return CPULoadTicks(user: UInt32(bitPattern: data[start + Int(CPU_STATE_USER)]),
                                system: UInt32(bitPattern: data[start + Int(CPU_STATE_SYSTEM)]),
                                nice: UInt32(bitPattern: data[start + Int(CPU_STATE_NICE)]),
                                idle: UInt32(bitPattern: data[start + Int(CPU_STATE_IDLE)]))
        }
    }

    func readGPU() -> Double? {
        var readings: [Double] = []
        _ = forEachService("IOAccelerator") { service in
            guard let statistics = registryProperty(service, "PerformanceStatistics") as? NSDictionary,
                  let usage = (statistics["Device Utilization %"] as? NSNumber)?.doubleValue,
                  (0...100).contains(usage) else { return }
            readings.append(usage / 100)
        }
        // This registry property has no stable contract. Only show a known single-device reading.
        return readings.count == 1 ? readings.first : nil
    }

    func readDiskIO() -> [UInt64: IOCounters]? {
        var counters: [UInt64: IOCounters] = [:]
        let success = forEachService("IOBlockStorageDriver") { service in
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS,
                  let statistics = registryProperty(service, "Statistics") as? NSDictionary,
                  let read = statistics["Bytes (Read)"] as? NSNumber,
                  let written = statistics["Bytes (Write)"] as? NSNumber else { return }
            counters[id] = IOCounters(received: read.uint64Value, sent: written.uint64Value)
        }
        return success && !counters.isEmpty ? counters : nil
    }

    private func readVolumes() -> [ExternalVolume]? {
        let keys: Set<URLResourceKey> = [.volumeIsInternalKey, .volumeIsLocalKey, .volumeLocalizedNameKey]
        guard let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys),
                                                                 options: [.skipHiddenVolumes]) else { return nil }
        return volumes.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.volumeIsInternal == false, values.volumeIsLocal == true else { return nil }
            return ExternalVolume(url: url, name: values.volumeLocalizedName ?? url.lastPathComponent,
                                  space: SystemMetrics.diskSpace(at: url.path))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func readProcesses() -> [pid_t: ProcessCounters]? {
        let expected = Int(proc_listallpids(nil, 0))
        guard expected > 0 else { return nil }
        if processIDs.count < expected + 64 {
            processIDs = [pid_t](repeating: 0, count: expected + 128)
        }
        let count = processIDs.withUnsafeMutableBytes { Int(proc_listallpids($0.baseAddress, Int32($0.count))) }
        guard count > 0, count < processIDs.count else { return nil }
        var readings: [pid_t: ProcessCounters] = [:]
        readings.reserveCapacity(count)
        for id in processIDs.prefix(count) where id > 0 {
            if let reading = Self.processCounters(id) { readings[id] = reading }
        }
        return readings.isEmpty ? nil : readings
    }

    static func processCounters(_ pid: pid_t) -> ProcessCounters? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard result == 0 else { return nil }
        // ri_user_time and ri_system_time use Mach ticks on Apple silicon.
        return ProcessCounters(start: usage.ri_proc_start_abstime,
                               ticks: usage.ri_user_time + usage.ri_system_time,
                               footprint: usage.ri_phys_footprint)
    }
}
