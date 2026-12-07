import XCTest
@testable import Groove

/// groove-identity's `cloud_status` on `GET /identity/recognition/providers`,
/// and what the app shows from it: Home's banner and setup card, the
/// Providers screen's status line, the unknown-record card.
final class CloudStatusTests: XCTestCase {
    /// A board with ACRCloud's credentials saved and its switch off, Offline Mode off.
    private func providers(
        cloudStatus: String,
        offline: Bool = false,
        acrcloudEnabled: Bool = false,
        acrcloudConfigured: Bool = true
    ) throws -> RecognitionProvidersState {
        try APIClient.decoder.decode(RecognitionProvidersState.self, from: Data("""
        {"suspended": false, "offline": \(offline), "follow_track_changes": false, "cloud_status": "\(cloudStatus)",
         "chain_mode": "first_success", "min_confidence": 0.6,
         "chain": [{"id": "acrcloud", "display_name": "ACRCloud", "enabled": \(acrcloudEnabled), "configured": \(acrcloudConfigured)},
                   {"id": "audd", "display_name": "AudD", "enabled": false, "configured": false}],
         "builtins": {}, "custom_providers": []}
        """.utf8))
    }

    func testNoProviderRecognisesLocallyAndAsksForASetUp() throws {
        let state = try providers(cloudStatus: "no_provider")
        XCTAssertEqual(state.cloudStatus, .noProvider)
        XCTAssertTrue(state.cloudStatus.localOnly)
        XCTAssertFalse(state.cloudStatus.recognitionChosen)
        XCTAssertEqual(state.statusLine, CloudStatus.offMessage)
    }

    func testOnNamesTheProvidersThatRun() throws {
        let state = try providers(cloudStatus: "on", acrcloudEnabled: true)
        XCTAssertFalse(state.cloudStatus.localOnly)
        XCTAssertTrue(state.cloudStatus.recognitionChosen)
        XCTAssertEqual(state.statusLine, "Cloud recognition is on: ACRCloud")
    }

    /// The owner chose Offline Mode: local-only, but nothing nags (no banner, setup done).
    func testOfflineIsAChoice() throws {
        let state = try providers(cloudStatus: "offline", offline: true)
        XCTAssertTrue(state.cloudStatus.localOnly)
        XCTAssertTrue(state.cloudStatus.recognitionChosen)
        XCTAssertNil(state.statusLine)
    }

    /// The Follow Skipped Tracks switch shows what the board says, and its change is sent under the board's key.
    func testFollowTrackChangesIsReadFromTheBoard() throws {
        let on = try APIClient.decoder.decode(RecognitionProvidersState.self, from: Data("""
        {"suspended": false, "offline": false, "follow_track_changes": true, "cloud_status": "offline",
         "chain_mode": "first_success", "min_confidence": 0.6, "chain": [], "builtins": {}, "custom_providers": []}
        """.utf8))
        XCTAssertEqual(on.followTrackChanges, true)
        XCTAssertEqual(try providers(cloudStatus: "offline").followTrackChanges, false)
    }

    /// A board on an older release sends no `follow_track_changes`. The Providers screen still
    /// loads, and the nil tells it to leave the switch out. The answer is groove-identity v1.0.2's
    /// own, with ACRCloud's credentials saved (its handlers, run on 2026-12-07).
    func testABoardWithoutFollowTrackChangesStillLoadsAndOffersNoSwitch() throws {
        let older = try APIClient.decoder.decode(RecognitionProvidersState.self, from: Data(#"""
        {"suspended":false,"offline":false,"cloud_status":"on","chain_mode":"first_success","min_confidence":0,
         "fingerprint_window_secs":9,"cloud_window_secs":9,
         "chain":[{"id":"acrcloud","display_name":"ACRCloud","enabled":true,"configured":true},
                  {"id":"audd","display_name":"AudD","enabled":false,"configured":false}],
         "custom_providers":[],
         "builtins":{"acrcloud":{"name":"acrcloud","enabled":true,"host":"identify-eu-west-1.acrcloud.com",
                     "api_key":"••••••••",
                     "api_secret":"••••••••","configured":true}}}
        """#.utf8))
        XCTAssertNil(older.followTrackChanges)
        XCTAssertEqual(older.statusLine, "Cloud recognition is on: ACRCloud")
    }

    /// Every board runs the groove-identity that sends it: an answer without it is refused, not guessed.
    func testAMissingCloudStatusIsRefused() {
        XCTAssertThrowsError(try APIClient.decoder.decode(RecognitionProvidersState.self, from: Data("""
        {"suspended": false, "offline": false, "chain_mode": "first_success", "min_confidence": 0.6,
         "chain": [], "builtins": {}, "custom_providers": []}
        """.utf8)))
    }

    func testUnknownRecordReason() {
        XCTAssertEqual(UnknownRecord.reason(.noProvider), "Cloud recognition is off")
        XCTAssertEqual(UnknownRecord.reason(.offline), "Cloud recognition is off")
        XCTAssertEqual(UnknownRecord.reason(.on), "No service recognised it")
        XCTAssertNil(UnknownRecord.reason(nil))
    }

    /// groove-catalog's row for a capture nothing named (oceano-8efc, 2026-11-28), next to a
    /// programme guess, which names a track and keeps its own card.
    func testUnknownRecordInNeedsReview() throws {
        let items = try APIClient.decoder.decode(PendingReleaseTracksResponse.self, from: Data("""
        {"items": [
          {"track_id": 12, "artist": "Unknown Artist", "album": "", "title": "[?] Unknown track (epoch 3 +30s)"},
          {"track_id": 13, "artist": "Bob Marley & The Wailers", "album": "Confrontation", "title": "[?] Buffalo Soldier"}
        ]}
        """.utf8)).items
        XCTAssertEqual(items.map(\.isUnknownRecord), [true, false])
    }

    func testUnknownRecordPlaying() throws {
        func playback(_ json: String) throws -> Playback {
            try APIClient.decoder.decode(Playback.self, from: Data(json.utf8))
        }
        XCTAssertTrue(try playback(#"{"active": true, "epoch": 3, "source": "unknown", "title": "Unknown track"}"#).isUnknownRecord)
        XCTAssertFalse(try playback(#"{"active": true, "epoch": 3, "source": "local_index", "title": "Buffalo Soldier"}"#).isUnknownRecord)
        XCTAssertFalse(try playback(#"{"active": false, "source": "unknown"}"#).isUnknownRecord)
    }
}
