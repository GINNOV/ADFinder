//
//  UpdaterCommands.swift
//  ADFinder
//

import SwiftUI

struct CheckForUpdatesMenuItem: View {
    @ObservedObject private var updaterController: UpdaterController

    init(updaterController: UpdaterController) {
        self._updaterController = ObservedObject(wrappedValue: updaterController)
    }

    var body: some View {
        Button("Check for Updates…") {
            updaterController.checkForUpdates()
        }
        .disabled(!updaterController.canCheckForUpdates)
    }
}

struct UpdaterCommands: Commands {
    private let updaterController: UpdaterController

    init(updaterController: UpdaterController) {
        self.updaterController = updaterController
    }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesMenuItem(updaterController: updaterController)
        }
    }
}
