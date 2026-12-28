import XCTest
@testable import Groove

/// An amplifier added from scratch, as groove-rig receives it.
final class NewAmplifierTests: XCTestCase {
    private func request(_ maker: String, _ model: String, _ inputs: [String], taken: [String] = []) -> RigProfileCreateRequest? {
        RigProfileCreateRequest(maker: maker, model: model, inputMode: "direct", inputNames: inputs, takenIds: taken)
    }

    func testANewAmplifierCarriesItsInputsEachWithItsOwnId() throws {
        let made = try XCTUnwrap(request(" NAD ", "C 316", ["PHONO", " ", "Aux 1", "aux-1"], taken: ["nad_c_316"]))
        let sent = try JSONSerialization.jsonObject(with: APIClient.encoder.encode(made)) as? NSDictionary
        XCTAssertEqual(sent, [
            "id": "nad_c_316_2", "name": "NAD C 316", "origin": "custom",
            "config": [
                "maker": "NAD", "model": "C 316", "input_mode": "direct",
                "inputs": [
                    ["id": "phono", "label": "PHONO", "visible": true, "recognition_policy": "library"],
                    ["id": "aux_1", "label": "Aux 1", "visible": true, "recognition_policy": "library"],
                    ["id": "aux_1_2", "label": "aux-1", "visible": true, "recognition_policy": "library"],
                ],
            ],
        ] as NSDictionary)
    }

    func testAnAmplifierWithNoMakerModelOrInputIsNotSent() {
        XCTAssertNil(request("", "C 316", ["CD"]))
        XCTAssertNil(request("NAD", " ", ["CD"]))
        XCTAssertNil(request("NAD", "C 316", [" "]))
    }

    func testSlugsAreIdsUniqueAmongWhatExists() {
        XCTAssertEqual(uniqueSlug("Vinyl Session!", fallback: "panel") { _ in false }, "vinyl_session")
        XCTAssertEqual(uniqueSlug("★", fallback: "panel") { _ in false }, "panel")
        XCTAssertEqual(uniqueSlug("a", fallback: "x") { ["a", "a_2"].contains($0) }, "a_3")
    }
}
