//
//  WhatsNewView.swift
//  ADFinder
//
//  Created by Mario Esposito on 7/9/25.
//

import SwiftUI

struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss
    var onClose: (() -> Void)? = nil
    @AppStorage("dontShowWhatsNew") private var dontShowWhatsNew = false

    private let releases: [ChangelogRelease]
    private let timelineReleases: [ChangelogRelease]
    @State private var selectedVersion: String?
    @State private var hoveredVersion: String?

    init(onClose: (() -> Void)? = nil, releases: [ChangelogRelease]? = nil) {
        self.onClose = onClose
        let loaded = releases ?? ChangelogParser.loadBundledReleases()
        self.releases = loaded
        self.timelineReleases = Array(loaded.reversed())
        let currentAppVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        _selectedVersion = State(
            initialValue: ChangelogParser.defaultSelectedVersion(
                in: loaded,
                currentAppVersion: currentAppVersion
            )
        )
    }

    private var selectedIndex: Int? {
        guard let selectedVersion else { return nil }
        return timelineReleases.firstIndex(where: { $0.version == selectedVersion })
    }

    private var selectedRelease: ChangelogRelease? {
        guard let selectedIndex else { return nil }
        return timelineReleases[selectedIndex]
    }

    private var latestVersion: String? {
        releases.first?.version
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            if timelineReleases.isEmpty {
                emptyState
            } else {
                timelineBar
                releaseNotesPane
            }

            HStack {
                Toggle("Don't show this message again", isOn: $dontShowWhatsNew)
                Spacer()
                Button("Dismiss") {
                    if let onClose {
                        onClose()
                    } else {
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 620, height: 500)
        .focusable()
        .onKeyPress(.leftArrow) {
            stepRelease(by: -1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            stepRelease(by: 1)
            return .handled
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("What's New in ADFinder")
                .font(.title2)
                .fontWeight(.bold)

            Spacer()

            if let release = selectedRelease {
                HStack(spacing: 8) {
                    Text("v\(release.version)")
                        .font(.headline)
                        .monospacedDigit()

                    if release.version == latestVersion {
                        Text("Latest")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.16), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }

                    if let formattedDate = release.formattedDate {
                        Text(formattedDate)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var timelineBar: some View {
        HStack(spacing: 6) {
            Button {
                stepRelease(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .disabled((selectedIndex ?? 0) <= 0)
            .help("Previous release")

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(Array(timelineReleases.enumerated()), id: \.element.id) { index, release in
                            timelineNode(
                                for: release,
                                isFirst: index == 0,
                                isLast: index == timelineReleases.count - 1
                            )
                            .id(release.version)
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 4)
                }
                .onAppear {
                    if let selectedVersion {
                        proxy.scrollTo(selectedVersion, anchor: .center)
                    }
                }
                .onChange(of: selectedVersion) { _, newValue in
                    guard let newValue else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(newValue, anchor: .center)
                    }
                }
            }

            Button {
                stepRelease(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .disabled({
                guard let idx = selectedIndex else { return true }
                return idx >= timelineReleases.count - 1
            }())
            .help("Next release")
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
        )
    }

    private func timelineNode(
        for release: ChangelogRelease,
        isFirst: Bool,
        isLast: Bool
    ) -> some View {
        let isSelected = release.version == selectedVersion
        let isHovered = release.version == hoveredVersion
        let dotSize: CGFloat = release.isMilestone ? 13 : 9

        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                selectedVersion = release.version
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(isFirst ? Color.clear : Color(nsColor: .separatorColor))
                            .frame(height: 2)
                        Rectangle()
                            .fill(isLast ? Color.clear : Color(nsColor: .separatorColor))
                            .frame(height: 2)
                    }

                    if isSelected {
                        Circle()
                            .fill(Color.accentColor.opacity(0.22))
                            .frame(width: dotSize + 12, height: dotSize + 12)
                    } else if isHovered {
                        Circle()
                            .fill(Color.primary.opacity(0.09))
                            .frame(width: dotSize + 10, height: dotSize + 10)
                    }

                    Circle()
                        .fill(dotFillColor(isSelected: isSelected, isMilestone: release.isMilestone))
                        .frame(width: dotSize, height: dotSize)
                        .overlay(
                            Circle()
                                .stroke(
                                    isSelected
                                        ? Color.accentColor
                                        : (release.isMilestone ? Color.primary.opacity(0.35) : Color.secondary.opacity(0.35)),
                                    lineWidth: isSelected ? 1.5 : 1
                                )
                        )
                }
                .frame(height: 26)

                Text("v\(release.version)")
                    .font(.caption.monospacedDigit())
                    .fontWeight(isSelected || release.isMilestone ? .semibold : .regular)
                    .foregroundStyle(isSelected ? Color.accentColor : (release.isMilestone ? .primary : .secondary))
                    .lineLimit(1)
            }
            .frame(width: 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoveredVersion = inside ? release.version : (hoveredVersion == release.version ? nil : hoveredVersion)
        }
        .help(tooltipText(for: release))
        .accessibilityLabel("Version \(release.version)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func dotFillColor(isSelected: Bool, isMilestone: Bool) -> Color {
        if isSelected {
            return .accentColor
        }
        return isMilestone ? Color.primary.opacity(0.65) : Color.secondary.opacity(0.45)
    }

    private func tooltipText(for release: ChangelogRelease) -> String {
        if let formattedDate = release.formattedDate {
            return "v\(release.version) — \(formattedDate)"
        }
        return "v\(release.version)"
    }

    private var releaseNotesPane: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Color.clear
                        .frame(height: 0)
                        .id("notes-top")

                    if let release = selectedRelease {
                        ForEach(release.items) { entry in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(alignment: .top, spacing: 10) {
                                    Circle()
                                        .fill(Color.accentColor.opacity(0.75))
                                        .frame(width: 5, height: 5)
                                        .padding(.top, 6)

                                    markdownText(entry.text)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .textSelection(.enabled)
                                }

                                if !entry.subItems.isEmpty {
                                    VStack(alignment: .leading, spacing: 5) {
                                        ForEach(Array(entry.subItems.enumerated()), id: \.offset) { idx, subItem in
                                            HStack(alignment: .top, spacing: 6) {
                                                Text("\(idx + 1).")
                                                    .font(.callout.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                                    .frame(width: 22, alignment: .trailing)

                                                markdownText(subItem)
                                                    .font(.callout)
                                                    .foregroundStyle(.secondary)
                                                    .fixedSize(horizontal: false, vertical: true)
                                                    .textSelection(.enabled)
                                            }
                                        }
                                    }
                                    .padding(.leading, 18)
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: selectedVersion) { _, _ in
                proxy.scrollTo("notes-top", anchor: .top)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
        )
    }

    private var emptyState: some View {
        VStack {
            Spacer()
            Text("No release notes available.")
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 1)
        )
    }

    private func markdownText(_ string: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: string,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(string)
    }

    private func stepRelease(by delta: Int) {
        guard let currentIndex = selectedIndex else { return }
        let nextIndex = currentIndex + delta
        guard timelineReleases.indices.contains(nextIndex) else { return }
        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
            selectedVersion = timelineReleases[nextIndex].version
        }
    }
}

#Preview {
    WhatsNewView(releases: [
        ChangelogRelease(
            version: "1.3.1",
            date: "2026-12-29",
            items: [
                ChangelogEntry(
                    id: "1.3.1-0",
                    text: "Fixed Sparkle installer signing so `Installer.xpc` remains unsandboxed.",
                    subItems: []
                )
            ]
        ),
        ChangelogRelease(
            version: "1.3.0",
            date: "2026-12-29",
            items: [
                ChangelogEntry(
                    id: "1.3.0-0",
                    text: "Registered Finder **Open With** support for `.adf` and `.hdf`.",
                    subItems: []
                ),
                ChangelogEntry(
                    id: "1.3.0-1",
                    text: "Added power-user features:",
                    subItems: ["Sortable 5-column file table.", "Clickable breadcrumb bar."]
                )
            ]
        )
    ])
}
