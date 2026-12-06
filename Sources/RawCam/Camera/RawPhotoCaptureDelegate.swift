#if canImport(UIKit)
import AVFoundation
import CoreVideo
import ImageIO
import OSLog
import Photos
import UniformTypeIdentifiers
import RawCamCore

private let captureLogger = Logger(subsystem: "com.lakshin05.RawCam", category: "RawPhotoCaptureDelegate")

private final class RawDNGMetadataCustomizer: NSObject, AVCapturePhotoFileDataRepresentationCustomizer {
    let crop: DNGCropRect
    let strict2x: Bool
    private(set) var diagnosticsLines: [String] = []
    private(set) var didAttachCropMetadata: Bool = false
    private(set) var finalAppliedCrop: DNGCropRect

    init(crop: DNGCropRect, strict2x: Bool) {
        self.crop = crop
        self.strict2x = strict2x
        self.finalAppliedCrop = crop
    }

    func replacementMetadata(for photo: AVCapturePhoto) -> [String: Any]? {
        let originalMetadata = photo.metadata
        let topKeys = originalMetadata.keys.sorted().joined(separator: ", ")
        diagnosticsLines.append("photo.metadata keys: [\(topKeys)]")

        let dngKey = kCGImagePropertyDNGDictionary as String
        let activeAreaKey = kCGImagePropertyDNGActiveArea as String
        let cropOriginKey = kCGImagePropertyDNGDefaultCropOrigin as String
        let cropSizeKey = kCGImagePropertyDNGDefaultCropSize as String

        let existingDNG = originalMetadata[dngKey] as? [String: Any] ?? [:]
        if !existingDNG.isEmpty {
            let dngKeys = existingDNG.keys.sorted().joined(separator: ", ")
            diagnosticsLines.append("{DNG} keys: [\(dngKeys)]")
        } else {
            diagnosticsLines.append("{DNG} dictionary: <absent>")
        }

        let activeAreaNums = (existingDNG[activeAreaKey] as? [NSNumber])?.map(\.intValue)
        let existingOriginNums = (existingDNG[cropOriginKey] as? [NSNumber])?.map(\.intValue)
        let existingSizeNums = (existingDNG[cropSizeKey] as? [NSNumber])?.map(\.intValue)

        diagnosticsLines.append("Native ActiveArea: \(activeAreaNums.map { "\($0)" } ?? "<none>")")
        diagnosticsLines.append("Native DefaultCropOrigin: \(existingOriginNums.map { "\($0)" } ?? "<none>")")
        diagnosticsLines.append("Native DefaultCropSize: \(existingSizeNums.map { "\($0)" } ?? "<none>")")

        if crop.isFullSensor {
            diagnosticsLines.append("Full-sensor 4:3 1x capture: leaving native DNG crop tags untouched.")
            didAttachCropMetadata = false
            return originalMetadata
        }

        let resolved = strict2x ? (originX: crop.originX, originY: crop.originY, width: crop.width, height: crop.height) : CapturePipeline.resolveClampedDNGCrop(
            crop: crop, activeArea: activeAreaNums, existingCropOrigin: existingOriginNums, existingCropSize: existingSizeNums
        )
        finalAppliedCrop = DNGCropRect(
            normalizedRect: crop.normalizedRect,
            originX: resolved.originX,
            originY: resolved.originY,
            width: resolved.width,
            height: resolved.height,
            isFullSensor: false
        )

        var updatedMetadata = originalMetadata
        var updatedDNG = existingDNG
        updatedDNG[cropOriginKey] = [NSNumber(value: resolved.originX), NSNumber(value: resolved.originY)]
        updatedDNG[cropSizeKey] = [NSNumber(value: resolved.width), NSNumber(value: resolved.height)]
        updatedMetadata[dngKey] = updatedDNG

        didAttachCropMetadata = true
        diagnosticsLines.append(
            "Injected DefaultCropOrigin=[\(resolved.originX), \(resolved.originY)], DefaultCropSize=[\(resolved.width), \(resolved.height)]"
        )
        return updatedMetadata
    }
}

final class RawPhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    let uniqueID: Int64
    private let lensName: String
    private let aspectRatio: AspectRatio
    private let logicalZoomFactor: Double
    private let pixelFormatFourCC: String
    private let isAppleProRAWEnabled: Bool
    private let requestedDimensions: PixelDimensions
    private let supportedDimensions: [PixelDimensions]
    private let iso: Float
    private let exposureDurationSeconds: Double
    private let aperture: Float
    private let captureProcessingQueue: DispatchQueue
    private let diagnosticCapture: Bool
    private let onDiagnostic: (Int64, Double, Data?, Data?, String) -> Void
    private let onWillCapture: () -> Void
    private let onHardwareCaptureFinished: (_ uniqueID: Int64, _ error: Error?, _ hasProcessedPhoto: Bool) -> Void
    private let onCaptureCompleted: (
        _ uniqueID: Int64,
        _ record: CaptureResultRecord,
        _ diagnosticsLog: String,
        _ fallbackDimensions: PixelDimensions?,
        _ permissionDenied: Bool
    ) -> Void

    private let stateLock = NSLock()
    private var hasProcessedPhoto: Bool = false

    init(
        uniqueID: Int64,
        lensName: String,
        aspectRatio: AspectRatio,
        logicalZoomFactor: Double,
        pixelFormatFourCC: String,
        isAppleProRAWEnabled: Bool,
        requestedDimensions: PixelDimensions,
        supportedDimensions: [PixelDimensions],
        iso: Float,
        exposureDurationSeconds: Double,
        aperture: Float,
        captureProcessingQueue: DispatchQueue,
        diagnosticCapture: Bool,
        onDiagnostic: @escaping (Int64, Double, Data?, Data?, String) -> Void,
        onWillCapture: @escaping () -> Void,
        onHardwareCaptureFinished: @escaping (_ uniqueID: Int64, _ error: Error?, _ hasProcessedPhoto: Bool) -> Void,
        onCaptureCompleted: @escaping (
            _ uniqueID: Int64,
            _ record: CaptureResultRecord,
            _ diagnosticsLog: String,
            _ fallbackDimensions: PixelDimensions?,
            _ permissionDenied: Bool
        ) -> Void
    ) {
        self.uniqueID = uniqueID
        self.lensName = lensName
        self.aspectRatio = aspectRatio
        self.logicalZoomFactor = logicalZoomFactor
        self.pixelFormatFourCC = pixelFormatFourCC
        self.isAppleProRAWEnabled = isAppleProRAWEnabled
        self.requestedDimensions = requestedDimensions
        self.supportedDimensions = supportedDimensions
        self.iso = iso
        self.exposureDurationSeconds = exposureDurationSeconds
        self.aperture = aperture
        self.captureProcessingQueue = captureProcessingQueue
        self.diagnosticCapture = diagnosticCapture
        self.onDiagnostic = onDiagnostic
        self.onWillCapture = onWillCapture
        self.onHardwareCaptureFinished = onHardwareCaptureFinished
        self.onCaptureCompleted = onCaptureCompleted
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings
    ) {
        onWillCapture()
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        stateLock.lock()
        hasProcessedPhoto = true
        stateLock.unlock()

        captureProcessingQueue.async { [self] in
            processPhotoOffMainThread(photo: photo, error: error)
        }
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        stateLock.lock()
        let processed = hasProcessedPhoto
        stateLock.unlock()

        onHardwareCaptureFinished(uniqueID, error, processed)

        if !processed {
            captureProcessingQueue.async { [self] in
                let resolved = PixelDimensions(
                    width: Int(resolvedSettings.rawPhotoDimensions.width),
                    height: Int(resolvedSettings.rawPhotoDimensions.height)
                )
                let errorMessage = error?.localizedDescription ?? "Capture finished without delivering a RAW photo."
                if diagnosticCapture { onDiagnostic(uniqueID, logicalZoomFactor, nil, nil, errorMessage) }
                finishCapture(
                    isBayerRAW: false,
                    resolvedDimensions: resolved,
                    actualBufferDimensions: PixelDimensions(width: 0, height: 0),
                    appliedCrop: nil,
                    dngCropMetadataAttached: false,
                    dngByteCount: 0,
                    savedToPhotos: false,
                    errorMessage: errorMessage,
                    customizerLines: ["Capture failed before photo delivery: \(errorMessage)"],
                    fallback: suggestedFallback(),
                    permissionDenied: false
                )
            }
        }
    }

    private func processPhotoOffMainThread(photo: AVCapturePhoto, error: Error?) {
        let resolvedDims = PixelDimensions(
            width: Int(photo.resolvedSettings.rawPhotoDimensions.width),
            height: Int(photo.resolvedSettings.rawPhotoDimensions.height)
        )
        let bufferDims: PixelDimensions
        if let pb = photo.pixelBuffer {
            bufferDims = PixelDimensions(
                width: CVPixelBufferGetWidth(pb),
                height: CVPixelBufferGetHeight(pb)
            )
        } else {
            bufferDims = PixelDimensions(width: 0, height: 0)
        }

        if let error = error {
            if diagnosticCapture { onDiagnostic(uniqueID, logicalZoomFactor, nil, nil, error.localizedDescription) }
            captureLogger.error("didFinishProcessingPhoto error: \(error.localizedDescription)")
            finishCapture(
                isBayerRAW: photo.isRawPhoto,
                resolvedDimensions: resolvedDims,
                actualBufferDimensions: bufferDims,
                appliedCrop: nil,
                dngCropMetadataAttached: false,
                dngByteCount: 0,
                savedToPhotos: false,
                errorMessage: error.localizedDescription,
                customizerLines: ["didFinishProcessingPhoto error: \(error.localizedDescription)"],
                fallback: suggestedFallback(),
                permissionDenied: false
            )
            return
        }

        let sensorW = bufferDims.width > 0 ? bufferDims.width : max(resolvedDims.width, requestedDimensions.width)
        let sensorH = bufferDims.height > 0 ? bufferDims.height : max(resolvedDims.height, requestedDimensions.height)
        let is2x = abs(logicalZoomFactor - 2.0) < 0.001
        let nativeData = diagnosticCapture ? photo.fileDataRepresentation() : nil
        let rawDNG = photo.metadata[kCGImagePropertyDNGDictionary as String]
        let dng = rawDNG as? [String: Any] ?? [:]
        func integers(_ key: CFString) -> [Int]? {
            guard let value = dng[key as String] else { return nil }
            guard let values = value as? [NSNumber], values.allSatisfy({ $0.doubleValue.isFinite && $0.doubleValue >= 0 && $0.doubleValue <= 1_000_000 && $0.doubleValue.rounded() == $0.doubleValue }) else { return [] }
            return values.map(\.intValue)
        }
        let activeArea = rawDNG != nil && !(rawDNG is [String: Any]) ? [] : integers(kCGImagePropertyDNGActiveArea)
        let origin = integers(kCGImagePropertyDNGDefaultCropOrigin)
        let size = integers(kCGImagePropertyDNGDefaultCropSize)
        let initialCrop = is2x ? CapturePipeline.resolve2xCrop(aspectRatio: aspectRatio, activeArea: activeArea, existingCropOrigin: origin, existingCropSize: size, bufferDimensions: bufferDims.width > 0 && bufferDims.height > 0 ? bufferDims : nil) : CapturePipeline.calculateCaptureCrop(
            aspectRatio: aspectRatio,
            zoomFactor: logicalZoomFactor,
            sensorWidth: sensorW,
            sensorHeight: sensorH
        )

        var customizerLines: [String] = []
        var dngData: Data?
        var appliedCrop = initialCrop
        var cropMetadataAttached = false

        if let crop = initialCrop {
            let customizer = RawDNGMetadataCustomizer(crop: crop, strict2x: is2x)
            if let customized = photo.fileDataRepresentation(with: customizer) {
                dngData = customized
                customizerLines.append(contentsOf: customizer.diagnosticsLines)
                appliedCrop = customizer.finalAppliedCrop
                cropMetadataAttached = customizer.didAttachCropMetadata
            } else {
                customizerLines.append(contentsOf: customizer.diagnosticsLines)
                customizerLines.append(is2x ? "2x customized serialization failed; native output will not be saved to Photos." : "fileDataRepresentation(with:) returned nil; falling back to photo.fileDataRepresentation().")
                if !is2x { dngData = photo.fileDataRepresentation() }
                cropMetadataAttached = false
            }
        } else {
            customizerLines.append(is2x ? "2x crop geometry unavailable or inconsistent; native output will not be saved to Photos." : "calculateCaptureCrop returned nil; using photo.fileDataRepresentation().")
            if !is2x { dngData = photo.fileDataRepresentation() }
        }

        if is2x {
            if !CapturePipeline.canSave2x(crop: initialCrop, metadataAttached: cropMetadataAttached, serializedByteCount: dngData?.count ?? 0) {
                customizerLines.append("2x capture failed: valid geometry, attached crop metadata, and customized bytes are required.")
                dngData = nil
            }
            customizerLines.append("Serialized crop framing is not verified; inspect exported DNGs.")
        }
        if diagnosticCapture {
            let info = "Capture ID: \(uniqueID) | Timestamp: \(Date()) | Lens: \(lensName) | Zoom: \(logicalZoomFactor)x | Aspect: \(aspectRatio.rawValue)\nFormat: \(pixelFormatFourCC) | Requested: \(requestedDimensions.width)x\(requestedDimensions.height) | Resolved: \(resolvedDims.width)x\(resolvedDims.height) | Buffer: \(bufferDims.width)x\(bufferDims.height)\nISO: \(iso) | Exposure: \(exposureDurationSeconds)s | Aperture: \(aperture)\nMetadata: \(photo.metadata)\n\(customizerLines.joined(separator: "\n"))"
            onDiagnostic(uniqueID, logicalZoomFactor, nativeData, is2x ? dngData : nil, info)
        }

        guard let finalDNGData = dngData, !finalDNGData.isEmpty else {
            let errText = is2x ? "2x crop geometry or customized DNG serialization failed; see diagnostics." : "Failed to serialize DNG data from AVCapturePhoto."
            captureLogger.error("\(errText)")
            finishCapture(
                isBayerRAW: photo.isRawPhoto,
                resolvedDimensions: resolvedDims,
                actualBufferDimensions: bufferDims,
                appliedCrop: appliedCrop,
                dngCropMetadataAttached: false,
                dngByteCount: 0,
                savedToPhotos: false,
                errorMessage: errText,
                customizerLines: customizerLines,
                fallback: suggestedFallback(),
                permissionDenied: false
            )
            return
        }

        var savedLocally = false
        if photo.isRawPhoto && !isAppleProRAWEnabled {
            do {
                try LatestCapture.shared.store(finalDNGData)
                savedLocally = true
            } catch {
                captureLogger.error("Failed to store last capture: \(error.localizedDescription)")
            }
        }

        let byteCount = finalDNGData.count
        let authorization = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if authorization == .denied || authorization == .restricted {
            let localMessage = savedLocally ? " Last capture is available in RawCam." : " Last capture could not be stored in RawCam."
            finishCapture(
                isBayerRAW: photo.isRawPhoto,
                resolvedDimensions: resolvedDims,
                actualBufferDimensions: bufferDims,
                appliedCrop: appliedCrop,
                dngCropMetadataAttached: cropMetadataAttached,
                dngByteCount: byteCount,
                savedToPhotos: false,
                errorMessage: "Photos add-only permission denied. Enable Add Photos Only in Settings." + localMessage,
                customizerLines: customizerLines,
                fallback: nil,
                permissionDenied: true
            )
            return
        }
        let timestampMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("IMG_\(timestampMs)_\(uniqueID).dng")

        do {
            try finalDNGData.write(to: tempURL, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            let errText = "Failed to write temp DNG file: \(error.localizedDescription)"
            captureLogger.error("\(errText)")
            finishCapture(
                isBayerRAW: photo.isRawPhoto,
                resolvedDimensions: resolvedDims,
                actualBufferDimensions: bufferDims,
                appliedCrop: appliedCrop,
                dngCropMetadataAttached: cropMetadataAttached,
                dngByteCount: byteCount,
                savedToPhotos: false,
                errorMessage: errText,
                customizerLines: customizerLines,
                fallback: nil,
                permissionDenied: false
            )
            return
        }

        PHPhotoLibrary.shared().performChanges({
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = true
            if #available(iOS 26.0, *) {
                options.contentType = .dng
            }
            let creationRequest = PHAssetCreationRequest.forAsset()
            creationRequest.addResource(with: .photo, fileURL: tempURL, options: options)
        }) { [self] success, saveError in
            if FileManager.default.fileExists(atPath: tempURL.path) {
                try? FileManager.default.removeItem(at: tempURL)
            }

            let authStatus = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            let isDenied = !success && (authStatus == .denied || authStatus == .restricted)
            let finalError: String?
            if success {
                finalError = nil
            } else if isDenied {
                finalError = "Photos add-only permission denied. Enable Add Photos Only in Settings." + (savedLocally ? " Last capture is available in RawCam." : " Last capture could not be stored in RawCam.")
            } else {
                finalError = saveError?.localizedDescription ?? "Failed to save DNG to Photos."
            }

            finishCapture(
                isBayerRAW: photo.isRawPhoto,
                resolvedDimensions: resolvedDims,
                actualBufferDimensions: bufferDims,
                appliedCrop: appliedCrop,
                dngCropMetadataAttached: cropMetadataAttached,
                dngByteCount: byteCount,
                savedToPhotos: success,
                errorMessage: finalError,
                customizerLines: customizerLines,
                fallback: nil,
                permissionDenied: isDenied
            )
        }
    }

    private func finishCapture(
        isBayerRAW: Bool,
        resolvedDimensions: PixelDimensions,
        actualBufferDimensions: PixelDimensions,
        appliedCrop: DNGCropRect?,
        dngCropMetadataAttached: Bool,
        dngByteCount: Int,
        savedToPhotos: Bool,
        errorMessage: String?,
        customizerLines: [String],
        fallback: PixelDimensions?,
        permissionDenied: Bool
    ) {
        let record = CaptureResultRecord(
            lensName: lensName,
            aspectRatio: aspectRatio,
            zoomFactor: logicalZoomFactor,
            pixelFormatFourCC: pixelFormatFourCC,
            isBayerRAW: isBayerRAW,
            isAppleProRAWEnabled: isAppleProRAWEnabled,
            requestedDimensions: requestedDimensions,
            resolvedDimensions: resolvedDimensions,
            actualBufferDimensions: actualBufferDimensions,
            appliedCrop: appliedCrop,
            dngCropMetadataAttached: dngCropMetadataAttached,
            dngByteCount: dngByteCount,
            iso: iso,
            exposureDurationSeconds: exposureDurationSeconds,
            aperture: aperture,
            savedToPhotos: savedToPhotos,
            errorMessage: errorMessage
        )
        let diag = buildDiagnosticsLog(record: record, customizerLines: customizerLines, fallback: fallback)
        onCaptureCompleted(uniqueID, record, diag, fallback, permissionDenied)
    }

    private func suggestedFallback() -> PixelDimensions? {
        guard requestedDimensions.pixelCount > 13_000_000 else { return nil }
        return CapturePipeline.nextFallbackDimensions(
            after: requestedDimensions,
            supported: supportedDimensions
        )
    }

    private func buildDiagnosticsLog(
        record: CaptureResultRecord,
        customizerLines: [String],
        fallback: PixelDimensions?
    ) -> String {
        var lines: [String] = []
        lines.append("=== Last Bayer RAW Capture ===")
        lines.append("Lens: \(record.lensName) | Aspect: \(record.aspectRatio.rawValue) | Logical Zoom: \(String(format: "%.1fx", record.zoomFactor))")
        lines.append("Pixel Format: \(record.pixelFormatFourCC) | isRawPhoto: \(record.isBayerRAW) | isAppleProRAWEnabled: \(record.isAppleProRAWEnabled)")
        lines.append("Requested: \(record.requestedDimensions.width)x\(record.requestedDimensions.height)")
        lines.append("Resolved (rawPhotoDimensions): \(record.resolvedDimensions.width)x\(record.resolvedDimensions.height)")
        lines.append("Actual Buffer (pixelBuffer): \(record.actualBufferDimensions.width)x\(record.actualBufferDimensions.height)")
        lines.append("DNG Size: \(record.dngByteCount) bytes")
        if let crop = record.appliedCrop {
            lines.append(
                "Crop: origin=(\(crop.originX), \(crop.originY)) size=(\(crop.width)x\(crop.height)) isFullSensor=\(crop.isFullSensor) metadataAttached=\(record.dngCropMetadataAttached)"
            )
        }
        lines.append(
            "Exposure: ISO \(Int(record.iso.rounded())) | \(ExposureModel.formatShutterSpeed(seconds: record.exposureDurationSeconds)) | \(ExposureModel.formatAperture(record.aperture))"
        )
        lines.append("Saved to Photos: \(record.savedToPhotos)")
        if let err = record.errorMessage {
            lines.append("Error: \(err)")
        }
        if let fb = fallback {
            lines.append("Suggested Fallback: \(fb.width)x\(fb.height) (12MP)")
        }
        lines.append(contentsOf: customizerLines)
        return lines.joined(separator: "\n")
    }
}
#endif
