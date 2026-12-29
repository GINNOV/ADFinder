//
//  DiskIntegrityView.swift
//  ADFinder
//

import SwiftUI

struct DiskIntegrityView: View {
    @Bindable var adfService: ADFService
    @Environment(\.dismiss) private var dismiss

    @State private var result: DiskIntegrityResult?
    @State private var isChecking = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "checkmark.shield")
                    .font(.title2)
                    .foregroundColor(.accentColor)
                Text("Verify Disk Integrity")
                    .font(.headline)
                Spacer()
                Text(adfService.volumeLabel)
                    .font(.caption.monospaced())
                    .foregroundColor(.secondary)
            }

            if isChecking {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Checking bootblock, root block, bitmap, and directory tree…")
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else if let result {
                HStack(spacing: 10) {
                    Image(systemName: result.isHealthy ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.title3)
                        .foregroundColor(result.isHealthy ? .green : .orange)
                    Text(result.isHealthy ? "Volume passed all integrity checks." : "Issues were found on this volume.")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((result.isHealthy ? Color.green : Color.orange).opacity(0.12))
                .cornerRadius(8)

                VStack(alignment: .leading, spacing: 8) {
                    checkRow(
                        label: "Bootblock",
                        ok: result.bootblockReadable,
                        detail: result.bootblockReadable ? (result.bootblockHasCode ? "Bootable code present" : "Non-bootable") : "Unreadable"
                    )
                    if result.bootblockHasCode {
                        checkRow(
                            label: "Bootblock Checksum",
                            ok: result.bootblockChecksumValid,
                            detail: result.bootblockChecksumValid ? "Valid" : "Invalid checksum"
                        )
                    }
                    checkRow(
                        label: "Root Block",
                        ok: result.rootblockReadable,
                        detail: result.rootblockReadable ? "Readable & valid" : "Unreadable or corrupt"
                    )
                    checkRow(
                        label: "Allocation Bitmap",
                        ok: result.bitmapValid,
                        detail: result.bitmapValid ? "Marked valid (ADF_BM_VALID)" : "Invalid / dirty bitmap"
                    )
                    checkRow(
                        label: "Directory Tree",
                        ok: result.directoryErrors == 0,
                        detail: result.directoryErrors == 0 ? "0 errors" : "\(result.directoryErrors) error(s)"
                    )
                    Divider()
                    HStack {
                        Text("Block Usage:")
                            .frame(width: 150, alignment: .leading)
                            .foregroundColor(.secondary)
                        Text("\(result.usedBlocks) used / \(result.freeBlocks) free / \(result.totalBlocks) total")
                            .font(.system(.caption, design: .monospaced))
                    }
                    if let reason = result.readOnlyReason {
                        Divider()
                        Label(reason, systemImage: "lock.fill")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }
                .font(.caption)
                .padding(12)
                .background(.quaternary.opacity(0.4))
                .cornerRadius(8)
            } else {
                Text("Could not inspect the current volume.")
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity, minHeight: 140)
            }

            HStack {
                Button("Re-check") {
                    runCheck()
                }
                .disabled(isChecking)

                Spacer()

                Button("Close") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 500)
        .onAppear(perform: runCheck)
    }

    private func runCheck() {
        isChecking = true
        Task {
            let integrity = await adfService.verifyDiskIntegrityAsync()
            self.result = integrity
            self.isChecking = false
        }
    }

    @ViewBuilder
    private func checkRow(label: String, ok: Bool, detail: String) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundColor(ok ? .green : .red)
            Text(label)
                .frame(width: 132, alignment: .leading)
            Text(detail)
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(ok ? .primary : .red)
        }
    }
}
