#if canImport(UIKit)
import AVFoundation
import CoreMedia
import OSLog
import Observation
import UIKit
import SwiftUI
import RawCamCore

private let logger = Logger(subsystem: "com.lakshin05.RawCam", category: "CameraEngine")

@Observable
@MainActor
public final class CameraState {
    public var isRunning: Bool = false
    public var isInterrupted: Bool = false
    public var isPermissionDenied: Bool = false
    public var cameraFPS: Double = 0.0
    public var uiFPS: Double = 0.0
    public var debugTelemetry: String = ""
    public var isDebugPanelPresented: Bool = false
    public var selectedAspectRatio: AspectRatio = .photo4x3
    public var selectedLens: LensOption = .wide
    public var pendingLens: LensOption? = nil
    public var availableLenses: [LensOption] = [.ultraWide, .wide, .sensorCrop]
    public var currentAperture: String = "ƒ/1.8"
    public var lensWarning: String? = nil
    public var isLensTransitioning: Bool = false
    public var perLensTelemetry: String = ""

    public init() {}
}

public final class CameraEngine: @unchecked Sendable {
    private let sessionQueue = DispatchQueue(label: "com.rawcam.sessionQueue", qos: .userInitiated)
    private let videoDataQueue = DispatchQueue(label: "com.rawcam.videoDataQueue", qos: .userInteractive)

    public let session = AVCaptureSession()
    public let photoOutput = AVCapturePhotoOutput()
    public let videoDataOutput = AVCaptureVideoDataOutput()

    private let cameraFrameCounter = CameraFrameCounter()
    private let uiFrameCounter = UIFrameCounter()

    private weak var state: CameraState?
    private var isConfigured: Bool = false
    private var shouldBeRunning: Bool = false

    // Hardware device management
    private var ultraWideDevice: AVCaptureDevice?
    private var wideDevice: AVCaptureDevice?
    private var telephotoDevice: AVCaptureDevice?
    private var telephotoFactor: Int = 3

    private var currentDevice: AVCaptureDevice?
    private var currentInput: AVCaptureDeviceInput?
    private var currentLens: LensOption = .wide

    public init() {
        registerNotifications()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @MainActor
    public func checkPermissionsAndConfigure(state: CameraState) {
        self.state = state

        cameraFrameCounter.setUpdateHandler { [weak self] fps in
            Task { @MainActor in
                self?.state?.cameraFPS = fps
            }
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            sessionQueue.async { [weak self] in
                guard let self = self else { return }
                self.shouldBeRunning = true
                self.configureSession()
            }
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self = self else { return }
                if granted {
                    self.sessionQueue.async {
                        self.shouldBeRunning = true
                        self.configureSession()
                    }
                } else {
                    Task { @MainActor in
                        state.isPermissionDenied = true
                    }
                }
            }
        case .denied, .restricted:
            state.isPermissionDenied = true
        @unknown default:
            state.isPermissionDenied = true
        }
    }

    public func start() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.shouldBeRunning = true
            if self.isConfigured && !self.session.isRunning {
                self.cameraFrameCounter.reset()
                self.session.startRunning()
                Task { @MainActor in
                    self.state?.isRunning = self.session.isRunning
                    self.startUIFrameCounter()
                }
            }
        }
    }

    public func stop() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.shouldBeRunning = false
            if self.session.isRunning {
                self.session.stopRunning()
                Task { @MainActor in
                    self.state?.isRunning = false
                    self.state?.cameraFPS = 0.0
                    self.stopUIFrameCounter()
                }
            }
        }
    }

    @MainActor
    private func startUIFrameCounter() {
        uiFrameCounter.start { [weak self] fps in
            self?.state?.uiFPS = fps
        }
    }

    @MainActor
    private func stopUIFrameCounter() {
        uiFrameCounter.stop()
    }

    // MARK: - Multi-Lens Switching

    public func switchLens(to option: LensOption) {
        Task { @MainActor [weak self] in
            self?.state?.pendingLens = option
            self?.state?.lensWarning = nil
        }

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.applyLensSwitch(to: option)
        }
    }

    private func applyLensSwitch(to option: LensOption) {
        guard isConfigured else { return }

        // Case 1: Switching between 1x (wide) and 2x (sensor crop on wide)
        if (currentLens == .wide && option == .sensorCrop) ||
           (currentLens == .sensorCrop && option == .wide) {
            guard let device = currentDevice else { return }
            do {
                try device.lockForConfiguration()
                let targetZoom = option.zoomFactor
                let clampedZoom = min(max(targetZoom, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
                device.videoZoomFactor = clampedZoom
                device.unlockForConfiguration()
            } catch {
                logger.error("Failed to set zoom for sensor crop: \(error.localizedDescription)")
            }

            currentLens = option
            Task { @MainActor in
                self.state?.selectedLens = option
                self.state?.pendingLens = nil
            }
            return
        }

        // If same lens option already active, just clear pending
        if currentLens == option {
            Task { @MainActor in
                self.state?.selectedLens = option
                self.state?.pendingLens = nil
            }
            return
        }

        // Case 2: Physical Sensor Switch (.ultraWide <-> .wide / .telephoto)
        guard let targetDevice = deviceForKind(option.targetDeviceKind) else {
            logger.error("Target physical device unavailable for kind: \(option.targetDeviceKind.rawValue)")
            Task { @MainActor in
                self.state?.pendingLens = nil
                self.state?.lensWarning = "Lens hardware unavailable"
            }
            return
        }

        Task { @MainActor in
            self.state?.isLensTransitioning = true
        }

        session.beginConfiguration()

        // Remove old device input
        if let oldInput = currentInput {
            session.removeInput(oldInput)
        }

        // Attach new device input
        do {
            let newInput = try AVCaptureDeviceInput(device: targetDevice)
            if session.canAddInput(newInput) {
                session.addInput(newInput)
                currentInput = newInput
                currentDevice = targetDevice
            } else {
                logger.error("Cannot add new device input to session")
                session.commitConfiguration()
                Task { @MainActor in
                    self.state?.pendingLens = nil
                    self.state?.isLensTransitioning = false
                }
                return
            }
        } catch {
            logger.error("Failed to create device input for target device: \(error.localizedDescription)")
            session.commitConfiguration()
            Task { @MainActor in
                self.state?.pendingLens = nil
                self.state?.isLensTransitioning = false
            }
            return
        }

        // Reset zoom factor to option's default zoom factor (1.0 for physical lenses, 2.0 if sensor crop)
        do {
            try targetDevice.lockForConfiguration()
            let targetZoom = option.zoomFactor
            let clampedZoom = min(max(targetZoom, targetDevice.minAvailableVideoZoomFactor), targetDevice.maxAvailableVideoZoomFactor)
            targetDevice.videoZoomFactor = clampedZoom
            targetDevice.unlockForConfiguration()
        } catch {
            logger.error("Failed to reset zoom on target device: \(error.localizedDescription)")
        }

        session.commitConfiguration()

        // Re-evaluate format selection on new device to guarantee 30fps Bayer RAW
        let formatCandidates = targetDevice.formats.enumerated().map { index, format in
            makeFormatDescriptor(from: format, id: "fmt_\(index)")
        }

        let decision = selectOptimalFormat(candidates: formatCandidates)
        var warningMessage: String? = nil

        switch decision {
        case .selected(let descriptor):
            if let matchingFormat = targetDevice.formats.first(where: {
                let d = $0.formatDescription.dimensions
                return Int(d.width) == descriptor.dimensions.width && Int(d.height) == descriptor.dimensions.height
            }) {
                session.beginConfiguration()
                do {
                    try targetDevice.lockForConfiguration()
                    targetDevice.activeFormat = matchingFormat
                    let supports30 = matchingFormat.videoSupportedFrameRateRanges.contains {
                        $0.minFrameRate <= 30.01 && $0.maxFrameRate >= 29.99
                    }
                    if supports30 {
                        targetDevice.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
                        targetDevice.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
                    }
                    targetDevice.unlockForConfiguration()
                } catch {
                    logger.error("Failed to set active format on target device: \(error.localizedDescription)")
                }

                if let maxDim = matchingFormat.supportedMaxPhotoDimensions.max(by: { ($0.width * $0.height) < ($1.width * $1.height) }) {
                    photoOutput.maxPhotoDimensions = maxDim
                }
                session.commitConfiguration()
            }

        case .unsupported(let reason):
            logger.warning("Selected lens lacks 30fps Bayer RAW support: \(reason)")
            warningMessage = "⚠️ No Bayer RAW"
        }

        let aperture = targetDevice.lensAperture
        let apertureStr = "ƒ/\(String(format: "%.1f", aperture))"
        currentLens = option

        Task { @MainActor in
            self.state?.selectedLens = option
            self.state?.pendingLens = nil
            self.state?.currentAperture = apertureStr
            self.state?.lensWarning = warningMessage

            // Fade out transition mask smoothly after stream catches up
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    self.state?.isLensTransitioning = false
                }
            }
        }
    }

    private func deviceForKind(_ kind: DeviceKind) -> AVCaptureDevice? {
        switch kind {
        case .ultraWide:
            return ultraWideDevice
        case .wide:
            return wideDevice
        case .telephoto:
            return telephotoDevice
        }
    }

    // MARK: - On-Demand Per-Lens Diagnostic Report

    public func generatePerLensReport() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            var report = "=== RawCam Per-Lens Diagnostic Report ===\n"
            report += "Generated: \(Date().description)\n\n"

            let lensesToInspect: [(LensOption, AVCaptureDevice?)] = [
                (.ultraWide, self.ultraWideDevice),
                (.wide, self.wideDevice),
                (.sensorCrop, self.wideDevice),
                (self.telephotoDevice != nil ? .telephoto(factor: self.telephotoFactor) : .telephoto(factor: 3), self.telephotoDevice)
            ]

            for (option, device) in lensesToInspect {
                report += "[\(option.displayName) - \(option.targetDeviceKind.rawValue.capitalized)]\n"
                guard let device = device else {
                    report += "Hardware Status: Not available on this device.\n\n"
                    continue
                }

                report += "Device Name: \(device.localizedName)\n"
                report += "Physical Aperture: ƒ/\(String(format: "%.1f", device.lensAperture))\n"
                if case .telephoto(let factor) = option {
                    report += "Derived Optical Magnification: \(factor)x\n"
                }

                let candidates = device.formats.enumerated().map { index, format in
                    self.makeFormatDescriptor(from: format, id: "fmt_\(index)")
                }

                let decision = selectOptimalFormat(candidates: candidates)
                switch decision {
                case .selected(let best):
                    report += "Selected Format: \(best.dimensions.width) x \(best.dimensions.height)\n"
                    report += "Max Frame Rate: \(best.maxFrameRate) fps\n"
                    report += "Supports 30fps: \(best.supports30fps)\n"
                    report += "Bayer RAW Available: \(best.hasBayerRAW) (Formats: \(best.bayerRawFormats.count))\n"
                    report += "Max Photo Dimensions:\n"
                    for d in best.supportedMaxPhotoDimensions {
                        report += "  - \(d.width) x \(d.height)\n"
                    }
                case .unsupported(let reason):
                    report += "Decision: Unsupported (\(reason))\n"
                }
                report += "\n"
            }

            logger.info("\n\(report)")
            Task { @MainActor in
                self.state?.perLensTelemetry = report
            }
        }
    }

    // MARK: - Session Configuration

    private func configureSession() {
        logger.info("Configuring capture session on serial sessionQueue...")

        discoverDevices()

        guard let wide = wideDevice else {
            logger.error("No back wide-angle camera available.")
            let errText = "Error: No back wide-angle camera found on this device."
            Task { @MainActor in
                self.state?.debugTelemetry = errText
            }
            return
        }

        currentDevice = wide
        currentLens = .wide

        do {
            let input = try AVCaptureDeviceInput(device: wide)
            session.beginConfiguration()
            if session.canAddInput(input) {
                session.addInput(input)
                currentInput = input
            } else {
                logger.error("Cannot add wide device input to session.")
                session.commitConfiguration()
                return
            }

            if session.canAddOutput(photoOutput) {
                session.addOutput(photoOutput)
            } else {
                logger.error("Cannot add photo output to session.")
                session.commitConfiguration()
                return
            }
            session.commitConfiguration()
        } catch {
            logger.error("Failed to create AVCaptureDeviceInput: \(error.localizedDescription)")
            let errText = "Error creating device input: \(error.localizedDescription)"
            Task { @MainActor in
                self.state?.debugTelemetry = errText
            }
            return
        }

        // Configure initial format on wide camera: 30fps Bayer RAW
        session.beginConfiguration()
        session.sessionPreset = .photo
        session.commitConfiguration()

        let supports30 = wide.activeFormat.videoSupportedFrameRateRanges.contains {
            $0.minFrameRate <= 30.01 && $0.maxFrameRate >= 29.99
        }
        if supports30 {
            do {
                try wide.lockForConfiguration()
                wide.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
                wide.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
                wide.unlockForConfiguration()
            } catch {
                logger.error("Failed to lock 30fps on wide camera: \(error.localizedDescription)")
            }
        }

        let probeADims = wide.activeFormat.formatDescription.dimensions
        let probeASupportedPhotoDims = wide.activeFormat.supportedMaxPhotoDimensions
        let probeARawFormats = photoOutput.availableRawPhotoPixelFormatTypes
        let probeABayerFormats = probeARawFormats.filter { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
        let probeAMaxFPS = wide.activeFormat.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0.0

        let probeADescriptor = FormatDescriptor(
            id: "Wide (photo preset)",
            dimensions: PixelDimensions(width: Int(probeADims.width), height: Int(probeADims.height)),
            supportedMaxPhotoDimensions: probeASupportedPhotoDims.map { PixelDimensions(width: Int($0.width), height: Int($0.height)) },
            minFrameRate: 30.0,
            maxFrameRate: probeAMaxFPS,
            rawFormats: probeARawFormats,
            bayerRawFormats: probeABayerFormats
        )

        if let maxDim = wide.activeFormat.supportedMaxPhotoDimensions.max(by: { ($0.width * $0.height) < ($1.width * $1.height) }) {
            photoOutput.maxPhotoDimensions = maxDim
        }

        // Attach video data output for frame rate counting
        session.beginConfiguration()
        videoDataOutput.alwaysDiscardsLateVideoFrames = true
        videoDataOutput.setSampleBufferDelegate(cameraFrameCounter, queue: videoDataQueue)
        if session.canAddOutput(videoDataOutput) {
            session.addOutput(videoDataOutput)
        }
        session.commitConfiguration()

        // Build available lenses list
        var lenses: [LensOption] = []
        if ultraWideDevice != nil { lenses.append(.ultraWide) }
        lenses.append(.wide)
        lenses.append(.sensorCrop)
        if telephotoDevice != nil { lenses.append(.telephoto(factor: telephotoFactor)) }

        let aperture = wide.lensAperture
        let apertureStr = "ƒ/\(String(format: "%.1f", aperture))"

        let telemetry = buildTelemetryReport(
            device: wide,
            descriptor: probeADescriptor,
            configuredMaxDimensions: photoOutput.maxPhotoDimensions
        )

        logger.info("\n\(telemetry)")

        Task { @MainActor in
            self.state?.availableLenses = lenses
            self.state?.currentAperture = apertureStr
            self.state?.debugTelemetry = telemetry
        }

        isConfigured = true

        if shouldBeRunning && !session.isRunning {
            cameraFrameCounter.reset()
            session.startRunning()
            Task { @MainActor in
                self.state?.isRunning = self.session.isRunning
                self.startUIFrameCounter()
            }
        }
    }

    private func discoverDevices() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
            mediaType: .video,
            position: .back
        )

        for device in discovery.devices {
            switch device.deviceType {
            case .builtInUltraWideCamera:
                self.ultraWideDevice = device
            case .builtInWideAngleCamera:
                self.wideDevice = device
            case .builtInTelephotoCamera:
                self.telephotoDevice = device
            default:
                break
            }
        }

        // Calculate optical magnification for telephoto if present
        if let tele = telephotoDevice, let wide = wideDevice {
            let wideFOV = Double(wide.activeFormat.videoFieldOfView)
            let teleFOV = Double(tele.activeFormat.videoFieldOfView)
            if wideFOV > 0 && teleFOV > 0 {
                let ratio = tan((wideFOV * .pi / 180.0) / 2.0) / tan((teleFOV * .pi / 180.0) / 2.0)
                let factor = Int(round(ratio))
                self.telephotoFactor = max(factor, 2)
            } else {
                self.telephotoFactor = 3
            }
        }
    }

    private func makeFormatDescriptor(from format: AVCaptureDevice.Format, id: String) -> FormatDescriptor {
        let dims = format.formatDescription.dimensions
        let photoDims = format.supportedMaxPhotoDimensions.map {
            PixelDimensions(width: Int($0.width), height: Int($0.height))
        }
        let minFPS = format.videoSupportedFrameRateRanges.map(\.minFrameRate).min() ?? 0.0
        let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0.0
        let rawFormats = photoOutput.availableRawPhotoPixelFormatTypes
        let bayerFormats = rawFormats.filter { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }

        return FormatDescriptor(
            id: id,
            dimensions: PixelDimensions(width: Int(dims.width), height: Int(dims.height)),
            supportedMaxPhotoDimensions: photoDims,
            minFrameRate: minFPS,
            maxFrameRate: maxFPS,
            rawFormats: rawFormats,
            bayerRawFormats: bayerFormats
        )
    }

    private func registerNotifications() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption),
            name: .AVCaptureSessionWasInterrupted,
            object: session
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruptionEnded),
            name: .AVCaptureSessionInterruptionEnded,
            object: session
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleRuntimeError),
            name: .AVCaptureSessionRuntimeError,
            object: session
        )
    }

    @objc private func handleInterruption(notification: Notification) {
        logger.warning("Capture session was interrupted.")
        Task { @MainActor [weak self] in
            self?.state?.isInterrupted = true
        }
    }

    @objc private func handleInterruptionEnded(notification: Notification) {
        logger.info("Capture session interruption ended.")
        Task { @MainActor [weak self] in
            self?.state?.isInterrupted = false
        }
    }

    @objc private func handleRuntimeError(notification: Notification) {
        guard let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError else { return }
        logger.error("Capture session runtime error: \(error.localizedDescription) (code: \(error.code.rawValue))")
        if error.code == .mediaServicesWereReset {
            sessionQueue.async { [weak self] in
                guard let self = self else { return }
                if !self.session.isRunning {
                    self.cameraFrameCounter.reset()
                    self.session.startRunning()
                    Task { @MainActor in
                        self.state?.isRunning = self.session.isRunning
                        self.startUIFrameCounter()
                    }
                }
            }
        }
    }

    private func buildTelemetryReport(
        device: AVCaptureDevice,
        descriptor: FormatDescriptor,
        configuredMaxDimensions: CMVideoDimensions
    ) -> String {
        var report = "=== RawCam Hardware Telemetry ===\n"
        report += "Device: \(device.localizedName) (\(device.deviceType.rawValue))\n"
        report += "Physical Aperture: ƒ/\(String(format: "%.1f", device.lensAperture))\n\n"

        report += "[Active Sensor Dimensions]\n"
        report += "Video: \(descriptor.dimensions.width) x \(descriptor.dimensions.height)\n"
        report += "Max Frame Rate: \(descriptor.maxFrameRate) fps (Locked to 30 fps)\n"
        report += "Configured Max Photo Dimensions: \(configuredMaxDimensions.width) x \(configuredMaxDimensions.height)\n"
        report += "Available RAW Formats (\(descriptor.rawFormats.count)):\n"
        for fmt in descriptor.rawFormats {
            let isBayer = descriptor.bayerRawFormats.contains(fmt)
            report += "  - \(formatFourCC(fmt)) | True Bayer: \(isBayer)\n"
        }
        report += "Has Bayer RAW: \(descriptor.hasBayerRAW)\n"
        return report
    }

    private func formatFourCC(_ code: UInt32) -> String {
        let b0 = UInt8((code >> 24) & 0xff)
        let b1 = UInt8((code >> 16) & 0xff)
        let b2 = UInt8((code >> 8) & 0xff)
        let b3 = UInt8(code & 0xff)
        let bytes = [b0, b1, b2, b3]
        if bytes.allSatisfy({ $0 >= 32 && $0 <= 126 }) {
            let str = String(bytes: bytes, encoding: .ascii) ?? "????"
            return "'\(str)' (0x\(String(format: "%08X", code)))"
        } else {
            return "0x\(String(format: "%08X", code))"
        }
    }
}
#endif
