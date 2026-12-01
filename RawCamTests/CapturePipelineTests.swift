import XCTest
@testable import RawCamCore

final class CapturePipelineTests: XCTestCase {

    // MARK: - Bayer Format Selection

    func testSelectBayerRawPixelFormatPrefersBGGR() {
        let otherBayer: UInt32 = 0x72676734 // 'rgg4'
        let bgg4 = CapturePipeline.preferredBayerBGGR // 'bgg4'
        let decision = CapturePipeline.selectBayerRawPixelFormat(
            bayerFormats: [otherBayer, bgg4],
            dngSupportedFormats: [otherBayer, bgg4]
        )
        XCTAssertEqual(decision, .selected(pixelFormat: bgg4, fourCC: "'bgg4' (0x62676734)"))
    }

    func testSelectBayerRawPixelFormatFallsBackToFirstDNGSupportedBayer() {
        let otherBayer: UInt32 = 0x72676734 // 'rgg4'
        let bgg4 = CapturePipeline.preferredBayerBGGR
        let decision = CapturePipeline.selectBayerRawPixelFormat(
            bayerFormats: [bgg4, otherBayer],
            dngSupportedFormats: [otherBayer]
        )
        XCTAssertEqual(decision, .selected(pixelFormat: otherBayer, fourCC: "'rgg4' (0x72676734)"))
    }

    func testSelectBayerRawPixelFormatRejectsEmptyDNGSupportedFormats() {
        let bgg4 = CapturePipeline.preferredBayerBGGR
        let decision = CapturePipeline.selectBayerRawPixelFormat(
            bayerFormats: [bgg4],
            dngSupportedFormats: []
        )
        if case .unsupported = decision {
            // Expected
        } else {
            XCTFail("Expected .unsupported when dngSupportedFormats is empty, got \(decision)")
        }
    }

    func testSelectBayerRawPixelFormatRejectsEmptyBayerFormats() {
        let decision = CapturePipeline.selectBayerRawPixelFormat(
            bayerFormats: [],
            dngSupportedFormats: nil
        )
        if case .unsupported = decision {
            // Expected
        } else {
            XCTFail("Expected .unsupported when bayerFormats is empty")
        }
    }

    func testSelectBayerRawPixelFormatAllowsNilDNGFilter() {
        let bgg4 = CapturePipeline.preferredBayerBGGR
        let decision = CapturePipeline.selectBayerRawPixelFormat(
            bayerFormats: [bgg4],
            dngSupportedFormats: nil
        )
        XCTAssertEqual(decision, .selected(pixelFormat: bgg4, fourCC: "'bgg4' (0x62676734)"))
    }

    // MARK: - Target Photo Dimensions & Fallback

    func testSelectTargetPhotoDimensionsMax48MP() {
        let d12 = PixelDimensions(width: 4032, height: 3024)
        let d48 = PixelDimensions(width: 8064, height: 6048)
        let decision = CapturePipeline.selectTargetPhotoDimensions(
            supported: [d12, d48],
            preference: .maxSupported48MP
        )
        XCTAssertEqual(decision, TargetDimensionsDecision(dimensions: d48, is48MPOrGreater: true))
    }

    func testSelectTargetPhotoDimensionsMaxWhenLensOnlySupports12MP() {
        let d12 = PixelDimensions(width: 4032, height: 3024)
        let decision = CapturePipeline.selectTargetPhotoDimensions(
            supported: [d12],
            preference: .maxSupported48MP
        )
        XCTAssertEqual(decision, TargetDimensionsDecision(dimensions: d12, is48MPOrGreater: false))
    }

    func testSelectTargetPhotoDimensionsStandard12MPCapped() {
        let d12 = PixelDimensions(width: 4032, height: 3024)
        let d24 = PixelDimensions(width: 5712, height: 4284)
        let d48 = PixelDimensions(width: 8064, height: 6048)
        let decision = CapturePipeline.selectTargetPhotoDimensions(
            supported: [d12, d24, d48],
            preference: .standard12MP
        )
        XCTAssertEqual(decision, TargetDimensionsDecision(dimensions: d12, is48MPOrGreater: false))
    }

    func testSelectTargetPhotoDimensionsStandard12MPFallsBackToSmallestIfAllExceed13MP() {
        let d24 = PixelDimensions(width: 5712, height: 4284)
        let d48 = PixelDimensions(width: 8064, height: 6048)
        let decision = CapturePipeline.selectTargetPhotoDimensions(
            supported: [d48, d24],
            preference: .standard12MP
        )
        XCTAssertEqual(decision, TargetDimensionsDecision(dimensions: d24, is48MPOrGreater: false))
    }

    func testSelectTargetPhotoDimensionsEmptyReturnsNil() {
        XCTAssertNil(CapturePipeline.selectTargetPhotoDimensions(supported: [], preference: .maxSupported48MP))
        XCTAssertNil(CapturePipeline.selectTargetPhotoDimensions(supported: [PixelDimensions(width: 0, height: 0)], preference: .standard12MP))
    }

    func testNextFallbackDimensionsAfter48MPFailure() {
        let d12 = PixelDimensions(width: 4032, height: 3024)
        let d24 = PixelDimensions(width: 5712, height: 4284)
        let d48 = PixelDimensions(width: 8064, height: 6048)

        let fallback = CapturePipeline.nextFallbackDimensions(after: d48, supported: [d12, d24, d48])
        XCTAssertEqual(fallback, d12)

        let fallbackNo12MP = CapturePipeline.nextFallbackDimensions(after: d48, supported: [d24, d48])
        XCTAssertEqual(fallbackNo12MP, d24)

        let noSmaller = CapturePipeline.nextFallbackDimensions(after: d12, supported: [d12, d48])
        XCTAssertNil(noSmaller)
    }

    // MARK: - Capture Crop & Even Bayer Alignment

    func testCalculateCaptureCropFullSensor4x3At1x() {
        let crop12 = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .photo4x3,
            zoomFactor: 1.0,
            sensorWidth: 4032,
            sensorHeight: 3024
        )
        XCTAssertEqual(crop12?.isFullSensor, true)
        XCTAssertEqual(crop12?.originX, 0)
        XCTAssertEqual(crop12?.originY, 0)
        XCTAssertEqual(crop12?.width, 4032)
        XCTAssertEqual(crop12?.height, 3024)
    }

    func testCalculateCaptureCropAspectRatiosAnd2xAreEvenAligned() {
        let sensorSizes = [(4032, 3024), (8064, 6048)]
        let zooms = [1.0, 2.0]

        for (w, h) in sensorSizes {
            for zoom in zooms {
                for ratio in AspectRatio.allCases {
                    guard let crop = CapturePipeline.calculateCaptureCrop(
                        aspectRatio: ratio,
                        zoomFactor: zoom,
                        sensorWidth: w,
                        sensorHeight: h
                    ) else {
                        XCTFail("Expected crop for \(ratio) zoom=\(zoom) sensor=\(w)x\(h)")
                        continue
                    }

                    XCTAssertEqual(crop.originX % 2, 0, "originX must be even")
                    XCTAssertEqual(crop.originY % 2, 0, "originY must be even")
                    XCTAssertEqual(crop.width % 2, 0, "width must be even")
                    XCTAssertEqual(crop.height % 2, 0, "height must be even")
                    XCTAssertGreaterThanOrEqual(crop.originX, 0)
                    XCTAssertGreaterThanOrEqual(crop.originY, 0)
                    XCTAssertLessThanOrEqual(crop.originX + crop.width, w)
                    XCTAssertLessThanOrEqual(crop.originY + crop.height, h)

                    let expectedFull = (ratio == .photo4x3 && zoom == 1.0)
                    XCTAssertEqual(crop.isFullSensor, expectedFull)
                }
            }
        }

        // Exact check for 48MP 2x 4:3
        let crop48_2x = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .photo4x3,
            zoomFactor: 2.0,
            sensorWidth: 8064,
            sensorHeight: 6048
        )
        XCTAssertEqual(crop48_2x?.originX, 2016)
        XCTAssertEqual(crop48_2x?.originY, 1512)
        XCTAssertEqual(crop48_2x?.width, 4032)
        XCTAssertEqual(crop48_2x?.height, 3024)
        XCTAssertEqual(crop48_2x?.isFullSensor, false)

        // Exact check for 12MP 1x 16:9
        let crop12_16x9 = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .widescreen16x9,
            zoomFactor: 1.0,
            sensorWidth: 4032,
            sensorHeight: 3024
        )
        XCTAssertEqual(crop12_16x9?.originX, 0)
        XCTAssertEqual(crop12_16x9?.originY, 378)
        XCTAssertEqual(crop12_16x9?.width, 4032)
        XCTAssertEqual(crop12_16x9?.height, 2268)

        // Exact check for 12MP 1x 1:1
        let crop12_1x1 = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .square1x1,
            zoomFactor: 1.0,
            sensorWidth: 4032,
            sensorHeight: 3024
        )
        XCTAssertEqual(crop12_1x1?.originX, 504)
        XCTAssertEqual(crop12_1x1?.originY, 0)
        XCTAssertEqual(crop12_1x1?.width, 3024)
        XCTAssertEqual(crop12_1x1?.height, 3024)
    }

    func testResolveClampedDNGCropRespectsActiveAreaAndExistingCropBounds() {
        let crop = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .widescreen16x9,
            zoomFactor: 1.0,
            sensorWidth: 4032,
            sensorHeight: 3024
        )!

        let resolved = CapturePipeline.resolveClampedDNGCrop(
            crop: crop,
            activeArea: [0, 0, 3024, 4032],
            existingCropOrigin: [8, 8],
            existingCropSize: [4016, 3008]
        )

        XCTAssertEqual(resolved.originX % 2, 0)
        XCTAssertEqual(resolved.originY % 2, 0)
        XCTAssertEqual(resolved.width % 2, 0)
        XCTAssertEqual(resolved.height % 2, 0)
        XCTAssertGreaterThanOrEqual(resolved.originX, 8)
        XCTAssertGreaterThanOrEqual(resolved.originY, 8)
        XCTAssertLessThanOrEqual(resolved.originX + resolved.width, 4024)
        XCTAssertLessThanOrEqual(resolved.originY + resolved.height, 3016)
    }

    // MARK: - Formatting

    func testFormatFourCCAndCaptureSummary() {
        XCTAssertEqual(CapturePipeline.formatFourCC(0x62676734), "'bgg4' (0x62676734)")
        XCTAssertEqual(CapturePipeline.formatFourCC(0x00000001), "0x00000001")

        let successRecord = CaptureResultRecord(
            lensName: "1x",
            aspectRatio: .photo4x3,
            zoomFactor: 1.0,
            pixelFormatFourCC: "'bgg4' (0x62676734)",
            isBayerRAW: true,
            isAppleProRAWEnabled: false,
            requestedDimensions: PixelDimensions(width: 8064, height: 6048),
            resolvedDimensions: PixelDimensions(width: 8064, height: 6048),
            actualBufferDimensions: PixelDimensions(width: 8064, height: 6048),
            appliedCrop: nil,
            dngCropMetadataAttached: false,
            dngByteCount: 62_914_560,
            iso: 100,
            exposureDurationSeconds: 1.0 / 120.0,
            aperture: 1.8,
            savedToPhotos: true,
            errorMessage: nil
        )
        let summary = CapturePipeline.formatCaptureSummary(successRecord)
        XCTAssertTrue(summary.contains("1x"))
        XCTAssertTrue(summary.contains("4:3"))
        XCTAssertTrue(summary.contains("8064x6048"))
        XCTAssertTrue(summary.contains("Bayer DNG"))
        XCTAssertTrue(summary.contains("60.0 MB"))

        let failureRecord = CaptureResultRecord(
            lensName: ".5",
            aspectRatio: .photo4x3,
            zoomFactor: 1.0,
            pixelFormatFourCC: "'bgg4' (0x62676734)",
            isBayerRAW: false,
            isAppleProRAWEnabled: false,
            requestedDimensions: PixelDimensions(width: 8064, height: 6048),
            resolvedDimensions: PixelDimensions(width: 0, height: 0),
            actualBufferDimensions: PixelDimensions(width: 0, height: 0),
            appliedCrop: nil,
            dngCropMetadataAttached: false,
            dngByteCount: 0,
            iso: 100,
            exposureDurationSeconds: 1.0 / 60.0,
            aperture: 2.2,
            savedToPhotos: false,
            errorMessage: "48MP rejected"
        )
        let failSummary = CapturePipeline.formatCaptureSummary(failureRecord)
        XCTAssertTrue(failSummary.contains("failed"))
        XCTAssertTrue(failSummary.contains("48MP rejected"))
    }
}
