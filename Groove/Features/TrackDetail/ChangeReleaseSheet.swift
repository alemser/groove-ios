import SwiftUI

/// Re-match a track to a different release edition entirely — e.g. swapping a
/// wrongly-picked digital match for the vinyl pressing actually owned. This is
/// distinct from `EditReleaseView`, which only edits fields of whichever
/// release is already confirmed rather than letting you pick a different one.
/// The search is `ReleaseSearchModel`'s, so re-matching a confirmed track also
/// works with enrichers unreachable (offline mode / cloud autônomo down).
/// Also the way out of an enrich job that found no candidates, where `title`
/// names it "Find Release".
struct ChangeReleaseSheet: View {
    let trackId: Int64
    var seedArtist: String?
    var seedTitle: String?
    var seedAlbum: String?
    let title: String
    let onApplied: () -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @Environment(\.dismiss) private var dismiss
    @State private var model = ReleaseSearchModel()
    @State private var query: String

    init(
        trackId: Int64,
        seedArtist: String? = nil,
        seedTitle: String? = nil,
        seedAlbum: String? = nil,
        title: String = "Change Release",
        onApplied: @escaping () -> Void
    ) {
        self.trackId = trackId
        self.seedArtist = seedArtist
        self.seedTitle = seedTitle
        self.seedAlbum = seedAlbum
        self.title = title
        self.onApplied = onApplied
        _query = State(initialValue: [seedArtist, seedTitle].compactMap { $0?.nonEmpty }.joined(separator: " "))
    }

    var body: some View {
        NavigationStack {
            resultsArea
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Artist, album, track, or barcode")
                .onChange(of: query) { _, q in model.search(q) }
                .grooveScreenBackground()
        }
        .task {
            model.configure(settings)
            if !query.isEmpty { model.search(query) }
        }
    }

    private var resultsArea: some View {
        List {
            ReleaseSearchResults(
                model: model,
                noMatchMessage: "Try a different search.",
                onLibraryHit: { hit in Task { await apply(Self.searchHit(from: hit)) } },
                onHit: { hit in Task { await apply(hit) } },
                onRetry: { model.search(query) }
            )
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .overlay {
            if model.libraryResults.isEmpty && query.trimmingCharacters(in: .whitespaces).isEmpty {
                EmptyStateView(
                    icon: "arrow.triangle.2.circlepath",
                    title: "Search for the right edition",
                    message: "Look up the exact release you own — e.g. the vinyl pressing instead of a digital match."
                )
            }
        }
    }

    /// Applies `hit` as this track's release; closes the sheet when it was. A failure goes to the message center.
    private func apply(_ hit: IdentifySearchHit) async {
        let service = CatalogService(settings: settings)
        let applied = await model.pick(hit) { () async -> Bool in
            guard let result = await messages.attempt({
                try await service.applyReleaseFromSearch(trackId: trackId, hit: hit)
            }) else { return false }
            if result.applied.contains(trackId) { return true }
            messages.error(result.failed?.first(where: { $0.trackId == trackId })?.message ?? "Could not apply this release.")
            return false
        }
        guard applied else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onApplied()
        dismiss()
    }

    /// A hit picked from the library search, mapped onto the same
    /// `apply-release-from-search` wire shape the web studio uses for its own
    /// library-edition results (`searchHitFromLibrary` in release-matching.js).
    private static func searchHit(from libraryHit: LibraryReleaseSearchHit) -> IdentifySearchHit {
        IdentifySearchHit(
            source: libraryHit.source ?? "",
            artist: libraryHit.artist,
            title: nil,
            album: libraryHit.album,
            isrc: nil,
            recordingId: nil,
            releaseId: libraryHit.releaseId,
            releaseGroupId: nil,
            releaseType: nil,
            releaseFormat: nil,
            trackNumber: nil,
            trackTotal: nil,
            discNumber: nil,
            durationMs: nil,
            releaseDate: libraryHit.year,
            country: nil,
            label: nil,
            artworkUrl: libraryHit.artworkUrl
        )
    }
}
