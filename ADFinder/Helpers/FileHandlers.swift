//
//  FileHandlers.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/13/25.
//

import SwiftUI
import UniformTypeIdentifiers
import Quartz

extension DetailView {
    // MARK: - Core ADF Operations

    func openWithEmulator() {
        guard let url = selectedFile else {
            showAlert(message: "No file is currently open.")
            return
        }

        if !NSWorkspace.shared.open(url) {
            showAlert(message: "Could not open \(url.lastPathComponent). Make sure you have a default application set for .adf or .hdf files.")
        }
    }

    func triggerQuickLookForSelection() {
        if selectedEntries.count == 1, let entry = selectedEntries.first {
            showQuickLook(for: entry)
        } else {
            showAlert(message: "Please select exactly one file for Quick Look.")
        }
    }

    func showQuickLook(for entry: AmigaEntry) {
        guard entry.type == .file else { return }

        guard let fileData = adfService.readFileContent(entry: entry) else {
            showAlert(message: "Could not read data for \(entry.name).")
            return
        }

        let previewRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ADFinderQuickLook-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: previewRoot, withIntermediateDirectories: true)
        } catch {
            showAlert(message: "Could not prepare temporary directory for Quick Look: \(error.localizedDescription)")
            return
        }

        let previewFileName = QuickLookPreviewNaming.resolvedFilename(for: entry.name, data: fileData)
        guard let tempURL = PathSafety.sanitizedChildURL(in: previewRoot, fileName: previewFileName) else {
            try? FileManager.default.removeItem(at: previewRoot)
            showAlert(message: "Could not create safe temporary filename for Quick Look.")
            return
        }

        do {
            try fileData.write(to: tempURL)
        } catch {
            try? FileManager.default.removeItem(at: previewRoot)
            showAlert(message: "Could not create temporary file for Quick Look: \(error.localizedDescription)")
            return
        }

        if QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible {
            QLPreviewPanel.shared().orderOut(nil)
        }

        self.quickLookHelper.setPreviewItem(url: tempURL, cleanupDirectory: previewRoot)
        QLPreviewPanel.shared().dataSource = self.quickLookHelper
        QLPreviewPanel.shared().delegate = self.quickLookHelper
        QLPreviewPanel.shared().makeKeyAndOrderFront(nil)
    }

    func handleMoveToParent(sourceEntryIDs: Set<AmigaEntry.ID>) {
        var errors: [String] = []
        for id in sourceEntryIDs {
            guard let sourceEntry = currentEntries.first(where: { $0.id == id }) else {
                errors.append("Could not find source item with ID \(id).")
                continue
            }
            if let errorMessage = adfService.moveEntryToParent(entryNameToMove: sourceEntry.name) {
                errors.append("Failed to move \(sourceEntry.name): \(errorMessage)")
            }
        }
        if !errors.isEmpty {
            showAlert(message: errors.joined(separator: "\n"))
        }
        loadDirectoryContents()
    }

    func handleMove(sourceEntryIDs: Set<AmigaEntry.ID>, destinationEntry: AmigaEntry) {
        guard destinationEntry.type == .directory else { return }

        var errors: [String] = []
        for id in sourceEntryIDs {
            guard let sourceEntry = currentEntries.first(where: { $0.id == id }) else {
                errors.append("Could not find source item with ID \(id).")
                continue
            }
            if sourceEntry.id == destinationEntry.id {
                continue
            }
            if let errorMessage = adfService.moveEntry(entryNameToMove: sourceEntry.name, toDestinationDirName: destinationEntry.name) {
                errors.append("Failed to move \(sourceEntry.name): \(errorMessage)")
            }
        }
        if !errors.isEmpty {
            showAlert(message: errors.joined(separator: "\n"))
        }
        loadDirectoryContents()
    }

    func loadDirectoryContents() {
        guard selectedFile != nil, !adfService.isNDOSDisk else {
            currentEntries = []
            selectedEntryIDs = []
            return
        }
        currentEntries = adfService.listCurrentDirectory()
        selectedEntryIDs = []
    }

    func goUpDirectory() {
        if adfService.goUpDirectory() {
            loadDirectoryContents()
        }
    }

    func navigateToPath(_ path: [String]) {
        if adfService.navigateToPath(path) {
            loadDirectoryContents()
        } else {
            showAlert(message: "Could not navigate to selected directory.")
        }
    }

    func handleSearchMatchTap(_ match: SearchMatch) {
        if adfService.navigateToPath(match.directoryPath) {
            searchScope = .folder
            searchText = ""
            searchMatches = []
            currentEntries = adfService.listCurrentDirectory()
            selectedEntryIDs = [match.entry.id]
        } else {
            showAlert(message: "Could not navigate to '\(match.fullPath)'.")
        }
    }

    func handleMoveToAncestor(sourceEntryIDs: Set<AmigaEntry.ID>, targetPath: [String]) {
        var errors: [String] = []
        for id in sourceEntryIDs {
            guard let sourceEntry = currentEntries.first(where: { $0.id == id }) else {
                errors.append("Could not find source item with ID \(id).")
                continue
            }
            if let errorMessage = adfService.moveEntry(entryNameToMove: sourceEntry.name, toAncestorPath: targetPath) {
                errors.append("Failed to move \(sourceEntry.name): \(errorMessage)")
            }
        }
        if !errors.isEmpty {
            showAlert(message: errors.joined(separator: "\n"))
        }
        loadDirectoryContents()
    }

    func makeDragItemProvider(for entry: AmigaEntry) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = entry.name
        let typeIdentifier = (entry.type == .directory ? UTType.folder : UTType.data).identifier
        let service = adfService
        let pathSnapshot = adfService.currentPath

        provider.registerFileRepresentation(
            forTypeIdentifier: typeIdentifier,
            fileOptions: [],
            visibility: .all
        ) { completion in
            ADFLibSync.ioQueue.async {
                let dragDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ADFinderDragExport-\(UUID().uuidString)", isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: dragDir, withIntermediateDirectories: true)
                } catch {
                    completion(nil, false, error)
                    return
                }
                if let exportedURL = service.exportEntryForDrag(entry: entry, pathSnapshot: pathSnapshot, toDirectory: dragDir) {
                    completion(exportedURL, false, nil)
                } else {
                    try? FileManager.default.removeItem(at: dragDir)
                    completion(nil, false, NSError(
                        domain: "ADFinderDragExport",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Could not export '\(entry.name)' for drag-and-drop."]
                    ))
                }
            }
            return nil
        }
        return provider
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        var adfURLsToOpen: [URL] = []
        var itemsToImport: [URL] = []
        var processingErrors: [String] = []
        let group = DispatchGroup()

        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                defer { group.leave() }

                guard let url = url else {
                    if let error = error {
                        DispatchQueue.main.async { processingErrors.append("Failed to process a dropped item: \(error.localizedDescription)") }
                    }
                    return
                }

                // Ignore temporary files originating from our own drag-out exports.
                if url.path.contains("ADFinderDragExport-") {
                    return
                }

                let fileExtension = url.pathExtension.lowercased()
                if ["adf", "hdf"].contains(fileExtension) {
                    DispatchQueue.main.async { adfURLsToOpen.append(url) }
                } else {
                    DispatchQueue.main.async { itemsToImport.append(url) }
                }
            }
        }

        group.notify(queue: .main) {
            for url in adfURLsToOpen {
                self.openWindow(value: url)
            }

            if !itemsToImport.isEmpty {
                guard selectedFile != nil else {
                    self.showAlert(message: "Cannot import files because no disk image is open. Please open an ADF/HDF first.")
                    return
                }

                isLoadingFileContent = true
                loadingTask = Task {
                    let importErrors = await self.adfService.importItemsAsync(from: itemsToImport)
                    self.loadDirectoryContents()
                    self.isLoadingFileContent = false

                    let allErrors = processingErrors + importErrors
                    if !allErrors.isEmpty {
                        self.showAlert(message: "Import completed with errors:\n\n\(allErrors.joined(separator: "\n\n"))")
                    }
                }
            } else if !processingErrors.isEmpty {
                self.showAlert(message: "Could not process all dropped items:\n\(processingErrors.joined(separator: "\n"))")
            }
        }
        return true
    }

    func processDroppedURL(_ url: URL) {
        let resolvedURL = recentFilesService.resolveURL(for: url)
        adfService.log("processDroppedURL: Processing URL: \(resolvedURL.path)")

        if adfService.openADF(url: resolvedURL) {
            recentFilesService.addRecentFile(resolvedURL)
            loadDirectoryContents()
        } else {
            adfService.log("processDroppedURL: Failed to open or mount ADF.")
            showAlert(message: "Failed to open or mount disk image: \"\(url.lastPathComponent)\".")
            selectedFile = nil
        }
    }

    func createNewAdf(volumeName: String, fsType: UInt8, bootBlockType: BootBlockType, density: FloppyDensity = .dd) {
        if let newAdfUrl = adfService.createNewBlankADF(volumeName: volumeName, fsType: fsType, bootBlockType: bootBlockType, density: density) {
            alreadyMountedTempURL = newAdfUrl
            self.selectedFile = newAdfUrl
        } else {
            showAlert(message: "Failed to create a new blank ADF image.")
        }
    }

    func createDiskFromFolder(
        folderURL: URL,
        volumeName: String,
        imageKind: ADFService.ImageKind,
        density: FloppyDensity,
        sizeMB: Int,
        fsType: UInt8,
        bootBlockType: BootBlockType
    ) {
        isLoadingFileContent = true
        loadingTask = Task {
            let (url, errors) = await adfService.createDiskFromFolderAsync(
                folderURL: folderURL,
                volumeName: volumeName,
                imageKind: imageKind,
                density: density,
                sizeMB: sizeMB,
                fsType: fsType,
                bootBlockType: bootBlockType
            )
            isLoadingFileContent = false
            if let url {
                alreadyMountedTempURL = url
                self.selectedFile = url
                if !errors.isEmpty {
                    showAlert(message: "Disk created with some import warnings:\n\n\(errors.joined(separator: "\n"))")
                }
            } else {
                showAlert(message: "Failed to create disk from folder:\n\(errors.joined(separator: "\n"))")
            }
        }
    }

    func createNewTextFile(name: String) {
        let (created, error) = adfService.createEmptyFile(name: name)
        if let error {
            showAlert(message: "Failed to create file \"\(name)\": \(error)")
            return
        }
        loadDirectoryContents()
        if let created {
            selectedEntryIDs = [created.id]
            selectedEntryForTextEdit = created
            textFileContent = ""
            textSaveErrorMessage = nil
            activeSheet = .textEditor(created)
        }
    }

    func presentEditComment(for entry: AmigaEntry) {
        activeSheet = .input(EditCommentDialogConfig.config(for: entry) { newComment in
            if let errorMessage = adfService.setComment(for: entry, comment: newComment) {
                showAlert(message: "Failed to update comment: \(errorMessage)")
            } else {
                loadDirectoryContents()
            }
        })
    }

    func presentSetPermissions(for entry: AmigaEntry) {
        activeSheet = .setPermissions(SetPermissionsDialogConfig(
            entryName: entry.name,
            initialBits: entry.protectionBits,
            action: { newBits in
                if let errorMsg = adfService.setProtectionBits(for: entry, newBits: newBits) {
                    showAlert(message: "Failed to set permissions: \(errorMsg)")
                }
                loadDirectoryContents()
            }
        ))
    }

    func extractEntireDisk() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Choose destination folder for full disk extraction"
        panel.prompt = "Extract Here"

        let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destinationURL = panel.url else { return }
            self.isLoadingFileContent = true
            self.loadingTask = Task {
                let (exportedRoot, errors) = await self.adfService.exportEntireDiskAsync(toDirectory: destinationURL)
                self.isLoadingFileContent = false
                if errors.isEmpty, let exportedRoot {
                    self.showAlert(message: "Disk extracted successfully to:\n\(exportedRoot.path)")
                } else {
                    self.showAlert(message: "Disk extraction completed with errors:\n\(errors.joined(separator: "\n"))")
                }
            }
        }

        if let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: hostWindow, completionHandler: handleResponse)
        } else {
            handleResponse(panel.runModal())
        }
    }

    func createNewHdf(volumeName: String, sizeMB: Int, fsType: UInt8) {
        if let newHdfUrl = adfService.createNewBlankHDF(
            volumeName: volumeName,
            sizeMB: sizeMB,
            fsType: fsType
        ) {
            alreadyMountedTempURL = newHdfUrl
            self.selectedFile = newHdfUrl
        } else {
            showAlert(message: "Failed to create a new blank HDF image.")
        }
    }

    func saveAdf() {
        guard let url = selectedFile else { return }

        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            adfDocumentToSave = ADFDocument(
                data: data,
                volumeName: adfService.volumeLabel,
                imageKind: adfService.currentImageKind
            )
            showingFileExporter = true
        } catch {
            showAlert(message: "Could not read data from the current disk image to save it: \(error.localizedDescription)")
        }
    }

    func handleFileExport(result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            adfService.log("Successfully saved disk image to \(url.path)")
            self.selectedFile = url
        case .failure(let error):
            showAlert(message: "Failed to save file: \(error.localizedDescription)")
        }
    }

    func handleFileImport(result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            isLoadingFileContent = true
            loadingTask = Task {
                let errors = await adfService.importItemsAsync(from: urls)
                loadDirectoryContents()
                isLoadingFileContent = false
                if !errors.isEmpty {
                    showAlert(message: errors.joined(separator: "\n"))
                }
            }
        case .failure(let error):
            showAlert(message: "Failed to import files: \(error.localizedDescription)")
        }
    }

    // MARK: - Entry Actions

    func handleEntryTap(_ entry: AmigaEntry) {
        switch entry.type {
        case .directory:
            if adfService.navigateToDirectory(entry.name) {
                loadDirectoryContents()
            } else {
                showAlert(message: "Could not enter directory: \(entry.name)")
            }
        case .file:
            viewFileContent(entry)
        default:
            showAlert(message: "Cannot open item of type: \(entry.type.rawValue)")
        }
    }

    func viewFileContent(_ entry: AmigaEntry) {
        guard entry.type == .file else { return }
        loadingTask?.cancel()
        isLoadingFileContent = true
        loadingTask = Task {
            let data = await adfService.readFileContentAsync(entry: entry)
            guard !Task.isCancelled else { return }
            self.isLoadingFileContent = false
            if let data {
                self.activeSheet = .hexViewer(fileName: entry.name, data: data)
            } else {
                self.showAlert(message: "Could not read content for file: \(entry.name)")
            }
        }
    }

    func viewTextContent(_ entry: AmigaEntry) {
        guard entry.type == .file else { return }

        loadingTask?.cancel()
        selectedEntryForTextEdit = entry
        textSaveErrorMessage = nil
        isLoadingFileContent = true

        loadingTask = Task {
            guard let data = await adfService.readFileContentAsync(entry: entry) else {
                guard !Task.isCancelled else { return }
                showAlert(message: "Could not read data for \(entry.name).")
                isLoadingFileContent = false
                return
            }

            guard !Task.isCancelled else { return }
            self.textFileContent = String(data: data, encoding: .isoLatin1) ?? ""
            self.isLoadingFileContent = false
            self.activeSheet = .textEditor(entry)
        }
    }

    func saveTextContent() -> Bool {
        guard let entry = selectedEntryForTextEdit else { return false }

        if let errorMessage = adfService.writeTextFile(entry: entry, content: textFileContent) {
            textSaveErrorMessage = "Failed to save file: \(errorMessage)"
            return false
        } else {
            textSaveErrorMessage = nil
            loadDirectoryContents()
            return true
        }
    }

    func createFolder(name: String) {
        guard !name.isEmpty else {
            showAlert(message: "Folder name cannot be empty.")
            return
        }
        if let errorMessage = adfService.createDirectory(name: name, force: false) {
            showAlert(message: "Failed to create folder \"\(name)\": \(errorMessage)")
        } else {
            loadDirectoryContents()
        }
    }

    func deleteEntry(_ entry: AmigaEntry, force: Bool) {
        if let errorMessage = adfService.deleteEntryRecursively(entry: entry, force: force) {
            showAlert(message: "Failed to delete \"\(entry.name)\": \(errorMessage)")
        } else {
            loadDirectoryContents()
        }
    }

    func deleteEntries(_ entries: [AmigaEntry], force: Bool) {
        var errors: [String] = []
        for entry in entries {
            if let errorMessage = adfService.deleteEntryRecursively(entry: entry, force: force) {
                errors.append("Failed to delete \"\(entry.name)\": \(errorMessage)")
            }
        }
        if !errors.isEmpty {
            showAlert(message: errors.joined(separator: "\n"))
        }
        loadDirectoryContents()
    }

    func renameEntry(entry: AmigaEntry, newName: String) {
        guard !newName.isEmpty else {
            showAlert(message: "New name cannot be empty.")
            return
        }
        if let errorMessage = adfService.renameEntry(oldName: entry.name, newName: newName) {
            showAlert(message: "Failed to rename \"\(entry.name)\": \(errorMessage)")
        } else {
            loadDirectoryContents()
        }
    }

    func exportSelectedItems() {
        let selected = selectedEntries
        if selected.isEmpty {
            showAlert(message: "No items selected to export.")
            return
        }

        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Choose destination folder"
        panel.message = "The selected items will be exported into the folder you choose."
        panel.prompt = "Export Here"

        let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destinationURL = panel.url else { return }
            self.isLoadingFileContent = true
            self.loadingTask = Task {
                let errorMessages = await self.adfService.exportEntriesAsync(entries: selected, toDirectory: destinationURL)
                self.isLoadingFileContent = false
                if errorMessages.isEmpty {
                    let names = selected.map { $0.name }.joined(separator: ", ")
                    self.showAlert(message: "\(selected.count) item(s) (\(names)) were successfully exported.")
                } else {
                    self.showAlert(message: "Some exports failed:\n\(errorMessages.joined(separator: "\n"))")
                }
            }
        }

        if let hostWindow = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: hostWindow, completionHandler: handleResponse)
        } else {
            handleResponse(panel.runModal())
        }
    }

    // MARK: - Alert & Dialog Presentation

    func showAlert(message: String) {
        self.alertMessage = message
        self.showingAlert = true
    }

    func showInfoAlert(for entry: AmigaEntry) {
        self.activeSheet = .info(InfoDialogConfig(entry: entry))
    }

    func presentConfirmation(config: ConfirmationConfig) {
        self.forceFlag = false
        self.activeSheet = .confirmation(config)
    }
}

private enum QuickLookPreviewNaming {
    private static let knownExtensions: Set<String> = [
        "mod", "s3m", "xm", "it", "med", "okt", "mtm", "669", "dsm", "far", "ptm", "ult",
        "amf", "ams", "dbm", "dmf", "imf", "j2b", "mdl", "mo3", "psm", "stm", "stx", "umx",
        "8svx", "svx", "wav", "aiff", "aif", "mp3", "m4a",
    ]

    private static let amigaPrefixTags: Set<String> = [
        "mod", "med", "okt", "s3m", "xm", "it", "mtm", "669", "dsm", "far", "ptm", "ult",
        "amf", "ams", "dbm", "dmf", "imf", "j2b", "mdl", "mo3", "psm", "stm", "stx", "umx",
    ]

    private static let proTrackerTags: Set<String> = [
        "M.K.", "M!K!", "FLT4", "4CHN", "6CHN", "8CHN", "CD81", "OKTA",
    ]

    static func resolvedFilename(for entryName: String, data: Data) -> String {
        let ext = (entryName as NSString).pathExtension.lowercased()
        if !ext.isEmpty, knownExtensions.contains(ext) {
            return entryName
        }

        if let dotIndex = entryName.firstIndex(of: ".") {
            let prefix = String(entryName[..<dotIndex]).lowercased()
            let remainder = String(entryName[entryName.index(after: dotIndex)...])
            if !remainder.isEmpty, amigaPrefixTags.contains(prefix) {
                return "\(remainder).\(prefix)"
            }
        }

        if asciiTag(data, at: 0) == "FORM" && asciiTag(data, at: 8) == "8SVX" {
            return "\(entryName).8svx"
        }
        if data.count >= 1_084 && proTrackerTags.contains(asciiTag(data, at: 1_080)) {
            return "\(entryName).mod"
        }
        if data.count >= 4 {
            let tag = asciiTag(data, at: 0)
            if tag == "MMD0" || tag == "MMD1" || tag == "MMD2" || tag == "MMD3" {
                return "\(entryName).med"
            }
            if tag == "IMPM" {
                return "\(entryName).it"
            }
        }
        if data.count >= 16,
           let xmPrefix = String(bytes: data.prefix(16), encoding: .ascii),
           xmPrefix == "Extended Module:" {
            return "\(entryName).xm"
        }
        if data.count >= 48 && asciiTag(data, at: 44) == "SCRM" {
            return "\(entryName).s3m"
        }

        return entryName
    }

    private static func asciiTag(_ data: Data, at offset: Int) -> String {
        guard offset >= 0, offset + 4 <= data.count else { return "" }
        let start = data.index(data.startIndex, offsetBy: offset)
        let end = data.index(start, offsetBy: 4)
        return String(bytes: data[start..<end], encoding: .ascii) ?? ""
    }
}
