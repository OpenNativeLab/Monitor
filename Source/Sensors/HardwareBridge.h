#include <stdbool.h>
#include <stdint.h>

typedef struct PMHardware PMHardware;
enum {
    PM_POWER_UNAVAILABLE = 0, PM_POWER_WARMING, PM_POWER_UNSUPPORTED, PM_POWER_ERROR, PM_POWER_VALID
};
typedef struct {
    double efficiencyMHz, performanceMHz, gpuMHz;
    double cpuWatts, gpuWatts, aneWatts, chipWatts;
    int packageStatus;
} PMSilicon;
typedef struct {
    double celsius;
    int warningBits;
    int availableSpare;
    uint64_t bytesRead, bytesWritten, mediaErrors, source;
    bool mediaErrorsValid;
} PMStorageHealth;

PMHardware *pm_hardware_open(bool m4, bool clpc27);
void pm_hardware_close(PMHardware *hardware);
void pm_hardware_reset(PMHardware *hardware);
double pm_smc_read(PMHardware *hardware, const char *key);
PMSilicon pm_silicon_read(PMHardware *hardware, double monotonicSeconds);
PMStorageHealth pm_nvme_decode_health(const uint8_t *bytes, uint32_t length);
PMStorageHealth pm_storage_health(void);
PMStorageHealth pm_storage_health_for_media(uint32_t media);
