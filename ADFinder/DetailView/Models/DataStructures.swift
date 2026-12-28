//
//  DataStructures.swift
//  ADFinder
//
//  Created by Mario Esposito on 5/23/25.
//

import SwiftUI
import AppIntents

struct AmigaEntry: Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    let type: EntryType
    let size: Int
    let date: Date
    let protection: String
    let comment: String
    let protectionBits: UInt32

    enum EntryType: String, Hashable, Sendable {
        case file = "file"
        case directory = "dir"
        case link = "link"
        case unknown
    }

    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    var icon: NSImage {
        switch type {
        case .file:
            return NSImage(systemSymbolName: "doc", accessibilityDescription: "File") ?? NSImage()
        case .directory:
            return NSImage(systemSymbolName: "folder", accessibilityDescription: "Directory") ?? NSImage()
        default:
            return NSImage(systemSymbolName: "questionmark.diamond", accessibilityDescription: "Unknown") ?? NSImage()
        }
    }

    var sizeFormatted: String {
        guard type == .file else { return "--" }
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    var dateFormatted: String {
        Self.shortDateFormatter.string(from: date)
    }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case nameAscending = "Name (A-Z)"
    case nameDescending = "Name (Z-A)"
    case sizeAscending = "Size (Smallest First)"
    case sizeDescending = "Size (Largest First)"

    var id: Self { self }
}

enum BootBlockType: String, AppEnum, CaseIterable, Identifiable {
    case generic = "Generic (No Bootblock)"
    case amigaDOS = "Standard AmigaDOS (Kickstart 1.3 / 2.0+)"

    var id: Self { self }

    // Required by AppEnum for display in the Shortcuts app
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Boot Block Type"
    static var caseDisplayRepresentations: [BootBlockType: DisplayRepresentation] = [
        .generic: "Generic (No Bootblock)",
        .amigaDOS: "Standard AmigaDOS (Kickstart 1.3 / 2.0+)"
    ]
}

enum FileSystem: String, CaseIterable, Identifiable {
    case ofs = "OFS (Original File System)"
    case ffs = "FFS (Fast File System)"

    var id: Self { self }
}

enum AmigaDateFormatting {
    private static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private static let amigaEpoch: Date = {
        var components = DateComponents()
        components.year = 1978
        components.month = 1
        components.day = 1
        components.hour = 0
        components.minute = 0
        components.second = 0
        return utcCalendar.date(from: components)!
    }()

    private static let displayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = utcCalendar
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd-MMM-yy HH:mm:ss"
        return formatter
    }()

    static func date(days: Int32, mins: Int32, ticks: Int32) -> Date {
        let totalSeconds = Double(Int64(days)) * 86_400.0
            + Double(Int64(mins)) * 60.0
            + Double(Int64(ticks)) / 50.0
        return amigaEpoch.addingTimeInterval(totalSeconds)
    }

    static func format(days: Int32, mins: Int32, ticks: Int32) -> String {
        displayFormatter.string(from: date(days: days, mins: mins, ticks: ticks))
    }

    static func formatRootCreationDate(_ root: AdfRootBlock) -> String {
        if root.coDays != 0 || root.coMins != 0 || root.coTicks != 0 {
            return format(days: root.coDays, mins: root.coMins, ticks: root.coTicks)
        }
        if root.cDays != 0 || root.cMins != 0 || root.cTicks != 0 {
            return format(days: root.cDays, mins: root.cMins, ticks: root.cTicks)
        }
        return "N/A"
    }

    static func extractDiskName(from root: AdfRootBlock) -> String {
        let maxLen = min(Int(root.nameLen), Int(MAX_NAME_LEN_SWIFT))
        guard maxLen > 0 else { return "Unnamed" }
        let bytes: [UInt8] = withUnsafeBytes(of: root.diskName) { raw in
            let clamped = min(maxLen, raw.count)
            return Array(raw.prefix(clamped))
        }
        return String(bytes: bytes, encoding: .isoLatin1) ?? "Unnamed"
    }
}

enum PathSafety {
    /// Returns a safe child URL directly inside `baseDirectory`, rejecting traversal names
    /// such as `.`, `..`, or anything that escapes `baseDirectory`.
    static func safeChildURL(in baseDirectory: URL, entryName: String) -> URL? {
        let trimmed = entryName.trimmingCharacters(in: .controlCharacters)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != ".." else { return nil }
        if trimmed.contains("/") || trimmed.contains("\\") || trimmed.contains("\0") {
            return nil
        }

        let baseStandardized = baseDirectory.standardizedFileURL
        let candidate = baseStandardized.appendingPathComponent(trimmed).standardizedFileURL
        let basePrefix = baseStandardized.path.hasSuffix("/") ? baseStandardized.path : baseStandardized.path + "/"
        guard candidate.path.hasPrefix(basePrefix) else { return nil }
        return candidate
    }

    /// Sanitizes an arbitrary filename (e.g. for Quick Look or hex dump export) so it can never
    /// traverse directories, always returning a safe child URL inside `baseDirectory`.
    static func sanitizedChildURL(in baseDirectory: URL, fileName: String, fallback: String = "file") -> URL? {
        let cleaned = fileName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let candidateName = (cleaned.isEmpty || cleaned == "." || cleaned == "..") ? fallback : cleaned
        return safeChildURL(in: baseDirectory, entryName: candidateName)
    }
}
