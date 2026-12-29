import Foundation

// All models decode from groove-catalog JSON with `.convertFromSnakeCase`, so
// snake_case wire keys map to camelCase properties automatically.

// MARK: - Track

struct Track: Decodable, Identifiable, Hashable {
    var id: Int64
    var artist: String?
    var title: String?
    var album: String?
    var providerArtist: String?
    var providerTitle: String?
    var providerAlbum: String?
    var hasDisplayOverride: Bool?
    var isrc: String?
    var externalIds: String?
    var releaseFormat: String?
    var confirmedReleaseFormat: String?
    var userReleaseFormat: String?
    var releaseConfirmed: Bool?
    var durationMs: Int64?
    var artworkUrl: String?
    var providerName: String?
    /// Timestamp of the most recent real play, nil if this track has never
    /// actually been heard. NOT the same as `providerName == "album_programme"`:
    /// that field only records how the row was first materialized and is
    /// never overwritten by a later real recognition, so a genuinely-played
    /// track (schedule-advanced into existence, then actually heard many
    /// times since) still reads "album_programme" forever. `lastPlayAt` is
    /// the reliable signal — groove-catalog only sets it from real plays.
    var lastPlayAt: String?

    /// True only for a placeholder row groove-catalog materializes for every
    /// confirmed tracklist position (so schedule-advance has something to
    /// resolve against) that has never actually been heard.
    var isPlaceholderStub: Bool { lastPlayAt == nil }

    var displayTitle: String { title?.nonEmpty ?? "Untitled" }
    var displayArtist: String { artist?.nonEmpty ?? "Unknown artist" }
    var displayAlbum: String? { album?.nonEmpty }

    static func == (lhs: Track, rhs: Track) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct TrackDisplayPatch: Encodable {
    var displayArtist: String?
    var displayTitle: String?
    var displayAlbum: String?
    var releaseFormat: String?
    var reset: Bool?
}

struct TrackProfile: Decodable {
    var track: Track
    var fingerprints: [Fingerprint]?
    var plays: [Play]?
}

struct Fingerprint: Decodable, Identifiable, Hashable {
    var id: Int64
    var trackId: Int64
    var fingerprintVersion: String
    var fingerprintHash: String
    var offsetMs: Int64
    var createdAt: String?
}

// MARK: - Play (recognition history)

struct Play: Decodable, Identifiable, Hashable {
    var id: Int64
    var listenerEpoch: UInt64
    var trackId: Int64?
    var startedAt: String?
    var endedAt: String?
    var identifiedAt: String?
    var source: String?
    var confidence: Double?
    var reason: String?
    var artist: String?
    var title: String?
    var album: String?
    var isrc: String?
    var artworkUrl: String?
    var releaseConfirmed: Bool?
    var releaseFormat: String?
    var durationMs: Int64?

    var isIdentified: Bool { (title?.nonEmpty != nil || artist?.nonEmpty != nil) && trackId != nil }
    var displayTitle: String { title?.nonEmpty ?? reason?.humanizedReason ?? "Unidentified" }
    var displayArtist: String { artist?.nonEmpty ?? "—" }
}

// MARK: - Library release

struct LibraryRelease: Decodable, Identifiable, Hashable {
    var source: String
    var releaseId: String
    var catalogJobId: Int64?
    var artist: String
    var album: String
    var year: String?
    var releaseFormat: String?
    var label: String?
    var country: String?
    var artworkUrl: String?
    var owned: Bool
    var deletable: Bool
    var tracklistCount: Int
    var catalogTracks: Int
    var confirmedAt: String?
    /// A catalog track already confirmed to belong to this edition, if any — used as
    /// the `from_track_id` anchor when attaching another track to this release
    /// (drag-and-drop onto an album card).
    var sampleTrackId: Int64?
    /// Most recent play across this edition's tracks — the server already
    /// sorts the release list by this (falling back to `confirmedAt`), so
    /// nothing on this side needs to re-sort; kept for potential display use.
    var lastPlayedAt: String?

    var id: String { "\(source):\(releaseId)" }

    /// Mine, and nothing of it heard yet: no catalog track, no job (the
    /// server's `deletable`). All Releases offers to remove it and to play it next.
    var neverPlayed: Bool { owned && deletable }
}

struct LibraryReleasesResponse: Decodable {
    var releases: [LibraryRelease]
}

struct ConfirmedEditionResponse: Decodable {
    var edition: PendingRelease
    var job: EnrichJob?
}

// MARK: - Pending-release tracks (unconfirmed, awaiting review)

struct PendingReleaseTrack: Decodable, Identifiable, Hashable {
    var trackId: Int64
    var artist: String
    var album: String
    var title: String
    var lastPlayAt: String?
    var jobId: Int64?
    var jobStatus: String?
    var artworkUrl: String?

    var id: Int64 { trackId }

    /// The row groove-catalog commits for a capture nothing named: groove-identity's
    /// `transition.UnknownTrackTitle` behind the tentative `[?]` prefix, scoped per
    /// capture ("[?] Unknown track (epoch 12 +30s)"). The pending list carries no
    /// source, so the title is the only sign of it.
    var isUnknownRecord: Bool {
        title.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix(UnknownRecord.catalogTitlePrefix)
    }
}

/// What the phone app says about a play no recognition named, in Library's
/// Needs Review and on Home's Now Playing, and where tapping it leads.
enum UnknownRecord {
    static let title = "Unknown record"
    static let subtitle = "Tap to tell Oceano what's playing"
    /// The manual identify sheet's title, wherever it opens.
    static let identifyTitle = "Which record is this?"
    /// Lowercased start of the catalog row's title (`PendingReleaseTrack.isUnknownRecord`).
    static let catalogTitlePrefix = "[?] unknown track"
    /// groove-identity's `domain.SourceUnknown`: Now Playing's source when nothing named the capture.
    static let playbackSource = "unknown"

    /// Why nothing named it. Nil while the board's cloud status is not known (that fetch failed).
    static func reason(_ status: CloudStatus?) -> String? {
        guard let status else { return nil }
        return status.localOnly ? "Cloud recognition is off" : "No service recognised it"
    }
}

struct PendingReleaseTracksResponse: Decodable {
    var items: [PendingReleaseTrack]
}

struct TrackListResponse: Decodable {
    var items: [Track]
}

// MARK: - Enrich (metadata review)

struct EnrichJob: Decodable, Identifiable, Hashable {
    var id: Int64
    var listenerEpoch: UInt64
    var trackId: Int64?
    var isrc: String?
    var artist: String?
    var title: String?
    var album: String?
    var status: String
    var error: String?
    var createdAt: String?
    var updatedAt: String?
}

struct EnrichJobDetail: Decodable {
    var job: EnrichJob
    var releases: [PendingRelease]?
}

struct PendingRelease: Decodable, Identifiable, Hashable {
    var id: Int64
    var jobId: Int64
    var status: String
    var createdAt: String?
    // Flattened ReleaseCandidate fields
    var source: String?
    var releaseId: String?
    var releaseGroupId: String?
    var artist: String?
    var title: String?
    var album: String?
    var releaseType: String?
    var releaseFormat: String?
    var trackNumber: Int?
    var trackTotal: Int?
    var discNumber: Int?
    var durationMs: Int64?
    var releaseDate: String?
    var country: String?
    var label: String?
    var artworkUrl: String?
    var tracklist: [TracklistEntry]?
    var externalIds: [String: String]?

    /// What the form's Notes field saved; the catalog keeps it in `external_ids`.
    var userNotes: String? { externalIds?["user_notes"] }

    static func == (lhs: PendingRelease, rhs: PendingRelease) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct TracklistEntry: Codable, Identifiable, Hashable {
    var position: String?
    var ordinal: Int
    var isrc: String?
    var title: String?
    var durationMs: Int64?

    var id: Int { ordinal }

    /// Mirrors groove-catalog `domain.ValidateTracklistForConfirm` ("missing_durations",
    /// "empty_tracklist"), which refuses to confirm an edition otherwise; the app only uses
    /// it to say so ahead of time.
    var hasDuration: Bool { (durationMs ?? 0) > 0 }
}

/// A tracklist the catalog can confirm without editing: at least one track, every one timed.
func hasTrackTimes(_ tracklist: [TracklistEntry]?) -> Bool {
    guard let tracklist, !tracklist.isEmpty else { return false }
    return tracklist.allSatisfy(\.hasDuration)
}

// MARK: - User release editing

/// The whole release form, sent on every save. Blank string fields and a
/// `nil` tracklist are "leave untouched" server-side — there's no way to
/// explicitly clear a field, so these are plain (non-Optional) values that
/// always carry the current+edited state.
struct UserReleaseFields: Encodable {
    var artist = ""
    var title = ""
    var album = ""
    var label = ""
    var releaseDate = ""
    var country = ""
    var releaseType = ""
    var releaseFormat = ""
    var notes = ""
    var artworkUrl = ""
    var tracklist: [TracklistEntry]?
}

struct UserReleaseEditionResponse: Decodable {
    var draft: PendingRelease
    var job: EnrichJob
    var persisted: Bool
    var libraryConfirmed: Bool?
}

/// Answer to both saves: the release as the library now holds it, and the
/// job later saves go through.
struct SavedUserReleaseResponse: Decodable {
    var release: PendingRelease
    var job: EnrichJob
    var trackId: Int64?
}

/// Body for `POST /catalog/user-releases/save`: the form's fields at the top
/// level, plus the search hit it was prefilled from.
struct NewUserReleaseRequest: Encodable {
    var fields: UserReleaseFields
    var from: IdentifySearchHit?

    private enum CodingKeys: String, CodingKey { case from }

    func encode(to encoder: Encoder) throws {
        try fields.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(from, forKey: .from)
    }
}

struct PrefillUserReleaseResponse: Decodable {
    var release: PendingRelease
}

struct LibraryForkRequest: Encodable {
    var source: String
    var releaseId: String
}

struct LibraryForkResponse: Decodable {
    var draft: PendingRelease
    var job: EnrichJob
    var trackId: Int64
}

struct UserReleaseArtworkResponse: Decodable {
    var draft: PendingRelease
    var tracksUpdated: Int
}

/// Body for `POST /catalog/enrich/jobs/{id}/user-release/fork`: the candidate to copy.
struct CandidateForkRequest: Encodable {
    var pendingReleaseId: Int64
}

struct CandidateForkResponse: Decodable {
    var draft: PendingRelease
}

// MARK: - Library suggestions

/// An album the catalog recognized but the library holds no edition of yet
/// (groove-catalog#24). Nothing is added to the library until the user picks
/// an edition: the primary (the edition the play was confirmed on, else the
/// best fit) or one of the ranked alternatives.
struct LibrarySuggestion: Decodable, Identifiable, Hashable {
    var id: Int64
    var artist: String
    var album: String
    var status: String
    var mediumHint: String?
    var recognizedTracks: [LibrarySuggestionTrack]?
    var primary: LibrarySuggestionEdition?
    var alternatives: [LibrarySuggestionEdition]?
    /// Ranked editions left out by the alternatives cap.
    var moreAlternatives: Int?

    static func == (lhs: LibrarySuggestion, rhs: LibrarySuggestion) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct LibrarySuggestionTrack: Decodable, Hashable {
    var trackId: Int64
    var title: String
    var isrc: String?
}

struct LibrarySuggestionEdition: Decodable, Identifiable, Hashable {
    var source: String
    var releaseId: String
    var artist: String?
    var album: String?
    var releaseType: String?
    var releaseFormat: String?
    var releaseDate: String?
    var country: String?
    var label: String?
    var artworkUrl: String?
    var trackTotal: Int?
    /// The edition the play was confirmed on.
    var confirmed: Bool?
    /// Recognized tracks found on this edition's tracklist.
    var matchedTracks: Int?
    var score: Double?
    var reasons: [String]?

    var id: String { "\(source)|\(releaseId)" }
    var year: String? {
        guard let date = releaseDate?.nonEmpty else { return nil }
        return String(date.prefix(4))
    }
}

struct LibrarySuggestionsResponse: Decodable {
    var suggestions: [LibrarySuggestion]
    var pending: Int
}

struct LibrarySuggestionAcceptResponse: Decodable {
    var suggestion: LibrarySuggestion
    var release: PendingRelease
}

/// The body groove-catalog answers a refused confirm with (422). `forceable`
/// is false when a track has no duration — no override exists for that; the
/// edition has to be edited first.
struct ConfirmPreflightError: Decodable {
    var error: String?
    var forceable: Bool?
    var preflightIssues: [ConfirmPreflightIssue]?
}

struct ConfirmPreflightIssue: Decodable, Hashable {
    var severity: String?
    var code: String?
    var ordinal: Int?
    var message: String?
}

// MARK: - Pending associations (review queue)

struct PendingAssociation: Decodable, Identifiable, Hashable {
    var listenerEpoch: UInt64
    var startedAt: String?
    var failureReason: String?
    var playTrackId: Int64?
    var suggestedTrackId: Int64?
    var suggestedArtist: String?
    var suggestedTitle: String?
    var suggestedAlbum: String?
    var suggestion: IdentificationSuggestion?
    var fingerprintHash: String?
    var createdAt: String?
    /// Repeat plays of this same unresolved recording coalesce onto one row
    /// (groove-catalog#32b) instead of a duplicate queue entry per play.
    var playCount: Int?
    var lastSeenAt: String?
    /// Lower-bound length of the captured audio (capture is usually still
    /// open when this row is registered) — a hint toward which catalog track
    /// this might be, by comparing against known track durations.
    var capturedMs: Int64?
    /// What was playing when this was captured, as groove-catalog words it
    /// for every review screen (its `domain.PendingContextLabel`).
    var contextLabel: String?

    var id: UInt64 { listenerEpoch }
}

/// Why the recognizer proposed this particular match — surfaced in the
/// association review sheet so "Accept" isn't a leap of faith.
struct IdentificationSuggestion: Decodable, Hashable {
    var source: String?
    var title: String?
    var ordinal: Int?
    var trackId: Int64?
}

struct PendingAssociationsResponse: Decodable {
    var items: [PendingAssociation]
    var total: Int?
}

// MARK: - Manual identify (search + "never heard before" recovery)

struct IdentifySearchHit: Codable, Identifiable, Hashable {
    var source: String
    var artist: String?
    var title: String?
    var album: String?
    var isrc: String?
    var recordingId: String?
    var releaseId: String?
    var releaseGroupId: String?
    var releaseType: String?
    var releaseFormat: String?
    var trackNumber: Int?
    var trackTotal: Int?
    var discNumber: Int?
    var durationMs: Int64?
    var releaseDate: String?
    var country: String?
    var label: String?
    var artworkUrl: String?
    /// Sent for one hit per search at most: the catalog fetches a full release only for its
    /// first match, within the providers' rate limits. Nil is "not fetched", not "no tracks".
    var tracklist: [TracklistEntry]?

    /// One recording comes back once per release it is on, so the release is part of the id.
    var id: String {
        "\(source):\(recordingId ?? ""):\(releaseId ?? "")|\(artist ?? "")|\(title ?? "")"
    }
}

struct IdentifySearchResponse: Decodable {
    var items: [IdentifySearchHit]
}

struct ManualIdentifyResponse: Decodable {
    var listenerEpoch: UInt64
    var trackId: Int64
    var enrichJobId: Int64?
    var fingerprintLearned: Bool
}

// MARK: - Library release picker (offline mode / groove-identity#32)

/// A release already in the user's own library — the picker's primary search
/// surface, works fully offline (no enrichers required). Tracklist fetch and
/// its model already exist: CatalogService.confirmedEdition(source:releaseId:)
/// returns PendingRelease.tracklist ([TracklistEntry]).
struct LibraryReleaseSearchHit: Decodable, Identifiable, Hashable {
    var trackId: Int64?
    var jobId: Int64?
    var source: String?
    var releaseId: String?
    var artist: String
    var album: String
    var year: String?
    var artworkUrl: String?

    var id: String { "\(source ?? "")|\(releaseId ?? "")|\(artist)|\(album)" }
}

struct LibraryReleaseSearchResponse: Decodable {
    var items: [LibraryReleaseSearchHit]
}

/// Result of re-matching a track to a different release entirely (not the
/// same as editing fields of the currently-confirmed release).
struct ApplyReleaseResult: Decodable {
    var sourceTrackId: Int64
    var releaseSource: String?
    var releaseId: String?
    var confirmedJobIds: [Int64]?
    var applied: [Int64]
    var failed: [ApplyReleaseTrackError]?
}

struct ApplyReleaseTrackError: Decodable {
    var trackId: Int64
    var message: String
}

// MARK: - Status / health

/// What AirPlay or Bluetooth is playing (`/status` `streaming`, from
/// groove-display). Streams are never recognised, so `playback` stays
/// inactive while one plays and this is the only word on it.
struct StreamingPlayback: Decodable, Equatable {
    /// The receiver playing it: `source` on the wire, "airplay" or "bluetooth".
    enum Source: String, Decodable, Equatable {
        case airPlay = "airplay"
        case bluetooth

        /// Anything but "bluetooth" is AirPlay, the stream groove-display names by default.
        init(from decoder: Decoder) throws {
            self = (try? decoder.singleValueContainer().decode(String.self)) == Self.bluetooth.rawValue ? .bluetooth : .airPlay
        }

        var label: String { self == .bluetooth ? "Bluetooth" : "AirPlay" }
    }

    var source: Source
    var title: String?
    var artist: String?
    var album: String?
    var durationMs: Int64?
    /// As of the catalog's answer; advance it from when the answer arrived.
    var positionMs: Int64?
    var artworkUrl: String?
    /// The stream's format as groove-display reports it ("44100", "16",
    /// "SBC"), each nil when the stream does not say.
    var samplerate: String?
    var bitdepth: String?
    var codec: String?

    var sourceLabel: String { source.label }
}

struct CatalogStatus: Decodable {
    var playback: Playback
    /// Absent unless AirPlay or Bluetooth is playing.
    var streaming: StreamingPlayback?
    var identityStatusError: String?
    var catalogSchemaVersion: Int?
    var catalogDbPath: String?
    var enricherChain: [String]?
    var identityStatusUrl: String?
    /// Set when more than one library edition holds the playing track and
    /// nothing settled which pressing it is. See groove-identity#38.
    var editionQuestion: EditionQuestion?
    /// Set while a pressing the board chose by itself stands, until the owner
    /// changes it or keeps it. Screens show `shownEditionNotice`.
    var editionNotice: EditionNotice?
    /// The pressing actually on the platter, once something settled it —
    /// acoustically, from the amplifier's input, or because the operator was
    /// asked and answered.
    ///
    /// A catalog track row is a RECORDING and carries whichever edition first
    /// claimed it, so without this a browse surface has no way to tell the 1977
    /// LP from the 2001 CD of the same album: both hold the playing title, and
    /// both would claim the play.
    var playingEdition: PlayingEdition?
    /// The record the owner said goes on next, while the board waits for it.
    var nextRecord: NextRecord?
    /// The equipment was told to go to another track and what plays now has no
    /// name yet: `playback` still describes the track it left. Absent when
    /// false, and from a board a release behind.
    var trackChanging: Bool?

    /// The record playing, under the name it has: nil when none plays, and
    /// between a skip and the next name.
    var namedPlayback: Playback? { playback.active && trackChanging != true ? playback : nil }

    /// The notice to show: none while a question is open, because the question
    /// says nothing is settled and the notice says something is.
    var shownEditionNotice: EditionNotice? {
        editionQuestion == nil ? editionNotice : nil
    }

    /// Whether the given edition is the one playing.
    ///
    /// `false` only when something settled a DIFFERENT pressing. With nothing
    /// settled there is nothing to contradict, so callers keep whatever weaker
    /// evidence they had rather than going silent.
    func contradictsPlayingEdition(source: String, releaseId: String) -> Bool {
        guard let playing = playingEdition else { return false }
        return !playing.matches(source: source, releaseId: releaseId)
    }
}

/// The pressing on the platter, as settled by groove-identity.
struct PlayingEdition: Decodable, Equatable {
    var source: String
    var releaseId: String
    var releaseFormat: String?
    var artist: String?
    var album: String?

    func matches(source: String, releaseId: String) -> Bool {
        sameEdition(self.source, self.releaseId, source, releaseId)
    }
}

/// Whether two (source, release id) pairs name the same library edition.
/// Source is advisory: identity defaults it to "user" when a session carries
/// none, so a release id that matches is a match.
func sameEdition(_ sourceA: String, _ releaseIdA: String, _ sourceB: String, _ releaseIdB: String) -> Bool {
    let sameRelease = releaseIdA.trimmingCharacters(in: .whitespacesAndNewlines)
        == releaseIdB.trimmingCharacters(in: .whitespacesAndNewlines)
    guard sameRelease else { return false }
    let a = sourceA.trimmingCharacters(in: .whitespacesAndNewlines)
    let b = sourceB.trimmingCharacters(in: .whitespacesAndNewlines)
    return a.isEmpty || b.isEmpty || a.caseInsensitiveCompare(b) == .orderedSame
}

/// The releases in the library the record playing could be, as the board
/// sends them with its question and with the notice of a choice it made.
protocol EditionCandidates {
    var artist: String? { get }
    var album: String? { get }
    var candidates: [EditionOption] { get }
}

extension EditionCandidates {
    /// "Artist — Album", for the card's heading and the banners that lead to it.
    var albumLabel: String {
        [artist, album]
            .compactMap { $0?.nonEmpty }
            .joined(separator: " — ")
            .nonEmpty ?? "this album"
    }

    /// Whether this edition is one of the candidates, so its album screen can
    /// carry the question or the notice.
    func offers(source: String, releaseId: String) -> Bool {
        candidates.contains { sameEdition($0.source, $0.releaseId, source, releaseId) }
    }
}

/// An unanswered "which pressing is this?".
///
/// Only reaches the app when nothing settles it: a track that exists on only
/// one of the editions is resolved silently, and a medium the detector is sure
/// of chooses the pressing and says so (`EditionNotice`). In the question, the
/// amplifier's input and the detector's reading of the medium are hints that
/// mark an option as likely; they do not answer it. What is left is the case
/// where guessing gets the cover, the year and the track numbering wrong — the
/// vinyl numbers sides A1-A5 / B1-B5 where the CD runs 1-12.
struct EditionQuestion: Decodable, Equatable, EditionCandidates {
    /// How the question is put to the operator, wherever it appears.
    static let heading = "Which pressing is playing?"

    var artist: String?
    var album: String?
    var trackId: Int64?
    var candidates: [EditionOption]

    /// Stable identity for the question, so the UI can tell a new one from a
    /// redraw of the same one.
    var key: String {
        [artist ?? "", album ?? "", candidates.map(\.releaseId).joined(separator: ",")].joined(separator: "|")
    }
}

/// A pressing the board chose without asking, because its detector is sure of
/// the medium. A choice made for the owner is one the owner can undo: any other
/// candidate can be chosen instead, or this one kept. Either takes the notice
/// off `/status`.
struct EditionNotice: Decodable, Equatable, EditionCandidates {
    var artist: String?
    var album: String?
    /// The edition chosen; it is also one of `candidates`.
    var source: String
    var releaseId: String
    /// Why the board chose it, in the board's own words.
    var why: String?
    /// Every release the record could be, the chosen one included.
    var candidates: [EditionOption]

    /// The chosen edition's entry among the candidates.
    var chosen: EditionOption? { candidates.first(where: isChosen) }

    /// The pressings the owner can change to: every candidate but the chosen one.
    var others: [EditionOption] { candidates.filter { !isChosen($0) } }

    private func isChosen(_ option: EditionOption) -> Bool {
        sameEdition(option.source, option.releaseId, source, releaseId)
    }

    /// Says which pressing is showing, naming it as the question names its
    /// options; unnamed when the chosen one carries neither a format nor a year
    /// or is not among the candidates.
    var heading: String {
        chosen?.formatAndYear.map { "Playing the \($0) pressing" } ?? "Playing this pressing"
    }
}

/// One release the record playing could be: an answer to the question, or a
/// pressing to change to from the notice.
struct EditionOption: Decodable, Equatable, Identifiable {
    var source: String
    var releaseId: String
    var album: String?
    var year: String?
    var releaseFormat: String?
    var artworkUrl: String?
    var tracklistCount: Int?
    /// Where the recognised track sits on THIS edition ("A1" vs "6") — usually
    /// the quickest way for a human to tell two pressings apart.
    var position: String?
    /// Marks the option the evidence leans toward without being certain enough
    /// to skip the question — the amplifier's input, or the detector's reading
    /// of the medium. Offered first so confirming is one tap; it decides nothing.
    var suggested: Bool?
    /// Names the hint ("amplifier is on Phono"), so the operator can judge it
    /// rather than trust it.
    var suggestedWhy: String?

    var id: String { source + "/" + releaseId }

    /// What tells this pressing from the others at a glance ("VINYL · 2016");
    /// nil when the release carries neither a format nor a year.
    var formatAndYear: String? {
        [releaseFormat?.nonEmpty?.uppercased(), year?.nonEmpty]
            .compactMap { $0 }
            .joined(separator: " · ")
            .nonEmpty
    }

    /// The name the pressing goes by wherever it is offered.
    var label: String { formatAndYear ?? "Edition" }
}

struct Playback: Decodable {
    var active: Bool
    var epoch: UInt64?
    var trackId: Int64?
    var artist: String?
    var title: String?
    var album: String?
    var source: String?
    var positionMs: Int64?
    var durationMs: Int64?
    var remainingMs: Int64?
    var confidence: Double?
    var artworkUrl: String?
    var mediaFormat: String?
    var trackPosition: String?
    var identifiedAt: String?
    var matchOffsetMs: Int64?
    var identifyAttempt: Int?
    var captureSampleOffsetMs: Int64?
    var listenerStartedAt: String?

    /// Audio is playing but nothing's matched yet — the ~10-15s, two-pass
    /// fingerprint window right after a new record/track starts. Without this,
    /// the UI showed "Unknown title" indistinguishable from a real recognition
    /// failure, reading as broken rather than still working.
    var isRecognizing: Bool { active && title?.nonEmpty == nil }

    /// The record plays but nothing named it: Home offers to say which it is.
    var isUnknownRecord: Bool { active && source == UnknownRecord.playbackSource }
}

// MARK: - Enricher providers (settings)

struct EnrichersView: Decodable {
    var order: [String]?
    var chain: [EnricherSlot]
}

struct EnricherSlot: Decodable, Identifiable, Hashable {
    var id: String
    var displayName: String?
    var enabled: Bool
    var configured: Bool
    var apiKey: String?
    var params: [String: String]?
}

// MARK: - Home's "Finish Setting Up" card

/// What Home still asks for after connecting. An enricher is required: without one, nothing Oceano
/// identifies gets its album, artwork or tracklist. A recognition provider is optional, and turning
/// Offline Mode on is as much a choice as setting one up (`CloudStatus.recognitionChosen`).
struct SetupChecklist: Equatable {
    var enrichersReady: Bool
    var recognitionChosen: Bool

    /// Only the optional step can be put off, and only once the required one is done.
    var canPutOff: Bool { enrichersReady && !recognitionChosen }

    func isShown(recognitionPutOff: Bool) -> Bool { !enrichersReady || (canPutOff && !recognitionPutOff) }

    /// Nil until `/status` answers, so a card never flashes on a guess. `enricher_chain` is the
    /// catalog's own list of enrichers that are on and have what they need; it's absent when empty.
    /// An unknown `recognitionChosen` (that fetch failed) asks for nothing.
    static func of(status: CatalogStatus?, recognitionChosen: Bool?) -> SetupChecklist? {
        guard let status else { return nil }
        return SetupChecklist(
            enrichersReady: !(status.enricherChain ?? []).isEmpty,
            recognitionChosen: recognitionChosen ?? true
        )
    }
}

// MARK: - Small helpers

/// A closed vocabulary from the wire that a newer board may extend: a value this
/// app doesn't know decodes as `unknown` instead of failing the whole answer.
protocol UnknownTolerantDecodable: RawRepresentable, Decodable where RawValue == String {
    static var unknown: Self { get }
}

extension UnknownTolerantDecodable {
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .unknown
    }
}

extension String {
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    var humanizedReason: String? {
        switch self {
        // A miss reads the same whether the cloud was on or off.
        case "no_match", "local_only": return "No match"
        case "provider_error": return "Provider error"
        case "programme_end": return "Programme end"
        default: return nonEmpty?.idWords
        }
    }

    /// An id as words: "physical_media" → "Physical Media".
    var idWords: String {
        replacingOccurrences(of: "_", with: " ").capitalized
    }
}

/// An id made from `text`, `fallback` when nothing is left of it, with a number
/// appended while `isTaken`. Ids are `^[a-z0-9][a-z0-9_-]*$` on the server.
func uniqueSlug(_ text: String, fallback: String, isTaken: (String) -> Bool) -> String {
    let base = text.lowercased()
        .replacingOccurrences(of: "[^a-z0-9]+", with: "_", options: .regularExpression)
        .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        .nonEmpty ?? fallback
    var id = base
    var suffix = 2
    while isTaken(id) {
        id = "\(base)_\(suffix)"
        suffix += 1
    }
    return id
}

extension Optional where Wrapped == String {
    var nonEmpty: String? { self?.nonEmpty }
}
