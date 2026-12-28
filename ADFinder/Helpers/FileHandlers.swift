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

        guard let tempURL = PathSafety.sanitizedChildURL(in: previewRoot, fileName: entry.name) else {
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
        guard selectedFile != nil else {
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

    func createNewAdf(volumeName: String, fsType: UInt8, bootBlockType: BootBlockType) {
        if let newAdfUrl = adfService.createNewBlankADF(volumeName: volumeName, fsType: fsType, bootBlockType: bootBlockType) {
            alreadyMountedTempURL = newAdfUrl
            self.selectedFile = newAdfUrl
        } else {
            showAlert(message: "Failed to create a new blank ADF image.")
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
        selectedEntryForView = entry
        isLoadingFileContent = true
        loadingTask = Task {
            let data = await adfService.readFileContentAsync(entry: entry)
            guard !Task.isCancelled else { return }
            self.fileContentData = data
            self.isLoadingFileContent = false
            if data != nil {
                self.showingFileViewer = true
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
            self.showingTextViewer = true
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

        panel.begin { response in
            guard response == .OK, let destinationURL = panel.url else { return }
            isLoadingFileContent = true
            loadingTask = Task {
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
    }

    // MARK: - Alert & Dialog Presentation

    func showAlert(message: String) {
        self.alertMessage = message
        self.showingAlert = true
    }

    func showInfoAlert(for entry: AmigaEntry) {
        self.infoDialogConfig = InfoDialogConfig(entry: entry)
    }

    func presentConfirmation(config: ConfirmationConfig) {
        self.forceFlag = false
        self.confirmationConfig = config
    }
}
