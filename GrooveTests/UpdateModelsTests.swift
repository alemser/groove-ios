import XCTest
@testable import Groove

/// The board-update status as groove-catalog forwards it from groove-updater
/// (`docs/contracts.md` there), and what the app shows for it.
final class UpdateModelsTests: XCTestCase {
    /// The status example of groove-updater's `docs/contracts.md`, without the
    /// release names: as a board that installed only unnamed releases answers.
    /// `namedExample` below is the example verbatim.
    private let contractExample = """
    {
      "preference": "ask_first",
      "time_zone": "Europe/Berlin",
      "phase": "waiting_for_idle",
      "waiting_for": "playback",
      "installed": {
        "release": "2026.12.1",
        "components": [{"name": "groove-catalog", "version": "a1b2c3d"}]
      },
      "available": {
        "release": "2026.12.2",
        "published_at": "2026-12-14T10:00:00Z",
        "notes": "Fixes the screen staying dim after Bluetooth pauses.",
        "security": false,
        "components": ["groove-display"]
      },
      "approved_release": "2026.12.2",
      "awaiting_approval": false,
      "ask_user": false,
      "last_check": {"at": "2026-12-14T11:02:00Z", "error": ""},
      "last_result": {
        "release": "2026.12.1",
        "outcome": "installed",
        "at": "2026-12-01T02:14:00Z",
        "notes": "…",
        "error": ""
      }
    }
    """

    /// The status example of groove-updater's `docs/contracts.md`, verbatim: releases
    /// built at a tag carry its name.
    private let namedExample = """
    {
      "preference": "ask_first",
      "time_zone": "Europe/Berlin",
      "phase": "idle",
      "waiting_for": "",
      "installed": {
        "release": "2026.12.1",
        "name": "1.0",
        "components": [{"name": "groove-catalog", "version": "a1b2c3d"}]
      },
      "available": {
        "release": "2026.12.2",
        "name": "1.1",
        "published_at": "2026-12-14T10:00:00Z",
        "notes": "Fixes the screen staying dim after Bluetooth pauses.",
        "security": false,
        "components": ["groove-display"]
      },
      "approved_release": "",
      "awaiting_approval": true,
      "ask_user": true,
      "last_check": {"at": "2026-12-14T11:02:00Z", "error": ""},
      "last_result": {
        "release": "2026.12.1",
        "name": "1.0",
        "outcome": "installed",
        "at": "2026-12-01T02:14:00Z",
        "notes": "…",
        "error": ""
      }
    }
    """

    /// The owner sees a release by its name, never its number, wherever the app
    /// names one; the number still answers the board.
    func testShowsTheReleaseName() throws {
        var s = try decode(namedExample)
        XCTAssertEqual(s.installedLabel, "1.0")
        XCTAssertEqual(s.statusLine(seen: nothingSeen), "Available: 1.1")
        XCTAssertEqual(s.available?.notesTitle, "What's new in 1.1")
        XCTAssertEqual(
            UpdateNotice.next(for: s, seen: UpdateNoticeMemory(acknowledgedResult: s.lastResult?.key), questionDeferred: false),
            .available(release: "2026.12.2", notes: "Fixes the screen staying dim after Bluetooth pauses.", security: false)
        )
        XCTAssertEqual(UpdateNotice.next(for: s, seen: nothingSeen, questionDeferred: false)?.title, "Updated to 1.0")

        s.available = nil
        XCTAssertEqual(s.statusLine(seen: nothingSeen), "Updated to 1.0")
        s.lastResult?.outcome = .rolledBack
        s.lastResult?.release = "2026.12.2"
        s.lastResult?.name = "1.1"
        // groove-updater keeps the running release's name across a rollback.
        XCTAssertEqual(s.statusLine(seen: nothingSeen), "The update to 1.1 did not work; Oceano is back on 1.0")
    }

    /// A board written from an image of 1.0 has installed nothing yet: its
    /// running release is named all the same (groove-updater reads the name
    /// the image recorded), with no last result.
    func testAnImageBoardShowsItsReleaseName() throws {
        var s = try decode(namedExample)
        s.lastResult = nil
        s.available = nil
        XCTAssertEqual(s.installedLabel, "1.0")
        XCTAssertEqual(s.statusLine(seen: nothingSeen), "Up to date")
        XCTAssertNil(UpdateNotice.next(for: s, seen: nothingSeen, questionDeferred: false))
    }

    /// A release without a name is titled by its number.
    func testNotesTitleFallsBackToTheNumber() {
        XCTAssertEqual(available.notesTitle, "What's new in 2026.12.2")
    }

    private func decode(_ json: String) throws -> UpdateStatus {
        try APIClient.decoder.decode(UpdateStatus.self, from: Data(json.utf8))
    }

    /// A status built from the contract example, then changed where a case needs it.
    private func status(_ change: (inout UpdateStatus) -> Void = { _ in }) throws -> UpdateStatus {
        var s = try decode(contractExample)
        change(&s)
        return s
    }

    private let available = UpdateStatus.AvailableRelease(release: "2026.12.2", name: nil, notes: "Fixes the dim screen.", security: true)

    private func result(_ outcome: UpdateOutcome, release: String = "2026.12.2") -> UpdateStatus.UpdateResult {
        UpdateStatus.UpdateResult(release: release, name: nil, outcome: outcome, at: "2026-12-15T02:00:00Z", notes: "Notes.")
    }

    // MARK: Decoding

    func testDecodesTheContractExample() throws {
        let s = try decode(contractExample)
        XCTAssertEqual(s.preference, .askFirst)
        XCTAssertEqual(s.phase, .waitingForIdle)
        XCTAssertEqual(s.waitingFor, .playback)
        XCTAssertEqual(s.installed.release, "2026.12.1")
        XCTAssertEqual(s.available?.release, "2026.12.2")
        XCTAssertEqual(s.available?.notes, "Fixes the screen staying dim after Bluetooth pauses.")
        XCTAssertEqual(s.available?.security, false)
        XCTAssertEqual(s.approvedRelease, "2026.12.2")
        XCTAssertFalse(s.askUser)
        XCTAssertEqual(s.lastCheck?.at, "2026-12-14T11:02:00Z")
        XCTAssertEqual(s.lastResult?.outcome, .installed)
        XCTAssertEqual(s.timeZone, "Europe/Berlin")
    }

    func testDecodesNullsBeforeTheFirstCheckAndInstall() throws {
        let s = try decode("""
        {"preference": "unset", "phase": "idle", "installed": {"release": "", "components": []},
         "available": null, "approved_release": "", "ask_user": false, "time_zone": "",
         "last_check": null, "last_result": null}
        """)
        XCTAssertEqual(s.preference, .unset)
        XCTAssertNil(s.waitingFor, "an updater older than waiting_for")
        XCTAssertNil(s.available)
        XCTAssertNil(s.lastCheck)
        XCTAssertNil(s.lastResult)
        XCTAssertEqual(s.installedLabel, "Not a release")
    }

    /// A newer board may add fields and values: the answer still decodes.
    func testUnknownFieldsAndValuesDecodeAsUnknown() throws {
        let s = try decode("""
        {"preference": "scheduled", "phase": "rebooting", "channel": "beta",
         "installed": {"release": "2026.12.1", "kernel": "6.18"},
         "available": null, "approved_release": "", "ask_user": false, "time_zone": "", "last_check": null,
         "last_result": {"release": "2026.12.1", "outcome": "partially_installed", "at": "2026-12-01T02:14:00Z", "notes": "", "error": ""}}
        """)
        XCTAssertEqual(s.preference, .unknown)
        XCTAssertEqual(s.phase, .unknown)
        XCTAssertEqual(s.lastResult?.outcome, .unknown)
        XCTAssertFalse(s.isChanging)
    }

    func testPreferenceEncodesItsWireValue() throws {
        let data = try JSONEncoder().encode(["preference": UpdatePreference.askFirst])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), #"{"preference":"ask_first"}"#)
    }

    /// The level band shares the unknown-tolerant decoding.
    func testCaptureLevelBandStillDecodesUnknownValues() throws {
        let bands = try APIClient.decoder.decode([CaptureLevelBand].self, from: Data(#"["too_low", "deafening"]"#.utf8))
        XCTAssertEqual(bands, [.tooLow, .unknown])
    }

    // MARK: Time zone

    func testSendsThePhonesZoneWhenTheBoardHoldsAnother() {
        XCTAssertEqual(
            TimeZoneSend.next(boardZone: "", phoneZone: "Europe/Berlin", board: "oceano-0003.local", tried: []),
            TimeZoneSend(board: "oceano-0003.local", zone: "Europe/Berlin")
        )
        XCTAssertEqual(
            TimeZoneSend.next(boardZone: "Europe/Lisbon", phoneZone: "Europe/Berlin", board: "oceano-0003.local", tried: []),
            TimeZoneSend(board: "oceano-0003.local", zone: "Europe/Berlin")
        )
    }

    func testSendsNothingWhenTheZonesAgree() {
        XCTAssertNil(TimeZoneSend.next(boardZone: "Europe/Berlin", phoneZone: "Europe/Berlin", board: "oceano-0003.local", tried: []))
    }

    /// The board refused it, or the request is still on its way:
    /// every poll would otherwise send it again.
    func testSendsAPairOncePerSession() {
        let tried: Set = [TimeZoneSend(board: "oceano-0003.local", zone: "Europe/Berlin")]
        XCTAssertNil(TimeZoneSend.next(boardZone: "", phoneZone: "Europe/Berlin", board: "oceano-0003.local", tried: tried))
        XCTAssertNotNil(
            TimeZoneSend.next(boardZone: "", phoneZone: "Europe/Berlin", board: "oceano-0001.local", tried: tried),
            "another board is asked"
        )
        XCTAssertNotNil(
            TimeZoneSend.next(boardZone: "Europe/Berlin", phoneZone: "America/New_York", board: "oceano-0003.local", tried: tried),
            "the phone moved to another zone"
        )
    }

    // MARK: Settings status line

    private let rolledBackLine = "The update to 2026.12.2 did not work; Oceano is back on 2026.12.1"

    func testStatusLine() throws {
        let updating = "Updating — Oceano will be unreachable for a few minutes"
        let cases: [(String, (inout UpdateStatus) -> Void, String)] = [
            ("installing", { $0.phase = .installing; $0.waitingFor = .nothing }, updating),
            ("verifying", { $0.phase = .verifying; $0.waitingFor = .nothing }, updating),
            ("rolling back", { $0.phase = .rollingBack; $0.waitingFor = .nothing }, updating),
            ("approved, a record plays", { _ in }, "Will install when the record ends"),
            ("approved, downloading while a record plays", { $0.phase = .downloading }, "Will install when the record ends"),
            // Founder, 2026-11-28: nothing played, and the card said the record had to end.
            ("approved, nothing plays", { $0.phase = .idle; $0.waitingFor = .nothing }, "Starting the update…"),
            ("approved, downloading, nothing plays", { $0.phase = .downloading; $0.waitingFor = .nothing }, "Starting the update…"),
            ("available, not approved", { $0.phase = .idle; $0.waitingFor = .nothing; $0.approvedRelease = "" }, "Available: 2026.12.2"),
            ("automatic, waiting for the night", { s in
                s.preference = .automatic; s.waitingFor = .nothing; s.approvedRelease = ""
            }, "Available: 2026.12.2"),
            ("automatic, downloading", { s in
                s.preference = .automatic; s.phase = .downloading; s.waitingFor = .nothing; s.approvedRelease = ""
            }, "Available: 2026.12.2"),
            ("installed the running release", { s in
                s.phase = .idle; s.approvedRelease = ""; s.available = nil
            }, "Updated to 2026.12.1"),
            ("rolled back", { s in
                s.phase = .idle; s.approvedRelease = ""; s.available = nil; s.lastResult = self.result(.rolledBack)
            }, rolledBackLine),
            ("failed", { s in
                s.phase = .idle; s.approvedRelease = ""; s.available = nil; s.lastResult = self.result(.failed)
            }, rolledBackLine),
            ("rolled back on a board that was not a release", { s in
                s.phase = .idle; s.approvedRelease = ""; s.available = nil; s.lastResult = self.result(.rolledBack)
                s.installed.release = ""
            }, "The update to 2026.12.2 did not work; Oceano is back on the version it had"),
            ("rolled back, a newer release on offer", { s in
                s.phase = .idle; s.approvedRelease = ""; s.lastResult = self.result(.rolledBack)
                s.available = UpdateStatus.AvailableRelease(release: "2026.12.3", name: nil, notes: "", security: false)
            }, "Available: 2026.12.3"),
            ("never installed", { s in
                s.phase = .idle; s.approvedRelease = ""; s.available = nil; s.lastResult = nil
            }, "Up to date"),
            ("never checked", { s in
                s.phase = .idle; s.approvedRelease = ""; s.available = nil; s.lastResult = nil; s.lastCheck = nil
            }, "Not checked yet"),
        ]
        for (name, change, line) in cases {
            XCTAssertEqual(try status(change).statusLine(seen: nothingSeen), line, name)
        }
    }

    /// An updater older than `waiting_for` reports `waiting_for_idle` for an approved
    /// release only while something plays.
    func testAnUpdaterWithoutWaitingForIsReadFromItsPhase() throws {
        let playing = try status { $0.waitingFor = nil }
        XCTAssertEqual(playing.statusLine(seen: nothingSeen), "Will install when the record ends")
        let downloading = try status { $0.waitingFor = nil; $0.phase = .downloading }
        XCTAssertEqual(downloading.statusLine(seen: nothingSeen), "Starting the update…")
    }

    /// ios#4: a rollback stays in Settings until the owner dismisses it there; the
    /// notice's "OK" does not clear it.
    func testARollbackStaysUntilDismissedInSettings() throws {
        let s = try status { s in
            s.phase = .idle; s.approvedRelease = ""; s.available = nil; s.lastResult = self.result(.rolledBack)
        }
        let key = try XCTUnwrap(s.lastResult?.key)
        let noticeRead = UpdateNoticeMemory(acknowledgedResult: key)
        XCTAssertEqual(s.statusLine(seen: noticeRead), rolledBackLine)
        XCTAssertEqual(s.reportedFailure(seen: noticeRead)?.key, key)

        let dismissed = UpdateNoticeMemory(acknowledgedResult: key, dismissedFailure: key)
        XCTAssertNil(s.reportedFailure(seen: dismissed))
        XCTAssertEqual(s.statusLine(seen: dismissed), "Up to date")

        let installing = try status { s in s.phase = .installing; s.lastResult = self.result(.rolledBack) }
        XCTAssertNil(installing.reportedFailure(seen: nothingSeen), "no Dismiss while another release installs")
    }

    // MARK: Actions and polling

    func testUpdateNowAndCancelApplyAtTheRightTimes() throws {
        let offered = try status { $0.phase = .idle; $0.approvedRelease = "" }
        XCTAssertTrue(offered.canApprove)
        XCTAssertFalse(offered.isWaitingToInstall)

        let approved = try status()
        XCTAssertFalse(approved.canApprove)
        XCTAssertTrue(approved.isWaitingToInstall)

        // groove-updater refuses `DELETE /approval` only once the install started (`InstallStarted`).
        let downloading = try status { $0.phase = .downloading }
        XCTAssertFalse(downloading.canApprove)
        XCTAssertTrue(downloading.isWaitingToInstall, "the approval can be withdrawn while the release downloads")

        for phase in [UpdatePhase.installing, .verifying, .rollingBack] {
            let started = try status { $0.phase = phase }
            XCTAssertFalse(started.canApprove)
            XCTAssertFalse(started.isWaitingToInstall, "the approval can't be withdrawn once the install started")
        }

        let unanswered = try status { $0.preference = .unset; $0.phase = .idle; $0.approvedRelease = "" }
        XCTAssertFalse(unanswered.canApprove)
    }

    func testPollsOnlyWhileTheStatusChangesOnItsOwn() throws {
        XCTAssertTrue(try status().isChanging, "approved, waiting for idle")
        XCTAssertTrue(try status { $0.phase = .verifying }.isChanging)
        XCTAssertTrue(try status { $0.phase = .checking; $0.approvedRelease = "" }.isChanging)
        XCTAssertFalse(try status { $0.phase = .idle; $0.approvedRelease = "" }.isChanging)
        XCTAssertFalse(try status { $0.phase = .waitingForIdle; $0.approvedRelease = "" }.isChanging,
                       "automatic mode waiting for the night changes over hours, not seconds")
    }

    // MARK: Notices

    private let nothingSeen = UpdateNoticeMemory()

    func testAsksTheQuestionWhileUnset() throws {
        let s = try status { $0.preference = .unset; $0.lastResult = nil }
        XCTAssertEqual(UpdateNotice.next(for: s, seen: nothingSeen, questionDeferred: false), .question)
        XCTAssertNil(UpdateNotice.next(for: s, seen: nothingSeen, questionDeferred: true))
    }

    /// A release offered and not approved; `askUser` is what the board says about it.
    private func offered(askUser: Bool) throws -> UpdateStatus {
        try status { s in
            s.phase = .idle; s.approvedRelease = ""; s.available = self.available; s.lastResult = nil
            s.askUser = askUser
        }
    }

    func testOffersAReleaseWhileTheBoardAsksAboutIt() throws {
        XCTAssertEqual(
            UpdateNotice.next(for: try offered(askUser: true), seen: nothingSeen, questionDeferred: false),
            .available(release: "2026.12.2", notes: "Fixes the dim screen.", security: true)
        )
    }

    /// The board says when to ask (`ask_user`): a release put off ("Remind me tomorrow",
    /// "Don't ask again", a withdrawn approval) stays available, and the phone asks nothing.
    func testOnlyTheBoardsAskUserOffersARelease() throws {
        let putOff = try offered(askUser: false)
        XCTAssertNil(UpdateNotice.next(for: putOff, seen: nothingSeen, questionDeferred: false))
        XCTAssertTrue(putOff.canApprove, "Settings still offers Update now")
    }

    /// Swiped away: the notice stays closed while "Remind me tomorrow" travels, and
    /// for that release only.
    func testAReminderOnItsWayHoldsThatReleasesNoticeClosed() throws {
        let s = try offered(askUser: true)
        XCTAssertNil(UpdateNotice.next(for: s, seen: nothingSeen, questionDeferred: false, remindingRelease: "2026.12.2"))
        XCTAssertEqual(
            UpdateNotice.next(for: s, seen: nothingSeen, questionDeferred: false, remindingRelease: "2026.12.1")?.id,
            "available-2026.12.2"
        )
    }

    func testDontAskAgainIsNotOfferedForASecurityFix() throws {
        XCTAssertEqual(UpdateReminder.choices(security: true), [.tomorrow])
        XCTAssertEqual(UpdateReminder.choices(security: false), [.tomorrow, .never])
    }

    func testReminderEncodesTheRoutesBody() throws {
        let data = try JSONEncoder().encode(["remind": UpdateReminder.tomorrow, "other": .never])
        let decoded = try JSONDecoder().decode([String: String].self, from: data)
        XCTAssertEqual(decoded, ["remind": "tomorrow", "other": "never"])
    }

    func testNoAvailableNoticeOnceApprovedOrInAutomaticMode() throws {
        let approved = try status { $0.lastResult = nil }
        XCTAssertNil(UpdateNotice.next(for: approved, seen: nothingSeen, questionDeferred: false))

        let automatic = try status { s in
            s.preference = .automatic; s.phase = .idle; s.approvedRelease = ""; s.lastResult = nil
        }
        XCTAssertNil(UpdateNotice.next(for: automatic, seen: nothingSeen, questionDeferred: false))
    }

    func testTellsAnInstallsOutcomeOnce() throws {
        let installed = try status { s in
            s.preference = .automatic; s.available = nil; s.approvedRelease = ""; s.lastResult = self.result(.installed)
        }
        XCTAssertEqual(
            UpdateNotice.next(for: installed, seen: nothingSeen, questionDeferred: false),
            .installed(label: "2026.12.2", notes: "Notes.")
        )
        XCTAssertEqual(UpdateNotice.installed(label: "2026.12.2", notes: "").title, "Updated to 2026.12.2")
        XCTAssertNil(UpdateNotice.next(
            for: installed, seen: UpdateNoticeMemory(acknowledgedResult: installed.lastResult?.key), questionDeferred: false
        ))

        for outcome in [UpdateOutcome.rolledBack, .failed] {
            let failed = try status { s in
                s.available = nil; s.approvedRelease = ""; s.lastResult = self.result(outcome)
            }
            let notice = UpdateNotice.next(for: failed, seen: nothingSeen, questionDeferred: false)
            XCTAssertEqual(notice, .failed(label: "2026.12.2", backOn: "2026.12.1"))
            XCTAssertEqual(notice?.message, rolledBackLine, "the notice and Settings say the same")
        }
    }

    func testTheOutcomeComesBeforeTheNextAvailableRelease() throws {
        let s = try status { s in
            s.phase = .idle; s.approvedRelease = ""; s.available = self.available; s.lastResult = self.result(.installed, release: "2026.12.1")
            s.askUser = true
        }
        XCTAssertEqual(UpdateNotice.next(for: s, seen: nothingSeen, questionDeferred: false)?.id, "installed-2026.12.1")
        let acknowledged = UpdateNoticeMemory(acknowledgedResult: s.lastResult?.key)
        XCTAssertEqual(UpdateNotice.next(for: s, seen: acknowledged, questionDeferred: false)?.id, "available-2026.12.2")
    }

    // MARK: Settings footer

    /// The updater's own error text is a Go error: it goes out in the support log, not on screen.
    func testAFailedCheckReadsInPlainWords() {
        let error = #"Get "https://updates.getoceano.com/": dial tcp: lookup updates.getoceano.com: no such host"#
        let line = UpdatesSection.lastCheckLine(UpdateStatus.UpdateCheck(at: "2026-12-14T11:02:00Z", error: error))
        XCTAssertTrue(line.hasPrefix("Last checked: "), line)
        XCTAssertTrue(line.hasSuffix(". Couldn't check for updates."), line)
        XCTAssertFalse(line.contains("dial tcp"), line)
        XCTAssertEqual(UpdatesSection.lastCheckLine(nil), "Last checked: never")
    }

    // MARK: A board without the update service

    func testOnlyAnOffOrUnreachableUpdaterHidesUpdates() {
        for code in [502, 503] {
            XCTAssertTrue(APIError.http(status: code, body: "").meansNoUpdater, "\(code)")
        }
        XCTAssertFalse(APIError.http(status: 404, body: "").meansNoUpdater)
        XCTAssertFalse(APIError.http(status: 409, body: #"{"error": "release is not the available one"}"#).meansNoUpdater)
        XCTAssertFalse(APIError.http(status: 500, body: "").meansNoUpdater)
        XCTAssertFalse(APIError.unanswered.meansNoUpdater)
    }
}
