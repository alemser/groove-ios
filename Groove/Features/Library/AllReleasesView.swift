import SwiftUI
import Observation

@MainActor
@Observable
final class AllReleasesModel {
    var releases: [LibraryRelease] = []
    var phase: Phase = .loading
    /// The row waiting on the board: being removed, or reading where it starts.
    var busyId: String?

    enum Phase: Equatable { case loading, loaded, error(String) }

    private var settings: AppSettings?
    private var messages: MessageCenter?
    private var searchTask: Task<Void, Never>?

    func configure(_ settings: AppSettings, messages: MessageCenter) {
        if self.settings == nil {
            self.settings = settings
            self.messages = messages
            Task { await load(query: "") }
        }
    }

    func search(_ query: String) {
        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await load(query: query)
        }
    }

    /// Unfiltered — unlike `ReleasesModel`'s grid, this mirrors the web
    /// studio's "Releases" management page, which keeps zero-track editions
    /// around specifically so they can be edited or removed.
    func load(query: String) async {
        guard let settings else { return }
        if releases.isEmpty { phase = .loading }
        do {
            releases = try await CatalogService(settings: settings).releases(query: query)
            phase = .loaded
        } catch {
            phase = .error(error.localizedForDisplay)
        }
    }

    func delete(_ release: LibraryRelease) async {
        guard let settings, let messages else { return }
        busyId = release.id
        await messages.attempt {
            try await CatalogService(settings: settings).deleteLibraryRelease(source: release.source, releaseId: release.releaseId)
            self.releases.removeAll { $0.id == release.id }
        }
        busyId = nil
    }

    /// Where the record can start, from its edition's tracklist: the listing
    /// carries only the count.
    func starts(of release: LibraryRelease) async throws -> [RecordStart] {
        guard let settings else { return [] }
        busyId = release.id
        defer { busyId = nil }
        let edition = try await CatalogService(settings: settings).confirmedEdition(source: release.source, releaseId: release.releaseId)
        return recordStarts(edition.tracklist ?? [], releaseFormat: release.releaseFormat)
    }
}

/// Every release in the library, mine or reference — the iOS counterpart to
/// the web studio's "Releases" page (`catalog-studio-library.html`). Distinct
/// from the Library tab's grid, which hides zero-track editions; this is
/// where those live on to be edited or removed.
struct AllReleasesView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @Environment(NowPlayingModel.self) private var nowPlaying
    @Environment(\.dismiss) private var dismiss
    @State private var model = AllReleasesModel()
    @State private var playNextRelease: LibraryRelease?
    @State private var nextRecordStarts: [RecordStart]?
    @State private var search = ""
    @State private var mineOnly = false
    @State private var editingRelease: LibraryRelease?
    @State private var deletingRelease: LibraryRelease?
    @State private var showAddRelease = false

    private var filteredReleases: [LibraryRelease] {
        mineOnly ? model.releases.filter(\.owned) : model.releases
    }

    var body: some View {
        content
            .navigationTitle("All Releases")
            .navigationBarTitleDisplayMode(.inline)
            .task { model.configure(settings, messages: messages) }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search artist or album")
            .onChange(of: search) { _, q in model.search(q) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showAddRelease = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("New Release")
                }
            }
            .grooveScreenBackground()
            .sheet(item: $editingRelease) { release in
                EditReleaseView(release: release) { Task { await model.load(query: search) } }
            }
            .sheet(isPresented: $showAddRelease, onDismiss: { Task { await model.load(query: search) } }) {
                AddReleaseView {}
            }
            .confirmationDialog(
                deleteConfirmTitle,
                isPresented: Binding(get: { deletingRelease != nil }, set: { if !$0 { deletingRelease = nil } }),
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    if let release = deletingRelease {
                        Task { await model.delete(release) }
                    }
                    deletingRelease = nil
                }
                Button("Cancel", role: .cancel) { deletingRelease = nil }
            } message: {
                Text("The release and its tracklist are deleted. This can't be undone.")
            }
            .nextRecordPicker(whichSideFirst, starts: $nextRecordStarts) { start in
                guard let release = playNextRelease else { return }
                Task { await nowPlaying.armNextRecord(source: release.source, releaseId: release.releaseId, start: start, settings: settings, messages: messages) }
            }
    }

    private func playNext(_ release: LibraryRelease) async {
        await nowPlaying.playNext(
            source: release.source, releaseId: release.releaseId, settings: settings, messages: messages,
            starts: { try await model.starts(of: release) },
            ask: { starts in
                playNextRelease = release
                nextRecordStarts = starts
            }
        )
    }

    private var deleteConfirmTitle: String {
        guard let release = deletingRelease else { return "Remove this release?" }
        return "Remove \"\(release.artist) — \(release.album)\" from your library?"
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            LoadingView()
        case let .error(message):
            ErrorStateView(message: message) { Task { await model.load(query: search) } }
        case .loaded:
            if model.releases.isEmpty {
                EmptyStateView(icon: "square.stack", title: "No releases yet", message: "Confirm a release from a track, or add one from scratch.")
            } else {
                List {
                    Section {
                        Picker("Filter", selection: $mineOnly) {
                            Text("All").tag(false)
                            Text("Mine").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                    ForEach(filteredReleases) { release in
                        AllReleaseRow(release: release, busy: model.busyId == release.id)
                            .listRowBackground(Brand.surface)
                            // No full swipe: a record armed by accident would
                            // name the next one that starts as this one.
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                if release.neverPlayed, release.tracklistCount > 0 {
                                    Button {
                                        Task { await playNext(release) }
                                    } label: {
                                        Label("Play Next", systemImage: "opticaldisc")
                                    }
                                    .tint(nowPlaying.mayArmNextRecord ? Brand.teal : Brand.muted)
                                }
                            }
                            // Full swipe fires the first action — Remove, which
                            // only sets `deletingRelease` and still goes through
                            // the confirmation dialog below, never deletes outright.
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    deletingRelease = release
                                } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                                .disabled(!release.neverPlayed)

                                Button {
                                    editingRelease = release
                                } label: {
                                    Label(release.owned ? "Edit" : "Adopt", systemImage: "pencil")
                                }
                                .tint(Brand.accent)
                            }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .refreshable { await model.load(query: search) }
            }
        }
    }
}

/// Info-only row: its actions live in `.swipeActions` (the standard iOS
/// pattern), so the list reads like any other release list instead of every
/// row carrying its own buttons. A swipe left gives Edit and Remove; on a
/// release never played, a swipe right gives Play Next, since it is usually
/// the record about to go on. While something plays Play Next is dimmed and a
/// tap says why it waits.
private struct AllReleaseRow: View {
    let release: LibraryRelease
    let busy: Bool

    var body: some View {
        HStack(spacing: 12) {
            Artwork(raw: release.artworkUrl, cornerRadius: 8)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(release.album.nonEmpty ?? "(untitled)")
                    .font(.body.weight(.medium)).foregroundStyle(Brand.text).lineLimit(1)
                Text(release.artist.nonEmpty ?? "?")
                    .font(.subheadline).foregroundStyle(Brand.muted).lineLimit(1)
                HStack(spacing: 6) {
                    Badge(text: release.owned ? "Mine" : release.source.capitalized, color: release.owned ? Brand.accent : Brand.teal)
                    MediaFormatBadge(raw: release.releaseFormat)
                    if let year = release.year?.nonEmpty { Text(year).font(.caption2).foregroundStyle(Brand.muted) }
                }
                Text("\(release.tracklistCount) track\(release.tracklistCount == 1 ? "" : "s") · \(release.catalogTracks) in catalog")
                    .font(.caption2)
                    .foregroundStyle(Brand.muted)
            }
            Spacer(minLength: 8)
            if busy {
                ProgressView()
            }
        }
        .padding(.vertical, 4)
    }
}
