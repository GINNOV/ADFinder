//
//  adf_swift_helpers.h
//  ADFinder
//
//  Created by Mario Esposito on 5/23/25.
//

#ifndef ADF_SWIFT_HELPERS_H
#define ADF_SWIFT_HELPERS_H

#include <stddef.h>
#include <stdbool.h>
#include "adf_types.h" // For uint32_t, int32_t, SECTNUM
#include "adf_dir.h"   // For the full definition of struct AdfEntry
#include "adf_env.h"   // For AdfLogFct type
#include "adf_vol.h"   // For struct AdfVolume
#include "adf_blk.h"   // For struct AdfBootBlock, AdfRootBlock

// For register_dump_driver_helper()
#include "adf_dev_drivers.h"
#include "adf_dev_driver_dump.h"

uint32_t get_AdfEntry_year(const struct AdfEntry* entry);
uint32_t get_AdfEntry_month(const struct AdfEntry* entry);
uint32_t get_AdfEntry_days(const struct AdfEntry* entry);
uint32_t get_AdfEntry_hour(const struct AdfEntry* entry);
uint32_t get_AdfEntry_mins(const struct AdfEntry* entry);
uint32_t get_AdfEntry_secs(const struct AdfEntry* entry);

uint32_t get_AdfEntry_access(const struct AdfEntry* entry);
uint32_t get_AdfEntry_size(const struct AdfEntry* entry);
int32_t  get_AdfEntry_type(const struct AdfEntry* entry);
const char* get_AdfEntry_name_ptr(const struct AdfEntry* entry);
const char* get_AdfEntry_comment_ptr(const struct AdfEntry* entry);

uint32_t get_AdfEntry_header_block(const struct AdfEntry* entry);

void setup_logging(void);

void adf_set_vol_name(struct AdfVolume* vol, const char* newName);

// accepts a filesystem type parameter (OFS or FFS).
ADF_RETCODE register_dump_driver_helper(void);
ADF_RETCODE adf_runtime_acquire(void);
uint32_t adf_runtime_init_count(void);
uint32_t adf_runtime_dump_registration_count(void);
uint32_t adf_runtime_cleanup_count(void);
const char* adf_compiled_version(void);
struct AdfIntegrityReport {
    uint32_t directory_errors;
    bool bitmap_valid;
    bool bootblock_readable;
    bool bootblock_has_code;
    bool bootblock_checksum_valid;
    bool rootblock_readable;
    uint32_t total_blocks;
    uint32_t free_blocks;
    uint32_t used_blocks;
    bool volume_read_only;
    bool device_read_only;
};

ADF_RETCODE create_blank_adf_c(const char* path, const char* volName, uint8_t fsType);
ADF_RETCODE create_blank_adf_ex_c(const char* path, const char* volName, uint8_t fsType, bool highDensity);
ADF_RETCODE create_blank_hdf_c(const char* path, const char* volName, uint32_t sizeInMB, uint8_t fsType);
ADF_RETCODE install_bootblock_c(struct AdfVolume* vol, const uint8_t* code);
ADF_RETCODE read_raw_bootblock_c(struct AdfVolume* vol, uint8_t* out_buf, size_t out_len);
bool adf_vol_is_floppy(const struct AdfVolume* vol);
int32_t adf_dev_partition_count(const struct AdfDevice* dev);
const char* adf_dev_partition_name(const struct AdfDevice* dev, int32_t index);
uint32_t adf_dev_partition_size_blocks(const struct AdfDevice* dev, int32_t index);
ADF_RETCODE check_volume_integrity_c(struct AdfVolume* vol, struct AdfIntegrityReport* report);
ADF_RETCODE add_file_to_adf_c(
    struct AdfVolume* vol,
    const char* amigaPath,
    const uint8_t* buffer,
    uint32_t bufferSize
);
ADF_RETCODE remove_entry_safe_c(
    struct AdfVolume* vol,
    ADF_SECTNUM parentSector,
    const char* name
);
ADF_RETCODE parse_boot_block(const uint8_t* data, size_t data_len, struct AdfBootBlock* boot);
ADF_RETCODE parse_root_block(
    const uint8_t* adf_data,
    size_t data_len,
    uint32_t block_size,
    uint32_t root_block_sector,
    struct AdfRootBlock* root
);
ADF_RETCODE inspect_volume_bootblock(
    struct AdfVolume* vol,
    struct AdfBootBlock* boot,
    bool* has_bootcode,
    bool* has_valid_checksum
);

#endif /* ADF_SWIFT_HELPERS_H */
