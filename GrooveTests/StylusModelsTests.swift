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

    func testUsageLineNamesWearOrRetirement() throws {
        let inv = try decode(inventoryJSON)
        XCTAssertEqual(inv.entry(4)?.usageLine, "0 h of 500 h · 0% worn")
        let retired = try XCTUnwrap(inv.entry(1)?.usageLine)
        XCTAssertTrue(retired.hasPrefix("retired "), retired)
        XCTAssertTrue(retired.hasSuffix(" · 812 h of 800 h"), retired)
    }

    /// The gap picker offers every stylus, retired ones too (a gap may predate
    /// the retirement); two of the same model read apart by their hours.
    func testPickerOffersEveryStylusWithItsHours() throws {
        let inv = try decode(inventoryJSON)
        XCTAssertEqual(inv.styli.map(\.pickerLabel), [
            "Ortofon 2M Blue (120.4 h)",
            "Denon DL-103 (0 h)",
            "Ortofon 2M Blue (812 h, retired)",
        ])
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
    @MainActor
    private func loadedModel(inventory: (status: Int, body: String)?) async throws -> StylusModel {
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
            model.configure(settings, messages: MessageCenter())
            // A GET with no answer is tried three times over 1.5 s (APIClient.execute).
            for _ in 0..<500 where model.phase == .loading {
                try await Task.sleep(for: .milliseconds(10))
            }
            return model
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
