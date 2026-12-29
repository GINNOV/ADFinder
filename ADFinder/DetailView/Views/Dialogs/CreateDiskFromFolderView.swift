//
//  CreateDiskFromFolderView.swift
//  ADFinder
//

import AppKit
import SwiftUI

struct CreateDiskFromFolderView: View {
    enum DiskFormat: String, CaseIterable, Identifiable {
        case adfDD = "ADF — DD (880 KB)"
        case adfHD = "ADF — HD (1.76 MB)"
        case hdf = "HDF (Hardfile)"

        var id: Self { self }
    }

    let onCreate: (
        _ folderURL: URL,
        _ volumeName: String,
        _ imageKind: ADFService.ImageKind,
        _ density: FloppyDensity,
        _ sizeMB: Int,
        _ fsType: UInt8,
        _ bootBlockType: BootBlockType
    ) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var folderURL: URL?
    @State private var volumeName: String = ""
    @State private var format: DiskFormat = .adfDD
    @State private var hdfSizeMB: Int = 20
    @State private var fsType: FileSystem = .ffs
    @State private var useIntl: Bool = false
    @State private var useDirCache: Bool = false
    @State private var bootBlockType: BootBlockType = .amigaDOS

    private var combinedFsType: UInt8 {
        var flags: UInt8 = (fsType == .ofs) ? FS_TYPE_OFS_SWIFT : FS_TYPE_FFS_SWIFT
        if useIntl || useDirCache { flags |= FS_TYPE_INTL_SWIFT }
        if useDirCache { flags |= FS_TYPE_DIRCACHE_SWIFT }
        return flags
    }

    private var canCreate: Bool {
        folderURL != nil && !volumeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (format != .hdf || hdfSizeMB > 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "folder.fill.badge.plus")
                    .font(.title2)
                    .foregroundColor(.accentColor)
                Text("Create Disk from Folder")
                    .font(.headline)
            }

            HStack {
                Text(folderURL?.path ?? "No folder selected")
                    .font(.system(.caption, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
                    .background(Color.secondary.opacity(0.1))
                    .cornerRadius(5)
                Button("Choose Folder…", action: pickFolder)
            }

            TextField("Volume Name", text: $volumeName)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()

            Picker("Format:", selection: $format) {
                ForEach(DiskFormat.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }

            if format == .hdf {
                Picker("HDF Size:", selection: $hdfSizeMB) {
                    Text("10 MB").tag(10)
                    Text("20 MB").tag(20)
                    Text("50 MB").tag(50)
                    Text("100 MB").tag(100)
                }
                .pickerStyle(.segmented)
            }

            Picker("Filesystem:", selection: $fsType) {
                ForEach(FileSystem.allCases) { fs in
                    Text(fs.rawValue).tag(fs)
                }
            }
            .pickerStyle(.radioGroup)

            VStack(alignment: .leading, spacing: 6) {
                Toggle("International mode (INTL)", isOn: $useIntl)
                    .onChange(of: useIntl) { _, enabled in
                        if !enabled { useDirCache = false }
                    }
                Toggle("Directory cache (DIRCACHE)", isOn: $useDirCache)
                    .onChange(of: useDirCache) { _, enabled in
                        if enabled { useIntl = true }
                    }
            }

            if format != .hdf {
                Picker("Boot Block:", selection: $bootBlockType) {
                    ForEach(BootBlockType.allCases) { type in
                        Text(type.rawValue).tag(type)
                    }
                }
                .pickerStyle(.menu)
            }

            HStack(spacing: 12) {
                Button(role: .cancel) { dismiss() } label: {
                    Text("Cancel").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.cancelAction)

                Button {
                    guard let folderURL else { return }
                    let kind: ADFService.ImageKind = (format == .hdf) ? .hdf : .adf
                    let density: FloppyDensity = (format == .adfHD) ? .hd : .dd
                    onCreate(folderURL, volumeName, kind, density, hdfSizeMB, combinedFsType, bootBlockType)
                    dismiss()
                } label: {
                    Text("Create Disk").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canCreate)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 480)
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Choose Source Folder"
        if panel.runModal() == .OK, let url = panel.url {
            folderURL = url
            if volumeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                volumeName = String(url.lastPathComponent.prefix(Int(MAX_NAME_LEN_SWIFT)))
            }
        }
    }
}
