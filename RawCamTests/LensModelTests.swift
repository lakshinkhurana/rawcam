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

    func testLensDescriptorApertureFormatting() {
        let wideDesc = LensDescriptor(option: .wide, deviceKind: .wide, physicalAperture: 1.78)
        XCTAssertEqual(wideDesc.formattedAperture, "ƒ/1.8")

        let uwDesc = LensDescriptor(option: .ultraWide, deviceKind: .ultraWide, physicalAperture: 2.2)
        XCTAssertEqual(uwDesc.formattedAperture, "ƒ/2.2")

        let teleDesc = LensDescriptor(option: .telephoto(factor: 3), deviceKind: .telephoto, physicalAperture: 2.8)
        XCTAssertEqual(teleDesc.formattedAperture, "ƒ/2.8")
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

    func testLensDescriptorEquality() {
        let desc1 = LensDescriptor(option: .wide, deviceKind: .wide, physicalAperture: 1.8)
        let desc2 = LensDescriptor(option: .wide, deviceKind: .wide, physicalAperture: 1.8)
        let desc3 = LensDescriptor(option: .wide, deviceKind: .wide, physicalAperture: 1.78)

        XCTAssertEqual(desc1, desc2)
        XCTAssertNotEqual(desc1, desc3)
    }
}
