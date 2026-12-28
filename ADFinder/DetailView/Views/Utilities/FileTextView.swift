//
//  FileTextView.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/14/25.
//

import SwiftUI

struct FileTextView: View {
    let fileName: String

    @Binding var textContent: String
    @Binding var saveErrorMessage: String?
    @Environment(\.dismiss) var dismiss

    let onSave: () -> Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Editing: \(fileName)")
                    .font(.headline)
                    .padding()
                Spacer()
                Button("Cancel") {
                    saveErrorMessage = nil
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .padding()
                Button("Save") {
                    if onSave() {
                        dismiss()
                    }
                }
                .keyboardShortcut("s", modifiers: .command)
                .padding()
            }
            .background(.thinMaterial)

            if let errorMessage = saveErrorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.red)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundColor(.red)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.1))
            }

            Divider()

            TextEditor(text: $textContent)
                .font(.system(.body, design: .monospaced))
                .padding(5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 600, minHeight: 400)
    }
}
