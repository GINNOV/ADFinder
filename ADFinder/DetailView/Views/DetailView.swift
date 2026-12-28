//
//  DetailView.swift
//  ADFinder
//
//  Created by Mario Esposito on 5/23/25.
//

import SwiftUI
import UniformTypeIdentifiers
import Quartz // Needed for QuickLook panel access

struct DetailView: View {
    @Environment(\.openWindow) internal var openWindow
    @Bindable var adfService: ADFService
    @Bindable var recentFilesService: RecentFilesService
    @Binding var selectedFile: URL?

    // MARK: - State Properties
    @State var currentEntries: [AmigaEntry] = []
    @State var selectedEntryIDs: Set<AmigaEntry.ID> = []
    @State private var sortedEntries: [AmigaEntry] = []
    @State private var entryLookup: [AmigaEntry.ID: AmigaEntry] = [:]
    @State private var sortTask: Task<Void, Never>?

    /// Tracks a newly created temporary blank disk URL that is already mounted by `createNewBlankADF`/`HDF`
    /// so `onChange(of: selectedFile)` does not mount it a second time or add it to Recent Files.
    @State var alreadyMountedTempURL: URL?

    // MARK: - Advanced Selection Handling State
    @State private var isProcessingSelection = false
    @State private var selectionUpdateTask: Task<Void, Never>?

    // MARK: - UI State
    @State var alertMessage: String?
    @State var showingAlert = false
    @State var confirmationConfig: ConfirmationConfig?
    @State var inputDialogConfig: InputDialogConfig?
    @State var infoDialogConfig: InfoDialogConfig?
    @State var newAdfConfig: NewADFDialogConfig?
    @State var newHDFConfig: NewHDFDialogConfig?
    @State var setPermissionsConfig: SetPermissionsDialogConfig?
    @State var forceFlag: Bool = false
    @State var showingFileViewer = false
    @State var selectedEntryForView: AmigaEntry?
    @State var fileContentData: Data?
    @State var showingTextViewer = false
    @State var selectedEntryForTextEdit: AmigaEntry?
    @State var textFileContent: String = ""
    @State var textSaveErrorMessage: String?
    @State private var showingFileImporter = false
    @State var isLoadingFileContent = false
    @State var loadingTask: Task<Void, Never>?
    @State private var isDetailViewTargetedForDrop = false
    @State var sortOrder: SortOrder = .nameAscending
    @State var showingFileExporter = false
    @State var adfDocumentToSave: ADFDocument?
    @State var quickLookHelper = QuickLookHelper()

    // MARK: - Computed Properties
    var selectedEntries: [AmigaEntry] {
        selectedEntryIDs.compactMap { entryLookup[$0] }
    }

    private var currentContentType: UTType {
        adfService.currentImageKind == .hdf ? ContentView.hdfUType : ContentView.adfUType
    }

    private var defaultSaveName: String {
        let base = adfService.volumeLabel.isEmpty ? "Disk" : adfService.volumeLabel
        let ext  = adfService.currentImageKind == .hdf ? "hdf" : "adf"
        return base.replacingOccurrences(of: "[:/\\?%*|\"<>]", with: "_", options: .regularExpression) + ".\(ext)"
    }

    // MARK: - Custom Selection Binding
    private var customSelectionBinding: Binding<Set<AmigaEntry.ID>> {
        Binding(
            get: { selectedEntryIDs },
            set: { newSelection in
                if abs(newSelection.count - selectedEntryIDs.count) > 50 {
                    self.processLargeSelectionChange(newSelection)
                } else {
                    self.selectedEntryIDs = newSelection
                }
            }
        )
    }

    // MARK: - Actions Closure
    var detailActions: DetailToolbar.Actions {
        .init(
            newADF: {
                newAdfConfig = NewADFDialogConfig(action: { volumeName, fsType, bootBlockType in
                    createNewAdf(volumeName: volumeName, fsType: fsType, bootBlockType: bootBlockType)
                })
            },
            newHDF: {
                newHDFConfig = NewHDFDialogConfig { volumeName, sizeMB, fsType in
                    createNewHdf(volumeName: volumeName, sizeMB: sizeMB, fsType: fsType)
                }
            },
            saveADF: saveAdf,
            addFile: { showingFileImporter = true },
            newFolder: {
                inputDialogConfig = NewFolderDialogConfig.config { newName in
                    createFolder(name: newName)
                }
            },
            editVolumeName: {
                inputDialogConfig = RenameVolumeDialogConfig.config(currentName: adfService.volumeLabel) { newName in
                    if let errorMessage = adfService.renameVolume(newName: newName) {
                        showAlert(message: "Failed to rename volume: \(errorMessage)")
                    }
                }
            },
            getInfo: {
                if selectedEntries.count == 1, let entry = selectedEntries.first {
                    showInfoAlert(for: entry)
                } else {
                    showAlert(message: "Please select exactly one item to get info.")
                }
            },
            setPermissions: {
                if selectedEntries.count == 1, let entry = selectedEntries.first {
                    setPermissionsConfig = SetPermissionsDialogConfig(
                        entryName: entry.name,
                        initialBits: entry.protectionBits,
                        action: { newBits in
                            if let errorMsg = adfService.setProtectionBits(for: entry, newBits: newBits) {
                                showAlert(message: "Failed to set permissions: \(errorMsg)")
                            }
                            loadDirectoryContents()
                        }
                    )
                } else {
                    showAlert(message: "Please select exactly one item to set permissions.")
                }
            },
            viewContent: {
                if selectedEntries.count == 1, let entry = selectedEntries.first {
                    viewFileContent(entry)
                } else {
                    showAlert(message: "Please select exactly one file to view content.")
                }
            },
            viewAsText: {
                if selectedEntries.count == 1, let entry = selectedEntries.first {
                    viewTextContent(entry)
                } else {
                    showAlert(message: "Please select exactly one file to view as text.")
                }
            },
            quickLook: triggerQuickLookForSelection,
            export: exportSelectedItems,
            rename: {
                if selectedEntries.count == 1, let entry = selectedEntries.first {
                    inputDialogConfig = RenameEntryDialogConfig.config(entry: entry) { newName in
                        renameEntry(entry: entry, newName: newName)
                    }
                } else {
                    showAlert(message: "Please select exactly one item to rename.")
                }
            },
            delete: {
                let entriesToDelete = selectedEntries
                if entriesToDelete.isEmpty {
                    showAlert(message: "No items selected to delete.")
                    return
                }
                presentConfirmation(config: .deleteEntries(entries: entriesToDelete, action: { force in
                    deleteEntries(entriesToDelete, force: force)
                }))
            },
            about: { openWindow(id: "about-window") },
            showConsole: { openWindow(id: "console-window") },
            showComparator: { openWindow(id: "compare-window") },
            diskDump: {
                guard let url = selectedFile else { return }
                isLoadingFileContent = true
                loadingTask = Task {
                    let (error, path) = await adfService.createDiskDumpAsync(fileURL: url)
                    isLoadingFileContent = false
                    guard !Task.isCancelled else { return }
                    if let error = error {
                        showAlert(message: error)
                    } else if let path = path {
                        showAlert(message: "Disk dump saved to:\n\(path.path)")
                    }
                }
            },
            generateList: {
                isLoadingFileContent = true
                loadingTask = Task {
                    let (error, path) = await adfService.generateDirectoryListingAsync()
                    isLoadingFileContent = false
                    guard !Task.isCancelled else { return }
                    if let error = error {
                        showAlert(message: error)
                    } else if let path = path {
                        showAlert(message: "Directory list saved to:\n\(path.path)")
                    }
                }
            },
            openWithEmulator: openWithEmulator
        )
    }

    // MARK: - Body
    var body: some View {
        ZStack {
            mainContent
                .zIndex(1)

            if isProcessingSelection {
                VStack(spacing: 8) {
                    ProgressView()
                        .progressViewStyle(.circular)
                    Text("Processing \(selectedEntryIDs.count) items...")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding()
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(radius: 10)
                .transition(.opacity.animation(.easeInOut))
                .zIndex(100)
            }
        }
        .confirmationSheet(config: $confirmationConfig, forceFlag: $forceFlag)
        .inputDialogSheet(config: $inputDialogConfig)
        .infoDialogSheet(config: $infoDialogConfig)
        .newAdfDialogSheet(config: $newAdfConfig)
        .newHdfDialogSheet(config: $newHDFConfig)
        .setPermissionsDialogSheet(config: $setPermissionsConfig)
        .sheet(isPresented: $showingFileViewer) {
            if let entry = selectedEntryForView, let data = fileContentData {
                FileHexView(fileName: entry.name, data: data)
            }
        }
        .sheet(isPresented: $showingTextViewer) {
            if let entry = selectedEntryForTextEdit {
                FileTextView(
                    fileName: entry.name,
                    textContent: $textFileContent,
                    saveErrorMessage: $textSaveErrorMessage,
                    onSave: saveTextContent
                )
            }
        }
        .alert("Notice", isPresented: $showingAlert) {
            Button("OK", role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "An unknown error occurred.")
        }
        .fileExporter(
            isPresented: $showingFileExporter,
            document: adfDocumentToSave,
            contentType: currentContentType,
            defaultFilename: defaultSaveName,
            onCompletion: handleFileExport
        )
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [UTType.data],
            allowsMultipleSelection: true,
            onCompletion: handleFileImport
        )
        .focusedSceneValue(\.amigaActions, detailActions)
        .focusedSceneValue(\.isFileOpen, selectedFile != nil)
        .focusedSceneValue(\.isEntrySelected, !selectedEntryIDs.isEmpty)
        .onChange(of: currentEntries) { _, _ in updateSortedEntries() }
        .onChange(of: sortOrder) { _, _ in updateSortedEntries() }
    }

    @ViewBuilder
    private var mainContent: some View {
        VStack {
            if selectedFile == nil {
                WelcomeView()
            } else {
                FileListView(
                    selectedEntryIDs: customSelectionBinding,
                    sortedEntries: sortedEntries,
                    currentPath: adfService.currentPath,
                    goUpDirectory: goUpDirectory,
                    handleEntryTap: handleEntryTap,
                    showInfoAlert: showInfoAlert,
                    viewFileContent: viewFileContent,
                    viewAsText: viewTextContent,
                    quickLookAction: triggerQuickLookForSelection,
                    handleMove: handleMove,
                    handleMoveToParent: handleMoveToParent,
                    renameAction: { entry in
                        inputDialogConfig = RenameEntryDialogConfig.config(entry: entry) { newName in
                            renameEntry(entry: entry, newName: newName)
                        }
                    },
                    deleteAction: { entries in
                        if entries.isEmpty {
                            showAlert(message: "No items to delete.")
                            return
                        }
                        presentConfirmation(config: .deleteEntries(entries: entries, action: { force in
                            deleteEntries(entries, force: force)
                        }))
                    },
                    newFolderAction: {
                        inputDialogConfig = NewFolderDialogConfig.config { newName in
                            createFolder(name: newName)
                        }
                    }
                )
                .refreshable { loadDirectoryContents() }
            }
        }
        .navigationTitle(selectedFile?.lastPathComponent ?? "ADFinder")
        .toolbar {
            DetailToolbar(
                selectedFile: $selectedFile,
                sortOrder: $sortOrder,
                selectedEntry: selectedEntries.first,
                actions: detailActions
            )
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $isDetailViewTargetedForDrop) { providers in
            handleDrop(providers: providers)
        }
        .overlay(
            isDetailViewTargetedForDrop
                ? RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.accentColor, lineWidth: 3)
                    .background(Color.accentColor.opacity(0.2))
                    .padding(5)
                : nil
        )
        .overlay {
            if isLoadingFileContent {
                LoadingSpinnerView(isLoading: $isLoadingFileContent, onCancel: {
                    loadingTask?.cancel()
                    isLoadingFileContent = false
                    loadingTask = nil
                })
            }
        }
        .onChange(of: selectedFile) { _, newValue in
            if let newFile = newValue {
                if alreadyMountedTempURL == newFile {
                    // Already mounted by createNewBlankADF / createNewBlankHDF — just load directory
                    // without re-mounting or adding the temporary file to Recent Files.
                    alreadyMountedTempURL = nil
                    loadDirectoryContents()
                } else {
                    processDroppedURL(newFile)
                }
            } else {
                adfService.closeADF()
                currentEntries = []
                sortedEntries = []
                entryLookup = [:]
                selectedEntryIDs = []
            }
        }
    }

    // MARK: - Advanced Selection Processing
    private func processLargeSelectionChange(_ newSelection: Set<AmigaEntry.ID>) {
        selectionUpdateTask?.cancel()
        isProcessingSelection = true

        selectionUpdateTask = Task { @MainActor in
            let diff = newSelection.symmetricDifference(selectedEntryIDs)
            let batchSize = 100
            var processedCount = 0

            var currentSelection = selectedEntryIDs

            for itemID in diff {
                if Task.isCancelled { break }

                if newSelection.contains(itemID) {
                    currentSelection.insert(itemID)
                } else {
                    currentSelection.remove(itemID)
                }

                processedCount += 1
                if processedCount % batchSize == 0 {
                    self.selectedEntryIDs = currentSelection
                    try? await Task.sleep(for: .milliseconds(2))
                }
            }

            if !Task.isCancelled {
                self.selectedEntryIDs = newSelection
            }

            isProcessingSelection = false
        }
    }

    // MARK: - Data Handling
    private func updateSortedEntries() {
        sortTask?.cancel()
        let entries = self.currentEntries
        let order = self.sortOrder

        sortTask = Task(priority: .userInitiated) {
            let sortedResult = Self.sortEntries(entries, order: order)
            guard !Task.isCancelled else { return }
            let lookupResult = Dictionary(sortedResult.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.sortedEntries = sortedResult
                self.entryLookup = lookupResult
            }
        }
    }

    private nonisolated static func sortEntries(_ entries: [AmigaEntry], order: SortOrder) -> [AmigaEntry] {
        let directories = entries.filter { $0.type == .directory }
        let files = entries.filter { $0.type != .directory }

        let sortedDirectories: [AmigaEntry]
        let sortedFiles: [AmigaEntry]

        switch order {
        case .nameAscending:
            sortedDirectories = directories.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            sortedFiles = files.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .nameDescending:
            sortedDirectories = directories.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending }
            sortedFiles = files.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedDescending }
        case .sizeAscending:
            sortedDirectories = directories.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            sortedFiles = files.sorted { $0.size < $1.size }
        case .sizeDescending:
            sortedDirectories = directories.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            sortedFiles = files.sorted { $0.size > $1.size }
        }

        return sortedDirectories + sortedFiles
    }
}
