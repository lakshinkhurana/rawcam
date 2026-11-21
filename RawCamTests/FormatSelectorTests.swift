import XCTest
@testable import RawCamCore

final class FormatSelectorTests: XCTestCase {

    private func makeDescriptor(
        id: String,
        width: Int = 1920,
        height: Int = 1080,
        photoDimensions: [PixelDimensions] = [PixelDimensions(width: 4032, height: 3024)],
        minFPS: Double = 30.0,
        maxFPS: Double = 30.0,
        rawFormats: [UInt32] = [0x72617730],
        bayerRawFormats: [UInt32] = [0x72617730]
    ) -> FormatDescriptor {
        FormatDescriptor(
            id: id,
            dimensions: PixelDimensions(width: width, height: height),
            supportedMaxPhotoDimensions: photoDimensions,
            minFrameRate: minFPS,
            maxFrameRate: maxFPS,
            rawFormats: rawFormats,
            bayerRawFormats: bayerRawFormats
        )
    }

    func testSelectsFormatSupporting30fpsAndBayerRAWWithHighestPhotoDimensions() {
        let fmt12MP = makeDescriptor(
            id: "fmt12MP",
            photoDimensions: [PixelDimensions(width: 4032, height: 3024)],
            minFPS: 30.0,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )
        let fmt48MP = makeDescriptor(
            id: "fmt48MP",
            photoDimensions: [PixelDimensions(width: 8064, height: 6048)],
            minFPS: 30.0,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )
        let fmt24MP = makeDescriptor(
            id: "fmt24MP",
            photoDimensions: [PixelDimensions(width: 5712, height: 4284)],
            minFPS: 30.0,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )

        let decision = selectOptimalFormat(candidates: [fmt12MP, fmt48MP, fmt24MP])
        XCTAssertEqual(decision, .selected(fmt48MP))
    }

    func testSelectsFormatWithHighestPhotoDimensionWhenMultipleDimensionsPresent() {
        let fmtMulti1 = makeDescriptor(
            id: "fmtMulti1",
            photoDimensions: [
                PixelDimensions(width: 1920, height: 1080),
                PixelDimensions(width: 4032, height: 3024)
            ]
        )
        let fmtMulti2 = makeDescriptor(
            id: "fmtMulti2",
            photoDimensions: [
                PixelDimensions(width: 1920, height: 1080),
                PixelDimensions(width: 8064, height: 6048)
            ]
        )

        let decision = selectOptimalFormat(candidates: [fmtMulti1, fmtMulti2])
        XCTAssertEqual(decision, .selected(fmtMulti2))
    }

    func testIgnoresFormatsWithoutBayerRAWEvenWithHigherResolution() {
        let fmtBayer = makeDescriptor(
            id: "fmtBayer",
            photoDimensions: [PixelDimensions(width: 4032, height: 3024)],
            minFPS: 30.0,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )
        let fmtNoBayer = makeDescriptor(
            id: "fmtNoBayer",
            photoDimensions: [PixelDimensions(width: 8064, height: 6048)],
            minFPS: 30.0,
            maxFPS: 30.0,
            rawFormats: [0x62703134],
            bayerRawFormats: []
        )

        let decision = selectOptimalFormat(candidates: [fmtBayer, fmtNoBayer])
        XCTAssertEqual(decision, .selected(fmtBayer))
    }

    func testIgnoresFormatsNotSupporting30fps() {
        let fmt60Only = makeDescriptor(
            id: "fmt60Only",
            photoDimensions: [PixelDimensions(width: 8064, height: 6048)],
            minFPS: 60.0,
            maxFPS: 60.0,
            bayerRawFormats: [0x72617730]
        )
        let fmt30 = makeDescriptor(
            id: "fmt30",
            photoDimensions: [PixelDimensions(width: 4032, height: 3024)],
            minFPS: 30.0,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )

        let decision = selectOptimalFormat(candidates: [fmt60Only, fmt30])
        XCTAssertEqual(decision, .selected(fmt30))
    }

    func testReturnsUnsupportedWhenNoBayerFormatsAvailable() {
        let fmtNoBayer1 = makeDescriptor(
            id: "fmtNoBayer1",
            rawFormats: [0x62703134],
            bayerRawFormats: []
        )
        let fmtNoBayer2 = makeDescriptor(
            id: "fmtNoBayer2",
            rawFormats: [],
            bayerRawFormats: []
        )

        let decision = selectOptimalFormat(candidates: [fmtNoBayer1, fmtNoBayer2])
        XCTAssertEqual(decision, .unsupported(reason: "No Bayer RAW format supporting 30fps found"))
    }

    func testReturnsUnsupportedOnEmptyCandidates() {
        let decision = selectOptimalFormat(candidates: [])
        XCTAssertEqual(decision, .unsupported(reason: "No Bayer RAW format supporting 30fps found"))
    }

    func testFormatDescriptorPropertyHelpers() {
        let desc = makeDescriptor(
            id: "test",
            minFPS: 15.0,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )
        XCTAssertTrue(desc.hasBayerRAW)
        XCTAssertTrue(desc.supports30fps)

        let descNo30 = makeDescriptor(
            id: "testNo30",
            minFPS: 60.0,
            maxFPS: 60.0,
            bayerRawFormats: [0x72617730]
        )
        XCTAssertFalse(descNo30.supports30fps)
    }

    func testSupports30fpsBoundaries() {
        // Boundary check: maxFrameRate >= 29.9 && minFrameRate <= 30.01
        let validMin = makeDescriptor(id: "validMin", minFPS: 30.01, maxFPS: 30.0)
        XCTAssertTrue(validMin.supports30fps)

        let invalidMin = makeDescriptor(id: "invalidMin", minFPS: 30.02, maxFPS: 60.0)
        XCTAssertFalse(invalidMin.supports30fps)

        let validMax = makeDescriptor(id: "validMax", minFPS: 15.0, maxFPS: 29.90)
        XCTAssertTrue(validMax.supports30fps)

        let invalidMax = makeDescriptor(id: "invalidMax", minFPS: 15.0, maxFPS: 29.89)
        XCTAssertFalse(invalidMax.supports30fps)
    }

    func testPixelDimensionsEqualityAndHashability() {
        let dim1 = PixelDimensions(width: 4032, height: 3024)
        let dim2 = PixelDimensions(width: 4032, height: 3024)
        let dim3 = PixelDimensions(width: 3024, height: 4032)

        XCTAssertEqual(dim1, dim2)
        XCTAssertNotEqual(dim1, dim3)

        let set: Set<PixelDimensions> = [dim1, dim2, dim3]
        XCTAssertEqual(set.count, 2)
    }
}
