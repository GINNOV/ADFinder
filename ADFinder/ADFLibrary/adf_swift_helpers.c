//
//  adf_swift_helpers.c
//  ADFinder
//
//  Created by Mario Esposito on 5/23/25.
//

#include "adf_swift_helpers.h"
#include "adflib.h"
#include "adf_env.h"
#include "adf_dev_flop.h"
#include "adf_dev_hdfile.h"
#include "adf_blk.h"
#include "adf_err.h"
#include "adf_file.h"
#include "adf_bitm.h"
#include "adf_raw.h"
#include <stddef.h>
#include <pthread.h>
#include <stdio.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>


extern void swift_log_bridge(const char* msg);

static void c_variadic_log_handler(const char* format, ...) {
    va_list args;
    va_start(args, format);

    va_list args_copy;
    va_copy(args_copy, args);
    int len = vsnprintf(NULL, 0, format, args_copy);
    va_end(args_copy);

    if (len >= 0) {
        char* buffer = malloc(len + 1);
        if (buffer) {
            vsnprintf(buffer, len + 1, format, args);
            swift_log_bridge(buffer);
            free(buffer);
        }
    }
    va_end(args);
}

void setup_logging(void) {
    adfEnvSetFct(c_variadic_log_handler, c_variadic_log_handler, c_variadic_log_handler, NULL);
}

void adf_set_vol_name(struct AdfVolume* vol, const char* newName) {
    if (vol == NULL) {
        return;
    }
    if (vol->volName != NULL) {
        free(vol->volName);
    }
    vol->volName = strdup(newName);
}

ADF_RETCODE create_blank_adf_ex_c(const char* path, const char* volName, uint8_t fsType, bool highDensity) {
    if (!path || !volName) { return ADF_RC_NULLPTR; }

    char* mutablePath = strdup(path);
    if (!mutablePath) { return ADF_RC_MALLOC; }

    uint32_t sectors = highDensity ? 22 : 11;
    struct AdfDevice *device = adfDevCreate("dump", mutablePath, 80, 2, sectors);
    free(mutablePath);
    
    if (!device) {
        return ADF_RC_FOPEN;
    }
    
    char* mutableVolName = strdup(volName);
    if (!mutableVolName) {
        adfDevClose(device);
        return ADF_RC_MALLOC;
    }

    ADF_RETCODE rc = adfCreateFlop(device, mutableVolName, fsType);
    free(mutableVolName);
    
    adfDevClose(device);
    
    return rc;
}

ADF_RETCODE create_blank_adf_c(const char* path, const char* volName, uint8_t fsType) {
    return create_blank_adf_ex_c(path, volName, fsType, false);
}

ADF_RETCODE create_blank_hdf_c(const char* path, const char* volName, uint32_t sizeInMB, uint8_t fsType) {
    if (!path || !volName || sizeInMB == 0) {
        return ADF_RC_ERROR;
    }

    char* mutablePath = strdup(path);
    if (!mutablePath) { return ADF_RC_MALLOC; }

    // Standard HDF geometry: 1 head, 32 sectors per track.
    // Cylinders are calculated in 64-bit arithmetic to prevent 32-bit overflow.
    uint32_t heads = 1;
    uint32_t sectors = 32;
    uint64_t bytesPerCylinder = (uint64_t)heads * (uint64_t)sectors * 512ULL;
    uint64_t totalBytes = (uint64_t)sizeInMB * 1024ULL * 1024ULL;
    uint64_t cylinders64 = totalBytes / bytesPerCylinder;
    if (cylinders64 == 0 || cylinders64 > UINT32_MAX) {
        free(mutablePath);
        return ADF_RC_ERROR;
    }
    uint32_t cylinders = (uint32_t)cylinders64;

    struct AdfDevice *device = adfDevCreate("dump", mutablePath, cylinders, heads, sectors);
    free(mutablePath);
    
    if (!device) {
        return ADF_RC_FOPEN;
    }
    
    char* mutableVolName = strdup(volName);
    if (!mutableVolName) {
        adfDevClose(device);
        return ADF_RC_MALLOC;
    }

    ADF_RETCODE rc = adfCreateHdFile(device, mutableVolName, fsType);
    free(mutableVolName);
    
    adfDevClose(device);
    
    return rc;
}


ADF_RETCODE install_bootblock_c(struct AdfVolume* vol, const uint8_t* code) {
    if (!vol || !code) {
        return ADF_RC_NULLPTR;
    }
    if (!vol->dev || vol->dev->class != ADF_DEVCLASS_FLOP || vol->readOnly) {
        return ADF_RC_ERROR;
    }

    struct AdfBootBlock boot;
    ADF_RETCODE rc = adfReadBootBlock(vol, &boot);
    if (rc != ADF_RC_OK) {
        return rc;
    }

    // Use the volume's actual root block sector (880 for DD, 1760 for HD).
    boot.rootBlock = adfVolCalcRootBlk(vol);
    memcpy(boot.data, code + 12, sizeof(boot.data));

    rc = adfWriteBootBlock(vol, &boot);
    if (rc != ADF_RC_OK) {
        return rc;
    }

    vol->bootCode = true;
    return ADF_RC_OK;
}

ADF_RETCODE read_raw_bootblock_c(struct AdfVolume* vol, uint8_t* out_buf, size_t out_len) {
    if (!vol || !out_buf) {
        return ADF_RC_NULLPTR;
    }
    if (out_len < ADF_LOGICAL_BLOCK_SIZE * 2) {
        return ADF_RC_ERROR;
    }
    ADF_RETCODE rc = adfVolReadBlock(vol, 0, out_buf);
    if (rc != ADF_RC_OK) {
        return rc;
    }
    return adfVolReadBlock(vol, 1, out_buf + ADF_LOGICAL_BLOCK_SIZE);
}

bool adf_vol_is_floppy(const struct AdfVolume* vol) {
    return (vol != NULL && vol->dev != NULL && vol->dev->class == ADF_DEVCLASS_FLOP);
}

int32_t adf_dev_partition_count(const struct AdfDevice* dev) {
    if (!dev || !dev->volList || dev->nVol <= 0) {
        return 0;
    }
    return (int32_t)dev->nVol;
}

const char* adf_dev_partition_name(const struct AdfDevice* dev, int32_t index) {
    if (!dev || !dev->volList || index < 0 || index >= dev->nVol) {
        return NULL;
    }
    struct AdfVolume* vol = dev->volList[index];
    if (!vol || !vol->volName) {
        return NULL;
    }
    return vol->volName;
}

uint32_t adf_dev_partition_size_blocks(const struct AdfDevice* dev, int32_t index) {
    if (!dev || !dev->volList || index < 0 || index >= dev->nVol) {
        return 0;
    }
    struct AdfVolume* vol = dev->volList[index];
    if (!vol) {
        return 0;
    }
    return adfVolGetSizeInBlocks(vol);
}

ADF_RETCODE check_volume_integrity_c(struct AdfVolume* vol, struct AdfIntegrityReport* report) {
    if (!vol || !report) {
        return ADF_RC_NULLPTR;
    }
    memset(report, 0, sizeof(*report));

    report->volume_read_only = vol->readOnly;
    report->device_read_only = (vol->dev != NULL) ? vol->dev->readOnly : false;
    report->total_blocks = adfVolGetSizeInBlocks(vol);
    report->free_blocks = adfCountFreeBlocks(vol);
    report->used_blocks = (report->total_blocks >= report->free_blocks)
        ? (report->total_blocks - report->free_blocks)
        : 0;

    struct AdfBootBlock boot;
    bool has_code = false;
    bool checksum_ok = false;
    if (inspect_volume_bootblock(vol, &boot, &has_code, &checksum_ok) == ADF_RC_OK) {
        report->bootblock_readable = true;
        report->bootblock_has_code = has_code;
        report->bootblock_checksum_valid = checksum_ok;
    }

    ADF_SECTNUM root_sector = adfVolCalcRootBlk(vol);
    if (root_sector >= 0) {
        struct AdfRootBlock root;
        if (adfReadRootBlock(vol, (uint32_t)root_sector, &root) == ADF_RC_OK) {
            report->rootblock_readable = true;
        }
    }

    report->bitmap_valid = adfVolBitmapIsMarkedValid(vol);
    report->directory_errors = (uint32_t)adfDirCheck(vol, vol->rootBlock, true);
    return ADF_RC_OK;
}


ADF_RETCODE add_file_to_adf_c(
    struct AdfVolume* vol,
    const char* amigaPath,
    const uint8_t* buffer,
    uint32_t bufferSize
) {
    if (!vol || !amigaPath || (bufferSize > 0 && !buffer)) {
        return ADF_RC_NULLPTR;
    }

    struct AdfFile* file = adfFileOpen(vol, amigaPath, ADF_FILE_MODE_WRITE);
    if (!file) {
        return ADF_RC_ERROR;
    }

    uint32_t bytesWritten = 0;
    if (bufferSize > 0) {
        bytesWritten = adfFileWrite(file, bufferSize, buffer);
    }

    adfFileClose(file);

    if (bytesWritten != bufferSize) {
        return ADF_RC_VOLFULL;
    }

    return ADF_RC_OK;
}

ADF_RETCODE remove_entry_safe_c(
    struct AdfVolume* vol,
    ADF_SECTNUM parentSector,
    const char* name
) {
    if (!vol || !name) {
        return ADF_RC_NULLPTR;
    }

    struct AdfEntryBlock entry;
    ADF_SECTNUM entrySector = adfGetEntryBlock(vol, parentSector, name, &entry);
    if (entrySector <= 0) {
        return ADF_RC_ERROR;
    }

    // Workaround for ADFlib 0.10.7 bug where adfGetFileBlocks() treats 0 data blocks
    // (byteSize == 0) as ADF_RC_MALLOC inside adfRemoveEntry().
    if (entry.secType == ADF_ST_FILE && entry.byteSize == 0) {
        if (adfCountFreeBlocks(vol) > 0) {
            ADF_SECTNUM savedDir = vol->curDirPtr;
            vol->curDirPtr = parentSector;
            if ((entry.access & ADF_ACCMASK_W) != 0) {
                adfSetEntryAccess(vol, parentSector, name, entry.access & ~ADF_ACCMASK_W);
            }
            struct AdfFile* file = adfFileOpen(vol, name, ADF_FILE_MODE_WRITE);
            if (file) {
                uint8_t dummy = 0;
                (void)adfFileWrite(file, 1, &dummy);
                adfFileClose(file);
            }
            vol->curDirPtr = savedDir;
            return adfRemoveEntry(vol, parentSector, name);
        } else {
            // Disk has 0 free blocks: adfRemoveEntry unlinks from hashTable before hitting
            // ADF_RC_MALLOC in adfFreeFileBlocks, so finish freeing the header block + bitmap.
            ADF_RETCODE rc = adfRemoveEntry(vol, parentSector, name);
            if (rc == ADF_RC_MALLOC) {
                adfSetBlockFree(vol, entrySector);
                return adfUpdateBitmap(vol);
            }
            return rc;
        }
    }

    return adfRemoveEntry(vol, parentSector, name);
}


uint32_t get_AdfEntry_year(const struct AdfEntry* entry) { return entry ? entry->year : 0; }
uint32_t get_AdfEntry_month(const struct AdfEntry* entry) { return entry ? entry->month : 0; }
uint32_t get_AdfEntry_days(const struct AdfEntry* entry) { return entry ? entry->days : 0; }
uint32_t get_AdfEntry_hour(const struct AdfEntry* entry) { return entry ? entry->hour : 0; }
uint32_t get_AdfEntry_mins(const struct AdfEntry* entry) { return entry ? entry->mins : 0; }
uint32_t get_AdfEntry_secs(const struct AdfEntry* entry) { return entry ? entry->secs : 0; }
uint32_t get_AdfEntry_access(const struct AdfEntry* entry) { return entry ? entry->access : 0; }
uint32_t get_AdfEntry_size(const struct AdfEntry* entry) { return entry ? entry->size : 0; }
int32_t  get_AdfEntry_type(const struct AdfEntry* entry) { return entry ? entry->type : 0; }
const char* get_AdfEntry_name_ptr(const struct AdfEntry* entry) { return entry ? entry->name : NULL; }
const char* get_AdfEntry_comment_ptr(const struct AdfEntry* entry) {
    if (entry && entry->comment[0] != '\0') { return entry->comment; }
    return NULL;
}

uint32_t get_AdfEntry_header_block(const struct AdfEntry* entry) {
    if (entry) {
        return entry->sector;
    }
    return 0; // Using 0 as an invalid ID for null entries.
}

ADF_RETCODE register_dump_driver_helper(void) {
    return adfAddDeviceDriver(&adfDeviceDriverDump);
}

static pthread_once_t adf_runtime_once = PTHREAD_ONCE_INIT;
static ADF_RETCODE adf_runtime_result = ADF_RC_ERROR;
static uint32_t adf_runtime_init_calls = 0;
static uint32_t adf_runtime_dump_registrations = 0;
static uint32_t adf_runtime_cleanups = 0;

static void adf_runtime_cleanup(void) {
    if (adf_runtime_result == ADF_RC_OK) {
        adfLibCleanUp();
        adf_runtime_cleanups++;
    }
}

static void adf_runtime_initialize(void) {
    adf_runtime_init_calls++;
    adf_runtime_result = adfLibInit();
    if (adf_runtime_result != ADF_RC_OK) {
        return;
    }

    setup_logging();
    adfEnvSetProperty(ADF_PR_IGNORE_CHECKSUM_ERRORS, 1);
    adf_runtime_result = register_dump_driver_helper();
    if (adf_runtime_result != ADF_RC_OK) {
        adfLibCleanUp();
        adf_runtime_cleanups++;
        return;
    }

    adf_runtime_dump_registrations++;
    if (atexit(adf_runtime_cleanup) != 0) {
        adfLibCleanUp();
        adf_runtime_cleanups++;
        adf_runtime_result = ADF_RC_ERROR;
    }
}

ADF_RETCODE adf_runtime_acquire(void) {
    if (pthread_once(&adf_runtime_once, adf_runtime_initialize) != 0) {
        return ADF_RC_ERROR;
    }
    return adf_runtime_result;
}

uint32_t adf_runtime_init_count(void) { return adf_runtime_init_calls; }
uint32_t adf_runtime_dump_registration_count(void) { return adf_runtime_dump_registrations; }
uint32_t adf_runtime_cleanup_count(void) { return adf_runtime_cleanups; }
const char* adf_compiled_version(void) { return ADFLIB_VERSION; }


ADF_RETCODE parse_boot_block(const uint8_t* data, size_t data_len, struct AdfBootBlock* boot) {
    if (!data || !boot) return ADF_RC_NULLPTR;
    if (data_len < sizeof(struct AdfBootBlock)) return ADF_RC_ERROR;

    // 1. Calculate the checksum from the original big-endian data buffer.
    uint32_t calculated_sum = adfBootSum(data);

    // 2. Copy the raw bytes into the struct.
    memcpy(boot, data, sizeof(struct AdfBootBlock));

    // 3. Swap the entire struct to host byte order (little-endian).
    adfSwapEndian((uint8_t*)boot, ADF_SWBL_BOOT);

    // 4. Verify DOS magic and checksum.
    if (strncmp("DOS", boot->dosType, 3) != 0) {
        return ADF_RC_ERROR;
    }
    if (boot->checkSum != calculated_sum) {
        return ADF_RC_BLOCKSUM;
    }

    return ADF_RC_OK;
}

ADF_RETCODE parse_root_block(
    const uint8_t* adf_data,
    size_t data_len,
    uint32_t block_size,
    uint32_t root_block_sector,
    struct AdfRootBlock* root
) {
    if (!adf_data || !root) return ADF_RC_NULLPTR;
    if (block_size < sizeof(struct AdfRootBlock)) return ADF_RC_ERROR;

    uint64_t offset = (uint64_t)root_block_sector * (uint64_t)block_size;
    if (offset > (uint64_t)data_len || ((uint64_t)data_len - offset) < sizeof(struct AdfRootBlock)) {
        return ADF_RC_ERROR;
    }

    const uint8_t* root_block_ptr = adf_data + (size_t)offset;

    // 1. Calculate checksum from the original big-endian data block.
    uint32_t calculated_sum = adfNormalSum(root_block_ptr, offsetof(struct AdfRootBlock, checkSum), sizeof(struct AdfRootBlock));

    // 2. Copy the data into the root struct.
    memcpy(root, root_block_ptr, sizeof(struct AdfRootBlock));

    // 3. Swap the struct to host byte order.
    adfSwapEndian((uint8_t*)root, ADF_SWBL_ROOT);

    // 4. Validate block type, secondary type, and checksum.
    if (root->type != ADF_T_HEADER || root->secType != ADF_ST_ROOT) {
        return ADF_RC_ERROR;
    }
    if (root->checkSum != calculated_sum) {
        return ADF_RC_BLOCKSUM;
    }

    return ADF_RC_OK;
}

ADF_RETCODE inspect_volume_bootblock(
    struct AdfVolume* vol,
    struct AdfBootBlock* boot,
    bool* has_bootcode,
    bool* has_valid_checksum
) {
    if (!vol || !boot || !has_bootcode || !has_valid_checksum) {
        return ADF_RC_NULLPTR;
    }
    *has_bootcode = false;
    *has_valid_checksum = false;

    uint8_t raw[sizeof(struct AdfBootBlock)];
    ADF_RETCODE rc = adfVolReadBlock(vol, 0, raw);
    if (rc != ADF_RC_OK) return rc;
    rc = adfVolReadBlock(vol, 1, raw + ADF_LOGICAL_BLOCK_SIZE);
    if (rc != ADF_RC_OK) return rc;

    uint32_t calculated_sum = adfBootSum(raw);
    memcpy(boot, raw, sizeof(struct AdfBootBlock));
    adfSwapEndian((uint8_t*)boot, ADF_SWBL_BOOT);

    if (strncmp("DOS", boot->dosType, 3) != 0) {
        return ADF_RC_ERROR;
    }

    bool non_zero_code = false;
    for (size_t i = 0; i < sizeof(boot->data); i++) {
        if (boot->data[i] != 0) {
            non_zero_code = true;
            break;
        }
    }
    *has_bootcode = non_zero_code;
    *has_valid_checksum = (boot->checkSum == calculated_sum);
    return ADF_RC_OK;
}
