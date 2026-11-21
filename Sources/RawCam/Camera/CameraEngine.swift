import AVFoundation
import CoreMedia
import OSLog
import Observation
import UIKit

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

    private func configureSession() {
        logger.info("Configuring capture session on serial sessionQueue...")

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            logger.error("No back wide-angle camera available.")
            let errText = "Error: No back wide-angle camera found on this device."
            Task { @MainActor in
                self.state?.debugTelemetry = errText
            }
            return
        }

        do {
            let input = try AVCaptureDeviceInput(device: device)
            session.beginConfiguration()
            if session.canAddInput(input) {
                session.addInput(input)
            } else {
                logger.error("Cannot add device input to session.")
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

        // --- Probe A: Default Photo Preset ---
        session.beginConfiguration()
        session.sessionPreset = .photo
        session.commitConfiguration()

        let probeASupports30 = device.activeFormat.videoSupportedFrameRateRanges.contains {
            $0.minFrameRate <= 30.01 && $0.maxFrameRate >= 29.99
        }
        if probeASupports30 {
            do {
                try device.lockForConfiguration()
                device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
                device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
                device.unlockForConfiguration()
            } catch {
                logger.error("Failed to lock 30fps frame duration on Probe A: \(error.localizedDescription)")
            }
        }

        let probeADims = device.activeFormat.formatDescription.dimensions
        let probeASupportedPhotoDims = device.activeFormat.supportedMaxPhotoDimensions
        let probeARawFormats = photoOutput.availableRawPhotoPixelFormatTypes
        let probeABayerFormats = probeARawFormats.filter { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
        let probeAMaxFPS = device.activeFormat.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0.0
        let probeAFormat = device.activeFormat

        let probeADescriptor = FormatDescriptor(
            id: "Probe A (photo preset)",
            dimensions: probeADims,
            supportedMaxPhotoDimensions: probeASupportedPhotoDims,
            maxFrameRate: probeAMaxFPS,
            rawFormats: probeARawFormats,
            bayerRawFormats: probeABayerFormats
        )

        logger.info("Probe A completed. Dimensions: \(probeADims.width)x\(probeADims.height), Bayer formats: \(probeABayerFormats.count)")

        // --- Probe B: Candidate 60fps Format ---
        let candidateFormat = device.formats
            .filter { format in
                format.videoSupportedFrameRateRanges.contains {
                    $0.maxFrameRate >= 59.9 && $0.minFrameRate <= 30.01
                }
            }
            .max { a, b in
                let dimA = a.formatDescription.dimensions
                let dimB = b.formatDescription.dimensions
                return (dimA.width * dimA.height) < (dimB.width * dimB.height)
            }

        var probeBDescriptor: FormatDescriptor? = nil

        if let candidate = candidateFormat {
            session.beginConfiguration()
            do {
                try device.lockForConfiguration()
                device.activeFormat = candidate
                device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 60)
                device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
                device.unlockForConfiguration()
            } catch {
                logger.error("Failed to set candidate 60fps format: \(error.localizedDescription)")
            }
            session.commitConfiguration()

            let probeBDims = device.activeFormat.formatDescription.dimensions
            let probeBSupportedPhotoDims = device.activeFormat.supportedMaxPhotoDimensions
            let probeBRawFormats = photoOutput.availableRawPhotoPixelFormatTypes
            let probeBBayerFormats = probeBRawFormats.filter { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
            let probeBMaxFPS = device.activeFormat.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0.0

            probeBDescriptor = FormatDescriptor(
                id: "Probe B (candidate 60fps)",
                dimensions: probeBDims,
                supportedMaxPhotoDimensions: probeBSupportedPhotoDims,
                maxFrameRate: probeBMaxFPS,
                rawFormats: probeBRawFormats,
                bayerRawFormats: probeBBayerFormats
            )
            logger.info("Probe B completed. Dimensions: \(probeBDims.width)x\(probeBDims.height), Bayer formats: \(probeBBayerFormats.count)")
        } else {
            logger.info("No candidate 60fps format found on device.")
        }

        // --- Step 3: Pure Format Decision & Fallback Execution ---
        let decision = selectOptimalFormat(photoPresetFormat: probeADescriptor, candidate60fpsFormat: probeBDescriptor)
        var decisionNotice = ""

        switch decision {
        case .use60fps(let chosen):
            decisionNotice = "Selected 60fps format: \(chosen.id) (\(chosen.dimensions.width)x\(chosen.dimensions.height))"
            logger.info("\(decisionNotice)")

        case .fallbackToBayer(let chosen, let reason):
            decisionNotice = "FALLBACK: \(reason). Reverting to: \(chosen.id)"
            logger.warning("\(decisionNotice)")
            session.beginConfiguration()
            do {
                try device.lockForConfiguration()
                device.activeFormat = probeAFormat
                let supports30 = probeAFormat.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= 30.01 && $0.maxFrameRate >= 29.99
                }
                if supports30 {
                    device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
                    device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
                } else {
                    device.activeVideoMinFrameDuration = .invalid
                    device.activeVideoMaxFrameDuration = .invalid
                }
                device.unlockForConfiguration()
            } catch {
                logger.error("Failed to lock for Probe A fallback: \(error.localizedDescription)")
            }
            session.commitConfiguration()

        case .unsupported(let reason):
            decisionNotice = "UNSUPPORTED: \(reason)"
            logger.error("\(decisionNotice)")
        }

        // Configure modern max photo dimensions
        if let maxDim = device.activeFormat.supportedMaxPhotoDimensions.max(by: { ($0.width * $0.height) < ($1.width * $1.height) }) {
            photoOutput.maxPhotoDimensions = maxDim
        }

        // --- Step 4: Attach Video Data Output ---
        session.beginConfiguration()
        videoDataOutput.alwaysDiscardsLateVideoFrames = true
        videoDataOutput.setSampleBufferDelegate(cameraFrameCounter, queue: videoDataQueue)
        if session.canAddOutput(videoDataOutput) {
            session.addOutput(videoDataOutput)
            logger.info("AVCaptureVideoDataOutput attached successfully.")
        } else {
            logger.error("Unable to attach AVCaptureVideoDataOutput.")
        }
        session.commitConfiguration()

        // Build diagnostic telemetry
        let telemetry = buildTelemetryReport(
            device: device,
            probeA: probeADescriptor,
            probeB: probeBDescriptor,
            decisionNotice: decisionNotice,
            finalFormat: device.activeFormat,
            configuredMaxDimensions: photoOutput.maxPhotoDimensions
        )

        logger.info("\n\(telemetry)")

        Task { @MainActor in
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
        probeA: FormatDescriptor,
        probeB: FormatDescriptor?,
        decisionNotice: String,
        finalFormat: AVCaptureDevice.Format,
        configuredMaxDimensions: CMVideoDimensions
    ) -> String {
        var report = "=== RawCam Hardware Telemetry ===\n"
        report += "Device: \(device.localizedName) (\(device.deviceType.rawValue))\n\n"

        report += "[Probe A: Default Photo Preset]\n"
        report += "Dimensions: \(probeA.dimensions.width) x \(probeA.dimensions.height)\n"
        report += "Max Frame Rate: \(probeA.maxFrameRate) fps\n"
        report += "Supported Max Photo Dims:\n"
        for dim in probeA.supportedMaxPhotoDimensions {
            report += "  - \(dim.width) x \(dim.height)\n"
        }
        report += "Available RAW Formats (\(probeA.rawFormats.count)):\n"
        for fmt in probeA.rawFormats {
            let isBayer = probeA.bayerRawFormats.contains(fmt)
            report += "  - \(formatFourCC(fmt)) | True Bayer: \(isBayer)\n"
        }
        report += "Has Bayer RAW: \(probeA.hasBayerRAW)\n\n"

        report += "[Probe B: Candidate 60fps Format]\n"
        if let probeB = probeB {
            report += "Dimensions: \(probeB.dimensions.width) x \(probeB.dimensions.height)\n"
            report += "Max Frame Rate: \(probeB.maxFrameRate) fps\n"
            report += "Supported Max Photo Dims:\n"
            for dim in probeB.supportedMaxPhotoDimensions {
                report += "  - \(dim.width) x \(dim.height)\n"
            }
            report += "Available RAW Formats (\(probeB.rawFormats.count)):\n"
            for fmt in probeB.rawFormats {
                let isBayer = probeB.bayerRawFormats.contains(fmt)
                report += "  - \(formatFourCC(fmt)) | True Bayer: \(isBayer)\n"
            }
            report += "Has Bayer RAW: \(probeB.hasBayerRAW)\n\n"
        } else {
            report += "No 60fps candidate format available.\n\n"
        }

        report += "[Format Selection Decision]\n"
        report += "\(decisionNotice)\n\n"

        report += "[Active Final Hardware State]\n"
        let activeDims = finalFormat.formatDescription.dimensions
        let activeFPS = finalFormat.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0.0
        report += "Active Video Dimensions: \(activeDims.width) x \(activeDims.height)\n"
        report += "Active Max Frame Rate: \(activeFPS) fps\n"
        report += "Configured Max Photo Dimensions: \(configuredMaxDimensions.width) x \(configuredMaxDimensions.height)\n"
        report += "VideoDataOutput Active: true\n"

        return report
    }

    private func formatFourCC(_ code: OSType) -> String {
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
