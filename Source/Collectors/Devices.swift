import AppKit
import CoreGraphics
import DiskArbitration
import Foundation
import IOKit
import IOKit.ps
import SystemConfiguration

struct DisplayReading: Identifiable, Sendable {
    let id: CGDirectDisplayID
    let name: String?
    let vendor: String?
    let model: String?
    let width: Int?
    let height: Int?
    let refresh: Double?
    let builtIn: Bool
    let currentEDR: Double?
    let potentialEDR: Double?

    @MainActor static func readScreens() -> [Self] {
        NSScreen.screens.compactMap { screen in
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            guard let id = (screen.deviceDescription[key] as? NSNumber)?.uint32Value else { return nil }
            let mode = CGDisplayCopyDisplayMode(id)
            let maker = CGDisplayVendorNumber(id)
            let product = CGDisplayModelNumber(id)
            return Self(id: id, name: screen.localizedName, vendor: manufacturer(maker),
                        model: product == 0 || product == UInt32.max ? nil : String(format: "0x%04X", product),
                        width: mode?.pixelWidth, height: mode?.pixelHeight,
                        refresh: mode.flatMap { $0.refreshRate > 0 ? $0.refreshRate : nil },
                        builtIn: CGDisplayIsBuiltin(id) != 0,
                        currentEDR: screen.maximumExtendedDynamicRangeColorComponentValue,
                        potentialEDR: screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
        }
    }

    static func manufacturer(_ value: UInt32) -> String? {
        guard value > 0, value <= 0x7fff else { return nil }
        let letters = [10, 5, 0].map { (value >> $0) & 31 }
        guard letters.allSatisfy({ (1...26).contains($0) }) else { return nil }
        let code = String(decoding: letters.map { UInt8($0 + 64) }, as: UTF8.self)
        return ["APP": "Apple", "DEL": "Dell", "SAM": "Samsung", "GSM": "LG", "LGD": "LG Display",
                "ACR": "Acer", "AUS": "ASUS", "BNQ": "BenQ", "SNY": "Sony", "PHL": "Philips",
                "LEN": "Lenovo", "HWP": "HP", "VSC": "ViewSonic"][code] ?? code
    }
}

struct PeripheralReading: Identifiable, Sendable {
    enum Bus: String, Sendable { case usb = "USB", thunderbolt = "Thunderbolt" }

    let id: UInt64
    let name: String?
    let vendor: String?
    let bus: Bus
}

struct MountedReading: Identifiable, Sendable {
    let id: String
    let name: String
    let available: UInt64?
    let capacity: UInt64?
}

struct ExternalDiskReading: Identifiable, Sendable {
    let id: String
    let name: String
    let bus: String?
    let capacity: UInt64?
    let warningBits: Int?
    let smart: StorageSMART?
    let temperature: Double?
}

struct BatteryReading: Sendable {
    let level: Double?
    let charging: Bool?
    let onAC: Bool?
    let cycles: Int?
    let health: String?
    let watts: Double?

    static func terminalPower(millivolts: Int?, milliamps: Int64?) -> Double? {
        guard let millivolts, let milliamps, (2500...25_000).contains(millivolts) else { return nil }
        let current = (Int64(Int32.max) < milliamps && milliamps <= Int64(UInt32.max))
            ? Int64(Int32(bitPattern: UInt32(milliamps))) : milliamps
        guard (-20_000...20_000).contains(current) else { return nil }
        return Double(millivolts) * Double(current) / 1_000_000
    }
}

struct DeviceSnapshot: Sendable {
    let date: Date
    let displays: [DisplayReading]
    let usb: [PeripheralReading]?
    let thunderbolt: [PeripheralReading]?
    let storage: [ExternalDiskReading]?
    let mounted: [MountedReading]?
    let battery: BatteryReading?
}

enum DeviceReader {
    static func wholeDisk(_ slice: String) -> String? {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = slice.withCString({ DADiskCreateFromBSDName(kCFAllocatorDefault, session, $0) }),
              let whole = DADiskCopyWholeDisk(disk), let name = DADiskGetBSDName(whole) else { return nil }
        return String(cString: name)
    }

    static func read(displays: [DisplayReading], storageHealth: Bool) -> DeviceSnapshot {
        DeviceSnapshot(date: .now, displays: displays, usb: usb(),
                       thunderbolt: thunderbolt(), storage: externalDisks(storageHealth), mounted: mountedVolumes(),
                       battery: battery())
    }

    private static func matching(_ name: String, visit: (io_registry_entry_t) -> Void) -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return false }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            visit(service)
        }
        return true
    }

    private static func property<T>(_ entry: io_registry_entry_t, _ key: String) -> T? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? T
    }

    private static func publishedName(_ entry: io_registry_entry_t, keys: [String]) -> String? {
        for key in keys {
            if let title: String = property(entry, key), !title.isEmpty { return title }
        }
        return nil
    }

    static func usb() -> [PeripheralReading]? {
        var result: [PeripheralReading] = []
        let available = matching("IOUSBHostDevice") { entry in
            if let builtIn: Bool = property(entry, "Built-In"), builtIn { return }
            var registryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &registryID) == KERN_SUCCESS else { return }
            result.append(PeripheralReading(id: registryID,
                                            name: publishedName(entry, keys: ["USB Product Name", "kUSBProductString"]),
                                            vendor: publishedName(entry, keys: ["USB Vendor Name", "kUSBVendorString"]),
                                            bus: .usb))
        }
        return available ? result.sorted { ($0.name ?? "", $0.id) < ($1.name ?? "", $1.id) } : nil
    }

    static func thunderbolt() -> [PeripheralReading]? {
        var found: [UInt64: PeripheralReading] = [:]
        let available = matching("IOThunderboltSwitch") { entry in
            let route: NSNumber? = property(entry, "Route String") ?? property(entry, "RouteString")
            let isLocal: Bool? = property(entry, "Is Local") ?? property(entry, "LocalNode")
            // Only enumerate switches macOS identifies as remote on a Thunderbolt route.
            guard isLocal == false || (route?.uint64Value ?? 0) > 0 else { return }
            var registryID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &registryID) == KERN_SUCCESS else { return }
            found[registryID] = PeripheralReading(id: registryID, name: publishedName(entry, keys: ["Device Name", "DeviceName"]),
                                                  vendor: publishedName(entry, keys: ["Vendor Name", "VendorName"]), bus: .thunderbolt)
        }
        return available ? found.values.sorted { $0.id < $1.id } : nil
    }

    private static func externalDisks(_ healthEnabled: Bool) -> [ExternalDiskReading]? {
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return nil }
        var disks: [ExternalDiskReading] = []
        let available = matching("IOMedia") { entry in
            guard let whole: Bool = property(entry, "Whole"), whole,
                  let disk = DADiskCreateFromIOMedia(kCFAllocatorDefault, session, entry),
                  let description = DADiskCopyDescription(disk) as? [String: Any],
                  description[kDADiskDescriptionDeviceInternalKey as String] as? Bool == false,
                  let bsd = DADiskGetBSDName(disk) else { return }
            let ident = String(cString: bsd)
            let name = description[kDADiskDescriptionDeviceModelKey as String] as? String ?? ident
            let health = healthEnabled ? pm_storage_health_for_media(entry) : nil
            disks.append(ExternalDiskReading(id: ident, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                bus: description[kDADiskDescriptionDeviceProtocolKey as String] as? String,
                capacity: (description[kDADiskDescriptionMediaSizeKey as String] as? NSNumber)?.uint64Value,
                warningBits: health.flatMap { $0.warningBits >= 0 ? Int($0.warningBits) : nil },
                smart: health.flatMap(StorageSMART.init),
                temperature: health.flatMap { $0.celsius.isFinite ? $0.celsius : nil }))
        }
        return available ? disks.sorted { $0.id < $1.id } : nil
    }

    private static func mountedVolumes() -> [MountedReading]? {
        let keys: Set<URLResourceKey> = [.volumeIsInternalKey, .volumeIsLocalKey, .volumeLocalizedNameKey]
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) else {
            return nil
        }
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.volumeIsInternal == false, values.volumeIsLocal == true else { return nil }
            let space = SystemMetrics.diskSpace(at: url.path)
            return MountedReading(id: url.path, name: values.volumeLocalizedName ?? url.lastPathComponent,
                                  available: space?.available, capacity: space?.total)
        }
    }

    private static func battery() -> BatteryReading? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [AnyObject] else { return nil }
        for source in sources {
            guard let reading = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any],
                  reading["Type"] as? String == "InternalBattery" else { continue }
            let current = reading["Current Capacity"] as? Double
            let maximum = reading["Max Capacity"] as? Double
            let level = maximum.flatMap { limit in current.flatMap { limit > 0 && (0...limit).contains($0) ? $0 / limit : nil } }
            let adapter = (reading["Power Source State"] as? String).flatMap { source -> Bool? in
                switch source {
                case "AC Power": true
                case "Battery Power": false
                default: nil
                }
            }
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            defer { if service != 0 { IOObjectRelease(service) } }
            let cycles: Int? = service == 0 ? nil : property(service, "CycleCount")
            let millivolts: Int? = service == 0 ? nil : property(service, "Voltage")
            let milliamps: Int64? = service == 0 ? nil : property(service, "Amperage")
            return BatteryReading(level: level, charging: reading["Is Charging"] as? Bool, onAC: adapter,
                                  cycles: cycles.flatMap { $0 >= 0 ? $0 : nil },
                                  health: reading["BatteryHealth"] as? String,
                                  watts: BatteryReading.terminalPower(millivolts: millivolts, milliamps: milliamps))
        }
        return nil
    }
}

struct NetworkConnection: Equatable, Sendable {
    let interface: String?
    let type: String?
    let addresses: [String]

    func title(_ lang: AppLanguage) -> String? {
        switch type {
        case "IEEE80211": "Wi-Fi"
        case "Ethernet": lang("以太网", "Ethernet")
        case "Bridge": lang("网桥", "Bridge")
        case "WWAN": lang("蜂窝", "Cellular")
        case "PPP", "IPSec", "L2TP": type
        default: type
        }
    }

    static func read() -> Self? {
        guard let store = SCDynamicStoreCreate(kCFAllocatorDefault, "OpenNative Monitor interface state" as CFString, nil, nil) else {
            return nil
        }
        func dictionary(_ key: String) -> [String: Any] {
            SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] ?? [:]
        }
        let ipv4 = dictionary("State:/Network/Global/IPv4")["PrimaryInterface"] as? String
        let ipv6 = dictionary("State:/Network/Global/IPv6")["PrimaryInterface"] as? String
        guard let name = ipv4 ?? ipv6 else { return Self(interface: nil, type: nil, addresses: []) }
        let candidates = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        let device = candidates.first { SCNetworkInterfaceGetBSDName($0) as String? == name }
        let type = device.flatMap { SCNetworkInterfaceGetInterfaceType($0) as String? }
        let addresses = ["IPv4", "IPv6"].flatMap {
            dictionary("State:/Network/Interface/\(name)/\($0)")["Addresses"] as? [String] ?? []
        }
        return Self(interface: name, type: type, addresses: addresses)
    }
}

struct PeripheralEvents {
    private var usb: [UInt64: PeripheralReading]?
    private var thunderbolt: [UInt64: PeripheralReading]?

    mutating func accept(usb: [PeripheralReading]?, thunderbolt: [PeripheralReading]?) -> [(RunEventKind, String)] {
        Self.compare(usb, previous: &self.usb) + Self.compare(thunderbolt, previous: &self.thunderbolt)
    }

    private static func compare(_ items: [PeripheralReading]?, previous: inout [UInt64: PeripheralReading]?)
        -> [(RunEventKind, String)] {
        guard let items else { previous = nil; return [] }
        let next = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        defer { previous = next }
        guard let previous else { return [] }
        func label(_ item: PeripheralReading) -> String {
            [item.bus.rawValue, item.name].compactMap { $0 }.joined(separator: " · ")
        }
        return next.values.filter { previous[$0.id] == nil }.sorted { $0.id < $1.id }.map { (.deviceConnected, label($0)) }
            + previous.values.filter { next[$0.id] == nil }.sorted { $0.id < $1.id }.map { (.deviceDisconnected, label($0)) }
    }
}
