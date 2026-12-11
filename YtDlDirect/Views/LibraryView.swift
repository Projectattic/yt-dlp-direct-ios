import SwiftUI

struct LibraryView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", video = "Video", audio = "Audio"
        var id: String { rawValue }
    }

    @Environment(LibraryStore.self) private var library
    @State private var filter: Filter = .all
    @State private var search = ""
    @State private var showFolderPicker = false
    @State private var selecting = false
    @State private var selection = Set<URL>()
    @State private var pendingDelete: MediaItem?
    @State private var pendingDeleteSelection = false
    @State private var groupRequest: GroupRequest?
    @State private var groupToDelete: LibraryGroup?
    @State private var detailItem: MediaItem?

    private var searching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Every video, grouped or not.
    private var visibleItems: [MediaItem] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return library.items
            .filter { item in
                switch filter {
                case .all: true
                case .video: item.kind == .video
                case .audio: item.kind == .audio
                }
            }
            .filter { item in
                q.isEmpty || item.title.localizedCaseInsensitiveContains(q)
                    || (item.channel?.localizedCaseInsensitiveContains(q) ?? false)
                    || (item.group?.localizedCaseInsensitiveContains(q) ?? false)
            }
    }

    private var selectedItems: [MediaItem] { library.items.filter { selection.contains($0.url) } }

    var body: some View {
        NavigationStack {
            list
                .navigationTitle("Library")
                .navigationDestination(for: LibraryGroup.self) { GroupDetailView(group: $0) }
                .navigationDestination(for: MediaItem.self) { MediaDetailView(item: $0) }
                .navigationDestination(item: $detailItem) { MediaDetailView(item: $0) }
                .toolbar { toolbar }
                .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder]) { result in
                    if case .success(let url) = result { library.setCustomFolder(url) }
                }
                .modifier(DeleteItemDialog(item: $pendingDelete))
                .modifier(GroupNameAlert(request: $groupRequest))
                .confirmationDialog(
                    "Delete \(selection.count) selected?",
                    isPresented: $pendingDeleteSelection, titleVisibility: .visible
                ) {
                    Button("Delete \(selection.count)", role: .destructive) {
                        for item in selectedItems { library.delete(item) }
                        selection.removeAll()
                        selecting = false
                    }
                }
                .modifier(DeleteGroupDialog(group: $groupToDelete))
        }
    }

    private var list: some View {
        List(selection: selecting ? $selection : nil) {
            if !searching && !selecting {
                Section {
                    ForEach(library.groups) { group in
                        NavigationLink(value: group) {
                            GroupRow(group: group, items: library.items(in: group))
                        }
                        .dropDestination(for: String.self) { paths, _ in
                            library.move(items(forPaths: paths), to: group)
                            return true
                        }
                        .contextMenu {
                            Button { groupRequest = .rename(group) } label: { Label("Rename", systemImage: "pencil") }
                            Button(role: .destructive) { groupToDelete = group } label: {
                                Label("Delete group", systemImage: "trash")
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { groupToDelete = group } label: { Label("Delete", systemImage: "trash") }
                            Button { groupRequest = .rename(group) } label: { Label("Rename", systemImage: "pencil") }
                                .tint(.orange)
                        }
                    }
                    Button {
                        groupRequest = .newGroup([])
                    } label: {
                        Label("New group", systemImage: "folder.badge.plus")
                    }
                } header: {
                    Text("Groups")
                } footer: {
                    Text("Drag a video onto a group to move it there, or onto another video to start a new group. Grouped videos stay in the list below too.")
                }
            }

            Section {
                ForEach(visibleItems) { item in
                    if selecting {
                        MediaRow(item: item, showGroup: true)
                    } else {
                        LibraryItemRow(item: item, showGroup: true,
                                       onDelete: { pendingDelete = item },
                                       onNewGroup: { groupRequest = .newGroup($0) },
                                       onDetails: { detailItem = $0 })
                            .dropDestination(for: String.self) { paths, _ in
                                // Dropping a video onto another one starts a new group with both.
                                // Dropping onto a video that's already grouped adds to that group instead.
                                let dropped = items(forPaths: paths).filter { $0.url != item.url }
                                if let name = item.group, let group = library.groups.first(where: { $0.name == name }) {
                                    let moving = dropped.filter { $0.group != name }
                                    guard !moving.isEmpty else { return false }
                                    library.move(moving, to: group)
                                    return true
                                }
                                guard !dropped.isEmpty else { return false }
                                groupRequest = .newGroup([item] + dropped)
                                return true
                            }
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 6) {
                    if !library.groups.isEmpty && !searching && !selecting {
                        Text("All videos")
                    }
                    Picker("Filter", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                .textCase(nil)
                .padding(.bottom, 4)
            } footer: {
                if let error = library.lastError {
                    Text(error).foregroundStyle(.red)
                }
            }
        }
        .listStyle(.plain)
        .environment(\.editMode, .constant(selecting ? .active : .inactive))
        .searchable(text: $search, prompt: "Title, channel or group")
        .refreshable { await library.reload() }
        .overlay {
            if visibleItems.isEmpty && library.groups.isEmpty && !library.isLoading {
                if library.items.isEmpty {
                    ContentUnavailableView(
                        "No downloads yet",
                        systemImage: "tray",
                        description: Text("Finished downloads appear here.")
                    )
                } else if searching {
                    ContentUnavailableView.search(text: search)
                } else {
                    ContentUnavailableView("Nothing here", systemImage: filter == .audio ? "music.note" : "film")
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(selecting ? "Done" : "Select") {
                selecting.toggle()
                selection.removeAll()
            }
            .disabled(library.items.isEmpty)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button { groupRequest = .newGroup([]) } label: { Label("New group", systemImage: "folder.badge.plus") }
                Button { library.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                Button { showFolderPicker = true } label: { Label("Choose download folder…", systemImage: "folder") }
                if library.customFolderURL != nil {
                    Button { library.useAppFolder() } label: { Label("Use this app's folder", systemImage: "iphone") }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
        if selecting {
            ToolbarItemGroup(placement: .bottomBar) {
                MoveToGroupMenu(items: selectedItems, onNewGroup: {
                    groupRequest = .newGroup($0)
                    selecting = false
                }, onMoved: {
                    selection.removeAll()
                    selecting = false
                }) {
                    Label("Move to group", systemImage: "folder")
                }
                .disabled(selection.isEmpty)
                Spacer()
                Text(selection.isEmpty ? "Select videos" : "\(selection.count) selected")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(role: .destructive) { pendingDeleteSelection = true } label: {
                    Image(systemName: "trash")
                }
                .disabled(selection.isEmpty)
            }
        }
    }

    private func items(forPaths paths: [String]) -> [MediaItem] {
        let set = Set(paths)
        return library.items.filter { set.contains($0.url.path) }
    }
}

/// The videos in one group.
struct GroupDetailView: View {
    let group: LibraryGroup
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var pendingDelete: MediaItem?
    @State private var groupRequest: GroupRequest?
    @State private var groupToDelete: LibraryGroup?
    @State private var detailItem: MediaItem?

    var body: some View {
        let items = library.items(in: group)
        List {
            ForEach(items) { item in
                LibraryItemRow(item: item, onDelete: { pendingDelete = item },
                               onNewGroup: { groupRequest = .newGroup($0) },
                               onDetails: { detailItem = $0 })
            }
        }
        .listStyle(.plain)
        .overlay {
            if items.isEmpty {
                ContentUnavailableView(
                    "Empty group",
                    systemImage: "folder",
                    description: Text("In the Library, drag videos onto this group, or long-press a video and choose Move to group.")
                )
            }
        }
        .navigationTitle(group.name)
        .navigationDestination(item: $detailItem) { MediaDetailView(item: $0) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { groupRequest = .rename(group) } label: { Label("Rename group", systemImage: "pencil") }
                    Button(role: .destructive) { groupToDelete = group } label: {
                        Label("Delete group", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .modifier(DeleteItemDialog(item: $pendingDelete))
        .modifier(GroupNameAlert(request: $groupRequest, onRenamed: { dismiss() }))
        .modifier(DeleteGroupDialog(group: $groupToDelete, onDeleted: { dismiss() }))
        .onChange(of: library.groups) { _, groups in
            // The folder was renamed or removed elsewhere (e.g. in Files): go back.
            if !groups.contains(where: { $0.name == group.name }) { dismiss() }
        }
    }
}

/// A video row: tap to play (VLC) or open details; swipe to delete; long-press for more.
struct LibraryItemRow: View {
    let item: MediaItem
    var showGroup = false
    let onDelete: () -> Void
    let onNewGroup: ([MediaItem]) -> Void
    let onDetails: (MediaItem) -> Void

    @Environment(LibraryStore.self) private var library
    @Environment(AppState.self) private var appState
    @Environment(SettingsStore.self) private var settingsStore

    var body: some View {
        Group {
            if settingsStore.settings.openInVLC {
                Button {
                    Task {
                        let ok = await VLCOpener.play(item.url, directlyReadable: !library.isInOwnContainer(item.url))
                        if !ok { appState.show("No app can open this file. Is VLC installed?", isError: true) }
                    }
                } label: {
                    HStack {
                        MediaRow(item: item, showGroup: showGroup)
                        Spacer(minLength: 0)
                        Image(systemName: "play.circle")
                            .font(.title3)
                            .foregroundStyle(.tint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                NavigationLink(value: item) {
                    MediaRow(item: item, showGroup: showGroup)
                }
            }
        }
        .draggable(item.url.path) {
            // What you see under your finger while dragging.
            HStack(spacing: 8) {
                ThumbnailView(url: item.thumbnailURL, kind: item.kind, maxPixelSize: 200)
                    .frame(width: 64, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                Text(item.title).font(.caption).lineLimit(2)
            }
            .padding(6)
            .frame(width: 240, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        }
        .swipeActions {
            Button(role: .destructive, action: onDelete) { Label("Delete", systemImage: "trash") }
        }
        .contextMenu {
            if settingsStore.settings.openInVLC {
                Button { onDetails(item) } label: { Label("Details & player", systemImage: "info.circle") }
            } else {
                Button {
                    Task { await VLCOpener.play(item.url, directlyReadable: !library.isInOwnContainer(item.url)) }
                } label: { Label("Open in VLC", systemImage: "play.circle") }
            }
            MoveToGroupMenu(items: [item], onNewGroup: onNewGroup) {
                Label("Move to group", systemImage: "folder")
            }
            ShareLink(item: item.url)
            if let web = item.webpageURL {
                Link(destination: web) { Label("Open on YouTube", systemImage: "play.rectangle") }
            }
            Button(role: .destructive, action: onDelete) { Label("Delete", systemImage: "trash") }
        } preview: {
            ThumbnailView(url: item.thumbnailURL, kind: item.kind, maxPixelSize: 900)
                .frame(width: 360, height: 202)
        }
    }
}

/// "Move to group" menu: every group, a new group, or out of its group.
struct MoveToGroupMenu<MenuLabel: View>: View {
    let items: [MediaItem]
    let onNewGroup: ([MediaItem]) -> Void
    var onMoved: () -> Void = {}
    @ViewBuilder let label: () -> MenuLabel
    @Environment(LibraryStore.self) private var library

    var body: some View {
        let currentGroups = Set(items.map(\.group))
        Menu {
            Button { onNewGroup(items) } label: { Label("New group…", systemImage: "folder.badge.plus") }
            ForEach(library.groups.filter { !(currentGroups.count == 1 && currentGroups.contains($0.name)) }) { group in
                Button(group.name) {
                    library.move(items, to: group)
                    onMoved()
                }
            }
            if currentGroups.contains(where: { $0 != nil }) {
                Divider()
                Button { library.move(items, to: nil); onMoved() } label: {
                    Label("Remove from group", systemImage: "folder.badge.minus")
                }
            }
        } label: {
            label()
        }
    }
}

/// A group in the Library: a mosaic of its thumbnails, its name and how many videos it holds.
struct GroupRow: View {
    let group: LibraryGroup
    let items: [MediaItem]

    var body: some View {
        HStack(spacing: 12) {
            mosaic
                .frame(width: 128, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Label(group.name, systemImage: "folder.fill")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Text(items.count == 1 ? "1 item" : "\(items.count) items")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var mosaic: some View {
        let shown = Array(items.prefix(4))
        if shown.isEmpty {
            ZStack {
                Color.secondary.opacity(0.15)
                Image(systemName: "folder").font(.title2).foregroundStyle(.secondary)
            }
        } else {
            let columns = [GridItem(.flexible(), spacing: 1), GridItem(.flexible(), spacing: 1)]
            LazyVGrid(columns: shown.count == 1 ? [GridItem(.flexible())] : columns, spacing: 1) {
                ForEach(shown) { item in
                    ThumbnailView(url: item.thumbnailURL, kind: item.kind, maxPixelSize: 200)
                        .frame(height: shown.count <= 2 ? 72 : 35.5)
                }
            }
        }
    }
}

// MARK: - Prompts shared by the Library and group screens

enum GroupRequest: Equatable {
    case newGroup([MediaItem])
    case rename(LibraryGroup)
}

/// Asks for a group name, then creates the group (moving any given videos into it) or renames one.
struct GroupNameAlert: ViewModifier {
    @Binding var request: GroupRequest?
    var onRenamed: () -> Void = {}
    @Environment(LibraryStore.self) private var library
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert(title, isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } })) {
                TextField("Name", text: $name)
                Button(confirmLabel) { perform() }
                Button("Cancel", role: .cancel) { request = nil }
            } message: {
                if case .newGroup(let items) = request, !items.isEmpty {
                    Text(items.count == 1 ? "The video will be moved into it." : "\(items.count) videos will be moved into it.")
                }
            }
            .onChange(of: request) { _, request in
                name = suggestedName(for: request)
            }
    }

    private var title: String {
        if case .rename = request { return "Rename group" }
        return "New group"
    }

    private var confirmLabel: String {
        if case .rename = request { return "Rename" }
        return "Create"
    }

    /// Suggests the channel name when all the videos share one.
    private func suggestedName(for request: GroupRequest?) -> String {
        switch request {
        case .rename(let group): return group.name
        case .newGroup(let items):
            let channels = Set(items.compactMap(\.channel))
            return channels.count == 1 ? channels.first! : ""
        case nil: return ""
        }
    }

    private func perform() {
        switch request {
        case .newGroup(let items):
            do {
                let group = try library.createGroup(named: name)
                if !items.isEmpty { library.move(items, to: group) }
            } catch {
                library.lastError = "Couldn't create the group: \(error.localizedDescription)"
            }
        case .rename(let group):
            library.renameGroup(group, to: name)
            onRenamed()
        case nil:
            break
        }
        request = nil
    }
}

struct DeleteItemDialog: ViewModifier {
    @Binding var item: MediaItem?
    @Environment(LibraryStore.self) private var library

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Delete “\(item?.title ?? "")”?",
            isPresented: Binding(get: { item != nil }, set: { if !$0 { item = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let item { library.delete(item) }
                item = nil
            }
        } message: {
            Text("The file is removed from \(library.folderDescription).")
        }
    }
}

struct DeleteGroupDialog: ViewModifier {
    @Binding var group: LibraryGroup?
    var onDeleted: () -> Void = {}
    @Environment(LibraryStore.self) private var library

    func body(content: Content) -> some View {
        let count = group.map { library.items(in: $0).count } ?? 0
        content.confirmationDialog(
            "Delete the group “\(group?.name ?? "")”?",
            isPresented: Binding(get: { group != nil }, set: { if !$0 { group = nil } }),
            titleVisibility: .visible
        ) {
            if count > 0 {
                Button("Delete group, keep videos") {
                    if let group { library.deleteGroup(group, deleteVideos: false) }
                    group = nil
                    onDeleted()
                }
                Button("Delete group and \(count == 1 ? "1 video" : "\(count) videos")", role: .destructive) {
                    if let group { library.deleteGroup(group, deleteVideos: true) }
                    group = nil
                    onDeleted()
                }
            } else {
                Button("Delete group", role: .destructive) {
                    if let group { library.deleteGroup(group, deleteVideos: false) }
                    group = nil
                    onDeleted()
                }
            }
        } message: {
            if count > 0 {
                Text("Keeping the videos moves them back out of the group.")
            }
        }
    }
}

struct MediaRow: View {
    let item: MediaItem
    var showGroup = false

    var body: some View {
        HStack(spacing: 12) {
            ThumbnailView(url: item.thumbnailURL, kind: item.kind, maxPixelSize: 360)
                .frame(width: 128, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if let duration = item.durationText {
                        Text(duration)
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                            .padding(4)
                    }
                }
                .overlay(alignment: .topLeading) {
                    KindBadge(kind: item.kind).padding(4)
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                if let channel = item.channel {
                    Text(channel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if showGroup, let group = item.group {
                    Label(group, systemImage: "folder")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text([item.fileExtension.uppercased(), item.sizeText].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct KindBadge: View {
    let kind: MediaKind

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(kind == .audio ? Color.pink : Color.blue, in: Circle())
            .accessibilityLabel(kind.label)
    }
}

struct ThumbnailView: View {
    let url: URL?
    let kind: MediaKind
    var maxPixelSize: Int = 400
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        LinearGradient(
                            colors: kind == .audio ? [.pink, .purple] : [.blue, .indigo],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                        Image(systemName: kind.symbol)
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
            }
            .clipped()
            .task(id: url) {
                guard let url else { image = nil; return }
                image = await ThumbnailLoader.shared.image(for: url, maxPixelSize: maxPixelSize)
            }
    }
}
