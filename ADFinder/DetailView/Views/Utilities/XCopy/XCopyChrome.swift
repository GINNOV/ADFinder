//
//  XCopyChrome.swift
//  ADFinder
//

import SwiftUI

enum XCopyPalette {
    static let crtBlack = Color(red: 0.027, green: 0.031, blue: 0.051)       // #07080D
    static let panelGray = Color(red: 0.557, green: 0.580, blue: 0.659)      // #8E94A8
    static let panelMid = Color(red: 0.240, green: 0.262, blue: 0.330)       // #3D4354
    static let panelDark = Color(red: 0.169, green: 0.184, blue: 0.239)      // #2B2F3D
    static let bevelLight = Color(red: 0.902, green: 0.914, blue: 0.949)     // #E6E9F2
    static let bevelDark = Color(red: 0.114, green: 0.125, blue: 0.165)      // #1D202A
    static let amigaBlue = Color(red: 0.000, green: 0.333, blue: 0.667)      // #0055AA
    static let amigaOrange = Color(red: 1.000, green: 0.533, blue: 0.000)    // #FF8800
    static let trackGreen = Color(red: 0.000, green: 0.800, blue: 0.267)     // #00CC44
    static let trackRed = Color(red: 0.933, green: 0.133, blue: 0.133)       // #EE2222
    static let trackCyan = Color(red: 0.000, green: 0.800, blue: 1.000)      // #00CCFF
    static let trackBlue = Color(red: 0.169, green: 0.549, blue: 1.000)      // #2B8CFF
    static let trackAmber = Color(red: 1.000, green: 0.667, blue: 0.000)     // #FFAA00
    static let trackTeal = Color(red: 0.122, green: 0.337, blue: 0.400)      // #1F5666
    static let trackIdleBg = Color(red: 0.098, green: 0.110, blue: 0.149)    // #191C26
    static let trackIdleFg = Color(red: 0.431, green: 0.459, blue: 0.549)    // #6E758C
    static let ledBg = Color(red: 0.055, green: 0.063, blue: 0.086)          // #0E1016
}

struct XCopyBevelShape: View {
    var background: Color
    var inset: Bool = false
    var borderWidth: CGFloat = 2

    var body: some View {
        ZStack {
            Rectangle().fill(background)
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                let topLeft = inset ? XCopyPalette.bevelDark : XCopyPalette.bevelLight
                let bottomRight = inset ? XCopyPalette.bevelLight : XCopyPalette.bevelDark

                Path { p in
                    p.move(to: CGPoint(x: 0, y: h))
                    p.addLine(to: CGPoint(x: 0, y: 0))
                    p.addLine(to: CGPoint(x: w, y: 0))
                    p.addLine(to: CGPoint(x: w - borderWidth, y: borderWidth))
                    p.addLine(to: CGPoint(x: borderWidth, y: borderWidth))
                    p.addLine(to: CGPoint(x: borderWidth, y: h - borderWidth))
                    p.closeSubpath()
                }
                .fill(topLeft)

                Path { p in
                    p.move(to: CGPoint(x: w, y: 0))
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.addLine(to: CGPoint(x: borderWidth, y: h - borderWidth))
                    p.addLine(to: CGPoint(x: w - borderWidth, y: h - borderWidth))
                    p.addLine(to: CGPoint(x: w - borderWidth, y: borderWidth))
                    p.closeSubpath()
                }
                .fill(bottomRight)
            }
        }
    }
}

struct XCopyBevelPanel<Content: View>: View {
    var background: Color = XCopyPalette.panelDark
    var inset: Bool = false
    var padding: CGFloat = 8
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .background(XCopyBevelShape(background: background, inset: inset, borderWidth: 2))
    }
}

struct XCopyBevelButton: View {
    let title: String
    var isSelected: Bool = false
    var isDisabled: Bool = false
    var activeFill: Color = XCopyPalette.amigaBlue
    var normalFill: Color = XCopyPalette.panelGray
    var selectedText: Color = .white
    var normalText: Color = XCopyPalette.bevelDark
    var fontSize: CGFloat = 11
    var minWidth: CGFloat? = nil
    var verticalPadding: CGFloat = 5
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let fill: Color = {
            if isDisabled { return XCopyPalette.panelMid.opacity(0.6) }
            if isSelected { return activeFill }
            if isHovered { return normalFill.opacity(0.92) }
            return normalFill
        }()
        let fg: Color = {
            if isDisabled { return Color.white.opacity(0.35) }
            if isSelected { return selectedText }
            return normalText
        }()

        Button(action: action) {
            Text(title)
                .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                .foregroundStyle(fg)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, verticalPadding)
                .frame(minWidth: minWidth)
                .background(XCopyBevelShape(background: fill, inset: isSelected, borderWidth: 2))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { isHovered = $0 }
    }
}

struct XCopyTrackGridView: View {
    let trackStatuses: [XCopyTrackStatus]
    let activeCylinder: Int?
    let activeHead: Int?
    let startCylinder: Int
    let endCylinder: Int
    let progress: Double
    let onSelectTrack: (Int, Int) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 10)

    var body: some View {
        XCopyBevelPanel(background: XCopyPalette.panelDark, inset: true, padding: 8) {
            HStack(alignment: .center, spacing: 10) {
                sideMatrix(head: 0, title: "LOWER — HEAD 0 (00-79)")
                centerCylinderColumn
                sideMatrix(head: 1, title: "UPPER — HEAD 1 (00-79)")
            }
        }
    }

    private func sideMatrix(head: Int, title: String) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.white)
                Spacer()
                Circle()
                    .fill(activeHead == head ? XCopyPalette.amigaOrange : XCopyPalette.bevelDark)
                    .frame(width: 8, height: 8)
                    .overlay(Rectangle().stroke(XCopyPalette.bevelLight.opacity(0.4), lineWidth: 0.5))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(head == 0 ? XCopyPalette.amigaBlue : XCopyPalette.amigaBlue.opacity(0.85))

            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(0..<80, id: \.self) { cyl in
                    let idx = cyl * 2 + head
                    let status = idx < trackStatuses.count ? trackStatuses[idx] : .idle
                    let inRange = cyl >= startCylinder && cyl <= endCylinder
                    let isActive = (activeCylinder == cyl && activeHead == head)
                    XCopyTrackCell(
                        cylinder: cyl,
                        head: head,
                        status: status,
                        inRange: inRange,
                        isActive: isActive,
                        action: { onSelectTrack(cyl, head) }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var centerCylinderColumn: some View {
        VStack(spacing: 6) {
            Text("CYL")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(XCopyPalette.panelGray)

            Text(activeCylinder.map { String(format: "%02d", $0) } ?? "--")
                .font(.system(size: 20, weight: .heavy, design: .monospaced))
                .foregroundStyle(activeCylinder == nil ? XCopyPalette.trackIdleFg : XCopyPalette.amigaOrange)
                .frame(width: 44, height: 34)
                .background(XCopyBevelShape(background: XCopyPalette.ledBg, inset: true, borderWidth: 2))

            HStack(spacing: 4) {
                Text("L")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(activeHead == 0 ? XCopyPalette.crtBlack : XCopyPalette.trackIdleFg)
                    .frame(width: 18, height: 18)
                    .background(activeHead == 0 ? XCopyPalette.trackGreen : XCopyPalette.ledBg)
                Text("U")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(activeHead == 1 ? XCopyPalette.crtBlack : XCopyPalette.trackIdleFg)
                    .frame(width: 18, height: 18)
                    .background(activeHead == 1 ? XCopyPalette.trackGreen : XCopyPalette.ledBg)
            }

            // Vertical progress bar
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    Rectangle().fill(XCopyPalette.ledBg)
                    Rectangle()
                        .fill(XCopyPalette.trackGreen)
                        .frame(height: max(0, geo.size.height * CGFloat(progress)))
                }
                .overlay(Rectangle().stroke(XCopyPalette.bevelDark, lineWidth: 1))
            }
            .frame(width: 16, height: 150)

            Text("\(Int((progress * 100).rounded()))%")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(XCopyPalette.trackGreen)
        }
        .frame(width: 54)
    }
}

private struct XCopyTrackCell: View {
    let cylinder: Int
    let head: Int
    let status: XCopyTrackStatus
    let inRange: Bool
    let isActive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let colors = palette(for: status, isActive: isActive)
        Button(action: action) {
            VStack(spacing: 0) {
                Text(String(format: "%02d", cylinder))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(colors.fg.opacity(status == .idle ? 0.85 : 0.9))
                Text(status.glyph.isEmpty ? "·" : status.glyph)
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundStyle(colors.fg)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background(colors.bg)
            .opacity(inRange ? 1.0 : 0.35)
            .overlay(
                Rectangle()
                    .stroke(
                        isActive ? Color.white : (isHovered ? XCopyPalette.amigaOrange : XCopyPalette.bevelDark.opacity(0.8)),
                        lineWidth: isActive ? 2 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("CYL \(String(format: "%02d", cylinder)) HEAD \(head) [\(head == 0 ? "LOWER" : "UPPER")]: \(status.label)")
    }

    private func palette(for status: XCopyTrackStatus, isActive: Bool) -> (bg: Color, fg: Color) {
        if isActive {
            switch status {
            case .writing: return (XCopyPalette.amigaOrange, XCopyPalette.crtBlack)
            case .verifying: return (XCopyPalette.trackCyan, XCopyPalette.crtBlack)
            default: return (XCopyPalette.trackAmber, XCopyPalette.crtBlack)
            }
        }
        switch status {
        case .idle: return (XCopyPalette.trackIdleBg, XCopyPalette.trackIdleFg)
        case .reading: return (XCopyPalette.trackAmber, XCopyPalette.crtBlack)
        case .writing: return (XCopyPalette.amigaOrange, XCopyPalette.crtBlack)
        case .verifying: return (XCopyPalette.trackCyan, XCopyPalette.crtBlack)
        case .ok: return (XCopyPalette.trackGreen, XCopyPalette.crtBlack)
        case .empty: return (XCopyPalette.trackTeal, Color.white.opacity(0.85))
        case .ndos: return (XCopyPalette.trackBlue, .white)
        case .differs: return (XCopyPalette.trackAmber, XCopyPalette.crtBlack)
        case .error: return (XCopyPalette.trackRed, .white)
        }
    }
}

struct XCopyTrackInspectorSheet: View {
    let track: XCopyTrackInfo
    let diskName: String
    let loadHex: (Int?) -> Data?
    @Environment(\.dismiss) private var dismiss

    @State private var hexPayload: HexPayload?

    private struct HexPayload: Identifiable {
        let id = UUID()
        let title: String
        let data: Data
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("TRACK INSPECTOR — CYL \(String(format: "%02d", track.cylinder)) HEAD \(track.head) [\(track.head == 0 ? "LOWER" : "UPPER")]")
                    .font(.system(size: 13, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.white)
                Spacer()
                Text(track.status.label)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(statusForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(statusBackground)
            }
            .padding(8)
            .background(XCopyPalette.amigaBlue)

            HStack {
                Text("DISK: \(diskName)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(XCopyPalette.panelGray)
                Spacer()
                if let first = track.sectors.first, let last = track.sectors.last {
                    Text("SECTORS \(first.sectorIndex)–\(last.sectorIndex) (\(track.sectors.count) SECTORS)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(XCopyPalette.panelGray)
                }
            }

            XCopyBevelPanel(background: XCopyPalette.ledBg, inset: true, padding: 6) {
                VStack(spacing: 2) {
                    HStack(spacing: 8) {
                        Text("SEC").frame(width: 48, alignment: .trailing)
                        Text("ALLOC").frame(width: 46, alignment: .center)
                        Text("TYPE").frame(width: 72, alignment: .leading)
                        Text("OWNER").frame(maxWidth: .infinity, alignment: .leading)
                        Text("STATUS").frame(width: 84, alignment: .leading)
                        Text("").frame(width: 46)
                    }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(XCopyPalette.amigaOrange)
                    .padding(.bottom, 4)

                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(track.sectors) { sector in
                                HStack(spacing: 8) {
                                    Text(String(format: "%04d", sector.sectorIndex))
                                        .frame(width: 48, alignment: .trailing)
                                    Text(sector.allocated ? "USED" : "FREE")
                                        .foregroundStyle(sector.allocated ? XCopyPalette.trackGreen : XCopyPalette.trackIdleFg)
                                        .frame(width: 46, alignment: .center)
                                    Text(sector.kind.rawValue)
                                        .frame(width: 72, alignment: .leading)
                                    Text(sector.ownerPath ?? "—")
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Text(sectorStatusText(sector))
                                        .foregroundStyle(sectorStatusColor(sector))
                                        .frame(width: 84, alignment: .leading)
                                    XCopyBevelButton(
                                        title: "HEX",
                                        fontSize: 9,
                                        verticalPadding: 2
                                    ) {
                                        if let data = loadHex(sector.sectorIndex) {
                                            hexPayload = HexPayload(
                                                title: "\(diskName) — Sector \(sector.sectorIndex)",
                                                data: data
                                            )
                                        }
                                    }
                                    .frame(width: 46)
                                }
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.vertical, 2)
                                .padding(.horizontal, 4)
                                .background(sector.errorCode != nil ? XCopyPalette.trackRed.opacity(0.22) : (sector.differsFromTarget ? XCopyPalette.trackAmber.opacity(0.2) : Color.clear))
                            }
                        }
                    }
                    .frame(maxHeight: 320)
                }
            }

            HStack {
                XCopyBevelButton(title: "VIEW TRACK HEX") {
                    if let data = loadHex(nil) {
                        hexPayload = HexPayload(
                            title: "\(diskName) — Cyl \(String(format: "%02d", track.cylinder)) Head \(track.head)",
                            data: data
                        )
                    }
                }
                Spacer()
                XCopyBevelButton(title: "CLOSE", activeFill: XCopyPalette.amigaBlue) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
        .frame(
            minWidth: 660,
            maxWidth: .infinity,
            minHeight: 420,
            maxHeight: .infinity,
            alignment: .top
        )
        .background(XCopyPalette.crtBlack)
        .sheet(item: $hexPayload) { payload in
            FileHexView(fileName: payload.title, data: payload.data)
        }
    }

    private func sectorStatusText(_ sector: XCopySectorInfo) -> String {
        if sector.differsFromTarget { return "DIFF" }
        if let err = sector.errorCode { return "ERR \(err.rawValue)" }
        if sector.checksumValid == true { return "OK" }
        if sector.checksumValid == false { return "BAD CSUM" }
        return sector.kind == .empty ? "EMPTY" : "OK"
    }

    private func sectorStatusColor(_ sector: XCopySectorInfo) -> Color {
        if sector.differsFromTarget { return XCopyPalette.trackAmber }
        if sector.errorCode != nil || sector.checksumValid == false { return XCopyPalette.trackRed }
        if sector.kind == .empty { return XCopyPalette.trackIdleFg }
        return XCopyPalette.trackGreen
    }

    private var statusBackground: Color {
        switch track.status {
        case .ok: return XCopyPalette.trackGreen
        case .empty: return XCopyPalette.trackTeal
        case .ndos: return XCopyPalette.trackBlue
        case .differs: return XCopyPalette.trackAmber
        case .error: return XCopyPalette.trackRed
        default: return XCopyPalette.panelMid
        }
    }

    private var statusForeground: Color {
        switch track.status {
        case .ok, .differs: return XCopyPalette.crtBlack
        default: return .white
        }
    }
}

// MARK: - Classic X-Copy Pro Artwork Banner

enum XCopyArtworkGlyphs {
    static let height = 7

    static let matrix: [Character: [String]] = [
        "X": [
            "##...##",
            ".##.##.",
            "..###..",
            "..###..",
            "..###..",
            ".##.##.",
            "##...##"
        ],
        "-": [
            "....",
            "....",
            "....",
            "####",
            "....",
            "....",
            "...."
        ],
        "C": [
            ".####.",
            "##..##",
            "##....",
            "##....",
            "##....",
            "##..##",
            ".####."
        ],
        "O": [
            ".####.",
            "##..##",
            "##..##",
            "##..##",
            "##..##",
            "##..##",
            ".####."
        ],
        "P": [
            "#####.",
            "##..##",
            "##..##",
            "#####.",
            "##....",
            "##....",
            "##...."
        ],
        "Y": [
            "##..##",
            "##..##",
            ".####.",
            "..##..",
            "..##..",
            "..##..",
            "..##.."
        ],
        "R": [
            "#####.",
            "##..##",
            "##..##",
            "#####.",
            "##.##.",
            "##..##",
            "##..##"
        ],
        " ": [
            "...",
            "...",
            "...",
            "...",
            "...",
            "...",
            "..."
        ]
    ]

    static func rows(for character: Character) -> [String]? {
        matrix[character]
    }

    static func pixelWidth(of text: String, spacing: Int = 1) -> Int {
        let chars = Array(text)
        guard !chars.isEmpty else { return 0 }
        var total = 0
        for (index, ch) in chars.enumerated() {
            if let rows = matrix[ch], let first = rows.first {
                total += first.count
                if index < chars.count - 1 {
                    total += spacing
                }
            }
        }
        return total
    }
}

struct XCopyArtworkBanner: View {
    let diskBadgeText: String
    let hasDisk: Bool
    let isRunning: Bool
    let audioEnabled: Bool
    let speed: XCopySpeed
    let onToggleAudio: () -> Void
    let onToggleSpeed: () -> Void

    private static let backdropNavy = Color(red: 0.03, green: 0.06, blue: 0.16)
    private static let deepShadow = Color(red: 0.35, green: 0.08, blue: 0.04)

    var body: some View {
        VStack(spacing: 0) {
            copperRasterBar(reversed: false)

            ZStack {
                Self.backdropNavy

                // Subtle CRT horizontal scanlines (2pt pitch)
                Canvas { context, size in
                    var y: CGFloat = 1
                    while y < size.height {
                        context.fill(
                            Path(CGRect(x: 0, y: y, width: size.width, height: 1)),
                            with: .color(Color.black.opacity(0.28))
                        )
                        y += 2
                    }
                }

                HStack(spacing: 14) {
                    XCopyFloppyDiskArtwork(hasDisk: hasDisk, isRunning: isRunning)
                        .frame(width: 48, height: 44)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .center, spacing: 10) {
                            XCopyPixelLogoView(
                                text: "X-COPY",
                                pixelSize: 4,
                                faceColors: Self.chromeSheen
                            )

                            XCopyPixelLogoView(
                                text: "PRO",
                                pixelSize: 3,
                                faceColors: Self.goldSheen
                            )
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color(red: 0.12, green: 0.06, blue: 0.02))
                            .overlay(
                                Rectangle()
                                    .stroke(XCopyPalette.amigaOrange, lineWidth: 2)
                            )
                        }

                        Text("CACHET-STYLE TRACK COPIER  ·  AMIGA DOS / NDOS")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(XCopyPalette.panelGray)
                            .tracking(0.8)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 6) {
                        Text(diskBadgeText)
                            .font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .foregroundStyle(XCopyPalette.crtBlack)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(hasDisk ? XCopyPalette.trackGreen : XCopyPalette.panelGray)
                            .overlay(
                                Rectangle()
                                    .stroke(Color.white.opacity(0.35), lineWidth: 1)
                            )

                        HStack(spacing: 6) {
                            XCopyBevelButton(
                                title: audioEnabled ? "AUDIO: ON" : "AUDIO: OFF",
                                isSelected: audioEnabled,
                                activeFill: XCopyPalette.amigaOrange,
                                selectedText: XCopyPalette.crtBlack,
                                fontSize: 10,
                                verticalPadding: 3,
                                action: onToggleAudio
                            )

                            XCopyBevelButton(
                                title: "SPEED: \(speed.rawValue)",
                                isSelected: speed == .turbo,
                                activeFill: XCopyPalette.trackCyan,
                                selectedText: XCopyPalette.crtBlack,
                                fontSize: 10,
                                verticalPadding: 3,
                                action: onToggleSpeed
                            )
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .frame(minHeight: 70, maxHeight: 78)

            copperRasterBar(reversed: true)
        }
        .background(XCopyPalette.crtBlack)
        .overlay(
            Rectangle()
                .stroke(XCopyPalette.bevelLight.opacity(0.6), lineWidth: 1)
        )
    }

    private func copperRasterBar(reversed: Bool) -> some View {
        let colors: [Color] = [
            Color(red: 0.00, green: 0.14, blue: 0.36),
            XCopyPalette.amigaBlue,
            XCopyPalette.trackCyan,
            Color.white.opacity(0.9),
            XCopyPalette.amigaOrange,
            Color(red: 0.45, green: 0.14, blue: 0.00)
        ]
        let ordered = reversed ? colors.reversed() : colors
        return VStack(spacing: 0) {
            ForEach(Array(ordered.enumerated()), id: \.offset) { _, color in
                Rectangle()
                    .fill(color)
                    .frame(height: 1)
            }
        }
    }

    private static let chromeSheen: [Color] = [
        Color(red: 1.00, green: 1.00, blue: 1.00),
        Color(red: 0.85, green: 0.96, blue: 1.00),
        Color(red: 0.65, green: 0.86, blue: 1.00),
        Color(red: 0.88, green: 0.92, blue: 0.98),
        Color(red: 0.60, green: 0.72, blue: 0.88),
        Color(red: 0.44, green: 0.56, blue: 0.74),
        Color(red: 0.32, green: 0.42, blue: 0.60)
    ]

    private static let goldSheen: [Color] = [
        Color(red: 1.00, green: 0.98, blue: 0.82),
        Color(red: 1.00, green: 0.86, blue: 0.38),
        Color(red: 1.00, green: 0.70, blue: 0.16),
        Color(red: 1.00, green: 0.58, blue: 0.06),
        Color(red: 1.00, green: 0.50, blue: 0.00),
        Color(red: 0.90, green: 0.36, blue: 0.00),
        Color(red: 0.74, green: 0.24, blue: 0.00)
    ]
}

private struct XCopyPixelLogoView: View {
    let text: String
    let pixelSize: CGFloat
    let faceColors: [Color]

    private let spacing = 1
    private let deepShadow = Color(red: 0.35, green: 0.08, blue: 0.04)

    var body: some View {
        let gridWidth = CGFloat(XCopyArtworkGlyphs.pixelWidth(of: text, spacing: spacing))
        let totalWidth = gridWidth * pixelSize + 2
        let totalHeight = CGFloat(XCopyArtworkGlyphs.height) * pixelSize + 2

        Canvas { context, _ in
            var points: [(x: Int, y: Int)] = []
            var cursorX = 0
            let chars = Array(text)
            for (index, ch) in chars.enumerated() {
                guard let rows = XCopyArtworkGlyphs.rows(for: ch), let first = rows.first else { continue }
                for (rowIdx, row) in rows.enumerated() {
                    for (colIdx, cell) in row.enumerated() where cell == "#" {
                        points.append((cursorX + colIdx, rowIdx))
                    }
                }
                cursorX += first.count
                if index < chars.count - 1 {
                    cursorX += spacing
                }
            }

            // Pass 1: Deep drop shadow (+2, +2)
            for pt in points {
                let rect = CGRect(
                    x: CGFloat(pt.x) * pixelSize + 2,
                    y: CGFloat(pt.y) * pixelSize + 2,
                    width: pixelSize,
                    height: pixelSize
                )
                context.fill(Path(rect), with: .color(deepShadow))
            }

            // Pass 2: Extruded 3D bevel (+1, +1)
            for pt in points {
                let rect = CGRect(
                    x: CGFloat(pt.x) * pixelSize + 1,
                    y: CGFloat(pt.y) * pixelSize + 1,
                    width: pixelSize,
                    height: pixelSize
                )
                context.fill(Path(rect), with: .color(XCopyPalette.amigaOrange))
            }

            // Pass 3: Foreground face with vertical raster sheen
            for pt in points {
                let color = faceColors[min(pt.y, faceColors.count - 1)]
                let rect = CGRect(
                    x: CGFloat(pt.x) * pixelSize,
                    y: CGFloat(pt.y) * pixelSize,
                    width: pixelSize,
                    height: pixelSize
                )
                context.fill(Path(rect), with: .color(color))
            }
        }
        .frame(width: totalWidth, height: totalHeight)
    }
}

private struct XCopyFloppyDiskArtwork: View {
    let hasDisk: Bool
    let isRunning: Bool

    var body: some View {
        Canvas { context, size in
            let cols: CGFloat = 16
            let rows: CGFloat = 15
            let px = floor(min(size.width / cols, size.height / rows))
            let originX = floor((size.width - cols * px) / 2)
            let originY = floor((size.height - rows * px) / 2)

            func fillCell(_ x: Int, _ y: Int, _ w: Int = 1, _ h: Int = 1, _ color: Color) {
                let rect = CGRect(
                    x: originX + CGFloat(x) * px,
                    y: originY + CGFloat(y) * px,
                    width: CGFloat(w) * px,
                    height: CGFloat(h) * px
                )
                context.fill(Path(rect), with: .color(color))
            }

            // Drop shadow
            fillCell(2, 1, 13, 14, Color.black.opacity(0.65))
            fillCell(1, 2, 14, 13, Color.black.opacity(0.65))

            // Outer chamfered cobalt/charcoal floppy shell
            let shellBase = Color(red: 0.16, green: 0.22, blue: 0.34)
            let shellHighlight = Color(red: 0.32, green: 0.42, blue: 0.60)
            let shellDark = Color(red: 0.08, green: 0.11, blue: 0.18)

            fillCell(1, 0, 12, 1, shellHighlight)
            fillCell(1, 1, 13, 13, shellBase)
            fillCell(1, 1, 1, 13, shellHighlight)
            fillCell(1, 13, 13, 1, shellDark)
            fillCell(13, 1, 1, 13, shellDark)

            // Write-protect notch (bottom-left)
            fillCell(2, 11, 1, 1, XCopyPalette.crtBlack)

            // Metallic sliding shutter
            let shutterLight = Color(red: 0.88, green: 0.91, blue: 0.96)
            let shutterMid = Color(red: 0.68, green: 0.72, blue: 0.80)
            fillCell(4, 0, 7, 5, shutterMid)
            fillCell(4, 0, 7, 1, shutterLight)
            fillCell(4, 0, 1, 5, shutterLight)
            // Vertical dark slot inside shutter
            fillCell(8, 1, 2, 3, Color(red: 0.09, green: 0.11, blue: 0.16))

            // Cream/white bottom label
            let labelCream = Color(red: 0.95, green: 0.94, blue: 0.89)
            fillCell(3, 7, 9, 6, labelCream)
            // Amiga orange and blue ruled stripes on label
            fillCell(3, 7, 9, 1, XCopyPalette.amigaOrange)
            fillCell(4, 9, 7, 1, XCopyPalette.amigaBlue)
            fillCell(4, 11, 5, 1, Color(red: 0.45, green: 0.50, blue: 0.60))

            // Active status LED dot
            let ledColor: Color = isRunning
                ? XCopyPalette.amigaOrange
                : (hasDisk ? XCopyPalette.trackGreen : XCopyPalette.trackIdleFg)
            fillCell(11, 11, 1, 1, ledColor)
        }
    }
}
