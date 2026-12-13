import XCTest
@testable import Groove

/// What Now Playing in focus shows for a `/status` answer, as groove-display's
/// panel shows it (`fbui/format.go` `chipList`, `fbui/presenter.go`).
@MainActor
final class DisplaySceneTests: XCTestCase {
    private func scene(_ json: String) throws -> DisplayScene {
        let model = NowPlayingModel()
        model.apply(try status(json))
        return DisplayScene(try XCTUnwrap(model.track))
    }

    /// The catalog's answer while Bluetooth played (2026-12-13): the panel's
    /// format line reads "44.1 KHZ · 16 BIT  SBC".
    func testBluetoothShowsItsFormatLine() throws {
        let s = try scene("""
        {"playback": {"active": false}, "streaming": {"source": "bluetooth", "title": "House Full of Bullets",
          "artist": "Joe Satriani", "album": "Crystal Planet", "duration_ms": 333543, "position_ms": 7915,
          "samplerate": "44100", "bitdepth": "16", "codec": "SBC"}}
        """)
        XCTAssertEqual(s.source, .bluetooth)
        XCTAssertEqual(s.chips, [.init(label: "44.1 kHz · 16 bit", quality: true), .init(label: "SBC", quality: false)])
        XCTAssertNil(s.corner)
        XCTAssertTrue(s.playDot)
    }

    func testStreamThatReportsNoFormatIsNamedBySource() throws {
        let s = try scene(#"{"playback": {"active": false}, "streaming": {"source": "airplay", "title": "So What"}}"#)
        XCTAssertEqual(s.source, .airPlay)
        XCTAssertEqual(s.chips, [.init(label: "AirPlay", quality: false)])
    }

    func testVinylShowsSideAndTrack() throws {
        let s = try scene("""
        {"playback": {"active": true, "title": "Cluster One", "artist": "Pink Floyd",
          "media_format": "vinyl", "track_position": "a-02", "duration_ms": 358000}}
        """)
        XCTAssertEqual(s.source, .vinyl)
        XCTAssertEqual(s.chips, [.init(label: "Side A", quality: false), .init(label: "Track 2", quality: false)])
    }

    func testCDShowsTheTrackAndNoCaptureFormat() throws {
        let s = try scene(#"{"playback": {"active": true, "title": "Stoned Love", "media_format": "cd", "track_position": "79"}}"#)
        XCTAssertEqual(s.source, .cd)
        XCTAssertEqual(s.chips, [.init(label: "Track 79", quality: false)])
    }

    func testRecordOfUnknownFormatIsPhysical() throws {
        let s = try scene(#"{"playback": {"active": true, "title": "A"}}"#)
        XCTAssertEqual(s.source, .physical)
        XCTAssertEqual(s.chips, [])
    }

    /// A record nothing named yet: the panel's "—" with the Matching corner.
    func testRecordNotNamedYetIsMatching() throws {
        let s = try scene(#"{"playback": {"active": true, "media_format": "cd", "track_position": "3"}}"#)
        XCTAssertEqual(s.title, "—")
        XCTAssertEqual(s.corner, "Matching")
        XCTAssertNil(s.artist)
        XCTAssertEqual(s.chips, [])
        XCTAssertNil(s.durationMs)
    }

    func testFormatValuesAsThePanelWritesThem() {
        XCTAssertEqual(DisplayScene.sampleRate("48000"), "48 kHz")
        XCTAssertEqual(DisplayScene.sampleRate("44100"), "44.1 kHz")
        XCTAssertEqual(DisplayScene.sampleRate("800"), "800 Hz")
        XCTAssertEqual(DisplayScene.sampleRate("96 kHz"), "96 kHz")
        XCTAssertEqual(DisplayScene.bitDepth("24"), "24 bit")
        XCTAssertNil(DisplayScene.bitDepth(" "))
    }

    /// Side and track as the panel and the tracklist editor read them: one parse.
    func testVinylSideAndTrack() {
        XCTAssertEqual(Format.vinylSideAndTrack("a1")?.side, "A")
        XCTAssertEqual(Format.vinylSideAndTrack("a-02")?.track, 2)
        XCTAssertEqual(Format.vinylSideAndTrack("2-B")?.side, "B")
        XCTAssertEqual(Format.vinylSideAndTrack("A 2")?.track, 2, "the panel allows spaces")
        XCTAssertNil(Format.vinylSideAndTrack("E1"), "sides run A to D")
        XCTAssertNil(Format.vinylSideAndTrack("AA"))
        XCTAssertNil(Format.vinylSideAndTrack(nil))
    }

    /// Between two tracks of an LP the panel keeps the last track, on its
    /// source, with "Identifying" and the dot off, its bar where it stopped
    /// (`PhasePhysicalIntertrack`).
    func testBetweenTracksKeepsTheLastTrack() throws {
        let model = NowPlayingModel()
        let start = Date()
        model.apply(try status("""
        {"playback": {"active": true, "title": "Cluster One", "artist": "Pink Floyd", "media_format": "vinyl",
          "track_position": "A1", "duration_ms": 358000, "position_ms": 350000}}
        """), at: start)
        model.apply(try status(#"{"playback": {"active": false}}"#), at: start.addingTimeInterval(4))
        XCTAssertNil(model.track)
        XCTAssertTrue(model.isLikelyTransitioning(at: start.addingTimeInterval(5)))
        let s = DisplayScene.betweenTracks(after: model.heldRecord?.track)
        XCTAssertEqual(s.source, .vinyl)
        XCTAssertEqual(s.title, "Cluster One")
        XCTAssertEqual(s.corner, "Identifying")
        XCTAssertFalse(s.playDot)
        XCTAssertEqual(s.chips, [.init(label: "Side A", quality: false), .init(label: "Track 1", quality: false)])
        XCTAssertEqual(model.heldRecord?.positionMs, 350000)

        // Once the record has stopped, nothing is held.
        model.apply(try status(#"{"playback": {"active": false}}"#), at: start.addingTimeInterval(60))
        XCTAssertNil(model.heldRecord)
    }

    private func status(_ json: String) throws -> CatalogStatus {
        try APIClient.decoder.decode(CatalogStatus.self, from: Data(json.utf8))
    }
}
