//
//  ADFService+DiskUtilities.swift
//  ADFinder
//
//  Created by Mario Esposito on 7/25/25.
//

import Foundation

enum DownloadLocationHelper {
    static let bookmarkDefaultsKey = "downloadLocationBookmark"

    static func resolveDownloadDirectory() -> URL? {
        if let bookmarkData = UserDefaults.standard.data(forKey: bookmarkDefaultsKey) {
            do {
                var isStale = false
                let url = try URL(
                    resolvingBookmarkData: bookmarkData,
                    options: .withSecurityScope,
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                )
                if isStale {
                    let refreshed = try url.bookmarkData(
                        options: .withSecurityScope,
                        includingResourceValuesForKeys: nil,
                        relativeTo: nil
                    )
                    UserDefaults.standard.set(refreshed, forKey: bookmarkDefaultsKey)
                }
                return url
            } catch {
                return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            }
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    }

    static func withDownloadDirectory<T>(_ body: (URL) throws -> T) throws -> T {
        guard let url = resolveDownloadDirectory() else {
            throw NSError(
                domain: "ADFinderDownloadLocation",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not determine download location."]
            )
        }
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try body(url)
    }
}

extension ADFService {

    private nonisolated static let listingDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd-MMM-yyyy"
        return formatter
    }()

    func createDiskDump(fileURL: URL) -> (String?, URL?) {
        let label = self.volumeLabel
        return Self.createDiskDumpImpl(fileURL: fileURL, volumeLabel: label)
    }

    func createDiskDumpAsync(fileURL: URL) async -> (String?, URL?) {
        let label = self.volumeLabel
        return await ADFLibSync.runOffMain {
            Self.createDiskDumpImpl(fileURL: fileURL, volumeLabel: label)
        }
    }

    private nonisolated static func createDiskDumpImpl(fileURL: URL, volumeLabel: String) -> (String?, URL?) {
        do {
            let outputURL = try DownloadLocationHelper.withDownloadDirectory { downloadDir -> URL in
                let baseName = (volumeLabel.isEmpty || volumeLabel == "N/A")
                    ? fileURL.deletingPathExtension().lastPathComponent
                    : volumeLabel
                let invalidChars = CharacterSet(charactersIn: ":/\\?%*|\"<>")
                let cleanName = baseName.components(separatedBy: invalidChars).joined(separator: "_")
                let destination = downloadDir.appendingPathComponent("\(cleanName)_dump.txt")

                let inputHandle = try FileHandle(forReadingFrom: fileURL)
                defer { try? inputHandle.close() }

                FileManager.default.createFile(atPath: destination.path, contents: nil)
                let outputHandle = try FileHandle(forWritingTo: destination)
                defer { try? outputHandle.close() }

                let readChunkSize = 64 * 1024 // 64 KB chunks to avoid loading huge HDFs into RAM
                let bytesPerRow = 16
                var globalOffset = 0

                while true {
                    let chunk = try inputHandle.read(upToCount: readChunkSize) ?? Data()
                    if chunk.isEmpty { break }

                    var textChunk = String()
                    textChunk.reserveCapacity(chunk.count * 5)

                    chunk.withUnsafeBytes { raw in
                        guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                        var localOffset = 0
                        while localOffset < raw.count {
                            let rowLen = min(bytesPerRow, raw.count - localOffset)
                            textChunk += String(format: "%08x  ", globalOffset + localOffset)

                            var hexPart = ""
                            hexPart.reserveCapacity(bytesPerRow * 3 + 2)
                            var asciiPart = ""
                            asciiPart.reserveCapacity(bytesPerRow)

                            for j in 0..<rowLen {
                                if j == 8 { hexPart += " " }
                                let byte = base[localOffset + j]
                                hexPart += String(format: "%02x ", byte)
                                asciiPart.append((byte >= 32 && byte <= 126) ? Character(UnicodeScalar(byte)) : ".")
                            }
                            if rowLen < bytesPerRow {
                                let missing = bytesPerRow - rowLen
                                let extraGap = rowLen <= 8 ? 1 : 0
                                hexPart += String(repeating: " ", count: missing * 3 + extraGap)
                            }
                            textChunk += "\(hexPart) |\(asciiPart)|\n"
                            localOffset += rowLen
                        }
                    }

                    if let outBytes = textChunk.data(using: .utf8) {
                        try outputHandle.write(contentsOf: outBytes)
                    }
                    globalOffset += chunk.count
                }
                return destination
            }
            return (nil, outputURL)
        } catch {
            return ("Failed to create disk dump: \(error.localizedDescription)", nil)
        }
    }

    func generateDirectoryListing() -> (String?, URL?) {
        let box = volumeBox
        let label = self.volumeLabel
        let originalPath = self.currentPath
        return Self.generateDirectoryListingImpl(box: box, volumeLabel: label, restorePath: originalPath)
    }

    func generateDirectoryListingAsync() async -> (String?, URL?) {
        let box = volumeBox
        let label = self.volumeLabel
        let originalPath = self.currentPath
        return await ADFLibSync.runOffMain {
            Self.generateDirectoryListingImpl(box: box, volumeLabel: label, restorePath: originalPath)
        }
    }

    private nonisolated static func generateDirectoryListingImpl(
        box: ADFVolumeBox,
        volumeLabel: String,
        restorePath: [String]
    ) -> (String?, URL?) {
        let listingText: String? = ADFLibSync.withLock {
            guard let vol = box.volume else { return nil }
            defer { _ = navigateToPathLocked(vol: vol, path: restorePath) }

            var output = "Contents of \(volumeLabel)\n"
            output += String(repeating: "-", count: 79) + "\n"
            output += " PERMSSN     UID  GID    PACKED    SIZE RATIO     CRC-STAMP         NAME\n"
            output += String(repeating: "-", count: 79) + "\n"
            output += _recursiveListLocked(vol: vol, path: [], pathPrefix: "")
            return output
        }

        guard let output = listingText else {
            return ("Volume not mounted.", nil)
        }

        do {
            let outputURL = try DownloadLocationHelper.withDownloadDirectory { downloadDir -> URL in
                let baseName = (volumeLabel.isEmpty || volumeLabel == "N/A") ? "UntitledDisk" : volumeLabel
                let invalidChars = CharacterSet(charactersIn: ":/\\?%*|\"<>")
                let cleanName = baseName.components(separatedBy: invalidChars).joined(separator: "_")
                let destination = downloadDir.appendingPathComponent("\(cleanName)_dirs.txt")
                try output.write(to: destination, atomically: true, encoding: .utf8)
                return destination
            }
            return (nil, outputURL)
        } catch {
            return ("Failed to save directory listing: \(error.localizedDescription)", nil)
        }
    }

    internal nonisolated static func protectionBitsToString(_ bits: UInt32) -> String {
        var string = "---"
        string += (bits & FIBF_HOLD_SWIFT) != 0 ? "h" : "-"
        string += (bits & FIBF_SCRIPT_SWIFT) != 0 ? "s" : "-"
        string += (bits & FIBF_PURE_SWIFT) != 0 ? "p" : "-"
        string += (bits & FIBF_ARCHIVE_SWIFT) != 0 ? "a" : "-"
        string += (bits & ACCMASK_R_SWIFT) == 0 ? "r" : "-"
        string += (bits & ACCMASK_W_SWIFT) == 0 ? "w" : "-"
        string += (bits & ACCMASK_E_SWIFT) == 0 ? "e" : "-"
        string += (bits & ACCMASK_D_SWIFT) == 0 ? "d" : "-"
        return string
    }

    private nonisolated static func _recursiveListLocked(
        vol: UnsafeMutablePointer<AdfVolume>,
        path: [String],
        pathPrefix: String
    ) -> String {
        var resultString = ""
        let entries = listDirectoryLocked(vol: vol, path: path)

        for entry in entries {
            let fullPath = pathPrefix + entry.name
            let perms = protectionBitsToString(entry.protectionBits).padding(toLength: 11, withPad: " ", startingAt: 0)

            if entry.type == .directory {
                resultString += "\(perms)    0    0         -       - ---       ---- -------- \(fullPath)/\n"
                let childPath = path + [entry.name]
                if navigateToPathLocked(vol: vol, path: childPath) {
                    resultString += _recursiveListLocked(vol: vol, path: childPath, pathPrefix: fullPath + "/")
                    _ = navigateToPathLocked(vol: vol, path: path)
                }
            } else if entry.type == .file {
                let sizeStr = String(entry.size).padding(toLength: 8, withPad: " ", startingAt: 0)
                let dateStr = listingDateFormatter.string(from: entry.date).padding(toLength: 12, withPad: " ", startingAt: 0)
                resultString += "\(perms)    0    0 \(sizeStr) \(sizeStr) 100.0%    ---- \(dateStr) \(fullPath)\n"
            }
        }
        return resultString
    }

    func verifyDiskIntegrityAsync() async -> DiskIntegrityResult? {
        let box = volumeBox
        return await ADFLibSync.runOffMain {
            ADFLibSync.withLock {
                guard let vol = box.volume else { return nil }
                var report = AdfIntegrityReport()
                guard check_volume_integrity_c(vol, &report).rawValue == ADF_RC_OK_SWIFT else {
                    return nil
                }
                return DiskIntegrityResult(
                    directoryErrors: report.directory_errors,
                    bitmapValid: report.bitmap_valid,
                    bootblockReadable: report.bootblock_readable,
                    bootblockHasCode: report.bootblock_has_code,
                    bootblockChecksumValid: report.bootblock_checksum_valid,
                    rootblockReadable: report.rootblock_readable,
                    totalBlocks: report.total_blocks,
                    freeBlocks: report.free_blocks,
                    usedBlocks: report.used_blocks,
                    volumeReadOnly: report.volume_read_only,
                    deviceReadOnly: report.device_read_only
                )
            }
        }
    }
}
