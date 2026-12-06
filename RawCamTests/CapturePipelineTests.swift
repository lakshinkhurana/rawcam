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

    func testSelectBayerRawPixelFormatRejectsDisjointDNGSupportedFormatsAndPreservesOrder() {
        let bgg4 = CapturePipeline.preferredBayerBGGR
        let rgg4: UInt32 = 0x72676734
        let gbrg: UInt32 = 0x67627267

        let disjoint = CapturePipeline.selectBayerRawPixelFormat(
            bayerFormats: [bgg4],
            dngSupportedFormats: [rgg4]
        )
        if case .unsupported = disjoint {
            // Expected
        } else {
            XCTFail("Expected .unsupported when no Bayer format is DNG-supported, got \(disjoint)")
        }

        // Without 'bgg4', should select the first candidate in bayerFormats order that is DNG-supported
        let ordered = CapturePipeline.selectBayerRawPixelFormat(
            bayerFormats: [rgg4, gbrg],
            dngSupportedFormats: [gbrg, rgg4]
        )
        XCTAssertEqual(ordered, .selected(pixelFormat: rgg4, fourCC: "'rgg4' (0x72676734)"))
    }

    // MARK: - Target Photo Dimensions & Fallback

    func testSelectTargetPhotoDimensionsMax48MP() {
        let d12 = PixelDimensions(width: 4032, height: 3024)
        let d48 = PixelDimensions(width: 8064, height: 6048)
        let selected = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [d12, d48],
            preference: .maxSupported48MP
        ).first
        XCTAssertEqual(selected, d48)
    }

    func testSelectTargetPhotoDimensionsMaxWhenLensOnlySupports12MP() {
        let d12 = PixelDimensions(width: 4032, height: 3024)
        let selected = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [d12],
            preference: .maxSupported48MP
        ).first
        XCTAssertEqual(selected, d12)
    }

    func testSelectTargetPhotoDimensionsStandard12MPCapped() {
        let d12 = PixelDimensions(width: 4032, height: 3024)
        let d24 = PixelDimensions(width: 5712, height: 4284)
        let d48 = PixelDimensions(width: 8064, height: 6048)
        let selected = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [d12, d24, d48],
            preference: .standard12MP
        ).first
        XCTAssertEqual(selected, d12)
    }

    func testSelectTargetPhotoDimensionsStandard12MPFallsBackToSmallestIfAllExceed13MP() {
        let d24 = PixelDimensions(width: 5712, height: 4284)
        let d48 = PixelDimensions(width: 8064, height: 6048)
        let selected = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [d48, d24],
            preference: .standard12MP
        ).first
        XCTAssertEqual(selected, d24)
    }

    func testSelectTargetPhotoDimensionsEmptyReturnsNil() {
        XCTAssertNil(CapturePipeline.candidatePhotoDimensionsDescending(supported: [], preference: .maxSupported48MP).first)
        XCTAssertNil(CapturePipeline.candidatePhotoDimensionsDescending(supported: [PixelDimensions(width: 0, height: 0)], preference: .standard12MP).first)
    }

    func testCandidatePhotoDimensionsDescendingDedupTieBreakAnd12MPFallback() {
        let small = PixelDimensions(width: 3264, height: 2448)
        let d12 = PixelDimensions(width: 4032, height: 3024)
        let d24 = PixelDimensions(width: 5712, height: 4284)
        let d48 = PixelDimensions(width: 8064, height: 6048)
        let invalid = PixelDimensions(width: -4032, height: 3024)
        let zero = PixelDimensions(width: 4032, height: 0)

        let maxCandidates = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [d12, invalid, d48, d12, d24, zero, small],
            preference: .maxSupported48MP
        )
        XCTAssertEqual(maxCandidates, [d48, d24, d12, small])

        let stdCandidates = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [d48, d24, d12, small, d12],
            preference: .standard12MP
        )
        XCTAssertEqual(stdCandidates, [d12, small])
        XCTAssertEqual(stdCandidates.first, d12)

        // When all entries exceed 13MP, standard12MP falls back to smallest
        let overCapOnly = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [d48, d24],
            preference: .standard12MP
        )
        XCTAssertEqual(overCapOnly, [d24])
        XCTAssertEqual(overCapOnly.first, d24)

        // Equal pixel count tie-break prefers wider dimensions first
        let tall = PixelDimensions(width: 3000, height: 4000)
        let wide = PixelDimensions(width: 4000, height: 3000)
        XCTAssertEqual(
            CapturePipeline.candidatePhotoDimensionsDescending(supported: [tall, wide], preference: .maxSupported48MP),
            [wide, tall]
        )
        XCTAssertTrue(
            CapturePipeline.candidatePhotoDimensionsDescending(supported: [invalid, zero], preference: .maxSupported48MP).isEmpty
        )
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

    func testSelectTargetPhotoDimensionsBoundariesAndInvalidEntries() {
        let exact13MP = PixelDimensions(width: 4000, height: 3250) // 13,000,000
        let justOver13MP = PixelDimensions(width: 4000, height: 3252) // 13,008,000
        let d24 = PixelDimensions(width: 5712, height: 4284) // ~24.47 MP
        let exact40MP = PixelDimensions(width: 8000, height: 5000) // 40,000,000
        let negative = PixelDimensions(width: -8064, height: 6048)

        let capped = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [negative, exact13MP, justOver13MP, exact40MP],
            preference: .standard12MP
        ).first
        XCTAssertEqual(capped, exact13MP)

        let d24Selected = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [d24],
            preference: .maxSupported48MP
        ).first
        XCTAssertEqual(d24Selected, d24)

        let d40Selected = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [d24, exact40MP],
            preference: .maxSupported48MP
        ).first
        XCTAssertEqual(d40Selected, exact40MP)

        // Equal pixel count prefers wider dimensions
        let tall = PixelDimensions(width: 3000, height: 4000)
        let wide = PixelDimensions(width: 4000, height: 3000)
        let tie = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [tall, wide],
            preference: .maxSupported48MP
        ).first
        XCTAssertEqual(tie, wide)
    }

    func testNextFallbackDimensionsSub13MPAndInvalidEntries() {
        let invalid = PixelDimensions(width: -100, height: 100)
        let small = PixelDimensions(width: 3264, height: 2448)
        let d12 = PixelDimensions(width: 4032, height: 3024)
        let d24 = PixelDimensions(width: 5712, height: 4284)

        XCTAssertEqual(
            CapturePipeline.nextFallbackDimensions(after: d24, supported: [invalid, small, d12, d24]),
            d12
        )
        XCTAssertEqual(
            CapturePipeline.nextFallbackDimensions(after: d12, supported: [invalid, small, d12]),
            small
        )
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

        // Exact check for 48MP 1x 16:9 and 1:1, plus 48MP 2x 16:9 and 1:1
        let crop48_16x9 = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .widescreen16x9,
            zoomFactor: 1.0,
            sensorWidth: 8064,
            sensorHeight: 6048
        )
        XCTAssertEqual(crop48_16x9?.originX, 0)
        XCTAssertEqual(crop48_16x9?.originY, 756)
        XCTAssertEqual(crop48_16x9?.width, 8064)
        XCTAssertEqual(crop48_16x9?.height, 4536)

        let crop48_1x1 = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .square1x1,
            zoomFactor: 1.0,
            sensorWidth: 8064,
            sensorHeight: 6048
        )
        XCTAssertEqual(crop48_1x1?.originX, 1008)
        XCTAssertEqual(crop48_1x1?.originY, 0)
        XCTAssertEqual(crop48_1x1?.width, 6048)
        XCTAssertEqual(crop48_1x1?.height, 6048)

        let crop48_2x_16x9 = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .widescreen16x9,
            zoomFactor: 2.0,
            sensorWidth: 8064,
            sensorHeight: 6048
        )
        XCTAssertEqual(crop48_2x_16x9?.originX, 2016)
        XCTAssertEqual(crop48_2x_16x9?.originY, 1890)
        XCTAssertEqual(crop48_2x_16x9?.width, 4032)
        XCTAssertEqual(crop48_2x_16x9?.height, 2268)

        let crop48_2x_1x1 = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .square1x1,
            zoomFactor: 2.0,
            sensorWidth: 8064,
            sensorHeight: 6048
        )
        XCTAssertEqual(crop48_2x_1x1?.originX, 2520)
        XCTAssertEqual(crop48_2x_1x1?.originY, 1512)
        XCTAssertEqual(crop48_2x_1x1?.width, 3024)
        XCTAssertEqual(crop48_2x_1x1?.height, 3024)
    }

    func testCalculateCaptureCropInvalidInputsAndOddSensorAlignment() {
        XCTAssertNil(CapturePipeline.calculateCaptureCrop(aspectRatio: .photo4x3, zoomFactor: 1.0, sensorWidth: 1, sensorHeight: 3024))
        XCTAssertNil(CapturePipeline.calculateCaptureCrop(aspectRatio: .photo4x3, zoomFactor: 1.0, sensorWidth: 4032, sensorHeight: 1))
        XCTAssertNil(CapturePipeline.calculateCaptureCrop(aspectRatio: .photo4x3, zoomFactor: 0.5, sensorWidth: 4032, sensorHeight: 3024))
        XCTAssertNil(CapturePipeline.calculateCaptureCrop(aspectRatio: .photo4x3, zoomFactor: .nan, sensorWidth: 4032, sensorHeight: 3024))
        XCTAssertNil(CapturePipeline.calculateCaptureCrop(aspectRatio: .photo4x3, zoomFactor: .infinity, sensorWidth: 4032, sensorHeight: 3024))

        let oddFull = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .photo4x3,
            zoomFactor: 1.0,
            sensorWidth: 4033,
            sensorHeight: 3025
        )
        XCTAssertEqual(oddFull?.isFullSensor, true)
        XCTAssertEqual(oddFull?.width, 4032)
        XCTAssertEqual(oddFull?.height, 3024)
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

    // MARK: - Brief 011 2x capture gate

    func testResolve2xCropUsesConsistentNativeAndDeliveredBounds() {
        let native = CapturePipeline.resolve2xCrop(
            aspectRatio: .photo4x3, activeArea: [0, 0, 3024, 4032],
            existingCropOrigin: nil, existingCropSize: nil
        )
        XCTAssertEqual(native?.originX, 1008)
        XCTAssertEqual(native?.originY, 756)
        XCTAssertEqual(native?.width, 2016)
        XCTAssertEqual(native?.height, 1512)
        XCTAssertFalse(native?.isFullSensor ?? true)

        let withBuffer = CapturePipeline.resolve2xCrop(
            aspectRatio: .photo4x3, activeArea: [0, 0, 3024, 4032],
            existingCropOrigin: nil, existingCropSize: nil,
            bufferDimensions: PixelDimensions(width: 4032, height: 3024)
        )
        XCTAssertEqual(withBuffer, native)
        XCTAssertNil(CapturePipeline.resolve2xCrop(
            aspectRatio: .photo4x3, activeArea: [0, 0, 3024, 4032],
            existingCropOrigin: nil, existingCropSize: nil,
            bufferDimensions: PixelDimensions(width: 2000, height: 1500)
        ), "Delivered RAW buffer smaller than native bounds must reject geometry")
    }

    func testResolve2xCropRejectsMissingInvalidAndInsufficientGeometry() {
        XCTAssertNil(CapturePipeline.resolve2xCrop(
            aspectRatio: .photo4x3, activeArea: nil,
            existingCropOrigin: nil, existingCropSize: nil
        ), "No native bounds and no delivered buffer must not manufacture crop geometry")
        XCTAssertNil(CapturePipeline.resolve2xCrop(
            aspectRatio: .photo4x3, activeArea: [0, 0, 3024],
            existingCropOrigin: nil, existingCropSize: nil,
            bufferDimensions: PixelDimensions(width: 4032, height: 3024)
        ))
        XCTAssertNil(CapturePipeline.resolve2xCrop(
            aspectRatio: .photo4x3, activeArea: [0, 0, 3024, 4032],
            existingCropOrigin: [0, 0], existingCropSize: [5000, 3000]
        ), "Native crop extending beyond ActiveArea must reject")
        XCTAssertNil(CapturePipeline.resolve2xCrop(
            aspectRatio: .photo4x3, activeArea: [0, 0, 3, 3],
            existingCropOrigin: nil, existingCropSize: nil
        ), "Insufficient bounds must not be expanded into a minimum crop")
    }

    func testCanSave2xRequiresCropAttachmentAndNonemptySerialization() {
        let crop = CapturePipeline.resolve2xCrop(
            aspectRatio: .photo4x3, activeArea: [0, 0, 3024, 4032],
            existingCropOrigin: nil, existingCropSize: nil
        )
        XCTAssertFalse(CapturePipeline.canSave2x(crop: crop, metadataAttached: true, serializedByteCount: 0), "Nil/empty serialization fails")
        XCTAssertFalse(CapturePipeline.canSave2x(crop: crop, metadataAttached: false, serializedByteCount: 100), "Detached crop metadata fails")
        XCTAssertFalse(CapturePipeline.canSave2x(crop: nil, metadataAttached: true, serializedByteCount: 100), "Missing crop fails")
        XCTAssertTrue(CapturePipeline.canSave2x(crop: crop, metadataAttached: true, serializedByteCount: 100))
    }

    func testResolveClampedDNGCropEdgeCases() {
        // Full sensor returns original full-sensor crop untouched
        let fullCrop = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .photo4x3,
            zoomFactor: 1.0,
            sensorWidth: 4032,
            sensorHeight: 3024
        )!
        let resolvedFull = CapturePipeline.resolveClampedDNGCrop(
            crop: fullCrop,
            activeArea: [16, 16, 3040, 4048],
            existingCropOrigin: [8, 8],
            existingCropSize: [4016, 3008]
        )
        XCTAssertEqual(resolvedFull.originX, 0)
        XCTAssertEqual(resolvedFull.originY, 0)
        XCTAssertEqual(resolvedFull.width, 4032)
        XCTAssertEqual(resolvedFull.height, 3024)

        // Cropped capture with ActiveArea only (offset ActiveArea [16, 16, 3040, 4048] -> active 4032x3024)
        let crop16x9 = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .widescreen16x9,
            zoomFactor: 1.0,
            sensorWidth: 4032,
            sensorHeight: 3024
        )!
        let activeOnly = CapturePipeline.resolveClampedDNGCrop(
            crop: crop16x9,
            activeArea: [16, 16, 3040, 4048],
            existingCropOrigin: nil,
            existingCropSize: nil
        )
        XCTAssertEqual(activeOnly.originX, 0)
        XCTAssertEqual(activeOnly.originY, 378)
        XCTAssertEqual(activeOnly.width, 4032)
        XCTAssertEqual(activeOnly.height, 2268)

        // Odd existing crop bounds remain strictly even-aligned inside bounds
        let oddBounds = CapturePipeline.resolveClampedDNGCrop(
            crop: crop16x9,
            activeArea: [0, 0, 3024, 4032],
            existingCropOrigin: [7, 9],
            existingCropSize: [4017, 3007]
        )
        XCTAssertEqual(oddBounds.originX % 2, 0)
        XCTAssertEqual(oddBounds.originY % 2, 0)
        XCTAssertEqual(oddBounds.width % 2, 0)
        XCTAssertEqual(oddBounds.height % 2, 0)
        XCTAssertGreaterThanOrEqual(oddBounds.originX, 8)
        XCTAssertGreaterThanOrEqual(oddBounds.originY, 10)
        XCTAssertLessThanOrEqual(oddBounds.originX + oddBounds.width, 4024)
        XCTAssertLessThanOrEqual(oddBounds.originY + oddBounds.height, 3016)

        // Invalid/missing ActiveArea and existing crop falls back to initial crop
        let fallback = CapturePipeline.resolveClampedDNGCrop(
            crop: crop16x9,
            activeArea: [0, 0, 0, 0],
            existingCropOrigin: nil,
            existingCropSize: nil
        )
        XCTAssertEqual(fallback.originX, crop16x9.originX)
        XCTAssertEqual(fallback.originY, crop16x9.originY)
        XCTAssertEqual(fallback.width, crop16x9.width)
        XCTAssertEqual(fallback.height, crop16x9.height)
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

        // Non-printable FourCC and KB/0B formatting
        XCTAssertEqual(CapturePipeline.formatFourCC(0x001F7F80), "0x001F7F80")

        let kbRecord = CaptureResultRecord(
            lensName: "2x",
            aspectRatio: .square1x1,
            zoomFactor: 2.0,
            pixelFormatFourCC: "'bgg4' (0x62676734)",
            isBayerRAW: true,
            isAppleProRAWEnabled: false,
            requestedDimensions: PixelDimensions(width: 4032, height: 3024),
            resolvedDimensions: PixelDimensions(width: 4032, height: 3024),
            actualBufferDimensions: PixelDimensions(width: 4032, height: 3024),
            appliedCrop: nil,
            dngCropMetadataAttached: true,
            dngByteCount: 512_000,
            iso: 200,
            exposureDurationSeconds: 1.0 / 250.0,
            aperture: 1.8,
            savedToPhotos: true,
            errorMessage: nil
        )
        let kbSummary = CapturePipeline.formatCaptureSummary(kbRecord)
        XCTAssertTrue(kbSummary.contains("500 KB"))
        XCTAssertTrue(kbSummary.contains("Bayer DNG"))
    }

    func testCaptureSummaryUsesResolvedDimensionsAndLabelsFallbacks() {
        func record(resolved: PixelDimensions, buffer: PixelDimensions) -> CaptureResultRecord {
            CaptureResultRecord(
                lensName: "1x",
                aspectRatio: .photo4x3,
                zoomFactor: 1.0,
                pixelFormatFourCC: "'bgg4' (0x62676734)",
                isBayerRAW: true,
                isAppleProRAWEnabled: false,
                requestedDimensions: PixelDimensions(width: 8064, height: 6048),
                resolvedDimensions: resolved,
                actualBufferDimensions: buffer,
                appliedCrop: nil,
                dngCropMetadataAttached: false,
                dngByteCount: 1_048_576,
                iso: 100,
                exposureDurationSeconds: 1.0 / 120.0,
                aperture: 1.8,
                savedToPhotos: true,
                errorMessage: nil
            )
        }

        let padded = CapturePipeline.formatCaptureSummary(record(
            resolved: PixelDimensions(width: 4032, height: 3024),
            buffer: PixelDimensions(width: 4224, height: 3024)
        ))
        XCTAssertTrue(padded.contains("4032x3024 resolved (requested 8064x6048)"))
        XCTAssertFalse(padded.contains("4224x3024"))

        let bufferFallback = CapturePipeline.formatCaptureSummary(record(
            resolved: PixelDimensions(width: 0, height: 0),
            buffer: PixelDimensions(width: 4224, height: 3024)
        ))
        XCTAssertTrue(bufferFallback.contains("4224x3024 buffer (resolved unavailable)"))

        let noDimensions = CapturePipeline.formatCaptureSummary(record(
            resolved: PixelDimensions(width: 0, height: 0),
            buffer: PixelDimensions(width: 0, height: 0)
        ))
        XCTAssertTrue(noDimensions.contains("resolution unavailable"))
    }

    func testCandidatePhotoDimensionsDescendingEdgeCasesAndBoundaries() {
        let exact13MP = PixelDimensions(width: 4000, height: 3250) // 13,000,000
        let justOver13MP = PixelDimensions(width: 13_000_001, height: 1) // 13,000,001
        let d12 = PixelDimensions(width: 4032, height: 3024) // 12,192,768
        let small = PixelDimensions(width: 3264, height: 2448) // 7,990,272
        let tiny = PixelDimensions(width: 1920, height: 1080) // 2,073,600
        let d48 = PixelDimensions(width: 8064, height: 6048)

        let stdMultiple = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [tiny, justOver13MP, small, exact13MP, d12, small, PixelDimensions(width: 0, height: 3024), PixelDimensions(width: 4032, height: -1)],
            preference: .standard12MP
        )
        XCTAssertEqual(stdMultiple, [exact13MP, d12, small, tiny])

        // If the only available format exceeds 13MP even under .standard12MP, fallback selects it directly
        let only48List = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: [d48, d48],
            preference: .standard12MP
        )
        XCTAssertEqual(only48List, [d48])
        XCTAssertEqual(only48List.first, d48)
    }

    func testNextFallbackDimensionsAbsentFailedAndEqualPixelCounts() {
        let d12 = PixelDimensions(width: 4032, height: 3024)
        let d24 = PixelDimensions(width: 5712, height: 4284)
        let d48 = PixelDimensions(width: 8064, height: 6048)
        let tall12 = PixelDimensions(width: 3024, height: 4032) // identical pixel count to d12

        // Failed dimensions not in supported list still finds best <= 13MP fallback
        XCTAssertEqual(
            CapturePipeline.nextFallbackDimensions(after: d48, supported: [d24, d12]),
            d12
        )
        // Equal pixel count is not considered smaller
        XCTAssertNil(CapturePipeline.nextFallbackDimensions(after: d12, supported: [tall12, d12]))
        XCTAssertNil(CapturePipeline.nextFallbackDimensions(after: d12, supported: []))
    }

    func testCalculateCaptureCropZoomEpsilonFractionalAndTinySensor() {
        // Near-1.0 within 1e-6 treats 4:3 as full sensor; outside 1e-6 treats as zoomed crop
        let nearOne = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .photo4x3,
            zoomFactor: 1.0 + 5e-7,
            sensorWidth: 4032,
            sensorHeight: 3024
        )
        XCTAssertEqual(nearOne?.isFullSensor, true)

        let slightlyZoomed = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .photo4x3,
            zoomFactor: 1.0 + 1e-4,
            sensorWidth: 4032,
            sensorHeight: 3024
        )
        XCTAssertEqual(slightlyZoomed?.isFullSensor, false)

        // Fractional & telephoto zoom values stay even-aligned and bounded
        for zoom in [1.5, 3.0, 5.0] {
            for ratio in AspectRatio.allCases {
                let crop = CapturePipeline.calculateCaptureCrop(
                    aspectRatio: ratio,
                    zoomFactor: zoom,
                    sensorWidth: 8064,
                    sensorHeight: 6048
                )
                XCTAssertNotNil(crop)
                if let crop = crop {
                    XCTAssertFalse(crop.isFullSensor)
                    XCTAssertEqual(crop.originX % 2, 0)
                    XCTAssertEqual(crop.originY % 2, 0)
                    XCTAssertEqual(crop.width % 2, 0)
                    XCTAssertEqual(crop.height % 2, 0)
                    XCTAssertGreaterThanOrEqual(crop.width, 2)
                    XCTAssertGreaterThanOrEqual(crop.height, 2)
                    XCTAssertLessThanOrEqual(crop.originX + crop.width, 8064)
                    XCTAssertLessThanOrEqual(crop.originY + crop.height, 6048)
                }
            }
        }

        // Negative & slightly-below-1 zoom rejected
        XCTAssertNil(CapturePipeline.calculateCaptureCrop(aspectRatio: .photo4x3, zoomFactor: 0.999, sensorWidth: 4032, sensorHeight: 3024))
        XCTAssertNil(CapturePipeline.calculateCaptureCrop(aspectRatio: .photo4x3, zoomFactor: -2.0, sensorWidth: 4032, sensorHeight: 3024))
        XCTAssertNil(CapturePipeline.calculateCaptureCrop(aspectRatio: .photo4x3, zoomFactor: -.infinity, sensorWidth: 4032, sensorHeight: 3024))

        // Tiny sensor clamps safely to >= 2x2 without overflowing bounds
        let tiny = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .widescreen16x9,
            zoomFactor: 10.0,
            sensorWidth: 4,
            sensorHeight: 4
        )
        XCTAssertNotNil(tiny)
        if let tiny = tiny {
            XCTAssertEqual(tiny.originX % 2, 0)
            XCTAssertEqual(tiny.originY % 2, 0)
            XCTAssertGreaterThanOrEqual(tiny.width, 2)
            XCTAssertGreaterThanOrEqual(tiny.height, 2)
            XCTAssertLessThanOrEqual(tiny.originX + tiny.width, 4)
            XCTAssertLessThanOrEqual(tiny.originY + tiny.height, 4)
        }
    }

    func testResolveClampedDNGCropAdditionalBoundsCases() {
        let crop2x = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .photo4x3,
            zoomFactor: 2.0,
            sensorWidth: 4032,
            sensorHeight: 3024
        )!

        // Existing crop only (nil/short/inverted ActiveArea) still clamps to existing crop bounds
        let existingOnly = CapturePipeline.resolveClampedDNGCrop(
            crop: crop2x,
            activeArea: [0, 0, 3024], // too short (< 4)
            existingCropOrigin: [-4, 12],
            existingCropSize: [4000, 3000]
        )
        XCTAssertEqual(existingOnly.originX % 2, 0)
        XCTAssertEqual(existingOnly.originY % 2, 0)
        XCTAssertEqual(existingOnly.width % 2, 0)
        XCTAssertEqual(existingOnly.height % 2, 0)
        XCTAssertGreaterThanOrEqual(existingOnly.originX, 0)
        XCTAssertGreaterThanOrEqual(existingOnly.originY, 12)
        XCTAssertLessThanOrEqual(existingOnly.originX + existingOnly.width, 4000)
        XCTAssertLessThanOrEqual(existingOnly.originY + existingOnly.height, 3012)

        // Existing crop exceeds ActiveArea -> clamped by activeWidth / activeHeight
        let clampedToActive = CapturePipeline.resolveClampedDNGCrop(
            crop: crop2x,
            activeArea: [0, 0, 2000, 3000],
            existingCropOrigin: [100, 100],
            existingCropSize: [5000, 5000]
        )
        XCTAssertEqual(clampedToActive.originX % 2, 0)
        XCTAssertEqual(clampedToActive.originY % 2, 0)
        XCTAssertGreaterThanOrEqual(clampedToActive.originX, 100)
        XCTAssertGreaterThanOrEqual(clampedToActive.originY, 100)
        XCTAssertLessThanOrEqual(clampedToActive.originX + clampedToActive.width, 3000)
        XCTAssertLessThanOrEqual(clampedToActive.originY + clampedToActive.height, 2000)
    }

    func testFormatFourCCBoundariesAndCaptureSummaryVariants() {
        XCTAssertEqual(CapturePipeline.formatFourCC(0x20202020), "'    ' (0x20202020)")
        XCTAssertEqual(CapturePipeline.formatFourCC(0x7E7E7E7E), "'~~~~' (0x7E7E7E7E)")
        XCTAssertEqual(CapturePipeline.formatFourCC(0x7F626734), "0x7F626734")

        let zeroByteNonBayer = CaptureResultRecord(
            lensName: "1x",
            aspectRatio: .widescreen16x9,
            zoomFactor: 1.0,
            pixelFormatFourCC: "'bgg4' (0x62676734)",
            isBayerRAW: false,
            isAppleProRAWEnabled: true,
            requestedDimensions: PixelDimensions(width: 4032, height: 3024),
            resolvedDimensions: PixelDimensions(width: 4032, height: 3024),
            actualBufferDimensions: PixelDimensions(width: 4032, height: 3024),
            appliedCrop: nil,
            dngCropMetadataAttached: false,
            dngByteCount: 0,
            iso: 100,
            exposureDurationSeconds: 1.0 / 60.0,
            aperture: 1.8,
            savedToPhotos: true,
            errorMessage: nil
        )
        XCTAssertEqual(
            CapturePipeline.formatCaptureSummary(zeroByteNonBayer),
            "Saved 1x 16:9 • 4032x3024 resolved • RAW • 0 B"
        )

        // Exact 1 MiB threshold boundary (1_048_576 -> 1.0 MB, 1_048_575 -> 1024 KB)
        let exact1MiB = CaptureResultRecord(
            lensName: "1x",
            aspectRatio: .photo4x3,
            zoomFactor: 1.0,
            pixelFormatFourCC: "'bgg4' (0x62676734)",
            isBayerRAW: true,
            isAppleProRAWEnabled: false,
            requestedDimensions: PixelDimensions(width: 4032, height: 3024),
            resolvedDimensions: PixelDimensions(width: 4032, height: 3024),
            actualBufferDimensions: PixelDimensions(width: 4032, height: 3024),
            appliedCrop: nil,
            dngCropMetadataAttached: false,
            dngByteCount: 1_048_576,
            iso: 50,
            exposureDurationSeconds: 1.0 / 100.0,
            aperture: 1.8,
            savedToPhotos: true,
            errorMessage: nil
        )
        XCTAssertEqual(
            CapturePipeline.formatCaptureSummary(exact1MiB),
            "Saved 1x 4:3 • 4032x3024 resolved • Bayer DNG • 1.0 MB"
        )

        let justUnder1MiB = CaptureResultRecord(
            lensName: "1x",
            aspectRatio: .photo4x3,
            zoomFactor: 1.0,
            pixelFormatFourCC: "'bgg4' (0x62676734)",
            isBayerRAW: true,
            isAppleProRAWEnabled: false,
            requestedDimensions: PixelDimensions(width: 4032, height: 3024),
            resolvedDimensions: PixelDimensions(width: 4032, height: 3024),
            actualBufferDimensions: PixelDimensions(width: 4032, height: 3024),
            appliedCrop: nil,
            dngCropMetadataAttached: false,
            dngByteCount: 1_048_575,
            iso: 50,
            exposureDurationSeconds: 1.0 / 100.0,
            aperture: 1.8,
            savedToPhotos: true,
            errorMessage: nil
        )
        XCTAssertEqual(
            CapturePipeline.formatCaptureSummary(justUnder1MiB),
            "Saved 1x 4:3 • 4032x3024 resolved • Bayer DNG • 1024 KB"
        )
    }

    func testResolveClampedDNGCropIgnoresTooSmallExistingCropSizeAndInvertedActiveArea() {
        let crop16x9 = CapturePipeline.calculateCaptureCrop(
            aspectRatio: .widescreen16x9,
            zoomFactor: 1.0,
            sensorWidth: 4032,
            sensorHeight: 3024
        )!

        // existingCropSize <= 1 is ignored, falling back to valid ActiveArea bounds
        let resolved = CapturePipeline.resolveClampedDNGCrop(
            crop: crop16x9,
            activeArea: [0, 0, 3024, 4032],
            existingCropOrigin: [100, 100],
            existingCropSize: [1, 3000]
        )
        XCTAssertEqual(resolved.originX, 0)
        XCTAssertEqual(resolved.originY, 378)
        XCTAssertEqual(resolved.width, 4032)
        XCTAssertEqual(resolved.height, 2268)

        // Inverted ActiveArea (right <= left) with invalid existing crop falls back to initial crop
        let invertedActive = CapturePipeline.resolveClampedDNGCrop(
            crop: crop16x9,
            activeArea: [100, 200, 100, 200],
            existingCropOrigin: [0, 0],
            existingCropSize: [4000, 0]
        )
        XCTAssertEqual(invertedActive.originX, crop16x9.originX)
        XCTAssertEqual(invertedActive.originY, crop16x9.originY)
        XCTAssertEqual(invertedActive.width, crop16x9.width)
        XCTAssertEqual(invertedActive.height, crop16x9.height)
    }
}
