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
    private(set) var diagnosticsLines: [String] = []
    private(set) var didAttachCropMetadata: Bool = false
    private(set) var finalAppliedCrop: DNGCropRect

    init(crop: DNGCropRect) {
        self.crop = crop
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

        let resolved = CapturePipeline.resolveClampedDNGCrop(
            crop: crop,
            activeArea: activeAreaNums,
            existingCropOrigin: existingOriginNums,
            existingCropSize: existingSizeNums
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
                let fallback = suggestedFallback()
                let errorMessage = error?.localizedDescription ?? "Capture finished without delivering a RAW photo."
                let record = CaptureResultRecord(
                    lensName: lensName,
                    aspectRatio: aspectRatio,
                    zoomFactor: logicalZoomFactor,
                    pixelFormatFourCC: pixelFormatFourCC,
                    isBayerRAW: false,
                    isAppleProRAWEnabled: isAppleProRAWEnabled,
                    requestedDimensions: requestedDimensions,
                    resolvedDimensions: resolved,
                    actualBufferDimensions: PixelDimensions(width: 0, height: 0),
                    appliedCrop: nil,
                    dngCropMetadataAttached: false,
                    dngByteCount: 0,
                    iso: iso,
                    exposureDurationSeconds: exposureDurationSeconds,
                    aperture: aperture,
                    savedToPhotos: false,
                    errorMessage: errorMessage
                )
                let diag = buildDiagnosticsLog(
                    record: record,
                    customizerLines: ["Capture failed before photo delivery: \(errorMessage)"],
                    fallback: fallback
                )
                onCaptureCompleted(uniqueID, record, diag, fallback, false)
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
            captureLogger.error("didFinishProcessingPhoto error: \(error.localizedDescription)")
            let fallback = suggestedFallback()
            let record = CaptureResultRecord(
                lensName: lensName,
                aspectRatio: aspectRatio,
                zoomFactor: logicalZoomFactor,
                pixelFormatFourCC: pixelFormatFourCC,
                isBayerRAW: photo.isRawPhoto,
                isAppleProRAWEnabled: isAppleProRAWEnabled,
                requestedDimensions: requestedDimensions,
                resolvedDimensions: resolvedDims,
                actualBufferDimensions: bufferDims,
                appliedCrop: nil,
                dngCropMetadataAttached: false,
                dngByteCount: 0,
                iso: iso,
                exposureDurationSeconds: exposureDurationSeconds,
                aperture: aperture,
                savedToPhotos: false,
                errorMessage: error.localizedDescription
            )
            let diag = buildDiagnosticsLog(
                record: record,
                customizerLines: ["didFinishProcessingPhoto error: \(error.localizedDescription)"],
                fallback: fallback
            )
            onCaptureCompleted(uniqueID, record, diag, fallback, false)
            return
        }

        let sensorW = bufferDims.width > 0 ? bufferDims.width : max(resolvedDims.width, requestedDimensions.width)
        let sensorH = bufferDims.height > 0 ? bufferDims.height : max(resolvedDims.height, requestedDimensions.height)
        let initialCrop = CapturePipeline.calculateCaptureCrop(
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
            let customizer = RawDNGMetadataCustomizer(crop: crop)
            if let customized = photo.fileDataRepresentation(with: customizer) {
                dngData = customized
                customizerLines.append(contentsOf: customizer.diagnosticsLines)
                appliedCrop = customizer.finalAppliedCrop
                cropMetadataAttached = customizer.didAttachCropMetadata
            } else {
                customizerLines.append(contentsOf: customizer.diagnosticsLines)
                customizerLines.append("fileDataRepresentation(with:) returned nil; falling back to photo.fileDataRepresentation().")
                dngData = photo.fileDataRepresentation()
                cropMetadataAttached = false
            }
        } else {
            customizerLines.append("calculateCaptureCrop returned nil; using photo.fileDataRepresentation().")
            dngData = photo.fileDataRepresentation()
        }

        guard let finalDNGData = dngData, !finalDNGData.isEmpty else {
            let errText = "Failed to serialize DNG data from AVCapturePhoto."
            captureLogger.error("\(errText)")
            let fallback = suggestedFallback()
            let record = CaptureResultRecord(
                lensName: lensName,
                aspectRatio: aspectRatio,
                zoomFactor: logicalZoomFactor,
                pixelFormatFourCC: pixelFormatFourCC,
                isBayerRAW: photo.isRawPhoto,
                isAppleProRAWEnabled: isAppleProRAWEnabled,
                requestedDimensions: requestedDimensions,
                resolvedDimensions: resolvedDims,
                actualBufferDimensions: bufferDims,
                appliedCrop: appliedCrop,
                dngCropMetadataAttached: false,
                dngByteCount: 0,
                iso: iso,
                exposureDurationSeconds: exposureDurationSeconds,
                aperture: aperture,
                savedToPhotos: false,
                errorMessage: errText
            )
            let diag = buildDiagnosticsLog(record: record, customizerLines: customizerLines, fallback: fallback)
            onCaptureCompleted(uniqueID, record, diag, fallback, false)
            return
        }

        let byteCount = finalDNGData.count
        let timestampMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("IMG_\(timestampMs)_\(uniqueID).dng")

        do {
            try finalDNGData.write(to: tempURL, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            let errText = "Failed to write temp DNG file: \(error.localizedDescription)"
            captureLogger.error("\(errText)")
            let record = CaptureResultRecord(
                lensName: lensName,
                aspectRatio: aspectRatio,
                zoomFactor: logicalZoomFactor,
                pixelFormatFourCC: pixelFormatFourCC,
                isBayerRAW: photo.isRawPhoto,
                isAppleProRAWEnabled: isAppleProRAWEnabled,
                requestedDimensions: requestedDimensions,
                resolvedDimensions: resolvedDims,
                actualBufferDimensions: bufferDims,
                appliedCrop: appliedCrop,
                dngCropMetadataAttached: cropMetadataAttached,
                dngByteCount: byteCount,
                iso: iso,
                exposureDurationSeconds: exposureDurationSeconds,
                aperture: aperture,
                savedToPhotos: false,
                errorMessage: errText
            )
            let diag = buildDiagnosticsLog(record: record, customizerLines: customizerLines, fallback: nil)
            onCaptureCompleted(uniqueID, record, diag, nil, false)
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
                finalError = "Photos add-only permission denied. Enable Add Photos Only in Settings."
            } else {
                finalError = saveError?.localizedDescription ?? "Failed to save DNG to Photos."
            }

            let record = CaptureResultRecord(
                lensName: lensName,
                aspectRatio: aspectRatio,
                zoomFactor: logicalZoomFactor,
                pixelFormatFourCC: pixelFormatFourCC,
                isBayerRAW: photo.isRawPhoto,
                isAppleProRAWEnabled: isAppleProRAWEnabled,
                requestedDimensions: requestedDimensions,
                resolvedDimensions: resolvedDims,
                actualBufferDimensions: bufferDims,
                appliedCrop: appliedCrop,
                dngCropMetadataAttached: cropMetadataAttached,
                dngByteCount: byteCount,
                iso: iso,
                exposureDurationSeconds: exposureDurationSeconds,
                aperture: aperture,
                savedToPhotos: success,
                errorMessage: finalError
            )
            let diag = buildDiagnosticsLog(record: record, customizerLines: customizerLines, fallback: nil)
            onCaptureCompleted(uniqueID, record, diag, nil, isDenied)
        }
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
