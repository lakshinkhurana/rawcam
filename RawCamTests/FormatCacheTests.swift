import XCTest
import RawCamCore

final class FormatCacheTests: XCTestCase {
    func testFormatCacheEntryEncodingAndDecoding() throws {
        let entry = FormatCacheEntry(
            deviceKind: .wide,
            formatDimensions: PixelDimensions(width: 1920, height: 1080),
            maxPhotoDimensions: PixelDimensions(width: 4032, height: 3024),
            hasBayerRAW: true
        )

        let encoder = JSONEncoder()
        let data = try encoder.encode(entry)

        let decoder = JSONDecoder()
        let decoded = try decoder.decode(FormatCacheEntry.self, from: data)

        XCTAssertEqual(entry, decoded)
        XCTAssertEqual(decoded.deviceKind, .wide)
        XCTAssertEqual(decoded.formatDimensions.width, 1920)
        XCTAssertEqual(decoded.formatDimensions.height, 1080)
        XCTAssertEqual(decoded.maxPhotoDimensions.width, 4032)
        XCTAssertEqual(decoded.maxPhotoDimensions.height, 3024)
        XCTAssertTrue(decoded.hasBayerRAW)
    }

    func testDeviceFormatCacheEncodingAndDecoding() throws {
        let wideEntry = FormatCacheEntry(
            deviceKind: .wide,
            formatDimensions: PixelDimensions(width: 1920, height: 1080),
            maxPhotoDimensions: PixelDimensions(width: 4032, height: 3024),
            hasBayerRAW: true
        )
        let ultraWideEntry = FormatCacheEntry(
            deviceKind: .ultraWide,
            formatDimensions: PixelDimensions(width: 1920, height: 1080),
            maxPhotoDimensions: PixelDimensions(width: 4032, height: 3024),
            hasBayerRAW: true
        )
        let teleEntry = FormatCacheEntry(
            deviceKind: .telephoto,
            formatDimensions: PixelDimensions(width: 1920, height: 1080),
            maxPhotoDimensions: PixelDimensions(width: 4032, height: 3024),
            hasBayerRAW: false
        )

        let cache = DeviceFormatCache(
            cacheKey: "iPhone14,2_17.4",
            entries: [
                DeviceKind.wide.rawValue: wideEntry,
                DeviceKind.ultraWide.rawValue: ultraWideEntry,
                DeviceKind.telephoto.rawValue: teleEntry
            ]
        )

        let encoder = JSONEncoder()
        let data = try encoder.encode(cache)

        let decoder = JSONDecoder()
        let decoded = try decoder.decode(DeviceFormatCache.self, from: data)

        XCTAssertEqual(cache, decoded)
        XCTAssertEqual(decoded.cacheKey, "iPhone14,2_17.4")
        XCTAssertEqual(decoded.entry(for: .wide), wideEntry)
        XCTAssertEqual(decoded.entry(for: .ultraWide), ultraWideEntry)
        XCTAssertEqual(decoded.entry(for: .telephoto), teleEntry)
        XCTAssertNil(decoded.entries["nonExistent"])
    }
}
