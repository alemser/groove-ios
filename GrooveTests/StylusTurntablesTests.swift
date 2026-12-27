import XCTest
@testable import Groove

/// Which stylus is on which turntable, and what the screens say about it.
/// The same cases as `StylusTurntablesTest` in groove-android.
final class StylusTurntablesTests: XCTestCase {
    private func equipment(_ rows: [(id: String, label: String, format: String, inputs: [String])]) throws -> [RigEquipmentItem] {
        let items = rows.map { ["id": $0.id, "label": $0.label, "role": "physical_media", "physical_format": $0.format,
                                "has_remote": false, "input_ids": $0.inputs] as [String: Any] }
        return try APIClient.decoder.decode([RigEquipmentItem].self, from: JSONSerialization.data(withJSONObject: items))
    }

    private func rig() throws -> [RigEquipmentItem] {
        try equipment([("rega", "Rega Planar 2", "vinyl", ["aux1"]), ("sl3", "Technics SL-3", "vinyl", []), ("cd", "CD player", "cd", ["cd"])])
    }

    /// A stylus on `turntable` (nil: on one the owner has not named).
    private func mounted(_ id: Int, _ model: String, on turntable: String?, wear: Double = 1) throws -> StylusEntry {
        let named = turntable.map { "\"turntable_id\": \"\($0)\"," } ?? ""
        return try APIClient.decoder.decode(StylusEntry.self, from: Data("""
        {"profile": {"id": \(id), "brand": "Brand", "model": "\(model)", "stylus_profile": "Conical", "lifetime_hours": 500,
                     "initial_used_hours": 0, "installed_at": "2026-12-01T10:00:00Z", "is_custom": true, "state": "mounted"},
         "metrics": {"vinyl_hours_since_install": 12, "stylus_hours_total": 12, "remaining_hours": 488,
                     "wear_percent": \(wear), "state": "healthy"},
         "mounts": [{"id": \(id), \(named) "mounted_at": "2026-12-01T10:00:00Z", "vinyl_hours": 12}]}
        """.utf8))
    }

    /// One turntable, or none set up: every sentence stays as it was before there were names.
    func testOneTurntableIsNotNamedInSentences() throws {
        let one = StylusTurntables(equipment: try equipment([("rega", "Rega Planar 2", "vinyl", [])]), mounted: [])
        XCTAssertFalse(one.several)
        XCTAssertEqual(one.place("rega"), StylusPlace(turntableId: "rega"))
        XCTAssertEqual(one.place("rega").recordsFromThen, "Records you play from then on")
        XCTAssertNil(one.inputHint("rega"), "nothing to tell it apart from")

        let none = StylusTurntables(equipment: [], mounted: [try mounted(1, "2M Bronze", on: nil)])
        XCTAssertNil(none.unplaced)
        XCTAssertEqual(none.cards.map(\.id), ["stylus-1"])
        XCTAssertEqual(none.heading(nil), "On the turntable")
        XCTAssertEqual(none.stylus(on: nil)?.id, 1)
    }

    /// Until the owner says which turntable the stylus is on, none reads as empty.
    func testStylusWithNoTurntableIsAskedForFirst() throws {
        let bronze = try mounted(1, "2M Bronze", on: nil)
        let tables = StylusTurntables(equipment: try rig(), mounted: [bronze])
        XCTAssertEqual(tables.all.map(\.label), ["Rega Planar 2", "Technics SL-3"])
        XCTAssertEqual(tables.unplaced?.id, 1)
        XCTAssertEqual(tables.cards.map(\.id), ["stylus-1"])

        let named = StylusTurntables(equipment: try rig(), mounted: [try mounted(1, "2M Bronze", on: "rega")])
        XCTAssertNil(named.unplaced)
        XCTAssertEqual(named.cards.map(\.id), ["stylus-1", "empty-sl3"])
        XCTAssertEqual(named.startId, "sl3")
        XCTAssertEqual(named.heading("rega"), "On the Rega Planar 2")
        XCTAssertTrue(try XCTUnwrap(named.inputHint("sl3")).hasPrefix("Oceano can't tell when the Technics SL-3 plays"))
        XCTAssertNil(named.inputHint("rega"), "wired")
    }

    func testRemovedTurntableKeepsItsStylus() throws {
        let tables = StylusTurntables(equipment: try rig(), mounted: [try mounted(1, "P24", on: "old")])
        XCTAssertEqual(tables.place("old").words, "the turntable you removed")
        XCTAssertEqual(tables.stylus(on: "old")?.id, 1)
    }

    /// With the hi-fi not answering, no turntable reads as one the owner removed.
    func testTurntablesWhileTheHiFiDoesNotAnswer() throws {
        let tables = StylusTurntables(equipment: nil, mounted: [try mounted(1, "2M Bronze", on: "rega")])
        XCTAssertEqual(tables.heading("rega"), "On the turntable")
        XCTAssertEqual(tables.place("rega"), StylusPlace(turntableId: "rega"))
        XCTAssertEqual(tables.cards.map(\.id), ["stylus-1"])
        XCTAssertEqual(tables.label("sl3"), "turntable")
    }

    /// Moving a stylus from one turntable to another names what happens on both.
    func testPuttingOnNamesTheTurntables() throws {
        let bronze = try mounted(1, "2M Bronze", on: "rega"), p24 = try mounted(2, "P24", on: "sl3")
        let tables = StylusTurntables(equipment: try rig(), mounted: [bronze, p24])
        let move = StylusChange.putOn(.existing(p24), replacing: tables.stylus(on: "rega"), on: tables.place("rega"),
                                      leaving: p24.turntableId.map(tables.place))
        XCTAssertEqual(move.confirmation.title, "Put the P24 on the Rega Planar 2?")
        XCTAssertEqual(move.confirmation.bullets, [
            "The 2M Bronze comes off and is put away with its 12 h.",
            "The P24 leaves the Technics SL-3, which has no stylus then.",
            "Records you play on the Rega Planar 2 from then on count for the P24 (now 12 h).",
        ])
        XCTAssertEqual(move.doneMessage(after: StylusInventory(styli: [bronze], unattributed: StylusUnattributed(vinylHours: 0, gaps: []))), "The P24 is on the Rega Planar 2. The 2M Bronze was put away with its 12 h.")
        let off = StylusChange.takeOff(p24, from: tables.place("sl3")).confirmation
        XCTAssertEqual(off.title, "Take the P24 off the Technics SL-3?")
        XCTAssertEqual(off.bullets.last, "Records you play on the Technics SL-3 from then on count for no stylus until you put one on.")
    }

    func testListeningSaysHowItFoundItsTurntable() throws {
        let tables = StylusTurntables(equipment: try rig(), mounted: [])
        func text(_ placement: StylusPlacement, _ id: String? = "rega", answered: Bool? = nil) -> String {
            tables.text(for: StylusListening(from: "a", to: "b", vinylHours: 1, turntableId: id, placement: placement, answered: answered))
        }
        XCTAssertEqual(text(.undecided, nil), "Which turntable was it?")
        XCTAssertEqual(text(.inferred), "Probably the Rega Planar 2, from the amplifier's input.")
        XCTAssertEqual(text(.certain), "Played on the Rega Planar 2.")
        XCTAssertEqual(text(.certain, nil), "There was one stylus on.")
        XCTAssertEqual(text(.noStylus), "Played on the Rega Planar 2, with no stylus on it.")
        XCTAssertEqual(text(.certain, answered: true), "You said it was the Rega Planar 2.")
    }

    /// Of several, the glance and the reminder are about the one to replace first.
    func testMountedIsTheMostWorn() throws {
        let inventory = StylusInventory(
            styli: [try mounted(1, "2M Bronze", on: "rega", wear: 20), try mounted(2, "P24", on: "sl3", wear: 80)],
            unattributed: StylusUnattributed(vinylHours: 0, gaps: [])
        )
        XCTAssertEqual(inventory.mounted?.id, 2)
        XCTAssertEqual(inventory.allMounted.map(\.id), [1, 2])
    }
}
