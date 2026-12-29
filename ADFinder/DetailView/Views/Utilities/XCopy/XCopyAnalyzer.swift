//
//  XCopyAnalyzer.swift
//  ADFinder
//

import Foundation

enum XCopyAnalyzer {
    private static let sectorSize = XCopyDiskGeometry.sectorSize
    private static let adfTypeHeader: Int32 = 2
    private static let adfTypeData: Int32 = 8
    private static let adfTypeList: Int32 = 16
    private static let adfTypeDirCache: Int32 = 33
    private static let adfSecTypeRoot: Int32 = 1
    private static let adfSecTypeDir: Int32 = 2
    private static let adfSecTypeFile: Int32 = -3
    private static let adfHashTableCount = 72
    private static let maxBitmapBlocksRoot = 25
    private static let maxBitmapBlocksExt = 127
    private static let maxNameLength = 30

    // MARK: - Endian & Checksum Helpers (matching ADFlib adf_raw.c)

    static func readUInt32BE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    static func readInt32BE(_ bytes: [UInt8], at offset: Int) -> Int32 {
        Int32(bitPattern: readUInt32BE(bytes, at: offset))
    }

    static func bootBlockChecksum(_ data: Data) -> UInt32 {
        let bytes = Array(data)
        return bootBlockChecksum(bytes)
    }

    static func bootBlockChecksum(_ bytes: [UInt8]) -> UInt32 {
        guard bytes.count >= 1024 else { return 0 }
        var sum: UInt32 = 0
        for i in 0..<256 where i != 1 {
            let word = readUInt32BE(bytes, at: i * 4)
            if (UInt32.max - sum) < word {
                sum &+= 1
            }
            sum &+= word
        }
        return ~sum
    }

    static func normalBlockChecksum(_ block: Data, checksumOffset: Int = 20) -> UInt32 {
        let bytes = Array(block)
        return normalBlockChecksum(bytes, startOffset: 0, checksumOffset: checksumOffset)
    }

    static func normalBlockChecksum(_ bytes: [UInt8], startOffset: Int, checksumOffset: Int = 20) -> UInt32 {
        guard startOffset >= 0, startOffset + sectorSize <= bytes.count else { return 0 }
        let skipIndex = checksumOffset / 4
        var sum: UInt32 = 0
        for i in 0..<(sectorSize / 4) where i != skipIndex {
            sum &+= readUInt32BE(bytes, at: startOffset + i * 4)
        }
        return 0 &- sum
    }

    static func bitmapBlockChecksum(_ block: Data) -> UInt32 {
        let bytes = Array(block)
        return bitmapBlockChecksum(bytes, startOffset: 0)
    }

    static func bitmapBlockChecksum(_ bytes: [UInt8], startOffset: Int) -> UInt32 {
        guard startOffset >= 0, startOffset + sectorSize <= bytes.count else { return 0 }
        var sum: UInt32 = 0
        for i in 1..<128 {
            sum &-= readUInt32BE(bytes, at: startOffset + i * 4)
        }
        return sum
    }

    // MARK: - Geometry

    static func detectGeometry(byteCount: Int) -> (geometry: XCopyDiskGeometry, isStandardSize: Bool) {
        if byteCount == XCopyDiskGeometry.dd.expectedByteCount {
            return (.dd, true)
        }
        if byteCount == XCopyDiskGeometry.hd.expectedByteCount {
            return (.hd, true)
        }
        if byteCount > XCopyDiskGeometry.dd.expectedByteCount {
            return (.hd, false)
        }
        return (.dd, false)
    }

    static func filesystemLabel(isDOS: Bool, flags: UInt8) -> String {
        guard isDOS else { return "NDOS" }
        let base = (flags & 1) != 0 ? "FFS" : "OFS"
        let hasDirCache = (flags & 4) != 0
        let hasIntl = (flags & 2) != 0
        if hasDirCache {
            return "\(base)+DC"
        }
        if hasIntl {
            return "\(base)+INTL"
        }
        return base
    }

    // MARK: - Full Disk Analysis

    static func analyzeDisk(data: Data, url: URL? = nil, fileName: String? = nil) -> XCopyDiskReport {
        let bytes = Array(data)
        let resolvedName = fileName ?? url?.lastPathComponent ?? "untitled.adf"
        let (geometry, isStandardSize) = detectGeometry(byteCount: bytes.count)
        let totalSectors = geometry.totalSectors

        // Sector metadata arrays
        var kinds = Array(repeating: XCopySectorKind.unknown, count: totalSectors)
        var owners = Array<String?>(repeating: nil, count: totalSectors)
        var checksumValid = Array<Bool?>(repeating: nil, count: totalSectors)
        var errorCodes = Array<XCopyErrorCode?>(repeating: nil, count: totalSectors)
        var allocated = Array(repeating: false, count: totalSectors)

        // Bootblock inspection
        var isDOS = false
        var isCustomTrackloader = false
        var dosFlags: UInt8 = 0
        var isBootable = false
        var bootChecksumValid = false

        if bytes.count >= 1024 {
            let hasDOSHeader = bytes[0] == 0x44 && bytes[1] == 0x4F && bytes[2] == 0x53 && bytes[3] <= 7
            isDOS = hasDOSHeader
            if hasDOSHeader {
                dosFlags = bytes[3]
                let storedBootSum = readUInt32BE(bytes, at: 4)
                let computedBootSum = bootBlockChecksum(bytes)
                var hasBootCode = false
                for i in 12..<1024 where bytes[i] != 0 {
                    hasBootCode = true
                    break
                }
                if hasBootCode || storedBootSum != 0 {
                    bootChecksumValid = (storedBootSum == computedBootSum)
                } else {
                    bootChecksumValid = true
                }
                isBootable = hasBootCode && bootChecksumValid

                for s in 0..<2 {
                    kinds[s] = .boot
                    allocated[s] = true
                    ownerAssign(s, path: "<Bootblock>", owners: &owners)
                    checksumValid[s] = bootChecksumValid
                    if !bootChecksumValid {
                        errorCodes[s] = .headerChecksum
                    }
                }
            } else {
                for s in 0..<2 {
                    kinds[s] = isSectorZero(bytes, sector: s) ? .empty : .ndos
                    if !isSectorZero(bytes, sector: s) {
                        allocated[s] = true
                    }
                }
            }
        } else {
            for s in 0..<min(2, totalSectors) {
                errorCodes[s] = .sizeOrFormat
            }
        }

        // Rootblock, bitmap, and graph walk (DOS disks only)
        var volumeName = ""
        var bitmapValid = false
        var freeBlocks = 0
        var usedBlocks = 0
        let isFFS = (dosFlags & 1) != 0
        let hasDirCache = (dosFlags & 4) != 0

        let rootSector = geometry.rootBlockSector
        let rootOffset = rootSector * sectorSize

        if isDOS && rootOffset + sectorSize <= bytes.count {
            let rootType = readInt32BE(bytes, at: rootOffset)
            let rootSecType = readInt32BE(bytes, at: rootOffset + 0x1FC)

            if rootType != adfTypeHeader || rootSecType != adfSecTypeRoot {
                // Valid DOS\0 bootblock with raw non-AmigaDOS data at the root sector -> custom trackloader (NDOS).
                isDOS = false
                isCustomTrackloader = true
            } else {
                let storedSum = readUInt32BE(bytes, at: rootOffset + 20)
                let computedSum = normalBlockChecksum(bytes, startOffset: rootOffset, checksumOffset: 20)
                let rootSumOK = (storedSum == computedSum)

                kinds[rootSector] = .root
                allocated[rootSector] = true
                owners[rootSector] = "<Rootblock>"
                checksumValid[rootSector] = rootSumOK
                if !rootSumOK {
                    errorCodes[rootSector] = .headerChecksum
                }

                volumeName = readAmigaString(bytes, lengthOffset: rootOffset + 0x1B0, stringOffset: rootOffset + 0x1B1)
                let bmFlag = readInt32BE(bytes, at: rootOffset + 0x138)
                bitmapValid = (bmFlag == -1)

                // Gather bitmap block sector numbers from root + extension blocks
                var bitmapSectors: [Int] = []
                for i in 0..<maxBitmapBlocksRoot {
                    let s = Int(readInt32BE(bytes, at: rootOffset + 0x13C + i * 4))
                    if s >= 2 && s < totalSectors {
                        bitmapSectors.append(s)
                    }
                }

                var bmExt = Int(readInt32BE(bytes, at: rootOffset + 0x1A0))
                var visitedBmExt = Set<Int>()
                while bmExt >= 2 && bmExt < totalSectors && visitedBmExt.insert(bmExt).inserted {
                    let extOffset = bmExt * sectorSize
                    guard extOffset + sectorSize <= bytes.count else { break }
                    kinds[bmExt] = .bitmap
                    allocated[bmExt] = true
                    owners[bmExt] = "<Bitmap Ext>"
                    for i in 0..<maxBitmapBlocksExt {
                        let s = Int(readInt32BE(bytes, at: extOffset + i * 4))
                        if s >= 2 && s < totalSectors {
                            bitmapSectors.append(s)
                        }
                    }
                    bmExt = Int(readInt32BE(bytes, at: extOffset + 0x1FC))
                }

                // Validate bitmap blocks & decode allocation bitset
                var bitmapMapWords: [[UInt32]] = []
                for bmSector in bitmapSectors {
                    let bmOffset = bmSector * sectorSize
                    guard bmOffset + sectorSize <= bytes.count else {
                        errorCodes[bmSector] = .sizeOrFormat
                        continue
                    }
                    let bmStored = readUInt32BE(bytes, at: bmOffset)
                    let bmComputed = bitmapBlockChecksum(bytes, startOffset: bmOffset)
                    let bmOK = (bmStored == bmComputed)
                    kinds[bmSector] = .bitmap
                    allocated[bmSector] = true
                    owners[bmSector] = "<Bitmap>"
                    checksumValid[bmSector] = bmOK
                    if !bmOK {
                        bitmapValid = false
                        errorCodes[bmSector] = .headerChecksum
                    }
                    var words = [UInt32]()
                    words.reserveCapacity(127)
                    for w in 1..<128 {
                        words.append(readUInt32BE(bytes, at: bmOffset + w * 4))
                    }
                    bitmapMapWords.append(words)
                }

                if !bitmapMapWords.isEmpty {
                    for sect in 2..<totalSectors {
                        let sectOfMap = sect - 2
                        let blockIdx = sectOfMap / (127 * 32)
                        let wordIdx = (sectOfMap / 32) % 127
                        let bitIdx = sectOfMap % 32
                        if blockIdx < bitmapMapWords.count {
                            let isFree = (bitmapMapWords[blockIdx][wordIdx] & (UInt32(1) << bitIdx)) != 0
                            if isFree {
                                freeBlocks += 1
                            } else {
                                allocated[sect] = true
                                usedBlocks += 1
                            }
                        }
                    }
                }

                // Cycle-safe directory & file graph walk
                var visitedHeaders = Set<Int>()
                var dirQueue: [(sector: Int, path: [String])] = []

                func enqueueHashTable(tableOffset: Int, parentPath: [String]) {
                    for i in 0..<adfHashTableCount {
                        let entrySect = Int(readInt32BE(bytes, at: tableOffset + i * 4))
                        if entrySect >= 2 && entrySect < totalSectors {
                            dirQueue.append((entrySect, parentPath))
                        }
                    }
                }

                enqueueHashTable(tableOffset: rootOffset + 0x18, parentPath: [])

                var queueIndex = 0
                while queueIndex < dirQueue.count {
                    let item = dirQueue[queueIndex]
                    queueIndex += 1

                    let sect = item.sector
                    guard sect >= 2, sect < totalSectors, visitedHeaders.insert(sect).inserted else { continue }
                    let offset = sect * sectorSize
                    guard offset + sectorSize <= bytes.count else {
                        errorCodes[sect] = .sizeOrFormat
                        continue
                    }

                    let blockType = readInt32BE(bytes, at: offset)
                    let secType = readInt32BE(bytes, at: offset + 0x1FC)
                    let storedHeaderSum = readUInt32BE(bytes, at: offset + 20)
                    let computedHeaderSum = normalBlockChecksum(bytes, startOffset: offset, checksumOffset: 20)
                    let headerSumOK = (storedHeaderSum == computedHeaderSum)
                    let name = readAmigaString(bytes, lengthOffset: offset + 0x1B0, stringOffset: offset + 0x1B1)
                    let entryPath = item.path + (name.isEmpty ? ["<unnamed>"] : [name])
                    let fullPath = entryPath.joined(separator: "/")

                    // Follow hash collision chain regardless of entry type
                    let nextSameHash = Int(readInt32BE(bytes, at: offset + 0x1F0))
                    if nextSameHash >= 2 && nextSameHash < totalSectors {
                        dirQueue.append((nextSameHash, item.path))
                    }

                    if blockType == adfTypeHeader && secType == adfSecTypeDir {
                        kinds[sect] = .directory
                        allocated[sect] = true
                        owners[sect] = fullPath
                        checksumValid[sect] = headerSumOK
                        if !headerSumOK {
                            errorCodes[sect] = .headerChecksum
                        }

                        if headerSumOK {
                            enqueueHashTable(tableOffset: offset + 0x18, parentPath: entryPath)
                            if hasDirCache {
                                var dcSect = Int(readInt32BE(bytes, at: offset + 0x1F8))
                                var visitedDC = Set<Int>()
                                while dcSect >= 2 && dcSect < totalSectors && visitedDC.insert(dcSect).inserted {
                                    let dcOffset = dcSect * sectorSize
                                    guard dcOffset + sectorSize <= bytes.count else {
                                        errorCodes[dcSect] = .sizeOrFormat
                                        break
                                    }
                                    let dcType = readInt32BE(bytes, at: dcOffset)
                                    let dcStored = readUInt32BE(bytes, at: dcOffset + 20)
                                    let dcComputed = normalBlockChecksum(bytes, startOffset: dcOffset, checksumOffset: 20)
                                    let dcOK = (dcType == adfTypeDirCache && dcStored == dcComputed)
                                    kinds[dcSect] = .dirCache
                                    allocated[dcSect] = true
                                    owners[dcSect] = fullPath
                                    checksumValid[dcSect] = dcOK
                                    if !dcOK {
                                        errorCodes[dcSect] = .headerChecksum
                                    }
                                    dcSect = Int(readInt32BE(bytes, at: dcOffset + 0x10))
                                }
                            }
                        }
                    } else if blockType == adfTypeHeader && secType == adfSecTypeFile {
                        kinds[sect] = .fileHeader
                        allocated[sect] = true
                        owners[sect] = fullPath
                        checksumValid[sect] = headerSumOK
                        if !headerSumOK {
                            errorCodes[sect] = .headerChecksum
                        }

                        if headerSumOK {
                            recordDataBlocks(
                                bytes: bytes,
                                tableOffset: offset + 0x18,
                                totalSectors: totalSectors,
                                ownerPath: fullPath,
                                isFFS: isFFS,
                                kinds: &kinds,
                                allocated: &allocated,
                                owners: &owners,
                                checksumValid: &checksumValid,
                                errorCodes: &errorCodes
                            )

                            var extSect = Int(readInt32BE(bytes, at: offset + 0x1F8))
                            var visitedExt = Set<Int>()
                            while extSect >= 2 && extSect < totalSectors && visitedExt.insert(extSect).inserted {
                                let extOffset = extSect * sectorSize
                                guard extOffset + sectorSize <= bytes.count else {
                                    errorCodes[extSect] = .sizeOrFormat
                                    break
                                }
                                let extType = readInt32BE(bytes, at: extOffset)
                                let extStored = readUInt32BE(bytes, at: extOffset + 20)
                                let extComputed = normalBlockChecksum(bytes, startOffset: extOffset, checksumOffset: 20)
                                let extOK = (extType == adfTypeList && extStored == extComputed)
                                kinds[extSect] = .fileList
                                allocated[extSect] = true
                                owners[extSect] = fullPath
                                checksumValid[extSect] = extOK
                                if !extOK {
                                    errorCodes[extSect] = .headerChecksum
                                    break
                                }
                                recordDataBlocks(
                                    bytes: bytes,
                                    tableOffset: extOffset + 0x18,
                                    totalSectors: totalSectors,
                                    ownerPath: fullPath,
                                    isFFS: isFFS,
                                    kinds: &kinds,
                                    allocated: &allocated,
                                    owners: &owners,
                                    checksumValid: &checksumValid,
                                    errorCodes: &errorCodes
                                )
                                extSect = Int(readInt32BE(bytes, at: extOffset + 0x1F8))
                            }
                        }
                    } else if blockType != adfTypeHeader || !headerSumOK {
                        // Pointer from a valid hash table landed on an invalid header block
                        kinds[sect] = .unknown
                        owners[sect] = fullPath
                        checksumValid[sect] = false
                        errorCodes[sect] = .headerChecksum
                    }
                }
            }
        } else if isDOS {
            // Root block out of bounds on truncated DOS image
            if rootSector < totalSectors {
                errorCodes[rootSector] = .sizeOrFormat
            }
        }

        // Build 160 tracks (cylinder 0..<80, head 0..1)
        var tracks: [XCopyTrackInfo] = []
        tracks.reserveCapacity(geometry.totalTracks)

        for cyl in 0..<geometry.cylinders {
            for head in 0..<geometry.heads {
                let linearTrack = cyl * geometry.heads + head
                let startSect = linearTrack * geometry.sectorsPerTrack
                var sectorInfos: [XCopySectorInfo] = []
                sectorInfos.reserveCapacity(geometry.sectorsPerTrack)

                var trackTruncated = false
                var trackHasHeaderError = false
                var trackHasDataError = false
                var trackHasNonZero = false
                var trackHasAllocatedOrMeta = false

                for offsetInTrack in 0..<geometry.sectorsPerTrack {
                    let sect = startSect + offsetInTrack
                    let byteStart = sect * sectorSize
                    let inBounds = (byteStart + sectorSize <= bytes.count)

                    var sKind = kinds[sect]
                    var sErr = errorCodes[sect]
                    let sAlloc = allocated[sect]
                    let sChecksum = checksumValid[sect]

                    if !inBounds {
                        trackTruncated = true
                        sErr = .sizeOrFormat
                        sKind = .unknown
                    } else {
                        let nonZero = !isSectorZero(bytes, sector: sect)
                        if nonZero {
                            trackHasNonZero = true
                        }
                        if sKind == .unknown {
                            if !isDOS {
                                sKind = nonZero ? .ndos : .empty
                            } else {
                                sKind = sAlloc ? .data : .empty
                            }
                        }
                    }

                    if sAlloc || (sKind != .empty && sKind != .unknown) {
                        trackHasAllocatedOrMeta = true
                    }
                    if sErr == .headerChecksum { trackHasHeaderError = true }
                    if sErr == .dataChecksum { trackHasDataError = true }

                    sectorInfos.append(XCopySectorInfo(
                        sectorIndex: sect,
                        sectorInTrack: offsetInTrack,
                        allocated: sAlloc,
                        kind: sKind,
                        ownerPath: owners[sect],
                        checksumValid: sChecksum,
                        errorCode: sErr,
                        differsFromTarget: false
                    ))
                }

                let trackStatus: XCopyTrackStatus
                if trackTruncated {
                    trackStatus = .error(.sizeOrFormat)
                } else if trackHasHeaderError {
                    trackStatus = .error(.headerChecksum)
                } else if trackHasDataError {
                    trackStatus = .error(.dataChecksum)
                } else if isCustomTrackloader && linearTrack == 0 && bootChecksumValid {
                    let hasExtraNDOS = sectorInfos.contains(where: { $0.sectorIndex >= 2 && $0.kind == .ndos })
                    trackStatus = hasExtraNDOS ? .ndos : .ok
                } else if !isDOS {
                    trackStatus = trackHasNonZero ? .ndos : .empty
                } else if !trackHasAllocatedOrMeta {
                    trackStatus = .empty
                } else {
                    trackStatus = .ok
                }

                tracks.append(XCopyTrackInfo(
                    cylinder: cyl,
                    head: head,
                    linearTrack: linearTrack,
                    status: trackStatus,
                    sectors: sectorInfos
                ))
            }
        }

        // Preserve accurate FFS flag check for info display
        _ = isFFS

        let resolvedFSLabel = isCustomTrackloader
            ? "NDOS (Trackloader)"
            : filesystemLabel(isDOS: isDOS, flags: dosFlags)

        return XCopyDiskReport(
            url: url,
            fileName: resolvedName,
            byteCount: bytes.count,
            geometry: geometry,
            isStandardSize: isStandardSize,
            isDOS: isDOS,
            isCustomTrackloader: isCustomTrackloader,
            dosFlags: dosFlags,
            filesystemLabel: resolvedFSLabel,
            volumeName: volumeName,
            isBootable: isBootable,
            bootChecksumValid: bootChecksumValid,
            bitmapValid: bitmapValid,
            freeBlocks: freeBlocks,
            usedBlocks: usedBlocks,
            tracks: tracks
        )
    }

    // MARK: - Track-by-Track Diff

    static func compareTracks(
        sourceData: Data,
        targetData: Data,
        sourceURL: URL?,
        targetURL: URL?
    ) -> XCopyDiskReport {
        let baseReport = analyzeDisk(data: sourceData, url: sourceURL)
        let srcBytes = Array(sourceData)
        let dstBytes = Array(targetData)
        let geometry = baseReport.geometry

        var diffTracks: [XCopyTrackInfo] = []
        diffTracks.reserveCapacity(baseReport.tracks.count)

        for track in baseReport.tracks {
            var updatedSectors: [XCopySectorInfo] = []
            updatedSectors.reserveCapacity(track.sectors.count)

            var hasSizeError = false
            var hasDiff = false
            var bothZero = true

            for sector in track.sectors {
                let start = sector.sectorIndex * sectorSize
                let end = start + sectorSize
                let srcInBounds = end <= srcBytes.count
                let dstInBounds = end <= dstBytes.count

                let differs: Bool
                if !srcInBounds || !dstInBounds {
                    hasSizeError = true
                    differs = (srcInBounds != dstInBounds)
                    bothZero = false
                } else {
                    var sectorDiff = false
                    for idx in start..<end {
                        let a = srcBytes[idx]
                        let b = dstBytes[idx]
                        if a != 0 || b != 0 { bothZero = false }
                        if a != b {
                            sectorDiff = true
                        }
                    }
                    differs = sectorDiff
                }

                if differs { hasDiff = true }

                updatedSectors.append(XCopySectorInfo(
                    sectorIndex: sector.sectorIndex,
                    sectorInTrack: sector.sectorInTrack,
                    allocated: sector.allocated,
                    kind: sector.kind,
                    ownerPath: sector.ownerPath,
                    checksumValid: sector.checksumValid,
                    errorCode: (!srcInBounds || !dstInBounds) ? .sizeOrFormat : sector.errorCode,
                    differsFromTarget: differs
                ))
            }

            let status: XCopyTrackStatus
            if hasSizeError {
                status = .error(.sizeOrFormat)
            } else if hasDiff {
                status = .differs
            } else if bothZero {
                status = .empty
            } else {
                status = .ok
            }

            diffTracks.append(XCopyTrackInfo(
                cylinder: track.cylinder,
                head: track.head,
                linearTrack: track.linearTrack,
                status: status,
                sectors: updatedSectors
            ))
        }

        _ = targetURL
        return XCopyDiskReport(
            url: baseReport.url,
            fileName: baseReport.fileName,
            byteCount: baseReport.byteCount,
            geometry: geometry,
            isStandardSize: baseReport.isStandardSize && srcBytes.count == dstBytes.count,
            isDOS: baseReport.isDOS,
            isCustomTrackloader: baseReport.isCustomTrackloader,
            dosFlags: baseReport.dosFlags,
            filesystemLabel: baseReport.filesystemLabel,
            volumeName: baseReport.volumeName,
            isBootable: baseReport.isBootable,
            bootChecksumValid: baseReport.bootChecksumValid,
            bitmapValid: baseReport.bitmapValid,
            freeBlocks: baseReport.freeBlocks,
            usedBlocks: baseReport.usedBlocks,
            tracks: diffTracks
        )
    }

    static func extractBootblockStrings(from bootData: Data, minLength: Int = 6) -> [String] {
        let bytes = Array(bootData.prefix(1024))
        guard bytes.count > 12 else { return [] }

        var results: [String] = []
        var seen = Set<String>()
        var current: [UInt8] = []

        func flush() {
            defer { current.removeAll(keepingCapacity: true) }
            guard let raw = String(bytes: current, encoding: .isoLatin1) else { return }
            let collapsed = collapseLongSpaces(raw).trimmingCharacters(in: .whitespaces)
            guard collapsed.count >= minLength else { return }
            let asciiLetters = collapsed.filter { $0.isASCII && $0.isLetter }.count
            guard asciiLetters >= 3 else { return }
            // Skip pure separator lines made mostly of dashes
            if collapsed.allSatisfy({ $0 == "-" || $0 == "_" || $0 == "=" || $0 == " " }) {
                return
            }
            if seen.insert(collapsed).inserted {
                results.append(collapsed)
            }
        }

        for idx in 12..<bytes.count {
            let b = bytes[idx]
            if (b >= 0x20 && b <= 0x7E) || b >= 0xA0 {
                current.append(b)
            } else {
                flush()
            }
        }
        flush()
        return results
    }

    private static func collapseLongSpaces(_ text: String) -> String {
        var output = ""
        output.reserveCapacity(text.count)
        var spaceRun = 0
        for ch in text {
            if ch == " " {
                spaceRun += 1
                if spaceRun <= 2 {
                    output.append(ch)
                }
            } else {
                spaceRun = 0
                output.append(ch)
            }
        }
        return output
    }

    // MARK: - Private Helpers

    private static func recordDataBlocks(
        bytes: [UInt8],
        tableOffset: Int,
        totalSectors: Int,
        ownerPath: String,
        isFFS: Bool,
        kinds: inout [XCopySectorKind],
        allocated: inout [Bool],
        owners: inout [String?],
        checksumValid: inout [Bool?],
        errorCodes: inout [XCopyErrorCode?]
    ) {
        for i in stride(from: adfHashTableCount - 1, through: 0, by: -1) {
            let dataSect = Int(readInt32BE(bytes, at: tableOffset + i * 4))
            guard dataSect >= 2 && dataSect < totalSectors else { continue }
            let offset = dataSect * sectorSize
            guard offset + sectorSize <= bytes.count else {
                errorCodes[dataSect] = .sizeOrFormat
                continue
            }
            kinds[dataSect] = .data
            allocated[dataSect] = true
            owners[dataSect] = ownerPath

            if isFFS {
                // FFS data blocks store raw 512 bytes with no header or checksum.
                checksumValid[dataSect] = true
            } else {
                let blockType = readInt32BE(bytes, at: offset)
                let storedSum = readUInt32BE(bytes, at: offset + 20)
                let computedSum = normalBlockChecksum(bytes, startOffset: offset, checksumOffset: 20)
                let ok = (blockType == adfTypeData && storedSum == computedSum)
                checksumValid[dataSect] = ok
                if !ok {
                    errorCodes[dataSect] = .dataChecksum
                }
            }
        }
    }

    private static func isSectorZero(_ bytes: [UInt8], sector: Int) -> Bool {
        let start = sector * sectorSize
        let end = start + sectorSize
        guard end <= bytes.count else { return true }
        for i in start..<end where bytes[i] != 0 {
            return false
        }
        return true
    }

    private static func readAmigaString(_ bytes: [UInt8], lengthOffset: Int, stringOffset: Int) -> String {
        guard lengthOffset >= 0, lengthOffset < bytes.count else { return "" }
        let len = min(Int(bytes[lengthOffset]), maxNameLength)
        guard len > 0, stringOffset >= 0, stringOffset + len <= bytes.count else { return "" }
        let slice = bytes[stringOffset..<(stringOffset + len)]
        return String(bytes: slice, encoding: .isoLatin1) ?? ""
    }

    private static func ownerAssign(_ sector: Int, path: String, owners: inout [String?]) {
        if sector >= 0 && sector < owners.count {
            owners[sector] = path
        }
    }
}
