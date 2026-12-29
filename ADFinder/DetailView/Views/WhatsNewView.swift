//
//  WhatsNewView.swift
//  ADFinder
//
//  Created by Mario Esposito on 7/9/25.
//

import SwiftUI

struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss
    var onClose: (() -> Void)? = nil
    @AppStorage("dontShowWhatsNew") private var dontShowWhatsNew = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("What's New in This Release")
                .font(.largeTitle)
                .fontWeight(.bold)
                .padding(.bottom, 10)

            VStack(alignment: .leading, spacing: 15) {
                FeatureView(
                    title: "🔎 Rich File Table, Search & Breadcrumbs",
                    description: "Sort by name, flags, size, date, or comment. Jump or drop items onto breadcrumb folders, and filter the current folder or search the whole disk."
                )

                FeatureView(
                    title: "🛡️ Bootblock Manager & Integrity Check",
                    description: "Inspect, dump, or install standard and custom bootblocks on DD/HD floppies, and verify volume integrity in one click."
                )

                FeatureView(
                    title: "💿 HD Floppies, Multi-Partition HDFs & Folder Tools",
                    description: "Create 1.76 MB HD floppies, switch RDB HDF partitions from the sidebar, build disk images from folders, or extract an entire disk."
                )

                FeatureView(
                    title: "✨ Drag-Out, Text Files, Filenotes & Open With",
                    description: "Drag entries straight to Finder, create text files, edit Amiga filenotes, enjoy modal dialogs, and open .adf/.hdf files from Finder's Open With menu."
                )
            }

            Spacer()

            HStack {
                Toggle("Don't show this message again", isOn: $dontShowWhatsNew)
                Spacer()
                Button("Dismiss") {
                    if let onClose {
                        onClose()
                    } else {
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(30)
        .frame(width: 450, height: 400)
    }
}

struct FeatureView: View {
    let title: String
    let description: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•")
                .font(.title)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .fontWeight(.semibold)
                    .multilineTextAlignment(.leading)
                Text(description)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

#Preview {
    WhatsNewView()
}
