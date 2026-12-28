import Foundation
import Testing

struct ADFinderMetadataTests {
    @Test("ADF and HDF UTIs are exported once with consistent archive conformance")
    func exportedDiskImageUTIsAreConsistent() throws {
        // Given
        let info = try #require(Bundle.main.infoDictionary)

        // When
        let exported = try #require(info["UTExportedTypeDeclarations"] as? [[String: Any]])
        let imported = info["UTImportedTypeDeclarations"] as? [[String: Any]] ?? []

        let exportedById = Dictionary(
            uniqueKeysWithValues: exported.compactMap { decl -> (String, [String: Any])? in
                guard let id = decl["UTTypeIdentifier"] as? String else { return nil }
                return (id, decl)
            }
        )

        // Then
        #expect(imported.isEmpty)
        let adf = try #require(exportedById["public.retro.adf"])
        let hdf = try #require(exportedById["public.retro.hdf"])

        let adfTags = try #require(adf["UTTypeTagSpecification"] as? [String: Any])
        let hdfTags = try #require(hdf["UTTypeTagSpecification"] as? [String: Any])
        #expect(adfTags["public.filename-extension"] as? [String] == ["adf"])
        #expect(hdfTags["public.filename-extension"] as? [String] == ["hdf"])
        #expect(adf["UTTypeConformsTo"] as? [String] == ["public.data", "public.archive"])
        #expect(hdf["UTTypeConformsTo"] as? [String] == ["public.data", "public.archive"])
    }

    @Test("Sparkle updater configuration is embedded in Info.plist")
    func sparkleUpdaterMetadataIsConfigured() throws {
        // Given
        let info = try #require(Bundle.main.infoDictionary)

        // Then
        #expect(info["SUFeedURL"] as? String == "https://raw.githubusercontent.com/GINNOV/ADFinder/master/appcast.xml")
        #expect(info["SUPublicEDKey"] as? String == "3xsOOrcTKscID6fgEJL+0iiGJpUJWd9vcSJkdr5KO4U=")
        #expect(info["SUEnableInstallerLauncherService"] as? Bool == true)
    }
}
