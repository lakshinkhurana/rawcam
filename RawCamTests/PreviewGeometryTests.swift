import XCTest
@testable import RawCamCore

final class PreviewGeometryTests: XCTestCase {

    // MARK: - previewLayerPoint Tests

    func testPreviewLayerPointCenterAtOneAndTwoTimes() {
        let viewport = CGSize(width: 300, height: 400)
        let bounds = CGRect(x: 20, y: 30, width: 300, height: 400)
        let center = CGPoint(x: 150, y: 200)

        XCTAssertEqual(previewLayerPoint(for: center, viewportSize: viewport, layerBounds: bounds, scale: 1), CGPoint(x: 170, y: 230))
        XCTAssertEqual(previewLayerPoint(for: center, viewportSize: viewport, layerBounds: bounds, scale: 2), CGPoint(x: 170, y: 230))
    }

    func testPreviewLayerPointOffCenterAtOneAndTwoTimesWithLayerOrigin() {
        let viewport = CGSize(width: 300, height: 400)
        let bounds = CGRect(x: 20, y: 30, width: 300, height: 400)
        let point = CGPoint(x: 210, y: 100)

        XCTAssertEqual(previewLayerPoint(for: point, viewportSize: viewport, layerBounds: bounds, scale: 1), CGPoint(x: 230, y: 130))
        XCTAssertEqual(previewLayerPoint(for: point, viewportSize: viewport, layerBounds: bounds, scale: 2), CGPoint(x: 200, y: 180))
    }

    func testPreviewLayerPointRejectsInvalidOrMismatchedGeometry() {
        let viewport = CGSize(width: 300, height: 400)
        let point = CGPoint(x: 150, y: 200)

        XCTAssertNil(previewLayerPoint(for: point, viewportSize: viewport, layerBounds: CGRect(x: 0, y: 0, width: 301, height: 400), scale: 1))
        XCTAssertNil(previewLayerPoint(for: CGPoint(x: -1, y: 200), viewportSize: viewport, layerBounds: CGRect(origin: .zero, size: viewport), scale: 1))
        XCTAssertNil(previewLayerPoint(for: CGPoint(x: CGFloat.infinity, y: 200), viewportSize: viewport, layerBounds: CGRect(origin: .zero, size: viewport), scale: 1))
        XCTAssertNil(previewLayerPoint(for: point, viewportSize: viewport, layerBounds: CGRect(origin: .zero, size: viewport), scale: 0.5))
    }

    // MARK: - calculateNormalizedCropRect Tests

    func testNormalizedCropRectForPhoto4x3() {
        let cropRect = calculateNormalizedCropRect(aspectRatio: .photo4x3, sensorWidth: 4032, sensorHeight: 3024)
        XCTAssertEqual(cropRect.origin.x, 0.0, accuracy: 1e-6)
        XCTAssertEqual(cropRect.origin.y, 0.0, accuracy: 1e-6)
        XCTAssertEqual(cropRect.size.width, 1.0, accuracy: 1e-6)
        XCTAssertEqual(cropRect.size.height, 1.0, accuracy: 1e-6)
    }

    func testNormalizedCropRectForSquare1x1() {
        let cropRect = calculateNormalizedCropRect(aspectRatio: .square1x1, sensorWidth: 4032, sensorHeight: 3024)
        XCTAssertEqual(cropRect.origin.x, 0.125, accuracy: 1e-6)
        XCTAssertEqual(cropRect.origin.y, 0.0, accuracy: 1e-6)
        XCTAssertEqual(cropRect.size.width, 0.75, accuracy: 1e-6)
        XCTAssertEqual(cropRect.size.height, 1.0, accuracy: 1e-6)
    }

    func testNormalizedCropRectForWidescreen16x9() {
        let cropRect = calculateNormalizedCropRect(aspectRatio: .widescreen16x9, sensorWidth: 4032, sensorHeight: 3024)
        XCTAssertEqual(cropRect.origin.x, 0.0, accuracy: 1e-6)
        XCTAssertEqual(cropRect.origin.y, 0.125, accuracy: 1e-6)
        XCTAssertEqual(cropRect.size.width, 1.0, accuracy: 1e-6)
        XCTAssertEqual(cropRect.size.height, 0.75, accuracy: 1e-6)
    }

    func testNormalizedCropRectInvalidSensorDimensions() {
        XCTAssertEqual(calculateNormalizedCropRect(aspectRatio: .photo4x3, sensorWidth: 0, sensorHeight: 3024), .zero)
        XCTAssertEqual(calculateNormalizedCropRect(aspectRatio: .photo4x3, sensorWidth: 4032, sensorHeight: 0), .zero)
        XCTAssertEqual(calculateNormalizedCropRect(aspectRatio: .photo4x3, sensorWidth: -100, sensorHeight: 3024), .zero)
    }

    // MARK: - calculatePreviewRect Tests across iPhone viewports

    func testPreviewRectOniPhone14ProViewport() {
        // iPhone 14 Pro / 15 / 16: 393 x 852
        let container = CGSize(width: 393, height: 852)

        // 4:3 (portrait width 393, height = 393 / 0.75 = 524)
        let rect4x3 = calculatePreviewRect(containerSize: container, aspectRatio: .photo4x3)
        XCTAssertEqual(rect4x3.width, 393, accuracy: 1e-4)
        XCTAssertEqual(rect4x3.height, 524, accuracy: 1e-4)
        XCTAssertEqual(rect4x3.origin.x, 0, accuracy: 1e-4)
        XCTAssertEqual(rect4x3.origin.y, (852 - 524) / 2.0, accuracy: 1e-4)

        // 1:1 (portrait width 393, height 393)
        let rect1x1 = calculatePreviewRect(containerSize: container, aspectRatio: .square1x1)
        XCTAssertEqual(rect1x1.width, 393, accuracy: 1e-4)
        XCTAssertEqual(rect1x1.height, 393, accuracy: 1e-4)
        XCTAssertEqual(rect1x1.origin.x, 0, accuracy: 1e-4)
        XCTAssertEqual(rect1x1.origin.y, (852 - 393) / 2.0, accuracy: 1e-4)

        // 16:9 (portrait width 393, height = 393 / (9/16) = 698.6666...)
        let rect16x9 = calculatePreviewRect(containerSize: container, aspectRatio: .widescreen16x9)
        XCTAssertEqual(rect16x9.width, 393, accuracy: 1e-4)
        XCTAssertEqual(rect16x9.height, 393 / (9.0 / 16.0), accuracy: 1e-4)
        XCTAssertEqual(rect16x9.origin.x, 0, accuracy: 1e-4)
        XCTAssertEqual(rect16x9.origin.y, (852 - (393 / (9.0 / 16.0))) / 2.0, accuracy: 1e-4)
    }

    func testPreviewRectOniPhoneProMaxViewport() {
        // iPhone 14 Pro Max / 15 Pro Max / 16 Plus: 430 x 932
        let container = CGSize(width: 430, height: 932)

        let rect4x3 = calculatePreviewRect(containerSize: container, aspectRatio: .photo4x3)
        XCTAssertEqual(rect4x3.width, 430, accuracy: 1e-4)
        XCTAssertEqual(rect4x3.height, 430 / 0.75, accuracy: 1e-4)
        XCTAssertEqual(rect4x3.origin.x, 0, accuracy: 1e-4)
        XCTAssertEqual(rect4x3.origin.y, (932 - (430 / 0.75)) / 2.0, accuracy: 1e-4)

        let rect1x1 = calculatePreviewRect(containerSize: container, aspectRatio: .square1x1)
        XCTAssertEqual(rect1x1.width, 430, accuracy: 1e-4)
        XCTAssertEqual(rect1x1.height, 430, accuracy: 1e-4)
        XCTAssertEqual(rect1x1.origin.x, 0, accuracy: 1e-4)
        XCTAssertEqual(rect1x1.origin.y, (932 - 430) / 2.0, accuracy: 1e-4)

        let rect16x9 = calculatePreviewRect(containerSize: container, aspectRatio: .widescreen16x9)
        XCTAssertEqual(rect16x9.width, 430, accuracy: 1e-4)
        XCTAssertEqual(rect16x9.height, 430 / (9.0 / 16.0), accuracy: 1e-4)
        XCTAssertEqual(rect16x9.origin.x, 0, accuracy: 1e-4)
        XCTAssertEqual(rect16x9.origin.y, (932 - (430 / (9.0 / 16.0))) / 2.0, accuracy: 1e-4)
    }

    func testPreviewRectOniPhoneMiniViewport() {
        // iPhone X / XS / 11 Pro / 12 mini / 13 mini: 375 x 812
        let container = CGSize(width: 375, height: 812)

        let rect4x3 = calculatePreviewRect(containerSize: container, aspectRatio: .photo4x3)
        XCTAssertEqual(rect4x3.width, 375, accuracy: 1e-4)
        XCTAssertEqual(rect4x3.height, 500, accuracy: 1e-4)
        XCTAssertEqual(rect4x3.origin.x, 0, accuracy: 1e-4)
        XCTAssertEqual(rect4x3.origin.y, (812 - 500) / 2.0, accuracy: 1e-4)

        let rect1x1 = calculatePreviewRect(containerSize: container, aspectRatio: .square1x1)
        XCTAssertEqual(rect1x1.width, 375, accuracy: 1e-4)
        XCTAssertEqual(rect1x1.height, 375, accuracy: 1e-4)
        XCTAssertEqual(rect1x1.origin.x, 0, accuracy: 1e-4)
        XCTAssertEqual(rect1x1.origin.y, (812 - 375) / 2.0, accuracy: 1e-4)

        let rect16x9 = calculatePreviewRect(containerSize: container, aspectRatio: .widescreen16x9)
        XCTAssertEqual(rect16x9.width, 375, accuracy: 1e-4)
        XCTAssertEqual(rect16x9.height, 375 / (9.0 / 16.0), accuracy: 1e-4)
        XCTAssertEqual(rect16x9.origin.x, 0, accuracy: 1e-4)
        XCTAssertEqual(rect16x9.origin.y, (812 - (375 / (9.0 / 16.0))) / 2.0, accuracy: 1e-4)
    }

    func testPreviewRectEdgeToEdge16x9AndLetterboxBarsAcrossBrief004Viewports() {
        let viewports: [(CGSize, CGFloat, CGFloat)] = [
            (CGSize(width: 375, height: 686), 93.0, 155.5),
            (CGSize(width: 393, height: 715), 95.5, 161.0),
            (CGSize(width: 430, height: 795), 110.8333, 182.5)
        ]

        for (container, expected4x3Bar, expected1x1Bar) in viewports {
            // 16:9 must fill full container width edge-to-edge (zero side black bars)
            let rect16x9 = calculatePreviewRect(containerSize: container, aspectRatio: .widescreen16x9)
            XCTAssertEqual(rect16x9.width, container.width, accuracy: 1e-4)
            XCTAssertEqual(rect16x9.origin.x, 0.0, accuracy: 1e-4)
            XCTAssertLessThanOrEqual(rect16x9.height, container.height + 1e-4)

            // 4:3 must preserve distinct top and bottom solid black framing bars
            let rect4x3 = calculatePreviewRect(containerSize: container, aspectRatio: .photo4x3)
            let bottomInset4x3 = container.height - rect4x3.maxY
            XCTAssertEqual(rect4x3.width, container.width, accuracy: 1e-4)
            XCTAssertGreaterThan(rect4x3.origin.y, 0.0)
            XCTAssertGreaterThan(bottomInset4x3, 0.0)
            XCTAssertEqual(rect4x3.origin.y, expected4x3Bar, accuracy: 1e-3)
            XCTAssertEqual(bottomInset4x3, expected4x3Bar, accuracy: 1e-3)

            // 1:1 must preserve distinct top and bottom solid black framing bars
            let rect1x1 = calculatePreviewRect(containerSize: container, aspectRatio: .square1x1)
            let bottomInset1x1 = container.height - rect1x1.maxY
            XCTAssertEqual(rect1x1.width, container.width, accuracy: 1e-4)
            XCTAssertGreaterThan(rect1x1.origin.y, 0.0)
            XCTAssertGreaterThan(bottomInset1x1, 0.0)
            XCTAssertEqual(rect1x1.origin.y, expected1x1Bar, accuracy: 1e-3)
            XCTAssertEqual(bottomInset1x1, expected1x1Bar, accuracy: 1e-3)
        }

        // Verify constrained height (e.g. interruption banner shown) still bounds rect safely within container
        let bannerContainer = CGSize(width: 393, height: 685)
        let constrained16x9 = calculatePreviewRect(containerSize: bannerContainer, aspectRatio: .widescreen16x9)
        XCTAssertEqual(constrained16x9.height, 685.0, accuracy: 1e-4)
        XCTAssertLessThanOrEqual(constrained16x9.width, bannerContainer.width + 1e-4)
        XCTAssertGreaterThanOrEqual(constrained16x9.origin.x, 0.0)
    }

    func testPreviewRectSymmetricVerticalCenteringWithCollapsedDeckInsetAcrossViewports() {
        let collapsedDeckInset: CGFloat = 79.0
        let viewports: [(CGSize, CGFloat, CGFloat)] = [
            (CGSize(width: 375, height: 686), 53.5, 116.0),
            (CGSize(width: 393, height: 715), 56.0, 121.5),
            (CGSize(width: 430, height: 795), 71.3333, 143.0)
        ]

        for (container, expected4x3Gap, expected1x1Gap) in viewports {
            let usableHeight = container.height - collapsedDeckInset

            // 16:9 stays full-width edge-to-edge (zero side black bars) and vertically centered in full container
            let rect16x9 = calculatePreviewRect(
                containerSize: container,
                aspectRatio: .widescreen16x9,
                bottomOverlayInset: collapsedDeckInset
            )
            XCTAssertEqual(rect16x9.width, container.width, accuracy: 1e-4)
            XCTAssertEqual(rect16x9.origin.x, 0.0, accuracy: 1e-4)
            XCTAssertEqual(rect16x9.origin.y, (container.height - rect16x9.height) / 2.0, accuracy: 1e-4)

            // 4:3 centers symmetrically in the unobstructed gap above the collapsed bottom deck
            let rect4x3 = calculatePreviewRect(
                containerSize: container,
                aspectRatio: .photo4x3,
                bottomOverlayInset: collapsedDeckInset
            )
            let bottomGap4x3 = usableHeight - rect4x3.maxY
            XCTAssertEqual(rect4x3.width, container.width, accuracy: 1e-4)
            XCTAssertEqual(rect4x3.origin.x, 0.0, accuracy: 1e-4)
            XCTAssertGreaterThan(rect4x3.origin.y, 0.0)
            XCTAssertEqual(rect4x3.origin.y, bottomGap4x3, accuracy: 1e-4)
            XCTAssertEqual(rect4x3.origin.y, expected4x3Gap, accuracy: 1e-3)

            // 1:1 centers symmetrically in the unobstructed gap above the collapsed bottom deck
            let rect1x1 = calculatePreviewRect(
                containerSize: container,
                aspectRatio: .square1x1,
                bottomOverlayInset: collapsedDeckInset
            )
            let bottomGap1x1 = usableHeight - rect1x1.maxY
            XCTAssertEqual(rect1x1.width, container.width, accuracy: 1e-4)
            XCTAssertEqual(rect1x1.origin.x, 0.0, accuracy: 1e-4)
            XCTAssertGreaterThan(rect1x1.origin.y, 0.0)
            XCTAssertEqual(rect1x1.origin.y, bottomGap1x1, accuracy: 1e-4)
            XCTAssertEqual(rect1x1.origin.y, expected1x1Gap, accuracy: 1e-3)
        }
    }

    func testPreviewRectBottomOverlayInsetEdgeCases() {
        let container = CGSize(width: 393, height: 715)
        let baseline4x3 = calculatePreviewRect(containerSize: container, aspectRatio: .photo4x3, bottomOverlayInset: 0)
        let baseline1x1 = calculatePreviewRect(containerSize: container, aspectRatio: .square1x1, bottomOverlayInset: 0)

        // Negative and non-finite insets sanitize to 0
        for invalidInset in [-50.0, CGFloat.nan, CGFloat.infinity, -CGFloat.infinity] {
            XCTAssertEqual(
                calculatePreviewRect(containerSize: container, aspectRatio: .photo4x3, bottomOverlayInset: invalidInset),
                baseline4x3
            )
            XCTAssertEqual(
                calculatePreviewRect(containerSize: container, aspectRatio: .square1x1, bottomOverlayInset: invalidInset),
                baseline1x1
            )
        }

        // Oversized insets where rectHeight > availableAboveBottomDeck fall back safely to full-container centering
        for oversizedInset: CGFloat in [350.0, 715.0, 1200.0] {
            let rect4x3 = calculatePreviewRect(containerSize: container, aspectRatio: .photo4x3, bottomOverlayInset: oversizedInset)
            XCTAssertEqual(rect4x3, baseline4x3)

            let rect1x1 = calculatePreviewRect(containerSize: container, aspectRatio: .square1x1, bottomOverlayInset: oversizedInset)
            XCTAssertEqual(rect1x1, baseline1x1)
        }
    }

    func testPreviewRectZeroOrNegativeContainer() {
        XCTAssertEqual(calculatePreviewRect(containerSize: .zero, aspectRatio: .photo4x3), .zero)
        XCTAssertEqual(calculatePreviewRect(containerSize: .zero, aspectRatio: .photo4x3, bottomOverlayInset: 79), .zero)
        XCTAssertEqual(calculatePreviewRect(containerSize: CGSize(width: -10, height: 100), aspectRatio: .photo4x3), .zero)
        XCTAssertEqual(calculatePreviewRect(containerSize: CGSize(width: 100, height: -10), aspectRatio: .photo4x3), .zero)
        XCTAssertEqual(calculatePreviewRect(containerSize: CGSize(width: CGFloat.nan, height: 715), aspectRatio: .photo4x3, bottomOverlayInset: 79), .zero)
        XCTAssertEqual(calculatePreviewRect(containerSize: CGSize(width: 393, height: CGFloat.nan), aspectRatio: .square1x1, bottomOverlayInset: 79), .zero)
    }

    func testPreviewRectInsetZeroVsInset79SizeInvarianceAndBoundaryThreshold() {
        let viewports = [
            CGSize(width: 375, height: 686),
            CGSize(width: 393, height: 715),
            CGSize(width: 430, height: 795)
        ]

        // Inset must never shrink preview dimensions; 16:9 must stay completely identical between inset=0 and inset=79
        for container in viewports {
            for ratio in AspectRatio.allCases {
                let rectZero = calculatePreviewRect(containerSize: container, aspectRatio: ratio, bottomOverlayInset: 0)
                let rectInset = calculatePreviewRect(containerSize: container, aspectRatio: ratio, bottomOverlayInset: 79)

                XCTAssertEqual(rectInset.width, rectZero.width, accuracy: 1e-4)
                XCTAssertEqual(rectInset.height, rectZero.height, accuracy: 1e-4)
                XCTAssertEqual(rectInset.origin.x, rectZero.origin.x, accuracy: 1e-4)

                if ratio == .widescreen16x9 {
                    XCTAssertEqual(rectInset, rectZero)
                    XCTAssertEqual(rectInset.width, container.width, accuracy: 1e-4)
                    XCTAssertEqual(rectInset.origin.x, 0.0, accuracy: 1e-4)
                } else {
                    XCTAssertLessThan(rectInset.origin.y, rectZero.origin.y)
                }
            }
        }

        // Exact boundary threshold: when availableAboveBottomDeck == rectHeight (715 - 191 = 524 for 4:3 on 393 width), originY == 0
        let container = CGSize(width: 393, height: 715)
        let exactFitInset: CGFloat = 715.0 - 524.0
        let exactFitRect = calculatePreviewRect(containerSize: container, aspectRatio: .photo4x3, bottomOverlayInset: exactFitInset)
        XCTAssertEqual(exactFitRect.origin.y, 0.0, accuracy: 1e-4)
        XCTAssertEqual(exactFitRect.height, 524.0, accuracy: 1e-4)

        // 1 pt larger inset makes rectHeight > availableAboveBottomDeck, falling back to full-container centering
        let overflowRect = calculatePreviewRect(containerSize: container, aspectRatio: .photo4x3, bottomOverlayInset: exactFitInset + 1.0)
        let baselineRect = calculatePreviewRect(containerSize: container, aspectRatio: .photo4x3, bottomOverlayInset: 0)
        XCTAssertEqual(overflowRect, baselineRect)

        // Banner-constrained viewports with inset=79 keep 4:3 and 1:1 symmetrically centered in (height - 79)
        let banner393 = CGSize(width: 393, height: 685)
        let banner4x3 = calculatePreviewRect(containerSize: banner393, aspectRatio: .photo4x3, bottomOverlayInset: 79)
        XCTAssertEqual(banner4x3.origin.y, (685.0 - 79.0 - 524.0) / 2.0, accuracy: 1e-4)
        XCTAssertEqual(banner4x3.origin.y, (685.0 - 79.0) - banner4x3.maxY, accuracy: 1e-4)

        let banner1x1 = calculatePreviewRect(containerSize: banner393, aspectRatio: .square1x1, bottomOverlayInset: 79)
        XCTAssertEqual(banner1x1.origin.y, (685.0 - 79.0 - 393.0) / 2.0, accuracy: 1e-4)
        XCTAssertEqual(banner1x1.origin.y, (685.0 - 79.0) - banner1x1.maxY, accuracy: 1e-4)
    }

    func testPreviewRectSymmetricVerticalCenteringWithBrief005ShutterDeckInset() {
        let shutterDeckInset: CGFloat = 151.0
        let viewports: [(CGSize, CGFloat, CGFloat)] = [
            (CGSize(width: 375, height: 686), 17.5, 80.0),
            (CGSize(width: 393, height: 715), 20.0, 85.5),
            (CGSize(width: 430, height: 795), 35.3333, 107.0)
        ]

        for (container, expected4x3Gap, expected1x1Gap) in viewports {
            let usableHeight = container.height - shutterDeckInset

            // 16:9 stays full-width edge-to-edge (zero side black bars)
            let rect16x9 = calculatePreviewRect(
                containerSize: container,
                aspectRatio: .widescreen16x9,
                bottomOverlayInset: shutterDeckInset
            )
            XCTAssertEqual(rect16x9.width, container.width, accuracy: 1e-4)
            XCTAssertEqual(rect16x9.origin.x, 0.0, accuracy: 1e-4)

            // 4:3 centers symmetrically in unobstructed gap above collapsed shutter deck
            let rect4x3 = calculatePreviewRect(
                containerSize: container,
                aspectRatio: .photo4x3,
                bottomOverlayInset: shutterDeckInset
            )
            let bottomGap4x3 = usableHeight - rect4x3.maxY
            XCTAssertEqual(rect4x3.width, container.width, accuracy: 1e-4)
            XCTAssertEqual(rect4x3.origin.x, 0.0, accuracy: 1e-4)
            XCTAssertEqual(rect4x3.origin.y, bottomGap4x3, accuracy: 1e-4)
            XCTAssertEqual(rect4x3.origin.y, expected4x3Gap, accuracy: 1e-3)

            // 1:1 centers symmetrically in unobstructed gap above collapsed shutter deck
            let rect1x1 = calculatePreviewRect(
                containerSize: container,
                aspectRatio: .square1x1,
                bottomOverlayInset: shutterDeckInset
            )
            let bottomGap1x1 = usableHeight - rect1x1.maxY
            XCTAssertEqual(rect1x1.width, container.width, accuracy: 1e-4)
            XCTAssertEqual(rect1x1.origin.x, 0.0, accuracy: 1e-4)
            XCTAssertEqual(rect1x1.origin.y, bottomGap1x1, accuracy: 1e-4)
            XCTAssertEqual(rect1x1.origin.y, expected1x1Gap, accuracy: 1e-3)
        }
    }

    func testPreviewRectBrief005ShutterDeckInvarianceAndBannerViewportSymmetry() {
        let shutterDeckInset: CGFloat = 151.0
        let viewports = [
            CGSize(width: 375, height: 686),
            CGSize(width: 393, height: 715),
            CGSize(width: 430, height: 795)
        ]

        // Brief 005 shutter deck inset must preserve 16:9 edge-to-edge width & rect size invariance
        for container in viewports {
            for ratio in AspectRatio.allCases {
                let rectZero = calculatePreviewRect(containerSize: container, aspectRatio: ratio, bottomOverlayInset: 0)
                let rectShutter = calculatePreviewRect(containerSize: container, aspectRatio: ratio, bottomOverlayInset: shutterDeckInset)

                XCTAssertEqual(rectShutter.width, rectZero.width, accuracy: 1e-4)
                XCTAssertEqual(rectShutter.height, rectZero.height, accuracy: 1e-4)
                XCTAssertEqual(rectShutter.origin.x, 0.0, accuracy: 1e-4)

                if ratio == .widescreen16x9 {
                    XCTAssertEqual(rectShutter, rectZero)
                } else {
                    XCTAssertGreaterThan(rectShutter.origin.y, 0.0)
                    XCTAssertLessThan(rectShutter.origin.y, rectZero.origin.y)
                }
            }
        }

        // Banner-constrained viewport (e.g., 393 x 685) with inset=151 still centers 4:3 and 1:1 symmetrically
        let banner393 = CGSize(width: 393, height: 685)
        let banner4x3 = calculatePreviewRect(containerSize: banner393, aspectRatio: .photo4x3, bottomOverlayInset: shutterDeckInset)
        XCTAssertEqual(banner4x3.origin.y, 5.0, accuracy: 1e-4)
        XCTAssertEqual(banner4x3.origin.y, (685.0 - shutterDeckInset) - banner4x3.maxY, accuracy: 1e-4)

        let banner1x1 = calculatePreviewRect(containerSize: banner393, aspectRatio: .square1x1, bottomOverlayInset: shutterDeckInset)
        XCTAssertEqual(banner1x1.origin.y, 70.5, accuracy: 1e-4)
        XCTAssertEqual(banner1x1.origin.y, (685.0 - shutterDeckInset) - banner1x1.maxY, accuracy: 1e-4)
    }
}
