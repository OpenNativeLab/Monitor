#include "HardwareBridge.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <dlfcn.h>
#include <math.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Read-only AppleSMC and IOReport ABI. Upstream research and MIT notices ship with this app.
typedef struct {
    uint32_t key;
    struct { uint8_t major, minor, build, reserved; uint16_t release; } version;
    struct { uint16_t version, length; uint32_t cpu, gpu, memory; } limits;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command;
    uint32_t index;
    uint8_t bytes[32];
} SMCMessage;

_Static_assert(sizeof(SMCMessage) == 80 && offsetof(SMCMessage, bytes) == 48, "AppleSMC ABI");

typedef struct {
    CFDictionaryRef (*all)(uint64_t, uint64_t);
    CFTypeRef (*subscribe)(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
    CFDictionaryRef (*samples)(CFTypeRef, CFMutableDictionaryRef, CFTypeRef);
    CFDictionaryRef (*delta)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
    CFStringRef (*group)(CFDictionaryRef);
    CFStringRef (*subgroup)(CFDictionaryRef);
    CFStringRef (*name)(CFDictionaryRef);
    uint64_t (*id)(CFDictionaryRef);
    uint64_t (*driver)(CFDictionaryRef);
    int64_t (*scalar)(CFDictionaryRef, int);
    int (*states)(CFDictionaryRef);
    CFStringRef (*stateName)(CFDictionaryRef, int);
    int64_t (*residency)(CFDictionaryRef, int);
} ReportAPI;

typedef struct {
    double values[32];
    int count;
} FrequencyTable;

struct PMHardware {
    io_connect_t smc;
    void *library;
    ReportAPI report;
    CFMutableDictionaryRef channels;
    CFTypeRef subscription;
    CFDictionaryRef previous;
    double previousTime;
    uint64_t clpcDriver;
    bool energyObserved[4];
    bool packageSupported;
    FrequencyTable frequencies[3];
};

static bool string_is(CFStringRef a, CFStringRef b) { return a && CFEqual(a, b); }

static bool read_smc_message(io_connect_t port, const SMCMessage *in, SMCMessage *out) {
    size_t length = sizeof *out;
    memset(out, 0, length);
    return IOConnectCallStructMethod(port, 2, in, sizeof *in, out, &length) == KERN_SUCCESS
        && length == sizeof *out && out->result == 0;
}

double pm_smc_read(PMHardware *hardware, const char *key) {
    if (!hardware || !hardware->smc || !key || strlen(key) != 4) return NAN;
    SMCMessage request = {0}, response = {0};
    for (int i = 0; i < 4; i++) request.key = (request.key << 8) | (uint8_t)key[i];
    request.command = 9; // Get key metadata.
    if (!read_smc_message(hardware->smc, &request, &response)) return NAN;
    if (response.info.size == 0 || response.info.size > sizeof response.bytes) return NAN;
    request.info = response.info;
    request.command = 5; // Read bytes. This bridge exposes no write command.
    if (!read_smc_message(hardware->smc, &request, &response)) return NAN;
    const uint8_t *b = response.bytes;
    uint32_t t = request.info.type, n = request.info.size;
    uint16_t be16 = ((uint16_t)b[0] << 8) | b[1];
    if (t == 0x666c7420 && n == 4) {
        float value;
        memcpy(&value, b, sizeof value);
        return value;
    }
    if (t == 0x66706532 && n == 2) return be16 / 4.0;
    if (t == 0x75693820 && n == 1) return b[0];
    if (t == 0x75693136 && n == 2) return be16;
    if (t == 0x75693332 && n == 4) return ((uint32_t)be16 << 16) | ((uint32_t)b[2] << 8) | b[3];
    if (n == 2 && (t >> 16) == 0x7370) {
        int fraction = (int)(t & 0xff);
        fraction = fraction >= 'a' && fraction <= 'f' ? fraction - 'a' + 10 : fraction - '0';
        if (fraction >= 0 && fraction <= 15) return ldexp((int16_t)be16, -fraction);
    }
    return NAN;
}

static void read_table(io_registry_entry_t entry, CFStringRef key, FrequencyTable *table) {
    CFTypeRef value = IORegistryEntryCreateCFProperty(entry, key, kCFAllocatorDefault, 0);
    if (!value) return;
    if (CFGetTypeID(value) == CFDataGetTypeID()) {
        CFDataRef data = (CFDataRef)value;
        CFIndex size = CFDataGetLength(data);
        if (size >= 8 && size % 8 == 0 && size <= 8 * 32) {
            const uint8_t *bytes = CFDataGetBytePtr(data);
            FrequencyTable found = {0};
            for (CFIndex i = 0; i < size; i += 8) {
                uint32_t raw = 0;
                memcpy(&raw, bytes + i, sizeof raw);
                if (!raw) continue;
                double mhz = raw >= 100000000 ? raw / 1e6 : raw / 1e3;
                if (mhz < 50 || mhz > 10000) { found.count = 0; break; }
                found.values[found.count++] = mhz;
            }
            if (found.count && !table->count) *table = found;
        }
    }
    CFRelease(value);
}

static void find_tables(PMHardware *h) {
    io_iterator_t nodes = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &nodes)) return;
    io_object_t node;
    while ((node = IOIteratorNext(nodes))) {
        io_name_t name;
        if (!IORegistryEntryGetName(node, name) && strcmp(name, "pmgr") == 0) {
            read_table(node, CFSTR("voltage-states1-sram"), &h->frequencies[0]);
            read_table(node, CFSTR("voltage-states5-sram"), &h->frequencies[1]);
            read_table(node, CFSTR("voltage-states9"), &h->frequencies[2]);
        }
        IOObjectRelease(node);
    }
    IOObjectRelease(nodes);
}

// AppleT8132CLPC (base M4), macOS 27.2. Counter IDs and layout from macmon (MIT).
static const uint64_t energyIDs[] = {
    UINT64_C(0x104a854d94), UINT64_C(0x193b3e3b79), UINT64_C(0x181ff4a9ec), UINT64_C(0x096ab990d0)
};

static CFNumberRef number64(uint64_t n) { return CFNumberCreate(NULL, kCFNumberSInt64Type, &n); }

static void add_energy_channels(PMHardware *h, CFMutableArrayRef array) {
    io_iterator_t iterator = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleCLPC"), &iterator)) return;
    io_object_t entry;
    while ((entry = IOIteratorNext(iterator))) {
        CFTypeRef bundle = IORegistryEntryCreateCFProperty(entry, CFSTR("CFBundleIdentifier"), NULL, 0);
        uint64_t id = 0;
        if (bundle && CFEqual(bundle, CFSTR("com.apple.driver.AppleT8132CLPC")) &&
            !IORegistryEntryGetRegistryEntryID(entry, &id)) h->clpcDriver = id;
        if (bundle) CFRelease(bundle);
        IOObjectRelease(entry);
    }
    IOObjectRelease(iterator);
    if (!h->clpcDriver) return;

    const CFStringRef names[] = {CFSTR("CPU Energy"), CFSTR("GPU Energy"), CFSTR("ANE Energy"), CFSTR("Package Energy")};
    CFNumberRef driver = number64(h->clpcDriver);
    CFNumberRef type = number64(UINT64_C(0x100020001));
    CFNumberRef unit = number64((UINT64_C(3) << 56) | (UINT64_C(118) << 32)); // nJ
    const void *unitKeys[] = {CFSTR("IOReportChannelUnit")};
    const void *unitValues[] = {unit};
    CFDictionaryRef info = CFDictionaryCreate(NULL, unitKeys, unitValues, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    for (int i = 0; i < 4; i++) {
        CFNumberRef channelID = number64(energyIDs[i]);
        const void *parts[] = {channelID, type, names[i]};
        CFArrayRef legend = CFArrayCreate(NULL, parts, 3, &kCFTypeArrayCallBacks);
        CFMutableDictionaryRef descriptor = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        CFDictionarySetValue(descriptor, CFSTR("DriverID"), driver);
        CFDictionarySetValue(descriptor, CFSTR("DriverName"), CFSTR("AppleCLPC"));
        CFDictionarySetValue(descriptor, CFSTR("IOReportGroupName"), CFSTR("CLPC"));
        CFDictionarySetValue(descriptor, CFSTR("IOReportSubGroupName"), CFSTR("Energy Counters"));
        CFDictionarySetValue(descriptor, CFSTR("IOReportChannelInfo"), info);
        CFDictionarySetValue(descriptor, CFSTR("LegendChannel"), legend);
        CFArrayAppendValue(array, descriptor);
        CFRelease(descriptor);
        CFRelease(legend);
        CFRelease(channelID);
    }
    CFRelease(info);
    CFRelease(unit);
    CFRelease(type);
    CFRelease(driver);
}

static void connect_report(PMHardware *h, bool clpc) {
    h->library = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY | RTLD_LOCAL);
    if (!h->library) return;
#define LOAD(field, symbol) do { h->report.field = dlsym(h->library, symbol); if (!h->report.field) return; } while (0)
    LOAD(all, "IOReportCopyAllChannels");
    LOAD(subscribe, "IOReportCreateSubscription");
    LOAD(samples, "IOReportCreateSamples");
    LOAD(delta, "IOReportCreateSamplesDelta");
    LOAD(group, "IOReportChannelGetGroup");
    LOAD(subgroup, "IOReportChannelGetSubGroup");
    LOAD(name, "IOReportChannelGetChannelName");
    LOAD(id, "IOReportChannelGetChannelID");
    LOAD(driver, "IOReportChannelGetDriverID");
    LOAD(scalar, "IOReportSimpleGetIntegerValue");
    LOAD(states, "IOReportStateGetCount");
    LOAD(stateName, "IOReportStateGetNameForIndex");
    LOAD(residency, "IOReportStateGetResidency");
#undef LOAD
    CFDictionaryRef all = h->report.all(0, 0);
    if (!all) return;
    CFArrayRef available = CFDictionaryGetValue(all, CFSTR("IOReportChannels"));
    if (!available || CFGetTypeID(available) != CFArrayGetTypeID()) { CFRelease(all); return; }
    CFMutableArrayRef selected = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    for (CFIndex i = 0; i < CFArrayGetCount(available); i++) {
        CFDictionaryRef channel = CFArrayGetValueAtIndex(available, i);
        CFStringRef group = h->report.group(channel), sub = h->report.subgroup(channel);
        if ((string_is(group, CFSTR("CPU Stats")) && string_is(sub, CFSTR("CPU Complex Performance States"))) ||
            (string_is(group, CFSTR("GPU Stats")) && string_is(sub, CFSTR("GPU Performance States"))))
            CFArrayAppendValue(selected, channel);
    }
    if (clpc) add_energy_channels(h, selected);
    if (CFArrayGetCount(selected)) {
        h->channels = CFDictionaryCreateMutableCopy(NULL, 0, all);
        CFDictionarySetValue(h->channels, CFSTR("IOReportChannels"), selected);
        CFMutableDictionaryRef actual = NULL;
        h->subscription = h->report.subscribe(NULL, h->channels, &actual, 0, NULL);
        if (actual) CFRelease(actual);
    }
    CFRelease(selected);
    CFRelease(all);
}

PMHardware *pm_hardware_open(bool m4, bool clpc27) {
    PMHardware *h = calloc(1, sizeof *h);
    if (!h) return NULL;
    h->packageSupported = clpc27;
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service) {
        (void)IOServiceOpen(service, mach_task_self(), 0, &h->smc);
        IOObjectRelease(service);
    }
    if (m4) {
        find_tables(h);
        connect_report(h, clpc27);
    }
    return h;
}

void pm_hardware_reset(PMHardware *h) {
    if (!h) return;
    if (h->previous) CFRelease(h->previous);
    h->previous = NULL;
    h->previousTime = 0;
    memset(h->energyObserved, 0, sizeof h->energyObserved);
}

void pm_hardware_close(PMHardware *h) {
    if (!h) return;
    pm_hardware_reset(h);
    if (h->subscription) CFRelease(h->subscription);
    if (h->channels) CFRelease(h->channels);
    if (h->library) dlclose(h->library);
    if (h->smc) IOServiceClose(h->smc);
    free(h);
}

static int frequency_kind(ReportAPI *r, CFDictionaryRef item) {
    if (string_is(r->group(item), CFSTR("GPU Stats"))) return 2;
    CFStringRef name = r->name(item);
    if (!name) return -1;
    if (CFStringHasPrefix(name, CFSTR("ECPU"))) return 0;
    if (CFStringHasPrefix(name, CFSTR("PCPU"))) return 1;
    return -1;
}

PMSilicon pm_silicon_read(PMHardware *h, double now) {
    PMSilicon result = {NAN, NAN, NAN, NAN, NAN, NAN, NAN, PM_POWER_UNAVAILABLE};
    if (!h) return result;
    if (!h->packageSupported) result.packageStatus = PM_POWER_UNSUPPORTED;
    if (!h->subscription) return result;

    CFDictionaryRef current = h->report.samples(h->subscription, h->channels, NULL);
    CFDictionaryRef previous = h->previous;
    bool hadPrevious = previous != NULL;
    double elapsed = now - h->previousTime;
    h->previous = current;
    h->previousTime = now;

    CFDictionaryRef delta = NULL;
    if (current && previous && elapsed > 0.2 && elapsed < 18)
        delta = h->report.delta(previous, current, NULL);
    if (previous) CFRelease(previous);
    if (!delta) {
        if (h->packageSupported && h->clpcDriver)
            result.packageStatus = !current ? PM_POWER_ERROR
                : (!hadPrevious || elapsed <= 0.2 || elapsed >= 18) ? PM_POWER_WARMING : PM_POWER_ERROR;
        return result;
    }
    CFArrayRef items = CFDictionaryGetValue(delta, CFSTR("IOReportChannels"));
    double *energy[] = {&result.cpuWatts, &result.gpuWatts, &result.aneWatts, &result.chipWatts};
    double sums[3] = {0}, durations[3] = {0};
    bool domainMoving = false;
    for (CFIndex i = 0; items && i < CFArrayGetCount(items); i++) {
        CFDictionaryRef item = CFArrayGetValueAtIndex(items, i);
        if (h->clpcDriver && h->report.driver(item) == h->clpcDriver) {
            uint64_t id = h->report.id(item);
            for (int j = 0; j < 4; j++) if (id == energyIDs[j]) {
                int64_t amount = h->report.scalar(item, 0);
                double watts = (double)amount / elapsed / 1e9;
                if (j == 3 && (amount < 0 || !isfinite(watts) || watts > 150))
                    result.packageStatus = PM_POWER_ERROR;
                if (amount > 0 && watts <= 150) h->energyObserved[j] = true;
                if (amount >= 0 && watts <= 150 && h->energyObserved[j]) {
                    *energy[j] = watts;
                    if (watts > 0) domainMoving = true;
                }
            }
            continue;
        }
        int kind = frequency_kind(&h->report, item);
        if (kind < 0 || !h->frequencies[kind].count) continue;
        int states = h->report.states(item), active = 0;
        double sum = 0, duration = 0;
        for (int j = 0; j < states && j < 64; j++) {
            CFStringRef name = h->report.stateName(item, j);
            if (!name || !(CFStringHasPrefix(name, CFSTR("P")) ||
                           (kind < 2 && CFStringHasPrefix(name, CFSTR("V"))))) continue;
            if (active >= h->frequencies[kind].count) { active++; break; }
            int64_t residency = h->report.residency(item, j);
            if (residency > 0) {
                sum += residency * h->frequencies[kind].values[active];
                duration += residency;
            }
            active++;
        }
        if (active == h->frequencies[kind].count && duration > 0) {
            sums[kind] += sum;
            durations[kind] += duration;
        }
    }
    if (!domainMoving) {
        result.cpuWatts = result.gpuWatts = result.aneWatts = result.chipWatts = NAN;
    } else {
        if (result.cpuWatts == 0) result.cpuWatts = NAN;
        if (result.chipWatts == 0) result.chipWatts = NAN;
        if (isfinite(result.chipWatts) && isfinite(result.cpuWatts) &&
            result.chipWatts + 0.1 < result.cpuWatts) {
            result.chipWatts = NAN;
            result.packageStatus = PM_POWER_ERROR;
        }
        if (isfinite(result.chipWatts)) result.packageStatus = PM_POWER_VALID;
    }
    if (durations[0]) result.efficiencyMHz = sums[0] / durations[0];
    if (durations[1]) result.performanceMHz = sums[1] / durations[1];
    if (durations[2]) result.gpuMHz = sums[2] / durations[2];
    CFRelease(delta);
    return result;
}

// NVMe SMART/Health Information log page 02h is always 512 bytes.
typedef struct {
    IUNKNOWN_C_GUTS;
    uint16_t version, revision;
    IOReturn (*read)(void *, uint8_t *);
} NVMeReadInterface;

static PMStorageHealth no_storage_health(void) {
    return (PMStorageHealth){.celsius = NAN, .warningBits = -1, .availableSpare = -1};
}

static bool nvme_uint128(const uint8_t *bytes, uint64_t *value) {
    *value = 0;
    for (int i = 8; i < 16; i++) if (bytes[i]) return false;
    for (int i = 0; i < 8; i++) *value |= (uint64_t)bytes[i] << (8 * i);
    return true;
}

static uint64_t nvme_data_bytes(const uint8_t *bytes) {
    uint64_t units;
    return nvme_uint128(bytes, &units) && units <= UINT64_MAX / 512000 ? units * 512000 : 0;
}

PMStorageHealth pm_nvme_decode_health(const uint8_t *bytes, uint32_t length) {
    PMStorageHealth health = no_storage_health();
    if (!bytes || length < 512) return health;
    unsigned kelvin = bytes[1] | ((unsigned)bytes[2] << 8);
    health.warningBits = bytes[0];
    if (kelvin >= 273 && kelvin < 420) health.celsius = kelvin - 273.15;
    if (bytes[3] <= 100) health.availableSpare = bytes[3];
    health.bytesRead = nvme_data_bytes(bytes + 32);
    health.bytesWritten = nvme_data_bytes(bytes + 48);
    health.mediaErrorsValid = nvme_uint128(bytes + 160, &health.mediaErrors);
    return health;
}

static PMStorageHealth read_nvme_health(io_service_t device) {
    PMStorageHealth health = no_storage_health();
    CFTypeRef capability = IORegistryEntryCreateCFProperty(device, CFSTR("NVMe SMART Capable"), NULL, 0);
    bool supported = capability && CFEqual(capability, kCFBooleanTrue);
    if (capability) CFRelease(capability);
    if (!supported) return health;
    CFUUIDRef userClient = CFUUIDGetConstantUUIDWithBytes(NULL,0xaa,0x0f,0xa6,0xf9,0xc2,0xd6,0x45,0x7f,0xb1,0x0b,0x59,0xa1,0x32,0x53,0x29,0x2f);
    CFUUIDRef interface = CFUUIDGetConstantUUIDWithBytes(NULL,0xcc,0xd1,0xdb,0x19,0xfd,0x9a,0x4d,0xaf,0xbf,0x95,0x12,0x45,0x4b,0x23,0x0a,0xb6);
    IOCFPlugInInterface **plugin = NULL;
    SInt32 score = 0;
    if (!IOCreatePlugInInterfaceForService(device, userClient, kIOCFPlugInInterfaceID, &plugin, &score) && plugin) {
        NVMeReadInterface **smart = NULL;
        if (!(*plugin)->QueryInterface(plugin, CFUUIDGetUUIDBytes(interface), (void **)&smart) && smart) {
            uint8_t bytes[512] = {0};
            if (!(*smart)->read(smart, bytes)) {
                health = pm_nvme_decode_health(bytes, sizeof bytes);
                IORegistryEntryGetRegistryEntryID(device, &health.source);
            }
            (*smart)->Release(smart);
        }
        IODestroyPlugInInterface(plugin);
    }
    return health;
}

PMStorageHealth pm_storage_health_for_media(uint32_t media) {
    PMStorageHealth health = no_storage_health();
    if (!media) return health;
    IOObjectRetain(media);
    io_registry_entry_t entry = media;
    for (int depth = 0; entry && depth < 12; depth++) {
        if (IOObjectConformsTo(entry, "IOBlockStorageDevice")) {
            health = read_nvme_health(entry);
            IOObjectRelease(entry);
            return health;
        }
        io_registry_entry_t parent = 0;
        IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent);
        IOObjectRelease(entry);
        entry = parent;
    }
    if (entry) IOObjectRelease(entry);
    return health;
}

PMStorageHealth pm_storage_health(void) {
    PMStorageHealth health = no_storage_health();
    io_iterator_t devices = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDevice"), &devices)) return health;
    io_service_t device;
    while ((device = IOIteratorNext(devices))) {
        // Only the local internal NVMe is used for the global SSD reading.
        CFTypeRef protocol = IORegistryEntryCreateCFProperty(device, CFSTR("Protocol Characteristics"), NULL, 0);
        CFStringRef location = protocol && CFGetTypeID(protocol) == CFDictionaryGetTypeID()
            ? CFDictionaryGetValue((CFDictionaryRef)protocol, CFSTR("Physical Interconnect Location")) : NULL;
        bool internal = string_is(location, CFSTR("Internal"));
        if (protocol) CFRelease(protocol);
        if (internal) health = read_nvme_health(device);
        IOObjectRelease(device);
        if (health.warningBits >= 0) break;
    }
    IOObjectRelease(devices);
    return health;
}
