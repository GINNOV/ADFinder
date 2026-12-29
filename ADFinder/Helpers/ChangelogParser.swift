//
//  ChangelogParser.swift
//  ADFinder
//

import Foundation

struct ChangelogEntry: Identifiable, Equatable, Sendable {
    let id: String
    let text: String
    let subItems: [String]
}

struct ChangelogRelease: Identifiable, Equatable, Sendable {
    var id: String { version }
    let version: String
    let date: String?
    let items: [ChangelogEntry]

    var isMilestone: Bool {
        let components = version.split(separator: ".").compactMap { Int($0) }
        guard !components.isEmpty else { return false }
        if components.count >= 3 {
            return components[2] == 0
        }
        return true
    }

    var formattedDate: String? {
        guard let date else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.calendar = Calendar(identifier: .gregorian)
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd"
        guard let parsed = parser.date(from: date) else {
            return date
        }

        let display = DateFormatter()
        display.locale = Locale.current
        display.calendar = Calendar(identifier: .gregorian)
        display.timeZone = TimeZone(secondsFromGMT: 0)
        display.dateStyle = .medium
        display.timeStyle = .none
        return display.string(from: parsed)
    }
}

enum ChangelogParser {
    static func loadBundledReleases(bundle: Bundle = .main) -> [ChangelogRelease] {
        guard let url = bundle.url(forResource: "CHANGELOG", withExtension: "md"),
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            return []
        }
        return parse(content)
    }

    static func defaultSelectedVersion(
        in releases: [ChangelogRelease],
        currentAppVersion: String?
    ) -> String? {
        if let currentAppVersion {
            let normalized = stripLeadingV(currentAppVersion.trimmingCharacters(in: .whitespacesAndNewlines))
            if releases.contains(where: { $0.version == normalized }) {
                return normalized
            }
        }
        return releases.first?.version
    }

    static func parse(_ markdown: String) -> [ChangelogRelease] {
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var releases: [ChangelogRelease] = []
        var currentVersion: String?
        var currentDate: String?
        var currentEntries: [(text: String, subItems: [String])] = []

        func flushRelease() {
            guard let version = currentVersion else { return }
            let entries = currentEntries.enumerated().map { index, raw in
                ChangelogEntry(
                    id: "\(version)-\(index)",
                    text: raw.text,
                    subItems: raw.subItems
                )
            }
            releases.append(ChangelogRelease(version: version, date: currentDate, items: entries))
            currentVersion = nil
            currentDate = nil
            currentEntries = []
        }

        for rawLine in lines {
            if rawLine.hasPrefix("## ") {
                flushRelease()
                let heading = String(rawLine.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                let parsed = parseHeading(heading)
                currentVersion = parsed.version
                currentDate = parsed.date
                continue
            }

            guard currentVersion != nil else { continue }

            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("### ") {
                continue
            }

            let leadingSpaces = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count

            if leadingSpaces >= 2, let subText = extractSubBulletText(from: trimmed) {
                if currentEntries.isEmpty {
                    currentEntries.append((text: subText, subItems: []))
                } else {
                    currentEntries[currentEntries.count - 1].subItems.append(subText)
                }
                continue
            }

            if leadingSpaces <= 1, let bulletText = extractTopLevelBulletText(from: trimmed) {
                currentEntries.append((text: bulletText, subItems: []))
                continue
            }

            if !currentEntries.isEmpty {
                let lastEntryIndex = currentEntries.count - 1
                if !currentEntries[lastEntryIndex].subItems.isEmpty {
                    let lastSubIndex = currentEntries[lastEntryIndex].subItems.count - 1
                    currentEntries[lastEntryIndex].subItems[lastSubIndex] += " " + trimmed
                } else {
                    currentEntries[lastEntryIndex].text += " " + trimmed
                }
            }
        }

        flushRelease()
        return releases
    }

    private static func parseHeading(_ heading: String) -> (version: String, date: String?) {
        let separators = [" — ", " – ", " - "]
        for separator in separators {
            if let range = heading.range(of: separator) {
                let rawVersion = String(heading[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let rawDate = String(heading[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                return (stripLeadingV(rawVersion), rawDate.isEmpty ? nil : rawDate)
            }
        }
        return (stripLeadingV(heading), nil)
    }

    private static func stripLeadingV(_ value: String) -> String {
        if value.hasPrefix("v") || value.hasPrefix("V") {
            return String(value.dropFirst())
        }
        return value
    }

    private static func extractTopLevelBulletText(from trimmedLine: String) -> String? {
        if trimmedLine.hasPrefix("- ") || trimmedLine.hasPrefix("* ") {
            return String(trimmedLine.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func extractSubBulletText(from trimmedLine: String) -> String? {
        if let top = extractTopLevelBulletText(from: trimmedLine) {
            return top
        }
        var index = trimmedLine.startIndex
        while index < trimmedLine.endIndex && trimmedLine[index].isNumber {
            index = trimmedLine.index(after: index)
        }
        guard index > trimmedLine.startIndex,
              index < trimmedLine.endIndex,
              trimmedLine[index] == "." else {
            return nil
        }
        let afterDot = trimmedLine.index(after: index)
        guard afterDot < trimmedLine.endIndex, trimmedLine[afterDot] == " " else {
            return nil
        }
        let text = trimmedLine[trimmedLine.index(after: afterDot)...]
        return String(text).trimmingCharacters(in: .whitespaces)
    }
}
