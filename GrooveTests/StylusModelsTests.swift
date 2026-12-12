import XCTest
@testable import Groove

/// The stylus inventory as groove-catalog sends it (`/catalog/styli`, field
/// names from `internal/store/stylus.go` there) and what the screen reads
/// from it, plus the bodies the app sends.
final class StylusModelsTests: XCTestCase {
    /// A mounted stylus, a stored one that never wore vinyl, a retired one,
    /// and vinyl heard with none mounted: one closed gap and one still going.
    private let inventoryJSON = """
    {
      "styli": [
        {"profile": {"id": 3, "catalog_id": 9, "brand": "Ortofon", "model": "2M Blue", "stylus_profile": "Nude Elliptical",
                     "lifetime_hours": 800, "initial_used_hours": 0, "installed_at": "2026-11-01T10:00:00Z",
                     "is_custom": false, "state": "mounted"},
         "metrics": {"vinyl_hours_since_install": 120.4, "stylus_hours_total": 120.4, "remaining_hours": 679.6,
                     "wear_percent": 15.05, "state": "healthy"},
         "mounts": [{"id": 7, "mounted_at": "2026-11-20T09:00:13.412345678Z", "vinyl_hours": 20.4},
                    {"id": 5, "mounted_at": "2026-11-01T10:00:00Z", "unmounted_at": "2026-11-10T18:00:00Z", "vinyl_hours": 100}]},
        {"profile": {"id": 4, "brand": "Denon", "model": "DL-103", "stylus_profile": "Conical",
                     "lifetime_hours": 500, "initial_used_hours": 0, "installed_at": "2026-12-01T10:00:00Z",
                     "is_custom": true, "state": "stored"},
         "metrics": {"vinyl_hours_since_install": 0, "stylus_hours_total": 0, "remaining_hours": 500,
                     "wear_percent": 0, "state": "healthy"},
         "mounts": []},
        {"profile": {"id": 1, "catalog_id": 9, "brand": "Ortofon", "model": "2M Blue", "stylus_profile": "Nude Elliptical",
                     "lifetime_hours": 800, "initial_used_hours": 0, "installed_at": "2025-01-01T10:00:00Z",
                     "is_custom": false, "state": "retired", "retired_at": "2026-11-01T10:00:00Z"},
         "metrics": {"vinyl_hours_since_install": 812, "stylus_hours_total": 812, "remaining_hours": 0,
                     "wear_percent": 100, "state": "overdue"},
         "mounts": [{"id": 1, "mounted_at": "2025-01-01T10:00:00Z", "unmounted_at": "2026-11-01T10:00:00Z", "vinyl_hours": 812}]}
      ],
      "unattributed": {"vinyl_hours": 3.5, "gaps": [
        {"from": "2026-11-10T18:00:00Z", "to": "2026-11-20T09:00:00Z", "vinyl_hours": 2.5},
        {"from": "2026-12-10T08:00:00Z", "vinyl_hours": 1}
      ]}
    }
    """

    private func decode<T: Decodable>(_ json: String, as type: T.Type = StylusInventory.self) throws -> T {
        try APIClient.decoder.decode(T.self, from: Data(json.utf8))
    }

    private func encode<T: Encodable>(_ value: T) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: APIClient.encoder.encode(value)) as? [String: Any])
    }

    // MARK: Decoding

    func testInventorySplitsTheMountedStylusFromTheOthers() throws {
        let inv = try decode(inventoryJSON)
        XCTAssertEqual(inv.mounted?.id, 3)
        XCTAssertEqual(inv.others.map(\.id), [4, 1])
        XCTAssertEqual(inv.others.map(\.profile.lifecycle), [.stored, .retired])
        XCTAssertEqual(inv.mounted?.mounts.first?.unmountedAt, nil, "the open period is still on")
        XCTAssertEqual(inv.mounted?.mounts.last?.unmountedAt, "2026-11-10T18:00:00Z")
    }

    /// The catalog writes a swap's instant to the nanosecond: it decodes, and
    /// reads as a date for the screen and the period editor.
    func testFractionalSecondsTimestampDecodes() throws {
        let start = try XCTUnwrap(decode(inventoryJSON).mounted?.mounts.first?.mountedAt)
        XCTAssertEqual(start, "2026-11-20T09:00:13.412345678Z")
        let date = try XCTUnwrap(Format.date(start))
        XCTAssertEqual(date.timeIntervalSince1970, Format.date("2026-11-20T09:00:13Z")!.timeIntervalSince1970 + 0.412, accuracy: 0.001)
    }

    /// The footer's "on the turntable since": the start of the open period.
    func testMountedSinceIsTheOpenPeriodsStart() throws {
        let inv = try decode(inventoryJSON)
        XCTAssertEqual(inv.mounted?.mountedSince, "2026-11-20T09:00:13.412345678Z")
        XCTAssertNil(inv.entry(4)?.mountedSince, "a stored stylus is not on")
    }

    /// A period edited: the moment left as it was goes back exactly as the
    /// catalog sent it (seconds kept), only the changed one is re-encoded.
    func testEditSendsAnUnchangedMomentBackExactly() throws {
        let open = try XCTUnwrap(decode(inventoryJSON).mounted?.mounts.first)
        let moved = Date(timeIntervalSince1970: 1_764_000_000)
        let keptStart = try encode(StylusPeriodRequest(editing: open, from: Format.date(open.mountedAt)!, to: nil))
        XCTAssertEqual(keptStart["mounted_at"] as? String, "2026-11-20T09:00:13.412345678Z")
        XCTAssertNil(keptStart["unmounted_at"], "still on")

        let closed = try XCTUnwrap(decode(inventoryJSON).mounted?.mounts.last)
        let movedEnd = try encode(StylusPeriodRequest(editing: closed, from: Format.date(closed.mountedAt)!, to: moved))
        XCTAssertEqual(movedEnd["mounted_at"] as? String, "2026-11-01T10:00:00Z")
        XCTAssertEqual(movedEnd["unmounted_at"] as? String, "2025-11-24T16:00:00Z")
    }

    func testUnattributedGapsKeepTheirEnds() throws {
        let inv = try decode(inventoryJSON)
        XCTAssertEqual(inv.unattributed.vinylHours, 3.5)
        XCTAssertEqual(inv.unattributed.gaps.map(\.to), ["2026-11-20T09:00:00Z", nil])
    }

    /// A stylus with vinyl hours is retired, never deleted.
    func testOnlyAStylusWithoutVinylCanBeDeleted() throws {
        let inv = try decode(inventoryJSON)
        XCTAssertEqual(inv.styli.filter(\.canDelete).map(\.id), [4])
    }

    /// A row of the other styli: its state and hours; a worn-out one, its hours alone.
    func testUsageLineNamesStateAndHours() throws {
        let inv = try decode(inventoryJSON)
        XCTAssertEqual(inv.entry(4)?.usageLine, "Stored · 0 h of 500 h")
        XCTAssertEqual(inv.entry(1)?.usageLine, "Worn out · 812 h")
        XCTAssertEqual(inv.entry(1)?.periodsLabel, "1 period")
        XCTAssertEqual(inv.mounted?.periodsLabel, "2 periods")
    }

    /// The gap picker offers every stylus, worn-out ones too (a gap may predate
    /// it); two of the same model read apart by their hours.
    func testPickerOffersEveryStylusWithItsHours() throws {
        let inv = try decode(inventoryJSON)
        XCTAssertEqual(inv.styli.map(\.pickerLabel), [
            "Ortofon 2M Blue (120.4 h)",
            "Denon DL-103 (0 h)",
            "Ortofon 2M Blue (812 h, worn out)",
        ])
    }

    // MARK: Confirmations

    /// A swap names both styli and what happens to their hours, and its
    /// button says the action; the result after it is worded from the answer.
    func testSwapConfirmationNamesBothStyliAndTheirHours() throws {
        let inv = try decode(inventoryJSON)
        let a = try XCTUnwrap(inv.mounted), b = try XCTUnwrap(inv.entry(4))
        let swap = StylusChange.putOn(.existing(b), replacing: a)
        XCTAssertEqual(swap.confirmation, StylusConfirmation(
            title: "Put the DL-103 on the turntable?",
            bullets: [
                "The 2M Blue comes off and is put away with its 120.4 h.",
                "Records you play from then on count for the DL-103 (now 0 h).",
            ],
            whenQuestion: "When did you swap them?",
            confirm: "Swap Stylus"
        ))
        let putOn = StylusChange.putOn(.existing(b), replacing: nil)
        XCTAssertEqual(putOn.confirmation, StylusConfirmation(
            title: "Put the DL-103 on the turntable?",
            bullets: ["Records you play from then on count for the DL-103 (now 0 h)."],
            whenQuestion: "When did you put it on?",
            confirm: "Put It on the Turntable"
        ))
        XCTAssertEqual(swap.doneMessage(after: inv), "The DL-103 is on. The 2M Blue was put away with its 120.4 h.")
        XCTAssertEqual(putOn.doneMessage(after: inv), "The DL-103 is on the turntable.")
    }

    func testTakeOffAndWearOutSayWhatHappens() throws {
        let a = try XCTUnwrap(decode(inventoryJSON).mounted)
        XCTAssertEqual(StylusChange.takeOff(a).confirmation.bullets, [
            "The 2M Blue comes off and is put away with its 120.4 h.",
            "Records you play from then on count for no stylus until you put one on.",
        ])
        let wearOut = StylusChange.wearOut(a).confirmation
        XCTAssertEqual(wearOut.title, "Mark the 2M Blue as worn out?")
        XCTAssertEqual(wearOut.confirm, "Mark as Worn Out")
        XCTAssertEqual(wearOut.whenQuestion, "When did it wear out?")
        XCTAssertTrue(wearOut.destructive)
        let inv = try decode(inventoryJSON)
        let bringBack = StylusChange.bringBack(try XCTUnwrap(inv.entry(1)))
        XCTAssertEqual(bringBack.confirmation.bullets, ["It is put away again with its 812 h, ready to put on."])
        XCTAssertEqual(bringBack.doneMessage(after: inv), "The 2M Blue is back with your styli.")
    }

    /// "Retire" is "Mark as worn out" and "Retired" is "Worn out" everywhere
    /// the owner reads it; the wire value stays `retired`.
    func testRetireWordingIsGone() throws {
        let inv = try decode(inventoryJSON)
        XCTAssertEqual(StylusLifecycle.retired.title, "Worn out")
        let changes: [StylusChange] = [
            .putOn(.existing(inv.entry(4)!), replacing: inv.mounted), .takeOff(inv.mounted!), .wearOut(inv.mounted!),
            .bringBack(inv.entry(1)!), .record(inv.unattributed.gaps[0], to: inv.entry(4)!), .delete(inv.entry(4)!),
        ]
        for change in changes {
            let c = change.confirmation
            let text = ([c.title, c.confirm, c.whenQuestion ?? ""] + c.bullets + [change.doneMessage(after: inv) ?? ""]).joined(separator: " ")
            XCTAssertFalse(text.localizedCaseInsensitiveContains("retire"), text)
        }
        XCTAssertNil(StylusChange.delete(inv.entry(4)!).doneMessage(after: inv), "a delete has no Undo")
    }

    /// Recording a gap names the stylus and the hours.
    func testRecordConfirmationNamesTheStylusAndTheHours() throws {
        let inv = try decode(inventoryJSON)
        let record = StylusChange.record(inv.unattributed.gaps[0], to: inv.entry(4)!)
        XCTAssertEqual(record.confirmation.title, "Count 2.5 h for the DL-103?")
        XCTAssertEqual(record.confirmation.bullets.count, 1, "a closed gap puts nothing on the turntable")
        XCTAssertEqual(StylusChange.record(inv.unattributed.gaps[1], to: inv.entry(4)!).confirmation.bullets.count, 2)
    }

    /// The confirmations and results the three clients share, word for word.
    func testSharedConfirmationsAndResults() throws {
        let inv = try decode(inventoryJSON)
        let mounted = try XCTUnwrap(inv.mounted), stored = try XCTUnwrap(inv.entry(4)), retired = try XCTUnwrap(inv.entry(1))
        XCTAssertEqual(StylusChange.wearOut(mounted).confirmation.bullets, [
            "The 2M Blue comes off the turntable with its 120.4 h.",
            "It stops counting and leaves the list of styli you can put on. You can bring it back later.",
            "Records you play from then on count for no stylus until you put one on.",
        ])
        XCTAssertEqual(StylusChange.wearOut(stored).confirmation.bullets, [
            "The DL-103 keeps its 0 h.",
            "It stops counting and leaves the list of styli you can put on. You can bring it back later.",
        ])
        XCTAssertEqual(StylusChange.wearOut(stored).doneMessage(after: inv), "The DL-103 is marked as worn out.")
        XCTAssertEqual(StylusChange.bringBack(retired).confirmation.title, "Bring the 2M Blue back?")
        XCTAssertEqual(StylusChange.delete(stored).confirmation.bullets,
                       ["It never played a record, so no history is lost. This cannot be undone."])

        let closed = inv.unattributed.gaps[0], open = inv.unattributed.gaps[1]
        XCTAssertEqual(StylusChange.record(closed, to: stored).confirmation.bullets,
                       ["The 2.5 h played \(closed.span) count for the DL-103 (now 0 h)."])
        XCTAssertEqual(StylusChange.record(open, to: stored).confirmation.bullets, [
            "The DL-103 goes on the turntable from \(Format.absolute(open.from)): the 1 h played since count for it (now 0 h).",
            "Records you play from now on count for it too.",
        ])
        XCTAssertEqual(StylusChange.record(closed, to: stored).confirmation.confirm, "Record It")
        XCTAssertEqual(StylusChange.record(closed, to: stored).doneMessage(after: inv), "2.5 h now count for the DL-103.")

        let period = try XCTUnwrap(mounted.mounts.first)
        let remove = StylusChange.removePeriod(period, of: mounted)
        XCTAssertEqual(remove.confirmation.title, "Remove this period?")
        XCTAssertEqual(remove.confirmation.bullets,
                       ["The \(Format.hours(period.vinylHours)) heard in it stop counting for the 2M Blue and count for no stylus."])
        XCTAssertEqual(remove.confirmation.confirm, "Remove")
        XCTAssertEqual(remove.doneMessage(after: inv),
                       "The period was removed from the 2M Blue's history. Its records count for no stylus.")
        XCTAssertEqual(StylusChange.periodAdded(to: mounted), "A period was added to the 2M Blue's history.")
        XCTAssertEqual(StylusChange.periodSaved(of: mounted), "The 2M Blue's period was saved.")
    }

    /// A new stylus put on is confirmed like one of the styli: named by its
    /// model, with the hours it comes with.
    func testNewStylusPutOnIsConfirmedLikeAStoredOne() throws {
        let inv = try decode(inventoryJSON)
        let new = StylusNewStylus(request: StylusSaveRequest(model: "VM540ML"), sentenceName: "VM540ML", hours: 0)
        let swap = StylusChange.putOn(.new(new), replacing: inv.mounted)
        XCTAssertEqual(swap.confirmation.bullets, [
            "The 2M Blue comes off and is put away with its 120.4 h.",
            "Records you play from then on count for the VM540ML (now 0 h).",
        ])
        XCTAssertEqual(swap.confirmation.whenQuestion, "When did you swap them?")
        XCTAssertEqual(StylusChange.added(new), "The VM540ML was added to your styli.")
    }

    /// The big stats and the Hi-Fi card keep whole hours; the lines keep a tenth.
    func testHoursWholeOrToATenth() {
        XCTAssertEqual(Format.hours(312.4, fractionDigits: 0), "312 h")
        XCTAssertEqual(Format.hours(312.4), "312.4 h")
    }

    /// A lifecycle a newer catalog adds reads as stored: off the turntable.
    func testUnknownLifecycleReadsAsStored() throws {
        let json = inventoryJSON.replacingOccurrences(of: "\"state\": \"stored\"", with: "\"state\": \"on_loan\"")
        XCTAssertEqual(try decode(json).entry(4)?.profile.lifecycle, .stored)
    }

    /// A board a release behind the inventory sends no `state`: its one
    /// stylus is the mounted one.
    func testStylusStateFromAnOlderBoardIsMounted() throws {
        let state = try decode("""
        {"active": true,
         "profile": {"id": 1, "catalog_id": 9, "brand": "Ortofon", "model": "2M Blue", "stylus_profile": "Nude Elliptical",
                     "lifetime_hours": 800, "initial_used_hours": 0, "installed_at": "2026-05-01T10:00:00Z", "is_custom": false},
         "metrics": {"vinyl_hours_since_install": 312.4, "stylus_hours_total": 312.4, "remaining_hours": 487.6,
                     "wear_percent": 39.05, "state": "healthy"}}
        """, as: StylusState.self)
        XCTAssertEqual(state.mountedEntry?.profile.lifecycle, .mounted)
        XCTAssertNil(state.mountedEntry?.profile.retiredAt)
        XCTAssertEqual(state.mountedEntry?.mountedSince, "2026-05-01T10:00:00Z", "on since it was installed")
    }

    /// `active` false with no profile: none on the turntable, nothing to show as mounted.
    func testInactiveStylusStateHasNoMountedEntry() throws {
        let state = try decode("""
        {"active": false, "metrics": {"vinyl_hours_since_install": 0, "stylus_hours_total": 0, "remaining_hours": 0,
                                      "wear_percent": 0, "state": "healthy"}}
        """, as: StylusState.self)
        XCTAssertNil(state.mountedEntry)
    }

    // MARK: Loading

    private let noStylusOn = """
    {"active": false, "metrics": {"vinyl_hours_since_install": 0, "stylus_hours_total": 0, "remaining_hours": 0,
                                  "wear_percent": 0, "state": "healthy"}}
    """

    /// The stylus screen's model after its first load against the stub: no
    /// stylus on the turntable, and the inventory answering `inventory`
    /// (nil: no answer at all, as a board that timed out).
    /// `then` runs on the loaded model while the stub still answers; other
    /// paths answer from `StubProtocol.answers` set before the call.
    @MainActor
    @discardableResult
    private func loadedModel(
        inventory: (status: Int, body: String)?,
        messages: MessageCenter? = nil,
        then: (StylusModel) async throws -> Void = { _ in }
    ) async throws -> StylusModel {
        StubProtocol.reset()
        StubProtocol.answers = [
            "/catalog/stylus": (200, [:], Data(noStylusOn.utf8)),
            "/catalog/stylus/catalog": (200, [:], Data(#"{"items": []}"#.utf8)),
        ]
        if let inventory {
            StubProtocol.answers["/catalog/styli"] = (inventory.status, [:], Data(inventory.body.utf8))
        }
        return try await StubProtocol.withSettings { settings in
            let model = StylusModel()
            model.configure(settings, messages: messages ?? MessageCenter())
            // A GET with no answer is tried three times over 1.5 s (APIClient.execute).
            for _ in 0..<500 where model.phase == .loading {
                try await Task.sleep(for: .milliseconds(10))
            }
            try await then(model)
            return model
        }
    }

    // MARK: Undo

    private let undoJSON = #"{"before": {"styli": [{"id": 3}], "mounts": [{"id": 7, "stylus_id": 3, "mounted_at": "2026-11-20T09:00:13.412345678Z"}]}, "after": "v2"}"#

    /// A write's answer: the inventory with its undo beside it.
    private var writeAnswer: String { "{\"undo\": \(undoJSON)," + inventoryJSON.drop { $0 != "{" }.dropFirst() }

    /// Taking the stylus off, then Undo from its bar.
    @MainActor
    private func takeOffThenUndo(undoAnswer: (status: Int, body: String)) async throws -> (StylusModel, MessageCenter) {
        let messages = MessageCenter()
        let model = try await loadedModel(inventory: (200, inventoryJSON), messages: messages) { model in
            StubProtocol.answers["/catalog/styli/3/unmount"] = (200, [:], Data(self.writeAnswer.utf8))
            StubProtocol.answers["/catalog/styli/undo"] = (undoAnswer.status, [:], Data(undoAnswer.body.utf8))
            let performed = await model.perform(.takeOff(try XCTUnwrap(model.mounted)))
            XCTAssertTrue(performed)
            let bar = try XCTUnwrap(messages.current)
            XCTAssertEqual(bar.text, "The 2M Blue was put away with its 120.4 h.")
            let undo = try XCTUnwrap(bar.action)
            XCTAssertEqual(undo.title, "Undo")
            await undo.run()
        }
        return (model, messages)
    }

    /// Undo sends the undo object back exactly as the write answered it, and
    /// shows the inventory the catalog answers with.
    @MainActor
    func testUndoSendsTheObjectBackAndShowsTheAnswer() async throws {
        let restored = inventoryJSON.replacingOccurrences(of: "\"vinyl_hours\": 3.5", with: "\"vinyl_hours\": 9.5")
        let (model, messages) = try await takeOffThenUndo(undoAnswer: (200, restored))
        let sent = try XCTUnwrap(StubProtocol.requests.last)
        XCTAssertEqual(sent.method, "POST")
        XCTAssertEqual(sent.path, "/catalog/styli/undo")
        let body = try JSONSerialization.jsonObject(with: try XCTUnwrap(sent.body)) as? NSDictionary
        let expected = try JSONSerialization.jsonObject(with: Data(undoJSON.utf8)) as? NSDictionary
        XCTAssertEqual(body, expected)
        XCTAssertEqual(model.inventory?.unattributed.vinylHours, 9.5)
        XCTAssertEqual(messages.current?.text, "Undone.")
        XCTAssertNil(messages.current?.action)
    }

    /// An undo the catalog refuses tells its reason, with no Retry: the same
    /// undo would be refused again.
    @MainActor
    func testRefusedUndoShowsTheReason() async throws {
        let (_, messages) = try await takeOffThenUndo(
            undoAnswer: (400, #"{"error": "the styli changed since; nothing was undone"}"#)
        )
        let text = try XCTUnwrap(messages.current?.text)
        XCTAssertTrue(text.contains("the styli changed since; nothing was undone"), text)
        XCTAssertEqual(messages.current?.isError, true)
        XCTAssertNil(messages.current?.action, "offered \(messages.current?.action?.title ?? "")")
    }

    /// A new stylus put on "Earlier…" registers mounted, at that moment, and
    /// tells the swap with Undo.
    @MainActor
    func testNewStylusPutOnEarlierSendsAt() async throws {
        let messages = MessageCenter()
        try await loadedModel(inventory: (200, inventoryJSON), messages: messages) { model in
            StubProtocol.answers["/catalog/styli"] = (200, [:], Data(self.writeAnswer.utf8))
            let new = model.newStylus(StylusSaveRequest(brand: "Audio-Technica", model: "VM540ML", lifetimeHours: 1000))
            let at = Date(timeIntervalSince1970: 1_764_000_000)
            let performed = await model.perform(.putOn(.new(new), replacing: model.mounted), at: at)
            XCTAssertTrue(performed)
            let sent = try XCTUnwrap(StubProtocol.requests.last)
            XCTAssertEqual(sent.method, "POST")
            XCTAssertEqual(sent.path, "/catalog/styli")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(sent.body)) as? [String: Any])
            XCTAssertEqual(body["mount"] as? Bool, true)
            XCTAssertEqual(body["at"] as? String, "2025-11-24T16:00:00Z")
            XCTAssertEqual(body["model"] as? String, "VM540ML")
            XCTAssertEqual(messages.current?.text, "The VM540ML is on. The 2M Blue was put away with its 120.4 h.")
            XCTAssertEqual(messages.current?.action?.title, "Undo")
        }
    }

    /// A model edit answers no undo: nothing is told, no Undo offered.
    @MainActor
    func testWriteWithoutUndoShowsNoBar() async throws {
        let messages = MessageCenter()
        try await loadedModel(inventory: (200, inventoryJSON), messages: messages) { model in
            StubProtocol.answers["/catalog/styli/4"] = (200, [:], Data(self.inventoryJSON.utf8))
            let saved = await model.update(id: 4, StylusSaveRequest(model: "DL-103R"))
            XCTAssertTrue(saved)
            XCTAssertNil(messages.current)
        }
    }

    /// A board with styli stored but none on, whose inventory doesn't answer,
    /// must not read as a board without an inventory: that showed the
    /// first-stylus form, and its Save registered a duplicate stylus.
    @MainActor
    func testInventoryThatDoesNotAnswerIsAnErrorNotAnOlderBoard() async throws {
        let model = try await loadedModel(inventory: nil)
        guard case .error = model.phase else {
            return XCTFail("phase \(model.phase), first-stylus form shown: \(!model.hasAnyStylus)")
        }
    }

    /// Only a 404 means a board a release behind: the screen it can show, without the inventory.
    @MainActor
    func testInventory404IsAnOlderBoard() async throws {
        let model = try await loadedModel(inventory: (404, "404 page not found"))
        XCTAssertEqual(model.phase, .loaded)
        XCTAssertNil(model.inventory)
        XCTAssertFalse(model.hasAnyStylus)
    }

    // MARK: Encoding

    /// `POST /catalog/styli` takes the model fields flat, beside `mount`.
    func testRegisterRequestIsFlat() throws {
        let body = try encode(StylusRegisterRequest(stylus: StylusSaveRequest(catalogId: 9, isNew: true), mount: false))
        XCTAssertEqual(body["catalog_id"] as? Int, 9)
        XCTAssertEqual(body["is_new"] as? Bool, true)
        XCTAssertEqual(body["mount"] as? Bool, false)
        XCTAssertNil(body["brand"])
    }

    func testPeriodRequestSendsRFC3339UTC() throws {
        let from = Date(timeIntervalSince1970: 1_764_000_000)
        let body = try encode(StylusPeriodRequest(from: from, to: nil))
        XCTAssertEqual(body["mounted_at"] as? String, "2025-11-24T16:00:00Z")
        XCTAssertNil(body["unmounted_at"], "no end: still on")
    }

    /// "Now" sends no `at`; the catalog takes the moment itself.
    func testNowSendsNoAt() throws {
        XCTAssertTrue(try encode(StylusAtRequest(at: nil)).isEmpty)
    }
}
