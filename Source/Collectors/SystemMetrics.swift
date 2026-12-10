import Darwin
import Foundation
import IOKit

struct CPULoadTicks {
    let user: UInt32
    let system: UInt32
    let nice: UInt32
    let idle: UInt32

    func usage(since previous: Self) -> Double? {
        func delta(_ value: UInt32, _ old: UInt32) -> UInt64? {
            // Preserve actual 32-bit wrap and discard a reset from an ordinary counter value.
            guard value >= old || (old > 0xf000_0000 && value < 0x1000_0000) else { return nil }
            return UInt64(value &- old)
        }
        guard let user = delta(user, previous.user), let system = delta(system, previous.system),
              let nice = delta(nice, previous.nice), let idle = delta(idle, previous.idle) else { return nil }
        let busy = user + system + nice
        let total = busy + idle
        return total > 0 ? Double(busy) / Double(total) : nil
    }
}

enum MemoryPressure: Int {
    case normal = 1
    case warning = 2
    case critical = 4

    var title: String {
        switch self {
        case .normal: "正常"
        case .warning: "偏高"
        case .critical: "严重"
        }
    }
}

struct MemoryUsage {
    let total: UInt64
    let application: UInt64
    let wired: UInt64
    let compressed: UInt64
    let cached: UInt64
    let free: UInt64
    let swap: UInt64?
    let pressure: MemoryPressure?

    private var categorized: UInt64 { application + wired + compressed }
    var used: UInt64 {
        max(categorized, total - min(total, cached + free))
    }
    var otherUsed: UInt64 { used - categorized }
    var fraction: Double { Double(used) / Double(total) }
}

struct DiskSpace {
    let total: UInt64
    let available: UInt64
    var used: UInt64 { total - available }
    var fraction: Double { Double(used) / Double(total) }
}

struct IOCounters {
    let received: UInt64
    let sent: UInt64

    func delta(since old: Self) -> Self? {
        guard received >= old.received, sent >= old.sent else { return nil }
        return Self(received: received - old.received, sent: sent - old.sent)
    }
}

struct Throughput {
    let incoming: Double
    let outgoing: Double

    init?(delta: IOCounters?, elapsed: TimeInterval) {
        guard let delta, elapsed.isFinite, elapsed > 0 else { return nil }
        incoming = Double(delta.received) / elapsed
        outgoing = Double(delta.sent) / elapsed
    }
}

func counterDelta<Key>(current: [Key: IOCounters], previous: [Key: IOCounters]) -> IOCounters? {
    guard !current.isEmpty, current.keys == previous.keys else { return nil }
    var received: UInt64 = 0
    var sent: UInt64 = 0
    for (id, counters) in current {
        guard let old = previous[id], let change = counters.delta(since: old) else { return nil }
        let (nextReceived, badReceive) = received.addingReportingOverflow(change.received)
        let (nextSent, badSend) = sent.addingReportingOverflow(change.sent)
        guard !badReceive && !badSend else { return nil }
        received = nextReceived
        sent = nextSent
    }
    return IOCounters(received: received, sent: sent)
}

struct RawMetrics {
    let cpu: CPULoadTicks?
    let memory: MemoryUsage?
    let disk: DiskSpace?
    let network: [String: IOCounters]?
    var details: DetailMetrics?
    var hardware: HardwareMetrics?
    var gpu: Double?
    var gpuMeasuredAt: TimeInterval?
    var diskMeasuredAt: TimeInterval?
    var diskRate: Throughput?
    var applications: ApplicationSnapshot?
}

final class SystemMetrics {
    private let host = mach_host_self()
    private let pageSize: UInt64 = UInt64(vm_kernel_page_size)
    private let physicalMemory = ProcessInfo.processInfo.physicalMemory
    private var networkBuffer: [UInt8] = [UInt8](repeating: 0, count: 32_768)
    private let detailReader = DetailReader()
    private let applicationReader = ApplicationReader()
    private var volumesAt: TimeInterval?
    private let memoryPressure = MemoryPressureObserver()
    private let hardware = HardwareReader()
    private var gpuAt: TimeInterval?
    private var cachedGPU: Double?
    private var diskAt: TimeInterval?
    private var diskCounters: [UInt64: IOCounters]?
    private var cachedDiskRate: Throughput?

    func reset() {
        hardware.reset()
        applicationReader.reset()
        volumesAt = nil
        gpuAt = nil
        cachedGPU = nil
        diskAt = nil
        diskCounters = nil
        cachedDiskRate = nil
    }

    deinit {
        mach_port_deallocate(mach_task_self_, host)
    }

    func read(detail: Bool, scan: Bool) -> RawMetrics {
        var result = RawMetrics(cpu: readCPU(), memory: readMemory(), disk: Self.diskSpace(at: "/"), network: readNetwork())
        let time = Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e9
        if gpuAt.map({ time - $0 >= 2.8 }) ?? true {
            cachedGPU = detailReader.readGPU()
            gpuAt = time
        }
        if detail {
            let volumes = volumesAt.map { time - $0 >= 15 } ?? true
            result.details = detailReader.read(host: host, scan: volumes)
            if volumes { volumesAt = time }
        }
        if scan { result.applications = applicationReader.read(detailReader.readProcesses(), at: time) }
        if diskAt.map({ time - $0 >= (detail ? 0.85 : 4.8) }) ?? true {
            let current = detailReader.readDiskIO()
            if let diskAt, time - diskAt <= 16, let diskCounters, let current {
                cachedDiskRate = Throughput(delta: counterDelta(current: current, previous: diskCounters), elapsed: time - diskAt)
            } else {
                cachedDiskRate = nil
            }
            diskCounters = current
            diskAt = time
        }
        result.hardware = hardware.read(at: time, detailed: detail)
        result.gpu = cachedGPU
        result.gpuMeasuredAt = gpuAt
        result.diskMeasuredAt = diskAt
        result.diskRate = cachedDiskRate
        return result
    }

    private func readCPU() -> CPULoadTicks? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        return CPULoadTicks(user: user, system: system, nice: nice, idle: idle)
    }

    private func readMemory() -> MemoryUsage? {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, pageSize > 0 else { return nil }
        let internalPages = UInt64(info.internal_page_count)
        let purgeablePages = UInt64(info.purgeable_count)
        let application = (internalPages - min(internalPages, purgeablePages)) * pageSize
        let wired = UInt64(info.wire_count) * pageSize
        let compressed = UInt64(info.compressor_page_count) * pageSize
        guard physicalMemory > 0, application + wired + compressed <= physicalMemory else { return nil }
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        let swapStatus = sysctlbyname("vm.swapusage", &swap, &size, nil, 0)
        let pressure: Int32? = readSysctl("kern.memorystatus_vm_pressure_level", initial: 0)
        return MemoryUsage(total: physicalMemory, application: application, wired: wired, compressed: compressed,
                           cached: (UInt64(info.external_page_count) + purgeablePages) * pageSize,
                           free: UInt64(info.free_count) * pageSize,
                           swap: swapStatus == 0 ? swap.xsu_used : nil,
                           pressure: pressure.flatMap { MemoryPressure(rawValue: Int($0)) } ?? memoryPressure.level)
    }

    static func diskSpace(at path: String) -> DiskSpace? {
        var info = statfs()
        guard statfs(path, &info) == 0, info.f_blocks > 0, info.f_bsize > 0 else { return nil }
        let total = info.f_blocks * UInt64(info.f_bsize)
        let available = min(total, info.f_bavail * UInt64(info.f_bsize))
        return DiskSpace(total: total, available: available)
    }

    private func readNetwork() -> [String: IOCounters]? {
        var mib = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        // The required buffer can grow if an interface appears between the two calls.
        for _ in 0..<2 {
            var length = networkBuffer.count
            let status = networkBuffer.withUnsafeMutableBytes {
                sysctl(&mib, u_int(mib.count), $0.baseAddress, &length, nil, 0)
            }
            if status == 0 {
                return networkBuffer.withUnsafeBytes { buffer in
                    Self.interfaceCounters(in: UnsafeRawBufferPointer(rebasing: buffer[..<length]))
                }
            }
            guard errno == ENOMEM else { return nil }
            var required = 0
            guard sysctl(&mib, u_int(mib.count), nil, &required, nil, 0) == 0, required > 0 else { return nil }
            networkBuffer = [UInt8](repeating: 0, count: max(required + 4096, networkBuffer.count * 2))
        }
        return nil
    }

    private static func interfaceCounters(in buffer: UnsafeRawBufferPointer) -> [String: IOCounters]? {
        var counters: [String: IOCounters] = [:]
        var offset = 0
        // Routing messages start with a native UInt16 length, a version byte and a type byte.
        while offset < buffer.count {
            let remaining = buffer.count - offset
            guard remaining >= 4 else { return nil }
            let length = Int(buffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
            guard length >= 4, length <= remaining else { return nil }
            if buffer[offset + 2] == RTM_VERSION, buffer[offset + 3] == RTM_IFINFO2 {
                guard length >= MemoryLayout<if_msghdr2>.size else { return nil }
                let header = buffer.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                let address = UnsafeRawBufferPointer(rebasing: buffer[(offset + MemoryLayout<if_msghdr2>.size)..<(offset + length)])
                if let name = interfaceName(header, address: address) {
                    counters[name] = IOCounters(received: header.ifm_data.ifi_ibytes, sent: header.ifm_data.ifi_obytes)
                }
            }
            offset += length
        }
        return counters
    }

    private static func interfaceName(_ header: if_msghdr2, address: UnsafeRawBufferPointer) -> String? {
        guard header.ifm_flags & IFF_UP != 0, header.ifm_flags & IFF_RUNNING != 0,
              header.ifm_flags & IFF_LOOPBACK == 0 else { return nil }
        let type = header.ifm_data.ifi_type
        guard type == IFT_ETHER || type == IFT_CELLULAR else { return nil }
        let name: String
        if header.ifm_addrs == RTA_IFP, address.count >= 8, address[1] == AF_LINK,
           address[5] > 0, 8 + Int(address[5]) <= address.count {
            // sockaddr_dl carries the interface name directly in RTM_IFINFO2 replies.
            name = String(decoding: address[8..<(8 + Int(address[5]))], as: UTF8.self)
        } else {
            var nameBuffer = [CChar](repeating: 0, count: Int(IFNAMSIZ))
            guard if_indextoname(UInt32(header.ifm_index), &nameBuffer) != nil else { return nil }
            name = String(decoding: nameBuffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        }
        guard type == IFT_CELLULAR || name.hasPrefix("en") else { return nil }
        return name
    }
}

func readSysctl<T>(_ name: String, initial: T) -> T? {
    var value = initial
    var size = MemoryLayout<T>.size
    return withUnsafeMutableBytes(of: &value) {
        sysctlbyname(name, $0.baseAddress, &size, nil, 0)
    } == 0 && size == MemoryLayout<T>.size ? value : nil
}

func readSysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
    var value = [UInt8](repeating: 0, count: size)
    let status = value.withUnsafeMutableBytes {
        sysctlbyname(name, $0.baseAddress, &size, nil, 0)
    }
    return status == 0 ? String(decoding: value.prefix { $0 != 0 }, as: UTF8.self) : nil
}

private final class MemoryPressureObserver {
    private let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical],
                                                                 queue: .global(qos: .utility))
    private let lock = NSLock()
    private var lastLevel: MemoryPressure?

    var level: MemoryPressure? { lock.withLock { lastLevel } }

    init() {
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let event = self.source.data
            let level: MemoryPressure?
            if event.contains(.critical) {
                level = .critical
            } else if event.contains(.warning) {
                level = .warning
            } else {
                level = event.contains(.normal) ? .normal : nil
            }
            self.lock.withLock { self.lastLevel = level }
        }
        source.activate()
    }

    deinit { source.cancel() }
}
