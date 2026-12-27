import XCTest
@testable import Groove

/// The styli as Home and Hi-Fi summarise them. The same cases as
/// `StylusGlanceTest` in groove-android.
final class StylusSummaryTests: XCTestCase {
    private func entry(_ id: Int, _ model: String, on turntable: String? = nil) -> String {
        let named = turntable.map { "\"turntable_id\": \"\($0)\"," } ?? ""
        let mounts = turntable == nil ? "" : "{\"id\": \(id), \(named) \"mounted_at\": \"2026-12-01T10:00:00Z\", \"vinyl_hours\": 1}"
        return """
        {"profile": {"id": \(id), "brand": "Brand", "model": "\(model)", "stylus_profile": "Conical", "lifetime_hours": 500,
                     "initial_used_hours": 0, "installed_at": "2026-12-01T10:00:00Z", "is_custom": true,
                     "state": "\(turntable == nil ? "stored" : "mounted")"},
         "metrics": {"vinyl_hours_since_install": 1, "stylus_hours_total": 1, "remaining_hours": 499,
                     "wear_percent": 14, "state": "healthy"},
         "mounts": [\(mounts)]}
        """
    }

    /// The summary of a board whose paths answer `answers`; any other path is not there.
    @MainActor
    private func summary(_ answers: [String: (Int, String)]) async throws -> StylusSummary {
        StubProtocol.reset()
        StubProtocol.answers = ["/catalog/styli", "/catalog/stylus", "/rig/equipment"].reduce(into: [:]) {
            let (status, body) = answers[$1] ?? (404, "{}")
            $0[$1] = (status, [:], Data(body.utf8))
        }
        return try await StubProtocol.withSettings { try await CatalogService(settings: $0).stylusSummary() }
    }

    private func styli(_ entries: String...) -> (Int, String) {
        (200, "{\"styli\": [\(entries.joined(separator: ","))], \"unattributed\": {\"vinyl_hours\": 0, \"gaps\": []}}")
    }

    private let rig = (200, """
    {"items": [{"id": "rega", "label": "Rega Planar 2", "role": "physical_media", "physical_format": "vinyl", "has_remote": false},
               {"id": "sl3", "label": "Technics SL-3", "role": "physical_media", "physical_format": "vinyl", "has_remote": false}]}
    """)

    func testEveryStylusOnATurntableIsShownWithItsTurntable() async throws {
        let two = styli(entry(1, "2M Bronze", on: "rega"), entry(2, "P24", on: "sl3"), entry(3, "Spare"))
        let shown = try await summary(["/catalog/styli": two, "/rig/equipment": rig])
        XCTAssertEqual(shown.mounted.map(\.id), [1, 2])
        XCTAssertEqual(shown.mounted.map(shown.turntableLine), ["On the Rega Planar 2", "On the Technics SL-3"])
        XCTAssertEqual(shown.homeLine(shown.mounted[1]), "On the Technics SL-3 · 86% life left")
        XCTAssertFalse(shown.noneOn)
        let silentRig = try await summary(["/catalog/styli": two])
        XCTAssertEqual(silentRig.mounted.map(silentRig.turntableLine), ["On the turntable", "On the turntable"])
    }

    func testTheOnlyStylusOnNamesNoTurntable() async throws {
        let shown = try await summary(["/catalog/styli": styli(entry(1, "2M Bronze", on: "rega"), entry(3, "Spare"))])
        XCTAssertNil(shown.turntableLine(shown.mounted[0]))
        XCTAssertEqual(shown.homeLine(shown.mounted[0]), "86% life left")
    }

    func testWithNoneOnTheInventorySaysWhetherAnyIsRegistered() async throws {
        let stored = try await summary(["/catalog/styli": styli(entry(3, "Spare"))])
        XCTAssertTrue(stored.noneOn)
        let empty = try await summary(["/catalog/styli": styli()])
        XCTAssertFalse(empty.noneOn)
    }

    /// A board a release behind has no inventory: its one stylus is the one on.
    func testBoardWithoutTheInventoryShowsItsStylus() async throws {
        let shown = try await summary(["/catalog/stylus": (200, "{\"active\": true, " + entry(1, "2M Bronze", on: "rega").dropFirst())])
        XCTAssertEqual(shown.mounted.map(\.id), [1])
    }

    /// Any other failure throws, so Home and Hi-Fi keep what they showed.
    func testAFailedReadIsNotAnEmptyInventory() async throws {
        do {
            _ = try await summary(["/catalog/styli": (500, "{}"), "/catalog/stylus": (200, "{}")])
            XCTFail("expected an error")
        } catch {}
    }
}
