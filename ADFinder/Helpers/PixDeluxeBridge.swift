//
//  PixDeluxeBridge.swift
//  ADFinder
//

import AppKit
import Foundation

enum QuickLookPreviewNaming {
    private static let iffImageExtensions: Set<String> = [
        "iff", "ilbm", "lbm", "pbm",
    ]

    private static let knownExtensions: Set<String> = iffImageExtensions.union([
        "mod", "s3m", "xm", "it", "med", "okt", "mtm", "669", "dsm", "far", "ptm", "ult",
        "amf", "ams", "dbm", "dmf", "imf", "j2b", "mdl", "mo3", "psm", "stm", "stx", "umx",
        "8svx", "svx", "wav", "aiff", "aif", "mp3", "m4a",
    ])

    private static let amigaPrefixTags: Set<String> = iffImageExtensions.union([
        "mod", "med", "okt", "s3m", "xm", "it", "mtm", "669", "dsm", "far", "ptm", "ult",
        "amf", "ams", "dbm", "dmf", "imf", "j2b", "mdl", "mo3", "psm", "stm", "stx", "umx",
    ])

    private static let proTrackerTags: Set<String> = [
        "M.K.", "M!K!", "FLT4", "4CHN", "6CHN", "8CHN", "CD81", "OKTA",
    ]

    static func isIFFImage(entryName: String, data: Data) -> Bool {
        if asciiTag(data, at: 0) == "FORM" {
            let formType = asciiTag(data, at: 8)
            if formType == "ILBM" || formType == "PBM " {
                return true
            }
        }
        let resolved = resolvedFilename(for: entryName, data: data)
        let ext = (resolved as NSString).pathExtension.lowercased()
        return iffImageExtensions.contains(ext)
    }

    static func resolvedFilename(for entryName: String, data: Data) -> String {
        let ext = (entryName as NSString).pathExtension.lowercased()
        if !ext.isEmpty, knownExtensions.contains(ext) {
            return entryName
        }

        if let dotIndex = entryName.firstIndex(of: ".") {
            let prefix = String(entryName[..<dotIndex]).lowercased()
            let remainder = String(entryName[entryName.index(after: dotIndex)...])
            if !remainder.isEmpty, amigaPrefixTags.contains(prefix) {
                return "\(remainder).\(prefix)"
            }
        }

        if asciiTag(data, at: 0) == "FORM" {
            let formType = asciiTag(data, at: 8)
            if formType == "ILBM" {
                return "\(entryName).iff"
            }
            if formType == "PBM " {
                return "\(entryName).pbm"
            }
            if formType == "8SVX" {
                return "\(entryName).8svx"
            }
        }
        if data.count >= 1_084 && proTrackerTags.contains(asciiTag(data, at: 1_080)) {
            return "\(entryName).mod"
        }
        if data.count >= 4 {
            let tag = asciiTag(data, at: 0)
            if tag == "MMD0" || tag == "MMD1" || tag == "MMD2" || tag == "MMD3" {
                return "\(entryName).med"
            }
            if tag == "IMPM" {
                return "\(entryName).it"
            }
        }
        if data.count >= 16,
           let xmPrefix = String(bytes: data.prefix(16), encoding: .ascii),
           xmPrefix == "Extended Module:" {
            return "\(entryName).xm"
        }
        if data.count >= 48 && asciiTag(data, at: 44) == "SCRM" {
            return "\(entryName).s3m"
        }

        return entryName
    }

    private static func asciiTag(_ data: Data, at offset: Int) -> String {
        guard offset >= 0, offset + 4 <= data.count else { return "" }
        let start = data.index(data.startIndex, offsetBy: offset)
        let end = data.index(start, offsetBy: 4)
        return String(bytes: data[start..<end], encoding: .ascii) ?? ""
    }
}

@MainActor
final class PixDeluxeBridge {
    static let pixDeluxeBundleIdentifier = "com.theblifemovement.PixDeluxe"
    static let pixDeluxeDownloadURL = URL(string: "https://github.com/GINNOV/PixDeluxe/releases/latest")!

    private final class EditSession {
        let id = UUID()
        let entry: AmigaEntry
        let diskURL: URL
        let path: [String]
        let tempDirectory: URL
        let tempFileURL: URL
        var lastSyncedData: Data
        var directorySource: DispatchSourceFileSystemObject?
        var pollTask: Task<Void, Never>?
        var debounceTask: Task<Void, Never>?

        init(
            entry: AmigaEntry,
            diskURL: URL,
            path: [String],
            tempDirectory: URL,
            tempFileURL: URL,
            initialData: Data
        ) {
            self.entry = entry
            self.diskURL = diskURL
            self.path = path
            self.tempDirectory = tempDirectory
            self.tempFileURL = tempFileURL
            self.lastSyncedData = initialData
        }

        func teardown() {
            debounceTask?.cancel()
            debounceTask = nil
            pollTask?.cancel()
            pollTask = nil
            directorySource?.cancel()
            directorySource = nil
            try? FileManager.default.removeItem(at: tempDirectory)
        }
    }

    private var sessions: [UUID: EditSession] = [:]

    func openForEditing(
        entry: AmigaEntry,
        data: Data,
        diskURL: URL,
        path: [String],
        isWritable: Bool,
        onSaveBack: @escaping (Data) -> String?,
        onSynced: @escaping (String) -> Void,
        onError: @escaping (String) -> Void
    ) {
        guard QuickLookPreviewNaming.isIFFImage(entryName: entry.name, data: data) else {
            onError("'\(entry.name)' is not a recognized Amiga IFF image.")
            return
        }

        guard let pixDeluxeURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.pixDeluxeBundleIdentifier) else {
            onError("PixDeluxe is not installed. Install PixDeluxe from \(Self.pixDeluxeDownloadURL.absoluteString) to edit Amiga IFF images.")
            return
        }

        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ADFinderPixDeluxe-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        } catch {
            onError("Could not prepare temporary folder for PixDeluxe: \(error.localizedDescription)")
            return
        }

        let resolvedName = QuickLookPreviewNaming.resolvedFilename(for: entry.name, data: data)
        guard let tempFileURL = PathSafety.sanitizedChildURL(in: tempDirectory, fileName: resolvedName) else {
            try? FileManager.default.removeItem(at: tempDirectory)
            onError("Could not create safe temporary filename for '\(entry.name)'.")
            return
        }

        do {
            try data.write(to: tempFileURL, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: tempDirectory)
            onError("Could not write temporary file for PixDeluxe: \(error.localizedDescription)")
            return
        }

        let session = EditSession(
            entry: entry,
            diskURL: diskURL,
            path: path,
            tempDirectory: tempDirectory,
            tempFileURL: tempFileURL,
            initialData: data
        )
        sessions[session.id] = session

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([tempFileURL], withApplicationAt: pixDeluxeURL, configuration: configuration) { [weak self] _, error in
            if let error {
                Task { @MainActor [weak self] in
                    self?.removeSession(id: session.id)
                    onError("Could not open '\(entry.name)' in PixDeluxe: \(error.localizedDescription)")
                }
            }
        }

        guard isWritable else { return }
        startWatching(session: session, onSaveBack: onSaveBack, onSynced: onSynced, onError: onError)
    }

    func cancelAllSessions() {
        let activeSessions = Array(sessions.values)
        sessions.removeAll()
        for session in activeSessions {
            session.teardown()
        }
    }

    private func removeSession(id: UUID) {
        if let session = sessions.removeValue(forKey: id) {
            session.teardown()
        }
    }

    private func startWatching(
        session: EditSession,
        onSaveBack: @escaping (Data) -> String?,
        onSynced: @escaping (String) -> Void,
        onError: @escaping (String) -> Void
    ) {
        let dirFD = open(session.tempDirectory.path, O_EVTONLY)
        if dirFD >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: dirFD,
                eventMask: [.write, .rename, .delete, .extend],
                queue: .main
            )
            source.setEventHandler { [weak self, weak session] in
                guard let self, let session else { return }
                self.scheduleSync(session: session, onSaveBack: onSaveBack, onSynced: onSynced, onError: onError)
            }
            source.setCancelHandler {
                close(dirFD)
            }
            session.directorySource = source
            source.resume()
        }

        // Atomic saves from macOS DocumentGroup replace the file inode; keep a
        // lightweight fallback poll while the session is active.
        session.pollTask = Task { [weak self, weak session] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled, let self, let session else { break }
                self.syncIfModified(session: session, onSaveBack: onSaveBack, onSynced: onSynced, onError: onError)
            }
        }
    }

    private func scheduleSync(
        session: EditSession,
        onSaveBack: @escaping (Data) -> String?,
        onSynced: @escaping (String) -> Void,
        onError: @escaping (String) -> Void
    ) {
        session.debounceTask?.cancel()
        session.debounceTask = Task { [weak self, weak session] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self, let session else { return }
            self.syncIfModified(session: session, onSaveBack: onSaveBack, onSynced: onSynced, onError: onError)
        }
    }

    private func syncIfModified(
        session: EditSession,
        onSaveBack: @escaping (Data) -> String?,
        onSynced: @escaping (String) -> Void,
        onError: @escaping (String) -> Void
    ) {
        guard sessions[session.id] != nil else { return }
        guard let newData = try? Data(contentsOf: session.tempFileURL),
              newData != session.lastSyncedData,
              newData.count >= 12,
              newData.starts(with: Data("FORM".utf8)) else {
            return
        }

        if let error = onSaveBack(newData) {
            onError(error)
        } else {
            session.lastSyncedData = newData
            onSynced(session.entry.name)
        }
    }
}
