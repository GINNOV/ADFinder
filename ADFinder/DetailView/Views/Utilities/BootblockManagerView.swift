//
//  BootblockManagerView.swift
//  ADFinder
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct BootblockManagerView: View {
    @Bindable var adfService: ADFService
    @Environment(\.dismiss) private var dismiss

    @State private var rawBootBlock: Data?
    @State private var statusMessage: String?
    @State private var statusIsError = false

    private var previewText: String {
        guard let data = rawBootBlock else { return "Bootblock could not be read." }
        var lines: [String] = []
        let bytesToShow = min(data.count, 1024)
        for offset in stride(from: 0, to: bytesToShow, by: 16) {
            let chunk = data[offset..<min(offset + 16, bytesToShow)]
            let hex = chunk.map { String(format: "%02x", $0) }.joined(separator: " ")
            let paddedHex = hex.padding(toLength: 47, withPad: " ", startingAt: 0)
            let ascii = chunk.map { ($0 >= 32 && $0 <= 126) ? String(UnicodeScalar($0)) : "." }.joined()
            lines.append(String(format: "%04x  %@  %@", offset, paddedHex, ascii))
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "memorychip")
                    .font(.title2)
                    .foregroundColor(.accentColor)
                Text("Bootblock Manager")
                    .font(.headline)
                Spacer()
                Text(adfService.filesystemType)
                    .font(.caption.monospaced())
                    .foregroundColor(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Volume:").frame(width: 80, alignment: .leading).foregroundColor(.secondary)
                    Text(adfService.volumeLabel)
                }
                HStack {
                    Text("Bootable:").frame(width: 80, alignment: .leading).foregroundColor(.secondary)
                    Text(adfService.isBootable ? "YES" : "NO")
                        .foregroundColor(adfService.isBootable ? .green : .secondary)
                }
                HStack {
                    Text("Type:").frame(width: 80, alignment: .leading).foregroundColor(.secondary)
                    Text(adfService.bootBlockType)
                }
            }
            .font(.system(.caption, design: .monospaced))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4))
            .cornerRadius(8)

            if !adfService.isFloppyDisk {
                Label("Installing bootblocks is supported on floppy disk images (ADF) only.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if adfService.isReadOnly {
                Label("This disk image is mounted read-only.", systemImage: "lock.fill")
                    .font(.caption)
                    .foregroundColor(.orange)
            }

            Text("Raw Bootblock (Sectors 0–1, 1,024 bytes)")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)

            ScrollView {
                Text(previewText)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(height: 220)
            .background(Color(NSColor.textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3)))

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundColor(statusIsError ? .red : .green)
            }

            HStack(spacing: 10) {
                Button("Install Standard AmigaDOS") {
                    if let error = adfService.installStandardBootBlock() {
                        statusIsError = true
                        statusMessage = error
                    } else {
                        statusIsError = false
                        statusMessage = "Installed standard AmigaDOS bootblock."
                        rawBootBlock = adfService.readRawBootBlock()
                    }
                }
                .disabled(!adfService.isFloppyDisk || adfService.isReadOnly)

                Button("Install Custom (.bb)…") {
                    installCustom()
                }
                .disabled(!adfService.isFloppyDisk || adfService.isReadOnly)

                Button("Export Bootblock…") {
                    exportBootblock()
                }
                .disabled(rawBootBlock == nil)

                Spacer()

                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 680)
        .onAppear {
            rawBootBlock = adfService.readRawBootBlock()
        }
    }

    private func installCustom() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Select 1,024-byte Bootblock"
        if panel.runModal() == .OK, let url = panel.url {
            if let error = adfService.installCustomBootBlock(from: url) {
                statusIsError = true
                statusMessage = error
            } else {
                statusIsError = false
                statusMessage = "Installed custom bootblock from \(url.lastPathComponent)."
                rawBootBlock = adfService.readRawBootBlock()
            }
        }
    }

    private func exportBootblock() {
        let panel = NSSavePanel()
        let baseName = adfService.volumeLabel
            .replacingOccurrences(of: "[:/\\?%*|\"<>]", with: "_", options: .regularExpression)
        panel.nameFieldStringValue = "\(baseName.isEmpty ? "disk" : baseName)_bootblock.bb"
        panel.title = "Export Bootblock"
        if panel.runModal() == .OK, let url = panel.url {
            if let error = adfService.dumpBootBlock(to: url) {
                statusIsError = true
                statusMessage = error
            } else {
                statusIsError = false
                statusMessage = "Exported bootblock to \(url.lastPathComponent)."
            }
        }
    }
}
