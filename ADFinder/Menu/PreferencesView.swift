//
//  PreferencesView.swift
//  ADFinder
//
//  Created by Mario Esposito on 5/23/25.
//

import SwiftUI

struct PreferencesView: View {
    @Environment(\.dismiss) private var dismiss
    var onClose: (() -> Void)? = nil

    @AppStorage("autoEnableTabs") private var autoEnableTabs = false
    @AppStorage("openLastKnownDisk") private var openLastKnownDisk = false
    @AppStorage(DownloadLocationHelper.bookmarkDefaultsKey) private var downloadLocationBookmark: Data?

    @State private var downloadPath: String = ""

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            Image("prefs")
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 15) {
                Text("General")
                    .font(.headline)

                Toggle("Auto enable tabs for new windows", isOn: $autoEnableTabs)
                Toggle("Open the last known disk on startup", isOn: $openLastKnownDisk)

                Divider()

                Text("Downloads")
                    .font(.headline)

                Text("Saved files will be placed here:")
                    .font(.caption)

                Text(downloadPath)
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.secondary.opacity(0.1))
                    .cornerRadius(5)

                HStack {
                    Button("Choose Location...") {
                        selectDownloadLocation()
                    }
                    Button("Reset to Default") {
                        downloadLocationBookmark = nil
                        updateDownloadPath()
                    }
                }

                Spacer()

                HStack {
                    Spacer()
                    Button("Done") {
                        if let onClose {
                            onClose()
                        } else {
                            dismiss()
                        }
                    }
                    .keyboardShortcut(.cancelAction)
                }
            }
            .padding(.top, 5)
        }
        .padding(20)
        .frame(width: 520, height: 320)
        .onAppear(perform: updateDownloadPath)
    }

    private func updateDownloadPath() {
        if let bookmarkData = downloadLocationBookmark {
            do {
                var isStale = false
                let url = try URL(
                    resolvingBookmarkData: bookmarkData,
                    options: .withSecurityScope,
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                )
                if isStale {
                    self.downloadLocationBookmark = try url.bookmarkData(
                        options: .withSecurityScope,
                        includingResourceValuesForKeys: nil,
                        relativeTo: nil
                    )
                }
                self.downloadPath = url.path
            } catch {
                self.downloadPath = "Default (User's Downloads Folder)"
                self.downloadLocationBookmark = nil
            }
        } else {
            self.downloadPath = "Default (User's Downloads Folder)"
        }
    }

    private func selectDownloadLocation() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Choose Default Download Location"

        if panel.runModal() == .OK, let url = panel.url {
            do {
                let bookmarkData = try url.bookmarkData(
                    options: .withSecurityScope,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                self.downloadLocationBookmark = bookmarkData
                updateDownloadPath()
            } catch {
                LogStore.shared.add(message: "PreferencesView: Error creating download location bookmark: \(error.localizedDescription)")
            }
        }
    }
}

#Preview {
    PreferencesView()
}
