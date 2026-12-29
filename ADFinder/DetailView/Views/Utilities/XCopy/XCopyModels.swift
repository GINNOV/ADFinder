//
//  XCopyModels.swift
//  ADFinder
//

import Foundation

enum XCopyMode: String, CaseIterable, Identifiable, Sendable {
    case dosCopy = "DOSCOPY"
    case rawCopy = "RAW COPY"
    case checkdisk = "CHECKDISK"
    case diff = "DIFF"
    case format = "FORMAT"
    case batch = "BATCH"

    var id: String { rawValue }
}

enum XCopySpeed: String, CaseIterable, Identifiable, Sendable {
    case classic = "CLASSIC"
    case turbo = "TURBO"

    var id: String { rawValue }
}

enum XCopyErrorCode: Int, Sendable, Equatable, CustomStringConvertible {
    case sizeOrFormat = 1
    case headerChecksum = 4
    case dataChecksum = 6
    case verifyMismatch = 8

    var description: String {
        switch self {
        case .sizeOrFormat:
            return "SIZE/FMT"
        case .headerChecksum:
            return "HDR CSUM"
        case .dataChecksum:
            return "DATA CSUM"
        case .verifyMismatch:
            return "VERIFY"
        }
    }
}

enum XCopyTrackStatus: Equatable, Sendable {
    case idle
    case reading
    case writing
    case verifying
    case ok
    case empty
    case ndos
    case differs
    case error(XCopyErrorCode)

    var glyph: String {
        switch self {
        case .idle: return ""
        case .reading: return "R"
        case .writing: return "W"
        case .verifying: return "V"
        case .ok: return "0"
        case .empty: return "U"
        case .ndos: return "N"
        case .differs: return "D"
        case .error(let code): return "\(code.rawValue)"
        }
    }

    var isError: Bool {
        if case .error = self { return true }
        return false
    }

    var label: String {
        switch self {
        case .idle: return "IDLE"
        case .reading: return "READING"
        case .writing: return "WRITING"
        case .verifying: return "VERIFYING"
        case .ok: return "OK"
        case .empty: return "EMPTY"
        case .ndos: return "NDOS"
        case .differs: return "DIFFERS"
        case .error(let code): return "ERR \(code.rawValue) (\(code.description))"
        }
    }
}

enum XCopySectorKind: String, Sendable, Equatable {
    case boot = "BOOT"
    case root = "ROOT"
    case bitmap = "BITMAP"
    case directory = "DIR"
    case fileHeader = "FILEHDR"
    case fileList = "FILELIST"
    case dirCache = "DIRCACHE"
    case data = "DATA"
    case ndos = "NDOS"
    case empty = "EMPTY"
    case unknown = "UNKNOWN"
}

struct XCopySectorInfo: Identifiable, Equatable, Sendable {
    var id: Int { sectorIndex }
    let sectorIndex: Int
    let sectorInTrack: Int
    let allocated: Bool
    let kind: XCopySectorKind
    let ownerPath: String?
    let checksumValid: Bool?
    let errorCode: XCopyErrorCode?
    let differsFromTarget: Bool
}

struct XCopyTrackInfo: Identifiable, Equatable, Sendable {
    var id: Int { linearTrack }
    let cylinder: Int
    let head: Int
    let linearTrack: Int
    var status: XCopyTrackStatus
    let sectors: [XCopySectorInfo]
}

struct XCopyDiskGeometry: Equatable, Sendable {
    let cylinders: Int
    let heads: Int
    let sectorsPerTrack: Int
    let isHD: Bool

    static let dd = XCopyDiskGeometry(cylinders: 80, heads: 2, sectorsPerTrack: 11, isHD: false)
    static let hd = XCopyDiskGeometry(cylinders: 80, heads: 2, sectorsPerTrack: 22, isHD: true)
    static let sectorSize = 512

    var totalTracks: Int { cylinders * heads }
    var totalSectors: Int { totalTracks * sectorsPerTrack }
    var bytesPerTrack: Int { sectorsPerTrack * Self.sectorSize }
    var expectedByteCount: Int { totalSectors * Self.sectorSize }
    var rootBlockSector: Int { totalSectors / 2 }
    var label: String { isHD ? "HD 1.76M" : "DD 880K" }
}

struct XCopyDiskReport: Equatable, Sendable {
    let url: URL?
    let fileName: String
    let byteCount: Int
    let geometry: XCopyDiskGeometry
    let isStandardSize: Bool
    let isDOS: Bool
    let isCustomTrackloader: Bool
    let dosFlags: UInt8
    let filesystemLabel: String
    let volumeName: String
    let isBootable: Bool
    let bootChecksumValid: Bool
    let bitmapValid: Bool
    let freeBlocks: Int
    let usedBlocks: Int
    let tracks: [XCopyTrackInfo]

    var okTrackCount: Int { tracks.filter { $0.status == .ok }.count }
    var emptyTrackCount: Int { tracks.filter { $0.status == .empty }.count }
    var ndosTrackCount: Int { tracks.filter { $0.status == .ndos }.count }
    var diffTrackCount: Int { tracks.filter { $0.status == .differs }.count }
    var errorTrackCount: Int { tracks.filter { $0.status.isError }.count }

    var summaryLine: String {
        if isDOS {
            return "\(geometry.label) · \(filesystemLabel) · \(volumeName.isEmpty ? "UNTITLED" : volumeName)"
        }
        if isCustomTrackloader {
            return "\(geometry.label) · NDOS (Trackloader)"
        }
        return "\(geometry.label) · NDOS"
    }
}

struct XCopyBatchItem: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case pending
        case scanning
        case completed(XCopyDiskReport)
        case failed(String)
    }

    let id: UUID
    let url: URL
    var state: State

    init(id: UUID = UUID(), url: URL, state: State = .pending) {
        self.id = id
        self.url = url
        self.state = state
    }
}

enum XCopyFilesystemOption: String, CaseIterable, Identifiable, Sendable {
    case same = "SAME"
    case ofs = "OFS"
    case ffs = "FFS"

    var id: String { rawValue }
}

enum XCopyDensityOption: String, CaseIterable, Identifiable, Sendable {
    case same = "SAME"
    case dd = "DD"
    case hd = "HD"

    var id: String { rawValue }
}

enum XCopyBootblockOption: String, CaseIterable, Identifiable, Sendable {
    case keep = "KEEP"
    case standardDOS = "STD DOS"
    case none = "NONE"

    var id: String { rawValue }
}
