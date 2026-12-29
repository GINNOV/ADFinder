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

    static let adfUType = UTType("public.retro.adf")!
    static let hdfUType = UTType("public.retro.hdf")!

    init() {
        let openLast = UserDefaults.standard.bool(forKey: "openLastKnownDisk")
        let autoTabs = UserDefaults.standard.bool(forKey: "autoEnableTabs")
        NSWindow.allowsAutomaticWindowTabbing = openLast || autoTabs
    }

    var body: some Scene {
        WindowGroup("ADFinder", id: "main", for: URL.self) { $url in
            ContentView(recentFilesService: recentFilesService, initialURL: url)
                .environment(logStore)
        }
        .commands {
            AppMenuCommands(updaterController: updaterController)
            FileMenuCommands(recentFilesService: recentFilesService)
            AmigaMenuCommands()
            ToolsMenuCommands()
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
        .defaultSize(width: 920, height: 748)
    }
}
