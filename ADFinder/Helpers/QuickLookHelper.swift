//
//  QuickLookHelper.swift
//  ADFinder
//
//  Created by Mario Esposito on 7/9/25.
//

import AppKit
import Quartz

// Manages the temporary preview file URL and cleans up when the panel is closed.
class QuickLookHelper: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {

    private(set) var previewItemURL: URL?
    private var cleanupDirectory: URL?

    func setPreviewItem(url: URL, cleanupDirectory: URL?) {
        cleanupCurrentItem()
        self.previewItemURL = url
        self.cleanupDirectory = cleanupDirectory
    }

    private func cleanupCurrentItem() {
        if let dir = cleanupDirectory {
            try? FileManager.default.removeItem(at: dir)
            cleanupDirectory = nil
            previewItemURL = nil
        } else if let url = previewItemURL {
            try? FileManager.default.removeItem(at: url)
            previewItemURL = nil
        }
    }

    deinit {
        cleanupCurrentItem()
    }

    // MARK: - QLPreviewPanelDataSource

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewItemURL == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        guard let url = previewItemURL else { return nil }
        return url as QLPreviewItem
    }

    // MARK: - QLPreviewPanelDelegate

    func previewPanelWillClose(_ panel: QLPreviewPanel!) {
        cleanupCurrentItem()
    }
}
