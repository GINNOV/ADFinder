//
//  XCopyView.swift
//  ADFinder
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct XCopyView: View {
    @State private var engine = XCopyEngine()
    @State private var inspectedTrack: XCopyTrackInfo?
    @State private var isSourceTargeted = false
    @State private var isTargetTargeted = false
    @State private var isBatchTargeted = false

    private let activeDiskBridge = XCopyActiveDiskBridge.shared

    var body: some View {
        VStack(spacing: 8) {
            titleBar
            XCopyTrackGridView(
                trackStatuses: engine.trackStatuses,
                activeCylinder: engine.activeCylinder,
                activeHead: engine.activeHead,
                startCylinder: engine.clampedStartCylinder,
                endCylinder: engine.clampedEndCylinder,
                progress: engine.progressFraction,
                onSelectTrack: { cyl, head in
                    openInspector(cylinder: cyl, head: head)
                }
            )
            middleSection
            controlDeck
            statusFooter
        }
        .padding(10)
        .background(XCopyPalette.crtBlack)
        .frame(minWidth: 880, idealWidth: 920, minHeight: 690, idealHeight: 720)
        .navigationTitle("X-Copy Pro")
        .sheet(item: $inspectedTrack) { track in
            XCopyTrackInspectorSheet(
                track: track,
                diskName: engine.activeReport?.fileName ?? engine.sourceURL?.lastPathComponent ?? "DISK",
                loadHex: { sectorIndex in
                    engine.trackData(for: track, sectorIndex: sectorIndex)
                }
            )
        }
        .onAppear {
            consumePendingAutoLoad()
        }
        .onChange(of: activeDiskBridge.pendingAutoLoadURL) { _, _ in
            consumePendingAutoLoad()
        }
        .onDisappear {
            engine.stop()
        }
    }

    private func consumePendingAutoLoad() {
        guard let url = activeDiskBridge.pendingAutoLoadURL else { return }
        activeDiskBridge.pendingAutoLoadURL = nil
        engine.mode = .checkdisk
        engine.loadSource(url: url)
        engine.start()
    }

    // MARK: - Title Bar

    private var titleBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Rectangle().fill(XCopyPalette.amigaOrange).frame(width: 6, height: 18)
                    Text("X-COPY PRO")
                        .font(.system(size: 16, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.white)
                    Text("FOR ADFINDER")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.75))
                }

                Spacer()

                Text(diskBadgeText)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(XCopyPalette.crtBlack)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(engine.sourceReport == nil ? XCopyPalette.panelGray : XCopyPalette.trackGreen)

                XCopyBevelButton(
                    title: engine.audioEnabled ? "AUDIO: ON" : "AUDIO: OFF",
                    isSelected: engine.audioEnabled,
                    activeFill: XCopyPalette.amigaOrange,
                    selectedText: XCopyPalette.crtBlack,
                    fontSize: 10,
                    verticalPadding: 3
                ) {
                    engine.audioEnabled.toggle()
                }

                XCopyBevelButton(
                    title: "SPEED: \(engine.speed.rawValue)",
                    isSelected: engine.speed == .turbo,
                    activeFill: XCopyPalette.trackCyan,
                    selectedText: XCopyPalette.crtBlack,
                    fontSize: 10,
                    verticalPadding: 3
                ) {
                    engine.speed = (engine.speed == .classic) ? .turbo : .classic
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(XCopyPalette.amigaBlue)

            Rectangle().fill(XCopyPalette.amigaOrange).frame(height: 2)
        }
        .overlay(Rectangle().stroke(XCopyPalette.bevelLight.opacity(0.5), lineWidth: 1))
    }

    private var diskBadgeText: String {
        guard let report = engine.activeReport ?? engine.sourceReport else {
            return "NO DISK"
        }
        return report.isDOS
            ? "\(report.geometry.label) · \(report.filesystemLabel)"
            : "\(report.geometry.label) · NDOS"
    }

    // MARK: - Drive Bays / Batch Section

    @ViewBuilder
    private var middleSection: some View {
        if engine.mode == .batch {
            batchQueuePanel
        } else {
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    driveBay(
                        label: "DF0: SOURCE",
                        url: engine.sourceURL,
                        subtitle: engine.sourceReport?.summaryLine ?? "DROP .ADF IMAGE HERE",
                        isTargeted: $isSourceTargeted,
                        showUseOpenDisk: activeDiskBridge.activeADFURL != nil,
                        primaryButtonTitle: "LOAD…",
                        onPrimary: pickSourceFile,
                        onUseOpenDisk: {
                            if let url = activeDiskBridge.activeADFURL {
                                engine.loadSource(url: url)
                            }
                        },
                        onEject: engine.ejectSource,
                        onDropURLs: { urls in
                            if let first = urls.first {
                                engine.loadSource(url: first)
                            }
                        }
                    )

                    driveBay(
                        label: "DF1: TARGET",
                        url: engine.targetURL,
                        subtitle: targetSubtitle,
                        isTargeted: $isTargetTargeted,
                        showUseOpenDisk: false,
                        primaryButtonTitle: "SELECT…",
                        onPrimary: pickTargetFile,
                        onUseOpenDisk: nil,
                        onEject: engine.ejectTarget,
                        onDropURLs: { urls in
                            if let first = urls.first {
                                engine.loadTarget(url: first)
                            }
                        }
                    )
                }

                optionsStrip
            }
        }
    }

    private var targetSubtitle: String {
        if engine.mode == .checkdisk {
            return "NOT USED IN CHECKDISK"
        }
        if let url = engine.targetURL {
            return url.deletingLastPathComponent().lastPathComponent
        }
        return engine.mode == .diff ? "DROP .ADF TO COMPARE" : "SELECT OUTPUT .ADF"
    }

    private func driveBay(
        label: String,
        url: URL?,
        subtitle: String,
        isTargeted: Binding<Bool>,
        showUseOpenDisk: Bool,
        primaryButtonTitle: String,
        onPrimary: @escaping () -> Void,
        onUseOpenDisk: (() -> Void)?,
        onEject: @escaping () -> Void,
        onDropURLs: @escaping ([URL]) -> Void
    ) -> some View {
        XCopyBevelPanel(background: XCopyPalette.panelDark, inset: false, padding: 8) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(label)
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundStyle(XCopyPalette.amigaOrange)
                    Spacer()
                    if let onUseOpenDisk, showUseOpenDisk {
                        XCopyBevelButton(
                            title: "USE OPEN",
                            fontSize: 9,
                            verticalPadding: 2,
                            action: onUseOpenDisk
                        )
                    }
                    XCopyBevelButton(
                        title: primaryButtonTitle,
                        isDisabled: engine.isRunning,
                        fontSize: 9,
                        verticalPadding: 2,
                        action: onPrimary
                    )
                    if url != nil {
                        XCopyBevelButton(
                            title: "EJECT",
                            isDisabled: engine.isRunning,
                            fontSize: 9,
                            verticalPadding: 2,
                            action: onEject
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(url?.lastPathComponent ?? "— EMPTY —")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(url == nil ? XCopyPalette.trackIdleFg : .white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(subtitle)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(XCopyPalette.panelGray)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    XCopyBevelShape(
                        background: isTargeted.wrappedValue ? XCopyPalette.amigaBlue.opacity(0.45) : XCopyPalette.ledBg,
                        inset: true,
                        borderWidth: 2
                    )
                )
            }
        }
        .onDrop(of: [ContentView.adfUType, .fileURL], isTargeted: isTargeted) { providers in
            loadDroppedURLs(from: providers, completion: onDropURLs)
        }
    }

    private var optionsStrip: some View {
        XCopyBevelPanel(background: XCopyPalette.panelMid, inset: false, padding: 6) {
            HStack(spacing: 12) {
                // Cylinder range
                HStack(spacing: 4) {
                    Text("START")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(XCopyPalette.panelGray)
                    cylinderStepper(value: $engine.startCylinder)
                    Text("END")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(XCopyPalette.panelGray)
                    cylinderStepper(value: $engine.endCylinder)
                }
                .opacity(engine.mode == .dosCopy ? 0.45 : 1.0)
                .disabled(engine.mode == .dosCopy || engine.isRunning)

                Spacer()

                if engine.mode == .dosCopy || engine.mode == .format {
                    HStack(spacing: 6) {
                        Text("FS")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(XCopyPalette.panelGray)
                        ForEach(XCopyFilesystemOption.allCases) { opt in
                            if !(engine.mode == .format && opt == .same) {
                                XCopyBevelButton(
                                    title: opt.rawValue,
                                    isSelected: engine.targetFS == opt,
                                    isDisabled: engine.isRunning,
                                    fontSize: 9,
                                    verticalPadding: 2
                                ) {
                                    engine.targetFS = opt
                                }
                            }
                        }

                        if engine.targetFS != .same {
                            XCopyBevelButton(
                                title: "INTL",
                                isSelected: engine.targetIntl || engine.targetDirCache,
                                isDisabled: engine.isRunning || engine.targetDirCache,
                                fontSize: 9,
                                verticalPadding: 2
                            ) {
                                engine.targetIntl.toggle()
                            }
                            XCopyBevelButton(
                                title: "DC",
                                isSelected: engine.targetDirCache,
                                isDisabled: engine.isRunning,
                                fontSize: 9,
                                verticalPadding: 2
                            ) {
                                engine.targetDirCache.toggle()
                                if engine.targetDirCache { engine.targetIntl = true }
                            }
                        }

                        Text("DENS")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(XCopyPalette.panelGray)
                        ForEach(XCopyDensityOption.allCases) { opt in
                            if !(engine.mode == .format && opt == .same) {
                                XCopyBevelButton(
                                    title: opt.rawValue,
                                    isSelected: engine.targetDensity == opt,
                                    isDisabled: engine.isRunning,
                                    fontSize: 9,
                                    verticalPadding: 2
                                ) {
                                    engine.targetDensity = opt
                                }
                            }
                        }

                        Text("BB")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(XCopyPalette.panelGray)
                        ForEach(XCopyBootblockOption.allCases) { opt in
                            if !(engine.mode == .format && opt == .keep) {
                                XCopyBevelButton(
                                    title: opt.rawValue,
                                    isSelected: engine.targetBootblock == opt,
                                    isDisabled: engine.isRunning,
                                    fontSize: 9,
                                    verticalPadding: 2
                                ) {
                                    engine.targetBootblock = opt
                                }
                            }
                        }
                    }

                    if engine.mode == .format {
                        TextField("VOL", text: $engine.formatVolumeName)
                            .textFieldStyle(.plain)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .frame(width: 96)
                            .background(XCopyBevelShape(background: XCopyPalette.ledBg, inset: true, borderWidth: 1))
                    }
                } else {
                    Text("CLICK ANY TRACK CELL TO INSPECT SECTORS & HEX")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(XCopyPalette.panelGray)
                }
            }
        }
    }

    private func cylinderStepper(value: Binding<Int>) -> some View {
        HStack(spacing: 2) {
            XCopyBevelButton(title: "-", fontSize: 10, verticalPadding: 1) {
                value.wrappedValue = max(0, value.wrappedValue - 1)
            }
            Text(String(format: "%02d", value.wrappedValue))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(XCopyPalette.trackGreen)
                .frame(width: 28, height: 18)
                .background(XCopyBevelShape(background: XCopyPalette.ledBg, inset: true, borderWidth: 1))
            XCopyBevelButton(title: "+", fontSize: 10, verticalPadding: 1) {
                value.wrappedValue = min(79, value.wrappedValue + 1)
            }
        }
    }

    private var batchQueuePanel: some View {
        XCopyBevelPanel(background: XCopyPalette.panelDark, inset: false, padding: 8) {
            VStack(spacing: 6) {
                HStack {
                    Text("BATCH CHECKDISK QUEUE (\(engine.batchItems.count) DISKS)")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundStyle(XCopyPalette.amigaOrange)
                    Spacer()
                    XCopyBevelButton(title: "ADD DISKS…", isDisabled: engine.isRunning, fontSize: 9, verticalPadding: 2) {
                        pickBatchFiles()
                    }
                    XCopyBevelButton(title: "CLEAR", isDisabled: engine.isRunning || engine.batchItems.isEmpty, fontSize: 9, verticalPadding: 2) {
                        engine.clearBatch()
                    }
                }

                ZStack {
                    XCopyBevelShape(
                        background: isBatchTargeted ? XCopyPalette.amigaBlue.opacity(0.4) : XCopyPalette.ledBg,
                        inset: true,
                        borderWidth: 2
                    )
                    if engine.batchItems.isEmpty {
                        Text("DROP .ADF FILES OR FOLDERS HERE TO SCAN")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(XCopyPalette.trackIdleFg)
                    } else {
                        ScrollView {
                            VStack(spacing: 2) {
                                ForEach(engine.batchItems) { item in
                                    batchRow(item)
                                }
                            }
                            .padding(6)
                        }
                    }
                }
                .frame(height: 112)
            }
        }
        .onDrop(of: [ContentView.adfUType, .fileURL], isTargeted: $isBatchTargeted) { providers in
            loadDroppedURLs(from: providers) { urls in
                engine.addBatchURLs(urls)
            }
        }
    }

    private func batchRow(_ item: XCopyBatchItem) -> some View {
        let isSelected = engine.selectedBatchItemID == item.id
        return Button {
            engine.selectBatchItem(item)
        } label: {
            HStack(spacing: 8) {
                Text(item.url.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                switch item.state {
                case .pending:
                    Text("QUEUED").foregroundStyle(XCopyPalette.trackIdleFg)
                case .scanning:
                    Text("SCANNING...").foregroundStyle(XCopyPalette.trackAmber)
                case .completed(let report):
                    Text("\(report.geometry.label) \(report.filesystemLabel)  OK:\(report.okTrackCount) E:\(report.errorTrackCount)")
                        .foregroundStyle(report.errorTrackCount == 0 ? XCopyPalette.trackGreen : XCopyPalette.trackRed)
                case .failed(let msg):
                    Text("ERR: \(msg)").foregroundStyle(XCopyPalette.trackRed).lineLimit(1)
                }
            }
            .font(.system(size: 10, weight: isSelected ? .bold : .regular, design: .monospaced))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(isSelected ? XCopyPalette.amigaBlue.opacity(0.6) : Color.clear)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Control Deck

    private var controlDeck: some View {
        XCopyBevelPanel(background: XCopyPalette.panelDark, inset: false, padding: 8) {
            HStack(spacing: 6) {
                ForEach(XCopyMode.allCases) { mode in
                    XCopyBevelButton(
                        title: mode.rawValue,
                        isSelected: engine.mode == mode,
                        isDisabled: engine.isRunning,
                        activeFill: XCopyPalette.amigaBlue,
                        fontSize: 11,
                        verticalPadding: 7
                    ) {
                        engine.mode = mode
                        if mode == .format {
                            if engine.targetFS == .same { engine.targetFS = .ofs }
                            if engine.targetDensity == .same { engine.targetDensity = .dd }
                            if engine.targetBootblock == .keep { engine.targetBootblock = .standardDOS }
                        }
                    }
                }

                Spacer()

                XCopyBevelButton(
                    title: engine.verifyEnabled ? "VERIFY: ON" : "VERIFY: OFF",
                    isSelected: engine.verifyEnabled,
                    isDisabled: engine.isRunning || engine.mode == .checkdisk || engine.mode == .diff || engine.mode == .batch,
                    activeFill: XCopyPalette.trackCyan,
                    selectedText: XCopyPalette.crtBlack,
                    fontSize: 10,
                    verticalPadding: 7
                ) {
                    engine.verifyEnabled.toggle()
                }

                XCopyBevelButton(
                    title: "START",
                    isDisabled: engine.isRunning,
                    normalFill: XCopyPalette.trackGreen,
                    normalText: XCopyPalette.crtBlack,
                    fontSize: 12,
                    minWidth: 78,
                    verticalPadding: 7
                ) {
                    engine.start()
                }

                XCopyBevelButton(
                    title: "STOP",
                    isDisabled: !engine.isRunning,
                    normalFill: XCopyPalette.trackRed,
                    normalText: .white,
                    fontSize: 12,
                    minWidth: 68,
                    verticalPadding: 7
                ) {
                    engine.stop()
                }
            }
        }
    }

    // MARK: - Status Footer & Legend

    private var statusFooter: some View {
        VStack(spacing: 4) {
            HStack {
                Text(engine.statusLine)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(engine.errorCount > 0 ? XCopyPalette.trackRed : XCopyPalette.trackGreen)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer()
                Text("OK:\(engine.okCount)  EMPTY:\(engine.emptyCount)  NDOS:\(engine.ndosCount)  DIFF:\(engine.diffCount)  ERR:\(engine.errorCount)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(XCopyBevelShape(background: XCopyPalette.ledBg, inset: true, borderWidth: 2))

            HStack(spacing: 12) {
                legendItem(color: XCopyPalette.trackGreen, text: "0 OK")
                legendItem(color: XCopyPalette.trackTeal, text: "U EMPTY")
                legendItem(color: XCopyPalette.trackBlue, text: "N NDOS")
                legendItem(color: XCopyPalette.trackAmber, text: "D DIFF")
                legendItem(color: XCopyPalette.trackRed, text: "1 SIZE")
                legendItem(color: XCopyPalette.trackRed, text: "4 HDR CS")
                legendItem(color: XCopyPalette.trackRed, text: "6 DATA CS")
                legendItem(color: XCopyPalette.trackRed, text: "8 VERIFY")
                Spacer()
            }
            .padding(.horizontal, 4)
        }
    }

    private func legendItem(color: Color, text: String) -> some View {
        HStack(spacing: 4) {
            Rectangle().fill(color).frame(width: 9, height: 9)
                .overlay(Rectangle().stroke(Color.white.opacity(0.3), lineWidth: 0.5))
            Text(text)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(XCopyPalette.panelGray)
        }
    }

    // MARK: - Helpers

    private func openInspector(cylinder: Int, head: Int) {
        let idx = cylinder * 2 + head
        guard let report = engine.activeReport ?? engine.sourceReport,
              idx >= 0, idx < report.tracks.count else {
            return
        }
        var track = report.tracks[idx]
        if idx < engine.trackStatuses.count && engine.trackStatuses[idx] != .idle {
            track.status = engine.trackStatuses[idx]
        }
        inspectedTrack = track
    }

    private func pickSourceFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [ContentView.adfUType, .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Select source .adf disk image for DF0:"
        if panel.runModal() == .OK, let url = panel.url {
            engine.loadSource(url: url)
        }
    }

    private func pickTargetFile() {
        if engine.mode == .diff {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [ContentView.adfUType, .data]
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.message = "Select target .adf disk image to compare in DF1:"
            if panel.runModal() == .OK, let url = panel.url {
                engine.loadTarget(url: url)
            }
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [ContentView.adfUType]
            panel.nameFieldStringValue = suggestedTargetName()
            panel.message = "Choose destination .adf file for DF1:"
            if panel.runModal() == .OK, let url = panel.url {
                engine.loadTarget(url: url)
            }
        }
    }

    private func pickBatchFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [ContentView.adfUType, .folder]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "Select .adf images or folders to scan"
        if panel.runModal() == .OK {
            engine.addBatchURLs(panel.urls)
        }
    }

    private func suggestedTargetName() -> String {
        if engine.mode == .format {
            return "\(engine.formatVolumeName.isEmpty ? "XCopyDisk" : engine.formatVolumeName).adf"
        }
        if let src = engine.sourceURL {
            let base = src.deletingPathExtension().lastPathComponent
            return "\(base)_copy.adf"
        }
        return "copy.adf"
    }

    private func loadDroppedURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) -> Bool {
        let group = DispatchGroup()
        let box = LockedURLBox()
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url {
                        box.append(url)
                    }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            let urls = box.all()
            if !urls.isEmpty {
                completion(urls)
            }
        }
        return true
    }
}

private final class LockedURLBox: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }

    func all() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return urls
    }
}
