import XCTest
@testable import Groove

/// "Play Next": where a record can be put on, and the catalog's `next_record`.
final class NextRecordTests: XCTestCase {
    private func entry(_ ordinal: Int, _ position: String?) -> TracklistEntry {
        TracklistEntry(position: position, ordinal: ordinal, isrc: nil, title: "Track \(ordinal)", durationMs: 200_000)
    }

    func testAnLPStartsFromEachSide() {
        let tracklist = [entry(3, "B1"), entry(1, "A1"), entry(2, "A2"), entry(4, "B2")]
        XCTAssertEqual(recordStarts(tracklist, releaseFormat: "Vinyl"), [
            RecordStart(ordinal: 1, label: "Side A"),
            RecordStart(ordinal: 3, label: "Side B"),
        ])
    }

    func testACDStartsFromTheStart() {
        let tracklist = [entry(2, "2"), entry(1, "1")]
        XCTAssertEqual(recordStarts(tracklist, releaseFormat: "cd"), [RecordStart(ordinal: 1, label: "From the start")])
    }

    func testAVinylWithoutSidedPositionsStartsFromTheStart() {
        let tracklist = [entry(1, "1"), entry(2, "2")]
        XCTAssertEqual(recordStarts(tracklist, releaseFormat: "vinyl"), [RecordStart(ordinal: 1, label: "From the start")])
    }

    func testNoTracklistOffersNothing() {
        XCTAssertEqual(recordStarts([], releaseFormat: "vinyl"), [])
    }

    func testCatalogStatusCarriesTheNextRecord() throws {
        let status = try APIClient.decoder.decode(CatalogStatus.self, from: Data("""
        {"playback": {"active": false},
         "next_record": {"source": "user", "release_id": "rel-9", "ordinal": 3,
                         "armed_at": "2026-11-30T21:00:00Z", "expires_at": "2026-11-30T21:05:00Z",
                         "artist": "Sade", "album": "Diamond Life", "position": "B1", "title": "Why Can't We Live Together"}}
        """.utf8))
        let next = try XCTUnwrap(status.nextRecord)
        XCTAssertTrue(next.matches(source: "user", releaseId: "rel-9"))
        XCTAssertEqual(next.sideLabel, "Side B")
        XCTAssertEqual(next.album, "Diamond Life")
        XCTAssertEqual(next.waitMinutes, 5)
    }

    func testTheOwnerIsToldHowLongTheBoardWaits() {
        let armed = Date()
        let iso = ISO8601DateFormatter()
        let next = NextRecord(source: "user", releaseId: "rel-9", ordinal: 1,
                              armedAt: iso.string(from: armed), expiresAt: iso.string(from: armed.addingTimeInterval(300)))
        XCTAssertEqual(next.waitMinutes, 5)
        XCTAssertTrue(next.armedNotice.hasPrefix("Put it on within 5 minutes (by "), next.armedNotice)
    }

    func testWithoutTheBoardsTimesTheNoticeNamesNoDeadline() {
        let next = NextRecord(source: "user", releaseId: "rel-9", ordinal: 1)
        XCTAssertNil(next.waitMinutes)
        XCTAssertEqual(next.armedNotice, "Put it on now: the next record that starts is named as this one.")
    }

    /// The arm's answer (groove-identity's next_record) is what the notice is told from.
    func testTheArmsAnswerTellsTheDeadline() throws {
        let next = try APIClient.decoder.decode(NextRecord.self, from: Data("""
        {"source": "user", "release_id": "rel-9", "ordinal": 1,
         "armed_at": "2026-12-01T19:26:46.1Z", "expires_at": "2026-12-01T19:31:46.1Z",
         "artist": "Sugar", "album": "Copper Blue", "position": "A1", "title": "The Act We Act"}
        """.utf8))
        XCTAssertEqual(next.waitMinutes, 5)
        XCTAssertTrue(next.armedNotice.hasPrefix("Put it on within 5 minutes (by "), next.armedNotice)
    }
}
