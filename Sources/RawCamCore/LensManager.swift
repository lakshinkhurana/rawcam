import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public enum DeviceKind: String, Codable, Equatable, Sendable {
    case ultraWide, wide, telephoto
}

public enum LensOption: Equatable, Hashable, Identifiable, Sendable {
    case ultraWide
    case wide
    case sensorCrop
    case telephoto(factor: Int)

    public var id: String { displayName }

    public var displayName: String {
        switch self {
        case .ultraWide:
            return ".5"
        case .wide:
            return "1x"
        case .sensorCrop:
            return "2x"
        case .telephoto(let factor):
            return "\(factor)x"
        }
    }

    public var zoomFactor: CGFloat {
        switch self {
        case .sensorCrop:
            return 2.0
        default:
            return 1.0
        }
    }

    public var targetDeviceKind: DeviceKind {
        switch self {
        case .ultraWide:
            return .ultraWide
        case .wide, .sensorCrop:
            return .wide
        case .telephoto:
            return .telephoto
        }
    }
}

public struct LensDescriptor: Equatable, Sendable {
    public let option: LensOption
    public let deviceKind: DeviceKind
    public let physicalAperture: Float

    public var formattedAperture: String {
        "ƒ/\(String(format: "%.1f", physicalAperture))"
    }

    public init(option: LensOption, deviceKind: DeviceKind, physicalAperture: Float) {
        self.option = option
        self.deviceKind = deviceKind
        self.physicalAperture = physicalAperture
    }
}
