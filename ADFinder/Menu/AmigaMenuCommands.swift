//
//  AmigaMenuCommands.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/13/25.
//

import AppKit
import SwiftUI

struct AppMenuCommands: Commands {
    let updaterController: UpdaterController
    @FocusedValue(\.windowCommandBridge) private var commandBridge

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About ADFinder") {
                if let about = commandBridge?.actions?.about {
                    about()
                } else {
                    ModalWindowPresenter.present(title: "About ADFinder") { close in
                        AboutView(onClose: close)
                    }
                }
            }
        }

        CommandGroup(after: .appInfo) {
            CheckForUpdatesMenuItem(updaterController: updaterController)
            Button("What's New…") {
                if let whatsNew = commandBridge?.actions?.whatsNew {
                    whatsNew()
                } else {
                    ModalWindowPresenter.present(title: "What's New in ADFinder") { close in
                        WhatsNewView(onClose: close)
                    }
                }
            }
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                if let settings = commandBridge?.actions?.settings {
                    settings()
                } else {
                    ModalWindowPresenter.present(title: "Settings") { close in
                        PreferencesView(onClose: close)
                    }
                }
            }
            .keyboardShortcut(",", modifiers: .command)
        }
    }
}

struct FileMenuCommands: Commands {
    @Bindable var recentFilesService: RecentFilesService
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.windowCommandBridge) private var commandBridge
    @FocusedValue(\.windowMenuState) private var menuState

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Blank ADF…") {
                commandBridge?.actions?.newADF()
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            .disabled(commandBridge == nil)

            Button("New Blank HDF…") {
                commandBridge?.actions?.newHDF()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(commandBridge == nil)

            Button("Create Disk from Folder…") {
                commandBridge?.actions?.createFromFolder()
            }
            .disabled(commandBridge == nil)

            Divider()

            Button("Open Disk Image…") {
                if let openDisk = commandBridge?.openDisk {
                    openDisk()
                } else {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [ADFinderApp.adfUType, ADFinderApp.hdfUType]
                    panel.allowsMultipleSelection = true
                    panel.canChooseDirectories = false
                    if panel.runModal() == .OK {
                        for url in panel.urls {
                            openWindow(value: url)
                        }
                    }
                }
            }
            .keyboardShortcut("o", modifiers: .command)

            Menu("Open Recent") {
                ForEach(recentFilesService.recentFiles, id: \.self) { url in
                    Button(url.lastPathComponent) {
                        openWindow(value: url)
                    }
                }

                if !recentFilesService.recentFiles.isEmpty {
                    Divider()
                    Button("Clear Menu") {
                        recentFilesService.clearRecents()
                    }
                }
            }

            Divider()

            Button("Save Disk Image As…") {
                commandBridge?.actions?.saveADF()
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!(menuState?.isDOSFilesystem ?? false))
        }
    }
}

struct AmigaMenuCommands: Commands {
    @FocusedValue(\.windowCommandBridge) private var commandBridge
    @FocusedValue(\.windowMenuState) private var menuState

    var body: some Commands {
        let hasOpenDisk = menuState?.hasOpenDisk ?? false
        let isDOS = menuState?.isDOSFilesystem ?? false
        let hasSelection = menuState?.hasSelection ?? false
        let isSingle = menuState?.isSingleSelection ?? false
        let isSingleFile = menuState?.isSingleFileSelection ?? false

        CommandMenu("Amiga") {
            // MARK: - Disk & Directory Operations
            Button("Add File(s)…") {
                commandBridge?.actions?.addFile()
            }
            .disabled(!isDOS)

            Button("New Text File…") {
                commandBridge?.actions?.newTextFile()
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(!isDOS)

            Button("New Folder…") {
                commandBridge?.actions?.newFolder()
            }
            .disabled(!isDOS)

            Button("Rename Volume…") {
                commandBridge?.actions?.editVolumeName()
            }
            .disabled(!isDOS)

            Divider()

            Button("Bootblock Manager…") {
                commandBridge?.actions?.bootblockManager()
            }
            .disabled(!isDOS)

            Button("Verify Disk Integrity…") {
                commandBridge?.actions?.verifyIntegrity()
            }
            .disabled(!isDOS)

            Button("Extract Entire Disk…") {
                commandBridge?.actions?.extractEntireDisk()
            }
            .disabled(!isDOS)

            Button("Export Disk Dump…") {
                commandBridge?.actions?.diskDump()
            }
            .disabled(!hasOpenDisk)

            Button("Generate Directory Listing…") {
                commandBridge?.actions?.generateList()
            }
            .disabled(!isDOS)

            Button("Open with Emulator") {
                commandBridge?.actions?.openWithEmulator()
            }
            .disabled(!hasOpenDisk)

            Divider()

            // MARK: - Selected Item Operations
            Button("Quick Look") {
                commandBridge?.actions?.quickLook()
            }
            .keyboardShortcut("y", modifiers: .command)
            .disabled(!hasSelection)

            Button("Get Info") {
                commandBridge?.actions?.getInfo()
            }
            .keyboardShortcut("i", modifiers: .command)
            .disabled(!isSingle)

            Button("Edit Comment…") {
                commandBridge?.actions?.editComment()
            }
            .disabled(!isSingle)

            Button("Set Permissions…") {
                commandBridge?.actions?.setPermissions()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(!isSingle)

            Button("View as Hex") {
                commandBridge?.actions?.viewContent()
            }
            .disabled(!isSingleFile)

            Button("View as Text") {
                commandBridge?.actions?.viewAsText()
            }
            .disabled(!isSingleFile)

            Button("Edit in PixDeluxe") {
                commandBridge?.actions?.editInPixDeluxe()
            }
            .disabled(!isSingleFile)

            Button("Export Selected…") {
                commandBridge?.actions?.export()
            }
            .disabled(!hasSelection)

            Divider()

            Button("Rename Item…") {
                commandBridge?.actions?.rename()
            }
            .disabled(!isSingle)

            Button("Delete Item") {
                commandBridge?.actions?.delete()
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(!hasSelection)
        }
    }
}

struct ToolsMenuCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandMenu("Tools") {
            Button("X-Copy Pro") {
                openWindow(id: "xcopy-window")
            }
            .keyboardShortcut("x", modifiers: [.command, .shift])

            Button("Disk Comparator") {
                openWindow(id: "compare-window")
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])

            Button("ADFlib Console") {
                openWindow(id: "console-window")
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
        }
    }
}
