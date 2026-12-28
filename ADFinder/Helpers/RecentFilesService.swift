//
//  RecentFilesService.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/14/25.
//

import Foundation
import Observation

@Observable
@MainActor
class RecentFilesService {
    private struct StoredRecent: Codable, Equatable {
        let path: String
        let bookmarkData: Data?
    }

    private let legacyPathsKey = "recentADFFilePaths"
    private let bookmarksKey = "recentADFEntriesV2"
    private let maxRecents = 10

    private var entries: [StoredRecent] = []

    var recentFiles: [URL] {
        entries.map { URL(fileURLWithPath: $0.path) }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: bookmarksKey),
           let decoded = try? JSONDecoder().decode([StoredRecent].self, from: data) {
            self.entries = decoded.filter { !Self.isTemporaryPath($0.path) }
        } else if let legacyPaths = UserDefaults.standard.stringArray(forKey: legacyPathsKey) {
            self.entries = legacyPaths
                .filter { !Self.isTemporaryPath($0) }
                .prefix(maxRecents)
                .map { StoredRecent(path: $0, bookmarkData: nil) }
            save()
        }
    }

    private static func isTemporaryPath(_ path: String) -> Bool {
        let tempPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let normalizedTemp = tempPath.hasSuffix("/") ? tempPath : tempPath + "/"
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        return standardized.hasPrefix(normalizedTemp)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: bookmarksKey)
        }
        UserDefaults.standard.set(entries.map(\.path), forKey: legacyPathsKey)
    }

    /// Adds a disk image URL to the top of the recents list, storing a security-scoped bookmark
    /// so it can be reopened across launches under the App Sandbox. Ignores temporary blank files.
    func addRecentFile(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        guard ["adf", "hdf"].contains(ext) else { return }
        let standardized = url.standardizedFileURL
        guard !Self.isTemporaryPath(standardized.path) else { return }

        let bookmark = try? standardized.bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )

        entries.removeAll { $0.path == standardized.path }
        entries.insert(StoredRecent(path: standardized.path, bookmarkData: bookmark), at: 0)
        entries = Array(entries.prefix(maxRecents))
        save()
    }

    /// Resolves a URL through any stored security-scoped bookmark (refreshing stale bookmarks),
    /// falling back to the input URL if no bookmark is stored or resolution fails.
    func resolveURL(for url: URL) -> URL {
        let standardizedPath = url.standardizedFileURL.path
        guard let index = entries.firstIndex(where: { $0.path == standardizedPath }),
              let bookmarkData = entries[index].bookmarkData else {
            return url
        }

        do {
            var isStale = false
            let resolved = try URL(
                resolvingBookmarkData: bookmarkData,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            if isStale,
               let refreshed = try? resolved.bookmarkData(
                   options: .withSecurityScope,
                   includingResourceValuesForKeys: nil,
                   relativeTo: nil
               ) {
                entries[index] = StoredRecent(path: resolved.standardizedFileURL.path, bookmarkData: refreshed)
                save()
            }
            return resolved
        } catch {
            return url
        }
    }

    /// Clears the entire list of recent files.
    func clearRecents() {
        entries.removeAll()
        save()
    }
}
