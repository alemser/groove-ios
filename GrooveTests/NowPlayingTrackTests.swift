import XCTest
@testable import Groove

/// What the full Now Playing (the sheet and the full-screen display) shows for
/// a `/status` answer: `NowPlayingModel.track`.
@MainActor
final class NowPlayingTrackTests: XCTestCase {
    private func track(_ json: String) throws -> NowPlayingTrack? {
        let model = NowPlayingModel()
        model.status = try APIClient.decoder.decode(CatalogStatus.self, from: Data(json.utf8))
        return model.track
    }

    func testRecordShowsWhatWasRecognised() throws {
        let t = try XCTUnwrap(track("""
        {"playback": {"active": true, "track_id": 176, "title": "Cluster One", "artist": "Pink Floyd",
          "album": "The Division Bell", "media_format": "vinyl", "track_position": "A1", "duration_ms": 358000}}
        """))
        XCTAssertEqual(t.title, "Cluster One")
        XCTAssertEqual(t.artist, "Pink Floyd")
        XCTAssertEqual(t.album, "The Division Bell")
        XCTAssertEqual(t.artworkLabel, "Cluster One by Pink Floyd")
        XCTAssertEqual(t.trackId, 176)
        XCTAssertEqual(t.durationMs, 358000)
        XCTAssertFalse(t.isRecognizing)
        guard case let .record(format, position) = t.kind else { return XCTFail("expected a record") }
        XCTAssertEqual(format, "vinyl")
        XCTAssertEqual(position, "A1")
    }

    func testRecordNotNamedYetSaysItIsRecognising() throws {
        let t = try XCTUnwrap(track(#"{"playback": {"active": true, "track_id": 0}}"#))
        XCTAssertTrue(t.isRecognizing)
        XCTAssertEqual(t.title, "Recognizing…")
        XCTAssertEqual(t.artist, "Matching the record — a few seconds")
        XCTAssertEqual(t.artworkLabel, "")
        XCTAssertNil(t.trackId, "nothing in the library to open")
    }

    func testStreamRanksAboveTheRecord() throws {
        let t = try XCTUnwrap(track("""
        {"playback": {"active": true, "title": "Cluster One", "artist": "Pink Floyd"},
         "streaming": {"source": "bluetooth", "title": "So What", "artist": "Miles Davis"}}
        """))
        XCTAssertEqual(t.title, "So What")
        XCTAssertNil(t.trackId)
        guard case let .stream(source, _) = t.kind else { return XCTFail("expected a stream") }
        XCTAssertEqual(source, .bluetooth)
    }

    func testStreamWithoutTitleIsNamedBySource() throws {
        let t = try XCTUnwrap(track(#"{"playback": {"active": false}, "streaming": {"source": "airplay"}}"#))
        XCTAssertEqual(t.title, "AirPlay")
        XCTAssertNil(t.artist)
    }

    /// A "next" on the turntable: `/status` still describes the track it left,
    /// with `track_changing`, then a capture nothing named, for as long as the
    /// arm takes. No screen shows the old title or its clock meanwhile.
    func testAnnouncedSkipTakesTheTitleDown() throws {
        let model = NowPlayingModel()
        let start = Date()
        let left = #""title": "Synchronicity I", "artist": "The Police", "album": "Synchronicity", "track_id": 387, "artwork_url": "/a.jpg", "media_format": "vinyl", "track_position": "A1", "position_ms": 34000, "duration_ms": 203000"#
        func apply(_ json: String, after seconds: TimeInterval) throws {
            model.apply(try APIClient.decoder.decode(CatalogStatus.self, from: Data(json.utf8)), at: start.addingTimeInterval(seconds))
        }
        try apply("{\"playback\": {\"active\": true, \(left)}}", after: 0)
        XCTAssertEqual(model.track?.title, "Synchronicity I")

        for (seconds, json) in [
            (2.0, "{\"track_changing\": true, \"playback\": {\"active\": true, \(left)}}"),
            (50.0, #"{"track_changing": true, "playback": {"active": false}}"#),
            // Heard again, and nothing named it: the board still says it is changing.
            (52.0, #"{"track_changing": true, "playback": {"active": true, "source": "unknown", "title": "Unknown track", "artist": "The Police", "epoch": 1024}}"#),
        ] {
            try apply(json, after: seconds)
            let t = try XCTUnwrap(model.track, "\(seconds) s")
            XCTAssertEqual(t.title, "Changing track…")
            XCTAssertEqual(t.artist, "The Police")
            XCTAssertEqual(t.artworkUrl, "/a.jpg")
            XCTAssertTrue(t.isRecognizing)
            XCTAssertNil(t.trackId, "nothing in the library to open")
            XCTAssertNil(t.durationMs)
            XCTAssertNil(model.interpolatedPositionMs(at: Date()))
            XCTAssertEqual(model.summary?.title, "Changing track…")
            XCTAssertEqual(model.summary?.subtitle, "The Police")
            XCTAssertNil(model.status?.namedPlayback)
            XCTAssertNil(model.unknownRecordEpoch, "nothing to name by hand yet")
            XCTAssertEqual(model.record?.artworkUrl, "/a.jpg", "Library's banner stays, with the record")
            let scene = DisplayScene(t)
            XCTAssertEqual(scene.title, "Changing track…")
            XCTAssertEqual(scene.corner, "Identifying")
            XCTAssertEqual(scene.source, .vinyl)
            XCTAssertEqual(scene.chips, [])
        }

        try apply(#"{"playback": {"active": true, "title": "Mother", "artist": "The Police", "position_ms": 6000, "duration_ms": 184000}}"#, after: 55)
        XCTAssertEqual(model.track?.title, "Mother")
        XCTAssertEqual(model.status?.namedPlayback?.title, "Mother")
    }

    /// The notice runs out with the capture just closed: "between tracks"
    /// has nothing to keep, for the track it would keep was left.
    func testAChangeThatEndsWithNoNameBringsNothingBack() throws {
        let model = NowPlayingModel()
        let start = Date()
        for (seconds, json) in [
            (0.0, #"{"playback": {"active": true, "title": "Open", "artist": "The Cure", "position_ms": 25000}}"#),
            (50.0, #"{"track_changing": true, "playback": {"active": true, "title": "Open", "artist": "The Cure", "position_ms": 75000}}"#),
            (60.0, #"{"playback": {"active": false}}"#),
        ] {
            model.apply(try APIClient.decoder.decode(CatalogStatus.self, from: Data(json.utf8)), at: start.addingTimeInterval(seconds))
        }
        XCTAssertNil(model.heldRecord)
    }

    func testNothingPlayingHasNoTrack() throws {
        XCTAssertNil(try track(#"{"playback": {"active": false, "title": "Cluster One"}}"#))
    }
}
