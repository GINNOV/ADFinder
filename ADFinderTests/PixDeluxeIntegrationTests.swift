//
//  PixDeluxeIntegrationTests.swift
//  ADFinderTests
//

import Foundation
import Testing
@testable import ADFinder

@MainActor
struct PixDeluxeIntegrationTests {
    private static func makeFORM(type: String, payload: Data = Data(repeating: 0, count: 16)) -> Data {
        var data = Data("FORM".utf8)
        let size = UInt32(4 + payload.count).bigEndian
        withUnsafeBytes(of: size) { data.append(contentsOf: $0) }
        data.append(contentsOf: type.utf8)
        data.append(payload)
        return data
    }

    @Test("QuickLookPreviewNaming resolves IFF/ILBM/PBM extensions, prefixes, and magic bytes")
    func resolvesIFFFilenamesAndPreservesAudioDetection() {
        let ilbm = Self.makeFORM(type: "ILBM")
        let pbm = Self.makeFORM(type: "PBM ")
        let svx = Self.makeFORM(type: "8SVX")

        // Existing IFF extensions preserved
        #expect(QuickLookPreviewNaming.resolvedFilename(for: "screen.iff", data: Data()) == "screen.iff")
        #expect(QuickLookPreviewNaming.resolvedFilename(for: "title.ilbm", data: Data()) == "title.ilbm")
        #expect(QuickLookPreviewNaming.resolvedFilename(for: "brush.lbm", data: Data()) == "brush.lbm")
        #expect(QuickLookPreviewNaming.resolvedFilename(for: "pic.pbm", data: Data()) == "pic.pbm")

        // Amiga prefix tags converted to extensions
        #expect(QuickLookPreviewNaming.resolvedFilename(for: "iff.logo", data: Data()) == "logo.iff")
        #expect(QuickLookPreviewNaming.resolvedFilename(for: "ilbm.title", data: Data()) == "title.ilbm")
        #expect(QuickLookPreviewNaming.resolvedFilename(for: "pbm.frame", data: Data()) == "frame.pbm")

        // Extensionless magic-byte sniffing
        #expect(QuickLookPreviewNaming.resolvedFilename(for: "TitlePic", data: ilbm) == "TitlePic.iff")
        #expect(QuickLookPreviewNaming.resolvedFilename(for: "Brush", data: pbm) == "Brush.pbm")
        #expect(QuickLookPreviewNaming.resolvedFilename(for: "Explosion", data: svx) == "Explosion.8svx")

        // ProTracker MOD detection preserved
        var mod = Data(repeating: 0, count: 1_084)
        mod.replaceSubrange(1_080..<1_084, with: Data("M.K.".utf8))
        #expect(QuickLookPreviewNaming.resolvedFilename(for: "song", data: mod) == "song.mod")
    }

    @Test("isIFFImage accurately distinguishes IFF images from other files")
    func identifiesIFFImages() {
        let ilbm = Self.makeFORM(type: "ILBM")
        let pbm = Self.makeFORM(type: "PBM ")
        let svx = Self.makeFORM(type: "8SVX")
        let plainText = Data("hello world".utf8)

        #expect(QuickLookPreviewNaming.isIFFImage(entryName: "Logo", data: ilbm) == true)
        #expect(QuickLookPreviewNaming.isIFFImage(entryName: "Sprite", data: pbm) == true)
        #expect(QuickLookPreviewNaming.isIFFImage(entryName: "banner.iff", data: plainText) == true)
        #expect(QuickLookPreviewNaming.isIFFImage(entryName: "iff.banner", data: plainText) == true)

        #expect(QuickLookPreviewNaming.isIFFImage(entryName: "Explosion", data: svx) == false)
        #expect(QuickLookPreviewNaming.isIFFImage(entryName: "readme.txt", data: plainText) == false)
    }

    @Test("writeFileData overwrites binary IFF bytes while preserving comment and respecting write protection")
    func writeFileDataRoundTripAndProtection() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "PIXTEST", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        let localURL = FileManager.default.temporaryDirectory.appendingPathComponent("Logo")
        let original = Self.makeFORM(type: "ILBM", payload: Data(repeating: 0x11, count: 24))
        let updated = Self.makeFORM(type: "ILBM", payload: Data(repeating: 0x42, count: 32))
        try original.write(to: localURL)
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
            try? FileManager.default.removeItem(at: localURL)
        }

        #expect(service.addFile(from: localURL) == nil)
        let added = try #require(service.listCurrentDirectory().first { $0.name == "Logo" })
        #expect(service.setComment(for: added, comment: "Title screen") == nil)

        let withComment = try #require(service.listCurrentDirectory().first { $0.name == "Logo" })
        #expect(service.writeFileData(entry: withComment, path: service.currentPath, data: updated) == nil)

        let afterWrite = try #require(service.listCurrentDirectory().first { $0.name == "Logo" })
        #expect(afterWrite.comment == "Title screen")
        #expect(service.readFileContent(entry: afterWrite) == updated)

        // Write-protected file rejects save-back and preserves data
        #expect(service.setProtectionBits(for: afterWrite, newBits: ACCMASK_W_SWIFT) == nil)
        let protectedEntry = try #require(service.listCurrentDirectory().first { $0.name == "Logo" })
        let blocked = Self.makeFORM(type: "ILBM", payload: Data(repeating: 0x99, count: 16))
        #expect(service.writeFileData(entry: protectedEntry, path: service.currentPath, data: blocked) != nil)
        #expect(service.readFileContent(entry: protectedEntry) == updated)
    }
}
