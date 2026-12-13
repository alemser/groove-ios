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

    func testNothingPlayingHasNoTrack() throws {
        XCTAssertNil(try track(#"{"playback": {"active": false, "title": "Cluster One"}}"#))
    }
}
