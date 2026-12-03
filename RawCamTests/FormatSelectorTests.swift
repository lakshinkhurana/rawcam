import XCTest
@testable import RawCamCore

final class FormatSelectorTests: XCTestCase {
    func testPixelDimensionsEqualityAndHashability() {
        let dim1 = PixelDimensions(width: 4032, height: 3024)
        let dim2 = PixelDimensions(width: 4032, height: 3024)
        let dim3 = PixelDimensions(width: 3024, height: 4032)

        XCTAssertEqual(dim1, dim2)
        XCTAssertNotEqual(dim1, dim3)

        let set: Set<PixelDimensions> = [dim1, dim2, dim3]
        XCTAssertEqual(set.count, 2)
    }

    func testPixelDimensionsPixelCountAndCodable() throws {
        let dims = PixelDimensions(width: 8064, height: 6048)
        XCTAssertEqual(dims.pixelCount, 48_771_072)

        let data = try JSONEncoder().encode(dims)
        let decoded = try JSONDecoder().decode(PixelDimensions.self, from: data)
        XCTAssertEqual(decoded, dims)
    }

    func testMediaSubTypePriority() {
        XCTAssertEqual(FormatSelector.mediaSubTypePriority(0x34323066), 0) // '420f'
        XCTAssertEqual(FormatSelector.mediaSubTypePriority(0x34323076), 1) // '420v'

        // Other non-10-bit formats -> 2
        XCTAssertEqual(FormatSelector.mediaSubTypePriority(0x42475241), 2) // 'BGRA'
        XCTAssertEqual(FormatSelector.mediaSubTypePriority(0x32767579), 2) // '2vuy'
        XCTAssertEqual(FormatSelector.mediaSubTypePriority(0x77343230), 2) // 'w420' (adjacent to 'x')
        XCTAssertEqual(FormatSelector.mediaSubTypePriority(0x79343230), 2) // 'y420' (adjacent to 'x')
        XCTAssertEqual(FormatSelector.mediaSubTypePriority(0x58343230), 2) // 'X420' (uppercase 'X')

        // 'x...' 10-bit formats -> 3
        XCTAssertEqual(FormatSelector.mediaSubTypePriority(0x78343230), 3) // 'x420'
        XCTAssertEqual(FormatSelector.mediaSubTypePriority(0x78343232), 3) // 'x422'
        XCTAssertEqual(FormatSelector.mediaSubTypePriority(0x78343434), 3) // 'x444'
    }

    func testRanksHigherPrefers4x3OverNon4x3() {
        let format4x3 = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 3,
            maxPhotoPixels: 12_192_768,
            isVideoBinned: false,
            maxFrameRate: 120.0,
            videoPixels: 640 * 480
        )
        let format16x9 = FormatRankCandidate(
            is4x3: false,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 48_771_072,
            isVideoBinned: true,
            maxFrameRate: 30.0,
            videoPixels: 3840 * 2160
        )

        XCTAssertTrue(FormatSelector.ranksHigher(format4x3, format16x9))
        XCTAssertFalse(FormatSelector.ranksHigher(format16x9, format4x3))
    }

    func testRanksHigherMediaSubTypePriorityAscending() {
        let p0 = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0, // '420f'
            maxPhotoPixels: 12_192_768,
            isVideoBinned: false,
            maxFrameRate: 60.0,
            videoPixels: 1440 * 1080
        )
        let p1 = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 1, // '420v'
            maxPhotoPixels: 48_771_072,
            isVideoBinned: true,
            maxFrameRate: 30.0,
            videoPixels: 4032 * 3024
        )
        let p2 = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 2, // 'BGRA'
            maxPhotoPixels: 48_771_072,
            isVideoBinned: true,
            maxFrameRate: 30.0,
            videoPixels: 4032 * 3024
        )
        let p3 = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 3, // 'x420'
            maxPhotoPixels: 48_771_072,
            isVideoBinned: true,
            maxFrameRate: 30.0,
            videoPixels: 4032 * 3024
        )

        XCTAssertTrue(FormatSelector.ranksHigher(p0, p1))
        XCTAssertFalse(FormatSelector.ranksHigher(p1, p0))
        XCTAssertTrue(FormatSelector.ranksHigher(p1, p2))
        XCTAssertFalse(FormatSelector.ranksHigher(p2, p1))
        XCTAssertTrue(FormatSelector.ranksHigher(p2, p3))
        XCTAssertFalse(FormatSelector.ranksHigher(p3, p2))
    }

    func testRanksHigherMaxPhotoPixelsBeatsVideoBinned() {
        let higherPhotoUnbinned = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 4032 * 3024,
            isVideoBinned: false,
            maxFrameRate: 60.0,
            videoPixels: 1440 * 1080
        )
        let lowerPhotoBinned = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 1440 * 1080,
            isVideoBinned: true,
            maxFrameRate: 30.0,
            videoPixels: 1440 * 1080
        )

        XCTAssertTrue(FormatSelector.ranksHigher(higherPhotoUnbinned, lowerPhotoBinned))
        XCTAssertFalse(FormatSelector.ranksHigher(lowerPhotoBinned, higherPhotoUnbinned))
    }

    func testRanksHigherPrefersVideoBinnedOnMaxPhotoPixelsTie() {
        let binned48MP = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 8064 * 6048,
            isVideoBinned: true,
            maxFrameRate: 60.0,
            videoPixels: 1920 * 1440
        )
        let unbinned48MP = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 8064 * 6048,
            isVideoBinned: false,
            maxFrameRate: 30.0,
            videoPixels: 4032 * 3024
        )

        XCTAssertTrue(FormatSelector.ranksHigher(binned48MP, unbinned48MP))
        XCTAssertFalse(FormatSelector.ranksHigher(unbinned48MP, binned48MP))
    }

    func testRanksHigherMaxFrameRateToleranceAndVideoPixelsFallthrough() {
        // Difference > 0.1: 30.0 fps beats 60.0 fps even with smaller videoPixels
        let fps30 = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 8064 * 6048,
            isVideoBinned: true,
            maxFrameRate: 30.0,
            videoPixels: 1920 * 1440
        )
        let fps60 = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 8064 * 6048,
            isVideoBinned: true,
            maxFrameRate: 60.0,
            videoPixels: 4032 * 3024
        )
        XCTAssertTrue(FormatSelector.ranksHigher(fps30, fps60))
        XCTAssertFalse(FormatSelector.ranksHigher(fps60, fps30))

        // Difference > 0.1 boundary: 30.0 vs 30.2 prefers 30.0
        let fps302 = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 8064 * 6048,
            isVideoBinned: true,
            maxFrameRate: 30.2,
            videoPixels: 4032 * 3024
        )
        XCTAssertTrue(FormatSelector.ranksHigher(fps30, fps302))
        XCTAssertFalse(FormatSelector.ranksHigher(fps302, fps30))

        // Difference <= 0.1: 29.97 vs 30.0 falls through to videoPixels descending
        let ntscSmallerVideo = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 8064 * 6048,
            isVideoBinned: true,
            maxFrameRate: 29.97,
            videoPixels: 1920 * 1440
        )
        let exact30LargerVideo = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 8064 * 6048,
            isVideoBinned: true,
            maxFrameRate: 30.0,
            videoPixels: 4032 * 3024
        )
        XCTAssertTrue(FormatSelector.ranksHigher(exact30LargerVideo, ntscSmallerVideo))
        XCTAssertFalse(FormatSelector.ranksHigher(ntscSmallerVideo, exact30LargerVideo))

        let ntscLargerVideo = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 8064 * 6048,
            isVideoBinned: true,
            maxFrameRate: 29.97,
            videoPixels: 4032 * 3024
        )
        let exact30SmallerVideo = FormatRankCandidate(
            is4x3: true,
            mediaSubTypePriority: 0,
            maxPhotoPixels: 8064 * 6048,
            isVideoBinned: true,
            maxFrameRate: 30.0,
            videoPixels: 1920 * 1440
        )
        XCTAssertTrue(FormatSelector.ranksHigher(ntscLargerVideo, exact30SmallerVideo))
        XCTAssertFalse(FormatSelector.ranksHigher(exact30SmallerVideo, ntscLargerVideo))
    }

    func testRanksHigherStrictWeakOrderingAndIrreflexivity() {
        let c1 = FormatRankCandidate(is4x3: true, mediaSubTypePriority: 0, maxPhotoPixels: 48_771_072, isVideoBinned: true, maxFrameRate: 30.0, videoPixels: 4032 * 3024)
        let c2 = FormatRankCandidate(is4x3: true, mediaSubTypePriority: 0, maxPhotoPixels: 48_771_072, isVideoBinned: true, maxFrameRate: 30.0, videoPixels: 1920 * 1440)
        let c3 = FormatRankCandidate(is4x3: true, mediaSubTypePriority: 0, maxPhotoPixels: 48_771_072, isVideoBinned: true, maxFrameRate: 60.0, videoPixels: 4032 * 3024)
        let c4 = FormatRankCandidate(is4x3: true, mediaSubTypePriority: 0, maxPhotoPixels: 48_771_072, isVideoBinned: false, maxFrameRate: 30.0, videoPixels: 4032 * 3024)
        let c5 = FormatRankCandidate(is4x3: true, mediaSubTypePriority: 0, maxPhotoPixels: 12_192_768, isVideoBinned: true, maxFrameRate: 30.0, videoPixels: 4032 * 3024)
        let c6 = FormatRankCandidate(is4x3: true, mediaSubTypePriority: 1, maxPhotoPixels: 48_771_072, isVideoBinned: true, maxFrameRate: 30.0, videoPixels: 4032 * 3024)
        let c7 = FormatRankCandidate(is4x3: false, mediaSubTypePriority: 0, maxPhotoPixels: 48_771_072, isVideoBinned: true, maxFrameRate: 30.0, videoPixels: 4032 * 3024)

        let expectedOrder = [c1, c2, c3, c4, c5, c6, c7]
        for candidate in expectedOrder {
            XCTAssertFalse(FormatSelector.ranksHigher(candidate, candidate))
        }

        let sorted = [c7, c4, c1, c6, c3, c5, c2].sorted(by: FormatSelector.ranksHigher)
        XCTAssertEqual(sorted, expectedOrder)
    }
}
