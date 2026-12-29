//
//  NewFileDialogConfig.swift
//  ADFinder
//

import Foundation

struct NewFileDialogConfig {
    static func config(action: @escaping (String) -> Void) -> InputDialogConfig {
        InputDialogConfig(
            title: "New Text File",
            message: "Enter a name for the new AmigaDOS text file (max 30 characters).",
            imageName: "doc.badge.plus.SFSymbol",
            prompt: "File Name",
            initialText: "Untitled.txt",
            confirmButtonTitle: "Create",
            allowEmpty: false,
            action: action
        )
    }
}
