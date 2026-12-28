import SwiftUI

/// What groove-display's panel shows for the track Now Playing has: the source
/// pill, the text, the format chips, the corner pill. A port of the panel's
/// presenter for the states a phone can see in `/status` (`fbui/presenter.go`,
/// `fbui/format.go`); the drawing is `NowPlayingDisplayView`.
/// Android: `DisplayScene` in `DisplayScene.kt`.
struct DisplayScene: Equatable {
    /// The panel's source, named as its pill names it.
    enum Source: String, Equatable {
        case airPlay = "AirPlay"
        case bluetooth = "Bluetooth"
        case cd = "CD"
        case vinyl = "Vinyl"
        case cassette = "Cassette"
        case physical = "Physical"

        var isStreaming: Bool { self == .airPlay || self == .bluetooth }

        /// `--source-accent` (`render.go` `sourceAccent`): a cassette has none
        /// of its own there and takes the default.
        var accentHex: UInt32 {
            switch self {
            case .airPlay, .cassette: 0x5B9FFF
            case .bluetooth: 0x4DA3FF
            case .cd, .physical: 0xE8B84A
            case .vinyl: 0xD4A574
            }
        }

        var accent: Color { Color(hex: accentHex) }

        /// The panel names the medium a record's format gives
        /// (`assemble.sourceForCatalogFormat`), and "Physical" when none does.
        init(mediaFormat: String?) {
            switch MediaFormatIcon.kind(for: mediaFormat) {
            case .cd: self = .cd
            case .vinyl: self = .vinyl
            case .cassette: self = .cassette
            case nil: self = .physical
            }
        }
    }

    struct Chip: Equatable {
        let label: String
        /// The stream's sample rate and depth, tinted with the source's accent.
        let quality: Bool
    }

    var source: Source
    var title: String
    var artist: String?
    var album: String?
    var artworkUrl: String?
    var chips: [Chip]
    /// The progress bar shows only for a track with a length.
    var durationMs: Int64?
    /// The corner pill, nil when there is none.
    var corner: String?
    /// The source pill's dot: green while something plays.
    var playDot = true

    /// The pill's label for the panel's "Matching" corner.
    static let matchingCorner = "Matching"

    init(_ track: NowPlayingTrack) {
        switch track.kind {
        case let .record(mediaFormat, trackPosition):
            source = Source(mediaFormat: mediaFormat)
            chips = Self.recordChips(source, trackPosition)
        case let .stream(stream, format):
            source = stream == .bluetooth ? .bluetooth : .airPlay
            chips = Self.streamChips(source, format)
        }
        if track.isChanging {
            // The panel while a skip changes the track: the record,
            // "Identifying", no clock.
            title = track.title
            artist = track.artist
            album = track.album
            artworkUrl = track.artworkUrl
            corner = Self.identifyingCorner
        } else if track.isRecognizing {
            // The panel on a record it has not named yet: no text, no chips.
            title = Self.noTitle
            corner = Self.matchingCorner
            chips = []
            durationMs = nil
        } else {
            title = track.title
            artist = track.artist
            album = track.album
            artworkUrl = track.artworkUrl
            durationMs = track.durationMs
        }
    }

    /// Between two tracks of a record (`PhasePhysicalIntertrack`): the panel
    /// keeps the last track named on screen, its source, text, cover and
    /// chips, with the "Identifying" corner and the dot off. With no track
    /// to keep, a "—" on the physical source.
    static func betweenTracks(after last: NowPlayingTrack?) -> DisplayScene {
        var scene = last.map(DisplayScene.init) ?? DisplayScene(source: .physical, title: noTitle)
        scene.corner = identifyingCorner
        scene.playDot = false
        return scene
    }

    /// The panel's corner between two tracks.
    static let identifyingCorner = "Identifying"

    private init(source: Source, title: String) {
        self.source = source
        self.title = title
        chips = []
    }

    /// The panel's title when there is none to show.
    private static let noTitle = "—"

    /// `chipList` for a stream: its rate and depth, then its codec, or the
    /// source's name when it reports neither.
    static func streamChips(_ source: Source, _ format: NowPlayingTrack.StreamFormat) -> [Chip] {
        var out: [Chip] = []
        let quality = [sampleRate(format.sampleRate), bitDepth(format.bitDepth)].compactMap { $0 }
        if !quality.isEmpty {
            out.append(Chip(label: quality.joined(separator: " · "), quality: true))
        }
        if let codec = format.codec.nonEmpty {
            out.append(Chip(label: codec, quality: false))
        } else if quality.isEmpty {
            out.append(Chip(label: source.rawValue, quality: false))
        }
        return out
    }

    /// `chipList` for a record: side and track on vinyl, the track otherwise.
    /// Rate and depth are the capture card's, not the record's, so none.
    static func recordChips(_ source: Source, _ position: String?) -> [Chip] {
        guard let ref = position.nonEmpty else { return [] }
        if source == .vinyl, let (side, number) = Format.vinylSideAndTrack(ref) {
            return [Chip(label: "Side \(side)", quality: false), Chip(label: "Track \(number)", quality: false)]
        }
        return [Chip(label: "Track \(ref)", quality: false)]
    }

    /// "44100" → "44.1 kHz"; a value that already says Hz, or isn't a
    /// number, as it is.
    static func sampleRate(_ raw: String?) -> String? {
        guard let s = raw.nonEmpty else { return nil }
        guard !s.lowercased().contains("hz"), let n = Int(s.prefix { $0.isNumber }), n > 0 else { return s }
        guard n >= 1000 else { return "\(n) Hz" }
        let k = String(format: "%.1f", Double(n) / 1000)
        return (k.hasSuffix(".0") ? String(k.dropLast(2)) : k) + " kHz"
    }

    /// "16" → "16 bit".
    static func bitDepth(_ raw: String?) -> String? {
        guard let s = raw.nonEmpty else { return nil }
        return s.lowercased().contains("bit") ? s : "\(s) bit"
    }
}
