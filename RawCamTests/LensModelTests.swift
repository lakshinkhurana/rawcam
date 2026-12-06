import XCTest
@testable import RawCamCore

final class LensModelTests: XCTestCase {

    func testLensOptionDisplayNames() {
        XCTAssertEqual(LensOption.ultraWide.displayName, ".5")
        XCTAssertEqual(LensOption.wide.displayName, "1x")
        XCTAssertEqual(LensOption.sensorCrop.displayName, "2x")
        XCTAssertEqual(LensOption.telephoto(factor: 3).displayName, "3x")
        XCTAssertEqual(LensOption.telephoto(factor: 5).displayName, "5x")
    }

    func testLensOptionIdentifiable() {
        XCTAssertEqual(LensOption.ultraWide.id, ".5")
        XCTAssertEqual(LensOption.wide.id, "1x")
        XCTAssertEqual(LensOption.sensorCrop.id, "2x")
        XCTAssertEqual(LensOption.telephoto(factor: 3).id, "3x")
    }

    func testLensOptionZoomFactors() {
        XCTAssertEqual(LensOption.ultraWide.zoomFactor, 1.0)
        XCTAssertEqual(LensOption.wide.zoomFactor, 1.0)
        XCTAssertEqual(LensOption.sensorCrop.zoomFactor, 2.0)
        XCTAssertEqual(LensOption.telephoto(factor: 3).zoomFactor, 1.0)
        XCTAssertEqual(LensOption.telephoto(factor: 5).zoomFactor, 1.0)
    }

    func testLensOptionTargetDeviceKinds() {
        XCTAssertEqual(LensOption.ultraWide.targetDeviceKind, .ultraWide)
        XCTAssertEqual(LensOption.wide.targetDeviceKind, .wide)
        XCTAssertEqual(LensOption.sensorCrop.targetDeviceKind, .wide)
        XCTAssertEqual(LensOption.telephoto(factor: 3).targetDeviceKind, .telephoto)
    }

    func testLensOptionEqualityAndHashability() {
        let set: Set<LensOption> = [
            .ultraWide,
            .wide,
            .sensorCrop,
            .telephoto(factor: 3),
            .telephoto(factor: 5),
            .telephoto(factor: 3) // Duplicate should be deduplicated
        ]
        XCTAssertEqual(set.count, 5)
        XCTAssertTrue(set.contains(.telephoto(factor: 3)))
        XCTAssertTrue(set.contains(.telephoto(factor: 5)))
        XCTAssertFalse(set.contains(.telephoto(factor: 4)))
    }

    func testDeviceKindRawValuesAndCodable() throws {
        let kinds: [DeviceKind] = [.ultraWide, .wide, .telephoto]
        XCTAssertEqual(kinds.map(\.rawValue), ["ultraWide", "wide", "telephoto"])

        let data = try JSONEncoder().encode(kinds)
        let decoded = try JSONDecoder().decode([DeviceKind].self, from: data)
        XCTAssertEqual(decoded, kinds)
    }
}
