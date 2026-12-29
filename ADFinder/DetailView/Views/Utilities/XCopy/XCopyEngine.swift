//
//  XCopyEngine.swift
//  ADFinder
//

import Foundation
import Observation

@MainActor
@Observable
final class XCopyActiveDiskBridge {
    static let shared = XCopyActiveDiskBridge()
    var activeADFURL: URL?
    var pendingAutoLoadURL: URL?

    private init() {}
}

struct XCopyCapturedItem: Sendable {
    let path: [String]
    let name: String
    let isDirectory: Bool
    let data: Data?
    let protectionBits: UInt32
    let comment: String
}

enum XCopyEngineError: LocalizedError {
    case missingSource
    case missingTarget
    case unreadableImage(String)
    case nonDOSDisk
    case writeFailed(String)
    case formatFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingSource:
            return "Insert a source .adf image into DF0: first."
        case .missingTarget:
            return "Select a destination .adf image in DF1: first."
        case .unreadableImage(let message):
            return "Could not read disk image: \(message)"
        case .nonDOSDisk:
            return "DOSCOPY requires an AmigaDOS formatted source disk. Use RAW COPY for NDOS disks."
        case .writeFailed(let message):
            return "Write failed: \(message)"
        case .formatFailed(let message):
            return "Format failed: \(message)"
        }
    }
}

@MainActor
@Observable
final class XCopyEngine {
    // MARK: - Controls & Settings
    var mode: XCopyMode = .checkdisk
    var speed: XCopySpeed = .classic
    var verifyEnabled: Bool = true
    var audioEnabled: Bool = false {
        didSet { audioEngine.isEnabled = audioEnabled }
    }
    var startCylinder: Int = 0
    var endCylinder: Int = 79

    // DOSCOPY / FORMAT options
    var targetFS: XCopyFilesystemOption = .same
    var targetIntl: Bool = false
    var targetDirCache: Bool = false
    var targetDensity: XCopyDensityOption = .same
    var targetBootblock: XCopyBootblockOption = .keep
    var formatVolumeName: String = "XCopyDisk"

    // MARK: - Drive State
    var sourceURL: URL?
    var targetURL: URL?
    var sourceData: Data?
    var targetData: Data?
    var sourceReport: XCopyDiskReport?
    var activeReport: XCopyDiskReport?

    // MARK: - Grid & Status
    var trackStatuses: [XCopyTrackStatus] = Array(repeating: .idle, count: 160)
    var activeCylinder: Int?
    var activeHead: Int?
    var isRunning: Bool = false
    var statusLine: String = "READY - INSERT DISK INTO DF0:"
    var lastErrorMessage: String?

    // MARK: - Batch Queue
    var batchItems: [XCopyBatchItem] = []
    var selectedBatchItemID: UUID?

    @ObservationIgnored private let audioEngine = XCopyAudioEngine()
    @ObservationIgnored private var currentTask: Task<Void, Never>?

    var clampedStartCylinder: Int { max(0, min(79, min(startCylinder, endCylinder))) }
    var clampedEndCylinder: Int { max(0, min(79, max(startCylinder, endCylinder))) }

    var activeDataForHex: Data? {
        switch mode {
        case .rawCopy, .dosCopy, .format:
            return targetData ?? sourceData
        case .checkdisk, .diff, .batch:
            return sourceData
        }
    }

    var progressFraction: Double {
        let rangeCount = max(1, (clampedEndCylinder - clampedStartCylinder + 1) * 2)
        var completed = 0
        for cyl in clampedStartCylinder...clampedEndCylinder {
            for head in 0...1 {
                switch trackStatuses[cyl * 2 + head] {
                case .ok, .empty, .ndos, .differs, .error:
                    completed += 1
                case .idle, .reading, .writing, .verifying:
                    break
                }
            }
        }
        return min(1.0, Double(completed) / Double(rangeCount))
    }

    var okCount: Int { trackStatuses.filter { $0 == .ok }.count }
    var emptyCount: Int { trackStatuses.filter { $0 == .empty }.count }
    var ndosCount: Int { trackStatuses.filter { $0 == .ndos }.count }
    var diffCount: Int { trackStatuses.filter { $0 == .differs }.count }
    var errorCount: Int { trackStatuses.filter { $0.isError }.count }

    // MARK: - Drive Loading

    func loadSource(url: URL) {
        stop()
        do {
            let data = try Self.readSecurityScopedData(from: url)
            let report = XCopyAnalyzer.analyzeDisk(data: data, url: url)
            sourceURL = url
            sourceData = data
            sourceReport = report
            activeReport = report
            resetGrid()
            lastErrorMessage = nil
            statusLine = "DF0: \(report.summaryLine)"
        } catch {
            lastErrorMessage = error.localizedDescription
            statusLine = "DF0: LOAD ERROR - \(error.localizedDescription)"
        }
    }

    func ejectSource() {
        stop()
        sourceURL = nil
        sourceData = nil
        sourceReport = nil
        if mode != .format {
            activeReport = nil
        }
        resetGrid()
        statusLine = "DF0: EMPTY"
    }

    func loadTarget(url: URL) {
        stop()
        targetURL = url
        if FileManager.default.fileExists(atPath: url.path) {
            targetData = try? Self.readSecurityScopedData(from: url)
        } else {
            targetData = nil
        }
        lastErrorMessage = nil
        statusLine = "DF1: \(url.lastPathComponent)"
    }

    func ejectTarget() {
        stop()
        targetURL = nil
        targetData = nil
        statusLine = "DF1: EMPTY"
    }

    func resetGrid() {
        trackStatuses = Array(repeating: .idle, count: 160)
        activeCylinder = nil
        activeHead = nil
    }

    // MARK: - Batch Queue Helpers

    func addBatchURLs(_ urls: [URL]) {
        var expanded: [URL] = []
        let fm = FileManager.default
        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                    for case let child as URL in enumerator {
                        if child.pathExtension.lowercased() == "adf" {
                            expanded.append(child)
                        }
                    }
                }
            } else if url.pathExtension.lowercased() == "adf" {
                expanded.append(url)
            }
        }

        let existing = Set(batchItems.map { $0.url.standardizedFileURL })
        for url in expanded.sorted(by: { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }) {
            if !existing.contains(url.standardizedFileURL) {
                batchItems.append(XCopyBatchItem(url: url))
            }
        }
        statusLine = "BATCH: \(batchItems.count) DISK(S) QUEUED"
    }

    func clearBatch() {
        stop()
        batchItems = []
        selectedBatchItemID = nil
        resetGrid()
        statusLine = "BATCH QUEUE CLEARED"
    }

    func selectBatchItem(_ item: XCopyBatchItem) {
        selectedBatchItemID = item.id
        if case .completed(let report) = item.state {
            sourceURL = item.url
            sourceReport = report
            activeReport = report
            sourceData = try? Self.readSecurityScopedData(from: item.url)
            trackStatuses = report.tracks.map(\.status)
            statusLine = "BATCH VIEW: \(report.fileName) — \(report.summaryLine)"
        }
    }

    // MARK: - Track Inspector Data

    func trackData(for track: XCopyTrackInfo, sectorIndex: Int?) -> Data? {
        guard let raw = activeDataForHex, let report = activeReport else { return nil }
        let sectorSize = XCopyDiskGeometry.sectorSize
        if let sectorIndex {
            let start = sectorIndex * sectorSize
            let end = start + sectorSize
            guard start >= 0, start < raw.count else { return nil }
            let base = raw.startIndex
            return raw[(base + start)..<(base + min(end, raw.count))]
        }
        let start = track.linearTrack * report.geometry.bytesPerTrack
        let end = start + report.geometry.bytesPerTrack
        guard start >= 0, start < raw.count else { return nil }
        let base = raw.startIndex
        return raw[(base + start)..<(base + min(end, raw.count))]
    }

    // MARK: - Start / Stop

    func start() {
        guard !isRunning else { return }
        lastErrorMessage = nil
        isRunning = true

        currentTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isRunning = false
                self.activeCylinder = nil
                self.activeHead = nil
                self.currentTask = nil
            }

            do {
                switch self.mode {
                case .checkdisk:
                    try await self.runCheckdisk()
                case .rawCopy:
                    try await self.runRawCopy()
                case .dosCopy:
                    try await self.runDOSCopy()
                case .diff:
                    try await self.runDiff()
                case .format:
                    try await self.runFormat()
                case .batch:
                    try await self.runBatch()
                }
            } catch is CancellationError {
                self.statusLine = "STOPPED BY USER"
            } catch {
                self.lastErrorMessage = error.localizedDescription
                self.statusLine = "ERROR: \(error.localizedDescription)"
                self.audioEngine.playErrorBuzz()
            }
        }
    }

    func stop() {
        currentTask?.cancel()
        currentTask = nil
        if isRunning {
            isRunning = false
            activeCylinder = nil
            activeHead = nil
            statusLine = "STOPPED BY USER"
        }
        audioEngine.stop()
    }

    // MARK: - Mode Implementations

    private func runCheckdisk() async throws {
        guard let url = sourceURL else { throw XCopyEngineError.missingSource }
        statusLine = "CHECKDISK: READING \(url.lastPathComponent)..."
        let data = try Self.readSecurityScopedData(from: url)
        let report = await Task.detached(priority: .userInitiated) {
            XCopyAnalyzer.analyzeDisk(data: data, url: url)
        }.value

        sourceData = data
        sourceReport = report
        activeReport = report
        resetGrid()

        let startCyl = clampedStartCylinder
        let endCyl = clampedEndCylinder

        for cyl in startCyl...endCyl {
            for head in 0...1 {
                try Task.checkCancellation()
                let idx = cyl * 2 + head
                activeCylinder = cyl
                activeHead = head
                trackStatuses[idx] = .reading
                statusLine = "CHECKDISK: CYL \(Self.fmt(cyl)) HEAD \(head) [\(head == 0 ? "LOWER" : "UPPER")]"
                audioEngine.playStep(cylinder: cyl)
                try await pace(isVerify: false)

                let st = report.tracks[idx].status
                trackStatuses[idx] = st
                if st.isError {
                    audioEngine.playErrorBuzz()
                }
            }
        }

        let hasErr = errorCount > 0
        audioEngine.playComplete(success: !hasErr)
        statusLine = "CHECKDISK DONE — OK:\(okCount) EMPTY:\(emptyCount) NDOS:\(ndosCount) ERR:\(errorCount)"
    }

    private func runRawCopy() async throws {
        guard let srcURL = sourceURL else { throw XCopyEngineError.missingSource }
        guard let dstURL = targetURL else { throw XCopyEngineError.missingTarget }

        let startCyl = clampedStartCylinder
        let endCyl = clampedEndCylinder
        let verify = verifyEnabled
        resetGrid()
        statusLine = "RAW COPY: \(srcURL.lastPathComponent) -> \(dstURL.lastPathComponent)"

        let result = try await Self.performRawCopy(
            sourceURL: srcURL,
            targetURL: dstURL,
            startCylinder: startCyl,
            endCylinder: endCyl,
            verify: verify
        )

        sourceData = result.sourceData
        targetData = result.targetData
        sourceReport = result.report
        activeReport = result.report

        // Sweep Read/Write animation matching real track outcomes
        for cyl in startCyl...endCyl {
            for head in 0...1 {
                try Task.checkCancellation()
                let idx = cyl * 2 + head
                activeCylinder = cyl
                activeHead = head
                trackStatuses[idx] = .writing
                statusLine = "RAW COPY: CYL \(Self.fmt(cyl)) HEAD \(head) WRITING..."
                audioEngine.playStep(cylinder: cyl)
                try await pace(isVerify: false)
                trackStatuses[idx] = result.report.tracks[idx].status
            }
        }

        if verify {
            for cyl in startCyl...endCyl {
                for head in 0...1 {
                    try Task.checkCancellation()
                    let idx = cyl * 2 + head
                    activeCylinder = cyl
                    activeHead = head
                    trackStatuses[idx] = .verifying
                    statusLine = "VERIFY: CYL \(Self.fmt(cyl)) HEAD \(head)..."
                    audioEngine.playVerifyTick()
                    try await pace(isVerify: true)
                    if result.verifyMismatchTracks.contains(idx) {
                        trackStatuses[idx] = .error(.verifyMismatch)
                        audioEngine.playErrorBuzz()
                    } else {
                        trackStatuses[idx] = result.report.tracks[idx].status
                    }
                }
            }
        }

        let hasErr = errorCount > 0
        audioEngine.playComplete(success: !hasErr)
        statusLine = "RAW COPY DONE\(verify ? " + VERIFY" : "") — OK:\(okCount) EMPTY:\(emptyCount) NDOS:\(ndosCount) ERR:\(errorCount)"
    }

    private func runDOSCopy() async throws {
        guard let srcURL = sourceURL else { throw XCopyEngineError.missingSource }
        guard let dstURL = targetURL else { throw XCopyEngineError.missingTarget }

        resetGrid()
        statusLine = "DOSCOPY: READING FILESYSTEM TREE FROM DF0:..."

        let result = try await Self.performDOSCopy(
            sourceURL: srcURL,
            targetURL: dstURL,
            filesystem: targetFS,
            intl: targetIntl,
            dirCache: targetDirCache,
            density: targetDensity,
            bootblock: targetBootblock
        )

        targetData = result.targetData
        activeReport = result.report

        for cyl in 0..<80 {
            for head in 0...1 {
                try Task.checkCancellation()
                let idx = cyl * 2 + head
                activeCylinder = cyl
                activeHead = head
                trackStatuses[idx] = .writing
                statusLine = "DOSCOPY: CYL \(Self.fmt(cyl)) HEAD \(head) (\(result.copiedFiles)F/\(result.copiedDirs)D)"
                audioEngine.playStep(cylinder: cyl)
                try await pace(isVerify: false)
                trackStatuses[idx] = result.report.tracks[idx].status
            }
        }

        if verifyEnabled {
            for cyl in 0..<80 {
                for head in 0...1 {
                    try Task.checkCancellation()
                    let idx = cyl * 2 + head
                    activeCylinder = cyl
                    activeHead = head
                    trackStatuses[idx] = .verifying
                    statusLine = "VERIFY: CYL \(Self.fmt(cyl)) HEAD \(head)..."
                    audioEngine.playVerifyTick()
                    try await pace(isVerify: true)
                    let st = result.report.tracks[idx].status
                    trackStatuses[idx] = st
                    if st.isError { audioEngine.playErrorBuzz() }
                }
            }
        }

        let hasErr = errorCount > 0
        audioEngine.playComplete(success: !hasErr)
        statusLine = "DOSCOPY DONE — \(result.copiedFiles) FILE(S), \(result.copiedDirs) DIR(S) -> \(result.report.filesystemLabel) \(result.report.geometry.label)"
    }

    private func runDiff() async throws {
        guard let srcURL = sourceURL else { throw XCopyEngineError.missingSource }
        guard let dstURL = targetURL else { throw XCopyEngineError.missingTarget }

        resetGrid()
        statusLine = "DIFF: COMPARING DF0: VS DF1:..."
        let srcBytes = try Self.readSecurityScopedData(from: srcURL)
        let dstBytes = try Self.readSecurityScopedData(from: dstURL)

        let report = await Task.detached(priority: .userInitiated) {
            XCopyAnalyzer.compareTracks(sourceData: srcBytes, targetData: dstBytes, sourceURL: srcURL, targetURL: dstURL)
        }.value

        sourceData = srcBytes
        targetData = dstBytes
        activeReport = report

        let startCyl = clampedStartCylinder
        let endCyl = clampedEndCylinder
        for cyl in startCyl...endCyl {
            for head in 0...1 {
                try Task.checkCancellation()
                let idx = cyl * 2 + head
                activeCylinder = cyl
                activeHead = head
                trackStatuses[idx] = .verifying
                statusLine = "DIFF: CYL \(Self.fmt(cyl)) HEAD \(head)..."
                audioEngine.playStep(cylinder: cyl)
                try await pace(isVerify: true)
                let st = report.tracks[idx].status
                trackStatuses[idx] = st
                if st.isError { audioEngine.playErrorBuzz() }
            }
        }

        audioEngine.playComplete(success: diffCount == 0 && errorCount == 0)
        statusLine = "DIFF DONE — MATCH:\(okCount) EMPTY:\(emptyCount) DIFF:\(diffCount) ERR:\(errorCount)"
    }

    private func runFormat() async throws {
        guard let dstURL = targetURL else { throw XCopyEngineError.missingTarget }

        resetGrid()
        statusLine = "FORMAT: INITIALIZING \(dstURL.lastPathComponent)..."

        let result = try await Self.performFormat(
            targetURL: dstURL,
            volumeName: formatVolumeName,
            filesystem: targetFS == .same ? .ofs : targetFS,
            intl: targetIntl,
            dirCache: targetDirCache,
            density: targetDensity == .same ? .dd : targetDensity,
            bootblock: targetBootblock == .keep ? .standardDOS : targetBootblock
        )

        targetData = result.data
        activeReport = result.report

        let startCyl = clampedStartCylinder
        let endCyl = clampedEndCylinder
        for cyl in startCyl...endCyl {
            for head in 0...1 {
                try Task.checkCancellation()
                let idx = cyl * 2 + head
                activeCylinder = cyl
                activeHead = head
                trackStatuses[idx] = .writing
                statusLine = "FORMAT: CYL \(Self.fmt(cyl)) HEAD \(head)..."
                audioEngine.playStep(cylinder: cyl)
                try await pace(isVerify: false)
                trackStatuses[idx] = result.report.tracks[idx].status
            }
        }

        if verifyEnabled {
            for cyl in startCyl...endCyl {
                for head in 0...1 {
                    try Task.checkCancellation()
                    let idx = cyl * 2 + head
                    activeCylinder = cyl
                    activeHead = head
                    trackStatuses[idx] = .verifying
                    audioEngine.playVerifyTick()
                    try await pace(isVerify: true)
                    trackStatuses[idx] = result.report.tracks[idx].status
                }
            }
        }

        audioEngine.playComplete(success: errorCount == 0)
        statusLine = "FORMAT DONE — \(result.report.summaryLine)"
    }

    private func runBatch() async throws {
        guard !batchItems.isEmpty else {
            statusLine = "BATCH: ADD .ADF DISKS TO QUEUE FIRST"
            return
        }

        var totalOK = 0
        var totalErr = 0

        for i in batchItems.indices {
            try Task.checkCancellation()
            let itemID = batchItems[i].id
            let url = batchItems[i].url
            batchItems[i].state = .scanning
            selectedBatchItemID = itemID
            resetGrid()
            statusLine = "BATCH [\(i + 1)/\(batchItems.count)]: \(url.lastPathComponent)"

            do {
                let data = try Self.readSecurityScopedData(from: url)
                let report = await Task.detached(priority: .userInitiated) {
                    XCopyAnalyzer.analyzeDisk(data: data, url: url)
                }.value

                sourceURL = url
                sourceData = data
                sourceReport = report
                activeReport = report

                for cyl in 0..<80 {
                    for head in 0...1 {
                        try Task.checkCancellation()
                        let idx = cyl * 2 + head
                        activeCylinder = cyl
                        activeHead = head
                        trackStatuses[idx] = report.tracks[idx].status
                        if speed == .classic {
                            audioEngine.playStep(cylinder: cyl)
                            try await Task.sleep(for: .milliseconds(3))
                        }
                    }
                    if speed == .turbo && cyl % 10 == 0 {
                        await Task.yield()
                    }
                }

                batchItems[i].state = .completed(report)
                if report.errorTrackCount == 0 {
                    totalOK += 1
                } else {
                    totalErr += 1
                }
            } catch {
                batchItems[i].state = .failed(error.localizedDescription)
                totalErr += 1
            }
        }

        audioEngine.playComplete(success: totalErr == 0)
        statusLine = "BATCH DONE — \(batchItems.count) DISK(S): \(totalOK) CLEAN, \(totalErr) WITH ERRORS"
    }

    private func pace(isVerify: Bool) async throws {
        switch speed {
        case .classic:
            let ms = isVerify ? 7 : 15
            try await Task.sleep(for: .milliseconds(ms))
        case .turbo:
            if (activeHead ?? 0) == 1 && ((activeCylinder ?? 0) % 8 == 0) {
                await Task.yield()
            }
        }
    }

    // MARK: - Static Pure/Testable Operations

    static func readSecurityScopedData(from url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    static func performRawCopy(
        sourceURL: URL,
        targetURL: URL,
        startCylinder: Int,
        endCylinder: Int,
        verify: Bool
    ) async throws -> (sourceData: Data, targetData: Data, report: XCopyDiskReport, verifyMismatchTracks: Set<Int>) {
        let srcData = try readSecurityScopedData(from: sourceURL)
        let (geometry, _) = XCopyAnalyzer.detectGeometry(byteCount: srcData.count)
        let sCyl = max(0, min(79, min(startCylinder, endCylinder)))
        let eCyl = max(0, min(79, max(startCylinder, endCylinder)))

        let dstAccessed = targetURL.startAccessingSecurityScopedResource()
        defer { if dstAccessed { targetURL.stopAccessingSecurityScopedResource() } }

        let bytesPerTrack = geometry.bytesPerTrack
        var outputData: Data
        if FileManager.default.fileExists(atPath: targetURL.path),
           let existing = try? Data(contentsOf: targetURL),
           existing.count == srcData.count {
            outputData = existing
        } else {
            outputData = Data(count: srcData.count)
        }

        let srcBytes = Array(srcData)
        var outBytes = Array(outputData)

        for cyl in sCyl...eCyl {
            for head in 0...1 {
                let linearTrack = cyl * 2 + head
                let start = linearTrack * bytesPerTrack
                let end = min(start + bytesPerTrack, srcBytes.count, outBytes.count)
                if start < end {
                    outBytes.replaceSubrange(start..<end, with: srcBytes[start..<end])
                }
            }
        }

        let finalBytes = Data(outBytes)
        try finalBytes.write(to: targetURL, options: .atomic)

        var mismatches = Set<Int>()
        let verifyBytes: Data
        if verify {
            let readBack = try Data(contentsOf: targetURL)
            verifyBytes = readBack
            let rbArray = Array(readBack)
            for cyl in sCyl...eCyl {
                for head in 0...1 {
                    let linearTrack = cyl * 2 + head
                    let start = linearTrack * bytesPerTrack
                    let end = min(start + bytesPerTrack, srcBytes.count)
                    if end > rbArray.count {
                        mismatches.insert(linearTrack)
                    } else if start < end {
                        for idx in start..<end where srcBytes[idx] != rbArray[idx] {
                            mismatches.insert(linearTrack)
                            break
                        }
                    }
                }
            }
        } else {
            verifyBytes = finalBytes
        }

        let report = XCopyAnalyzer.analyzeDisk(data: verifyBytes, url: targetURL)
        return (srcData, verifyBytes, report, mismatches)
    }

    static func performDOSCopy(
        sourceURL: URL,
        targetURL: URL,
        filesystem: XCopyFilesystemOption,
        intl: Bool,
        dirCache: Bool,
        density: XCopyDensityOption,
        bootblock: XCopyBootblockOption
    ) async throws -> (targetData: Data, report: XCopyDiskReport, copiedFiles: Int, copiedDirs: Int) {
        let srcData = try readSecurityScopedData(from: sourceURL)
        let srcReport = XCopyAnalyzer.analyzeDisk(data: srcData, url: sourceURL)
        guard srcReport.isDOS else {
            throw XCopyEngineError.nonDOSDisk
        }

        // Capture full filesystem tree from source (one mounted ADFService at a time)
        let srcService = ADFService()
        guard srcService.openADF(url: sourceURL) else {
            throw XCopyEngineError.unreadableImage("ADFlib could not mount \(sourceURL.lastPathComponent).")
        }
        let rawBootBlock = srcService.readRawBootBlock()
        let srcVolumeName = srcService.currentVolumeName ?? (srcReport.volumeName.isEmpty ? "XCopyDisk" : srcReport.volumeName)
        let captured = captureTree(from: srcService)
        srcService.closeADF()

        let fsFlags = computeFSFlags(
            option: filesystem,
            sourceFlags: srcReport.dosFlags,
            intl: intl,
            dirCache: dirCache
        )
        let targetIsHD: FloppyDensity = {
            switch density {
            case .same: return srcReport.geometry.isHD ? .hd : .dd
            case .dd: return .dd
            case .hd: return .hd
            }
        }()

        let dstService = ADFService()
        let bbType: BootBlockType = (bootblock == .standardDOS) ? .amigaDOS : .generic
        guard let tempURL = dstService.createNewBlankADF(
            volumeName: srcVolumeName,
            fsType: fsFlags,
            bootBlockType: bbType,
            density: targetIsHD
        ) else {
            throw XCopyEngineError.formatFailed("Could not create destination ADF.")
        }
        defer {
            dstService.closeADF()
            try? FileManager.default.removeItem(at: tempURL)
        }

        if bootblock == .keep, let rawBB = rawBootBlock, rawBB.count == 1024 {
            let hasCode = rawBB.dropFirst(12).contains(where: { $0 != 0 })
            if hasCode {
                let bbTemp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("xcopy-bb-\(UUID().uuidString).bin")
                defer { try? FileManager.default.removeItem(at: bbTemp) }
                try rawBB.write(to: bbTemp, options: .atomic)
                if let err = dstService.installCustomBootBlock(from: bbTemp) {
                    throw XCopyEngineError.writeFailed(err)
                }
            }
        }

        var copiedDirs = 0
        var copiedFiles = 0
        let fileTempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("xcopy-doscopy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: fileTempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: fileTempDir) }

        for item in captured {
            guard dstService.navigateToPath(item.path) else {
                throw XCopyEngineError.writeFailed("Could not navigate to \(item.path.joined(separator: "/")).")
            }

            if item.isDirectory {
                if let err = dstService.createDirectory(name: item.name, force: true) {
                    throw XCopyEngineError.writeFailed("Folder '\(item.name)': \(err)")
                }
                copiedDirs += 1
            } else {
                guard let stageFile = PathSafety.safeChildURL(in: fileTempDir, entryName: item.name) else {
                    continue
                }
                try (item.data ?? Data()).write(to: stageFile, options: .atomic)
                defer { try? FileManager.default.removeItem(at: stageFile) }
                if let err = dstService.addFile(from: stageFile) {
                    throw XCopyEngineError.writeFailed("File '\(item.name)': \(err)")
                }
                copiedFiles += 1
            }

            // Re-list created entry and apply protection bits & comment
            let currentEntries = ADFLibSync.withLock { () -> [AmigaEntry] in
                guard let vol = dstService.volumeBox.volume else { return [] }
                return ADFService.listDirectoryLocked(vol: vol, path: item.path)
            }
            if let created = currentEntries.first(where: { $0.name == item.name }) {
                if item.protectionBits != created.protectionBits {
                    _ = dstService.setProtectionBits(for: created, newBits: item.protectionBits)
                }
                if !item.comment.isEmpty {
                    _ = dstService.setComment(for: created, comment: item.comment)
                }
            }
        }

        dstService.closeADF()

        let dstAccessed = targetURL.startAccessingSecurityScopedResource()
        defer { if dstAccessed { targetURL.stopAccessingSecurityScopedResource() } }
        let finalBytes = try Data(contentsOf: tempURL)
        try finalBytes.write(to: targetURL, options: .atomic)

        let report = XCopyAnalyzer.analyzeDisk(data: finalBytes, url: targetURL)
        return (finalBytes, report, copiedFiles, copiedDirs)
    }

    static func performFormat(
        targetURL: URL,
        volumeName: String,
        filesystem: XCopyFilesystemOption,
        intl: Bool,
        dirCache: Bool,
        density: XCopyDensityOption,
        bootblock: XCopyBootblockOption
    ) async throws -> (data: Data, report: XCopyDiskReport) {
        let fsFlags = computeFSFlags(option: filesystem, sourceFlags: 0, intl: intl, dirCache: dirCache)
        let targetDensity: FloppyDensity = (density == .hd) ? .hd : .dd
        let bbType: BootBlockType = (bootblock == .standardDOS || bootblock == .keep) ? .amigaDOS : .generic
        let cleanName = volumeName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "XCopyDisk" : cleanName

        let service = ADFService()
        guard let tempURL = service.createNewBlankADF(
            volumeName: finalName,
            fsType: fsFlags,
            bootBlockType: bbType,
            density: targetDensity
        ) else {
            throw XCopyEngineError.formatFailed("ADFlib failed to format blank \(targetDensity.rawValue) image.")
        }
        service.closeADF()
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let dstAccessed = targetURL.startAccessingSecurityScopedResource()
        defer { if dstAccessed { targetURL.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: tempURL)
        try data.write(to: targetURL, options: .atomic)

        let report = XCopyAnalyzer.analyzeDisk(data: data, url: targetURL)
        return (data, report)
    }

    private static func computeFSFlags(
        option: XCopyFilesystemOption,
        sourceFlags: UInt8,
        intl: Bool,
        dirCache: Bool
    ) -> UInt8 {
        if option == .same {
            return sourceFlags & 0x07
        }
        var flags: UInt8 = (option == .ffs) ? FS_TYPE_FFS_SWIFT : FS_TYPE_OFS_SWIFT
        if dirCache {
            flags |= FS_TYPE_INTL_SWIFT | FS_TYPE_DIRCACHE_SWIFT
        } else if intl {
            flags |= FS_TYPE_INTL_SWIFT
        }
        return flags
    }

    private static func captureTree(from service: ADFService) -> [XCopyCapturedItem] {
        ADFLibSync.withLock {
            guard let vol = service.volumeBox.volume else { return [] }
            var items: [XCopyCapturedItem] = []
            var visitedDirs = Set<Int>()

            func walk(path: [String]) {
                guard ADFService.navigateToPathLocked(vol: vol, path: path) else { return }
                let dirSector = Int(vol.pointee.curDirPtr)
                guard visitedDirs.insert(dirSector).inserted else { return }
                let entries = ADFService.listDirectoryLocked(vol: vol, path: path)
                for entry in entries {
                    if entry.type == .directory {
                        items.append(XCopyCapturedItem(
                            path: path,
                            name: entry.name,
                            isDirectory: true,
                            data: nil,
                            protectionBits: entry.protectionBits,
                            comment: entry.comment
                        ))
                        walk(path: path + [entry.name])
                    } else if entry.type == .file {
                        let data = ADFService.readFileContentLocked(vol: vol, path: path, entry: entry) ?? Data()
                        items.append(XCopyCapturedItem(
                            path: path,
                            name: entry.name,
                            isDirectory: false,
                            data: data,
                            protectionBits: entry.protectionBits,
                            comment: entry.comment
                        ))
                    }
                }
            }

            walk(path: [])
            return items
        }
    }

    private static func fmt(_ cyl: Int) -> String {
        String(format: "%02d", cyl)
    }
}
