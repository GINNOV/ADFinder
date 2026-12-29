//
//  ADFinderApp.swift
//  ADFinder
//
//  Created by Mario Esposito on 5/23/25.
//

import SwiftUI
import UniformTypeIdentifiers

@main
struct ADFinderApp: App {
    @AppStorage("autoEnableTabs") private var autoEnableTabs = false
    @AppStorage("openLastKnownDisk") private var openLastKnownDisk = false

    @State private var recentFilesService = RecentFilesService()
    @State private var logStore = LogStore.shared
    @StateObject private var updaterController = UpdaterController()

    @Environment(\.openWindow) internal var openWindow
    @FocusedValue(\.openDiskAction) private var openDiskAction
    @FocusedValue(\.amigaActions) private var focusedActions

    static let adfUType = UTType("public.retro.adf")!
    static let hdfUType = UTType("public.retro.hdf")!

    init() {
        let openLast = UserDefaults.standard.bool(forKey: "openLastKnownDisk")
        let autoTabs = UserDefaults.standard.bool(forKey: "autoEnableTabs")
        NSWindow.allowsAutomaticWindowTabbing = openLast || autoTabs
    }

    var body: some Scene {
        WindowGroup(for: URL.self) { $url in
            ContentView(recentFilesService: recentFilesService, initialURL: url)
                .environment(logStore)
        }
        .commands {
            AmigaMenuCommands()

            CommandGroup(replacing: .appInfo) {
                Button("About ADFinder") {
                    if let about = focusedActions?.about {
                        about()
                    } else {
                        ModalWindowPresenter.present(title: "About ADFinder") { close in
                            AboutView(onClose: close)
                        }
                    }
                }
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    if let settings = focusedActions?.settings {
                        settings()
                    } else {
                        ModalWindowPresenter.present(title: "Settings") { close in
                            PreferencesView(onClose: close)
                        }
                    }
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            UpdaterCommands(updaterController: updaterController)

            CommandGroup(after: .appInfo) {
                Button("What's new...") {
                    if let whatsNew = focusedActions?.whatsNew {
                        whatsNew()
                    } else {
                        ModalWindowPresenter.present(title: "What's New in ADFinder") { close in
                            WhatsNewView(onClose: close)
                        }
                    }
                }
            }

            CommandGroup(replacing: .importExport) {
                Button("Open ADF...") {
                    if let action = openDiskAction {
                        action()
                    } else {
                        openWindow(id: "main")
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
            }

            CommandGroup(after: .importExport) {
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
            }

            CommandGroup(after: .windowList) {
                Button("Show ADFlib Console") {
                    openWindow(id: "console-window")
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("Show Disk Comparator") {
                    openWindow(id: "compare-window")
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button("Show X-Copy Pro") {
                    openWindow(id: "xcopy-window")
                }
                .keyboardShortcut("x", modifiers: [.command, .shift])
            }
        }

        WindowGroup("ADFinder", id: "main") {
            ContentView(recentFilesService: recentFilesService)
                .environment(logStore)
        }

        Window("ADFlib Console", id: "console-window") {
            ConsoleView()
                .environment(logStore)
        }

        Window("ADF Disk Comparator", id: "compare-window") {
            ADFCompareView()
        }

        Window("X-Copy Pro", id: "xcopy-window") {
            XCopyView()
        }
    }
}
