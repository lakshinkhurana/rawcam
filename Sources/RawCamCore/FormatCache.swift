import Foundation

public struct FormatCacheEntry: Codable, Equatable, Sendable {
    public let deviceKind: DeviceKind
    public let formatDimensions: PixelDimensions
    public let maxPhotoDimensions: PixelDimensions
    public let hasBayerRAW: Bool

    public init(
        deviceKind: DeviceKind,
        formatDimensions: PixelDimensions,
        maxPhotoDimensions: PixelDimensions,
        hasBayerRAW: Bool
    ) {
        self.deviceKind = deviceKind
        self.formatDimensions = formatDimensions
        self.maxPhotoDimensions = maxPhotoDimensions
        self.hasBayerRAW = hasBayerRAW
    }
}

public struct DeviceFormatCache: Codable, Equatable, Sendable {
    public let cacheKey: String
    public let entries: [String: FormatCacheEntry]

    public init(cacheKey: String, entries: [String: FormatCacheEntry]) {
        self.cacheKey = cacheKey
        self.entries = entries
    }

    public func entry(for kind: DeviceKind) -> FormatCacheEntry? {
        entries[kind.rawValue]
    }
}
