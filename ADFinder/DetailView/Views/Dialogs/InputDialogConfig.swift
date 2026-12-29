//
//  InputDialogConfig.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/14/25.
//

import SwiftUI

struct InputDialogConfig: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let imageName: String
    let prompt: String
    let initialText: String
    let confirmButtonTitle: String
    let allowEmpty: Bool
    let action: (String) -> Void

    init(
        title: String,
        message: String,
        imageName: String,
        prompt: String,
        initialText: String,
        confirmButtonTitle: String,
        allowEmpty: Bool = false,
        action: @escaping (String) -> Void
    ) {
        self.title = title
        self.message = message
        self.imageName = imageName
        self.prompt = prompt
        self.initialText = initialText
        self.confirmButtonTitle = confirmButtonTitle
        self.allowEmpty = allowEmpty
        self.action = action
    }
}
