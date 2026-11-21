import XCTest
@testable import RawCamCore

final class FormatSelectorTests: XCTestCase {

    private func makeDescriptor(
        id: String,
        width: Int = 1920,
        height: Int = 1080,
        photoWidth: Int = 4032,
        photoHeight: Int = 3024,
        minFPS: Double = 30.0,
        maxFPS: Double = 30.0,
        rawFormats: [UInt32] = [0x72617730],
        bayerRawFormats: [UInt32] = [0x72617730]
    ) -> FormatDescriptor {
        FormatDescriptor(
            id: id,
            dimensions: PixelDimensions(width: width, height: height),
            supportedMaxPhotoDimensions: [PixelDimensions(width: photoWidth, height: photoHeight)],
            minFrameRate: minFPS,
            maxFrameRate: maxFPS,
            rawFormats: rawFormats,
            bayerRawFormats: bayerRawFormats
        )
    }

    func testSelectsFormatSupporting30fpsAndBayerRAWWithHighestPhotoDimensions() {
        let fmt12MP = makeDescriptor(
            id: "fmt12MP",
            photoWidth: 4032,
            photoHeight: 3024,
            minFPS: 30.0,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )
        let fmt48MP = makeDescriptor(
            id: "fmt48MP",
            photoWidth: 8064,
            photoHeight: 6048,
            minFPS: 30.0,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )
        let fmt24MP = makeDescriptor(
            id: "fmt24MP",
            photoWidth: 5712,
            photoHeight: 4284,
            minFPS: 30.0,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )

        let decision = selectOptimalFormat(candidates: [fmt12MP, fmt48MP, fmt24MP])
        XCTAssertEqual(decision, .selected(fmt48MP))
    }

    func testIgnoresFormatsWithoutBayerRAWEvenWithHigherResolution() {
        let fmtBayer = makeDescriptor(
            id: "fmtBayer",
            photoWidth: 4032,
            photoHeight: 3024,
            minFPS: 30.0,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )
        let fmtNoBayer = makeDescriptor(
            id: "fmtNoBayer",
            photoWidth: 8064,
            photoHeight: 6048,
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
            photoWidth: 8064,
            photoHeight: 6048,
            minFPS: 60.0,
            maxFPS: 60.0,
            bayerRawFormats: [0x72617730]
        )
        let fmt30 = makeDescriptor(
            id: "fmt30",
            photoWidth: 4032,
            photoHeight: 3024,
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
}
