import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public enum AspectRatio: String, CaseIterable, Identifiable, Sendable {
    case photo4x3 = "4:3"
    case widescreen16x9 = "16:9"
    case square1x1 = "1:1"

    public var id: String { rawValue }

    public var portraitRatio: CGFloat {
        switch self {
        case .photo4x3:
            return 3.0 / 4.0
        case .widescreen16x9:
            return 9.0 / 16.0
        case .square1x1:
            return 1.0
        }
    }
}

public func calculatePreviewRect(
    containerSize: CGSize,
    aspectRatio: AspectRatio,
    bottomOverlayInset: CGFloat = 0
) -> CGRect {
    guard containerSize.width > 0, containerSize.height > 0 else { return .zero }

    let targetRatio = aspectRatio.portraitRatio
    var rectWidth = containerSize.width
    var rectHeight = rectWidth / targetRatio

    if rectHeight > containerSize.height {
        rectHeight = containerSize.height
        rectWidth = rectHeight * targetRatio
    }

    let originX = (containerSize.width - rectWidth) / 2.0
    let safeBottomInset = max(0, bottomOverlayInset.isFinite ? bottomOverlayInset : 0)
    let availableAboveBottomDeck = containerSize.height - safeBottomInset
    let originY: CGFloat
    if rectHeight <= availableAboveBottomDeck {
        originY = (availableAboveBottomDeck - rectHeight) / 2.0
    } else {
        originY = max(0, (containerSize.height - rectHeight) / 2.0)
    }

    return CGRect(x: originX, y: originY, width: rectWidth, height: rectHeight)
}

public func previewLayerPoint(
    for point: CGPoint, viewportSize: CGSize, layerBounds: CGRect, scale: CGFloat
) -> CGPoint? {
    guard point.x.isFinite, point.y.isFinite,
          viewportSize.width.isFinite, viewportSize.height.isFinite,
          viewportSize.width > 0, viewportSize.height > 0,
          layerBounds.origin.x.isFinite, layerBounds.origin.y.isFinite,
          layerBounds.width.isFinite, layerBounds.height.isFinite,
          layerBounds.width > 0, layerBounds.height > 0,
          abs(layerBounds.width - viewportSize.width) < 0.5,
          abs(layerBounds.height - viewportSize.height) < 0.5,
          scale.isFinite, scale >= 1,
          point.x >= 0, point.x <= viewportSize.width,
          point.y >= 0, point.y <= viewportSize.height else { return nil }
    return CGPoint(
        x: layerBounds.midX + (point.x - viewportSize.width / 2) / scale,
        y: layerBounds.midY + (point.y - viewportSize.height / 2) / scale
    )
}

public func calculateNormalizedCropRect(aspectRatio: AspectRatio, sensorWidth: Int, sensorHeight: Int) -> CGRect {
    guard sensorWidth > 0, sensorHeight > 0 else { return .zero }

    // Physical sensor space is landscape:
    // sensorWidth corresponds to the portrait vertical axis.
    // sensorHeight corresponds to the portrait horizontal axis.
    let targetRatio = Double(aspectRatio.portraitRatio)
    let sensorAspect = Double(sensorHeight) / Double(sensorWidth)

    let normWidth: Double
    let normHeight: Double

    if abs(targetRatio - sensorAspect) < 1e-6 {
        normWidth = 1.0
        normHeight = 1.0
    } else if targetRatio > sensorAspect {
        // Wider than native portrait (e.g. 1:1 square) -> crop sensor width
        let cropSensorWidth = Double(sensorHeight) / targetRatio
        normWidth = cropSensorWidth / Double(sensorWidth)
        normHeight = 1.0
    } else {
        // Taller/narrower than native portrait (e.g. 16:9 widescreen) -> crop sensor height
        let cropSensorHeight = Double(sensorWidth) * targetRatio
        normWidth = 1.0
        normHeight = cropSensorHeight / Double(sensorHeight)
    }

    let originX = (1.0 - normWidth) / 2.0
    let originY = (1.0 - normHeight) / 2.0

    return CGRect(x: originX, y: originY, width: normWidth, height: normHeight)
}
