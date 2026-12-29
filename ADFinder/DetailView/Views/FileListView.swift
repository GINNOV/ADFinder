//
//  FileListView.swift
//  ADFinder
//
//  Created by Mario Esposito on 6/13/25.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum FileListSearchScope: String, CaseIterable, Identifiable {
    case folder = "Folder"
    case disk = "Whole Disk"

    var id: Self { self }
}

private let dragInternalIDPrefix = "adfinder-entry-ids:"

struct FileListView: View {
    @Binding var selectedEntryIDs: Set<AmigaEntry.ID>
    @Binding var sortOrder: SortOrder
    @Binding var searchText: String
    @Binding var searchScope: FileListSearchScope

    let volumeName: String
    let sortedEntries: [AmigaEntry]
    let searchMatches: [SearchMatch]
    let isSearchingDisk: Bool
    let currentPath: [String]

    @State private var dragOverId: AmigaEntry.ID? = nil
    @State private var isUpButtonTargeted: Bool = false
    @State private var targetedBreadcrumbDepth: Int? = nil
    @State private var lastClickedEntryID: AmigaEntry.ID?

    let goUpDirectory: () -> Void
    let navigateToPath: ([String]) -> Void
    let handleEntryTap: (AmigaEntry) -> Void
    let handleSearchMatchTap: (SearchMatch) -> Void
    let showInfoAlert: (AmigaEntry) -> Void
    let viewFileContent: (AmigaEntry) -> Void
    let viewAsText: (AmigaEntry) -> Void
    let editInPixDeluxe: (AmigaEntry) -> Void
    let quickLookAction: () -> Void
    let handleMove: (Set<AmigaEntry.ID>, AmigaEntry) -> Void
    let handleMoveToParent: (Set<AmigaEntry.ID>) -> Void
    let handleMoveToAncestor: (Set<AmigaEntry.ID>, [String]) -> Void
    let exportForDrag: (AmigaEntry) -> NSItemProvider
    let renameAction: (AmigaEntry) -> Void
    let editCommentAction: (AmigaEntry) -> Void
    let setPermissionsAction: (AmigaEntry) -> Void
    let deleteAction: ([AmigaEntry]) -> Void
    let newFolderAction: () -> Void
    let newTextFileAction: () -> Void

    private var isShowingWholeDiskSearch: Bool {
        searchScope == .disk && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var displayedEntries: [AmigaEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard searchScope == .folder, !query.isEmpty else { return sortedEntries }
        return sortedEntries.filter {
            $0.name.lowercased().contains(query) || $0.comment.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            breadcrumbAndSearchBar
            Divider()
            if !isShowingWholeDiskSearch {
                columnHeaderBar
                Divider()
            }
            listBody
        }
    }

    // MARK: - Breadcrumb & Search Bar
    private var breadcrumbAndSearchBar: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    breadcrumbButton(title: "\(volumeName):", targetPath: [], depth: 0)
                    ForEach(Array(currentPath.enumerated()), id: \.offset) { index, segment in
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        let targetPath = Array(currentPath.prefix(index + 1))
                        breadcrumbButton(title: segment, targetPath: targetPath, depth: index + 1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField("Filter…", text: $searchText)
                    .textFieldStyle(.plain)
                    .frame(width: 120)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.secondary.opacity(0.12))
            .cornerRadius(6)

            Picker("Scope", selection: $searchScope) {
                ForEach(FileListSearchScope.allCases) { scope in
                    Text(scope.rawValue).tag(scope)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 150)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func breadcrumbButton(title: String, targetPath: [String], depth: Int) -> some View {
        let isCurrent = depth == currentPath.count
        let isTargeted = targetedBreadcrumbDepth == depth
        return Button {
            if !isCurrent {
                navigateToPath(targetPath)
            }
        } label: {
            Text(title)
                .font(.caption.weight(isCurrent ? .semibold : .regular))
                .foregroundColor(isCurrent ? .primary : .accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    isTargeted
                        ? Color.accentColor.opacity(0.35)
                        : (isCurrent ? Color.secondary.opacity(0.12) : Color.clear)
                )
                .cornerRadius(4)
        }
        .buttonStyle(.plain)
        .onDrop(
            of: [.plainText],
            isTargeted: Binding(
                get: { targetedBreadcrumbDepth == depth },
                set: { targeted in targetedBreadcrumbDepth = targeted ? depth : (targetedBreadcrumbDepth == depth ? nil : targetedBreadcrumbDepth) }
            )
        ) { providers in
            guard !isCurrent else { return false }
            loadSourceIDs(from: providers) { sourceIDs in
                if !sourceIDs.isEmpty {
                    handleMoveToAncestor(sourceIDs, targetPath)
                }
            }
            return true
        }
    }

    // MARK: - Column Header Bar
    private var columnHeaderBar: some View {
        HStack(spacing: 8) {
            sortableHeader("Name", asc: .nameAscending, desc: .nameDescending)
                .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
            Text("Flags")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
                .frame(width: 76, alignment: .leading)
            sortableHeader("Size", asc: .sizeAscending, desc: .sizeDescending)
                .frame(width: 76, alignment: .trailing)
            sortableHeader("Date", asc: .dateAscending, desc: .dateDescending)
                .frame(width: 124, alignment: .leading)
            Text("Comment")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
                .frame(minWidth: 110, maxWidth: 220, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(Color.secondary.opacity(0.06))
    }

    private func sortableHeader(_ title: String, asc: SortOrder, desc: SortOrder) -> some View {
        Button {
            sortOrder = (sortOrder == asc) ? desc : asc
        } label: {
            HStack(spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                if sortOrder == asc {
                    Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold))
                } else if sortOrder == desc {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                }
            }
            .foregroundColor((sortOrder == asc || sortOrder == desc) ? .primary : .secondary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - List Body
    @ViewBuilder
    private var listBody: some View {
        if isShowingWholeDiskSearch {
            if isSearchingDisk {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.7)
                    Text("Searching disk…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if searchMatches.isEmpty {
                Text("No matching files or folders found.")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(searchMatches) { match in
                    HStack(spacing: 8) {
                        Image(systemName: match.entry.type == .directory ? "folder.fill" : "doc.fill")
                            .foregroundColor(match.entry.type == .directory ? .orange : .blue)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(match.entry.name)
                                .font(.body)
                                .lineLimit(1)
                            Text(match.fullPath)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        if !match.entry.comment.isEmpty {
                            Text(match.entry.comment)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .frame(maxWidth: 180, alignment: .trailing)
                        }
                        if match.entry.type == .file {
                            Text(match.entry.sizeFormatted)
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.secondary)
                                .frame(width: 76, alignment: .trailing)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        handleSearchMatchTap(match)
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        } else {
            List {
                if !currentPath.isEmpty && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    upDirectoryButton
                }

                ForEach(displayedEntries) { entry in
                    FileEntryRowView(
                        entry: entry,
                        isSelected: selectedEntryIDs.contains(entry.id),
                        isDragTarget: dragOverId == entry.id,
                        onTap: { handleSelection(for: entry) },
                        onDoubleTap: { handleEntryTap(entry) },
                        onContextMenu: { contextMenuItems(for: entry) },
                        onDrag: {
                            let idsToDrag = selectedEntryIDs.contains(entry.id) ? selectedEntryIDs : [entry.id]
                            let provider = exportForDrag(entry)
                            let idPayload = dragInternalIDPrefix + idsToDrag.map { String($0) }.joined(separator: ",")
                            provider.registerDataRepresentation(forTypeIdentifier: UTType.plainText.identifier, visibility: .ownProcess) { completion in
                                completion(idPayload.data(using: .utf8), nil)
                                return nil
                            }
                            return provider
                        }
                    )
                    .onDrop(of: [.plainText], isTargeted: dragTargetBinding(for: entry.id)) { providers -> Bool in
                        handleDropOnEntry(providers: providers, entry: entry)
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
            .focusable()
            .onKeyPress(.space) {
                guard !selectedEntryIDs.isEmpty else { return .ignored }
                quickLookAction()
                return .handled
            }
        }
    }

    // MARK: - Up Directory Button
    private var upDirectoryButton: some View {
        Button(action: goUpDirectory) {
            Label(".. (Up one level)", systemImage: "arrow.up.left.circle.fill")
        }
        .buttonStyle(.plain)
        .selectionDisabled(true)
        .listRowBackground(isUpButtonTargeted ? Color.accentColor.opacity(0.5) : Color.clear)
        .onDrop(of: [.plainText], isTargeted: $isUpButtonTargeted) { providers -> Bool in
            handleDropOnParent(providers: providers)
        }
    }

    // MARK: - Manual Selection Handling
    private func handleSelection(for entry: AmigaEntry) {
        guard let event = NSApp.currentEvent else { return }
        let modifierFlags = event.modifierFlags
        let rows = displayedEntries

        if modifierFlags.contains(.command) {
            if selectedEntryIDs.contains(entry.id) {
                selectedEntryIDs.remove(entry.id)
            } else {
                selectedEntryIDs.insert(entry.id)
            }
            lastClickedEntryID = entry.id
        } else if modifierFlags.contains(.shift) {
            guard let lastID = lastClickedEntryID,
                  let lastIndex = rows.firstIndex(where: { $0.id == lastID }),
                  let currentIndex = rows.firstIndex(where: { $0.id == entry.id })
            else {
                selectedEntryIDs = [entry.id]
                lastClickedEntryID = entry.id
                return
            }

            let range = min(lastIndex, currentIndex)...max(lastIndex, currentIndex)
            for i in range {
                selectedEntryIDs.insert(rows[i].id)
            }
        } else {
            selectedEntryIDs = [entry.id]
            lastClickedEntryID = entry.id
        }
    }

    // MARK: - Drag/Drop and Context Menu Logic
    private func dragTargetBinding(for entryID: AmigaEntry.ID) -> Binding<Bool> {
        Binding<Bool>(
            get: { self.dragOverId == entryID },
            set: { isTargeted in
                self.dragOverId = isTargeted ? entryID : nil
            }
        )
    }

    private func handleDropOnEntry(providers: [NSItemProvider], entry: AmigaEntry) -> Bool {
        guard entry.type == .directory else { return false }
        loadSourceIDs(from: providers) { sourceIDs in
            if !sourceIDs.isEmpty { handleMove(sourceIDs, entry) }
        }
        return true
    }

    private func handleDropOnParent(providers: [NSItemProvider]) -> Bool {
        loadSourceIDs(from: providers) { sourceIDs in
            if !sourceIDs.isEmpty { handleMoveToParent(sourceIDs) }
        }
        return true
    }

    private func loadSourceIDs(from providers: [NSItemProvider], completion: @escaping (Set<AmigaEntry.ID>) -> Void) {
        guard let provider = providers.first else {
            completion([])
            return
        }

        provider.loadDataRepresentation(forTypeIdentifier: UTType.plainText.identifier) { data, _ in
            DispatchQueue.main.async {
                guard let data,
                      let raw = String(data: data, encoding: .utf8),
                      raw.hasPrefix(dragInternalIDPrefix) else {
                    completion([])
                    return
                }
                let idString = raw.dropFirst(dragInternalIDPrefix.count)
                let ids = idString.split(separator: ",").compactMap { Int($0) }
                completion(Set(ids))
            }
        }
    }

    @ViewBuilder
    private func contextMenuItems(for entry: AmigaEntry) -> some View {
        Button("Get Info") { showInfoAlert(entry) }
        if entry.type == .file {
            Button("View as Hex") { viewFileContent(entry) }
            Button("Edit as Text") { viewAsText(entry) }
            Button("Edit in PixDeluxe") { editInPixDeluxe(entry) }
        }
        Divider()
        Button("New Text File…") { newTextFileAction() }
        Button("New Folder…") { newFolderAction() }
        Divider()
        Button("Edit Comment…") { editCommentAction(entry) }
        Button("Set Permissions…") { setPermissionsAction(entry) }
        Button("Rename…") { renameAction(entry) }
        Button("Delete") {
            let entriesToDelete = selectedEntryIDs.contains(entry.id) ? sortedEntries.filter { selectedEntryIDs.contains($0.id) } : [entry]
            deleteAction(entriesToDelete)
        }
    }
}

// MARK: - Equatable Row View
struct FileEntryRowView<ContextMenuContent: View>: View, Equatable {
    let entry: AmigaEntry
    let isSelected: Bool
    let isDragTarget: Bool

    let onTap: () -> Void
    let onDoubleTap: () -> Void
    let onContextMenu: () -> ContextMenuContent
    let onDrag: () -> NSItemProvider

    static func == (lhs: FileEntryRowView, rhs: FileEntryRowView) -> Bool {
        lhs.entry == rhs.entry &&
            lhs.isSelected == rhs.isSelected &&
            lhs.isDragTarget == rhs.isDragTarget
    }

    var body: some View {
        FileRowView(entry: entry)
            .listRowBackground(isSelected ? Color.accentColor.opacity(0.3) : (isDragTarget ? Color.accentColor.opacity(0.5) : Color.clear))
            .contentShape(Rectangle())
            .contextMenu { onContextMenu() }
            .onDrag { onDrag() }
            .gesture(
                TapGesture(count: 2)
                    .onEnded { onDoubleTap() }
                    .exclusively(before: TapGesture(count: 1).onEnded { onTap() })
            )
    }
}
