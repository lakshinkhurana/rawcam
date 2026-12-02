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
}
