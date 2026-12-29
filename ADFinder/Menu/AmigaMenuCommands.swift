//
//  AmigaMenuCommands.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/13/25.
//

import SwiftUI

struct AmigaMenuCommands: Commands {

    @FocusedValue(\.amigaActions) private var actions: DetailToolbar.Actions?
    @FocusedValue(\.isFileOpen) private var isFileOpen: Bool?
    @FocusedValue(\.isEntrySelected) private var isEntrySelected: Bool?

    var body: some Commands {
        CommandMenu("Amiga") {
            if let actions = actions {
                let isFileOpen = self.isFileOpen ?? false
                let isEntrySelected = self.isEntrySelected ?? false

                Button("Quick Look", action: actions.quickLook)
                    .keyboardShortcut("y", modifiers: .command)
                    .disabled(!isEntrySelected)

                // MARK: - File Operations
                Button("New Blank ADF...", action: actions.newADF)
                Button("New HDF...", action: actions.newHDF)
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Create Disk from Folder…", action: actions.createFromFolder)
                Button("Save ADF As...", action: actions.saveADF)
                    .disabled(!isFileOpen)
                    .keyboardShortcut("s", modifiers: .command)
                Divider()

                // MARK: - Item Creation
                Button("Add File(s)...", action: actions.addFile)
                    .disabled(!isFileOpen)
                Button("New Text File…", action: actions.newTextFile)
                    .disabled(!isFileOpen)
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("New Folder...", action: actions.newFolder)
                    .disabled(!isFileOpen)

                Button("Edit Volume Name...", action: actions.editVolumeName)
                    .disabled(!isFileOpen)

                Divider()

                // MARK: - Disk Utilities
                Button("Bootblock Manager…", action: actions.bootblockManager)
                    .disabled(!isFileOpen)
                Button("Verify Disk Integrity…", action: actions.verifyIntegrity)
                    .disabled(!isFileOpen)
                Button("Extract Entire Disk…", action: actions.extractEntireDisk)
                    .disabled(!isFileOpen)
                Button("X-Copy Pro…", action: actions.showXCopy)

                Divider()

                // MARK: - Selected Item Operations
                Button("Get Info", action: actions.getInfo)
                    .disabled(!isEntrySelected)
                    .keyboardShortcut("i", modifiers: .command)

                Button("Edit Comment…", action: actions.editComment)
                    .disabled(!isEntrySelected)

                Button("Set Permissions...", action: actions.setPermissions)
                    .disabled(!isEntrySelected)
                    .keyboardShortcut("p", modifiers: [.command, .shift])

                Button("View as Hex", action: actions.viewContent)
                    .disabled(!isEntrySelected)

                Button("View as Text", action: actions.viewAsText)
                    .disabled(!isEntrySelected)

                Button("Edit in PixDeluxe", action: actions.editInPixDeluxe)
                    .disabled(!isEntrySelected)

                Button("Export Item...", action: actions.export)
                    .disabled(!isEntrySelected)

                Divider()

                Button("Rename Item...", action: actions.rename)
                    .disabled(!isEntrySelected)
                Button("Delete Item", action: actions.delete)
                    .disabled(!isEntrySelected)
                    .keyboardShortcut(.delete, modifiers: .command)
            }
        }
    }
}
