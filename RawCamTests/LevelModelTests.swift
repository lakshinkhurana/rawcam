import XCTest
@testable import RawCamCore

final class LevelModelTests: XCTestCase {
    func testUprightAndBothSidewaysCardinalsAreLevel() throws {
        let poses: [(Double, Double)] = [(0, -1), (1, 0), (-1, 0)]

        for (x, y) in poses {
            let model = try XCTUnwrap(LevelModel(x: x, y: y, z: 0))
            XCTAssertTrue(model.isLevel)
            XCTAssertFalse(model.isFlat)
            XCTAssertEqual(model.rollErrorDegrees, 0, accuracy: 1e-10)
            XCTAssertEqual(model.pitchDegrees, 0, accuracy: 1e-10)
        }

        XCTAssertEqual(LevelModel(x: 0, y: -1, z: 0)?.horizonDegrees ?? .nan, 0, accuracy: 1e-10)
        XCTAssertEqual(LevelModel(x: 1, y: 0, z: 0)?.horizonDegrees ?? .nan, -90, accuracy: 1e-10)
        XCTAssertEqual(LevelModel(x: -1, y: 0, z: 0)?.horizonDegrees ?? .nan, 90, accuracy: 1e-10)
    }

    func testSmallTiltReportsSignedResidualAndPitch() throws {
        let roll = 1.25 * .pi / 180
        let pitch = 8.0 * .pi / 180
        let model = try XCTUnwrap(LevelModel(
            x: cos(pitch) * sin(roll),
            y: -cos(pitch) * cos(roll),
            z: sin(pitch)
        ))

        XCTAssertTrue(model.isLevel)
        XCTAssertFalse(model.isFlat)
        XCTAssertEqual(model.rollErrorDegrees, -1.25, accuracy: 1e-8)
        XCTAssertEqual(model.pitchDegrees, 8, accuracy: 1e-8)
    }

    func testHorizonIsPerpendicularToGravityNearBothLandscapePoses() throws {
        for rollDegrees in [88.0, 92.0, -88.0, -92.0] {
            let roll = rollDegrees * .pi / 180
            let model = try XCTUnwrap(LevelModel(x: sin(roll), y: -cos(roll), z: 0))
            let horizon = model.horizonDegrees * .pi / 180
            let dot = cos(horizon) * model.x + sin(horizon) * (-model.y)
            XCTAssertEqual(dot, 0, accuracy: 1e-10, "roll: \(rollDegrees)°")
        }
    }

    func testNearFlatUsesCrosshairLevelJudgment() throws {
        let model = try XCTUnwrap(LevelModel(x: 0.03, y: 0.02, z: 1))

        XCTAssertTrue(model.isFlat)
        XCTAssertTrue(model.isLevel)
        XCTAssertEqual(hypot(model.x, model.y), hypot(0.03, 0.02) / hypot(hypot(0.03, 0.02), 1), accuracy: 1e-10)
    }

    func testZeroOrNonFiniteGravityIsRejected() {
        XCTAssertNil(LevelModel(x: 0, y: 0, z: 0))
        XCTAssertNil(LevelModel(x: .nan, y: 0, z: 1))
        XCTAssertNil(LevelModel(x: 0, y: .infinity, z: 1))
        XCTAssertNil(LevelModel(x: 0, y: 1, z: -.infinity))
    }
}
