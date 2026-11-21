import XCTest
import CoreMedia
@testable import RawCam

final class FormatSelectorTests: XCTestCase {
    
    private func makeDescriptor(
        id: String,
        width: Int32 = 1920,
        height: Int32 = 1080,
        photoWidth: Int32 = 4032,
        photoHeight: Int32 = 3024,
        maxFPS: Double = 60.0,
        rawFormats: [OSType] = [0x72617730], // 'raw0'
        bayerRawFormats: [OSType] = [0x72617730]
    ) -> FormatDescriptor {
        FormatDescriptor(
            id: id,
            dimensions: CMVideoDimensions(width: width, height: height),
            supportedMaxPhotoDimensions: [CMVideoDimensions(width: photoWidth, height: photoHeight)],
            maxFrameRate: maxFPS,
            rawFormats: rawFormats,
            bayerRawFormats: bayerRawFormats
        )
    }

    func testCandidateWithBayerRAWIsSelected() {
        let photoPreset = makeDescriptor(
            id: "Probe A (photo preset)",
            width: 4032,
            height: 3024,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )
        let candidate60 = makeDescriptor(
            id: "Probe B (candidate 60fps)",
            width: 1920,
            height: 1080,
            maxFPS: 60.0,
            bayerRawFormats: [0x72617730]
        )

        let decision = selectOptimalFormat(photoPresetFormat: photoPreset, candidate60fpsFormat: candidate60)

        XCTAssertEqual(decision, .use60fps(candidate60))
    }

    func testCandidateLackingBayerRAWFallsBackToPhotoPreset() {
        let photoPreset = makeDescriptor(
            id: "Probe A (photo preset)",
            width: 4032,
            height: 3024,
            maxFPS: 30.0,
            rawFormats: [0x72617730],
            bayerRawFormats: [0x72617730]
        )
        // Candidate format supports processed RAW / Apple ProRAW, but not true Bayer RAW
        let candidate60NoBayer = makeDescriptor(
            id: "Probe B (candidate 60fps)",
            width: 1920,
            height: 1080,
            maxFPS: 60.0,
            rawFormats: [0x62703134], // non-bayer RAW
            bayerRawFormats: []
        )

        let decision = selectOptimalFormat(photoPresetFormat: photoPreset, candidate60fpsFormat: candidate60NoBayer)

        let expectedReason = "60fps candidate format lacks true Bayer RAW support; reverting to default format"
        XCTAssertEqual(decision, .fallbackToBayer(chosen: photoPreset, reason: expectedReason))
    }

    func testNoCandidateFormatFallsBackToPhotoPresetWhenItHasBayerRAW() {
        let photoPreset = makeDescriptor(
            id: "Probe A (photo preset)",
            width: 4032,
            height: 3024,
            maxFPS: 30.0,
            bayerRawFormats: [0x72617730]
        )

        let decision = selectOptimalFormat(photoPresetFormat: photoPreset, candidate60fpsFormat: nil)

        XCTAssertEqual(decision, .use60fps(photoPreset))
    }

    func testNoCandidateFormatAndPhotoPresetLacksBayerRAWReturnsUnsupported() {
        let photoPreset = makeDescriptor(
            id: "Probe A (photo preset)",
            width: 4032,
            height: 3024,
            maxFPS: 30.0,
            rawFormats: [],
            bayerRawFormats: []
        )

        let decision = selectOptimalFormat(photoPresetFormat: photoPreset, candidate60fpsFormat: nil)

        let expectedReason = "No Bayer RAW format available in default format"
        XCTAssertEqual(decision, .unsupported(reason: expectedReason))
    }

    func testBothCandidateAndPhotoPresetLackBayerRAWReturnsUnsupported() {
        let photoPreset = makeDescriptor(
            id: "Probe A (photo preset)",
            width: 4032,
            height: 3024,
            maxFPS: 30.0,
            rawFormats: [0x62703134],
            bayerRawFormats: []
        )
        let candidate60 = makeDescriptor(
            id: "Probe B (candidate 60fps)",
            width: 1920,
            height: 1080,
            maxFPS: 60.0,
            rawFormats: [0x62703134],
            bayerRawFormats: []
        )

        let decision = selectOptimalFormat(photoPresetFormat: photoPreset, candidate60fpsFormat: candidate60)

        let expectedReason = "Neither candidate nor default format supports true Bayer RAW"
        XCTAssertEqual(decision, .unsupported(reason: expectedReason))
    }

    func testFormatDescriptorHasBayerRAWProperty() {
        let withBayer = makeDescriptor(
            id: "withBayer",
            bayerRawFormats: [0x72617730]
        )
        XCTAssertTrue(withBayer.hasBayerRAW)

        let withoutBayer = makeDescriptor(
            id: "withoutBayer",
            rawFormats: [0x62703134],
            bayerRawFormats: []
        )
        XCTAssertFalse(withoutBayer.hasBayerRAW)

        let emptyRaw = makeDescriptor(
            id: "emptyRaw",
            rawFormats: [],
            bayerRawFormats: []
        )
        XCTAssertFalse(emptyRaw.hasBayerRAW)
    }

    func testCMVideoDimensionsEquality() {
        let dimA = CMVideoDimensions(width: 1920, height: 1080)
        let dimB = CMVideoDimensions(width: 1920, height: 1080)
        let dimDiffWidth = CMVideoDimensions(width: 1280, height: 1080)
        let dimDiffHeight = CMVideoDimensions(width: 1920, height: 720)

        XCTAssertEqual(dimA, dimB)
        XCTAssertNotEqual(dimA, dimDiffWidth)
        XCTAssertNotEqual(dimA, dimDiffHeight)
    }

    func testFormatDescriptorPropertyPreservation() {
        let supportedPhotos = [
            CMVideoDimensions(width: 4032, height: 3024),
            CMVideoDimensions(width: 1920, height: 1080)
        ]
        let descriptor = FormatDescriptor(
            id: "custom_desc",
            dimensions: CMVideoDimensions(width: 3840, height: 2160),
            supportedMaxPhotoDimensions: supportedPhotos,
            maxFrameRate: 59.94,
            rawFormats: [0x72617730, 0x62703134],
            bayerRawFormats: [0x72617730]
        )

        XCTAssertEqual(descriptor.id, "custom_desc")
        XCTAssertEqual(descriptor.dimensions.width, 3840)
        XCTAssertEqual(descriptor.dimensions.height, 2160)
        XCTAssertEqual(descriptor.supportedMaxPhotoDimensions.count, 2)
        XCTAssertEqual(descriptor.supportedMaxPhotoDimensions[0], CMVideoDimensions(width: 4032, height: 3024))
        XCTAssertEqual(descriptor.supportedMaxPhotoDimensions[1], CMVideoDimensions(width: 1920, height: 1080))
        XCTAssertEqual(descriptor.maxFrameRate, 59.94)
        XCTAssertEqual(descriptor.rawFormats, [0x72617730, 0x62703134])
        XCTAssertEqual(descriptor.bayerRawFormats, [0x72617730])
        XCTAssertTrue(descriptor.hasBayerRAW)
    }
}
