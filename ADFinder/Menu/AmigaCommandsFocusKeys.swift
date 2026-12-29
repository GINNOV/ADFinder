//
//  AmigaCommandsFocusKeys.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/14/25.
//

import SwiftUI

@MainActor
final class WindowCommandBridge: Equatable {
    var openDisk: (() -> Void)?
    var actions: DetailToolbar.Actions?

    func bind(openDisk: @escaping () -> Void) {
        self.openDisk = openDisk
    }

    func bind(actions: DetailToolbar.Actions) {
        self.actions = actions
    }

    nonisolated static func == (lhs: WindowCommandBridge, rhs: WindowCommandBridge) -> Bool {
        lhs === rhs
    }
}

struct WindowMenuState: Equatable {
    var hasOpenDisk: Bool = false
    var isDOSFilesystem: Bool = false
    var hasSelection: Bool = false
    var isSingleSelection: Bool = false
    var isSingleFileSelection: Bool = false
}

private struct WindowCommandBridgeKey: FocusedValueKey {
    typealias Value = WindowCommandBridge
}

private struct WindowMenuStateKey: FocusedValueKey {
    typealias Value = WindowMenuState
}

extension FocusedValues {
    var windowCommandBridge: WindowCommandBridge? {
        get { self[WindowCommandBridgeKey.self] }
        set { self[WindowCommandBridgeKey.self] = newValue }
    }

    var windowMenuState: WindowMenuState? {
        get { self[WindowMenuStateKey.self] }
        set { self[WindowMenuStateKey.self] = newValue }
    }
}
