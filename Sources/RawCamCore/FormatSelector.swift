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

public struct FormatDescriptor: Equatable, Sendable {
    public let id: String
    public let dimensions: PixelDimensions
    public let supportedMaxPhotoDimensions: [PixelDimensions]
    public let minFrameRate: Double
    public let maxFrameRate: Double
    public let rawFormats: [UInt32]
    public let bayerRawFormats: [UInt32]

    public var hasBayerRAW: Bool { !bayerRawFormats.isEmpty }
    public var supports30fps: Bool { maxFrameRate >= 29.9 && minFrameRate <= 30.01 }

    public init(
        id: String,
        dimensions: PixelDimensions,
        supportedMaxPhotoDimensions: [PixelDimensions],
        minFrameRate: Double,
        maxFrameRate: Double,
        rawFormats: [UInt32],
        bayerRawFormats: [UInt32]
    ) {
        self.id = id
        self.dimensions = dimensions
        self.supportedMaxPhotoDimensions = supportedMaxPhotoDimensions
        self.minFrameRate = minFrameRate
        self.maxFrameRate = maxFrameRate
        self.rawFormats = rawFormats
        self.bayerRawFormats = bayerRawFormats
    }
}

public enum FormatSelectionDecision: Equatable, Sendable {
    case selected(FormatDescriptor)
    case unsupported(reason: String)
}

public func selectOptimalFormat(candidates: [FormatDescriptor]) -> FormatSelectionDecision {
    let eligible = candidates.filter { $0.supports30fps && $0.hasBayerRAW }
    guard let best = eligible.max(by: {
        let maxA = $0.supportedMaxPhotoDimensions.map(\.pixelCount).max() ?? 0
        let maxB = $1.supportedMaxPhotoDimensions.map(\.pixelCount).max() ?? 0
        return maxA < maxB
    }) else {
        return .unsupported(reason: "No Bayer RAW format supporting 30fps found")
    }
    return .selected(best)
}
