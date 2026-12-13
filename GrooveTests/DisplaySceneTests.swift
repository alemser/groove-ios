import XCTest
@testable import Groove

/// What Now Playing in focus shows for a `/status` answer, as groove-display's
/// panel shows it (`fbui/format.go` `chipList`, `fbui/presenter.go`).
@MainActor
final class DisplaySceneTests: XCTestCase {
    private func scene(_ json: String) throws -> DisplayScene {
        let model = NowPlayingModel()
        model.status = try APIClient.decoder.decode(CatalogStatus.self, from: Data(json.utf8))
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
        XCTAssertEqual(DisplayScene.vinylRef("2B")?.side, "B")
        XCTAssertNil(DisplayScene.vinylRef("E1"), "sides run A to D")
    }
}
