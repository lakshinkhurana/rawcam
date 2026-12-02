import Foundation

public struct PixelDimensions: Codable, Equatable, Hashable, Sendable {
    public let width: Int
    public let height: Int

    public var pixelCount: Int { width * height }

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}
