import SwiftUI
import PhotosUI

/// Full metadata editor for an owned release — device attributes, tracklist,
/// and artwork — mirroring the web studio's release editor. Edits in place
/// when the release has a `catalog_job_id`; otherwise the only backend path
/// is a fresh editable copy, which this screen discloses up front. Also
/// doubles as the second half of "Add Release" (`AddReleaseView`), opened via
/// `init(newRelease:from:)` with a form that is written only when saved.
///
/// Save is the only way anything is written, and it is definitive: the
/// release is in the library when it returns. Cancel writes nothing.
struct EditReleaseView: View {
    /// `nil` for a new release and for the catalog session's current release
    /// — nothing to detach tracks from, and no "editing creates a copy"
    /// caveat applies.
    let release: LibraryRelease?
    var onSaved: () -> Void = {}

    @Environment(AppSettings.self) private var settings
    @Environment(MessageCenter.self) private var messages
    @Environment(\.dismiss) private var dismiss
    @Environment(NowPlayingModel.self) private var nowPlaying
    @State private var model: EditReleaseModel
    /// Set once a new release is saved while nothing plays: "Putting it on now?"
    @State private var nextRecordStarts: [RecordStart]?

    @State private var album = ""
    @State private var artist = ""
    @State private var label = ""
    @State private var country = ""
    @State private var releaseDate = ""
    @State private var releaseType = ""
    @State private var releaseFormat = "vinyl"
    @State private var notes = ""
    @State private var tracklist: [TracklistEntry] = []

    @State private var artworkItem: PhotosPickerItem?
    @State private var artworkPreview: Image?

    @State private var showDetachConfirm = false
    /// Form validation: said under the tracklist it is about, not as a message.
    @State private var missingTimes: String?
    @State private var didSeed = false

    private enum PendingTrackAction: Identifiable {
        case delete(entry: TracklistEntry, track: Track)
        case detach(entry: TracklistEntry, track: Track)

        var id: String {
            switch self {
            case let .delete(entry, _): return "delete-\(entry.id)"
            case let .detach(entry, _): return "detach-\(entry.id)"
            }
        }
    }
    @State private var pendingTrackAction: PendingTrackAction?

    init(release: LibraryRelease, onSaved: @escaping () -> Void = {}) {
        self.release = release
        self.onSaved = onSaved
        _model = State(initialValue: EditReleaseModel(release: release))
    }

    /// Edits the release behind an existing job — the catalog session's
    /// current release.
    init(jobId: Int64, edition: PendingRelease, onSaved: @escaping () -> Void = {}) {
        self.release = nil
        self.onSaved = onSaved
        _model = State(initialValue: EditReleaseModel(jobId: jobId, edition: edition))
    }

    /// A new release — the "cadastro" path from `AddReleaseView`. The form
    /// starts from `prefill` (a search hit's fields, or just a typed artist
    /// and album) and nothing is written until Save.
    init(newRelease prefill: PendingRelease, from hit: IdentifySearchHit? = nil, onSaved: @escaping () -> Void = {}) {
        self.release = nil
        self.onSaved = onSaved
        _model = State(initialValue: EditReleaseModel(newRelease: prefill, from: hit))
    }

    var body: some View {
        NavigationStack {
            Group {
                switch model.phase {
                case .loading:
                    LoadingView(label: "Loading release…")
                case let .error(message):
                    ErrorStateView(message: message) { Task { await model.load() } }
                case .loaded:
                    form
                }
            }
            .grooveScreenBackground()
            .navigationTitle(model.isNew ? "New Release" : "Edit Release")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        Task {
                            await model.discardUnsaved()
                            dismiss()
                        }
                    }
                }
                // One action, new release or not: Save writes the release and
                // puts it in the library.
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.isSaving ? "Saving…" : "Save") { Task { await save() } }
                        .disabled(model.isSaving || model.isUploadingArtwork)
                }
            }
        }
        .nextRecordPicker("Putting it on now?", starts: $nextRecordStarts, declineLabel: "Not Now") { start in
            guard let saved = model.edition, let source = saved.source, let releaseId = saved.releaseId else { return }
            Task {
                await messages.attempt {
                    try await nowPlaying.armNextRecord(source: source, releaseId: releaseId, start: start, settings: settings, messages: messages)
                }
            }
        }
        // The question is the last step of adding a release: answered or not, the editor closes.
        .onChange(of: nextRecordStarts) { old, new in
            if old != nil, new == nil { finishSaved() }
        }
        .task { model.configure(settings, messages: messages) }
        // The `jobId`/`newRelease` inits start with `model.edition` already
        // set — no transition ever happens for `onChange` below to catch, so
        // the form would stay blank without this explicit first pass.
        .task { seed(from: model.edition) }
        .onChange(of: model.edition) { _, new in seed(from: new) }
        .onChange(of: artworkItem) { _, item in
            guard let item else { return }
            Task { await uploadPickedArtwork(item) }
        }
    }

    private var form: some View {
        Form {
            if model.isCopy {
                Section {
                    Label(
                        "Editing creates a copy in your library — the original release stays untouched.",
                        systemImage: "doc.on.doc"
                    )
                    .font(.footnote)
                    .foregroundStyle(Brand.warn)
                }
            }

            Section("Artwork") {
                artworkRow
            }

            Section("Release") {
                TextField("Album", text: $album)
                TextField("Artist", text: $artist)
                TextField("Label", text: $label)
                TextField("Country", text: $country)
                TextField("Release Date (YYYY-MM-DD)", text: $releaseDate)
                    .keyboardType(.numbersAndPunctuation)
                Picker("Type", selection: $releaseType) {
                    Text("—").tag("")
                    Text("Studio album").tag("studio")
                    Text("Live").tag("live")
                    Text("Compilation").tag("compilation")
                    Text("Single").tag("single")
                    Text("EP").tag("ep")
                    Text("Soundtrack").tag("soundtrack")
                    Text("Other").tag("other")
                }
                Picker("Format", selection: $releaseFormat) {
                    Text("Vinyl").tag("vinyl")
                    Text("CD").tag("cd")
                    Text("Cassette").tag("cassette")
                    Text("Digital").tag("digital")
                    Text("Mixed").tag("mixed")
                }
            }

            Section("Notes") {
                TextField("Notes", text: $notes, axis: .vertical)
                    .lineLimit(3...6)
            }

            tracklistSection

            if let missingTimes {
                Section {
                    Text(missingTimes).foregroundStyle(Brand.err)
                }
            }

            if release != nil {
                Section {
                    if let message = model.detachMessage {
                        Text(message).foregroundStyle(Brand.ok)
                    }
                    Button(model.isDetaching ? "Detaching…" : "Detach All Tracks", role: .destructive) {
                        showDetachConfirm = true
                    }
                    .disabled(model.isDetaching)
                } footer: {
                    Text("Unlinks every catalog track from this edition. The edition and its tracklist stay in your library so you can rebuild it later.")
                        .foregroundStyle(Brand.muted)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .alert(
            "Save anyway?",
            isPresented: Binding(get: { model.forceSavePrompt != nil }, set: { if !$0 { model.forceSavePrompt = nil } }),
            presenting: model.forceSavePrompt
        ) { _ in
            Button("Save Anyway", role: .destructive) { Task { await save(force: true) } }
            Button("Cancel", role: .cancel) {}
        } message: { explanation in
            Text(explanation)
        }
        .confirmationDialog(
            "Detach all tracks from this release?",
            isPresented: $showDetachConfirm,
            titleVisibility: .visible
        ) {
            Button("Detach", role: .destructive) { Task { await model.detachTracks() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Fingerprints, enrich jobs, and play history for every track are deleted. The tracklist and edition stay, ready to re-recognize.")
        }
        .confirmationDialog(
            pendingTrackActionTitle,
            isPresented: Binding(get: { pendingTrackAction != nil }, set: { if !$0 { pendingTrackAction = nil } }),
            titleVisibility: .visible
        ) {
            if let action = pendingTrackAction {
                switch action {
                case let .delete(entry, track):
                    Button("Delete", role: .destructive) {
                        Task {
                            if await model.deleteTrack(track) {
                                tracklist.removeAll { $0.id == entry.id }
                                renumber()
                            }
                            pendingTrackAction = nil
                        }
                    }
                case .detach(_, let track):
                    Button("Detach") {
                        Task {
                            _ = await model.detachTrack(track)
                            pendingTrackAction = nil
                        }
                    }
                }
            }
            Button("Cancel", role: .cancel) { pendingTrackAction = nil }
        } message: {
            switch pendingTrackAction {
            case .delete:
                Text("Fingerprints, enrich jobs, and play history for this track are deleted, and it drops off the tracklist. This can't be undone.")
            case .detach:
                Text("Fingerprints, enrich jobs, and play history for this track are deleted, but its spot on the tracklist stays — you can re-recognize it later.")
            case nil:
                EmptyView()
            }
        }
    }

    private var pendingTrackActionTitle: String {
        guard let pendingTrackAction else { return "" }
        switch pendingTrackAction {
        case let .delete(entry, _): return "Delete \"\(entry.title ?? "this track")\"?"
        case let .detach(entry, _): return "Detach \"\(entry.title ?? "this track")\"?"
        }
    }

    private var artworkRow: some View {
        HStack(spacing: 14) {
            Group {
                if let artworkPreview {
                    artworkPreview.resizable().aspectRatio(contentMode: .fill)
                } else {
                    Artwork(raw: model.edition?.artworkUrl, cornerRadius: 10)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            // Read here: the picker's label closure is Sendable and can't touch the main-actor model.
            let isUploading = model.isUploadingArtwork
            PhotosPicker(selection: $artworkItem, matching: .images) {
                if isUploading {
                    HStack { ProgressView(); Text("Uploading…") }
                } else {
                    Text("Choose Photo")
                }
            }
            .disabled(isUploading)
            Spacer()
        }
    }

    @ViewBuilder
    private var tracklistSection: some View {
        Section {
            ForEach($tracklist) { $entry in
                let linkedTrack = model.trackId(for: entry).flatMap { id in model.catalogTracks.first { $0.id == id } }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        TextField("Pos", text: Binding(get: { entry.position ?? "" }, set: { entry.position = $0.nonEmpty }))
                            .frame(width: 44)
                        TextField("Title", text: Binding(get: { entry.title ?? "" }, set: { entry.title = $0.nonEmpty }))
                    }
                    HStack(spacing: 8) {
                        TextField("ISRC", text: Binding(get: { entry.isrc ?? "" }, set: { entry.isrc = $0.nonEmpty }))
                            .font(.caption)
                        Spacer()
                        // A track with no time cannot be saved, so the field
                        // says so before the Save button has to.
                        TextField("m:ss", text: durationBinding(for: entry))
                            .font(.caption.monospacedDigit())
                            .keyboardType(.numbersAndPunctuation)
                            .frame(width: 60)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(entry.hasDuration ? Brand.text : Brand.err)
                            .overlay(alignment: .trailing) {
                                if !entry.hasDuration {
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(Brand.err.opacity(0.5), lineWidth: 1)
                                        .frame(width: 64, height: 24)
                                        .allowsHitTesting(false)
                                }
                            }
                    }
                    if let linkedTrack, !linkedTrack.isPlaceholderStub {
                        Label("Recognized", systemImage: "checkmark.circle")
                            .font(.caption2)
                            .foregroundStyle(Brand.ok)
                    } else if linkedTrack != nil {
                        // groove-catalog materializes a placeholder row for
                        // every confirmed tracklist position (so offline
                        // mode has something to schedule against) — it looks
                        // like a normal track but nothing was ever actually
                        // played/recognized here yet.
                        Label("Not yet recognized", systemImage: "questionmark.circle")
                            .font(.caption2)
                            .foregroundStyle(Brand.muted)
                    }
                }
                .padding(.vertical, 4)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if let linkedTrack {
                        // A real catalog track is linked to this position —
                        // offer both destructive removal and non-destructive
                        // detach, distinctly, so the two aren't confused.
                        Button(role: .destructive) {
                            pendingTrackAction = .delete(entry: entry, track: linkedTrack)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        Button {
                            pendingTrackAction = .detach(entry: entry, track: linkedTrack)
                        } label: {
                            Label("Detach", systemImage: "link.slash")
                        }
                        .tint(Brand.teal)
                    } else {
                        // Nothing recognized here yet — this only edits the
                        // release.s tracklist metadata, no catalog track to
                        // affect, so a plain local removal is honest.
                        Button(role: .destructive) {
                            tracklist.removeAll { $0.id == entry.id }
                            renumber()
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }
            }
            .onMove { indices, newOffset in
                tracklist.move(fromOffsets: indices, toOffset: newOffset)
                renumber()
            }

            Button {
                let nextOrdinal = (tracklist.map(\.ordinal).max() ?? 0) + 1
                tracklist.append(TracklistEntry(position: nil, ordinal: nextOrdinal, isrc: nil, title: "New Track", durationMs: nil))
                // A blank position on a vinyl release is not "no label", it is
                // a label nobody has worked out yet; renumber gives it the
                // side it was appended to.
                renumber()
            } label: {
                Label("Add Track", systemImage: "plus")
            }
        } header: {
            Text("Tracklist")
        } footer: {
            Text("Drag to reorder; the play order is saved alongside position labels like \"A1\".")
                .foregroundStyle(Brand.muted)
        }
    }

    private func durationBinding(for entry: TracklistEntry) -> Binding<String> {
        Binding(
            get: { entry.durationMs.map { Format.duration($0) } ?? "" },
            set: { newValue in
                guard let index = tracklist.firstIndex(where: { $0.ordinal == entry.ordinal }) else { return }
                tracklist[index].durationMs = parseDuration(newValue)
            }
        )
    }

    private func parseDuration(_ text: String) -> Int64? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":")
        guard parts.count == 2, let m = Int(parts[0]), let s = Int(parts[1]) else { return nil }
        return Int64((m * 60 + s) * 1000)
    }

    /// A side reference like "A1" or "1-B", or nil for anything else.
    private static func vinylSideAndTrack(_ raw: String?) -> (side: String, track: Int)? {
        let value = (raw ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        guard !value.isEmpty else { return nil }
        for pattern in [#"^([A-D])[-.]?(\d{1,2})$"#, #"^(\d{1,2})[-.]?([A-D])$"#] {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
                  let r1 = Range(m.range(at: 1), in: value), let r2 = Range(m.range(at: 2), in: value)
            else { continue }
            let a = String(value[r1]), b = String(value[r2])
            if let n = Int(b) { return (a, n) }
            if let n = Int(a) { return (b, n) }
        }
        return nil
    }

    private static func isPlainNumber(_ raw: String?) -> Bool {
        let value = (raw ?? "").trimmingCharacters(in: .whitespaces)
        guard let n = Int(value) else { return false }
        return String(n) == value
    }

    /// Puts `ordinal` and the visible position label back in step with the rows'
    /// order, after a move, an insert or a delete.
    ///
    /// Renumbering only `ordinal` — which is what this used to do — moved the
    /// track and left every label where it was: the moved row kept its old
    /// number and nothing below it shifted, so the tracklist read 1,2,8,3,4 and
    /// the one number the operator can actually see was the wrong one.
    ///
    /// On a numeric release the labels are simply 1...n. On vinyl the label
    /// carries the side, so each side is numbered on its own and the letter is
    /// kept: a row's side comes from its own label, or from the row above it
    /// when it has none, which is how a track typed in as "8" and dragged into
    /// side A becomes A3. Best effort by design — anything that is neither a
    /// plain number nor a side reference ("1-3", "AA") is left as typed.
    private func renumber() {
        let refs = tracklist.map { Self.vinylSideAndTrack($0.position) }
        let vinyl = refs.contains { $0 != nil }
        var counters: [String: Int] = [:]
        var side = ""
        for index in tracklist.indices {
            tracklist[index].ordinal = index + 1
            let raw = (tracklist[index].position ?? "").trimmingCharacters(in: .whitespaces)
            guard vinyl else {
                if raw.isEmpty || Self.isPlainNumber(raw) {
                    tracklist[index].position = String(index + 1)
                }
                continue
            }
            if let ref = refs[index] { side = ref.side }
            guard !side.isEmpty else { continue }
            if refs[index] == nil, !raw.isEmpty, !Self.isPlainNumber(raw) { continue }
            counters[side, default: 0] += 1
            tracklist[index].position = side + String(counters[side] ?? 1)
        }
    }

    private func seed(from edition: PendingRelease?) {
        guard let edition, !didSeed else { return }
        didSeed = true
        album = edition.album ?? ""
        artist = edition.artist ?? ""
        label = edition.label ?? ""
        country = edition.country ?? ""
        releaseDate = edition.releaseDate ?? ""
        releaseType = edition.releaseType ?? ""
        releaseFormat = edition.releaseFormat?.lowercased().nonEmpty ?? "vinyl"
        notes = edition.userNotes ?? ""
        tracklist = (edition.tracklist ?? []).sorted { $0.ordinal < $1.ordinal }
    }

    private func formFields() -> UserReleaseFields {
        var fields = UserReleaseFields()
        fields.album = album
        fields.artist = artist
        fields.label = label
        fields.country = country
        fields.releaseDate = releaseDate
        fields.releaseType = releaseType
        fields.releaseFormat = releaseFormat
        fields.notes = notes
        fields.tracklist = tracklist
        return fields
    }

    /// Tracks with no duration.
    ///
    /// Every track needs one before a release can be saved: the
    /// album programme schedules a whole side from cumulative durations, so one
    /// blank row breaks the clock for every track after it — and it surfaces
    /// hours later as a mislabelled track, never as anything pointing back here.
    private var tracksMissingDuration: [String] {
        tracklist
            .filter { !$0.hasDuration }
            .map { entry in
                let where_ = entry.position?.nonEmpty ?? "#\(entry.ordinal)"
                guard let title = entry.title?.nonEmpty else { return where_ }
                return "\(where_) \(title)"
            }
    }

    private var missingDurationMessage: String {
        let missing = tracksMissingDuration
        let noun = missing.count == 1 ? "track" : "tracks"
        return "\(missing.count) \(noun) still need a time: \(missing.joined(separator: ", ")). "
            + "Every track needs a duration before the release can be saved."
    }

    private func save(force: Bool = false) async {
        // Checked here as well as on the server so the operator is told which
        // tracks, in the screen where the fields are, rather than being handed a
        // refusal after a round trip.
        guard tracksMissingDuration.isEmpty else {
            // Never forceable: a missing duration is not a judgement call the
            // operator can overrule — the schedule simply cannot be built.
            missingTimes = missingDurationMessage
            return
        }
        missingTimes = nil
        // Saving gives a new release its job, so ask before the save whether it is one.
        let adding = model.isNew
        if await model.save(formFields(), force: force) {
            if adding, let starts = playNowOffer() {
                nextRecordStarts = starts
            } else {
                finishSaved()
            }
        }
    }

    private func finishSaved() {
        onSaved()
        dismiss()
    }

    /// A release just added is usually the record about to go on: offer to say
    /// so, with the sides it can start from, while nothing plays. Nil when
    /// there is nothing to offer.
    private func playNowOffer() -> [RecordStart]? {
        guard nowPlaying.mayArmNextRecord, let saved = model.edition,
              saved.source?.nonEmpty != nil, saved.releaseId?.nonEmpty != nil else { return nil }
        let starts = recordStarts(saved.tracklist ?? [], releaseFormat: saved.releaseFormat)
        return starts.isEmpty ? nil : starts
    }

    private func uploadPickedArtwork(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        artworkPreview = Image(uiImage: UIImage(data: data) ?? UIImage())
        _ = await model.uploadArtwork(data, filename: "artwork.jpg", mimeType: "image/jpeg")
    }
}
