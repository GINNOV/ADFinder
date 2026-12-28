//
//  BlockInspectorView.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/16/25.
//

import SwiftUI

struct BlockInspectorView: View {
    let diskName: String
    let bootBlock: AdfBootBlock?
    let rootBlock: AdfRootBlock?
    let geometry: DiskGeometry

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(diskName)
                    .font(.title2.bold())
                    .padding(.bottom, 5)

                InspectorSection(header: "Geometry & Status") {
                    InfoRow(label: "Cylinders", value: "\(geometry.cylinders)")
                    InfoRow(label: "Heads", value: "\(geometry.heads)")
                    InfoRow(label: "Sectors", value: "\(geometry.sectors)")
                }

                InspectorSection(header: "Boot Block (Sectors 0 & 1)") {
                    if let boot = bootBlock {
                        InfoRow(label: "Disk Type", value: formatDosType(boot.dosType))
                        InfoRow(label: "Checksum", value: String(format: "0x%08X", boot.checkSum))
                        InfoRow(label: "Root Block", value: "\(boot.rootBlock)")
                    } else {
                        ErrorRow(message: "Could not be read or is invalid.")
                    }
                }

                InspectorSection(header: "Root Block (Sector \(bootBlock?.rootBlock ?? 0))") {
                    if let root = rootBlock {
                        InfoRow(label: "Volume Name", value: AmigaDateFormatting.extractDiskName(from: root))
                        InfoRow(label: "Creation Date", value: AmigaDateFormatting.formatRootCreationDate(root))
                        InfoRow(label: "Access Days", value: "\(root.days)")
                        InfoRow(label: "Access Mins", value: "\(root.mins)")
                        InfoRow(label: "Access Ticks", value: "\(root.ticks)")
                    } else {
                        ErrorRow(message: "Could not be read or is invalid.")
                    }
                }
                Spacer()
            }
            .padding()
        }
    }

    private func formatDosType(_ dosType: (CChar, CChar, CChar, CChar)) -> String {
        let bytes = [dosType.0, dosType.1, dosType.2, 0]
        let flags = UInt8(bitPattern: dosType.3)
        let typeString = String(cString: bytes.map { UInt8(bitPattern: $0) })
        let suffix = ADFService.describeDosFlags(flags)
        return "\(typeString) (\(suffix))"
    }
}

private struct InspectorSection<Content: View>: View {
    let header: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(header)
                .font(.headline)
                .foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 5) {
                content
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4))
            .cornerRadius(8)
        }
    }
}

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label + ":")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 120, alignment: .trailing)

            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.primary)
        }
    }
}

private struct ErrorRow: View {
    let message: String

    var body: some View {
        HStack {
            Image(systemName: "xmark.octagon.fill")
                .foregroundColor(.red)
            Text(message)
                .foregroundColor(.red)
        }
        .padding(.vertical, 5)
    }
}
