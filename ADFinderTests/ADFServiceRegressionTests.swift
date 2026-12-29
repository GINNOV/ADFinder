import Foundation
import Testing
@testable import ADFinder

@MainActor
struct ADFServiceRegressionTests {

    @Test("0-byte files can be added and empty text files can be saved")
    func zeroByteFilesSucceed() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "ZEROBYTE", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        let emptyLocalURL = FileManager.default.temporaryDirectory.appendingPathComponent("empty.txt")
        try Data().write(to: emptyLocalURL)
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
            try? FileManager.default.removeItem(at: emptyLocalURL)
        }

        #expect(service.addFile(from: emptyLocalURL) == nil)
        let entry = try #require(service.listCurrentDirectory().first { $0.name == emptyLocalURL.lastPathComponent })
        #expect(entry.size == 0)
        #expect(service.readFileContent(entry: entry) == Data())

        // Also test overwriting with non-empty, then saving empty string back via writeTextFile.
        #expect(service.writeTextFile(entry: entry, content: "hello") == nil)
        let updated = try #require(service.listCurrentDirectory().first { $0.name == entry.name })
        #expect(service.readFileContent(entry: updated) == Data("hello".utf8))

        #expect(service.writeTextFile(entry: updated, content: "") == nil)
        let emptied = try #require(service.listCurrentDirectory().first { $0.name == entry.name })
        #expect(emptied.size == 0)
        #expect(service.readFileContent(entry: emptied) == Data())
    }

    @Test("Failed ISO-Latin-1 encoding in writeTextFile preserves the original file")
    func failedEncodingPreservesOriginalFile() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "SAFEWRITE", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        let localURL = FileManager.default.temporaryDirectory.appendingPathComponent("note.txt")
        let original = Data("Original Amiga text".utf8)
        try original.write(to: localURL)
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
            try? FileManager.default.removeItem(at: localURL)
        }

        #expect(service.addFile(from: localURL) == nil)
        let entry = try #require(service.listCurrentDirectory().first { $0.name == "note.txt" })

        // Attempt to write non-ISO-Latin-1 characters (Euro sign + emoji).
        let error = service.writeTextFile(entry: entry, content: "Price: €100 🚀")
        #expect(error != nil)

        // Original file must remain intact.
        let stillThere = try #require(service.listCurrentDirectory().first { $0.name == "note.txt" })
        #expect(service.readFileContent(entry: stillThere) == original)
    }

    @Test("writeTextFile preserves protection bits on overwrite")
    func writeTextFilePreservesProtectionBits() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "PRESERVE", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        let localURL = FileManager.default.temporaryDirectory.appendingPathComponent("startup.s")
        try Data("echo hi\n".utf8).write(to: localURL)
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
            try? FileManager.default.removeItem(at: localURL)
        }

        #expect(service.addFile(from: localURL) == nil)
        let entry = try #require(service.listCurrentDirectory().first { $0.name == "startup.s" })
        let customBits: UInt32 = FIBF_SCRIPT_SWIFT | FIBF_ARCHIVE_SWIFT
        #expect(service.setProtectionBits(for: entry, newBits: customBits) == nil)

        let entryWithBits = try #require(service.listCurrentDirectory().first { $0.name == "startup.s" })
        #expect((entryWithBits.protectionBits & customBits) == customBits)

        #expect(service.writeTextFile(entry: entryWithBits, content: "echo updated\n") == nil)
        let afterSave = try #require(service.listCurrentDirectory().first { $0.name == "startup.s" })
        #expect((afterSave.protectionBits & customBits) == customBits)
        #expect(service.readFileContent(entry: afterSave) == Data("echo updated\n".utf8))
    }

    @Test("Failed addFile with unreadable local source preserves existing ADF file")
    func failedAddFilePreservesExistingEntry() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "SAFEADD", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        let localURL = FileManager.default.temporaryDirectory.appendingPathComponent("keep.bin")
        let original = Data([0xDE, 0xAD, 0xBE, 0xEF])
        try original.write(to: localURL)
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
            try? FileManager.default.removeItem(at: localURL)
        }

        #expect(service.addFile(from: localURL) == nil)
        try FileManager.default.removeItem(at: localURL)

        // Overwrite attempt with missing file must fail without deleting keep.bin from the ADF.
        let error = service.addFile(from: localURL)
        #expect(error != nil)

        let preserved = try #require(service.listCurrentDirectory().first { $0.name == "keep.bin" })
        #expect(service.readFileContent(entry: preserved) == original)
    }

    @Test("Creating a folder in the root directory of a multi-bitmap HDF succeeds without force")
    func createDirectoryInHDFRootSucceeds() throws {
        let service = ADFService()
        // 20 MB HDF has multiple bitmap pages (bmPages[1] != 0 at offset 0x140).
        let hdfURL = try #require(service.createNewBlankHDF(volumeName: "BIGHD", sizeMB: 20, fsType: FS_TYPE_FFS_SWIFT))
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: hdfURL)
        }

        let error = service.createDirectory(name: "Games", force: false)
        #expect(error == nil)
        #expect(service.listCurrentDirectory().contains { $0.name == "Games" && $0.type == .directory })
    }

    @Test("Moving multiple items to parent directory keeps current directory consistent")
    func multiItemMoveToParent() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "MOVETEST", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        let fileA = FileManager.default.temporaryDirectory.appendingPathComponent("a.txt")
        let fileB = FileManager.default.temporaryDirectory.appendingPathComponent("b.txt")
        try Data("A".utf8).write(to: fileA)
        try Data("B".utf8).write(to: fileB)
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
            try? FileManager.default.removeItem(at: fileA)
            try? FileManager.default.removeItem(at: fileB)
        }

        #expect(service.createDirectory(name: "SubDir", force: false) == nil)
        #expect(service.navigateToDirectory("SubDir"))
        #expect(service.addFile(from: fileA) == nil)
        #expect(service.addFile(from: fileB) == nil)

        // Move both files up sequentially.
        #expect(service.moveEntryToParent(entryNameToMove: "a.txt") == nil)
        #expect(service.moveEntryToParent(entryNameToMove: "b.txt") == nil)
        #expect(service.currentPath == ["SubDir"])
        #expect(service.listCurrentDirectory().isEmpty)

        #expect(service.goUpDirectory())
        let rootNames = Set(service.listCurrentDirectory().map(\.name))
        #expect(rootNames.contains("a.txt"))
        #expect(rootNames.contains("b.txt"))
    }

    @Test("AmigaEntry equality reflects metadata mutations even with identical sector ID")
    func amigaEntryEqualityReflectsMutations() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let original = AmigaEntry(
            id: 882,
            name: "foo.txt",
            type: .file,
            size: 100,
            date: now,
            protection: "rwed",
            comment: "",
            protectionBits: 0
        )
        let renamed = AmigaEntry(
            id: 882,
            name: "bar.txt",
            type: .file,
            size: 100,
            date: now,
            protection: "rwed",
            comment: "",
            protectionBits: 0
        )
        let protected = AmigaEntry(
            id: 882,
            name: "foo.txt",
            type: .file,
            size: 100,
            date: now,
            protection: "r-ed",
            comment: "",
            protectionBits: ACCMASK_W_SWIFT
        )

        #expect(original != renamed)
        #expect(original != protected)
    }

    @Test("PathSafety blocks traversal entry names during export")
    func pathTraversalIsBlocked() throws {
        let baseDir = FileManager.default.temporaryDirectory.appendingPathComponent("PathSafety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: baseDir) }

        #expect(PathSafety.safeChildURL(in: baseDir, entryName: "../escape.txt") == nil)
        #expect(PathSafety.safeChildURL(in: baseDir, entryName: "nested/file.txt") == nil)
        #expect(PathSafety.safeChildURL(in: baseDir, entryName: "..") == nil)
        #expect(PathSafety.safeChildURL(in: baseDir, entryName: ".") == nil)
        #expect(PathSafety.safeChildURL(in: baseDir, entryName: "") == nil)
        #expect(PathSafety.safeChildURL(in: baseDir, entryName: "valid.txt")?.lastPathComponent == "valid.txt")

        let sanitized = try #require(PathSafety.sanitizedChildURL(in: baseDir, fileName: "../../evil.txt"))
        #expect(sanitized.deletingLastPathComponent().standardizedFileURL == baseDir.standardizedFileURL)

        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "SAFEEXP", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
        }
        let forgedEntry = AmigaEntry(
            id: 999,
            name: "../escape.txt",
            type: .file,
            size: 4,
            date: Date(),
            protection: "rwed",
            comment: "",
            protectionBits: 0
        )
        let exportError = service.exportEntry(entry: forgedEntry, toDirectory: baseDir)
        #expect(exportError != nil)
        #expect(!FileManager.default.fileExists(atPath: baseDir.deletingLastPathComponent().appendingPathComponent("escape.txt").path))
    }

    @Test("Bootblock installation, detection, and DOS flags labeling are accurate")
    func bootblockDetectionAndFlags() throws {
        let service = ADFService()
        #expect(service.standardAmigaDOSBootBlock.count == 1_024)

        let nonBootURL = try #require(service.createNewBlankADF(volumeName: "NOBOOT", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        defer { try? FileManager.default.removeItem(at: nonBootURL) }
        #expect(!service.isBootable)
        #expect(service.bootBlockType.contains("Not Bootable"))

        let bootURL = try #require(service.createNewBlankADF(volumeName: "BOOTME", fsType: FS_TYPE_OFS_SWIFT, bootBlockType: .amigaDOS))
        defer { try? FileManager.default.removeItem(at: bootURL) }
        #expect(service.isBootable)
        #expect(service.bootBlockType == "Standard AmigaDOS (OFS)")
        service.closeADF()

        #expect(ADFService.describeDosFlags(0) == "OFS")
        #expect(ADFService.describeDosFlags(1) == "FFS")
        #expect(ADFService.describeDosFlags(6) == "OFS+INTL+DIRCACHE")
        #expect(ADFService.describeDosFlags(7) == "FFS+INTL+DIRCACHE")
    }

    @Test("Creation date uses coDays without 1978 fallback or post-2046 Int32 overflow")
    func creationDateAndOverflowSafety() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "DATETEST", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
        }

        // Newly created disks must not show 01-Jan-78.
        #expect(!service.creationDateString.contains("78"))
        #expect(service.creationDateString != "N/A")

        // Days > 24855 previously overflowed Int32 (days * 86400).
        let futureFormatted = AmigaDateFormatting.format(days: 30_000, mins: 600, ticks: 250)
        #expect(futureFormatted.contains("60")) // 1978 + ~82 years = 2060
    }

    @Test("Volume rename encodes ISO-Latin-1 bytes accurately")
    func volumeRenameLatin1() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "OLDVOL", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
        }

        #expect(service.renameVolume(newName: "Café") == nil)

        // Verify root block on disk has nameLen == 4 (ISO-Latin-1) and reads back cleanly.
        let rawData = try Data(contentsOf: diskURL)
        let comparator = ADFCompareService()
        let boot = try #require(comparator.parseBootBlock(from: rawData))
        let root = try #require(comparator.parseRootBlock(from: rawData, bootBlock: boot))
        #expect(root.nameLen == 4)
        #expect(AmigaDateFormatting.extractDiskName(from: root) == "Café")
    }

    @Test("Read-only disk images mount via read-only fallback and block mutations")
    func readOnlyFallback() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "ROTEST", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        let localURL = FileManager.default.temporaryDirectory.appendingPathComponent("hello.txt")
        try Data("readonly payload".utf8).write(to: localURL)
        #expect(service.addFile(from: localURL) == nil)
        service.closeADF()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: diskURL.path)
            try? FileManager.default.removeItem(at: diskURL)
            try? FileManager.default.removeItem(at: localURL)
        }

        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: diskURL.path)

        #expect(service.openADF(url: diskURL))
        #expect(service.isReadOnly)

        let entry = try #require(service.listCurrentDirectory().first { $0.name == "hello.txt" })
        #expect(service.readFileContent(entry: entry) == Data("readonly payload".utf8))
        #expect(service.createDirectory(name: "Blocked", force: false) != nil)
        #expect(service.renameVolume(newName: "Blocked") != nil)
        service.closeADF()
    }

    @Test("Independent ADFService instances stay isolated across windows and async exports")
    func multiWindowAndAsyncExportIsolation() async throws {
        let firstService = ADFService()
        let secondService = ADFService()
        let firstDisk = try #require(firstService.createNewBlankADF(volumeName: "DISKONE", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        let secondDisk = try #require(secondService.createNewBlankADF(volumeName: "DISKTWO", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        let file1 = FileManager.default.temporaryDirectory.appendingPathComponent("one.txt")
        let file2 = FileManager.default.temporaryDirectory.appendingPathComponent("two.txt")
        let exportDir = FileManager.default.temporaryDirectory.appendingPathComponent("Export-\(UUID().uuidString)", isDirectory: true)
        try Data("from disk one".utf8).write(to: file1)
        try Data("from disk two".utf8).write(to: file2)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        defer {
            firstService.closeADF()
            secondService.closeADF()
            try? FileManager.default.removeItem(at: firstDisk)
            try? FileManager.default.removeItem(at: secondDisk)
            try? FileManager.default.removeItem(at: file1)
            try? FileManager.default.removeItem(at: file2)
            try? FileManager.default.removeItem(at: exportDir)
        }

        #expect(firstService.addFile(from: file1) == nil)
        #expect(secondService.addFile(from: file2) == nil)

        #expect(firstService.volumeLabel == "DISKONE")
        #expect(secondService.volumeLabel == "DISKTWO")
        #expect(firstService.listCurrentDirectory().map(\.name) == ["one.txt"])
        #expect(secondService.listCurrentDirectory().map(\.name) == ["two.txt"])

        let entry1 = try #require(firstService.listCurrentDirectory().first)
        let entry2 = try #require(secondService.listCurrentDirectory().first)

        async let errors1 = firstService.exportEntriesAsync(entries: [entry1], toDirectory: exportDir)
        async let errors2 = secondService.exportEntriesAsync(entries: [entry2], toDirectory: exportDir)
        let (res1, res2) = await (errors1, errors2)
        #expect(res1.isEmpty)
        #expect(res2.isEmpty)
        #expect(try Data(contentsOf: exportDir.appendingPathComponent("one.txt")) == Data("from disk one".utf8))
        #expect(try Data(contentsOf: exportDir.appendingPathComponent("two.txt")) == Data("from disk two".utf8))
    }

    @Test("Directory listing preserves all 11 permission characters and single percent sign")
    func directoryListingFormatting() {
        let perms = ADFService.protectionBitsToString(0)
        #expect(perms == "-------rwed")
        #expect(perms.count == 11)
        #expect(perms.hasSuffix("d"))
    }

    @Test("Filenames exceeding AmigaOS 30-byte limit are rejected cleanly")
    func overlyLongFilenameIsRejected() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "LONGTEST", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        let longName = String(repeating: "a", count: 31) + ".txt"
        let localURL = FileManager.default.temporaryDirectory.appendingPathComponent(longName)
        try Data("x".utf8).write(to: localURL)
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
            try? FileManager.default.removeItem(at: localURL)
        }

        let error = service.addFile(from: localURL)
        #expect(error != nil)
        #expect(service.listCurrentDirectory().isEmpty)
    }

    @Test("LogStore caps message history at maxMessages")
    func logStoreCapsMessages() {
        let store = LogStore.shared
        store.clear()
        for i in 0..<(LogStore.maxMessages + 50) {
            store.add(message: "msg \(i)")
        }
        #expect(store.messages.count == LogStore.maxMessages)
        store.clear()
    }

    @Test("New text file creation, editing, and duplicate rejection")
    func createEmptyFileAndEdit() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "NEWFILE", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
        }

        let (created, createErr) = service.createEmptyFile(name: "Startup-Sequence")
        #expect(createErr == nil)
        let entry = try #require(created)
        #expect(entry.size == 0)

        let (dup, dupErr) = service.createEmptyFile(name: "startup-sequence")
        #expect(dup == nil)
        #expect(dupErr != nil)

        #expect(service.writeTextFile(entry: entry, content: "echo Welcome\n") == nil)
        let updated = try #require(service.listCurrentDirectory().first { $0.name == "Startup-Sequence" })
        #expect(service.readFileContent(entry: updated) == Data("echo Welcome\n".utf8))
    }

    @Test("Edit file comment sets, clears, and enforces 79-byte ISO-Latin-1 limit")
    func setCommentLifecycle() throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "CMTTEST", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
        }

        let (created, _) = service.createEmptyFile(name: "readme.txt")
        let entry = try #require(created)

        #expect(service.setComment(for: entry, comment: "Amiga note café") == nil)
        let withComment = try #require(service.listCurrentDirectory().first { $0.name == "readme.txt" })
        #expect(withComment.comment == "Amiga note café")

        // Over 79 bytes must be rejected.
        #expect(service.setComment(for: withComment, comment: String(repeating: "x", count: 80)) != nil)
        // Non-ISO-Latin-1 must be rejected.
        #expect(service.setComment(for: withComment, comment: "Euro €") != nil)

        // Clearing comment succeeds.
        #expect(service.setComment(for: withComment, comment: "") == nil)
        let cleared = try #require(service.listCurrentDirectory().first { $0.name == "readme.txt" })
        #expect(cleared.comment.isEmpty)
    }

    @Test("HD floppy creation (1.76 MB) with INTL and DIRCACHE plus bootblock install")
    func hdFloppyCreationAndBootblock() throws {
        let service = ADFService()
        let fsFlags = FS_TYPE_FFS_SWIFT | FS_TYPE_INTL_SWIFT | FS_TYPE_DIRCACHE_SWIFT
        let hdURL = try #require(service.createNewBlankADF(volumeName: "HDTEST", fsType: fsFlags, bootBlockType: .generic, density: .hd))
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: hdURL)
        }

        #expect(service.diskSizeString == "1760 KB")
        #expect(service.filesystemType == "FFS INTL DIRCACHE")
        #expect(!service.isBootable)
        #expect(service.isFloppyDisk)

        // Install standard AmigaDOS bootblock on existing HD floppy and verify rootBlock stays 1760.
        #expect(service.installStandardBootBlock() == nil)
        #expect(service.isBootable)
        let rawBB = try #require(service.readRawBootBlock())
        #expect(rawBB.count == 1_024)
        let comparator = ADFCompareService()
        let parsedBB = try #require(comparator.parseBootBlock(from: rawBB))
        #expect(parsedBB.rootBlock == 1_760)
        // Root block must still be valid and readable after bootblock install.
        let diskData = try Data(contentsOf: hdURL)
        #expect(comparator.parseRootBlock(from: diskData, bootBlock: parsedBB) != nil)
    }

    @Test("Breadcrumb navigation, ancestor move, and recursive disk search preserve path")
    func breadcrumbSearchAndAncestorMove() async throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "NAVTEST", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .generic))
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
        }

        #expect(service.createDirectory(name: "A", force: false) == nil)
        #expect(service.navigateToPath(["A"]))
        #expect(service.createDirectory(name: "B", force: false) == nil)
        #expect(service.navigateToPath(["A", "B"]))

        let (created, _) = service.createEmptyFile(name: "needle.txt")
        let entry = try #require(created)
        #expect(service.setComment(for: entry, comment: "special tag") == nil)

        let byName = await service.searchEntriesAsync(query: "NEEDLE")
        #expect(byName.count == 1)
        #expect(byName[0].fullPath == "A/B/needle.txt")
        #expect(service.currentPath == ["A", "B"])

        let byComment = await service.searchEntriesAsync(query: "special")
        #expect(byComment.count == 1)
        #expect(byComment[0].entry.name == "needle.txt")

        // Move directly from A/B to root via ancestor move.
        #expect(service.moveEntry(entryNameToMove: "needle.txt", toAncestorPath: []) == nil)
        #expect(service.currentPath == ["A", "B"])
        #expect(service.listCurrentDirectory().isEmpty)

        #expect(service.navigateToPath([]))
        #expect(service.listCurrentDirectory().contains { $0.name == "needle.txt" })
    }

    @Test("Verify disk integrity reports healthy volume, valid bitmap, and 0 errors")
    func verifyDiskIntegrityClean() async throws {
        let service = ADFService()
        let diskURL = try #require(service.createNewBlankADF(volumeName: "CHECKME", fsType: FS_TYPE_FFS_SWIFT, bootBlockType: .amigaDOS))
        defer {
            service.closeADF()
            try? FileManager.default.removeItem(at: diskURL)
        }

        let report = try #require(await service.verifyDiskIntegrityAsync())
        #expect(report.isHealthy)
        #expect(report.directoryErrors == 0)
        #expect(report.bitmapValid)
        #expect(report.bootblockReadable)
        #expect(report.bootblockHasCode)
        #expect(report.bootblockChecksumValid)
        #expect(report.rootblockReadable)
        #expect(report.totalBlocks > 0)
        #expect(report.readOnlyReason == nil)
    }

    @Test("Create disk from folder and extract entire disk round-trip")
    func folderToDiskAndExtractRoundTrip() async throws {
        let fm = FileManager.default
        let srcFolder = fm.temporaryDirectory.appendingPathComponent("SrcFolder-\(UUID().uuidString)", isDirectory: true)
        let subFolder = srcFolder.appendingPathComponent("S", isDirectory: true)
        let extractDir = fm.temporaryDirectory.appendingPathComponent("Extract-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: subFolder, withIntermediateDirectories: true)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
        try Data("Hello Amiga".utf8).write(to: srcFolder.appendingPathComponent("readme.txt"))
        try Data("echo boot\n".utf8).write(to: subFolder.appendingPathComponent("Startup-Sequence"))

        let service = ADFService()
        let (createdURL, createErrors) = await service.createDiskFromFolderAsync(
            folderURL: srcFolder,
            volumeName: "FROMDIR",
            imageKind: .adf,
            density: .dd,
            sizeMB: 0,
            fsType: FS_TYPE_FFS_SWIFT,
            bootBlockType: .amigaDOS
        )
        let diskURL = try #require(createdURL)
        defer {
            service.closeADF()
            try? fm.removeItem(at: srcFolder)
            try? fm.removeItem(at: extractDir)
            try? fm.removeItem(at: diskURL)
        }

        #expect(createErrors.isEmpty)
        #expect(service.volumeLabel == "FROMDIR")
        #expect(service.isBootable)
        #expect(service.partitions.count == 1)
        #expect(service.selectPartition(0))
        #expect(!service.selectPartition(99))

        let (exportedRoot, exportErrors) = await service.exportEntireDiskAsync(toDirectory: extractDir)
        let root = try #require(exportedRoot)
        #expect(exportErrors.isEmpty)
        #expect(try Data(contentsOf: root.appendingPathComponent("readme.txt")) == Data("Hello Amiga".utf8))
        #expect(try Data(contentsOf: root.appendingPathComponent("S/Startup-Sequence")) == Data("echo boot\n".utf8))
    }

    @Test("AmigaEntry fullProtectionFlags formats all 8 hsparwed bits")
    func fullProtectionFlagsFormatting() {
        let entry = AmigaEntry(
            id: 1,
            name: "script",
            type: .file,
            size: 10,
            date: Date(),
            protection: "r-ed",
            comment: "",
            protectionBits: FIBF_SCRIPT_SWIFT | FIBF_ARCHIVE_SWIFT | ACCMASK_W_SWIFT
        )
        #expect(entry.fullProtectionFlags == "-s-ar-ed")
    }
}
