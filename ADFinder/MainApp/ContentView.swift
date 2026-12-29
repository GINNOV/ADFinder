//
//  ContentView.swift
//  ADFinder
//
//  Created by Mario Esposito on 5/23/25.
//

import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var adfService = ADFService()
    @State private var commandBridge = WindowCommandBridge()
    @Bindable var recentFilesService: RecentFilesService

    @State private var selectedFile: URL?
    @State private var showingFileImporter = false
    var initialURL: URL?

    @AppStorage("openLastKnownDisk") private var openLastKnownDisk = false
    @Environment(\.openWindow) private var openWindow
    private static var didRunStartupLogic = false

    static let adfUType = UTType("public.retro.adf")!
    static let hdfUType = UTType("public.retro.hdf")!

    var body: some View {
        let _ = commandBridge.bind(openDisk: {
            showingFileImporter = true
        })

        NavigationSplitView {
            SidebarView(
                adfService: adfService,
                recentFilesService: recentFilesService,
                selectedFile: $selectedFile,
                showingFileImporter: $showingFileImporter,
                onSelectPartition: { index in
                    _ = adfService.selectPartition(index)
                }
            )
        } detail: {
            DetailView(
                adfService: adfService,
                recentFilesService: recentFilesService,
                selectedFile: $selectedFile,
                commandBridge: commandBridge
            )
        }
        .focusedSceneValue(\.windowCommandBridge, commandBridge)
        .onOpenURL { url in
            LogStore.shared.add(message: "ContentView: Received URL from onOpenURL: \(url.path)")
            if selectedFile == nil {
                selectedFile = url
            } else {
                openWindow(value: url)
            }
        }
        .onAppear {
            if let url = initialURL {
                selectedFile = url
            } else if !Self.didRunStartupLogic {
                Self.didRunStartupLogic = true
                if openLastKnownDisk {
                    let recentFiles = recentFilesService.recentFiles.prefix(5)
                    if let firstFile = recentFiles.first {
                        selectedFile = firstFile
                        for file in recentFiles.dropFirst() {
                            openWindow(value: file)
                        }
                    }
                }
            }
        }
        .onDisappear {
            adfService.closeADF()
        }
    }

    init(recentFilesService: RecentFilesService, initialURL: URL? = nil) {
        self.recentFilesService = recentFilesService
        self.initialURL = initialURL
    }
}
