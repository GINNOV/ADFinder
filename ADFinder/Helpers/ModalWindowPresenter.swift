//
//  ModalWindowPresenter.swift
//  ADFinder
//

import AppKit
import SwiftUI

@MainActor
enum ModalWindowPresenter {
    private final class WindowDelegate: NSObject, NSWindowDelegate {
        func windowWillClose(_ notification: Notification) {
            NSApp.stopModal()
        }
    }

    static func present<Content: View>(
        title: String,
        @ViewBuilder content: (_ dismiss: @escaping () -> Void) -> Content
    ) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false

        let delegate = WindowDelegate()
        window.delegate = delegate

        let closeAction: () -> Void = { [weak window] in
            window?.close()
        }

        let hostingView = NSHostingView(rootView: content(closeAction))
        hostingView.setFrameSize(hostingView.fittingSize)
        window.setContentSize(hostingView.fittingSize)
        window.contentView = hostingView
        window.center()

        NSApp.activate(ignoringOtherApps: true)
        _ = withExtendedLifetime(delegate) {
            NSApp.runModal(for: window)
        }
        window.delegate = nil
    }
}
