//
//  NewADFDialogView.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/14/25.
//

import SwiftUI

struct NewADFDialogView: View {
    let config: NewADFDialogConfig

    @State private var volumeName: String = "Workbench"
    @State private var fsType: FileSystem = .ffs
    @State private var density: FloppyDensity = .dd
    @State private var useIntl: Bool = false
    @State private var useDirCache: Bool = false
    @State private var selectedBootBlock: BootBlockType = .generic

    @Environment(\.dismiss) var dismiss

    private var combinedFsType: UInt8 {
        var flags: UInt8 = (fsType == .ofs) ? FS_TYPE_OFS_SWIFT : FS_TYPE_FFS_SWIFT
        if useIntl || useDirCache { flags |= FS_TYPE_INTL_SWIFT }
        if useDirCache { flags |= FS_TYPE_DIRCACHE_SWIFT }
        return flags
    }

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "opticaldiscdrive.fill")
                .resizable()
                .scaledToFit()
                .frame(width: 56, height: 56)
                .symbolRenderingMode(.hierarchical)
                .foregroundColor(.accentColor)

            Text("Create New Blank ADF")
                .font(.headline)

            TextField("Volume Name", text: $volumeName)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()

            Picker("Density:", selection: $density) {
                ForEach(FloppyDensity.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)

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
            .frame(maxWidth: .infinity, alignment: .leading)

            Picker("Boot Block:", selection: $selectedBootBlock) {
                ForEach(BootBlockType.allCases) { type in
                    Text(type.rawValue).tag(type)
                }
            }
            .pickerStyle(.menu)

            HStack(spacing: 12) {
                Button(role: .cancel, action: { dismiss() }) {
                    Text("Cancel")
                        .frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.cancelAction)

                Button(action: {
                    config.action(volumeName, combinedFsType, selectedBootBlock, density)
                    dismiss()
                }) {
                    Text("Create ADF")
                        .frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(volumeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(28)
        .frame(width: 440)
    }
}
