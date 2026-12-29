//
//  ADFService+FileOperations.swift
//  ADFinder
//
//  Created by Mario Esposito on 7/25/25.
//

import Foundation

extension ADFService {

    internal nonisolated static func navigateToPathLocked(vol: UnsafeMutablePointer<AdfVolume>, path: [String]) -> Bool {
        if adfToRootDir(vol) != ADF_RC_OK {
            return false
        }
        for dirName in path {
            let ok = dirName.withCString { cDirName -> Bool in
                adfChangeDir(vol, cDirName) == ADF_RC_OK
            }
            if !ok {
                adfToRootDir(vol)
                return false
            }
        }
        return true
    }

    internal func navigateToInternalPath() -> Bool {
        let pathSnapshot = currentPath
        return ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return false }
            return Self.navigateToPathLocked(vol: vol, path: pathSnapshot)
        }
    }

    internal nonisolated static func listDirectoryLocked(vol: UnsafeMutablePointer<AdfVolume>, path: [String]) -> [AmigaEntry] {
        guard navigateToPathLocked(vol: vol, path: path) else { return [] }

        let dirSector = vol.pointee.curDirPtr
        var entries: [AmigaEntry] = []

        let adfListHead: UnsafeMutablePointer<AdfList>? = adfGetDirEnt(vol, dirSector)
        var currentAdfListNode = adfListHead
        while let currentNodePtr = currentAdfListNode {
            let currentNode = currentNodePtr.pointee
            if let entryDataVoidPtr = currentNode.content {
                let adfEntryOpaquePtr = entryDataVoidPtr.assumingMemoryBound(to: AdfEntry.self)

                let entryNamePtr = get_AdfEntry_name_ptr(adfEntryOpaquePtr)
                let name: String = {
                    guard let ptr = entryNamePtr else { return "Invalid Name" }
                    let bytes = UnsafeRawBufferPointer(start: ptr, count: strlen(ptr))
                    return String(bytes: bytes, encoding: .isoLatin1) ?? String(cString: ptr)
                }()

                let entryTypeCInt = get_AdfEntry_type(adfEntryOpaquePtr)
                let type: AmigaEntry.EntryType
                switch entryTypeCInt {
                case ST_FILE_SWIFT: type = .file
                case ST_DIR_SWIFT: type = .directory
                case ST_LFILE_SWIFT, ST_LDIR_SWIFT: type = .link
                default: type = .unknown
                }

                var date: Date? = nil
                let year = Int(get_AdfEntry_year(adfEntryOpaquePtr))
                let month = Int(get_AdfEntry_month(adfEntryOpaquePtr))
                let day = Int(get_AdfEntry_days(adfEntryOpaquePtr))
                let hour = Int(get_AdfEntry_hour(adfEntryOpaquePtr))
                let minute = Int(get_AdfEntry_mins(adfEntryOpaquePtr))
                let second = Int(get_AdfEntry_secs(adfEntryOpaquePtr))

                if year >= 1900 && (1...12).contains(month) && (1...31).contains(day) {
                    var components = DateComponents()
                    components.year = year
                    components.month = month
                    components.day = day
                    components.hour = hour
                    components.minute = minute
                    components.second = second
                    date = Calendar.current.date(from: components)
                }

                var commentStr: String? = nil
                if let commentCStringPtr = get_AdfEntry_comment_ptr(adfEntryOpaquePtr) {
                    let bytes = UnsafeRawBufferPointer(start: commentCStringPtr, count: strlen(commentCStringPtr))
                    commentStr = String(bytes: bytes, encoding: .isoLatin1) ?? String(cString: commentCStringPtr)
                }

                let entrySize = get_AdfEntry_size(adfEntryOpaquePtr)
                let entryAccess = get_AdfEntry_access(adfEntryOpaquePtr)
                let id = Int(get_AdfEntry_header_block(adfEntryOpaquePtr))

                entries.append(AmigaEntry(
                    id: id,
                    name: name,
                    type: type,
                    size: Int(entrySize),
                    date: date ?? Date(),
                    protection: protectionString(from: entryAccess),
                    comment: commentStr ?? "",
                    protectionBits: entryAccess
                ))
            }
            if currentNode.next == nil { break }
            currentAdfListNode = currentNode.next
        }
        if adfListHead != nil { adfFreeDirList(adfListHead) }

        return entries.sorted {
            if $0.type == .directory && $1.type != .directory { return true }
            if $0.type != .directory && $1.type == .directory { return false }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    func listCurrentDirectory() -> [AmigaEntry] {
        let pathSnapshot = currentPath
        return ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return [] }
            return Self.listDirectoryLocked(vol: vol, path: pathSnapshot)
        }
    }

    func navigateToDirectory(_ name: String) -> Bool {
        guard !name.isEmpty, name != "." else { return false }

        if name == ".." {
            if currentPath.isEmpty { return false }
            let previous = currentPath
            currentPath.removeLast()
            if !navigateToInternalPath() {
                currentPath = previous
                log("ADFService: Failed to navigate up to parent directory.")
                return false
            }
            return true
        } else {
            currentPath.append(name)
            if !navigateToInternalPath() {
                log("ADFService: Failed to navigate into '\(name)'.")
                currentPath.removeLast()
                return false
            }
            return true
        }
    }

    func goUpDirectory() -> Bool {
        if currentPath.isEmpty { return false }
        let previous = currentPath
        currentPath.removeLast()
        if !navigateToInternalPath() {
            currentPath = previous
            return false
        }
        return true
    }

    func navigateToPath(_ path: [String]) -> Bool {
        let previous = currentPath
        currentPath = path
        if !navigateToInternalPath() {
            currentPath = previous
            _ = navigateToInternalPath()
            return false
        }
        return true
    }

    func searchEntriesAsync(query: String) async -> [SearchMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let needle = trimmed.lowercased()
        let box = volumeBox
        let restorePath = currentPath

        return await ADFLibSync.runOffMain {
            ADFLibSync.withLock {
                guard let vol = box.volume else { return [] }
                defer { _ = Self.navigateToPathLocked(vol: vol, path: restorePath) }

                var results: [SearchMatch] = []
                var visitedSectors = Set<Int>()

                func walk(path: [String]) {
                    guard Self.navigateToPathLocked(vol: vol, path: path) else { return }
                    let dirSector = Int(vol.pointee.curDirPtr)
                    guard visitedSectors.insert(dirSector).inserted else { return }

                    let entries = Self.listDirectoryLocked(vol: vol, path: path)
                    for entry in entries {
                        let fullPath = (path + [entry.name]).joined(separator: "/")
                        if entry.name.lowercased().contains(needle) || entry.comment.lowercased().contains(needle) {
                            results.append(SearchMatch(
                                id: "\(entry.id)-\(fullPath)",
                                entry: entry,
                                directoryPath: path,
                                fullPath: fullPath
                            ))
                        }
                        if entry.type == .directory {
                            walk(path: path + [entry.name])
                        }
                    }
                }

                walk(path: [])
                return results
            }
        }
    }

    internal nonisolated static func readFileContentLocked(
        vol: UnsafeMutablePointer<AdfVolume>,
        path: [String],
        entry: AmigaEntry,
        shouldCancel: (() -> Bool)? = nil
    ) -> Data? {
        guard entry.type == .file else { return nil }
        guard navigateToPathLocked(vol: vol, path: path) else { return nil }

        var fileData = Data()
        if entry.size > 0 {
            fileData.reserveCapacity(entry.size)
        }
        let bufferSize: UInt32 = 4096
        var buffer = [UInt8](repeating: 0, count: Int(bufferSize))

        let adfFilePtr = entry.name.withCString { cFileName -> UnsafeMutablePointer<AdfFile>? in
            adfFileOpen(vol, cFileName, AdfFileMode(rawValue: UInt32(ADF_FILE_MODE_READ_SWIFT)))
        }
        guard let adfFilePtr else { return nil }
        defer { adfFileClose(adfFilePtr) }

        while true {
            if shouldCancel?() == true {
                return nil
            }
            let bytesRead = adfFileRead(adfFilePtr, bufferSize, &buffer)
            if bytesRead == 0 {
                break
            }
            fileData.append(buffer, count: Int(bytesRead))
        }
        return fileData
    }

    func readFileContent(entry: AmigaEntry) -> Data? {
        let pathSnapshot = currentPath
        return ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return nil }
            return Self.readFileContentLocked(vol: vol, path: pathSnapshot, entry: entry)
        }
    }

    func readFileContentAsync(entry: AmigaEntry) async -> Data? {
        let box = volumeBox
        let pathSnapshot = currentPath
        return await ADFLibSync.runOffMain {
            ADFLibSync.withLock {
                guard let vol = box.volume else { return nil }
                return Self.readFileContentLocked(vol: vol, path: pathSnapshot, entry: entry) {
                    Task.isCancelled
                }
            }
        }
    }

    private nonisolated static func validateAmigaEntryName(_ name: String) -> String? {
        guard !name.isEmpty else { return "Entry name cannot be empty." }
        if name.contains("/") || name.contains(":") || name.contains("\0") {
            return "Entry name cannot contain '/' or ':'."
        }
        guard let latin1 = name.data(using: .isoLatin1) else {
            return "Entry name contains characters not representable in ISO-Latin-1 (AmigaOS)."
        }
        if latin1.count > Int(MAX_NAME_LEN_SWIFT) {
            return "Entry name '\(name)' exceeds AmigaOS's \(MAX_NAME_LEN_SWIFT)-character limit."
        }
        return nil
    }

    private nonisolated static func writeBufferLocked(
        vol: UnsafeMutablePointer<AdfVolume>,
        amigaPath: String,
        data: Data
    ) -> ADF_RETCODE {
        guard UInt64(data.count) <= UInt64(UInt32.max) else {
            return ADF_RC_ERROR
        }
        let count = UInt32(data.count)
        return data.withUnsafeBytes { (bufferPtr: UnsafeRawBufferPointer) -> ADF_RETCODE in
            let unsafePointer = bufferPtr.baseAddress?.assumingMemoryBound(to: UInt8.self)
            return amigaPath.withCString { cAmigaPath in
                add_file_to_adf_c(vol, cAmigaPath, unsafePointer, count)
            }
        }
    }

    private nonisolated static func restoreMetadataLocked(
        vol: UnsafeMutablePointer<AdfVolume>,
        parentSector: ADF_SECTNUM,
        name: String,
        protectionBits: UInt32,
        comment: String
    ) {
        _ = name.withCString { cName in
            adfSetEntryAccess(vol, parentSector, cName, Int32(bitPattern: protectionBits))
        }
        if !comment.isEmpty {
            _ = name.withCString { cName in
                comment.withCString { cComment in
                    adfSetEntryComment(vol, parentSector, cName, cComment)
                }
            }
        }
    }

    /// Safely writes (or atomically-with-rollback overwrites) a file in `path`.
    /// Validates inputs and reads/backs up the original file *before* deleting anything.
    private nonisolated static func writeOrOverwriteFileLocked(
        vol: UnsafeMutablePointer<AdfVolume>,
        path: [String],
        amigaPath: String,
        newData: Data,
        existingEntry: AmigaEntry?,
        preserveExistingMetadata: Bool
    ) -> String? {
        guard !vol.pointee.readOnly else {
            return "This disk image is mounted read-only."
        }
        if let nameError = validateAmigaEntryName(amigaPath) {
            return nameError
        }
        guard UInt64(newData.count) <= UInt64(UInt32.max) else {
            return "File '\(amigaPath)' exceeds the maximum supported size (4 GB)."
        }
        guard navigateToPathLocked(vol: vol, path: path) else {
            return "Failed to navigate to current ADF directory."
        }

        // Back up original file bytes + metadata before deleting so failed writes can roll back.
        var backupData: Data?
        var originalProtection: UInt32?
        var originalComment: String?

        if let existing = existingEntry {
            if existing.type == .directory {
                return "An entry named '\(amigaPath)' already exists and it is a directory. Cannot overwrite."
            }
            backupData = readFileContentLocked(vol: vol, path: path, entry: existing)
            originalProtection = existing.protectionBits
            originalComment = existing.comment

            // Estimate required data blocks vs available blocks before mutating the volume.
            let datablockSize = max(1, Int(vol.pointee.datablockSize))
            let newBlocks = (newData.count + datablockSize - 1) / datablockSize + 1
            let oldBlocks = (existing.size + datablockSize - 1) / datablockSize + 1
            let freeBlocks = Int(adfCountFreeBlocks(vol))
            if newBlocks > freeBlocks + oldBlocks {
                return "Not enough free space on disk to write '\(amigaPath)'."
            }

            guard navigateToPathLocked(vol: vol, path: path) else {
                return "Failed to navigate to current ADF directory."
            }
            let parentSector = vol.pointee.curDirPtr
            let removed = existing.name.withCString { cName in
                remove_entry_safe_c(vol, parentSector, cName).rawValue == ADF_RC_OK_SWIFT
            }
            if !removed {
                return "Could not remove existing file '\(existing.name)' before overwriting."
            }
        } else {
            let datablockSize = max(1, Int(vol.pointee.datablockSize))
            let requiredBlocks = (newData.count + datablockSize - 1) / datablockSize + 1
            let freeBlocks = Int(adfCountFreeBlocks(vol))
            if requiredBlocks > freeBlocks {
                return "Not enough free space on disk to add '\(amigaPath)'."
            }
        }

        guard navigateToPathLocked(vol: vol, path: path) else {
            return "Failed to navigate to current ADF directory."
        }
        let parentSector = vol.pointee.curDirPtr
        let writeRC = writeBufferLocked(vol: vol, amigaPath: amigaPath, data: newData)
        if writeRC.rawValue == ADF_RC_OK_SWIFT {
            if preserveExistingMetadata, let prot = originalProtection {
                restoreMetadataLocked(
                    vol: vol,
                    parentSector: parentSector,
                    name: amigaPath,
                    protectionBits: prot,
                    comment: originalComment ?? ""
                )
            }
            return nil
        }

        // Write failed: remove any partial file and roll back the original file if we had one.
        _ = amigaPath.withCString { cName in
            remove_entry_safe_c(vol, parentSector, cName)
        }
        if let existing = existingEntry, let backupData {
            let restoreRC = writeBufferLocked(vol: vol, amigaPath: existing.name, data: backupData)
            if restoreRC.rawValue == ADF_RC_OK_SWIFT, let prot = originalProtection {
                restoreMetadataLocked(
                    vol: vol,
                    parentSector: parentSector,
                    name: existing.name,
                    protectionBits: prot,
                    comment: originalComment ?? ""
                )
            }
        }
        return "ADFlib failed to write '\(amigaPath)'. The disk may be full."
    }

    func writeTextFile(entry: AmigaEntry, content: String) -> String? {
        guard entry.type == .file else { return "Invalid entry." }

        if (entry.protectionBits & ACCMASK_W_SWIFT) != 0 {
            let errorMessage = "File '\(entry.name)' is (Amiga) write-protected. Cannot save changes."
            log("ADFService: \(errorMessage)")
            return errorMessage
        }

        // Encode BEFORE touching the volume so invalid characters never delete the existing file.
        let processedContent = content
            .replacingOccurrences(of: "“", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "…", with: "...")
            .replacingOccurrences(of: "—", with: "--")
            .replacingOccurrences(of: "\r\n", with: "\n")

        guard let data = processedContent.data(using: .isoLatin1) else {
            return "Failed to encode text to ISO-Latin-1 (Amiga) format. Remove unsupported characters and try again."
        }

        let pathSnapshot = currentPath
        let error: String? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return "Volume not mounted." }
            return Self.writeOrOverwriteFileLocked(
                vol: vol,
                path: pathSnapshot,
                amigaPath: entry.name,
                newData: data,
                existingEntry: entry,
                preserveExistingMetadata: true
            )
        }

        if let error {
            log("ADFService: writeTextFile failed for '\(entry.name)': \(error)")
            return error
        }
        log("ADFService: Successfully wrote to '\(entry.name)'.")
        populateDiskInfo()
        return nil
    }

    func writeFileData(entry: AmigaEntry, path: [String], data: Data) -> String? {
        guard entry.type == .file else { return "Invalid entry." }

        if (entry.protectionBits & ACCMASK_W_SWIFT) != 0 {
            let errorMessage = "File '\(entry.name)' is (Amiga) write-protected. Cannot save changes."
            log("ADFService: \(errorMessage)")
            return errorMessage
        }

        let error: String? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return "Volume not mounted." }
            return Self.writeOrOverwriteFileLocked(
                vol: vol,
                path: path,
                amigaPath: entry.name,
                newData: data,
                existingEntry: entry,
                preserveExistingMetadata: true
            )
        }

        if let error {
            log("ADFService: writeFileData failed for '\(entry.name)': \(error)")
            return error
        }
        log("ADFService: Successfully wrote \(data.count) bytes to '\(entry.name)'.")
        populateDiskInfo()
        return nil
    }

    func addFile(from url: URL) -> String? {
        let pathSnapshot = currentPath
        let error = Self.addFileLockedOnCurrentThread(box: volumeBox, path: pathSnapshot, from: url)
        if let error {
            log("ADFService: addFile failed for '\(url.lastPathComponent)': \(error)")
            return error
        }
        log("ADFService: Successfully added '\(url.lastPathComponent)'.")
        populateDiskInfo()
        return nil
    }

    private nonisolated static func addFileLockedOnCurrentThread(
        box: ADFVolumeBox,
        path: [String],
        from url: URL
    ) -> String? {
        let amigaPath = url.lastPathComponent
        if let nameError = validateAmigaEntryName(amigaPath) {
            return nameError
        }

        // Read source file BEFORE acquiring lock or touching existing ADF entry.
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return "Could not read data from local file '\(amigaPath)': \(error.localizedDescription)"
        }

        return ADFLibSync.withLock {
            guard let vol = box.volume else { return "Volume not mounted." }
            let existingEntry = listDirectoryLocked(vol: vol, path: path)
                .first { $0.name.lowercased() == amigaPath.lowercased() }
            return writeOrOverwriteFileLocked(
                vol: vol,
                path: path,
                amigaPath: amigaPath,
                newData: data,
                existingEntry: existingEntry,
                preserveExistingMetadata: false
            )
        }
    }

    func importItem(from url: URL) -> String? {
        let pathSnapshot = currentPath
        let error = Self.importItemImpl(box: volumeBox, basePath: pathSnapshot, from: url)
        populateDiskInfo()
        return error
    }

    func importItemsAsync(from urls: [URL]) async -> [String] {
        let box = volumeBox
        let pathSnapshot = currentPath
        let errors = await ADFLibSync.runOffMain {
            var collected: [String] = []
            for url in urls {
                if let error = Self.importItemImpl(box: box, basePath: pathSnapshot, from: url) {
                    collected.append(error)
                }
            }
            return collected
        }
        populateDiskInfo()
        return errors
    }

    private nonisolated static func importItemImpl(
        box: ADFVolumeBox,
        basePath: [String],
        from url: URL
    ) -> String? {
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return "Source item does not exist at \(url.path)."
        }

        if isDirectory.boolValue {
            return _recursiveImportDirectory(box: box, basePath: basePath, from: url)
        } else {
            return addFileLockedOnCurrentThread(box: box, path: basePath, from: url)
        }
    }

    private nonisolated static func _recursiveImportDirectory(
        box: ADFVolumeBox,
        basePath: [String],
        from sourceURL: URL
    ) -> String? {
        let dirName = sourceURL.lastPathComponent
        let createError: String? = ADFLibSync.withLock {
            guard let vol = box.volume else { return "Volume not mounted." }
            return createDirectoryLocked(vol: vol, path: basePath, name: dirName, force: true)
        }
        if let createError {
            return "Failed to create directory '\(dirName)': \(createError)"
        }

        let childPath = basePath + [dirName]
        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(
                at: sourceURL,
                includingPropertiesForKeys: nil,
                options: .skipsHiddenFiles
            )
        } catch {
            return "Could not read contents of '\(dirName)': \(error.localizedDescription)"
        }

        var errors: [String] = []
        for itemURL in contents {
            if let error = importItemImpl(box: box, basePath: childPath, from: itemURL) {
                errors.append(error)
            }
        }

        return errors.isEmpty ? nil : "Errors occurred while importing '\(dirName)':\n" + errors.joined(separator: "\n")
    }

    private nonisolated static func createDirectoryLocked(
        vol: UnsafeMutablePointer<AdfVolume>,
        path: [String],
        name: String,
        force: Bool
    ) -> String? {
        guard !vol.pointee.readOnly else {
            return "This disk image is mounted read-only."
        }
        if let nameError = validateAmigaEntryName(name) {
            return nameError
        }
        guard navigateToPathLocked(vol: vol, path: path) else {
            return "Cannot create directory, failed to navigate to current path."
        }

        let parentSector = vol.pointee.curDirPtr
        let isRootDirectory = (parentSector == vol.pointee.rootBlock)

        // Root blocks have no `access` field (offset 0x140 is `bmPages[1]`), so only inspect
        // parent write-protection on non-root directory blocks.
        if !force && !isRootDirectory {
            var parentBlock = AdfEntryBlock()
            if adfReadEntryBlock(vol, parentSector, &parentBlock).rawValue != ADF_RC_OK_SWIFT {
                return "Could not read parent directory information to check permissions."
            }
            if parentBlock.secType != ST_ROOT_SWIFT,
               (UInt32(bitPattern: parentBlock.access) & ACCMASK_W_SWIFT) != 0 {
                return "Parent directory is write-protected. (Use 'Force Operations' to override)."
            }
        }

        let success = name.withCString { cName -> Bool in
            adfCreateDir(vol, parentSector, cName).rawValue == ADF_RC_OK_SWIFT
        }
        return success ? nil : "ADFLib failed to create the directory."
    }

    func createDirectory(name: String, force: Bool) -> String? {
        let pathSnapshot = currentPath
        let error: String? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else {
                return "Cannot create directory, volume is nil."
            }
            return Self.createDirectoryLocked(vol: vol, path: pathSnapshot, name: name, force: force)
        }

        if let error {
            log("ADFService: createDirectory failed: \(error)")
            return error
        }
        populateDiskInfo()
        return nil
    }

    func deleteEntryRecursively(entry: AmigaEntry, force: Bool) -> String? {
        let pathSnapshot = currentPath
        let result: String? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return "Volume not mounted." }
            guard !vol.pointee.readOnly else { return "This disk image is mounted read-only." }
            defer { _ = Self.navigateToPathLocked(vol: vol, path: pathSnapshot) }
            return Self._deleteRecursivelyLocked(vol: vol, path: pathSnapshot, entryToDelete: entry, force: force)
        }
        if result == nil {
            populateDiskInfo()
        }
        return result
    }

    private nonisolated static func _deleteRecursivelyLocked(
        vol: UnsafeMutablePointer<AdfVolume>,
        path: [String],
        entryToDelete: AmigaEntry,
        force: Bool
    ) -> String? {
        if !force && (entryToDelete.protectionBits & ACCMASK_D_SWIFT) != 0 {
            return "Entry '\(entryToDelete.name)' is delete-protected."
        }

        if entryToDelete.type == .directory {
            let childPath = path + [entryToDelete.name]
            guard navigateToPathLocked(vol: vol, path: childPath) else {
                return "Failed to navigate into directory '\(entryToDelete.name)' to empty it."
            }
            let children = listDirectoryLocked(vol: vol, path: childPath)
            for child in children {
                if let error = _deleteRecursivelyLocked(vol: vol, path: childPath, entryToDelete: child, force: force) {
                    return error
                }
            }
        }

        guard navigateToPathLocked(vol: vol, path: path) else {
            return "Failed to navigate to parent directory of '\(entryToDelete.name)'."
        }
        let parentSector = vol.pointee.curDirPtr
        let success = entryToDelete.name.withCString { cName -> Bool in
            remove_entry_safe_c(vol, parentSector, cName).rawValue == ADF_RC_OK_SWIFT
        }
        return success ? nil : "ADFLib failed to delete '\(entryToDelete.name)'."
    }

    func moveEntry(entryNameToMove: String, toDestinationDirName: String) -> String? {
        let pathSnapshot = currentPath
        let error: String? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return "Volume not mounted." }
            guard !vol.pointee.readOnly else { return "This disk image is mounted read-only." }
            guard Self.navigateToPathLocked(vol: vol, path: pathSnapshot) else {
                return "Failed to navigate to current directory."
            }

            let parentSector = vol.pointee.curDirPtr
            let destDirSector = toDestinationDirName.withCString { cDestName in
                adfGetEntryBlockNum(vol, parentSector, cDestName)
            }
            if destDirSector <= 0 {
                return "Destination directory '\(toDestinationDirName)' not found."
            }

            var destBlock = AdfEntryBlock()
            guard adfReadEntryBlock(vol, destDirSector, &destBlock) == ADF_RC_OK,
                  destBlock.secType == ST_DIR_SWIFT else {
                return "'\(toDestinationDirName)' is not a directory."
            }

            let success = entryNameToMove.withCString { cEntryNameToMove -> Bool in
                adfRenameEntry(vol, parentSector, cEntryNameToMove, destDirSector, cEntryNameToMove).rawValue == ADF_RC_OK_SWIFT
            }
            return success ? nil : "ADFLib failed to move the entry. An entry with the same name may already exist in the destination."
        }

        if let error {
            log("ADFService: moveEntry failed: \(error)")
            return error
        }
        log("ADFService: Moved '\(entryNameToMove)' to '\(toDestinationDirName)'.")
        populateDiskInfo()
        return nil
    }

    func moveEntryToParent(entryNameToMove: String) -> String? {
        if currentPath.isEmpty {
            return "Cannot move item up from the root directory."
        }
        let pathSnapshot = currentPath
        let error: String? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return "Volume not mounted." }
            guard !vol.pointee.readOnly else { return "This disk image is mounted read-only." }
            guard Self.navigateToPathLocked(vol: vol, path: pathSnapshot) else {
                return "Failed to navigate to current directory."
            }
            defer { _ = Self.navigateToPathLocked(vol: vol, path: pathSnapshot) }

            let sourceDirSector = vol.pointee.curDirPtr
            guard adfParentDir(vol) == ADF_RC_OK else {
                return "Could not navigate to parent directory to perform move."
            }
            let destDirSector = vol.pointee.curDirPtr

            let success = entryNameToMove.withCString { cEntryName -> Bool in
                adfRenameEntry(vol, sourceDirSector, cEntryName, destDirSector, cEntryName).rawValue == ADF_RC_OK_SWIFT
            }
            return success ? nil : "ADFLib failed to move the entry up."
        }

        if let error {
            log("ADFService: moveEntryToParent failed: \(error)")
            return error
        }
        log("ADFService: Moved '\(entryNameToMove)' up to parent directory.")
        populateDiskInfo()
        return nil
    }

    func moveEntry(entryNameToMove: String, toAncestorPath targetPath: [String]) -> String? {
        if targetPath == currentPath {
            return nil
        }
        let pathSnapshot = currentPath
        let error: String? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return "Volume not mounted." }
            guard !vol.pointee.readOnly else { return "This disk image is mounted read-only." }
            defer { _ = Self.navigateToPathLocked(vol: vol, path: pathSnapshot) }

            guard Self.navigateToPathLocked(vol: vol, path: targetPath) else {
                return "Failed to navigate to destination directory."
            }
            let destDirSector = vol.pointee.curDirPtr

            guard Self.navigateToPathLocked(vol: vol, path: pathSnapshot) else {
                return "Failed to navigate to source directory."
            }
            let sourceDirSector = vol.pointee.curDirPtr
            if sourceDirSector == destDirSector { return nil }

            let success = entryNameToMove.withCString { cEntryName -> Bool in
                adfRenameEntry(vol, sourceDirSector, cEntryName, destDirSector, cEntryName).rawValue == ADF_RC_OK_SWIFT
            }
            return success ? nil : "ADFLib failed to move '\(entryNameToMove)'."
        }

        if let error {
            log("ADFService: moveEntry(toAncestorPath:) failed: \(error)")
            return error
        }
        populateDiskInfo()
        return nil
    }

    func createEmptyFile(name: String) -> (AmigaEntry?, String?) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let nameError = Self.validateAmigaEntryName(trimmed) {
            return (nil, nameError)
        }
        let pathSnapshot = currentPath
        let outcome: (entry: AmigaEntry?, error: String?) = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return (nil, "Volume not mounted.") }
            guard !vol.pointee.readOnly else { return (nil, "This disk image is mounted read-only.") }

            let existing = Self.listDirectoryLocked(vol: vol, path: pathSnapshot)
                .first { $0.name.lowercased() == trimmed.lowercased() }
            if existing != nil {
                return (nil, "An entry named '\(trimmed)' already exists.")
            }

            if let err = Self.writeOrOverwriteFileLocked(
                vol: vol,
                path: pathSnapshot,
                amigaPath: trimmed,
                newData: Data(),
                existingEntry: nil,
                preserveExistingMetadata: false
            ) {
                return (nil, err)
            }

            let created = Self.listDirectoryLocked(vol: vol, path: pathSnapshot)
                .first { $0.name.lowercased() == trimmed.lowercased() }
            return (created, nil)
        }
        if outcome.error == nil {
            populateDiskInfo()
        }
        return outcome
    }

    func setComment(for entry: AmigaEntry, comment: String) -> String? {
        guard let latin1 = comment.data(using: .isoLatin1) else {
            return "Comment contains characters not representable in ISO-Latin-1 (AmigaOS)."
        }
        if latin1.count > Int(MAX_COMMENT_LEN_SWIFT) {
            return "Comment exceeds AmigaOS's \(MAX_COMMENT_LEN_SWIFT)-byte limit."
        }
        let pathSnapshot = currentPath
        let nullTerminated: [CChar] = latin1.map { CChar(bitPattern: $0) } + [0]
        let error: String? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return "Volume is not open." }
            guard !vol.pointee.readOnly else { return "This disk image is mounted read-only." }
            guard Self.navigateToPathLocked(vol: vol, path: pathSnapshot) else {
                return "Failed to navigate to the entry's directory."
            }
            let parentSector = vol.pointee.curDirPtr
            let rc = entry.name.withCString { cName in
                nullTerminated.withUnsafeBufferPointer { cComment in
                    adfSetEntryComment(vol, parentSector, cName, cComment.baseAddress)
                }
            }
            return rc.rawValue == ADF_RC_OK_SWIFT ? nil : "ADFLib failed to update comment for '\(entry.name)'."
        }
        if let error {
            log("ADFService: setComment failed for '\(entry.name)': \(error)")
            return error
        }
        log("ADFService: Updated comment for '\(entry.name)'.")
        return nil
    }

    func renameEntry(oldName: String, newName: String) -> String? {
        if let nameError = Self.validateAmigaEntryName(newName) {
            return nameError
        }
        let pathSnapshot = currentPath
        let error: String? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return "Volume is not open." }
            guard !vol.pointee.readOnly else { return "This disk image is mounted read-only." }
            guard Self.navigateToPathLocked(vol: vol, path: pathSnapshot) else {
                return "Failed to navigate to current path."
            }

            let parentSector = vol.pointee.curDirPtr
            let success = oldName.withCString { cOldName -> Bool in
                newName.withCString { cNewName -> Bool in
                    adfRenameEntry(vol, parentSector, cOldName, parentSector, cNewName).rawValue == ADF_RC_OK_SWIFT
                }
            }
            return success ? nil : "ADFLib failed to rename the entry. A file with the new name may already exist."
        }

        if let error {
            log("ADFService: renameEntry failed: \(error)")
            return error
        }
        log("ADFService: Renamed '\(oldName)' to '\(newName)'.")
        return nil
    }

    func renameVolume(newName: String) -> String? {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Volume name cannot be empty."
        }
        if trimmed.contains(":") || trimmed.contains("/") || trimmed.contains("\0") {
            return "Volume name cannot contain ':' or '/'."
        }
        guard let latin1Full = trimmed.data(using: .isoLatin1) else {
            return "Volume name contains characters not representable in ISO-Latin-1 (AmigaOS)."
        }

        let maxLen = Int(MAX_NAME_LEN_SWIFT)
        let encodedBytes = Array(latin1Full.prefix(maxLen))
        let nullTerminatedBytes: [CChar] = encodedBytes.map { CChar(bitPattern: $0) } + [0]

        let error: String? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return "Volume not mounted." }
            guard !vol.pointee.readOnly else { return "This disk image is mounted read-only." }

            let rootBlockSector = adfVolCalcRootBlk(vol)
            var rootBlock = AdfRootBlock()
            guard rootBlockSector >= 0,
                  adfReadRootBlock(vol, UInt32(rootBlockSector), &rootBlock) == ADF_RC_OK else {
                return "Failed to read the volume's root block."
            }

            rootBlock.nameLen = UInt8(encodedBytes.count)
            withUnsafeMutableBytes(of: &rootBlock.diskName) { buffer in
                buffer.baseAddress?.initializeMemory(as: UInt8.self, repeating: 0, count: buffer.count)
                let copyCount = min(max(0, buffer.count - 1), encodedBytes.count)
                encodedBytes.withUnsafeBytes { src in
                    if let dstBase = buffer.baseAddress, let srcBase = src.baseAddress, copyCount > 0 {
                        dstBase.copyMemory(from: srcBase, byteCount: copyCount)
                    }
                }
            }

            guard adfWriteRootBlock(vol, UInt32(rootBlockSector), &rootBlock) == ADF_RC_OK else {
                return "Failed to write the updated root block."
            }

            nullTerminatedBytes.withUnsafeBufferPointer { cBuf in
                if let base = cBuf.baseAddress {
                    adf_set_vol_name(vol, base)
                }
            }
            return nil
        }

        if let error { return error }
        populateDiskInfo()
        return nil
    }

    func exportEntry(entry: AmigaEntry, toDirectory destinationURL: URL) -> String? {
        let pathSnapshot = currentPath
        return ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return "Volume not mounted." }
            defer { _ = Self.navigateToPathLocked(vol: vol, path: pathSnapshot) }
            return Self._exportRecursivelyLocked(vol: vol, path: pathSnapshot, entry: entry, toDirectory: destinationURL)
        }
    }

    func exportEntriesAsync(entries: [AmigaEntry], toDirectory destinationURL: URL) async -> [String] {
        let box = volumeBox
        let pathSnapshot = currentPath
        return await ADFLibSync.runOffMain {
            let didStartAccessing = destinationURL.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    destinationURL.stopAccessingSecurityScopedResource()
                }
            }

            var errors: [String] = []
            for entry in entries {
                let error: String? = ADFLibSync.withLock {
                    guard let vol = box.volume else { return "Volume was closed during export." }
                    defer { _ = Self.navigateToPathLocked(vol: vol, path: pathSnapshot) }
                    return Self._exportRecursivelyLocked(vol: vol, path: pathSnapshot, entry: entry, toDirectory: destinationURL)
                }
                if let error {
                    errors.append(error)
                }
            }
            return errors
        }
    }

    private nonisolated static func _exportRecursivelyLocked(
        vol: UnsafeMutablePointer<AdfVolume>,
        path: [String],
        entry: AmigaEntry,
        toDirectory destinationURL: URL
    ) -> String? {
        guard let exportPath = PathSafety.safeChildURL(in: destinationURL, entryName: entry.name) else {
            return "Refused to export '\(entry.name)': invalid or unsafe entry name."
        }

        if entry.type == .file {
            guard let fileData = readFileContentLocked(vol: vol, path: path, entry: entry) else {
                return "Could not read content of file '\(entry.name)' from ADF."
            }
            do {
                try fileData.write(to: exportPath)
            } catch {
                return "Failed to write file '\(entry.name)' to local disk: \(error.localizedDescription)"
            }
        } else if entry.type == .directory {
            do {
                try FileManager.default.createDirectory(at: exportPath, withIntermediateDirectories: true, attributes: nil)
            } catch {
                return "Failed to create local directory for '\(entry.name)': \(error.localizedDescription)"
            }

            let childPath = path + [entry.name]
            guard navigateToPathLocked(vol: vol, path: childPath) else {
                return "Failed to navigate into ADF directory '\(entry.name)'."
            }

            let children = listDirectoryLocked(vol: vol, path: childPath)
            for child in children {
                if let error = _exportRecursivelyLocked(vol: vol, path: childPath, entry: child, toDirectory: exportPath) {
                    return error
                }
            }
        }

        return nil
    }

    nonisolated func exportEntryForDrag(entry: AmigaEntry, pathSnapshot: [String], toDirectory destinationURL: URL) -> URL? {
        ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return nil }
            defer { _ = Self.navigateToPathLocked(vol: vol, path: pathSnapshot) }
            guard let targetURL = PathSafety.safeChildURL(in: destinationURL, entryName: entry.name) else {
                return nil
            }
            let err = Self._exportRecursivelyLocked(vol: vol, path: pathSnapshot, entry: entry, toDirectory: destinationURL)
            return err == nil ? targetURL : nil
        }
    }

    func exportEntireDiskAsync(toDirectory destinationURL: URL) async -> (exportedRoot: URL?, errors: [String]) {
        let box = volumeBox
        let label = volumeLabel
        let originalPath = currentPath
        return await ADFLibSync.runOffMain {
            let didStartAccessing = destinationURL.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    destinationURL.stopAccessingSecurityScopedResource()
                }
            }

            let sanitizedFolderName = label
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: ":", with: "_")
                .replacingOccurrences(of: "\\", with: "_")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let folderName = (sanitizedFolderName.isEmpty || sanitizedFolderName == "N/A") ? "AmigaDisk" : sanitizedFolderName
            guard let exportRoot = PathSafety.sanitizedChildURL(in: destinationURL, fileName: folderName, fallback: "AmigaDisk") else {
                return (nil, ["Invalid export folder name."])
            }
            do {
                try FileManager.default.createDirectory(at: exportRoot, withIntermediateDirectories: true)
            } catch {
                return (nil, ["Failed to create export folder: \(error.localizedDescription)"])
            }

            let errors: [String] = ADFLibSync.withLock {
                guard let vol = box.volume else { return ["Volume was closed during export."] }
                defer { _ = Self.navigateToPathLocked(vol: vol, path: originalPath) }
                let rootEntries = Self.listDirectoryLocked(vol: vol, path: [])
                var collected: [String] = []
                for entry in rootEntries {
                    if let err = Self._exportRecursivelyLocked(vol: vol, path: [], entry: entry, toDirectory: exportRoot) {
                        collected.append(err)
                    }
                }
                return collected
            }
            return (exportRoot, errors)
        }
    }

    func createDiskFromFolderAsync(
        folderURL: URL,
        volumeName: String,
        imageKind: ImageKind,
        density: FloppyDensity,
        sizeMB: Int,
        fsType: UInt8,
        bootBlockType: BootBlockType
    ) async -> (url: URL?, errors: [String]) {
        let trimmedName = volumeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            return (nil, ["Volume name cannot be empty."])
        }

        let ext = (imageKind == .hdf) ? "hdf" : "adf"
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("disk_\(UUID().uuidString).\(ext)")
        let stdBootBlock = self.standardAmigaDOSBootBlock

        let creationResult: (created: Bool, errors: [String]) = await ADFLibSync.runOffMain {
            let didStartAccessing = folderURL.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing {
                    folderURL.stopAccessingSecurityScopedResource()
                }
            }

            let createOK: Bool = ADFLibSync.withLock {
                tempURL.path.withCString { cPath in
                    trimmedName.withCString { cVolName in
                        if imageKind == .hdf {
                            guard sizeMB > 0, let sizeU32 = UInt32(exactly: sizeMB) else { return false }
                            return create_blank_hdf_c(cPath, cVolName, sizeU32, fsType).rawValue == ADF_RC_OK_SWIFT
                        } else {
                            return create_blank_adf_ex_c(cPath, cVolName, fsType, density == .hd).rawValue == ADF_RC_OK_SWIFT
                        }
                    }
                }
            }
            guard createOK else {
                return (false, ["Failed to create blank disk image."])
            }

            let tempBox = ADFVolumeBox()
            let mounted: Bool = ADFLibSync.withLock {
                let mode = AdfAccessMode(rawValue: ACCESS_MODE_READWRITE_SWIFT)
                guard let dev = adfDevOpenWithDriver("dump", tempURL.path, mode) else { return false }
                guard adfDevMount(dev) == ADF_RC_OK else { adfDevClose(dev); return false }
                guard let vol = adfVolMount(dev, 0, mode) else { adfDevUnMount(dev); adfDevClose(dev); return false }
                tempBox.device = dev
                tempBox.volume = vol

                if imageKind == .adf && bootBlockType == .amigaDOS {
                    _ = stdBootBlock.withUnsafeBytes { ptr in
                        install_bootblock_c(vol, ptr.baseAddress?.assumingMemoryBound(to: UInt8.self))
                    }
                }
                return true
            }
            guard mounted else {
                try? FileManager.default.removeItem(at: tempURL)
                return (false, ["Failed to mount newly created disk image."])
            }

            let contents: [URL]
            do {
                contents = try FileManager.default.contentsOfDirectory(
                    at: folderURL,
                    includingPropertiesForKeys: nil,
                    options: .skipsHiddenFiles
                )
            } catch {
                ADFLibSync.withLock { tempBox.closeLocked() }
                try? FileManager.default.removeItem(at: tempURL)
                return (false, ["Failed to read folder contents: \(error.localizedDescription)"])
            }

            var importErrors: [String] = []
            for itemURL in contents {
                if let err = Self.importItemImpl(box: tempBox, basePath: [], from: itemURL) {
                    importErrors.append(err)
                }
            }

            ADFLibSync.withLock { tempBox.closeLocked() }
            return (true, importErrors)
        }

        guard creationResult.created else {
            return (nil, creationResult.errors)
        }

        if openADF(url: tempURL) {
            return (tempURL, creationResult.errors)
        } else {
            try? FileManager.default.removeItem(at: tempURL)
            return (nil, creationResult.errors + ["Failed to open newly created disk image."])
        }
    }

    func createNewBlankADF(volumeName: String, fsType: UInt8, bootBlockType: BootBlockType, density: FloppyDensity = .dd) -> URL? {
        closeADF()

        let tempDir = FileManager.default.temporaryDirectory
        let fileName = "blank_\(UUID().uuidString).adf"
        let tempURL = tempDir.appendingPathComponent(fileName)
        let tempPath = tempURL.path

        log("ADFService: Creating new blank \(density.rawValue) ADF at: \(tempPath) with FS Type: \(fsType)")

        let success = ADFLibSync.withLock {
            tempPath.withCString { cPath in
                volumeName.withCString { cVolName in
                    create_blank_adf_ex_c(cPath, cVolName, fsType, density == .hd).rawValue == ADF_RC_OK_SWIFT
                }
            }
        }

        guard success else {
            log("ADFService: create_blank_adf_c helper failed.")
            return nil
        }

        if openADF(url: tempURL) {
            log("ADFService: Successfully created blank ADF. Now checking for boot block installation.")

            var installError: String? = nil
            switch bootBlockType {
            case .generic:
                log("ADFService: Generic boot block selected. No installation needed.")
            case .amigaDOS:
                log("ADFService: Installing standard AmigaDOS boot block.")
                installError = installBootBlock(data: standardAmigaDOSBootBlock)
            }

            if let error = installError {
                log("ADFService: Boot block installation failed: \(error)")
                closeADF()
                try? FileManager.default.removeItem(at: tempURL)
                return nil
            }

            log("ADFService: Successfully created and configured new ADF.")
            return tempURL
        } else {
            log("ADFService: Failed to open the newly created ADF for boot block installation.")
            try? FileManager.default.removeItem(at: tempURL)
            return nil
        }
    }

    func createNewBlankHDF(volumeName: String, sizeMB: Int, fsType: UInt8) -> URL? {
        guard sizeMB > 0, let sizeU32 = UInt32(exactly: sizeMB) else {
            log("ADFService: Invalid HDF size: \(sizeMB) MB.")
            return nil
        }
        closeADF()

        let tempDir = FileManager.default.temporaryDirectory
        let fileName = "blank_\(UUID().uuidString).hdf"
        let tempURL = tempDir.appendingPathComponent(fileName)
        let tempPath = tempURL.path

        log("ADFService: Creating new blank HDF at: \(tempPath) with Size: \(sizeMB)MB, FS Type: \(fsType)")

        let success = ADFLibSync.withLock {
            tempPath.withCString { cPath in
                volumeName.withCString { cVolName in
                    create_blank_hdf_c(cPath, cVolName, sizeU32, fsType).rawValue == ADF_RC_OK_SWIFT
                }
            }
        }

        guard success else {
            log("ADFService: create_blank_hdf_c helper failed.")
            return nil
        }

        if openADF(url: tempURL) {
            log("ADFService: Successfully created and opened new HDF.")
            return tempURL
        } else {
            log("ADFService: Failed to open the newly created HDF.")
            try? FileManager.default.removeItem(at: tempURL)
            return nil
        }
    }

    private func installBootBlock(data: Data) -> String? {
        guard data.count == MemoryLayout<AdfBootBlock>.size else {
            return "Boot block must be exactly \(MemoryLayout<AdfBootBlock>.size) bytes."
        }

        let result: ADF_RETCODE = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return ADF_RC_NULLPTR }
            return data.withUnsafeBytes { (bufferPtr: UnsafeRawBufferPointer) -> ADF_RETCODE in
                let unsafePointer = bufferPtr.baseAddress?.assumingMemoryBound(to: UInt8.self)
                return install_bootblock_c(vol, unsafePointer)
            }
        }

        if result.rawValue == ADF_RC_OK_SWIFT {
            log("ADFService: Boot block installed successfully.")
            populateDiskInfo()
            return nil
        } else {
            let errorMsg = "ADFlib failed to install the boot block. Check C-Log."
            log("ADFService: \(errorMsg)")
            return errorMsg
        }
    }

    func readRawBootBlock() -> Data? {
        if let ndosBB = ndosRawBootBlock {
            return ndosBB
        }
        return ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return nil }
            var buffer = Data(count: MemoryLayout<AdfBootBlock>.size)
            let rc: ADF_RETCODE = buffer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
                    return ADF_RC_NULLPTR
                }
                return read_raw_bootblock_c(vol, base, raw.count)
            }
            return rc.rawValue == ADF_RC_OK_SWIFT ? buffer : nil
        }
    }

    func installStandardBootBlock() -> String? {
        guard !isReadOnly else { return "This disk image is mounted read-only." }
        guard isFloppyDisk else { return "Bootblock installation is only supported on floppy disk images (ADF)." }
        return installBootBlock(data: standardAmigaDOSBootBlock)
    }

    func installCustomBootBlock(from url: URL) -> String? {
        guard !isReadOnly else { return "This disk image is mounted read-only." }
        guard isFloppyDisk else { return "Bootblock installation is only supported on floppy disk images (ADF)." }
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return "Could not read bootblock file: \(error.localizedDescription)"
        }
        guard data.count == MemoryLayout<AdfBootBlock>.size else {
            return "Bootblock file must be exactly 1,024 bytes (got \(data.count) bytes)."
        }
        return installBootBlock(data: data)
    }

    func dumpBootBlock(to url: URL) -> String? {
        guard let raw = readRawBootBlock() else {
            return "Could not read bootblock from the current volume."
        }
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            try raw.write(to: url, options: .atomic)
            return nil
        } catch {
            return "Failed to save bootblock: \(error.localizedDescription)"
        }
    }

    func setProtectionBits(for entry: AmigaEntry, newBits: UInt32) -> String? {
        let pathSnapshot = currentPath
        let error: String? = ADFLibSync.withLock {
            guard let vol = volumeBox.volume else { return "Volume is not open." }
            guard !vol.pointee.readOnly else { return "This disk image is mounted read-only." }
            guard Self.navigateToPathLocked(vol: vol, path: pathSnapshot) else {
                return "Failed to navigate to the entry's directory."
            }

            let parentSector = vol.pointee.curDirPtr
            let result = entry.name.withCString { cName in
                adfSetEntryAccess(vol, parentSector, cName, Int32(bitPattern: newBits))
            }
            return result.rawValue == ADF_RC_OK_SWIFT ? nil : "ADFLib failed to set permissions for the entry."
        }

        if let error {
            log("ADFService: setProtectionBits failed for '\(entry.name)': \(error)")
            return error
        }
        log("ADFService: Successfully set protection bits for '\(entry.name)'.")
        return nil
    }

    internal nonisolated static func protectionString(from bits: UInt32) -> String {
        var chars: [Character] = ["-", "-", "-", "-"]
        if (bits & ACCMASK_R_SWIFT) == 0 { chars[0] = "r" }
        if (bits & ACCMASK_W_SWIFT) == 0 { chars[1] = "w" }
        if (bits & ACCMASK_E_SWIFT) == 0 { chars[2] = "e" }
        if (bits & ACCMASK_D_SWIFT) == 0 { chars[3] = "d" }
        return String(chars)
    }
}
