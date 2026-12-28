//
//  ConfirmationConfig.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/13/25.
//

import SwiftUI

struct ConfirmationConfig: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let imageName: String
    let confirmButtonTitle: String
    let showsForceToggle: Bool

    let action: (Bool) -> Void

    static func deleteEntries(entries: [AmigaEntry], action: @escaping (Bool) -> Void) -> ConfirmationConfig {
        let isSingle = entries.count == 1
        let title = isSingle
            ? "Delete \(entries[0].type == .directory ? "Folder" : "File")"
            : "Delete \(entries.count) Items"
        let message = isSingle
            ? "Are you sure you want to permanently delete \"\(entries[0].name)\"? This action cannot be undone."
            : "Are you sure you want to permanently delete \(entries.count) items? This action cannot be undone."
        let imageName = (isSingle && entries[0].type == .directory) ? "trash_folder" : "trash_file"

        return ConfirmationConfig(
            title: title,
            message: message,
            imageName: imageName,
            confirmButtonTitle: "Delete",
            showsForceToggle: true,
            action: action
        )
    }
}
