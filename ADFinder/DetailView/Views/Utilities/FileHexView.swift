//
//  FileHexView.swift
//  ADFinder
//
//  Created by Mario Esposito on 5/23/25.
//

import SwiftUI

struct FileHexView: View {
    let fileName: String
    let data: Data

    @Environment(\.dismiss) private var dismiss
    @State private var selectedByteIndex: Int?
    @State private var exportStatusMessage: String?
    @State private var exportStatusIsError: Bool = false

    private let bytesPerRow = 16

    private var rowCount: Int {
        guard !data.isEmpty else { return 0 }
        return (data.count + bytesPerRow - 1) / bytesPerRow
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Content of \(fileName)")
                    .font(.headline)
                Spacer()
                Text("\(data.count) bytes")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(.bottom, 8)

            // Header for columns
            HStack(alignment: .top, spacing: 8) {
                Text("Offset")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.gray)
                    .frame(width: 64, alignment: .leading)

                Text("Hex Data")
                    .font(.system(.caption, design: .monospaced))
                    .frame(width: 310, alignment: .leading)

                Text("ASCII")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.cyan)
                    .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 4)

            if data.isEmpty {
                Text("(Empty file — 0 bytes)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(0..<rowCount, id: \.self) { rowIndex in
                            HexRowView(
                                data: data,
                                rowOffset: rowIndex * bytesPerRow,
                                bytesPerRow: bytesPerRow,
                                selectedByteIndex: $selectedByteIndex
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }

            VStack(spacing: 6) {
                HStack {
                    Button("Close") {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)

                    Spacer()

                    Button("Export Hex Dump", action: exportHexContent)
                }
                .padding(.top, 8)

                if let status = exportStatusMessage {
                    Text(status)
                        .font(.caption)
                        .foregroundColor(exportStatusIsError ? .red : .secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
        }
        .padding(12)
        .frame(minWidth: 560, minHeight: 420)
    }

    func exportHexContent() {
        let baseName = (fileName as NSString).deletingPathExtension
        let effectiveBase = baseName.isEmpty ? fileName : baseName
        let rawExportName = "\(effectiveBase)_hex.txt"

        do {
            let outputURL = try DownloadLocationHelper.withDownloadDirectory { downloadDir -> URL in
                guard let destination = PathSafety.sanitizedChildURL(
                    in: downloadDir,
                    fileName: rawExportName,
                    fallback: "file_hex.txt"
                ) else {
                    throw NSError(
                        domain: "ADFinderHexExport",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Invalid export filename."]
                    )
                }

                var content = "Hex dump of \(fileName):\n\n"
                content += "Offset    Hex Data                                      ASCII\n"
                content += String(repeating: "-", count: 76) + "\n"
                content.reserveCapacity(data.count * 5)

                data.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                    var offset = 0
                    while offset < raw.count {
                        let count = min(bytesPerRow, raw.count - offset)
                        content += String(format: "%08x  ", offset)
                        var hexParts: [String] = []
                        hexParts.reserveCapacity(count)
                        var ascii = ""
                        ascii.reserveCapacity(count)
                        for j in 0..<count {
                            let byte = base[offset + j]
                            hexParts.append(String(format: "%02x", byte))
                            ascii.append((byte >= 32 && byte <= 126) ? Character(UnicodeScalar(byte)) : ".")
                        }
                        let paddedHex = hexParts.joined(separator: " ").padding(toLength: 47, withPad: " ", startingAt: 0)
                        content += "\(paddedHex)  \(ascii)\n"
                        offset += count
                    }
                }

                try content.write(to: destination, atomically: true, encoding: .utf8)
                return destination
            }

            exportStatusIsError = false
            exportStatusMessage = "Exported to \(outputURL.path)"
            LogStore.shared.add(message: "FileHexView: Exported hex dump to \(outputURL.path)")
        } catch {
            exportStatusIsError = true
            exportStatusMessage = "Export failed: \(error.localizedDescription)"
            LogStore.shared.add(message: "FileHexView: Failed to export hex dump: \(error.localizedDescription)")
        }
    }
}

private struct HexRowView: View {
    let data: Data
    let rowOffset: Int
    let bytesPerRow: Int
    @Binding var selectedByteIndex: Int?

    private var rowEnd: Int {
        min(rowOffset + bytesPerRow, data.count)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(String(format: "%08x", rowOffset))
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.gray)
                .frame(width: 64, alignment: .leading)

            HStack(spacing: 4) {
                ForEach(rowOffset..<rowEnd, id: \.self) { byteIndex in
                    Text(String(format: "%02x", data[byteIndex]))
                        .font(.system(.caption, design: .monospaced))
                        .padding(.horizontal, 1)
                        .background(selectedByteIndex == byteIndex ? Color.blue.opacity(0.3) : Color.clear)
                        .onTapGesture {
                            selectedByteIndex = byteIndex
                        }
                }
            }
            .frame(width: 310, alignment: .leading)

            HStack(spacing: 0) {
                ForEach(rowOffset..<rowEnd, id: \.self) { byteIndex in
                    let byte = data[byteIndex]
                    let ascii = (byte >= 32 && byte <= 126) ? String(UnicodeScalar(byte)) : "."
                    Text(ascii)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundColor(.cyan)
                        .background(selectedByteIndex == byteIndex ? Color.blue.opacity(0.3) : Color.clear)
                        .onTapGesture {
                            selectedByteIndex = byteIndex
                        }
                }
            }
            .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
        }
    }
}
