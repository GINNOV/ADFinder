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
    let commandBridge: WindowCommandBridge

    // MARK: - State Properties
    @State var currentEntries: [AmigaEntry] = []
    @State var selectedEntryIDs: Set<AmigaEntry.ID> = []
    @State private var sortedEntries: [AmigaEntry] = []
    @State private var entryLookup: [AmigaEntry.ID: AmigaEntry] = [:]
    @State private var sortTask: Task<Void, Never>?

    // MARK: - Search State
    @State var searchText: String = ""
    @State var searchScope: FileListSearchScope = .folder
    @State var searchMatches: [SearchMatch] = []
    @State var isSearchingDisk: Bool = false
    @State private var searchTask: Task<Void, Never>?

    /// Tracks a newly created temporary blank disk URL that is already mounted
    /// so `onChange(of: selectedFile)` does not mount it a second time or add it to Recent Files.
    @State var alreadyMountedTempURL: URL?

    // MARK: - Advanced Selection Handling State
    @State private var isProcessingSelection = false
    @State private var selectionUpdateTask: Task<Void, Never>?

    enum ActiveSheet: Identifiable {
        case confirmation(ConfirmationConfig)
        case input(InputDialogConfig)
        case info(InfoDialogConfig)
        case newADF(NewADFDialogConfig)
        case newHDF(NewHDFDialogConfig)
        case createFromFolder
        case setPermissions(SetPermissionsDialogConfig)
        case hexViewer(id: UUID = UUID(), fileName: String, data: Data)
        case textEditor(AmigaEntry)
        case bootblockManager
        case diskIntegrity
        case about
        case whatsNew
        case settings

        var id: String {
            switch self {
            case .confirmation(let config): return "confirmation-\(config.id.uuidString)"
            case .input(let config): return "input-\(config.id.uuidString)"
            case .info(let config): return "info-\(config.id.uuidString)"
            case .newADF(let config): return "newADF-\(config.id.uuidString)"
            case .newHDF(let config): return "newHDF-\(config.id.uuidString)"
            case .createFromFolder: return "createFromFolder"
            case .setPermissions(let config): return "setPermissions-\(config.id.uuidString)"
            case .hexViewer(let id, _, _): return "hexViewer-\(id.uuidString)"
            case .textEditor(let entry): return "textEditor-\(entry.id)-\(entry.name)"
            case .bootblockManager: return "bootblockManager"
            case .diskIntegrity: return "diskIntegrity"
            case .about: return "about"
            case .whatsNew: return "whatsNew"
            case .settings: return "settings"
            }
        }
    }

    private static var didRunWhatsNewCheck = false

    @AppStorage("lastVersionPromptedFor") private var lastVersionPromptedFor: String = ""
    @AppStorage("dontShowWhatsNew") private var dontShowWhatsNew = false

    // MARK: - UI State
    @State var alertMessage: String?
    @State var showingAlert = false
    @State var activeSheet: ActiveSheet?
    @State var forceFlag: Bool = false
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
    @State var pixDeluxeBridge = PixDeluxeBridge()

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
                activeSheet = .newADF(NewADFDialogConfig(action: { volumeName, fsType, bootBlockType, density in
                    createNewAdf(volumeName: volumeName, fsType: fsType, bootBlockType: bootBlockType, density: density)
                }))
            },
            newHDF: {
                activeSheet = .newHDF(NewHDFDialogConfig { volumeName, sizeMB, fsType in
                    createNewHdf(volumeName: volumeName, sizeMB: sizeMB, fsType: fsType)
                })
            },
            createFromFolder: {
                activeSheet = .createFromFolder
            },
            saveADF: saveAdf,
            addFile: { showingFileImporter = true },
            newTextFile: {
                activeSheet = .input(NewFileDialogConfig.config { fileName in
                    createNewTextFile(name: fileName)
                })
            },
            newFolder: {
                activeSheet = .input(NewFolderDialogConfig.config { newName in
                    createFolder(name: newName)
                })
            },
            editVolumeName: {
                activeSheet = .input(RenameVolumeDialogConfig.config(currentName: adfService.volumeLabel) { newName in
                    if let errorMessage = adfService.renameVolume(newName: newName) {
                        showAlert(message: "Failed to rename volume: \(errorMessage)")
                    }
                })
            },
            getInfo: {
                if selectedEntries.count == 1, let entry = selectedEntries.first {
                    showInfoAlert(for: entry)
                } else {
                    showAlert(message: "Please select exactly one item to get info.")
                }
            },
            editComment: {
                if selectedEntries.count == 1, let entry = selectedEntries.first {
                    presentEditComment(for: entry)
                } else {
                    showAlert(message: "Please select exactly one item to edit its comment.")
                }
            },
            setPermissions: {
                if selectedEntries.count == 1, let entry = selectedEntries.first {
                    presentSetPermissions(for: entry)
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
            editInPixDeluxe: {
                if selectedEntries.count == 1, let entry = selectedEntries.first {
                    editInPixDeluxe(entry: entry)
                } else {
                    showAlert(message: "Please select exactly one IFF image to edit in PixDeluxe.")
                }
            },
            quickLook: triggerQuickLookForSelection,
            export: exportSelectedItems,
            extractEntireDisk: extractEntireDisk,
            rename: {
                if selectedEntries.count == 1, let entry = selectedEntries.first {
                    activeSheet = .input(RenameEntryDialogConfig.config(entry: entry) { newName in
                        renameEntry(entry: entry, newName: newName)
                    })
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
            bootblockManager: { activeSheet = .bootblockManager },
            verifyIntegrity: { activeSheet = .diskIntegrity },
            about: { activeSheet = .about },
            whatsNew: { activeSheet = .whatsNew },
            settings: { activeSheet = .settings },
            showConsole: { openWindow(id: "console-window") },
            showComparator: { openWindow(id: "compare-window") },
            showXCopy: { openWindow(id: "xcopy-window") },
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
    private var windowMenuState: WindowMenuState {
        let hasOpenDisk = selectedFile != nil
        let isDOSFilesystem = hasOpenDisk && !adfService.isNDOSDisk
        let selectionCount = selectedEntryIDs.count
        let singleEntry = selectionCount == 1 ? selectedEntries.first : nil
        return WindowMenuState(
            hasOpenDisk: hasOpenDisk,
            isDOSFilesystem: isDOSFilesystem,
            hasSelection: isDOSFilesystem && selectionCount > 0,
            isSingleSelection: isDOSFilesystem && singleEntry != nil,
            isSingleFileSelection: isDOSFilesystem && singleEntry?.type == .file
        )
    }

    var body: some View {
        let _ = commandBridge.bind(actions: detailActions)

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
        .sheet(item: $activeSheet, onDismiss: {
            forceFlag = false
        }) { sheet in
            switch sheet {
            case .confirmation(let item):
                ActionConfirmationView(
                    title: item.title,
                    message: item.message,
                    imageName: item.imageName,
                    confirmButtonTitle: item.confirmButtonTitle,
                    confirmButtonRole: .destructive,
                    showsForceToggle: item.showsForceToggle,
                    forceFlag: $forceFlag,
                    onConfirm: {
                        item.action(forceFlag)
                        activeSheet = nil
                    },
                    onCancel: {
                        activeSheet = nil
                    }
                )
            case .input(let item):
                InputDialogView(config: item)
            case .info(let item):
                InfoDialogView(config: item)
            case .newADF(let item):
                NewADFDialogView(config: item)
            case .newHDF(let item):
                NewHDFDialogView(config: item)
            case .createFromFolder:
                CreateDiskFromFolderView { folderURL, volumeName, imageKind, density, sizeMB, fsType, bootBlockType in
                    createDiskFromFolder(
                        folderURL: folderURL,
                        volumeName: volumeName,
                        imageKind: imageKind,
                        density: density,
                        sizeMB: sizeMB,
                        fsType: fsType,
                        bootBlockType: bootBlockType
                    )
                }
            case .setPermissions(let item):
                SetPermissionsDialogView(config: item)
            case .hexViewer(_, let fileName, let data):
                FileHexView(fileName: fileName, data: data)
            case .textEditor(let entry):
                FileTextView(
                    fileName: entry.name,
                    textContent: $textFileContent,
                    saveErrorMessage: $textSaveErrorMessage,
                    onSave: saveTextContent
                )
            case .bootblockManager:
                BootblockManagerView(adfService: adfService)
            case .diskIntegrity:
                DiskIntegrityView(adfService: adfService)
            case .about:
                AboutView()
            case .whatsNew:
                WhatsNewView()
            case .settings:
                PreferencesView()
            }
        }
        .onAppear {
            presentWhatsNewIfNeeded()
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
        .focusedSceneValue(\.windowMenuState, windowMenuState)
        .onChange(of: currentEntries) { _, _ in updateSortedEntries() }
        .onChange(of: sortOrder) { _, _ in updateSortedEntries() }
        .onChange(of: adfService.activePartitionIndex) { _, _ in
            searchMatches = []
            loadDirectoryContents()
        }
        .onChange(of: searchText) { _, _ in scheduleWholeDiskSearchIfNeeded() }
        .onChange(of: searchScope) { _, _ in scheduleWholeDiskSearchIfNeeded() }
    }

    @ViewBuilder
    private var mainContent: some View {
        VStack {
            if selectedFile == nil {
                WelcomeView()
            } else if let ndosReport = adfService.ndosReport {
                NDOSDiskView(
                    report: ndosReport,
                    bootStrings: adfService.ndosBootStrings,
                    onInspectInXCopy: {
                        XCopyActiveDiskBridge.shared.pendingAutoLoadURL = selectedFile
                        openWindow(id: "xcopy-window")
                    },
                    onViewBootblockHex: {
                        if let rawBB = adfService.readRawBootBlock() {
                            activeSheet = .hexViewer(
                                fileName: "\(selectedFile?.lastPathComponent ?? "Disk") — Bootblock",
                                data: rawBB
                            )
                        }
                    },
                    onDiskDump: detailActions.diskDump,
                    onOpenWithEmulator: openWithEmulator
                )
            } else {
                FileListView(
                    selectedEntryIDs: customSelectionBinding,
                    sortOrder: $sortOrder,
                    searchText: $searchText,
                    searchScope: $searchScope,
                    volumeName: adfService.currentVolumeName ?? adfService.volumeLabel,
                    sortedEntries: sortedEntries,
                    searchMatches: searchMatches,
                    isSearchingDisk: isSearchingDisk,
                    currentPath: adfService.currentPath,
                    goUpDirectory: goUpDirectory,
                    navigateToPath: navigateToPath,
                    handleEntryTap: handleEntryTap,
                    handleSearchMatchTap: handleSearchMatchTap,
                    showInfoAlert: showInfoAlert,
                    viewFileContent: viewFileContent,
                    viewAsText: viewTextContent,
                    editInPixDeluxe: editInPixDeluxe,
                    quickLookAction: triggerQuickLookForSelection,
                    handleMove: handleMove,
                    handleMoveToParent: handleMoveToParent,
                    handleMoveToAncestor: handleMoveToAncestor,
                    exportForDrag: makeDragItemProvider,
                    renameAction: { entry in
                        activeSheet = .input(RenameEntryDialogConfig.config(entry: entry) { newName in
                            renameEntry(entry: entry, newName: newName)
                        })
                    },
                    editCommentAction: { entry in
                        presentEditComment(for: entry)
                    },
                    setPermissionsAction: { entry in
                        presentSetPermissions(for: entry)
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
                        activeSheet = .input(NewFolderDialogConfig.config { newName in
                            createFolder(name: newName)
                        })
                    },
                    newTextFileAction: {
                        activeSheet = .input(NewFileDialogConfig.config { fileName in
                            createNewTextFile(name: fileName)
                        })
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
                isDOSFilesystem: !adfService.isNDOSDisk,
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
            pixDeluxeBridge.cancelAllSessions()
            searchText = ""
            searchMatches = []
            if let newFile = newValue {
                XCopyActiveDiskBridge.shared.activeADFURL = (newFile.pathExtension.lowercased() == "adf") ? newFile : nil
                if alreadyMountedTempURL == newFile {
                    alreadyMountedTempURL = nil
                    loadDirectoryContents()
                } else {
                    processDroppedURL(newFile)
                }
            } else {
                XCopyActiveDiskBridge.shared.activeADFURL = nil
                adfService.closeADF()
                currentEntries = []
                sortedEntries = []
                entryLookup = [:]
                selectedEntryIDs = []
            }
        }
        .onDisappear {
            pixDeluxeBridge.cancelAllSessions()
        }
    }

    // MARK: - Search Scheduling
    private func scheduleWholeDiskSearchIfNeeded() {
        searchTask?.cancel()
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard searchScope == .disk, !trimmed.isEmpty, selectedFile != nil else {
            isSearchingDisk = false
            searchMatches = []
            return
        }

        isSearchingDisk = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let matches = await adfService.searchEntriesAsync(query: trimmed)
            guard !Task.isCancelled else { return }
            self.searchMatches = matches
            self.isSearchingDisk = false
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
        case .dateAscending:
            sortedDirectories = directories.sorted { $0.date < $1.date }
            sortedFiles = files.sorted { $0.date < $1.date }
        case .dateDescending:
            sortedDirectories = directories.sorted { $0.date > $1.date }
            sortedFiles = files.sorted { $0.date > $1.date }
        }

        return sortedDirectories + sortedFiles
    }

    private func presentWhatsNewIfNeeded() {
        guard !Self.didRunWhatsNewCheck else { return }
        Self.didRunWhatsNewCheck = true
        let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        if !dontShowWhatsNew && currentVersion != lastVersionPromptedFor {
            lastVersionPromptedFor = currentVersion
            activeSheet = .whatsNew
        }
    }
}
