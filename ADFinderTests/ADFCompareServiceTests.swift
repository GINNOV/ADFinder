import Foundation
import Testing
@testable import ADFinder

struct ADFCompareServiceTests {
    @Test("Equal complete sectors are reported as identical")
    func equalSectorsAreIdentical() throws {
        let service = ADFCompareService()
        service.sourceData = Data(repeating: 0x2A, count: 1_024)
        service.destinationData = Data(repeating: 0x2A, count: 1_024)

        service.compare()

        let result = try #require(service.comparisonResult)
        #expect(result.sectorStates.map(\.description) == ["Identical", "Identical"])
        #expect(result.totalSectors == 2)
        #expect(result.differentSectors == 0)
    }

    @Test("Changed sectors are counted once")
    func changedSectorIsCountedOnce() throws {
        let service = ADFCompareService()
        service.sourceData = Data(repeating: 0x00, count: 512)
        service.destinationData = Data(repeating: 0xFF, count: 512)

        service.compare()

        let result = try #require(service.comparisonResult)
        #expect(result.sectorStates.map(\.description) == ["Different"])
        #expect(result.differentSectors == 1)
    }

    @Test("A trailing source sector is reported as source-only")
    func trailingSourceSectorIsSourceOnly() throws {
        let service = ADFCompareService()
        service.sourceData = Data(repeating: 0x00, count: 1_024)
        service.destinationData = Data(repeating: 0x00, count: 512)

        service.compare()

        let result = try #require(service.comparisonResult)
        #expect(result.sectorStates.map(\.description) == ["Identical", "Source Only"])
        #expect(result.sourceOnlySectors == 1)
    }

    @Test("A trailing destination sector is reported as destination-only")
    func trailingDestinationSectorIsDestinationOnly() throws {
        let service = ADFCompareService()
        service.sourceData = Data(repeating: 0x00, count: 512)
        service.destinationData = Data(repeating: 0x00, count: 1_024)

        service.compare()

        let result = try #require(service.comparisonResult)
        #expect(result.sectorStates.map(\.description) == ["Identical", "Destination Only"])
        #expect(result.destinationOnlySectors == 1)
    }

    @Test("Incomplete trailing bytes do not create a sector")
    func incompleteTrailingBytesAreIgnored() throws {
        let service = ADFCompareService()
        service.sourceData = Data(repeating: 0x00, count: 511)
        service.destinationData = Data(repeating: 0x00, count: 511)

        service.compare()

        let result = try #require(service.comparisonResult)
        #expect(result.sectorStates.isEmpty)
        #expect(result.totalSectors == 0)
    }

    @Test("Truncated buffers safely fail bootblock and rootblock parsing without over-reading")
    func truncatedBuffersFailSafely() {
        let service = ADFCompareService()
        for length in [0, 1, 511, 512, 1_023] {
            let truncated = Data(repeating: 0x44, count: length)
            #expect(service.parseBootBlock(from: truncated) == nil)
        }
    }

    @Test("Negative and out-of-range rootBlock sectors are rejected safely")
    func invalidRootBlockSectorsAreRejected() {
        let service = ADFCompareService()
        let smallImage = Data(repeating: 0x00, count: 2_048)

        var negativeBoot = AdfBootBlock()
        negativeBoot.rootBlock = -1
        #expect(service.parseRootBlock(from: smallImage, bootBlock: negativeBoot) == nil)

        var minIntBoot = AdfBootBlock()
        minIntBoot.rootBlock = Int32.min
        #expect(service.parseRootBlock(from: smallImage, bootBlock: minIntBoot) == nil)

        var outOfBoundsBoot = AdfBootBlock()
        outOfBoundsBoot.rootBlock = 880
        #expect(service.parseRootBlock(from: smallImage, bootBlock: outOfBoundsBoot) == nil)

        var overflowBoot = AdfBootBlock()
        overflowBoot.rootBlock = Int32.max
        #expect(service.parseRootBlock(from: smallImage, bootBlock: overflowBoot) == nil)
    }

    @Test("Valid ADF image parses boot block, root block, and DD floppy geometry")
    @MainActor
    func validADFImageParsesBlocksAndGeometry() throws {
        let adfService = ADFService()
        let url = try #require(adfService.createNewBlankADF(volumeName: "CMPTEST", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .amigaDOS))
        adfService.closeADF()
        defer { try? FileManager.default.removeItem(at: url) }

        let compareService = ADFCompareService()
        #expect(compareService.load(url: url, for: .source))
        #expect(compareService.load(url: url, for: .destination))
        compareService.compare()

        let result = try #require(compareService.comparisonResult)
        #expect(result.totalSectors == 1_760)
        #expect(result.differentSectors == 0)
        #expect(result.sourceBootBlock != nil)
        let root = try #require(result.sourceRootBlock)
        #expect(AmigaDateFormatting.extractDiskName(from: root) == "CMPTEST")
        #expect(result.sourceGeometry == DiskGeometry(cylinders: 80, heads: 2, sectors: 11))
    }

    @Test("Disk geometry infers DD, HD, and HDF layouts")
    func diskGeometryInference() {
        #expect(DiskGeometry.inferred(fromByteCount: 1_760 * 512) == DiskGeometry(cylinders: 80, heads: 2, sectors: 11))
        #expect(DiskGeometry.inferred(fromByteCount: 3_520 * 512) == DiskGeometry(cylinders: 80, heads: 2, sectors: 22))
        #expect(DiskGeometry.inferred(fromByteCount: 20 * 1_024 * 1_024) == DiskGeometry(cylinders: 1_280, heads: 1, sectors: 32))
    }
}
