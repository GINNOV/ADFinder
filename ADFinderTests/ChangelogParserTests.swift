import Foundation
import Testing
@testable import ADFinder

struct ChangelogParserTests {
    @Test("Bundled CHANGELOG.md exists and its latest entry matches the app version")
    func bundledChangelogExistsAndMatchesCurrentAppVersion() throws {
        // Given
        let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
        try #require(url != nil, "CHANGELOG.md must be bundled in ADFinder.app/Contents/Resources")

        // When
        let releases = ChangelogParser.loadBundledReleases()

        // Then
        #expect(!releases.isEmpty)
        let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        #expect(releases.first?.version == currentVersion)
    }

    @Test("Parses wrapped bullets and nested numbered sub-items cleanly")
    func parsesWrappedBulletsAndNestedNumberedSubItems() throws {
        // Given
        let releases = ChangelogParser.loadBundledReleases()
        let v130 = try #require(releases.first(where: { $0.version == "1.3.0" }))

        // When
        let featuresEntry = try #require(v130.items.first(where: { $0.text.contains("10 power-user features") }))

        // Then
        #expect(featuresEntry.subItems.count == 10)
        for subItem in featuresEntry.subItems {
            #expect(!subItem.contains("\n"))
        }
        #expect(featuresEntry.subItems[0].contains("Multi-column sortable file table"))
        #expect(featuresEntry.subItems[0].contains("hsparwed"))
        #expect(featuresEntry.subItems[9].contains("Lazy drag-out"))
    }

    @Test("Identifies major and minor milestone releases vs patch releases")
    func identifiesMajorAndMinorMilestoneReleases() {
        let r200 = ChangelogRelease(version: "2.0.0", date: "2027-01-01", items: [])
        let r130 = ChangelogRelease(version: "1.3.0", date: "2026-12-29", items: [])
        let r10 = ChangelogRelease(version: "1.0", date: "2025-01-01", items: [])
        let r131 = ChangelogRelease(version: "1.3.1", date: "2026-12-29", items: [])
        let r127 = ChangelogRelease(version: "1.2.7", date: "2026-12-28", items: [])

        #expect(r200.isMilestone)
        #expect(r130.isMilestone)
        #expect(r10.isMilestone)
        #expect(!r131.isMilestone)
        #expect(!r127.isMilestone)
    }

    @Test("Parses em-dash, en-dash, hyphen delimiters, optional v prefix, and missing dates")
    func parsesHeadingDelimitersAndMissingDates() throws {
        let markdown = """
        # Title

        Intro paragraph to ignore.

        ## v2.1.0 — 2027-02-01

        - First em-dash item
          wrapped continuation line.

        ### Subheading

        * Second item after subheading

        ## 2.0.0 – 2027-01-10
        - En-dash item

        ## 1.9.5 - 2026-12-01
        - Hyphen item

        ## 1.0.0
        - No date item
        """

        let releases = ChangelogParser.parse(markdown)
        #expect(releases.count == 4)

        #expect(releases[0].version == "2.1.0")
        #expect(releases[0].date == "2027-02-01")
        #expect(releases[0].items.count == 2)
        #expect(releases[0].items[0].text == "First em-dash item wrapped continuation line.")
        #expect(releases[0].items[1].text == "Second item after subheading")

        #expect(releases[1].version == "2.0.0")
        #expect(releases[1].date == "2027-01-10")

        #expect(releases[2].version == "1.9.5")
        #expect(releases[2].date == "2026-12-01")

        #expect(releases[3].version == "1.0.0")
        #expect(releases[3].date == nil)
    }

    @Test("Default selected version prefers current app version and falls back to latest")
    func defaultSelectedVersionPrefersCurrentVersionAndFallsBackToLatest() {
        let releases = [
            ChangelogRelease(version: "1.3.1", date: "2026-12-29", items: []),
            ChangelogRelease(version: "1.3.0", date: "2026-12-29", items: []),
            ChangelogRelease(version: "1.2.7", date: "2026-12-28", items: [])
        ]

        #expect(ChangelogParser.defaultSelectedVersion(in: releases, currentAppVersion: "1.3.0") == "1.3.0")
        #expect(ChangelogParser.defaultSelectedVersion(in: releases, currentAppVersion: "v1.2.7") == "1.2.7")
        #expect(ChangelogParser.defaultSelectedVersion(in: releases, currentAppVersion: "9.9.9") == "1.3.1")
        #expect(ChangelogParser.defaultSelectedVersion(in: releases, currentAppVersion: nil) == "1.3.1")
        #expect(ChangelogParser.defaultSelectedVersion(in: [], currentAppVersion: "1.3.1") == nil)
    }
}
