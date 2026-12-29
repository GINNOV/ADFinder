//
//  ADFService.swift
//  ADFinder
//
//  Created by Mario Esposito on 5/25/25.
//

import Foundation
import SwiftUI

@_cdecl("swift_log_bridge")
func swift_log_bridge(msg: UnsafePointer<CChar>?) {
    guard let msg = msg else { return }
    let logMessage = String(cString: msg)

    Task {
        await LogStore.shared.add(message: "[ADFLib C-Log]: \(logMessage)")
    }
}

/// Process-wide serialization lock for all C ADFlib calls (ADFlib keeps process-global `adfEnv` state)
/// and shared off-main serial queue for heavy disk I/O.
enum ADFLibSync {
    static let lock = NSRecursiveLock()
    static let ioQueue = DispatchQueue(label: "com.theblifemovement.ADFinder.adflib.io", qos: .userInitiated)

    static func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    static func runOffMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            ioQueue.async {
                let result = work()
                continuation.resume(returning: result)
            }
        }
    }
}

/// Thread-safe box holding the native ADFlib device/volume pointers so background I/O tasks can
/// safely verify mount state under `ADFLibSync.lock` without touching `@MainActor` properties.
final class ADFVolumeBox: @unchecked Sendable {
    var device: UnsafeMutablePointer<AdfDevice>?
    var volume: UnsafeMutablePointer<AdfVolume>?
    var isReadOnly: Bool = false

    func closeLocked() {
        if let vol = volume {
            adfVolUnMount(vol)
            volume = nil
        }
        if let dev = device {
            adfDevUnMount(dev)
            adfDevClose(dev)
            device = nil
        }
        isReadOnly = false
    }

    deinit {
        ADFLibSync.withLock {
            closeLocked()
        }
    }
}

@Observable
@MainActor
class ADFService {
    @ObservationIgnored internal let volumeBox = ADFVolumeBox()
    @ObservationIgnored nonisolated(unsafe) private var accessedSecurityScopedURL: URL?

    internal var adfDevice: UnsafeMutablePointer<AdfDevice>? {
        get { volumeBox.device }
        set { volumeBox.device = newValue }
    }

    internal var adfVolume: UnsafeMutablePointer<AdfVolume>? {
        get { volumeBox.volume }
        set { volumeBox.volume = newValue }
    }

    private(set) var isADFlibAvailable = false
    private(set) var isReadOnly = false
    private(set) var isFloppyDisk = false
    private(set) var partitions: [DiskPartition] = []
    private(set) var activePartitionIndex: Int = 0
    private(set) var ndosReport: XCopyDiskReport?
    private(set) var ndosRawBootBlock: Data?
    private(set) var ndosBootStrings: [String] = []
    var isNDOSDisk: Bool { ndosReport != nil }

    var currentVolumeName: String?
    var currentPath: [String] = []

    var filesystemType: String = "N/A"
    var isBootable: Bool = false
    var volumeLabel: String = "N/A"
    var creationDateString: String = "N/A"
    var diskSizeString: String = "N/A"
    var usedSizeString: String = "N/A"
    var freeSizeString: String = "N/A"
    var percentFullString: String = "N/A"
    var bootBlockType: String = "N/A"

    enum ImageKind { case adf, hdf }
    @ObservationIgnored var currentImageKind: ImageKind = .adf

    /// Standard 1,024-byte AmigaDOS bootblock (12-byte header + 38-byte `dos.library` 68k bootcode + 974 zero bytes).
    /// ADFlib's `adfVolInstallBootBlock` copies bytes `12..<1024` and computes the checksum while preserving the disk's `dosType`.
    internal nonisolated static let standardBootCodeBytes: [UInt8] = [
        0x43, 0xFA, 0x00, 0x18, 0x4E, 0xAE, 0xFF, 0xA0,
        0x4A, 0x80, 0x67, 0x0A, 0x20, 0x40, 0x20, 0x68,
        0x00, 0x16, 0x70, 0x00, 0x4E, 0x75, 0x70, 0xFF,
        0x60, 0xFA, 0x64, 0x6F, 0x73, 0x2E, 0x6C, 0x69,
        0x62, 0x72, 0x61, 0x72, 0x79, 0x00
    ]

    internal let standardAmigaDOSBootBlock: Data = {
        let header: [UInt8] = [
            0x44, 0x4F, 0x53, 0x00,
            0x00, 0x00, 0x00, 0x00,
            0x00, 0x00, 0x03, 0x70
        ]
        let prefix = header + standardBootCodeBytes
        return Data(prefix + [UInt8](repeating: 0, count: 1024 - prefix.count))
    }()

    init() {
        let acquired = ADFLibSync.withLock { adf_runtime_acquire() == ADF_RC_OK }
        if acquired {
            isADFlibAvailable = true
            log("ADFService: process-wide ADFlib runtime is available.")
        } else {
            log("ADFService: Error - Failed to acquire process-wide ADFlib runtime.")
        }
    }

    deinit {
        if let url = accessedSecurityScopedURL {
            url.stopAccessingSecurityScopedResource()
            accessedSecurityScopedURL = nil
        }
    }

    internal nonisolated func log(_ message: String) {
        Task {
            await LogStore.shared.add(message: message)
        }
    }

    internal nonisolated func getADFLibError(context: String) -> String {
        let errorMessage = "ADFLib operation failed: \(context)."
        log(errorMessage)
        return errorMessage
    }

    private func resetDiskInfo() {
        filesystemType = "N/A"
        isBootable = false
        isReadOnly = false
        isFloppyDisk = false
        partitions = []
        activePartitionIndex = 0
        ndosReport = nil
        ndosRawBootBlock = nil
        ndosBootStrings = []
        volumeLabel = "N/A"
        creationDateString = "N/A"
        diskSizeString = "N/A"
        usedSizeString = "N/A"
        freeSizeString = "N/A"
        percentFullString = "N/A"
        currentVolumeName = nil
        bootBlockType = "N/A"
    }

    func openADF(filePath: String) -> Bool {
        openADF(url: URL(fileURLWithPath: filePath))
    }

    func openADF(url fileURL: URL) -> Bool {
        currentImageKind = fileURL.pathExtension.lowercased() == "hdf" ? .hdf : .adf
        closeADF()

        guard isADFlibAvailable else {
            log("ADFService.openADF: ABORT - ADFLib is not initialized.")
            return false
        }

        if fileURL.startAccessingSecurityScopedResource() {
            accessedSecurityScopedURL = fileURL
        }

        log("ADFService.openADF: === Starting Mount Process for: \"\(fileURL.path)\" ===")

        let mountOutcome: (mounted: Bool, readOnly: Bool, partitions: [DiskPartition]) = ADFLibSync.withLock {
            if let parts = mountLocked(path: fileURL.path, accessMode: ACCESS_MODE_READWRITE_SWIFT, partitionIndex: 0) {
                return (true, false, parts)
            }
            log("ADFService.openADF: Read-write mount failed; attempting read-only fallback.")
            if let parts = mountLocked(path: fileURL.path, accessMode: ACCESS_MODE_READONLY_SWIFT, partitionIndex: 0) {
                return (true, true, parts)
            }
            return (false, false, [])
        }

        guard mountOutcome.mounted else {
            if currentImageKind == .adf,
               let rawData = try? Data(contentsOf: fileURL),
               XCopyAnalyzer.detectGeometry(byteCount: rawData.count).isStandardSize {
                let report = XCopyAnalyzer.analyzeDisk(data: rawData, url: fileURL)
                if !report.isDOS {
                    let rawBoot = Data(rawData.prefix(1024))
                    let activeTracks = report.ndosTrackCount + report.okTrackCount
                    ndosReport = report
                    ndosRawBootBlock = rawBoot
                    ndosBootStrings = XCopyAnalyzer.extractBootblockStrings(from: rawBoot)
                    isReadOnly = true
                    isFloppyDisk = true
                    partitions = []
                    activePartitionIndex = 0
                    currentPath = []
                    filesystemType = report.filesystemLabel
                    isBootable = report.isBootable
                    volumeLabel = report.isCustomTrackloader ? "Custom Trackloader" : "NDOS Disk"
                    currentVolumeName = volumeLabel
                    creationDateString = "N/A"
                    diskSizeString = report.geometry.isHD ? "1.76 MB (HD)" : "880 KB (DD)"
                    usedSizeString = "\(activeTracks) / \(report.geometry.totalTracks) tracks"
                    freeSizeString = "\(report.emptyTrackCount) empty tracks"
                    percentFullString = String(format: "%.1f%%", Double(activeTracks) / Double(report.geometry.totalTracks) * 100.0)
                    bootBlockType = report.isCustomTrackloader ? "Custom Trackloader (DOS\\0)" : "Non-DOS Bootblock"
                    log("ADFService.openADF: Opened as read-only \(report.filesystemLabel) disk image.")
                    return true
                }
            }
            releaseSecurityScopedAccess()
            log("ADFService.openADF: Mount failed in both read-write and read-only modes.")
            return false
        }

        isReadOnly = mountOutcome.readOnly
        volumeBox.isReadOnly = mountOutcome.readOnly
        partitions = mountOutcome.partitions
        activePartitionIndex = 0
        currentPath = []
        populateDiskInfo()

        let modeLabel = isReadOnly ? " (read-only)" : ""
        log("ADFService.openADF: === Mount Process SUCCESS\(modeLabel) for volume: \(self.currentVolumeName ?? "N/A") ===")
        return true
    }

    func selectPartition(_ index: Int) -> Bool {
        guard index >= 0 && index < partitions.count else { return false }
        let outcome: (mounted: Bool, readOnly: Bool) = ADFLibSync.withLock {
            guard let dev = volumeBox.device else { return (false, false) }
            if let oldVol = volumeBox.volume {
                adfVolUnMount(oldVol)
                volumeBox.volume = nil
            }
            if !dev.pointee.readOnly,
               let rwVol = adfVolMount(dev, Int32(index), AdfAccessMode(rawValue: ACCESS_MODE_READWRITE_SWIFT)) {
                volumeBox.volume = rwVol
                volumeBox.isReadOnly = rwVol.pointee.readOnly
                return (true, rwVol.pointee.readOnly)
            }
            if let roVol = adfVolMount(dev, Int32(index), AdfAccessMode(rawValue: ACCESS_MODE_READONLY_SWIFT)) {
                volumeBox.volume = roVol
                volumeBox.isReadOnly = true
                return (true, true)
            }
            return (false, false)
        }
        guard outcome.mounted else {
            log("ADFService.selectPartition: Failed to mount partition \(index).")
            return false
        }
        activePartitionIndex = index
        isReadOnly = outcome.readOnly
        currentPath = []
        populateDiskInfo()
        return true
    }

    private nonisolated static func readPartitionsLocked(dev: UnsafeMutablePointer<AdfDevice>) -> [DiskPartition] {
        let count = Int(adf_dev_partition_count(dev))
        guard count > 0 else { return [] }
        var list: [DiskPartition] = []
        list.reserveCapacity(count)
        for i in 0..<count {
            let namePtr = adf_dev_partition_name(dev, Int32(i))
            let name = namePtr.map { String(cString: $0) } ?? "Partition \(i)"
            let sizeBlocks = adf_dev_partition_size_blocks(dev, Int32(i))
            list.append(DiskPartition(id: i, name: name, sizeBlocks: sizeBlocks))
        }
        return list
    }

    private nonisolated func mountLocked(path: String, accessMode: UInt32, partitionIndex: Int32) -> [DiskPartition]? {
        let mode = AdfAccessMode(rawValue: accessMode)
        guard let dev = adfDevOpenWithDriver("dump", path, mode) else {
            return nil
        }
        guard adfDevMount(dev) == ADF_RC_OK else {
            adfDevClose(dev)
            return nil
        }
        guard let vol = adfVolMount(dev, partitionIndex, mode) else {
            adfDevUnMount(dev)
            adfDevClose(dev)
            return nil
        }
        volumeBox.device = dev
        volumeBox.volume = vol
        return Self.readPartitionsLocked(dev: dev)
    }

    private func releaseSecurityScopedAccess() {
        if let url = accessedSecurityScopedURL {
            url.stopAccessingSecurityScopedResource()
            accessedSecurityScopedURL = nil
        }
    }

    internal func populateDiskInfo() {
        struct Snapshot {
            var filesystemType: String
            var volumeLabel: String
            var isBootable: Bool
            var bootBlockType: String
            var creationDateString: String
            var diskSizeString: String
            var usedSizeString: String
            var freeSizeString: String
            var percentFullString: String
            var isReadOnly: Bool
            var isFloppyDisk: Bool
        }

        let snapshot: Snapshot? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return nil }

            var fsComponents: [String] = [adfVolIsFFS(vol) ? "FFS" : "OFS"]
            if adfVolHasINTL(vol) { fsComponents.append("INTL") }
            if adfVolHasDIRCACHE(vol) { fsComponents.append("DIRCACHE") }
            let fsSummary = fsComponents.joined(separator: " ")

            let label: String
            if let volNameCStr = vol.pointee.volName {
                label = String(cString: volNameCStr)
            } else {
                label = "Unnamed"
            }

            var bootBlock = AdfBootBlock()
            var hasBootCode = false
            var hasValidChecksum = false
            let isBootableResult: Bool
            let bootBlockDescription: String

            if inspect_volume_bootblock(vol, &bootBlock, &hasBootCode, &hasValidChecksum) == ADF_RC_OK {
                let flags = UInt8(bitPattern: bootBlock.dosType.3)
                let dosFlagsDescription = Self.describeDosFlags(flags)

                if hasBootCode && hasValidChecksum {
                    isBootableResult = true
                    let matchesStandard = Self.bootBlockMatchesStandardAmigaDOS(bootBlock)
                    if matchesStandard {
                        bootBlockDescription = "Standard AmigaDOS (\(dosFlagsDescription))"
                    } else {
                        bootBlockDescription = "Custom Bootblock (\(dosFlagsDescription))"
                    }
                } else if hasBootCode {
                    isBootableResult = false
                    bootBlockDescription = "Invalid Checksum (\(dosFlagsDescription))"
                } else {
                    isBootableResult = false
                    bootBlockDescription = "Not Bootable (\(dosFlagsDescription))"
                }
            } else {
                isBootableResult = false
                bootBlockDescription = "N/A (Read Error)"
                log("ADFService: Could not read boot block.")
            }

            let rootBlockSector = adfVolCalcRootBlk(vol)
            var rootBlock = AdfRootBlock()
            let creationStr: String
            if rootBlockSector >= 0 && adfReadRootBlock(vol, UInt32(rootBlockSector), &rootBlock) == ADF_RC_OK {
                creationStr = AmigaDateFormatting.formatRootCreationDate(rootBlock)
            } else {
                creationStr = "N/A (RootBlock Error)"
                log("ADFService: Failed to read root block.")
            }

            let totalBlocks = Int64(adfVolGetSizeInBlocks(vol))
            let freeBlocks = Int64(adfCountFreeBlocks(vol))
            let usedBlocks = max(0, totalBlocks - freeBlocks)
            let blockSize = Int64(vol.pointee.blockSize)

            let diskSizeStr: String
            let usedSizeStr: String
            let freeSizeStr: String
            let percentStr: String

            if blockSize > 0 {
                diskSizeStr = "\((totalBlocks * blockSize) / 1024) KB"
                usedSizeStr = "\((usedBlocks * blockSize) / 1024) KB"
                freeSizeStr = "\((freeBlocks * blockSize) / 1024) KB"
                if totalBlocks > 0 {
                    let percent = Double(usedBlocks) * 100.0 / Double(totalBlocks)
                    percentStr = String(format: "%.0f%%", percent)
                } else {
                    percentStr = "0%"
                }
            } else {
                diskSizeStr = "N/A"
                usedSizeStr = "N/A"
                freeSizeStr = "N/A"
                percentStr = "N/A"
                log("ADFService: Invalid block size from volume.")
            }

            return Snapshot(
                filesystemType: fsSummary,
                volumeLabel: label,
                isBootable: isBootableResult,
                bootBlockType: bootBlockDescription,
                creationDateString: creationStr,
                diskSizeString: diskSizeStr,
                usedSizeString: usedSizeStr,
                freeSizeString: freeSizeStr,
                percentFullString: percentStr,
                isReadOnly: vol.pointee.readOnly,
                isFloppyDisk: adf_vol_is_floppy(vol)
            )
        }

        guard let snapshot else {
            resetDiskInfo()
            return
        }

        self.filesystemType = snapshot.filesystemType
        self.volumeLabel = snapshot.volumeLabel
        self.currentVolumeName = snapshot.volumeLabel
        self.isBootable = snapshot.isBootable
        self.bootBlockType = snapshot.bootBlockType
        self.creationDateString = snapshot.creationDateString
        self.diskSizeString = snapshot.diskSizeString
        self.usedSizeString = snapshot.usedSizeString
        self.freeSizeString = snapshot.freeSizeString
        self.percentFullString = snapshot.percentFullString
        self.isReadOnly = snapshot.isReadOnly
        self.isFloppyDisk = snapshot.isFloppyDisk
    }

    internal nonisolated static func describeDosFlags(_ flags: UInt8) -> String {
        var parts: [String] = [(flags & FS_TYPE_FFS_SWIFT) != 0 ? "FFS" : "OFS"]
        if (flags & FS_TYPE_INTL_SWIFT) != 0 { parts.append("INTL") }
        if (flags & FS_TYPE_DIRCACHE_SWIFT) != 0 { parts.append("DIRCACHE") }
        return parts.joined(separator: "+")
    }

    private nonisolated static func bootBlockMatchesStandardAmigaDOS(_ bootBlock: AdfBootBlock) -> Bool {
        withUnsafeBytes(of: bootBlock.data) { raw in
            guard raw.count >= standardBootCodeBytes.count else { return false }
            return raw.prefix(standardBootCodeBytes.count).elementsEqual(standardBootCodeBytes)
        }
    }

    func closeADF() {
        ADFLibSync.withLock {
            volumeBox.closeLocked()
        }
        releaseSecurityScopedAccess()
        resetDiskInfo()
        currentPath = []
        log("ADFService: ADF closed.")
    }
}
