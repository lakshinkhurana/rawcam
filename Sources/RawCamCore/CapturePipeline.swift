import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public enum PhotoResolutionPreference: String, CaseIterable, Identifiable, Sendable {
    case maxSupported48MP = "MAX"
    case standard12MP = "12MP"

    public var id: String { rawValue }
}

public enum BayerFormatDecision: Equatable, Sendable {
    case selected(pixelFormat: UInt32, fourCC: String)
    case unsupported(reason: String)
}

public struct DNGCropRect: Equatable, Sendable {
    public let normalizedRect: CGRect
    public let originX: Int
    public let originY: Int
    public let width: Int
    public let height: Int
    public let isFullSensor: Bool

    public init(
        normalizedRect: CGRect,
        originX: Int,
        originY: Int,
        width: Int,
        height: Int,
        isFullSensor: Bool
    ) {
        self.normalizedRect = normalizedRect
        self.originX = originX
        self.originY = originY
        self.width = width
        self.height = height
        self.isFullSensor = isFullSensor
    }
}

public struct CaptureResultRecord: Equatable, Sendable {
    public let lensName: String
    public let aspectRatio: AspectRatio
    public let zoomFactor: Double
    public let pixelFormatFourCC: String
    public let isBayerRAW: Bool
    public let isAppleProRAWEnabled: Bool
    public let requestedDimensions: PixelDimensions
    public let resolvedDimensions: PixelDimensions
    public let actualBufferDimensions: PixelDimensions
    public let appliedCrop: DNGCropRect?
    public let dngCropMetadataAttached: Bool
    public let dngByteCount: Int
    public let iso: Float
    public let exposureDurationSeconds: Double
    public let aperture: Float
    public let savedToPhotos: Bool
    public let errorMessage: String?

    public init(
        lensName: String,
        aspectRatio: AspectRatio,
        zoomFactor: Double,
        pixelFormatFourCC: String,
        isBayerRAW: Bool,
        isAppleProRAWEnabled: Bool,
        requestedDimensions: PixelDimensions,
        resolvedDimensions: PixelDimensions,
        actualBufferDimensions: PixelDimensions,
        appliedCrop: DNGCropRect?,
        dngCropMetadataAttached: Bool,
        dngByteCount: Int,
        iso: Float,
        exposureDurationSeconds: Double,
        aperture: Float,
        savedToPhotos: Bool,
        errorMessage: String?
    ) {
        self.lensName = lensName
        self.aspectRatio = aspectRatio
        self.zoomFactor = zoomFactor
        self.pixelFormatFourCC = pixelFormatFourCC
        self.isBayerRAW = isBayerRAW
        self.isAppleProRAWEnabled = isAppleProRAWEnabled
        self.requestedDimensions = requestedDimensions
        self.resolvedDimensions = resolvedDimensions
        self.actualBufferDimensions = actualBufferDimensions
        self.appliedCrop = appliedCrop
        self.dngCropMetadataAttached = dngCropMetadataAttached
        self.dngByteCount = dngByteCount
        self.iso = iso
        self.exposureDurationSeconds = exposureDurationSeconds
        self.aperture = aperture
        self.savedToPhotos = savedToPhotos
        self.errorMessage = errorMessage
    }
}

public enum CapturePipeline {
    public static let preferredBayerBGGR: UInt32 = 0x62676734 // 'bgg4'
    private static let standard12MPPixelCap = 13_000_000

    public static func selectBayerRawPixelFormat(
        bayerFormats: [UInt32],
        dngSupportedFormats: [UInt32]?
    ) -> BayerFormatDecision {
        guard !bayerFormats.isEmpty else {
            return .unsupported(reason: "No Bayer RAW pixel format available")
        }

        let candidates: [UInt32]
        if let dngSupported = dngSupportedFormats {
            let dngSet = Set(dngSupported)
            candidates = bayerFormats.filter { dngSet.contains($0) }
            if candidates.isEmpty {
                return .unsupported(reason: "No Bayer RAW pixel format supported for DNG output")
            }
        } else {
            candidates = bayerFormats
        }

        let chosen = candidates.contains(preferredBayerBGGR) ? preferredBayerBGGR : candidates[0]
        return .selected(pixelFormat: chosen, fourCC: formatFourCC(chosen))
    }

    public static func candidatePhotoDimensionsDescending(
        supported: [PixelDimensions],
        preference: PhotoResolutionPreference
    ) -> [PixelDimensions] {
        var seen = Set<PixelDimensions>()
        var distinctValid: [PixelDimensions] = []
        distinctValid.reserveCapacity(supported.count)

        for dim in supported where dim.width > 0 && dim.height > 0 {
            if seen.insert(dim).inserted {
                distinctValid.append(dim)
            }
        }

        let sortedDescending = distinctValid.sorted { lhs, rhs in
            if lhs.pixelCount != rhs.pixelCount {
                return lhs.pixelCount > rhs.pixelCount
            }
            return lhs.width > rhs.width
        }

        guard !sortedDescending.isEmpty else { return [] }

        switch preference {
        case .maxSupported48MP:
            return sortedDescending
        case .standard12MP:
            let capped = sortedDescending.filter { $0.pixelCount <= standard12MPPixelCap }
            if !capped.isEmpty {
                return capped
            }
            // Fall back to smallest entry if all supported dimensions exceed 13MP.
            if let smallest = sortedDescending.last {
                return [smallest]
            }
            return []
        }
    }

    public static func nextFallbackDimensions(
        after failed: PixelDimensions,
        supported: [PixelDimensions]
    ) -> PixelDimensions? {
        let valid = supported.filter { $0.width > 0 && $0.height > 0 }
        let smaller = valid.filter { $0.pixelCount < failed.pixelCount }
        guard !smaller.isEmpty else { return nil }

        if failed.pixelCount > standard12MPPixelCap {
            let capped = smaller.filter { $0.pixelCount <= standard12MPPixelCap }
            if let best12MP = capped.max(by: { $0.pixelCount < $1.pixelCount }) {
                return best12MP
            }
        }

        return smaller.max { $0.pixelCount < $1.pixelCount }
    }

    public static func calculateCaptureCrop(
        aspectRatio: AspectRatio,
        zoomFactor: Double,
        sensorWidth: Int,
        sensorHeight: Int
    ) -> DNGCropRect? {
        guard sensorWidth > 1, sensorHeight > 1, zoomFactor.isFinite, zoomFactor >= 1.0 else {
            return nil
        }

        let base = calculateNormalizedCropRect(
            aspectRatio: aspectRatio,
            sensorWidth: sensorWidth,
            sensorHeight: sensorHeight
        )
        guard base.width > 0, base.height > 0 else { return nil }

        let scale = 1.0 / zoomFactor
        let normW = min(1.0, max(0.0, Double(base.width) * scale))
        let normH = min(1.0, max(0.0, Double(base.height) * scale))
        let normX = max(0.0, 0.5 - normW / 2.0)
        let normY = max(0.0, 0.5 - normH / 2.0)
        let normalizedRect = CGRect(x: normX, y: normY, width: normW, height: normH)

        let isFullSensor = (aspectRatio == .photo4x3) && abs(zoomFactor - 1.0) < 1e-6
        if isFullSensor {
            let evenW = sensorWidth & ~1
            let evenH = sensorHeight & ~1
            return DNGCropRect(
                normalizedRect: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0),
                originX: 0,
                originY: 0,
                width: evenW,
                height: evenH,
                isFullSensor: true
            )
        }

        let aligned = alignEvenCrop(
            normRect: normalizedRect,
            baseX: 0,
            baseY: 0,
            baseWidth: sensorWidth,
            baseHeight: sensorHeight,
            minX: 0,
            minY: 0,
            maxX: sensorWidth,
            maxY: sensorHeight
        )

        return DNGCropRect(
            normalizedRect: normalizedRect,
            originX: aligned.originX,
            originY: aligned.originY,
            width: aligned.width,
            height: aligned.height,
            isFullSensor: false
        )
    }

    // Bounds are relative to ActiveArea, as are DNG default crop coordinates.
    public static func resolve2xCrop(aspectRatio: AspectRatio, activeArea: [Int]?, existingCropOrigin: [Int]?, existingCropSize: [Int]?, bufferDimensions: PixelDimensions? = nil) -> DNGCropRect? {
        if let bufferDimensions, (bufferDimensions.width <= 0 || bufferDimensions.height <= 0) { return nil }
        var activeSize: (Int, Int)?
        if let a = activeArea {
            guard a.count == 4, a.allSatisfy({ $0 >= 0 && $0 <= 1_000_000 }), a[2] > a[0], a[3] > a[1] else { return nil }
            if let bufferDimensions, (a[3] > bufferDimensions.width || a[2] > bufferDimensions.height) { return nil }
            activeSize = (a[3] - a[1], a[2] - a[0])
        }
        var x = 0, y = 0, width = activeSize?.0 ?? 0, height = activeSize?.1 ?? 0
        if existingCropOrigin != nil || existingCropSize != nil {
            guard let origin = existingCropOrigin, let size = existingCropSize,
                  origin.count == 2, size.count == 2,
                  origin.allSatisfy({ $0 >= 0 && $0 <= 1_000_000 }),
                  size.allSatisfy({ $0 > 0 && $0 <= 1_000_000 }) else { return nil }
            x = origin[0]; y = origin[1]; width = size[0]; height = size[1]
            if let activeSize, (x + width > activeSize.0 || y + height > activeSize.1) { return nil }
            if activeSize == nil, let bufferDimensions, (x + width > bufferDimensions.width || y + height > bufferDimensions.height) { return nil }
        }
        guard width >= 4, height >= 4,
              let crop = calculateCaptureCrop(aspectRatio: aspectRatio, zoomFactor: 2, sensorWidth: width, sensorHeight: height) else { return nil }
        guard crop.normalizedRect.width * CGFloat(width) >= 2, crop.normalizedRect.height * CGFloat(height) >= 2,
              ((x + width) & ~1) - ((x + 1) & ~1) >= 2, ((y + height) & ~1) - ((y + 1) & ~1) >= 2 else { return nil }
        let aligned = alignEvenCrop(normRect: crop.normalizedRect, baseX: x, baseY: y, baseWidth: width, baseHeight: height,
                                    minX: x, minY: y, maxX: x + width, maxY: y + height)
        guard aligned.width >= 2, aligned.height >= 2, aligned.originX >= x, aligned.originY >= y,
              aligned.originX + aligned.width <= x + width, aligned.originY + aligned.height <= y + height else { return nil }
        return DNGCropRect(normalizedRect: crop.normalizedRect, originX: aligned.originX, originY: aligned.originY,
                           width: aligned.width, height: aligned.height, isFullSensor: false)
    }

    public static func canSave2x(crop: DNGCropRect?, metadataAttached: Bool, serializedByteCount: Int) -> Bool {
        crop != nil && metadataAttached && serializedByteCount > 0
    }

    public static func resolveClampedDNGCrop(
        crop: DNGCropRect,
        activeArea: [Int]?,
        existingCropOrigin: [Int]?,
        existingCropSize: [Int]?
    ) -> (originX: Int, originY: Int, width: Int, height: Int) {
        if crop.isFullSensor {
            return (crop.originX, crop.originY, crop.width, crop.height)
        }

        // DNG ActiveArea is [top, left, bottom, right]; DefaultCropOrigin/Size are relative to ActiveArea top-left.
        let activeWidth: Int?
        let activeHeight: Int?
        if let activeArea = activeArea, activeArea.count >= 4 {
            let top = activeArea[0]
            let left = activeArea[1]
            let bottom = activeArea[2]
            let right = activeArea[3]
            if right > left && bottom > top {
                activeWidth = right - left
                activeHeight = bottom - top
            } else {
                activeWidth = nil
                activeHeight = nil
            }
        } else {
            activeWidth = nil
            activeHeight = nil
        }

        let hasExistingCrop = (existingCropOrigin?.count ?? 0) >= 2 &&
            (existingCropSize?.count ?? 0) >= 2 &&
            (existingCropSize?[0] ?? 0) > 1 &&
            (existingCropSize?[1] ?? 0) > 1

        if hasExistingCrop, let origin = existingCropOrigin, let size = existingCropSize {
            let baseX = max(0, origin[0])
            let baseY = max(0, origin[1])
            let baseW = size[0]
            let baseH = size[1]
            let boundMaxX = activeWidth.map { min($0, baseX + baseW) } ?? (baseX + baseW)
            let boundMaxY = activeHeight.map { min($0, baseY + baseH) } ?? (baseY + baseH)
            return alignEvenCrop(
                normRect: crop.normalizedRect,
                baseX: baseX,
                baseY: baseY,
                baseWidth: baseW,
                baseHeight: baseH,
                minX: baseX,
                minY: baseY,
                maxX: boundMaxX,
                maxY: boundMaxY
            )
        }

        if let aW = activeWidth, let aH = activeHeight {
            return alignEvenCrop(
                normRect: crop.normalizedRect,
                baseX: 0,
                baseY: 0,
                baseWidth: aW,
                baseHeight: aH,
                minX: 0,
                minY: 0,
                maxX: aW,
                maxY: aH
            )
        }

        return (crop.originX, crop.originY, crop.width, crop.height)
    }

    public static func formatFourCC(_ code: UInt32) -> String {
        let b0 = UInt8((code >> 24) & 0xff)
        let b1 = UInt8((code >> 16) & 0xff)
        let b2 = UInt8((code >> 8) & 0xff)
        let b3 = UInt8(code & 0xff)
        let bytes = [b0, b1, b2, b3]
        if bytes.allSatisfy({ $0 >= 32 && $0 <= 126 }),
           let str = String(bytes: bytes, encoding: .ascii) {
            return "'\(str)' (0x\(String(format: "%08X", code)))"
        }
        return "0x\(String(format: "%08X", code))"
    }

    public static func formatCaptureSummary(_ record: CaptureResultRecord) -> String {
        if let err = record.errorMessage, !record.savedToPhotos {
            return "Capture failed (\(record.lensName)): \(err)"
        }

        let resolved = record.resolvedDimensions
        let hasResolved = resolved.width > 0 && resolved.height > 0
        let dims: String
        if hasResolved {
            let smaller = record.requestedDimensions.width > 0 && record.requestedDimensions.height > 0 &&
                record.requestedDimensions.pixelCount > resolved.pixelCount
            dims = "\(resolved.width)x\(resolved.height) resolved" + (smaller ? " (requested \(record.requestedDimensions.width)x\(record.requestedDimensions.height))" : "")
        } else if record.actualBufferDimensions.width > 0 && record.actualBufferDimensions.height > 0 {
            dims = "\(record.actualBufferDimensions.width)x\(record.actualBufferDimensions.height) buffer (resolved unavailable)"
        } else {
            dims = "resolution unavailable"
        }
        let sizeText: String
        if record.dngByteCount >= 1_048_576 {
            let mb = Double(record.dngByteCount) / 1_048_576.0
            sizeText = String(format: "%.1f MB", mb)
        } else if record.dngByteCount > 0 {
            let kb = Double(record.dngByteCount) / 1024.0
            sizeText = String(format: "%.0f KB", kb)
        } else {
            sizeText = "0 B"
        }

        let rawKind = record.isBayerRAW && !record.isAppleProRAWEnabled ? "Bayer DNG" : "RAW"
        return "Saved \(record.lensName) \(record.aspectRatio.rawValue) • \(dims) • \(rawKind) • \(sizeText)"
    }

    private static func alignEvenCrop(
        normRect: CGRect,
        baseX: Int,
        baseY: Int,
        baseWidth: Int,
        baseHeight: Int,
        minX: Int,
        minY: Int,
        maxX: Int,
        maxY: Int
    ) -> (originX: Int, originY: Int, width: Int, height: Int) {
        let evenMinX = (minX + 1) & ~1
        let evenMinY = (minY + 1) & ~1
        let evenMaxX = max(evenMinX + 2, maxX & ~1)
        let evenMaxY = max(evenMinY + 2, maxY & ~1)
        let availW = max(2, evenMaxX - evenMinX)
        let availH = max(2, evenMaxY - evenMinY)

        let rawWidth = Int((Double(normRect.size.width) * Double(baseWidth)).rounded())
        let rawHeight = Int((Double(normRect.size.height) * Double(baseHeight)).rounded())
        let rawOriginX = baseX + Int((Double(normRect.origin.x) * Double(baseWidth)).rounded())
        let rawOriginY = baseY + Int((Double(normRect.origin.y) * Double(baseHeight)).rounded())

        let width = min(max(2, rawWidth & ~1), availW)
        let height = min(max(2, rawHeight & ~1), availH)
        let maxAllowedOriginX = max(evenMinX, (evenMaxX - width) & ~1)
        let maxAllowedOriginY = max(evenMinY, (evenMaxY - height) & ~1)
        let originX = max(evenMinX, min(rawOriginX & ~1, maxAllowedOriginX))
        let originY = max(evenMinY, min(rawOriginY & ~1, maxAllowedOriginY))

        return (originX: originX, originY: originY, width: width, height: height)
    }
}
