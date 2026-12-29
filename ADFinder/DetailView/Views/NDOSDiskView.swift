//
//  NDOSDiskView.swift
//  ADFinder
//

import SwiftUI

struct NDOSDiskView: View {
    let report: XCopyDiskReport
    let bootStrings: [String]
    let onInspectInXCopy: () -> Void
    let onViewBootblockHex: () -> Void
    let onDiskDump: () -> Void
    let onOpenWithEmulator: () -> Void

    private var activeTracks: Int {
        report.ndosTrackCount + report.okTrackCount
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    Image(systemName: report.isCustomTrackloader ? "memorychip.fill" : "opticaldiscdrive.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(Color.accentColor)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(report.isCustomTrackloader ? "Custom Trackloader Disk (NDOS)" : "Non-DOS Floppy Image (NDOS)")
                            .font(.title2.bold())
                        Text("This disk has no AmigaDOS filesystem, so individual files cannot be listed.")
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 12) {
                    factCard(title: "Geometry", value: report.geometry.isHD ? "HD 1.76 MB" : "DD 880 KB")
                    factCard(title: "Bootblock", value: bootblockStatusLabel)
                    factCard(title: "Active Tracks", value: "\(activeTracks) / \(report.geometry.totalTracks)")
                }

                if !bootStrings.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Bootblock Text")
                            .font(.headline)

                        ScrollView {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(Array(bootStrings.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(.callout, design: .monospaced))
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(12)
                        }
                        .frame(minHeight: 96, maxHeight: 200)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
                        )
                    }
                }

                HStack(spacing: 10) {
                    Button(action: onInspectInXCopy) {
                        Label("Inspect in X-Copy Pro", systemImage: "square.grid.4x3.fill")
                    }
                    .buttonStyle(.borderedProminent)

                    Button(action: onViewBootblockHex) {
                        Label("View Bootblock Hex", systemImage: "number")
                    }

                    Button(action: onDiskDump) {
                        Label("Disk Dump", systemImage: "printer.dotmatrix")
                    }

                    Button(action: onOpenWithEmulator) {
                        Label("Open with Emulator", systemImage: "play.display")
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 740, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bootblockStatusLabel: String {
        if report.isCustomTrackloader {
            return report.bootChecksumValid ? "Valid DOS\\0" : "Checksum Invalid"
        }
        return "Non-DOS"
    }

    private func factCard(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline.monospacedDigit())
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
        )
    }
}
