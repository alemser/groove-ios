import Foundation

/// Typed facade over `APIClient` for every groove-catalog endpoint the app uses.
/// Screens depend on this, not on raw paths, so the wire contract lives in one
/// place.
/// Percent-encodes one path segment. `.urlPathAllowed` deliberately permits
/// "/", so using it on a value that may contain a slash silently splits the
/// path into extra segments and hits the wrong route. This mirrors what the
/// web studio gets from `encodeURIComponent`.
func pathSegment(_ raw: String) -> String {
    let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
    return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
}

struct CatalogService {
    let api: APIClient

    init(settings: AppSettings) {
        self.api = APIClient(settings: settings)
    }

    // MARK: Status

    func status() async throws -> CatalogStatus {
        try await api.get("/status")
    }

    // MARK: Device power
    //
    // Both answer 202 about a second before the device starts going down, so
    // a success means "scheduled", not "done".

    func rebootDevice() async throws {
        try await api.postNoContent("/system/reboot")
    }

    func powerOffDevice() async throws {
        try await api.postNoContent("/system/poweroff")
    }

    // MARK: The board's name

    func boardName() async throws -> BoardName {
        try await api.get("/system/name")
    }

    /// Renames the board, and the receivers without a name of their own with it, or one
    /// receiver. "" goes back to the board's default name, or the receiver to the board's.
    /// Answers once the receivers have the name.
    func rename(_ target: NameTarget, to name: String) async throws -> BoardName {
        struct Body: Encodable { var name: String }
        let path = switch target {
        case .board: "/system/name"
        case let .receiver(receiver): "/system/name/\(receiver.rawValue)"
        }
        return try await api.put(path, body: Body(name: name), timeout: APIClient.slowAnswerTimeout)
    }

    // MARK: Board updates
    //
    // groove-catalog forwards these to groove-updater and its answer unchanged
    // (groove-updater `docs/contracts.md`); every one answers the status.

    func updateStatus() async throws -> UpdateStatus {
        try await api.get("/system/updates")
    }

    func setUpdatePreference(_ preference: UpdatePreference) async throws -> UpdateStatus {
        struct Body: Encodable { let preference: UpdatePreference }
        return try await api.put("/system/updates/preference", body: Body(preference: preference))
    }

    /// 400 for a name that is not a zone.
    func setUpdateTimeZone(_ timeZone: String) async throws -> UpdateStatus {
        struct Body: Encodable { let timeZone: String }
        return try await api.put("/system/updates/time_zone", body: Body(timeZone: timeZone))
    }

    /// Answers 202 with the status as the check starts; its result comes later.
    func checkForUpdates() async throws -> UpdateStatus {
        try await api.post("/system/updates/check", body: Empty())
    }

    func approveUpdate(release: String) async throws -> UpdateStatus {
        struct Body: Encodable { let release: String }
        return try await api.post("/system/updates/approval", body: Body(release: release))
    }

    /// The board also puts the release off for 24 h, as `remindAboutUpdate(.tomorrow)` does.
    func withdrawUpdateApproval() async throws -> UpdateStatus {
        try await api.delete("/system/updates/approval", as: UpdateStatus.self)
    }

    /// Puts `release` off; it stays available, and Settings still offers it.
    func remindAboutUpdate(release: String, _ remind: UpdateReminder) async throws -> UpdateStatus {
        struct Body: Encodable { let release: String; let remind: UpdateReminder }
        return try await api.post("/system/updates/reminder", body: Body(release: release, remind: remind))
    }

    /// The board's support log (groove-updater, forwarded): a gzip file for the user to
    /// send on, in `directory`. A board without the updater can't make one, and says so
    /// in plain words.
    func supportLog(into directory: URL) async throws -> URL {
        do {
            return try await api.download(
                "/system/logs", into: directory, fallbackName: "oceano.log.gz", timeout: Self.supportLogTimeout
            )
        } catch where error.meansNoUpdater {
            throw SupportLogError.unavailable
        } catch is LocalFileError {
            throw SupportLogError.onPhone
        }
    }

    /// Chosen: the support log is the slowest small answer, bounded by groove-catalog's
    /// 30 s write timeout; 10 s more for the LAN.
    private static let supportLogTimeout: TimeInterval = 40

    // MARK: Backup (groove-system docs/backup.md)

    /// When the last whole backup was downloaded from this board.
    func backupStatus() async throws -> BackupStatus {
        try await api.get("/system/backup")
    }

    /// Downloads a backup of the board into `directory` and returns the file.
    func downloadBackup(into directory: URL) async throws -> URL {
        do {
            return try await api.download(
                "/system/backup/download", into: directory, fallbackName: "oceano-backup.tar.gz", timeout: Self.backupTimeout
            )
        } catch is LocalFileError {
            throw BackupError.onPhone
        }
    }

    /// Sends a backup to the board, which restores it and restarts: the catalog stops
    /// answering for about a minute. 409 while something plays, 422 for a file it
    /// can't restore; a board without the updater can't restore at all. The board's
    /// answer is its update status as the restore was taken.
    func restoreBackup(_ file: URL) async throws -> UpdateStatus {
        let data: Data
        do {
            data = try await api.upload("/system/restore", file: file, contentType: "application/gzip", timeout: Self.backupTimeout)
        } catch where error.meansNoUpdater {
            throw BackupError.unavailable
        }
        do {
            return try APIClient.decoder.decode(UpdateStatus.self, from: data)
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }

    /// Chosen: groove-catalog snapshots both databases before the first byte of a
    /// backup, and reads a whole restore file before it answers; 2 min without a byte
    /// bounds either on a Pi Zero 2 W and still ends a dead connection.
    private static let backupTimeout: TimeInterval = 120

    // MARK: Tracks

    func track(id: Int64) async throws -> Track {
        try await api.get("/catalog/tracks/\(id)")
    }

    func trackProfile(id: Int64) async throws -> TrackProfile {
        try await api.get("/catalog/tracks/\(id)/profile")
    }

    @discardableResult
    func patchTrackDisplay(id: Int64, patch: TrackDisplayPatch) async throws -> Track {
        try await api.patch("/catalog/tracks/\(id)/display", body: patch)
    }

    func deleteTrack(id: Int64) async throws {
        try await api.delete("/catalog/tracks/\(id)")
    }

    func trackEnrichJob(id: Int64) async throws -> EnrichJobDetail {
        try await api.get("/catalog/tracks/\(id)/enrich-job")
    }

    func pendingReleaseTracks(limit: Int = 200) async throws -> [PendingReleaseTrack] {
        try await api.get("/catalog/tracks/pending-release", query: [
            .init(name: "limit", value: String(limit)),
        ], as: PendingReleaseTracksResponse.self).items
    }

    /// Attaches the release that `fromTrackId`'s track already has onto `trackId` —
    /// the primitive behind dragging an unconfirmed track onto an owned album card.
    func applyRelease(trackId: Int64, fromTrackId: Int64) async throws {
        struct Body: Encodable { let fromTrackId: Int64 }
        _ = try await api.post("/catalog/tracks/\(trackId)/apply-release", body: Body(fromTrackId: fromTrackId), as: EmptyResponse.self)
    }

    /// Re-matches `trackId` to a different release candidate entirely — e.g.
    /// swapping a wrongly-picked digital match for the vinyl edition actually
    /// owned. Distinct from editing a release, which only changes fields of
    /// whichever release is already confirmed rather than picking a new one.
    @discardableResult
    func applyReleaseFromSearch(trackId: Int64, hit: IdentifySearchHit) async throws -> ApplyReleaseResult {
        try await api.post("/catalog/tracks/\(trackId)/apply-release-from-search", body: hit, as: ApplyReleaseResult.self)
    }

    // MARK: Library releases

    func releases(query: String) async throws -> [LibraryRelease] {
        var items: [URLQueryItem] = []
        if !query.isEmpty { items.append(.init(name: "q", value: query)) }
        let resp: LibraryReleasesResponse = try await api.get("/catalog/releases", query: items)
        return resp.releases
    }

    func deleteLibraryRelease(source: String, releaseId: String) async throws {
        let s = pathSegment(source)
        let r = pathSegment(releaseId)
        try await api.delete("/catalog/library/releases/\(s)/\(r)")
    }

    func confirmedEdition(source: String, releaseId: String) async throws -> PendingRelease {
        try await api.get("/catalog/releases/confirmed/edition", query: [
            .init(name: "source", value: source),
            .init(name: "release_id", value: releaseId),
        ], as: ConfirmedEditionResponse.self).edition
    }

    /// Tracklist + owning job for the release currently playing a given track —
    /// what the Catalog Session screen uses to highlight the live tracklist and
    /// build its "Edit release" deep link.
    func confirmedEdition(trackId: Int64) async throws -> ConfirmedEditionResponse {
        try await api.get("/catalog/releases/confirmed/edition", query: [
            .init(name: "track_id", value: String(trackId)),
        ])
    }

    /// Library-scoped release search for the "needs association" picker — works fully
    /// offline (no enrichers required), unlike identifySearch(). Reuses the same store
    /// this repo's own confirmed-library browsing already searches.
    func searchLibraryReleases(query: String, limit: Int = 20) async throws -> [LibraryReleaseSearchHit] {
        try await api.get("/catalog/releases/confirmed/search", query: [
            .init(name: "q", value: query),
            .init(name: "limit", value: String(limit)),
        ], as: LibraryReleaseSearchResponse.self).items
    }

    /// Resolves a pending association against a picked release + tracklist position
    /// rather than an already-known track_id — the track may never have existed
    /// before (groove-identity#32 offline mode's first-ever play of that position).
    @discardableResult
    func associatePlayToReleaseRow(epoch: UInt64, source: String, releaseId: String, ordinal: Int) async throws -> EmptyResponse {
        try await api.post(
            "/catalog/plays/\(epoch)/associate-release",
            body: ReleaseRowRequest(source: source, releaseId: releaseId, ordinal: ordinal),
            as: EmptyResponse.self
        )
    }

    func detachLibraryEditionTracks(source: String, releaseId: String) async throws {
        let s = pathSegment(source)
        let r = pathSegment(releaseId)
        _ = try await api.post("/catalog/library/releases/\(s)/\(r)/detach-tracks", body: Empty(), as: EmptyResponse.self)
    }

    /// Unlinks ONE catalog track from an edition (fingerprints/plays/enrich
    /// jobs for just that track are dropped) while keeping its tracklist
    /// position — the release shape survives, unlike `deleteTrack`.
    func detachLibraryEditionTrack(source: String, releaseId: String, trackId: Int64) async throws {
        let s = pathSegment(source)
        let r = pathSegment(releaseId)
        _ = try await api.post("/catalog/library/releases/\(s)/\(r)/tracks/\(trackId)/detach", body: Empty(), as: EmptyResponse.self)
    }

    func releaseTracks(source: String, releaseId: String) async throws -> [Track] {
        let s = pathSegment(source)
        let r = pathSegment(releaseId)
        return try await api.get("/catalog/library/releases/\(s)/\(r)/tracks", as: TrackListResponse.self).items
    }

    // MARK: Enrich / review

    func enrichJob(id: Int64) async throws -> EnrichJobDetail {
        try await api.get("/catalog/enrich/jobs/\(id)")
    }

    /// Asks the providers again with the job's own artist, title and album and
    /// keeps what they find as candidates. A failed job comes back complete,
    /// with or without candidates.
    func searchEnrichJobAgain(id: Int64) async throws {
        try await api.postNoContent("/catalog/enrich/jobs/\(id)/search", timeout: APIClient.slowAnswerTimeout)
    }

    /// Copies a job's candidate into the user's own editable release, for a
    /// tracklist the release check refused. Saving it in the editor is what
    /// confirms the job; closing unsaved drops it.
    func forkCandidate(jobId: Int64, pendingReleaseId: Int64) async throws -> PendingRelease {
        try await api.post(
            "/catalog/enrich/jobs/\(jobId)/user-release/fork",
            body: CandidateForkRequest(pendingReleaseId: pendingReleaseId),
            as: CandidateForkResponse.self
        ).draft
    }

    @discardableResult
    func confirmRelease(id: Int64, force: Bool = false) async throws -> PendingRelease {
        var items: [URLQueryItem] = []
        if force { items.append(.init(name: "force", value: "1")) }
        return try await api.post("/catalog/enrich/releases/\(id)/confirm", query: items, body: Empty(), as: PendingRelease.self)
    }

    func discardRelease(id: Int64) async throws {
        try await api.postNoContent("/catalog/enrich/releases/\(id)/discard")
    }

    /// Turns an armed album-programme session user-confirmed so offline mode
    /// assigns subsequent tracks from the tracklist automatically for the rest of
    /// this sitting. Best-effort: a 409 just means no session was armed.
    func confirmAlbumProgrammeSession() async throws {
        try await api.postNoContent("/identity/album-programme/confirm-session")
    }

    /// Answers "which pressing is playing" (groove-identity#38), or changes the
    /// pressing the board chose by itself (`/status` `edition_notice`): it is
    /// accepted at any time in the session, not only while a question is open.
    ///
    /// The operator's answer outranks every acoustic and metadata signal,
    /// because all of them were only ever trying to infer what the operator can
    /// simply state. It locks the session onto that edition's tracklist — so
    /// the numbering and cover follow the pressing actually on the platter —
    /// and is remembered for the album, so the same record is not queried on
    /// every play. Catalog rows are not moved.
    func chooseAlbumProgrammeEdition(source: String, releaseId: String) async throws {
        try await api.postNoContent(
            "/identity/album-programme/choose-edition",
            body: ["source": source, "release_id": releaseId]
        )
    }

    /// Says which record goes on next (groove-identity's next record): the
    /// first capture of it Oceano can't name is named as `ordinal`, the first
    /// track of the side picked. Refused while a record plays.
    /// Answers the record as the board now waits for it: until when, and what it will show.
    func armNextRecord(source: String, releaseId: String, ordinal: Int) async throws -> NextRecord {
        try await api.put(
            "/identity/album-programme/next-record",
            body: ReleaseRowRequest(source: source, releaseId: releaseId, ordinal: ordinal),
            as: NextRecord.self
        )
    }

    func cancelNextRecord() async throws {
        try await api.delete("/identity/album-programme/next-record")
    }

    /// Keeps the edition that is showing: puts the pressing question away
    /// unanswered, or accepts the pressing the board chose by itself, which
    /// takes `edition_notice` off `/status`.
    func dismissAlbumProgrammeEditionQuestion() async throws {
        try await api.postNoContent("/identity/album-programme/dismiss-edition-question")
    }

    // MARK: User release editing
    //
    // A save is one request that writes the release and puts it in the
    // library. There is no intermediate state to carry between calls.

    /// Opens the edit session from the LIBRARY RELEASE itself rather than
    /// through its `catalog_job_id`. `catalog_job_id` names the job that
    /// *created* the release, which may be gone, so resolving through it
    /// 404s or races a job GC into a dangling foreign key on save (see
    /// `PrepareUserReleaseForEditByRelease`'s doc comment server-side). The
    /// web studio opens it the same way.
    func libraryReleaseEdition(source: String, releaseId: String) async throws -> UserReleaseEditionResponse {
        let s = pathSegment(source)
        let r = pathSegment(releaseId)
        return try await api.get("/catalog/library/releases/\(s)/\(r)/edition")
    }

    /// Saves the release behind `jobId` — written and in the library when
    /// this returns.
    @discardableResult
    func saveUserRelease(jobId: Int64, _ fields: UserReleaseFields, force: Bool = false) async throws -> SavedUserReleaseResponse {
        try await api.put("/catalog/enrich/jobs/\(jobId)/user-release", query: forceQuery(force), body: fields)
    }

    /// Creates a release from the whole form in one request. `hit` is the
    /// search result the form was prefilled from, kept as the release's origin.
    @discardableResult
    func saveNewUserRelease(_ fields: UserReleaseFields, from hit: IdentifySearchHit?, force: Bool = false) async throws -> SavedUserReleaseResponse {
        try await api.post(
            "/catalog/user-releases/save", query: forceQuery(force),
            body: NewUserReleaseRequest(fields: fields, from: hit), as: SavedUserReleaseResponse.self
        )
    }

    /// A search hit's metadata and tracklist, for prefilling a new release.
    /// Creates nothing — the release exists only once it is saved.
    func prefillUserRelease(from hit: IdentifySearchHit) async throws -> PendingRelease {
        let resp = try await api.post(
            "/catalog/user-releases/prefill-from-search", body: hit, as: PrefillUserReleaseResponse.self
        )
        return resp.release
    }

    private func forceQuery(_ force: Bool) -> [URLQueryItem] {
        force ? [.init(name: "force", value: "1")] : []
    }

    /// Makes an editable `user` copy of a reference release that has no job
    /// to edit through. The copy is not in the library until it is saved; the
    /// editor discards it if left without saving.
    @discardableResult
    func forkUserReleaseFromLibrary(source: String, releaseId: String) async throws -> LibraryForkResponse {
        try await api.post("/catalog/user-releases/fork-from-library", body: LibraryForkRequest(source: source, releaseId: releaseId))
    }

    func uploadUserReleaseArtwork(jobId: Int64, imageData: Data, filename: String, mimeType: String) async throws -> UserReleaseArtworkResponse {
        try await api.postMultipart(
            "/catalog/enrich/jobs/\(jobId)/user-release/artwork",
            fieldName: "artwork", filename: filename, mimeType: mimeType, data: imageData
        )
    }

    // MARK: Library suggestions
    //
    // Albums recognized but not in the library (groove-catalog#24). The
    // server never adds one on its own; these are the user's answers.

    func librarySuggestions(alternatives: Int = 5) async throws -> LibrarySuggestionsResponse {
        try await api.get("/catalog/library/suggestions", query: [
            .init(name: "alternatives", value: String(alternatives)),
        ])
    }

    func librarySuggestion(id: Int64, alternatives: Int) async throws -> LibrarySuggestion {
        try await api.get("/catalog/library/suggestions/\(id)", query: [
            .init(name: "alternatives", value: String(alternatives)),
        ])
    }

    /// Adds the chosen edition to the library as the user's own copy, linked
    /// to the recognized tracks. A 422 means its tracklist failed the confirm
    /// check (see `ConfirmPreflightError`); `force` overrides it unless a
    /// duration is missing.
    @discardableResult
    func acceptLibrarySuggestion(id: Int64, edition: LibrarySuggestionEdition, force: Bool = false) async throws -> LibrarySuggestionAcceptResponse {
        try await api.post(
            "/catalog/library/suggestions/\(id)/accept", query: forceQuery(force),
            body: LibraryForkRequest(source: edition.source, releaseId: edition.releaseId),
            as: LibrarySuggestionAcceptResponse.self
        )
    }

    /// Copies the chosen edition into an editable copy without adding it.
    /// The suggestion stays open until that edition is saved.
    func forkLibrarySuggestion(id: Int64, edition: LibrarySuggestionEdition) async throws -> LibraryForkResponse {
        try await api.post(
            "/catalog/library/suggestions/\(id)/fork",
            body: LibraryForkRequest(source: edition.source, releaseId: edition.releaseId),
            as: LibraryForkResponse.self
        )
    }

    /// "Not now": the library is untouched and the album isn't suggested
    /// again for the rest of the sitting.
    func dismissLibrarySuggestion(id: Int64) async throws {
        _ = try await api.post("/catalog/library/suggestions/\(id)/dismiss", body: Empty(), as: EmptyResponse.self)
    }

    // MARK: Pending associations

    func pendingAssociations() async throws -> PendingAssociationsResponse {
        try await api.get("/catalog/plays/pending-association")
    }

    func associatePlay(epoch: UInt64, trackId: Int64) async throws {
        struct Body: Encodable { let trackId: Int64 }
        _ = try await api.post("/catalog/plays/\(epoch)/associate", body: Body(trackId: trackId), as: EmptyResponse.self)
    }

    /// Accepts a server-suggested pending item, tagging the resolution `source`
    /// as `album_programme` rather than `manual` — distinct from `associatePlay`,
    /// which the identity backend always tags manual regardless of whether a
    /// suggestion existed.
    func confirmProgrammeSuggestion(epoch: UInt64) async throws {
        _ = try await api.post("/catalog/plays/\(epoch)/confirm-programme-suggestion", body: Empty(), as: EmptyResponse.self)
    }

    func dismissPendingAssociation(epoch: UInt64) async throws {
        _ = try await api.post("/catalog/plays/\(epoch)/dismiss-pending-association", body: Empty(), as: EmptyResponse.self)
    }

    /// Removes a play record outright — for rejecting an already-confirmed but
    /// wrong recognition when there's nothing worth re-identifying it as.
    func deletePlay(epoch: UInt64) async throws {
        try await api.delete("/catalog/plays/\(epoch)")
    }

    /// Free-text search across the library and enabled providers (MusicBrainz/Discogs/
    /// iTunes) for manually identifying a play — the "never heard before" recovery path.
    func identifySearch(query: String, limit: Int = 25) async throws -> [IdentifySearchHit] {
        try await api.get("/catalog/identify/search", query: [
            .init(name: "q", value: query),
            .init(name: "limit", value: String(limit)),
        ], as: IdentifySearchResponse.self).items
    }

    /// Explicit artist/album lookup — the "Add Release" screen's search, matching
    /// the web studio's "Lookup using enrichers" (separate fields, not a single
    /// free-text query, and only fired on an explicit search rather than per keystroke).
    func identifySearch(artist: String, album: String, limit: Int = 25) async throws -> [IdentifySearchHit] {
        try await api.get("/catalog/identify/search", query: [
            .init(name: "artist", value: artist),
            .init(name: "album", value: album),
            .init(name: "limit", value: String(limit)),
        ], as: IdentifySearchResponse.self).items
    }

    /// Exact-edition lookup by EAN/UPC — mirrors the web studio's dedicated
    /// barcode field. One barcode names one pressing, so this always wins
    /// over a pinned/artist+album search server-side (domain.EnrichRequest.
    /// PrimaryBarcode); a typed or scanned barcode alone is enough to search.
    func identifySearch(barcode: String, limit: Int = 25) async throws -> [IdentifySearchHit] {
        try await api.get("/catalog/identify/search", query: [
            .init(name: "barcode", value: barcode),
            .init(name: "limit", value: String(limit)),
        ], as: IdentifySearchResponse.self).items
    }

    /// Identifies a play from scratch — creates the track, records the play, and queues
    /// enrichment — either from a picked search hit or fully typed-in metadata.
    @discardableResult
    func manualIdentify(epoch: UInt64, artist: String, title: String, album: String? = nil, hit: IdentifySearchHit? = nil) async throws -> ManualIdentifyResponse {
        struct Body: Encodable {
            let artist: String
            let title: String
            let album: String?
            let isrc: String?
            let source: String?
            let recordingId: String?
            let releaseId: String?
        }
        let body = Body(
            artist: artist, title: title, album: album?.nonEmpty ?? hit?.album,
            isrc: hit?.isrc, source: hit?.source, recordingId: hit?.recordingId, releaseId: hit?.releaseId
        )
        return try await api.post("/catalog/plays/\(epoch)/identify", body: body)
    }

    // MARK: Enricher providers (settings)

    func enrichers() async throws -> EnrichersView {
        try await api.get("/enrich/providers")
    }

    func setEnricherEnabled(id: String, enabled: Bool) async throws {
        struct Body: Encodable { let enabled: Bool }
        _ = try await api.patch("/enrich/providers/\(id)", body: Body(enabled: enabled), as: EmptyResponse.self)
    }

    // MARK: Stylus

    func stylusState() async throws -> StylusState {
        try await api.get("/catalog/stylus")
    }

    /// The Home and Hi-Fi summaries: every stylus on a turntable. The hi-fi is
    /// asked for the turntables' names only when several are on.
    func stylusSummary() async throws -> StylusSummary {
        guard let inventory = try await stylusInventoryIfAny() else {
            return StylusSummary(mounted: [try await stylusState().mountedEntry].compactMap { $0 }, equipment: nil, hasOthers: false)
        }
        let mounted = inventory.allMounted
        return StylusSummary(mounted: mounted, equipment: mounted.count > 1 ? try? await rigEquipment() : nil,
                             hasOthers: !inventory.others.isEmpty)
    }

    func stylusCatalog() async throws -> [StylusCatalogItem] {
        try await api.get("/catalog/stylus/catalog", as: StylusCatalogResponse.self).items
    }

    @discardableResult
    func putStylusProfile(_ req: StylusSaveRequest) async throws -> StylusState {
        try await api.put("/catalog/stylus", body: req)
    }

    @discardableResult
    func replaceStylusProfile(_ req: StylusSaveRequest) async throws -> StylusState {
        try await api.post("/catalog/stylus/replace", body: req)
    }

    // Every inventory write answers with the whole inventory and the undo that
    // takes it back (groove-catalog docs/stylus-policy.md); a refusal is a 400
    // with its reason.

    func stylusInventory() async throws -> StylusInventory {
        try await api.get("/catalog/styli")
    }

    /// Nil on a board a release behind, which has no inventory (404). Any other
    /// failure is not one, and throws.
    func stylusInventoryIfAny() async throws -> StylusInventory? {
        do {
            return try await stylusInventory()
        } catch let APIError.http(status, _) where status == 404 {
            return nil
        }
    }

    func registerStylus(_ req: StylusRegisterRequest) async throws -> StylusWriteAnswer {
        try await stylusWrite("/catalog/styli", "POST", req)
    }

    func updateStylus(id: Int64, _ req: StylusSaveRequest) async throws -> StylusWriteAnswer {
        try await stylusWrite("/catalog/styli/\(id)", "PUT", req)
    }

    func deleteStylus(id: Int64) async throws -> StylusWriteAnswer {
        try await stylusWrite("/catalog/styli/\(id)", "DELETE", Optional<Empty>.none)
    }

    /// `mount`, `unmount`, `retire` or `unretire`; `at` nil is now. `turntable`
    /// is for a mount: nil is the one in use.
    func stylusAction(id: Int64, _ action: StylusAction, at: Date? = nil, turntable: String? = nil) async throws -> StylusWriteAnswer {
        try await stylusWrite("/catalog/styli/\(id)/\(action.rawValue)", "POST",
                              StylusAtRequest(at: at.map(Format.wire), turntableId: turntable))
    }

    func addStylusMount(id: Int64, _ req: StylusPeriodRequest) async throws -> StylusWriteAnswer {
        try await stylusWrite("/catalog/styli/\(id)/mounts", "POST", req)
    }

    func editStylusMount(id: Int64, mountId: Int64, _ req: StylusPeriodRequest) async throws -> StylusWriteAnswer {
        try await stylusWrite("/catalog/styli/\(id)/mounts/\(mountId)", "PUT", req)
    }

    func deleteStylusMount(id: Int64, mountId: Int64) async throws -> StylusWriteAnswer {
        try await stylusWrite("/catalog/styli/\(id)/mounts/\(mountId)", "DELETE", Optional<Empty>.none)
    }

    /// Which turntable the vinyl heard played on. A board a release behind
    /// has no such list, and can't name turntables either.
    func stylusListenings() async throws -> [StylusListening] {
        try await api.get("/catalog/styli/listenings", as: StylusListeningList.self).items
    }

    /// The owner's answer to it; the list after it.
    func answerStylusListening(_ answer: StylusListeningAnswer) async throws -> [StylusListening] {
        let list: StylusListeningList = try await api.post("/catalog/styli/listenings", body: answer)
        return list.items
    }

    /// The styli by turntable; nil from a board that can't name turntables, or with no answer.
    func turntableStyli() async -> StylusInventory? {
        guard (try? await stylusListenings()) != nil else { return nil }
        return try? await stylusInventory()
    }

    /// Takes back the write the undo came from; the answer is the inventory as it was.
    func undoStylus(_ undo: StylusUndo) async throws -> StylusInventory {
        try await api.postRawJSON("/catalog/styli/undo", jsonBody: undo.json)
    }

    /// One inventory write: its inventory decoded, and its `undo` kept as the
    /// JSON it came in, to go back unchanged.
    private func stylusWrite<Body: Encodable>(_ path: String, _ method: String, _ body: Body?) async throws -> StylusWriteAnswer {
        let data = try await api.sendForData(path, method: method, body: body)
        do {
            let inventory = try APIClient.decoder.decode(StylusInventory.self, from: data)
            let undo = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["undo"] as? [String: Any]
            return StylusWriteAnswer(
                inventory: inventory,
                undo: try undo.map { StylusUndo(json: try JSONSerialization.data(withJSONObject: $0)) }
            )
        } catch {
            throw APIError.decoding(String(describing: error))
        }
    }

    // MARK: Rig (amplifier, equipment, remote — proxied to groove-rig via `/rig/*`)

    func rigStatus() async throws -> RigSnapshot {
        try await api.get("/rig/status")
    }

    /// Fires a no-body action (`power_toggle`, `volume_up/down`, `next/prev_input`, …)
    /// against a target. The server responds with the full refreshed snapshot.
    @discardableResult
    func rigAction(target: String = "amplifier", action: String) async throws -> RigSnapshot {
        try await api.post("/rig/targets/\(target)/actions/\(action)", body: Empty())
    }

    @discardableResult
    func rigSelectInput(inputId: String, currentInputId: String?) async throws -> RigSnapshot {
        try await api.post(
            "/rig/targets/amplifier/actions/select_input",
            body: RigSelectInputRequest(inputId: inputId, currentInputId: currentInputId)
        )
    }

    /// Safe, idempotent power control — waits out the amplifier's warm-up window
    /// rather than blindly toggling, unlike a raw `power_toggle` action.
    func rigEnsurePowerOn() async throws -> RigPowerStatus {
        try await api.post("/rig/observe/power/ensure_on", body: Empty())
    }

    func rigEnsurePowerOff() async throws -> RigPowerStatus {
        try await api.post("/rig/observe/power/ensure_off", body: Empty())
    }

    /// The amplifier's own reading of its state, from its state provider —
    /// not an inference like `power` above.
    func rigObserveAmplifier() async throws -> RigAmplifierObservation {
        try await api.get("/rig/observe/amplifier")
    }

    /// Realigns the server's notion of the active input after it was changed
    /// physically (front panel / bundled remote) rather than through this app.
    func rigResyncActiveInput(inputId: String) async throws {
        _ = try await api.post(
            "/rig/runtime/active_input",
            body: RigActiveInputRequest(inputId: inputId),
            as: EmptyResponse.self
        )
    }

    // MARK: Rig rules

    /// The rules, and the kinds of rule this rig offers.
    func rigRules() async throws -> RigRuleListResponse {
        try await api.get("/rig/rules")
    }

    @discardableResult
    func rigCreateRule(_ req: RigRuleCreateRequest) async throws -> RigRule {
        try await api.post("/rig/rules", body: req)
    }

    @discardableResult
    func rigPatchRule(id: String, _ patch: RigRulePatchRequest) async throws -> RigRule {
        try await api.patch("/rig/rules/\(id)", body: patch)
    }

    // MARK: Rig equipment

    func rigEquipment() async throws -> [RigEquipmentItem] {
        try await api.get("/rig/equipment", as: RigEquipmentListResponse.self).items
    }

    @discardableResult
    func rigCreateEquipment(_ req: RigEquipmentSaveRequest) async throws -> RigEquipmentItem {
        try await api.post("/rig/equipment", body: req)
    }

    func rigDeleteEquipment(id: String) async throws {
        try await api.delete("/rig/equipment/\(id)")
    }

    @discardableResult
    func rigPatchEquipment(id: String, _ patch: RigEquipmentPatchRequest) async throws -> RigEquipmentItem {
        try await api.patch("/rig/equipment/\(id)", body: patch)
    }

    // MARK: Rig amplifier configuration & profiles

    /// Must be called fresh right before building a `rigPatchAmplifier` body —
    /// the endpoint merges by field presence, so patching from a stale/partial
    /// value silently zeroes whatever it doesn't include.
    func rigAmplifierConfig() async throws -> RigAmplifierConfig {
        try await api.get("/rig/amplifier")
    }

    @discardableResult
    func rigPatchAmplifier(_ patch: RigAmplifierConfig) async throws -> RigAmplifierConfig {
        try await api.patch("/rig/amplifier", body: patch)
    }

    func rigFormatHint() async throws -> RigFormatHint {
        try await api.get("/rig/amplifier/format-hint")
    }

    @discardableResult
    func rigSetFormatHint(useAmplifierInput: Bool) async throws -> RigFormatHint {
        try await api.patch("/rig/amplifier/format-hint", body: RigFormatHint(useAmplifierInput: useAmplifierInput))
    }

    func rigAmplifierProfiles() async throws -> RigAmplifierProfilesResponse {
        try await api.get("/rig/amplifier/profiles")
    }


    func rigDeleteProfile(id: String) async throws {
        try await api.delete("/rig/amplifier/profiles", query: [.init(name: "profile_id", value: id)])
    }

    /// Switching never needs confirming: groove-rig saves edits into the
    /// active profile as they're made, so there's nothing to lose.
    @discardableResult
    func rigActivateProfile(id: String) async throws -> RigOkResponse {
        try await api.post("/rig/amplifier/profiles/activate", body: RigProfileActivateRequest(profileId: id))
    }

    @discardableResult
    func rigDuplicateProfile(_ req: RigProfileDuplicateRequest) async throws -> RigOkResponse {
        try await api.post("/rig/amplifier/profiles", body: req)
    }

    /// Drops this installation's changes to a built-in profile.
    @discardableResult
    func rigResetProfile(id: String) async throws -> RigOkResponse {
        try await api.post("/rig/amplifier/profiles/reset", body: RigProfileResetRequest(profileId: id))
    }

    func rigExportProfile(id: String) async throws -> RigProfileExportDoc {
        try await api.get("/rig/amplifier/profiles/export", query: [.init(name: "profile_id", value: id)])
    }

    @discardableResult
    func rigImportProfile(_ doc: RigProfileExportDoc) async throws -> RigOkResponse {
        try await api.post("/rig/amplifier/profiles/import", body: doc)
    }

    // MARK: Rig sessions (IR learn / pair)

    /// Learns a button and, with `register`, adds it to the target only once
    /// the code is captured. `action` nil + `label` = a custom-named button.
    @discardableResult
    func rigStartLearn(targetId: String, action: String?, label: String? = nil, register: Bool = true) async throws -> RigSessionSummary {
        try await api.post(
            "/rig/sessions/learn",
            body: RigLearnRequest(backendId: nil, targetId: targetId, action: action, timeoutSecs: 30,
                                  register: register, label: label)
        )
    }

    func rigSession(id: String) async throws -> RigSessionSummary {
        try await api.get("/rig/sessions/\(id)")
    }

    /// Pairs `backendId` with the bridge at `host`; poll `rigSession` for
    /// the outcome.
    func rigStartPair(backendId: String, host: String) async throws -> RigSessionSummary {
        try await api.post("/rig/sessions/pair", body: RigPairRequest(backendId: backendId, host: host))
    }

    // MARK: Rig switch, bridges, amplifier removal

    func rigControl() async throws -> RigControl {
        try await api.get("/rig/control")
    }

    @discardableResult
    func rigSetControl(enabled: Bool) async throws -> RigControl {
        try await api.patch("/rig/control", body: RigControl(enabled: enabled))
    }

    // MARK: DeviceLink devices (groove-rig docs/devicelink.md)

    /// The "DeviceLink devices" switch: whether the rig looks for DeviceLink
    /// bridges on the network, and whether this board has DeviceLink at all.
    func rigDeviceLink() async throws -> RigDeviceLinkSwitch {
        try await api.get("/rig/devicelink")
    }

    @discardableResult
    func rigSetDeviceLink(enabled: Bool) async throws -> RigDeviceLinkSwitch {
        try await api.patch("/rig/devicelink", body: RigControl(enabled: enabled))
    }

    /// The devices found, added or not; fails (409) while the switch is off.
    func rigDeviceLinkDevices() async throws -> [RigDeviceLinkDevice] {
        try await api.get("/rig/devicelink/devices", as: RigDeviceLinkListResponse.self).items
    }

    /// Runs a discovery round now (~2 s) and answers the same list.
    func rigScanDeviceLink() async throws -> [RigDeviceLinkDevice] {
        try await api.post("/rig/devicelink/scan", body: Empty(), as: RigDeviceLinkListResponse.self).items
    }

    @discardableResult
    func rigAddDeviceLinkDevice(name: String) async throws -> RigDeviceLinkDevice {
        try await api.post("/rig/devicelink/devices/\(name)/add", body: Empty())
    }

    /// Removes everything adding the device created.
    func rigRemoveDeviceLinkDevice(name: String) async throws {
        try await api.delete("/rig/devicelink/devices/\(name)")
    }

    func rigBackends() async throws -> [RigBackend] {
        try await api.get("/rig/backends", as: RigBackendListResponse.self).items
    }

    /// Searches the network for bridges; groove-rig answers after ~4 s.
    func rigDiscoverBridges(backendId: String) async throws -> [RigDiscoveredBridge] {
        try await api.post("/rig/backends/\(backendId)/discover", body: Empty(), as: RigDiscoverResponse.self).items
    }

    /// "No amplifier": its settings, wiring and codes stay in its profile.
    func rigRemoveAmplifier() async throws {
        try await api.delete("/rig/amplifier")
    }

    /// Steps bass/treble on a tone-mode amplifier (Bass/Treble key + Volume ±).
    @discardableResult
    func rigTone(control: String, direction: String) async throws -> RigSnapshot {
        try await api.post("/rig/targets/amplifier/tone", body: RigToneRequest(control: control, direction: direction))
    }

    /// One balance step, through the amplifier's control endpoint.
    @discardableResult
    func rigBalance(direction: String) async throws -> RigSnapshot {
        try await api.post("/rig/targets/amplifier/balance", body: RigBalanceRequest(direction: direction))
    }

    /// Loudness or speakers on or off, through the amplifier's control endpoint.
    @discardableResult
    func rigSwitch(control: String, on: Bool) async throws -> RigSnapshot {
        try await api.post("/rig/targets/amplifier/switch", body: RigSwitchRequest(control: control, on: on))
    }

    /// Stops a running learn; a press arriving afterwards is discarded.
    func rigCancelSession(id: String) async throws {
        try await api.delete("/rig/sessions/\(id)")
    }

    // MARK: Button vocabulary, templates, per-button edits

    func rigActionVocabulary() async throws -> RigActionVocabulary {
        try await api.get("/rig/actions")
    }

    func rigEquipmentTemplates() async throws -> [RigEquipmentTemplate] {
        try await api.get("/rig/equipment/templates", as: RigEquipmentTemplateList.self).items
    }

    func rigEquipmentModels() async throws -> [RigEquipmentModel] {
        try await api.get("/rig/equipment/models", as: RigEquipmentModelList.self).items
    }

    /// Renames a button; an empty label restores its default name.
    @discardableResult
    func rigRenameEquipmentAction(target: String, action: String, label: String) async throws -> RigEquipmentItem {
        try await api.patch("/rig/equipment/\(target)/actions/\(action)", body: RigEquipmentActionRequest(label: label))
    }

    /// Removes a button and its learned code.
    /// Adds a button without learning it (its code ships with the model).
    @discardableResult
    func rigAddEquipmentAction(target: String, action: String) async throws -> RigEquipmentItem {
        try await api.post("/rig/equipment/\(target)/actions", body: RigEquipmentAddActionRequest(id: action))
    }

    func rigRemoveEquipmentAction(target: String, action: String) async throws {
        try await api.delete("/rig/equipment/\(target)/actions/\(action)")
    }

    // MARK: Remote layout

    func rigRemoteLayout() async throws -> RigRemoteLayout {
        try await api.get("/rig/remote/layout")
    }

    @discardableResult
    func rigSaveRemoteLayout(_ layout: RigRemoteLayout) async throws -> RigRemoteLayout {
        try await api.put("/rig/remote/layout", body: layout)
    }

    func rigResetRemoteLayout() async throws {
        try await api.delete("/rig/remote/layout")
    }

    func rigUnlearn(target: String, action: String) async throws {
        try await api.delete("/rig/targets/\(target)/actions/\(action)")
    }

    // MARK: Streaming (`/rig/streaming/*`, groove-rig's own reverse proxy to
    // groove-detector's `/extras*` and `/audio-outputs*`, chained through the
    // same `/rig/*` hop everything else here goes through)

    func streamingExtras() async throws -> StreamingExtrasResponse {
        try await api.get("/rig/streaming/extras")
    }

    /// Starts the change; it runs on the board and `pending` shows it until done.
    @discardableResult
    func setStreamingExtra(_ name: StreamingExtraName, enabled: Bool) async throws -> StreamingExtrasResponse {
        try await api.post("/rig/streaming/extras/\(name.rawValue)", body: SetStreamingExtraRequest(enabled: enabled))
    }

    func rigAudioOutputs() async throws -> RigAudioOutputsResponse {
        try await api.get("/rig/streaming/audio-outputs")
    }

    @discardableResult
    func rigSelectAudioOutput(device: String) async throws -> RigAudioOutputsResponse {
        try await api.post("/rig/streaming/audio-outputs/select", body: RigSelectAudioOutputRequest(device: device))
    }

    // MARK: Audio input (`/rig/capture/*`, groove-rig's reverse proxy to
    // groove-detector's `/capture/*` — input mode, capture gain, level meter)

    func rigCaptureLevel() async throws -> CaptureLevel {
        try await api.get("/rig/capture/level")
    }

    @discardableResult
    func rigSetCaptureGain(step: Int) async throws -> CaptureGainApplied {
        try await api.put("/rig/capture/gain", body: CaptureGainStepRequest(captureGainStep: step))
    }

    @discardableResult
    func rigSetCaptureInputLevel(_ level: CaptureInputLevel) async throws -> CaptureInputLevelBody {
        try await api.put("/rig/capture/input-level", body: CaptureInputLevelBody(inputLevel: level))
    }

    // MARK: Recognition providers (proxied to groove-identity via `/identity/*`)

    func recognitionProviders() async throws -> RecognitionProvidersState {
        try await api.get("/identity/recognition/providers")
    }

    @discardableResult
    func setRecognitionProviderEnabled(id: String, enabled: Bool) async throws -> RecognitionProvidersState {
        try await api.patch("/identity/recognition/providers/\(id)", body: ProviderEnabledRequest(enabled: enabled))
    }

    @discardableResult
    func setRecognitionProviderCredentials(
        id: String,
        host: String?,
        apiKey: String?,
        apiSecret: String?
    ) async throws -> RecognitionProvidersState {
        try await api.put(
            "/identity/recognition/providers/\(id)/credentials",
            body: ProviderCredentialsRequest(host: host, apiKey: apiKey, apiSecret: apiSecret)
        )
    }

    @discardableResult
    func reorderRecognitionProviders(order: [String]) async throws -> RecognitionProvidersState {
        try await api.put("/identity/recognition/providers/order", body: ProviderOrderRequest(order: order))
    }

    @discardableResult
    func patchRecognitionSettings(chainMode: String?, minConfidence: Double?) async throws -> RecognitionProvidersState {
        struct Body: Encodable { let chainMode: String?; let minConfidence: Double? }
        return try await api.patch("/identity/recognition/settings", body: Body(chainMode: chainMode, minConfidence: minConfidence))
    }

    @discardableResult
    func setRecognitionOffline(_ offline: Bool) async throws -> RecognitionProvidersState {
        struct Body: Encodable { let offline: Bool }
        return try await api.patch("/identity/recognition/settings", body: Body(offline: offline))
    }

    @discardableResult
    func setRecognitionFollowTrackChanges(_ follow: Bool) async throws -> RecognitionProvidersState {
        struct Body: Encodable { let followTrackChanges: Bool }
        return try await api.patch("/identity/recognition/settings", body: Body(followTrackChanges: follow))
    }

    @discardableResult
    func setRecognitionSuspended(_ suspended: Bool) async throws -> RecognitionProvidersState {
        struct Body: Encodable { let suspended: Bool }
        return try await api.patch("/identity/recognition/settings", body: Body(suspended: suspended))
    }

    @discardableResult
    func createCustomProvider(_ req: CustomProviderCreateRequest) async throws -> RecognitionProvidersState {
        try await api.post("/identity/recognition/custom-providers", body: req)
    }

    @discardableResult
    func updateCustomProvider(slug: String, _ cp: CustomProviderConfig) async throws -> RecognitionProvidersState {
        try await api.put("/identity/recognition/custom-providers/\(slug)", body: cp)
    }

    func deleteCustomProvider(slug: String) async throws {
        try await api.delete("/identity/recognition/custom-providers/\(slug)")
    }

    /// `sampleJSON` is the raw bytes of a JSON value pasted by the user (a sample
    /// provider response) — parsed and re-wrapped as `{"sample": <value>}` since the
    /// server expects it inline, not as a JSON-encoded string.
    func parseSample(slug: String?, sampleJSON: Data) async throws -> ParseSampleResponse {
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: sampleJSON)
        } catch {
            throw APIError.decoding("That doesn't look like valid JSON.")
        }
        let body: Data
        do {
            body = try JSONSerialization.data(withJSONObject: ["sample": parsed])
        } catch {
            throw APIError.decoding("Couldn't re-encode the sample.")
        }
        let path = slug.map { "/identity/recognition/custom-providers/\($0)/parse-sample" } ?? "/identity/recognition/parse-sample"
        return try await api.postRawJSON(path, jsonBody: body)
    }

    // MARK: Metadata enrichers

    @discardableResult
    func reorderEnrichers(order: [String]) async throws -> EnrichersView {
        try await api.put("/enrich/providers/order", body: ProviderOrderRequest(order: order))
    }

    @discardableResult
    func setEnricherCredentials(id: String, apiKey: String?, params: [String: String]?) async throws -> EnrichersView {
        struct Body: Encodable { let name: String; let apiKey: String?; let params: [String: String]? }
        return try await api.put("/enrich/providers/\(id)/credentials", body: Body(name: id, apiKey: apiKey, params: params))
    }
}
