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

public struct FormatRankCandidate: Equatable, Sendable {
    public let is4x3: Bool
    public let mediaSubTypePriority: Int
    public let maxPhotoPixels: Int
    public let isVideoBinned: Bool
    public let maxFrameRate: Double
    public let videoPixels: Int

    public init(
        is4x3: Bool,
        mediaSubTypePriority: Int,
        maxPhotoPixels: Int,
        isVideoBinned: Bool,
        maxFrameRate: Double,
        videoPixels: Int
    ) {
        self.is4x3 = is4x3
        self.mediaSubTypePriority = mediaSubTypePriority
        self.maxPhotoPixels = maxPhotoPixels
        self.isVideoBinned = isVideoBinned
        self.maxFrameRate = maxFrameRate
        self.videoPixels = videoPixels
    }
}

public enum FormatSelector {
    public static func mediaSubTypePriority(_ subType: UInt32) -> Int {
        switch subType {
        case 0x34323066: // '420f'
            return 0
        case 0x34323076: // '420v'
            return 1
        default:
            let firstByte = UInt8((subType >> 24) & 0xff)
            return firstByte == 0x78 ? 3 : 2 // 'x...' 10-bit ranked last
        }
    }

    public static func ranksHigher(_ lhs: FormatRankCandidate, _ rhs: FormatRankCandidate) -> Bool {
        if lhs.is4x3 != rhs.is4x3 {
            return lhs.is4x3
        }
        if lhs.mediaSubTypePriority != rhs.mediaSubTypePriority {
            return lhs.mediaSubTypePriority < rhs.mediaSubTypePriority
        }
        if lhs.maxPhotoPixels != rhs.maxPhotoPixels {
            return lhs.maxPhotoPixels > rhs.maxPhotoPixels
        }
        if lhs.isVideoBinned != rhs.isVideoBinned {
            return lhs.isVideoBinned
        }
        if abs(lhs.maxFrameRate - rhs.maxFrameRate) > 0.1 {
            return lhs.maxFrameRate < rhs.maxFrameRate
        }
        return lhs.videoPixels > rhs.videoPixels
    }
}
