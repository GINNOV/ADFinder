import Foundation
import Testing
@testable import ADFinder

@MainActor
struct XCopyEngineTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("XCopyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeFormattedDisk(
        in dir: URL,
        name: String,
        volumeName: String,
        fsType: UInt8,
        bootBlockType: BootBlockType = .amigaDOS,
        density: FloppyDensity = .dd
    ) throws -> URL {
        let service = ADFService()
        guard let tempURL = service.createNewBlankADF(
            volumeName: volumeName,
            fsType: fsType,
            bootBlockType: bootBlockType,
            density: density
        ) else {
            throw NSError(domain: "XCopyEngineTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create ADF"])
        }
        service.closeADF()
        let destination = dir.appendingPathComponent(name)
        try FileManager.default.moveItem(at: tempURL, to: destination)
        return destination
    }

    @Test("Bootblock, normal, and bitmap checksums validate clean DD and HD disks")
    func bootBlockNormalAndBitmapChecksumsValidateCleanDDAndHDDisks() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let ddURL = try makeFormattedDisk(in: dir, name: "clean_dd.adf", volumeName: "CleanDD", fsType: FS_TYPE_OFS_SWIFT, density: .dd)
        let hdURL = try makeFormattedDisk(in: dir, name: "clean_hd.adf", volumeName: "CleanHD", fsType: FS_TYPE_FFS_SWIFT, density: .hd)

        let ddReport = XCopyAnalyzer.analyzeDisk(data: try Data(contentsOf: ddURL), url: ddURL)
        #expect(ddReport.isStandardSize)
        #expect(ddReport.isDOS)
        #expect(!ddReport.geometry.isHD)
        #expect(ddReport.isBootable)
        #expect(ddReport.bootChecksumValid)
        #expect(ddReport.bitmapValid)
        #expect(ddReport.errorTrackCount == 0)
        #expect(ddReport.filesystemLabel == "OFS")
        #expect(ddReport.volumeName == "CleanDD")

        let hdReport = XCopyAnalyzer.analyzeDisk(data: try Data(contentsOf: hdURL), url: hdURL)
        #expect(hdReport.isStandardSize)
        #expect(hdReport.isDOS)
        #expect(hdReport.geometry.isHD)
        #expect(hdReport.isBootable)
        #expect(hdReport.bootChecksumValid)
        #expect(hdReport.bitmapValid)
        #expect(hdReport.errorTrackCount == 0)
        #expect(hdReport.filesystemLabel == "FFS")
        #expect(hdReport.volumeName == "CleanHD")
    }

    @Test("Detects corrupt bootblock, rootblock, and OFS data checksums with exact X-Copy codes")
    func detectsCorruptBootblockRootblockAndOFSDataChecksumsWithExactXCopyCodes() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let diskURL = try makeFormattedDisk(in: dir, name: "ofs_test.adf", volumeName: "OFSTest", fsType: FS_TYPE_OFS_SWIFT)

        // Add a real file so we have a valid OFS data block to corrupt
        let svc = ADFService()
        try #require(svc.openADF(url: diskURL))
        let payloadFile = dir.appendingPathComponent("hello.txt")
        try Data(repeating: 0x41, count: 600).write(to: payloadFile)
        #expect(svc.addFile(from: payloadFile) == nil)
        svc.closeADF()

        let originalData = try Data(contentsOf: diskURL)
        let baseline = XCopyAnalyzer.analyzeDisk(data: originalData, url: diskURL)
        #expect(baseline.errorTrackCount == 0)

        // 1. Corrupt bootblock byte -> track 0 (cyl 0, head 0) error code 4
        var badBoot = Array(originalData)
        badBoot[20] ^= 0xFF
        let badBootReport = XCopyAnalyzer.analyzeDisk(data: Data(badBoot))
        #expect(!badBootReport.bootChecksumValid)
        #expect(badBootReport.tracks[0].status == .error(.headerChecksum))

        // 2. Corrupt rootblock byte -> sector 880 = linear track 80 (cyl 40, head 0) error code 4
        var badRoot = Array(originalData)
        badRoot[880 * 512 + 0x100] ^= 0xFF
        let badRootReport = XCopyAnalyzer.analyzeDisk(data: Data(badRoot))
        #expect(badRootReport.tracks[40 * 2].status == .error(.headerChecksum))

        // 3. Find an OFS data sector belonging to hello.txt and corrupt a data byte -> error code 6
        let dataSector = try #require(
            baseline.tracks
                .flatMap(\.sectors)
                .first(where: { $0.kind == .data && $0.ownerPath == "hello.txt" })
        )
        var badData = Array(originalData)
        badData[dataSector.sectorIndex * 512 + 30] ^= 0xFF
        let badDataReport = XCopyAnalyzer.analyzeDisk(data: Data(badData))
        let targetLinearTrack = dataSector.sectorIndex / baseline.geometry.sectorsPerTrack
        #expect(badDataReport.tracks[targetLinearTrack].status == .error(.dataChecksum))
    }

    @Test("FFS data blocks starting with header magic are not false-flagged and report owner path")
    func ffsDataBlocksStartingWithHeaderMagicAreNotFalseFlaggedAndReportOwnerPath() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let diskURL = try makeFormattedDisk(in: dir, name: "ffs_magic.adf", volumeName: "FFSMagic", fsType: FS_TYPE_FFS_SWIFT)
        let svc = ADFService()
        try #require(svc.openADF(url: diskURL))

        // Craft a 512-byte payload starting with ADF_T_HEADER (2) and garbage bytes
        var magicPayload = Data(count: 512)
        magicPayload[3] = 2 // Big-endian 0x00000002
        magicPayload[25] = 0xDE
        magicPayload[26] = 0xAD
        let srcFile = dir.appendingPathComponent("magic.bin")
        try magicPayload.write(to: srcFile)
        #expect(svc.addFile(from: srcFile) == nil)
        svc.closeADF()

        let report = XCopyAnalyzer.analyzeDisk(data: try Data(contentsOf: diskURL), url: diskURL)
        #expect(report.filesystemLabel == "FFS")
        #expect(report.errorTrackCount == 0)

        let dataSector = try #require(
            report.tracks.flatMap(\.sectors).first(where: { $0.kind == .data && $0.ownerPath == "magic.bin" })
        )
        #expect(dataSector.checksumValid == true)
        #expect(dataSector.errorCode == nil)
    }

    @Test("NDOS disk tracks classify as NDOS rather than error")
    func ndosDiskTracksClassifyAsNDOSNotError() throws {
        var bytes = Data(count: XCopyDiskGeometry.dd.expectedByteCount)
        bytes[0] = 0x4E // 'N'
        bytes[1] = 0x44 // 'D'
        bytes[2] = 0x4F // 'O'
        bytes[3] = 0x53 // 'S'
        // Write non-zero custom loader data on cylinder 1, head 0 (linear track 2)
        let track2Offset = 2 * 11 * 512
        bytes[track2Offset] = 0x4E
        bytes[track2Offset + 1] = 0x71

        let report = XCopyAnalyzer.analyzeDisk(data: bytes)
        #expect(!report.isDOS)
        #expect(report.filesystemLabel == "NDOS")
        #expect(report.errorTrackCount == 0)
        #expect(report.tracks[0].status == .ndos)
        #expect(report.tracks[2].status == .ndos)
        #expect(report.tracks[10].status == .empty)
    }

    @Test("Raw copy with verify clones byte-for-byte and supports cylinder range")
    func rawCopyWithVerifyClonesByteForByteAndSupportsCylinderRange() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcURL = try makeFormattedDisk(in: dir, name: "src.adf", volumeName: "Source", fsType: FS_TYPE_OFS_SWIFT)
        let fullDstURL = dir.appendingPathComponent("full_copy.adf")

        let fullResult = try await XCopyEngine.performRawCopy(
            sourceURL: srcURL,
            targetURL: fullDstURL,
            startCylinder: 0,
            endCylinder: 79,
            verify: true
        )
        #expect(fullResult.verifyMismatchTracks.isEmpty)
        #expect(try Data(contentsOf: fullDstURL) == Data(contentsOf: srcURL))

        // Partial range copy onto an existing zero-filled image preserves tracks outside 10...12
        let partialDstURL = dir.appendingPathComponent("partial.adf")
        let sentinel = Data(repeating: 0xAA, count: XCopyDiskGeometry.dd.expectedByteCount)
        try sentinel.write(to: partialDstURL)

        let partialResult = try await XCopyEngine.performRawCopy(
            sourceURL: srcURL,
            targetURL: partialDstURL,
            startCylinder: 10,
            endCylinder: 12,
            verify: true
        )
        #expect(partialResult.verifyMismatchTracks.isEmpty)
        let partialBytes = Array(try Data(contentsOf: partialDstURL))
        #expect(partialBytes[0] == 0xAA) // Cylinder 0 preserved
        #expect(partialBytes[15 * 2 * 11 * 512] == 0xAA) // Cylinder 15 preserved
    }

    @Test("DOSCOPY converts OFS to FFS and preserves protection bits, comments, and bootblock")
    func dosCopyRebuildsCleanDiskConvertingOFSToFFSAndPreservingProtectionBitsCommentsAndBootblock() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcURL = try makeFormattedDisk(in: dir, name: "src_ofs.adf", volumeName: "DosSrc", fsType: FS_TYPE_OFS_SWIFT, bootBlockType: .amigaDOS)
        let svc = ADFService()
        try #require(svc.openADF(url: srcURL))
        #expect(svc.createDirectory(name: "Docs", force: false) == nil)
        #expect(svc.navigateToPath(["Docs"]))
        let fileURL = dir.appendingPathComponent("notes.txt")
        try "Hello Amiga!".data(using: .isoLatin1)!.write(to: fileURL)
        #expect(svc.addFile(from: fileURL) == nil)

        let docsEntries = ADFLibSync.withLock { () -> [AmigaEntry] in
            guard let vol = svc.volumeBox.volume else { return [] }
            return ADFService.listDirectoryLocked(vol: vol, path: ["Docs"])
        }
        let noteEntry = try #require(docsEntries.first(where: { $0.name == "notes.txt" }))
        let customBits = UInt32(ACCMASK_S_SWIFT | ACCMASK_P_SWIFT)
        #expect(svc.setProtectionBits(for: noteEntry, newBits: customBits) == nil)
        #expect(svc.setComment(for: noteEntry, comment: "Amiga note café") == nil)
        svc.closeADF()

        let dstURL = dir.appendingPathComponent("dst_ffs.adf")
        let result = try await XCopyEngine.performDOSCopy(
            sourceURL: srcURL,
            targetURL: dstURL,
            filesystem: .ffs,
            intl: true,
            dirCache: false,
            density: .same,
            bootblock: .keep
        )

        #expect(result.copiedDirs == 1)
        #expect(result.copiedFiles == 1)
        #expect(result.report.filesystemLabel == "FFS+INTL")
        #expect(result.report.isBootable)
        #expect(result.report.errorTrackCount == 0)

        let verifySvc = ADFService()
        try #require(verifySvc.openADF(url: dstURL))
        let copiedEntries = ADFLibSync.withLock { () -> [AmigaEntry] in
            guard let vol = verifySvc.volumeBox.volume else { return [] }
            return ADFService.listDirectoryLocked(vol: vol, path: ["Docs"])
        }
        let copiedNote = try #require(copiedEntries.first(where: { $0.name == "notes.txt" }))
        #expect(copiedNote.protectionBits == customBits)
        #expect(copiedNote.comment == "Amiga note café")
        let copiedData = ADFLibSync.withLock { () -> Data? in
            guard let vol = verifySvc.volumeBox.volume else { return nil }
            return ADFService.readFileContentLocked(vol: vol, path: ["Docs"], entry: copiedNote)
        }
        #expect(copiedData == "Hello Amiga!".data(using: .isoLatin1))
        verifySvc.closeADF()
    }

    @Test("Diff overlay flags only the modified track and sector")
    func diffOverlayFlagsOnlyModifiedTrackAndSector() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let srcURL = try makeFormattedDisk(in: dir, name: "diff_src.adf", volumeName: "DiffSrc", fsType: FS_TYPE_OFS_SWIFT)
        let srcData = try Data(contentsOf: srcURL)
        var dstBytes = Array(srcData)
        // Flip 1 byte in cylinder 25, head 1 (linear track 51), sector 3 within track
        let modifiedSector = 51 * 11 + 3
        dstBytes[modifiedSector * 512 + 42] ^= 0x01

        let diffReport = XCopyAnalyzer.compareTracks(
            sourceData: srcData,
            targetData: Data(dstBytes),
            sourceURL: srcURL,
            targetURL: nil
        )

        #expect(diffReport.diffTrackCount == 1)
        #expect(diffReport.tracks[51].status == .differs)
        let diffSectors = diffReport.tracks[51].sectors.filter(\.differsFromTarget)
        #expect(diffSectors.count == 1)
        #expect(diffSectors.first?.sectorIndex == modifiedSector)
    }

    @Test("Format creates clean bootable disk with requested geometry and filesystem")
    func formatCreatesCleanBootableDiskWithRequestedGeometryAndFS() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let dstURL = dir.appendingPathComponent("formatted_hd.adf")
        let result = try await XCopyEngine.performFormat(
            targetURL: dstURL,
            volumeName: "WorkbenchHD",
            filesystem: .ffs,
            intl: true,
            dirCache: true,
            density: .hd,
            bootblock: .standardDOS
        )

        #expect(result.report.geometry.isHD)
        #expect(result.report.byteCount == XCopyDiskGeometry.hd.expectedByteCount)
        #expect(result.report.filesystemLabel == "FFS+DC")
        #expect(result.report.volumeName == "WorkbenchHD")
        #expect(result.report.isBootable)
        #expect(result.report.errorTrackCount == 0)
    }

    @Test("Batch verify processes clean, NDOS, and corrupt disks")
    func batchVerifyProcessesCleanNDOSAndCorruptDisks() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cleanURL = try makeFormattedDisk(in: dir, name: "a_clean.adf", volumeName: "Clean", fsType: FS_TYPE_OFS_SWIFT)

        let ndosURL = dir.appendingPathComponent("b_ndos.adf")
        var ndos = Data(count: XCopyDiskGeometry.dd.expectedByteCount)
        ndos[0] = 0x4E; ndos[1] = 0x44; ndos[2] = 0x4F; ndos[3] = 0x53
        try ndos.write(to: ndosURL)

        let badURL = dir.appendingPathComponent("c_bad.adf")
        var bad = Array(try Data(contentsOf: cleanURL))
        bad[880 * 512 + 0x100] ^= 0xFF
        try Data(bad).write(to: badURL)

        let engine = XCopyEngine()
        engine.speed = .turbo
        engine.mode = .batch
        engine.addBatchURLs([cleanURL, ndosURL, badURL])
        #expect(engine.batchItems.count == 3)

        engine.start()
        for _ in 0..<200 {
            if !engine.isRunning { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!engine.isRunning)

        if case .completed(let r0) = engine.batchItems[0].state {
            #expect(r0.errorTrackCount == 0)
        } else {
            Issue.record("Expected clean disk batch item to complete")
        }

        if case .completed(let r1) = engine.batchItems[1].state {
            #expect(!r1.isDOS)
            #expect(r1.errorTrackCount == 0)
        } else {
            Issue.record("Expected NDOS disk batch item to complete")
        }

        if case .completed(let r2) = engine.batchItems[2].state {
            #expect(r2.errorTrackCount > 0)
        } else {
            Issue.record("Expected corrupt disk batch item to complete")
        }
    }

    @Test("Truncated image reports format error code 1 safely")
    func truncatedImageReportsFormatErrorCode1Safely() {
        let shortData = Data(repeating: 0x00, count: 511)
        let report = XCopyAnalyzer.analyzeDisk(data: shortData)

        #expect(!report.isStandardSize)
        #expect(report.errorTrackCount == 160)
        #expect(report.tracks[0].status == .error(.sizeOrFormat))
        #expect(report.tracks[159].status == .error(.sizeOrFormat))
    }

    @Test("DOS-booting custom trackloader classifies as NDOS and opens cleanly in ADFService")
    func dosBootingCustomTrackloaderClassifiesAsNDOSAndOpensInADFService() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        var raw = [UInt8](repeating: 0, count: XCopyDiskGeometry.dd.expectedByteCount)
        // DOS\0 header + rootPtr = 880
        raw[0] = 0x44; raw[1] = 0x4F; raw[2] = 0x53; raw[3] = 0x00
        raw[8] = 0x00; raw[9] = 0x00; raw[10] = 0x03; raw[11] = 0x70

        // Short 68k noise + printable credit string
        raw[12] = 0x4E; raw[13] = 0x75
        let credit = Array("ALIEN 3 PREVIEW BY DUAL CREW".utf8)
        raw.replaceSubrange(0x70..<(0x70 + credit.count), with: credit)

        // Compute valid AmigaDOS bootblock checksum
        let checksum = XCopyAnalyzer.bootBlockChecksum(raw)
        raw[4] = UInt8((checksum >> 24) & 0xFF)
        raw[5] = UInt8((checksum >> 16) & 0xFF)
        raw[6] = UInt8((checksum >> 8) & 0xFF)
        raw[7] = UInt8(checksum & 0xFF)

        // Fill packed non-DOS game data across sector 880 (cyl 40 head 0) and cyl 1..10
        let rootStart = 880 * 512
        for i in 0..<512 {
            raw[rootStart + i] = UInt8((i * 37 + 0x5A) & 0xFF)
        }
        let cyl1Start = 2 * 11 * 512
        for i in 0..<(10 * 2 * 11 * 512) {
            raw[cyl1Start + i] = UInt8((i &* 13 + 0x11) & 0xFF)
        }

        let diskData = Data(raw)
        let report = XCopyAnalyzer.analyzeDisk(data: diskData)
        #expect(!report.isDOS)
        #expect(report.isCustomTrackloader)
        #expect(report.filesystemLabel == "NDOS (Trackloader)")
        #expect(report.isBootable)
        #expect(report.bootChecksumValid)
        #expect(report.errorTrackCount == 0)
        #expect(report.tracks[0].status == .ok)
        #expect(report.tracks[2].status == .ndos)
        #expect(report.tracks[80].status == .ndos)
        #expect(report.tracks[150].status == .empty)

        let strings = XCopyAnalyzer.extractBootblockStrings(from: Data(raw.prefix(1024)))
        #expect(strings.contains("ALIEN 3 PREVIEW BY DUAL CREW"))

        let diskURL = dir.appendingPathComponent("alien3_synthetic.adf")
        try diskData.write(to: diskURL)

        let svc = ADFService()
        #expect(svc.openADF(url: diskURL))
        #expect(svc.isNDOSDisk)
        #expect(svc.isReadOnly)
        #expect(svc.readRawBootBlock()?.count == 1024)
        #expect(svc.ndosBootStrings.contains("ALIEN 3 PREVIEW BY DUAL CREW"))
        svc.closeADF()
        #expect(!svc.isNDOSDisk)
    }

    @Test("WindowCommandBridge equality is identity-based and WindowMenuState tracks flags")
    func windowCommandBridgeEqualityIsIdentityBasedAndMenuStateTracksFlags() {
        let bridgeA = WindowCommandBridge()
        let bridgeB = WindowCommandBridge()

        #expect(bridgeA == bridgeA)
        #expect(bridgeA != bridgeB)

        var openDiskCalled = false
        bridgeA.bind { openDiskCalled = true }
        #expect(bridgeA == bridgeA)
        bridgeA.openDisk?()
        #expect(openDiskCalled)

        let empty = WindowMenuState()
        var loaded = empty
        loaded.hasOpenDisk = true
        loaded.isDOSFilesystem = true
        #expect(empty != loaded)

        var selected = loaded
        selected.hasSelection = true
        selected.isSingleSelection = true
        selected.isSingleFileSelection = true
        #expect(selected != loaded)
    }

    @Test("X-Copy artwork glyphs cover banner logo with uniform height")
    func xcopyArtworkGlyphsCoverBannerLogoWithUniformHeight() throws {
        let logo = "X-COPY PRO"
        for ch in logo {
            let rows = try #require(XCopyArtworkGlyphs.rows(for: ch), "Missing glyph for '\(ch)'")
            #expect(rows.count == XCopyArtworkGlyphs.height)
            let expectedWidth = try #require(rows.first?.count)
            #expect(expectedWidth > 0)
            for row in rows {
                #expect(row.count == expectedWidth)
            }
        }
        #expect(XCopyArtworkGlyphs.pixelWidth(of: logo) > 0)
    }
}
