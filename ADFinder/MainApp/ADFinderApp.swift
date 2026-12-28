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
    @AppStorage("lastVersionPromptedFor") private var lastVersionPromptedFor: String = ""
    @AppStorage("dontShowWhatsNew") private var dontShowWhatsNew = false

    @State private var recentFilesService = RecentFilesService()
    @State private var logStore = LogStore.shared

    private let updaterController = UpdaterController()

    @Environment(\.openWindow) internal var openWindow
    @FocusedValue(\.openDiskAction) private var openDiskAction

    private static var didRunUpdateCheck = false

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
                .onAppear {
                    if !Self.didRunUpdateCheck {
                        presentWhatsNewIfNeeded()
                        Self.didRunUpdateCheck = true
                    }
                }
        }
        .commands {
            AmigaMenuCommands()

            CommandGroup(replacing: .appInfo) {
                Button("About ADFinder") {
                    openWindow(id: "about-window")
                }

                Button("Check for Updates...") {
                    updaterController.checkForUpdates()
                }
            }

            CommandGroup(after: .appInfo) {
                Button("What's new...") {
                    openWindow(id: "whats-new-window")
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
            }
        }

        WindowGroup("ADFinder", id: "main") {
            ContentView(recentFilesService: recentFilesService)
                .environment(logStore)
                .onAppear {
                    if !Self.didRunUpdateCheck {
                        presentWhatsNewIfNeeded()
                        Self.didRunUpdateCheck = true
                    }
                }
        }

        Settings {
            PreferencesView()
        }

        Window("About ADFinder", id: "about-window") {
            AboutView()
        }
        .windowResizability(.contentSize)

        Window("What's New in ADFinder", id: "whats-new-window") {
            WhatsNewView()
        }
        .windowResizability(.contentSize)

        Window("ADFlib Console", id: "console-window") {
            ConsoleView()
                .environment(logStore)
        }

        Window("ADF Disk Comparator", id: "compare-window") {
            ADFCompareView()
        }
    }

    private func presentWhatsNewIfNeeded() {
        let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"

        if !dontShowWhatsNew && currentVersion != lastVersionPromptedFor {
            lastVersionPromptedFor = currentVersion
            openWindow(id: "whats-new-window")
        }
    }
}
