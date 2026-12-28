import SwiftUI
import Observation

/// One line of "what's playing" — the mini-bar and Home show this, for a
/// stream and a record alike.
struct NowPlayingSummary {
    var artworkUrl: String?
    var title: String
    var subtitle: String
    var isRecognizing: Bool
}

/// The full Now Playing of what plays: the sheet and the full-screen display
/// both draw it. A stream shows as it comes, a record with its recognition
/// state and the wording for a track not named yet.
struct NowPlayingTrack {
    enum Kind {
        /// A record: its media format and side/track position.
        case record(mediaFormat: String?, trackPosition: String?)
        /// AirPlay or Bluetooth, with the format it reports.
        case stream(source: StreamingPlayback.Source, format: StreamFormat)
    }

    /// A stream's format as groove-display reports it: "44100", "16", "SBC".
    struct StreamFormat: Equatable {
        var sampleRate: String?
        var bitDepth: String?
        var codec: String?
    }

    var artworkUrl: String?
    var title: String
    var artist: String?
    var album: String?
    var isRecognizing: Bool
    var durationMs: Int64?
    var kind: Kind
    /// The catalog track to open, for a record the library holds.
    var trackId: Int64?
    /// "Title by Artist" for the cover's accessibility label, from what is
    /// known: empty while nothing is named.
    var artworkLabel: String
    /// A skip left the track before this one, and what plays now has no name yet.
    private(set) var isChanging = false

    /// What a skip leaves of this track: the record, without the title,
    /// position and clock of the track.
    var leftBySkip: NowPlayingTrack {
        var t = self
        t.artworkLabel = ""
        t.title = Self.changingTitle
        t.isRecognizing = true
        t.durationMs = nil
        if case let .record(mediaFormat, _) = kind { t.kind = .record(mediaFormat: mediaFormat, trackPosition: nil) }
        t.trackId = nil
        t.isChanging = true
        return t
    }

    init(_ s: StreamingPlayback) {
        artworkLabel = Self.label(s.title, s.artist)
        artworkUrl = s.artworkUrl
        title = s.title?.nonEmpty ?? s.sourceLabel
        artist = s.artist?.nonEmpty
        album = s.album?.nonEmpty
        isRecognizing = false
        durationMs = s.durationMs
        kind = .stream(source: s.source,
                       format: StreamFormat(sampleRate: s.samplerate, bitDepth: s.bitdepth, codec: s.codec))
        trackId = nil
    }

    init(_ pb: Playback) {
        artworkLabel = Self.label(pb.title, pb.artist)
        artworkUrl = pb.artworkUrl
        title = pb.title?.nonEmpty ?? (pb.isRecognizing ? Self.recognizingTitle : "Unknown title")
        artist = pb.artist?.nonEmpty ?? (pb.isRecognizing ? Self.recognizingDetail : "Unknown artist")
        album = pb.album?.nonEmpty
        isRecognizing = pb.isRecognizing
        durationMs = pb.durationMs
        kind = .record(mediaFormat: pb.mediaFormat, trackPosition: pb.trackPosition)
        trackId = pb.trackId.flatMap { $0 > 0 ? $0 : nil }
    }

    /// What every Now Playing says while a record plays that nothing named yet.
    static let recognizingTitle = "Recognizing…"
    static let recognizingDetail = "Matching the record — a few seconds"

    /// The title from a skip on the equipment until what plays has a name; the
    /// panel's words.
    static let changingTitle = "Changing track…"

    private static func label(_ title: String?, _ artist: String?) -> String {
        [title?.nonEmpty, artist?.nonEmpty].compactMap { $0 }.joined(separator: " by ")
    }
}

@MainActor
@Observable
final class NowPlayingModel {
    var status: CatalogStatus?
    var errorMessage: String?
    var hasLoadedOnce = false

    /// Wall-clock instant the current position (`status.playback.positionMs`
    /// or `status.streaming.positionMs`) was captured, so the UI can advance
    /// the progress bar smoothly between polls.
    private(set) var positionAnchoredAt = Date()

    /// Wall-clock instant `playback.active` was last true. Track transitions
    /// routinely have a real gap — the previous segment closes and the next
    /// isn't identified yet — where `active` genuinely reads false for a few
    /// seconds even though the listener never stopped. Without this, every
    /// transition flashed the full "Nothing playing" empty state.
    private(set) var lastActiveAt: Date?
    private let transitionGraceInterval: TimeInterval = 25

    /// The last record track named while it played, and its position at that
    /// answer. Between tracks groove-display keeps it on screen, its bar
    /// frozen (`assemble` `applyTrackEcho`, `fbui` `progress`); Now Playing
    /// in focus does too. Gone once the record has stopped; a skip keeps it,
    /// as it was, for as long as the arm takes.
    struct HeldRecord {
        let playback: Playback
        var track: NowPlayingTrack { NowPlayingTrack(playback) }
        var positionMs: Int64? { playback.positionMs }
    }

    private(set) var heldRecord: HeldRecord?

    /// A skip on the equipment left the track of the record playing, and what
    /// plays now has no name yet.
    var isChangingTrack: Bool { status?.trackChanging == true && heldRecord != nil }

    /// The record playing, whatever streams over it. While its track changes,
    /// the record as the skip left it, also with nothing heard yet.
    var record: Playback? {
        if isChangingTrack { return heldRecord?.playback }
        guard let pb = status?.playback, pb.active else { return nil }
        return pb
    }

    private var poller: Poller?

    /// The open "which pressing is this?" question, if any (groove-identity#38).
    var editionQuestion: EditionQuestion? { status?.editionQuestion }

    /// The pressing the board chose by itself, to tell the owner about; nil
    /// while a question is open.
    var editionNotice: EditionNotice? { status?.shownEditionNotice }

    /// What AirPlay or Bluetooth is playing. groove-display ranks a stream
    /// above the record, and so does every screen here.
    var streaming: StreamingPlayback? { status?.streaming }

    /// True when playback just went inactive but was active moments ago —
    /// "probably between tracks," not "nothing has played all session."
    func isLikelyTransitioning(at now: Date = Date()) -> Bool {
        guard status?.playback.active != true, let lastActiveAt else { return false }
        return now.timeIntervalSince(lastActiveAt) <= transitionGraceInterval
    }

    /// The stream, else the record (or one being recognised between
    /// tracks), else nil: nothing is playing.
    var summary: NowPlayingSummary? {
        if let s = streaming {
            return NowPlayingSummary(
                artworkUrl: s.artworkUrl,
                title: s.title?.nonEmpty ?? s.sourceLabel,
                subtitle: s.artist?.nonEmpty ?? s.sourceLabel,
                isRecognizing: false
            )
        }
        if isChangingTrack, let t = track {
            return NowPlayingSummary(artworkUrl: t.artworkUrl, title: t.title, subtitle: t.artist ?? "", isRecognizing: true)
        }
        guard let pb = status?.playback, pb.active || isLikelyTransitioning() else { return nil }
        let recognizing = pb.isRecognizing || isLikelyTransitioning()
        return NowPlayingSummary(
            artworkUrl: pb.artworkUrl,
            title: pb.title?.nonEmpty ?? (recognizing ? NowPlayingTrack.recognizingTitle : "Now Playing"),
            subtitle: pb.artist?.nonEmpty ?? (recognizing ? "Listening…" : "Unknown artist"),
            isRecognizing: recognizing
        )
    }

    /// What the full Now Playing shows: the stream, else the record while it
    /// plays or changes track, else nil (between tracks, or nothing playing).
    var track: NowPlayingTrack? {
        if let s = streaming { return NowPlayingTrack(s) }
        guard let track = record.map(NowPlayingTrack.init) else { return nil }
        return isChangingTrack ? track.leftBySkip : track
    }

    /// The capture to identify by hand when the record playing is one nothing
    /// named; nil while a stream plays (it ranks above the record), its track
    /// changes, or the record is known.
    var unknownRecordEpoch: UInt64? {
        guard streaming == nil, let pb = status?.namedPlayback, pb.isUnknownRecord else { return nil }
        return pb.epoch
    }

    func start(_ settings: AppSettings) {
        guard poller == nil else { return }
        let service = CatalogService(settings: settings)
        let p = Poller(interval: .seconds(2)) { [weak self] in await self?.refresh(service) }
        poller = p
        p.start()
    }

    func stop() {
        poller?.stop()
        poller = nil
    }

    func refresh(_ service: CatalogService) async {
        do {
            apply(try await service.status())
            errorMessage = nil
        } catch {
            errorMessage = error.localizedForDisplay
        }
        hasLoadedOnce = true
    }

    /// Takes the catalog's answer, received at `now`.
    func apply(_ next: CatalogStatus, at now: Date = Date()) {
        // A skip left the held record's track: a change that ends takes it away, named or not.
        if isChangingTrack, next.trackChanging != true { heldRecord = nil }
        status = next
        positionAnchoredAt = now
        if next.playback.active { lastActiveAt = now }
        if next.playback.active, !next.playback.isRecognizing, !isChangingTrack {
            heldRecord = HeldRecord(playback: next.playback)
        } else if !next.playback.active, next.trackChanging != true, !isLikelyTransitioning(at: now) {
            heldRecord = nil
        }
    }

    /// Says which pressing is playing: the answer to the edition question, or a
    /// change from the one the board chose. The session moves to that edition's
    /// tracklist and is not asked again this sitting; the status read after it
    /// carries neither the question nor the notice. A failure goes to
    /// `messages`, with Retry.
    func chooseEdition(_ option: EditionOption, settings: AppSettings, messages: MessageCenter) async {
        await settleEdition(settings: settings, messages: messages) {
            try await $0.chooseAlbumProgrammeEdition(source: option.source, releaseId: option.releaseId)
        }
    }

    /// Keeps the pressing that is showing: puts the edition question away
    /// unanswered, or accepts the one the board chose. A failure goes to
    /// `messages`, with Retry.
    func keepEdition(settings: AppSettings, messages: MessageCenter) async {
        await settleEdition(settings: settings, messages: messages) {
            try await $0.dismissAlbumProgrammeEditionQuestion()
        }
    }

    /// Sends what the owner said about the pressing playing, then reads the
    /// status it changed.
    private func settleEdition(
        settings: AppSettings,
        messages: MessageCenter,
        _ send: @escaping @MainActor (CatalogService) async throws -> Void
    ) async {
        let service = CatalogService(settings: settings)
        await messages.attempt {
            try await send(service)
            await self.refresh(service)
        }
    }

    /// The record the owner said goes on next, while the board waits for it.
    var nextRecord: NextRecord? { status?.nextRecord }

    /// Whether to offer "Play Next": nothing plays, as far as the phone
    /// knows. The board has the last word (it refuses while a record plays).
    var mayArmNextRecord: Bool { streaming == nil && status?.playback.active != true }

    /// Arms the record, then tells the owner how long the board waits for it.
    /// A refusal goes to `messages`, with Retry.
    func armNextRecord(source: String, releaseId: String, start: RecordStart, settings: AppSettings, messages: MessageCenter) async {
        let service = CatalogService(settings: settings)
        await messages.attempt {
            let armed = try await service.armNextRecord(source: source, releaseId: releaseId, ordinal: start.ordinal)
            messages.info(armed.armedNotice)
            await self.refresh(service)
        }
    }

    /// "Play Next" on a release. While something plays, says why it waits.
    /// Otherwise reads where the record can start: one way is armed at once,
    /// several go to `ask` so the owner picks the side.
    func playNext(
        source: String,
        releaseId: String,
        settings: AppSettings,
        messages: MessageCenter,
        starts: @escaping @MainActor () async throws -> [RecordStart],
        ask: @escaping @MainActor ([RecordStart]) -> Void
    ) async {
        guard mayArmNextRecord else {
            messages.info(playNextWaitsNotice)
            return
        }
        await messages.attempt {
            let options = try await starts()
            if options.count > 1 {
                ask(options)
            } else if let only = options.first {
                await self.armNextRecord(source: source, releaseId: releaseId, start: only, settings: settings, messages: messages)
            }
        }
    }

    func cancelNextRecord(settings: AppSettings) async throws {
        let service = CatalogService(settings: settings)
        try await service.cancelNextRecord()
        await refresh(service)
    }

    /// Interpolated position in ms at `now` — of the stream when one plays,
    /// else of the record — clamped to the track length; none while its track
    /// changes.
    func interpolatedPositionMs(at now: Date) -> Int64? {
        let base: Int64?
        let duration: Int64?
        if let s = streaming {
            (base, duration) = (s.positionMs, s.durationMs)
        } else {
            guard !isChangingTrack else { return nil }
            guard let pb = status?.playback, pb.active else { return status?.playback.positionMs }
            (base, duration) = (pb.positionMs, pb.durationMs)
        }
        guard let base else { return nil }
        let value = base + max(0, Int64(now.timeIntervalSince(positionAnchoredAt) * 1000))
        if let duration, duration > 0 { return min(value, duration) }
        return value
    }
}
