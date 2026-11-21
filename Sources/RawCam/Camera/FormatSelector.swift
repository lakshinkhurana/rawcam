import CoreMedia

extension CMVideoDimensions: @retroactive Equatable {
    public static func == (lhs: CMVideoDimensions, rhs: CMVideoDimensions) -> Bool {
        lhs.width == rhs.width && lhs.height == rhs.height
    }
}

public struct FormatDescriptor: Equatable {
    public let id: String
    public let dimensions: CMVideoDimensions
    public let supportedMaxPhotoDimensions: [CMVideoDimensions]
    public let maxFrameRate: Double
    public let rawFormats: [OSType]
    public let bayerRawFormats: [OSType]
    public var hasBayerRAW: Bool { !bayerRawFormats.isEmpty }

    public init(
        id: String,
        dimensions: CMVideoDimensions,
        supportedMaxPhotoDimensions: [CMVideoDimensions],
        maxFrameRate: Double,
        rawFormats: [OSType],
        bayerRawFormats: [OSType]
    ) {
        self.id = id
        self.dimensions = dimensions
        self.supportedMaxPhotoDimensions = supportedMaxPhotoDimensions
        self.maxFrameRate = maxFrameRate
        self.rawFormats = rawFormats
        self.bayerRawFormats = bayerRawFormats
    }
}

public enum FormatSelectionDecision: Equatable {
    case use60fps(FormatDescriptor)
    case fallbackToBayer(chosen: FormatDescriptor, reason: String)
    case unsupported(reason: String)
}

public func selectOptimalFormat(photoPresetFormat: FormatDescriptor, candidate60fpsFormat: FormatDescriptor?) -> FormatSelectionDecision {
    guard let candidate = candidate60fpsFormat else {
        return photoPresetFormat.hasBayerRAW
            ? .use60fps(photoPresetFormat)
            : .unsupported(reason: "No Bayer RAW format available in default format")
    }

    if candidate.hasBayerRAW {
        return .use60fps(candidate)
    } else if photoPresetFormat.hasBayerRAW {
        return .fallbackToBayer(
            chosen: photoPresetFormat,
            reason: "60fps candidate format lacks true Bayer RAW support; reverting to default format"
        )
    } else {
        return .unsupported(reason: "Neither candidate nor default format supports true Bayer RAW")
    }
}
