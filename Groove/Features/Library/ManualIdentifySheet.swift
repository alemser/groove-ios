import SwiftUI
import Observation

/// The search behind every "find the right release" sheet: identifying a
/// play here, changing a track's release in `ChangeReleaseSheet`. The library
/// search runs independently of the enricher search: it needs no enrichers
/// configured, so it must not be blocked or hidden by an enricher error (very
/// common for offline-mode users with none configured at all).
@MainActor
@Observable
final class ReleaseSearchModel {
    var results: [IdentifySearchHit] = []
    var phase: Phase = .idle
    var libraryResults: [LibraryReleaseSearchHit] = []
    var busyId: String?

    enum Phase: Equatable { case idle, loading, loaded, error(String) }

    private var settings: AppSettings?
    private var searchTask: Task<Void, Never>?

    func configure(_ settings: AppSettings) {
        self.settings = settings
    }

    func search(_ text: String) {
        searchTask?.cancel()
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { phase = .idle; results = []; libraryResults = []; return }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            async let library: () = runLibrarySearch(q)
            async let external: () = runSearch(q)
            _ = await (library, external)
        }
    }

    /// Runs what picking `hit` does, with the hit shown busy meanwhile.
    func pick<T>(_ hit: IdentifySearchHit, _ action: () async -> T) async -> T {
        busyId = hit.id
        defer { busyId = nil }
        return await action()
    }

    private func runLibrarySearch(_ q: String) async {
        guard let settings else { return }
        libraryResults = (try? await CatalogService(settings: settings).searchLibraryReleases(query: q)) ?? []
    }

    private func runSearch(_ q: String) async {
        guard let settings else { return }
        phase = .loading
        do {
            // A query that is nothing but 8-14 digits reads as a barcode, not
            // free text — route it to the exact-edition lookup instead of a
            // artist/title text search that would never match a GTIN.
            let barcodeDigits = Barcode.digits(from: q)
            let service = CatalogService(settings: settings)
            results = barcodeDigits.isEmpty
                ? try await service.identifySearch(query: q)
                : try await service.identifySearch(barcode: barcodeDigits)
            phase = .loaded
        } catch {
            phase = .error(error.localizedForDisplay)
        }
    }
}

/// Library hits, then enricher hits, with the shared empty, error and loading
/// states. Library results render whatever the enricher phase is: that phase
/// only tracks the enricher search, so a library-only match (the common
/// offline-mode case) is never hidden behind an enricher error or idle state.
/// Sections only: the caller's List and its overlay own the idle state.
struct ReleaseSearchResults: View {
    let model: ReleaseSearchModel
    let noMatchMessage: String
    let onLibraryHit: (LibraryReleaseSearchHit) -> Void
    let onHit: (IdentifySearchHit) -> Void
    let onRetry: () -> Void

    var body: some View {
        if !model.libraryResults.isEmpty {
            Section("Your Library") {
                ForEach(model.libraryResults) { hit in
                    Button {
                        onLibraryHit(hit)
                    } label: {
                        LibraryReleaseHitRow(hit: hit)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.busyId != nil)
                    .listRowBackground(Brand.surface)
                }
            }
        }
        Section(model.libraryResults.isEmpty ? "" : "Enrichers") {
            enricherRows
        }
    }

    @ViewBuilder
    private var enricherRows: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .loading:
            if model.libraryResults.isEmpty {
                LoadingView()
            }
        case let .error(message):
            if model.libraryResults.isEmpty {
                ErrorStateView(message: message, retry: onRetry)
            } else {
                Text("Enrichers: \(message)").font(.caption).foregroundStyle(Brand.muted)
            }
        case .loaded:
            if model.results.isEmpty {
                if model.libraryResults.isEmpty {
                    EmptyStateView(icon: "questionmark.circle", title: "No matches", message: noMatchMessage)
                }
            } else {
                ForEach(model.results) { hit in
                    Button {
                        onHit(hit)
                    } label: {
                        IdentifyHitRow(hit: hit, busy: model.busyId == hit.id)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.busyId != nil)
                    .listRowBackground(Brand.surface)
                }
            }
        }
    }
}

/// The capture a manual identify sheet names, for `.sheet(item:)`.
struct IdentifyTarget: Identifiable {
    let epoch: UInt64
    var id: UInt64 { epoch }
}

/// A play nothing named, wherever it shows: what happened and what to do.
struct UnknownRecordText: View {
    let cloudStatus: CloudStatus?
    var titleFont: Font = .subheadline.weight(.semibold)

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(UnknownRecord.title)
                .font(titleFont)
                .foregroundStyle(Brand.text)
                .lineLimit(1)
            Text(UnknownRecord.subtitle)
                .font(.caption)
                .foregroundStyle(Brand.accent)
                .lineLimit(2)
            if let reason = UnknownRecord.reason(cloudStatus) {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(Brand.muted)
                    .lineLimit(1)
            }
        }
    }
}

/// Search-first recovery for a play recognition couldn't identify at all — the "never
/// heard before" case. Falls back to a two-field manual form so nothing is ever a dead
/// end, mirroring the web studio's search + "Create release" pattern.
struct ManualIdentifySheet: View {
    let epoch: UInt64
    var seedArtist: String?
    var seedTitle: String?
    var seedAlbum: String?
    let onResolved: () -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @Environment(\.dismiss) private var dismiss
    @State private var model = ReleaseSearchModel()
    @State private var query: String
    @State private var showManualEntry = false
    @State private var pickingRelease: LibraryReleaseSearchHit?

    init(
        epoch: UInt64,
        seedArtist: String? = nil,
        seedTitle: String? = nil,
        seedAlbum: String? = nil,
        onResolved: @escaping () -> Void
    ) {
        self.epoch = epoch
        self.seedArtist = seedArtist
        self.seedTitle = seedTitle
        self.seedAlbum = seedAlbum
        self.onResolved = onResolved
        _query = State(initialValue: [seedArtist, seedTitle].compactMap { $0?.nonEmpty }.joined(separator: " "))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    ReleaseSearchResults(
                        model: model,
                        noMatchMessage: "Try a different search, or add it manually below.",
                        onLibraryHit: { pickingRelease = $0 },
                        onHit: { hit in Task { await submit(hit: hit) } },
                        onRetry: { model.search(query) }
                    )
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .overlay {
                    if model.libraryResults.isEmpty && query.trimmingCharacters(in: .whitespaces).isEmpty {
                        EmptyStateView(icon: "magnifyingglass", title: "Search to identify", message: "Look up the record by artist, album, or track title.")
                    }
                }
                Divider().overlay(Brand.border)
                manualEntryButton
            }
            .navigationTitle(UnknownRecord.identifyTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Artist, album, track, or barcode")
            .onChange(of: query) { _, q in model.search(q) }
            .grooveScreenBackground()
            .sheet(item: $pickingRelease) { hit in
                ReleaseTracklistPickerSheet(epoch: epoch, hit: hit) {
                    pickingRelease = nil
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onResolved()
                    dismiss()
                }
            }
        }
        .task {
            model.configure(settings)
            if !query.isEmpty { model.search(query) }
        }
        .sheet(isPresented: $showManualEntry) {
            ManualEntryForm(seedArtist: seedArtist, seedTitle: seedTitle, seedAlbum: seedAlbum) { artist, title, album in
                await submitManual(artist: artist, title: title, album: album)
            }
        }
    }

    private var manualEntryButton: some View {
        Button {
            showManualEntry = true
        } label: {
            Label("Can't find it? Add manually", systemImage: "square.and.pencil")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(Brand.accent)
        .padding()
    }

    private func submit(hit: IdentifySearchHit) async {
        let service = CatalogService(settings: settings)
        let ok = await model.pick(hit) {
            await messages.attempt {
                _ = try await service.manualIdentify(
                    epoch: epoch,
                    artist: hit.artist?.nonEmpty ?? "Unknown artist",
                    title: hit.title?.nonEmpty ?? "Untitled",
                    album: hit.album,
                    hit: hit
                )
            } != nil
        }
        if ok { finish() }
    }

    /// True when it went through; a failure is the message center's to tell. `finish` runs
    /// inside the attempt, so a Retry that goes through closes the sheet too.
    private func submitManual(artist: String, title: String, album: String?) async -> Bool {
        let service = CatalogService(settings: settings)
        return await messages.attempt {
            _ = try await service.manualIdentify(epoch: epoch, artist: artist, title: title, album: album)
            finish()
        } != nil
    }

    private func finish() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onResolved()
        dismiss()
    }
}

struct IdentifyHitRow: View {
    let hit: IdentifySearchHit
    let busy: Bool
    var note: String? = nil
    var noteColor: Color = Brand.muted

    var body: some View {
        HStack(spacing: 12) {
            Artwork(raw: hit.artworkUrl, cornerRadius: 8)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.title?.nonEmpty ?? "Untitled")
                    .font(.body.weight(.medium)).foregroundStyle(Brand.text).lineLimit(1)
                Text(hit.artist?.nonEmpty ?? "Unknown artist")
                    .font(.subheadline).foregroundStyle(Brand.muted).lineLimit(1)
                HStack(spacing: 6) {
                    Badge(text: hit.source, color: Brand.teal)
                    MediaFormatBadge(raw: hit.releaseFormat)
                    if let album = hit.album?.nonEmpty { Text(album).font(.caption2).foregroundStyle(Brand.muted).lineLimit(1) }
                    if let year = hit.releaseDate?.prefix(4), !year.isEmpty { Text(String(year)).font(.caption2).foregroundStyle(Brand.muted) }
                }
                if let note { Text(note).font(.caption2).foregroundStyle(noteColor) }
            }
            Spacer(minLength: 0)
            if busy {
                ProgressView().tint(Brand.muted)
            } else {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(hit.title?.nonEmpty ?? "Untitled"), \(hit.artist?.nonEmpty ?? "Unknown artist")")
    }
}

struct ManualEntryForm: View {
    var seedArtist: String?
    var seedTitle: String?
    var seedAlbum: String?
    /// True when it went through; a failure is the message center's to tell.
    let onSave: (String, String, String?) async -> Bool

    @Environment(\.dismiss) private var dismiss
    @State private var artist = ""
    @State private var title = ""
    @State private var album = ""
    @State private var saving = false

    private var canSave: Bool {
        !artist.trimmingCharacters(in: .whitespaces).isEmpty && !title.trimmingCharacters(in: .whitespaces).isEmpty && !saving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Artist", text: $artist)
                    TextField("Title", text: $title)
                    TextField("Album (optional)", text: $album)
                } footer: {
                    Text("You can pick the exact release and tracklist afterward from Library's Needs Review section.")
                }
            }
            .scrollContentBackground(.hidden)
            .grooveScreenBackground()
            .navigationTitle("Add Manually")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") {
                        Task {
                            saving = true
                            let saved = await onSave(
                                artist.trimmingCharacters(in: .whitespaces),
                                title.trimmingCharacters(in: .whitespaces),
                                album.trimmingCharacters(in: .whitespaces).nonEmpty
                            )
                            saving = false
                            if saved { dismiss() }
                        }
                    }
                    .disabled(!canSave)
                }
            }
        }
        .onAppear {
            if artist.isEmpty { artist = seedArtist ?? "" }
            if title.isEmpty { title = seedTitle ?? "" }
            if album.isEmpty { album = seedAlbum ?? "" }
        }
    }
}

struct LibraryReleaseHitRow: View {
    let hit: LibraryReleaseSearchHit

    var body: some View {
        HStack(spacing: 12) {
            Artwork(raw: hit.artworkUrl, cornerRadius: 8)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.album)
                    .font(.body.weight(.medium)).foregroundStyle(Brand.text).lineLimit(1)
                Text(hit.artist)
                    .font(.subheadline).foregroundStyle(Brand.muted).lineLimit(1)
                if let year = hit.year?.nonEmpty {
                    Text(year).font(.caption2).foregroundStyle(Brand.muted)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(hit.album), \(hit.artist)")
    }
}

/// Which track on a picked library release — the position may never have had a
/// track row before (offline mode's first-ever play of it); the backend
/// creates it the same way first acoustic recognition would.
struct ReleaseTracklistPickerSheet: View {
    let epoch: UInt64
    let hit: LibraryReleaseSearchHit
    let onResolved: () -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @Environment(\.dismiss) private var dismiss
    @State private var edition: PendingRelease?
    @State private var loadError: String?
    @State private var submittingOrdinal: Int?
    @State private var showSessionPrompt = false
    @State private var confirmingSession = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(hit.album)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
                .grooveScreenBackground()
        }
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if showSessionPrompt {
            sessionPromptView
        } else if let loadError {
            ErrorStateView(message: loadError) { Task { await load() } }
        } else if let edition {
            let tracks = (edition.tracklist ?? []).sorted { $0.ordinal < $1.ordinal }
            if tracks.isEmpty {
                EmptyStateView(icon: "list.bullet", title: "No tracklist", message: "This release has no tracklist to pick a position from yet.")
            } else {
                List {
                    ForEach(tracks) { entry in
                        Button {
                            Task { await submit(ordinal: entry.ordinal) }
                        } label: {
                            HStack {
                                TracklistEntryRow(entry: entry, compact: false)
                                if submittingOrdinal == entry.ordinal {
                                    ProgressView().tint(Brand.muted)
                                } else {
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Brand.muted)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(submittingOrdinal != nil)
                        .listRowBackground(Brand.surface)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        } else {
            LoadingView()
        }
    }

    private func load() async {
        guard let source = hit.source, let releaseId = hit.releaseId else {
            loadError = "This release has no source to look up a tracklist from."
            return
        }
        loadError = nil
        do {
            edition = try await CatalogService(settings: settings).confirmedEdition(source: source, releaseId: releaseId)
        } catch {
            loadError = error.localizedForDisplay
        }
    }

    private func submit(ordinal: Int) async {
        guard let source = hit.source, let releaseId = hit.releaseId else { return }
        submittingOrdinal = ordinal
        let service = CatalogService(settings: settings)
        await messages.attempt {
            try await service.associatePlayToReleaseRow(epoch: epoch, source: source, releaseId: releaseId, ordinal: ordinal)
            // A multi-track release is worth asking about — turning the session
            // user-confirmed here lets offline mode assign the rest of the
            // tracklist automatically for the rest of this sitting, with no more
            // prompts. A single-track pick has nothing to auto-advance into.
            if (edition?.tracklist?.count ?? 0) >= 2 {
                showSessionPrompt = true
            } else {
                onResolved()
            }
        }
        submittingOrdinal = nil
    }

    private func confirmSession(wholeAlbum: Bool) async {
        if wholeAlbum {
            confirmingSession = true
            try? await CatalogService(settings: settings).confirmAlbumProgrammeSession()
            confirmingSession = false
        }
        onResolved()
    }

    private var sessionPromptView: some View {
        VStack(spacing: 16) {
            Text("Listening to the whole album?")
                .font(.headline)
                .foregroundStyle(Brand.text)
            Text("If yes, the next tracks are assigned automatically from the tracklist as the record plays — no more prompts for this sitting.")
                .font(.subheadline)
                .foregroundStyle(Brand.muted)
                .multilineTextAlignment(.center)
            if confirmingSession {
                ProgressView()
            } else {
                HStack(spacing: 12) {
                    Button("No, just this track") { Task { await confirmSession(wholeAlbum: false) } }
                        .buttonStyle(.bordered)
                    Button("Yes — whole album") { Task { await confirmSession(wholeAlbum: true) } }
                        .buttonStyle(.borderedProminent)
                        .tint(Brand.accent)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
    }
}

