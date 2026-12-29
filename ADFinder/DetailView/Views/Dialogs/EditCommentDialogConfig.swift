//
//  EditCommentDialogConfig.swift
//  ADFinder
//

import Foundation

struct EditCommentDialogConfig {
    static func config(for entry: AmigaEntry, action: @escaping (String) -> Void) -> InputDialogConfig {
        InputDialogConfig(
            title: "Edit Comment",
            message: "Set or clear the AmigaDOS filenote for \"\(entry.name)\" (max 79 characters).",
            imageName: "text.bubble.fill.SFSymbol",
            prompt: "Comment",
            initialText: entry.comment,
            confirmButtonTitle: "Save",
            allowEmpty: true,
            action: action
        )
    }
}
