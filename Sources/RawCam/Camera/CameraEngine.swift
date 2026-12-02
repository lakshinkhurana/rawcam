#if canImport(UIKit)
import AVFoundation
import CoreMedia
import OSLog
import Observation
import Photos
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

    // Timing & verification metrics
    public var lastSessionReconfigMs: Double = 0.0
    public var lastTapToFirstFrameMs: Double = 0.0
    public var lastReadbackMinDuration: String = "1/30s"
    public var lastReadbackMaxDuration: String = "1/30s"

    // Manual exposure & read-only physical aperture state
    public var exposureMode: ExposureControlMode = .auto
    public var exposureLimits: ExposureLimits = .fallbackDefault
    public var liveISO: Float = 100.0
    public var liveDurationSeconds: Double = 1.0 / 60.0
    public var readbackISO: Float = 100.0
    public var readbackDurationSeconds: Double = 1.0 / 60.0
    public var targetISO: Float = 100.0
    public var targetDurationSeconds: Double = 1.0 / 60.0
    public var rawApertureValue: Float = 1.8
    public var exposureLockCount: Int = 0
    public var lastExposureApplyIntervalMs: Double = 0.0
    public var isDiagnosticVideoHDRAndGTMEnabled: Bool = false
    public var isVideoHDREnabled: Bool = false
    public var isGlobalToneMappingEnabled: Bool = false
    public var postToggleBayerRAWAvailable: Bool = false
    public var exposureTargetOffset: Float = 0.0

    // Bayer RAW capture pipeline state (Brief 005)
    public var isCapturingPhoto: Bool = false
    public var isShutterFlashVisible: Bool = false
    public var resolutionPreference: PhotoResolutionPreference = .maxSupported48MP
    public var isAppleProRAWEnabled: Bool = false
    public var activeBayerFormatDescription: String = "Unknown"
    public var configuredPhotoMaxDimensions: String = "0x0"
    public var availableRawFormatsDebug: String = "[]"
    public var availableRawFileTypesDebug: String = "[]"
    public var dngSupportedFormatsDebug: String = "[]"
    public var supportedMaxPhotoDimsDebug: String = "[]"
    public var bayerDimensionProbeSummary: String = ""
    public var photoConnectionRotationAngle: Double = 0.0
    public var photoConnectionScaleFactor: Double = 1.0
    public var photoPermissionDenied: Bool = false
    public var photoAuthorizationStatusText: String = "Unknown"
    public var lastCaptureSummary: String? = nil
    public var captureToastSequence: Int = 0
    public var lastCaptureError: String? = nil
    public var lastCaptureRecord: CaptureResultRecord? = nil
    public var suggestedFallbackDimensions: PixelDimensions? = nil
    public var captureDiagnosticsLog: String = ""

    public init() {}
}

private struct KVOThrottleState {
    var generation: Int = 0
    var lastDispatchTime: Double = 0.0
    var latestISO: Float?
    var latestDurationSeconds: Double?
    var latestTargetOffset: Float?
    var flushScheduled: Bool = false
}

private struct VideoPipelineConfirmation {
    let isVideoHDREnabled: Bool
    let isGlobalToneMappingEnabled: Bool
    let hasBayerRAW: Bool
    let minDurationString: String
    let maxDurationString: String
}

private struct VerifiedBayerConfig {
    let formatIndex: Int
    let formatMediaSubType: FourCharCode
    let formatDimensions: PixelDimensions
    let maxPhotoDimensions: PixelDimensions
    let bayerFourCC: String
    let probeSummary: String
}

public final class CameraEngine: @unchecked Sendable {
    private let sessionQueue = DispatchQueue(label: "com.rawcam.sessionQueue", qos: .userInitiated)
    private let videoDataQueue = DispatchQueue(label: "com.rawcam.videoDataQueue", qos: .userInteractive)
    private let captureProcessingQueue = DispatchQueue(label: "com.rawcam.captureProcessingQueue", qos: .userInitiated)

    public let session = AVCaptureSession()
    public let photoOutput = AVCapturePhotoOutput()
    public let videoDataOutput = AVCaptureVideoDataOutput()

    private let cameraFrameCounter = CameraFrameCounter()
    private let uiFrameCounter = UIFrameCounter()

    private weak var state: CameraState?
    private var isConfigured: Bool = false
    private var shouldBeRunning: Bool = false
    private var currentSwapToken: Int = 0

    // Hardware device management
    private var ultraWideDevice: AVCaptureDevice?
    private var wideDevice: AVCaptureDevice?
    private var telephotoDevice: AVCaptureDevice?
    private var telephotoFactor: Int = 3

    private var currentDevice: AVCaptureDevice?
    private var currentInput: AVCaptureDeviceInput?
    private var currentLens: LensOption = .wide

    // Manual exposure & KVO state (sessionQueue-confined except kvoLock/kvoState)
    private var isoObservation: NSKeyValueObservation?
    private var durationObservation: NSKeyValueObservation?
    private var isManualExposureActive: Bool = false
    private var queuedTargetISO: Float = 100.0
    private var queuedTargetDurationSeconds: Double = 1.0 / 60.0
    private var exposureThrottleGate = ExposureThrottleGate(minIntervalSeconds: 0.075)
    private var pendingFlushWorkItem: DispatchWorkItem?
    private var flushGeneration: Int = 0
    private var exposureLockCount: Int = 0
    private var lastExposureLockTimestamp: Double?
    private var isDiagnosticVideoHDRAndGTMEnabled: Bool = false
    private let kvoLock = NSLock()
    private var kvoState = KVOThrottleState()

    // Photo capture pipeline state (sessionQueue-confined except activeCaptureIDs on MainActor)
    private var isCaptureInFlight: Bool = false
    private var inFlightDelegates: [Int64: RawPhotoCaptureDelegate] = [:]
    private var resolutionPreference: PhotoResolutionPreference = .maxSupported48MP
    private var pendingCaptureAspectRatio: AspectRatio? = nil
    private var verifiedMaxBayerByLens: [DeviceKind: [PhotoResolutionPreference: VerifiedBayerConfig]] = [:]
    private var lastBayerDimensionProbeSummary: String = ""
    @MainActor private var activeCaptureIDs: Set<Int64> = []

    public init() {
        registerNotifications()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        isoObservation?.invalidate()
        durationObservation?.invalidate()
        pendingFlushWorkItem?.cancel()
        Task { @MainActor [uiFrameCounter] in
            uiFrameCounter.stop()
        }
    }

    @MainActor
    public func checkPermissionsAndConfigure(state: CameraState) {
        self.state = state
        refreshPhotoAuthorizationState()

        cameraFrameCounter.setUpdateHandler { [weak self] fps in
            Task { @MainActor in
                self?.state?.cameraFPS = fps
            }
        }

        cameraFrameCounter.setFirstFrameHandler { [weak self] option, tapToFirstFrameMs in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.state?.selectedLens = option
                if self.state?.pendingLens == option {
                    self.state?.pendingLens = nil
                }
                self.state?.lastTapToFirstFrameMs = tapToFirstFrameMs
                withAnimation(.easeInOut(duration: 0.15)) {
                    self.state?.isLensTransitioning = false
                }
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
        Task { @MainActor [weak self] in
            self?.refreshPhotoAuthorizationState()
        }
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.shouldBeRunning = true
            if self.isConfigured && !self.session.isRunning {
                self.cameraFrameCounter.reset()
                self.session.startRunning()
                let isRunningNow = self.session.isRunning
                Task { @MainActor in
                    self.state?.isRunning = isRunningNow
                    self.startUIFrameCounter()
                }
                if isRunningNow, let pendingRatio = self.pendingCaptureAspectRatio {
                    self.pendingCaptureAspectRatio = nil
                    self.performCaptureOnSessionQueue(aspectRatio: pendingRatio)
                }
            } else if self.isConfigured && self.session.isRunning, let pendingRatio = self.pendingCaptureAspectRatio {
                self.pendingCaptureAspectRatio = nil
                self.performCaptureOnSessionQueue(aspectRatio: pendingRatio)
            }
        }
    }

    public func stop() {
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.shouldBeRunning = false
            self.pendingCaptureAspectRatio = nil
            self.isCaptureInFlight = false
            self.inFlightDelegates.removeAll()
            if self.session.isRunning {
                self.session.stopRunning()
            }
            Task { @MainActor in
                self.activeCaptureIDs.removeAll()
                self.state?.isCapturingPhoto = false
                self.state?.isShutterFlashVisible = false
                self.state?.isRunning = false
                self.state?.cameraFPS = 0.0
                self.uiFrameCounter.stop()
            }
        }
    }

    private func runOnMain(_ work: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            Task { @MainActor in
                work()
            }
        }
    }

    @MainActor
    private func startUIFrameCounter() {
        uiFrameCounter.start { [weak self] fps in
            self?.state?.uiFPS = fps
        }
    }

    // MARK: - Manual Exposure Control

    public func setAutoExposure() {
        runOnMain { [weak self] in
            guard let self = self, let state = self.state else { return }
            state.exposureMode = .auto
            state.targetISO = ExposureModel.clampISO(state.liveISO, limits: state.exposureLimits)
            state.targetDurationSeconds = ExposureModel.clampDurationSeconds(
                state.liveDurationSeconds,
                limits: state.exposureLimits
            )
        }

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.flushGeneration += 1
            self.pendingFlushWorkItem?.cancel()
            self.pendingFlushWorkItem = nil
            self.exposureThrottleGate.reset()
            self.isManualExposureActive = false
            self.lastExposureLockTimestamp = nil

            guard self.isConfigured, let device = self.currentDevice else { return }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                do {
                    try device.lockForConfiguration()
                    device.exposureMode = .continuousAutoExposure
                    self.apply30FPSLockIfSupported(on: device)
                    device.unlockForConfiguration()
                } catch {
                    logger.error("Failed to restore continuousAutoExposure: \(error.localizedDescription)")
                }
            }

            let liveISO = device.iso
            let liveDuration = CMTimeGetSeconds(device.exposureDuration)
            let targetOffset = device.exposureTargetOffset
            Task { @MainActor [weak self] in
                guard let self = self, let state = self.state else { return }
                state.liveISO = liveISO
                state.liveDurationSeconds = liveDuration
                state.readbackISO = liveISO
                state.readbackDurationSeconds = liveDuration
                state.exposureTargetOffset = targetOffset
                if state.exposureMode == .auto {
                    state.targetISO = ExposureModel.clampISO(liveISO, limits: state.exposureLimits)
                    state.targetDurationSeconds = ExposureModel.clampDurationSeconds(
                        liveDuration,
                        limits: state.exposureLimits
                    )
                }
            }
        }
    }

    public func setDiagnosticVideoHDRAndGTMEnabled(_ enabled: Bool) {
        runOnMain { [weak self] in
            self?.state?.isDiagnosticVideoHDRAndGTMEnabled = enabled
        }

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.isDiagnosticVideoHDRAndGTMEnabled = enabled
            guard self.isConfigured, let device = self.currentDevice else { return }

            let (confirmation, _) = self.runPostCommitHDRAndNegotiation(
                on: device,
                kind: self.currentLens.targetDeviceKind,
                preference: self.resolutionPreference,
                hdrEnabled: enabled,
                alwaysNegotiate: false
            )
            let (finalBayerAvailable, _) = self.effectiveBayerRAWAvailable(
                on: device,
                lens: self.currentLens,
                preference: self.resolutionPreference
            )
            self.updatePhotoPipelineSnapshotOnSessionQueue()
            self.syncDeviceStateToMainActor(
                device: device,
                confirmation: confirmation,
                postToggleBayerRAW: finalBayerAvailable,
                syncExposureTargetsAndLimits: false,
                syncReadbackWhenManual: true,
                diagnosticHDRFlag: enabled
            )
        }
    }

    public func setManualExposure(iso: Float, durationSeconds: Double) {
        runOnMain { [weak self] in
            guard let self = self, let state = self.state else { return }
            state.exposureMode = .manual
            state.targetISO = ExposureModel.clampISO(iso, limits: state.exposureLimits)
            state.targetDurationSeconds = ExposureModel.clampDurationSeconds(
                durationSeconds,
                limits: state.exposureLimits
            )
        }

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.isManualExposureActive = true
            self.queuedTargetISO = iso
            self.queuedTargetDurationSeconds = durationSeconds

            guard self.isConfigured, let device = self.currentDevice else { return }
            let now = CACurrentMediaTime()
            let action = self.exposureThrottleGate.enqueue(
                ExposureTarget(iso: iso, durationSeconds: durationSeconds),
                at: now
            )

            switch action {
            case .applyNow(let target):
                self.flushGeneration += 1
                self.pendingFlushWorkItem?.cancel()
                self.pendingFlushWorkItem = nil
                self.applyManualExposureToDevice(device, target: target, at: now)

            case .scheduleFlush(let afterSeconds):
                if self.pendingFlushWorkItem == nil {
                    self.scheduleTrailingExposureFlush(afterSeconds: afterSeconds)
                }
            }
        }
    }

    private func scheduleTrailingExposureFlush(afterSeconds: Double) {
        pendingFlushWorkItem?.cancel()
        flushGeneration += 1
        let expectedGeneration = flushGeneration
        let delay = max(0.001, afterSeconds + 0.001)
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, self.flushGeneration == expectedGeneration else { return }
            self.pendingFlushWorkItem = nil
            guard self.isConfigured, self.isManualExposureActive, let device = self.currentDevice else { return }

            let now = CACurrentMediaTime()
            if let target = self.exposureThrottleGate.flushIfReady(at: now) {
                self.applyManualExposureToDevice(device, target: target, at: now)
            } else if self.exposureThrottleGate.hasPendingTarget {
                let remaining = max(0.005, self.exposureThrottleGate.remainingCooldownSeconds(at: now))
                self.scheduleTrailingExposureFlush(afterSeconds: remaining)
            }
        }
        pendingFlushWorkItem = item
        sessionQueue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func applyManualExposureToDevice(
        _ device: AVCaptureDevice,
        target: ExposureTarget,
        at timestamp: Double
    ) {
        guard device.isExposureModeSupported(.custom) else {
            logger.warning("Custom exposure mode not supported on \(device.localizedName)")
            return
        }

        let clamped = clampedExposureParameters(
            iso: target.iso,
            durationSeconds: target.durationSeconds,
            for: device
        )

        var readbackISO = device.iso
        var readbackDuration = CMTimeGetSeconds(device.exposureDuration)
        var targetOffset = device.exposureTargetOffset
        var applyID = exposureLockCount
        let deviceID = ObjectIdentifier(device)

        do {
            try device.lockForConfiguration()
            exposureLockCount += 1
            applyID = exposureLockCount
            let completionApplyID = applyID
            device.setExposureModeCustom(duration: clamped.duration, iso: clamped.iso) { [weak self] _ in
                self?.sessionQueue.async { [weak self] in
                    guard let self = self,
                          self.isManualExposureActive,
                          self.exposureLockCount == completionApplyID,
                          let active = self.currentDevice,
                          ObjectIdentifier(active) == deviceID else { return }
                    let settledISO = active.iso
                    let settledDuration = CMTimeGetSeconds(active.exposureDuration)
                    let settledOffset = active.exposureTargetOffset
                    Task { @MainActor [weak self] in
                        guard let self = self, let state = self.state, state.exposureMode == .manual else { return }
                        state.readbackISO = settledISO
                        state.readbackDurationSeconds = settledDuration
                        state.exposureTargetOffset = settledOffset
                    }
                }
            }
            readbackISO = device.iso
            readbackDuration = CMTimeGetSeconds(device.exposureDuration)
            targetOffset = device.exposureTargetOffset
            device.unlockForConfiguration()
        } catch {
            logger.error("Failed to lock device for manual exposure: \(error.localizedDescription)")
            return
        }

        let intervalMs: Double
        if let prev = lastExposureLockTimestamp {
            intervalMs = max(0.0, (timestamp - prev) * 1000.0)
        } else {
            intervalMs = 0.0
        }
        lastExposureLockTimestamp = timestamp
        queuedTargetISO = clamped.iso
        queuedTargetDurationSeconds = clamped.durationSeconds

        let finalApplyID = applyID
        Task { @MainActor [weak self] in
            guard let self = self, let state = self.state else { return }
            state.readbackISO = readbackISO
            state.readbackDurationSeconds = readbackDuration
            state.exposureTargetOffset = targetOffset
            state.exposureLockCount = finalApplyID
            state.lastExposureApplyIntervalMs = intervalMs
        }
    }

    private func applyVideoHDRAndToneMapping(
        to device: AVCaptureDevice,
        enabled: Bool
    ) -> VideoPipelineConfirmation {
        let format = device.activeFormat
        do {
            try device.lockForConfiguration()
            if enabled {
                if format.isVideoHDRSupported {
                    device.automaticallyAdjustsVideoHDREnabled = false
                    device.isVideoHDREnabled = true
                } else {
                    device.automaticallyAdjustsVideoHDREnabled = true
                }
                if format.isGlobalToneMappingSupported {
                    device.isGlobalToneMappingEnabled = true
                }
            } else {
                device.automaticallyAdjustsVideoHDREnabled = false
                if format.isVideoHDRSupported {
                    device.isVideoHDREnabled = false
                }
                if format.isGlobalToneMappingSupported {
                    device.isGlobalToneMappingEnabled = false
                }
            }

            self.apply30FPSLockIfSupported(on: device)
            device.unlockForConfiguration()
        } catch {
            logger.error("Failed to configure Video HDR / GTM on \(device.localizedName): \(error.localizedDescription)")
        }

        let readMin = device.activeVideoMinFrameDuration
        let readMax = device.activeVideoMaxFrameDuration
        let hdrEnabled = device.isVideoHDREnabled
        let gtmEnabled = device.isGlobalToneMappingEnabled
        let hasBayer = photoOutput.availableRawPhotoPixelFormatTypes.contains {
            AVCapturePhotoOutput.isBayerRAWPixelFormat($0)
        }
        let minStr = formatCMTime(readMin)
        let maxStr = formatCMTime(readMax)

        logger.info("Post-commit Video HDR: \(hdrEnabled), GTM: \(gtmEnabled), BayerRAW: \(hasBayer), Duration: \(minStr)/\(maxStr)")

        return VideoPipelineConfirmation(
            isVideoHDREnabled: hdrEnabled,
            isGlobalToneMappingEnabled: gtmEnabled,
            hasBayerRAW: hasBayer,
            minDurationString: minStr,
            maxDurationString: maxStr
        )
    }

    // Expects caller to hold device.lockForConfiguration()
    private func apply30FPSLockIfSupported(on device: AVCaptureDevice) {
        let targetDuration = CMTime(value: 1, timescale: 30)
        guard CMTimeCompare(device.activeVideoMinFrameDuration, targetDuration) != 0 ||
              CMTimeCompare(device.activeVideoMaxFrameDuration, targetDuration) != 0 else {
            return
        }
        if formatSupports30FPS(device.activeFormat) {
            device.activeVideoMinFrameDuration = targetDuration
            device.activeVideoMaxFrameDuration = targetDuration
        }
    }

    private func resetZoomTo1x(on device: AVCaptureDevice) throws {
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.cancelVideoZoomRamp()
        device.videoZoomFactor = 1.0
    }

    private func effectiveBayerRAWAvailable(
        on device: AVCaptureDevice,
        lens: LensOption,
        preference: PhotoResolutionPreference
    ) -> (hasBayer: Bool, hasVerified: Bool) {
        let check = checkCurrentBayerDNGSupport()
        let liveHasBayer: Bool
        if case .selected = check.decision {
            liveHasBayer = true
        } else {
            liveHasBayer = false
        }
        let hasVerified = verifiedMaxBayerByLens[lens.targetDeviceKind]?[preference] != nil
        let isZoomedCropWithVerifiedWide = (lens == .sensorCrop) &&
            (Double(device.videoZoomFactor) > 1.001) &&
            hasVerified
        return (liveHasBayer || isZoomedCropWithVerifiedWide, hasVerified)
    }

    private func runPostCommitHDRAndNegotiation(
        on device: AVCaptureDevice,
        kind: DeviceKind,
        preference: PhotoResolutionPreference,
        hdrEnabled: Bool,
        alwaysNegotiate: Bool
    ) -> (confirmation: VideoPipelineConfirmation, didChangeFormat: Bool) {
        var confirmation = applyVideoHDRAndToneMapping(to: device, enabled: hdrEnabled)
        let shouldNegotiate = alwaysNegotiate ||
            (!confirmation.hasBayerRAW && Double(device.videoZoomFactor) <= 1.001 && !device.isRampingVideoZoom)
        guard shouldNegotiate else {
            return (confirmation, false)
        }
        let negotiated = negotiateAndApplyBayerMaxPhotoDimensions(
            for: device,
            kind: kind,
            preference: preference
        )
        if negotiated.didChangeFormat {
            confirmation = applyVideoHDRAndToneMapping(to: device, enabled: hdrEnabled)
        }
        return (confirmation, negotiated.didChangeFormat)
    }

    private func syncDeviceStateToMainActor(
        device: AVCaptureDevice,
        confirmation: VideoPipelineConfirmation,
        postToggleBayerRAW: Bool,
        syncExposureTargetsAndLimits: Bool,
        syncReadbackWhenManual: Bool,
        availableLenses: [LensOption]? = nil,
        lensWarning: String?? = nil,
        reconfigMs: Double? = nil,
        debugTelemetry: String? = nil,
        diagnosticHDRFlag: Bool? = nil
    ) {
        let aperture = device.lensAperture
        let apertureStr = ExposureModel.formatAperture(aperture)
        let limits = makeExposureLimits(from: device.activeFormat)
        let currentISO = device.iso
        let currentDuration = CMTimeGetSeconds(device.exposureDuration)
        let targetOffset = device.exposureTargetOffset

        Task { @MainActor [weak self] in
            guard let state = self?.state else { return }
            if let availableLenses {
                state.availableLenses = availableLenses
            }
            if let diagnosticHDRFlag {
                state.isDiagnosticVideoHDRAndGTMEnabled = diagnosticHDRFlag
            }
            if let lensWarning {
                state.lensWarning = lensWarning
            }
            if let reconfigMs {
                state.lastSessionReconfigMs = reconfigMs
            }
            if let debugTelemetry {
                state.debugTelemetry = debugTelemetry
            }
            state.isVideoHDREnabled = confirmation.isVideoHDREnabled
            state.isGlobalToneMappingEnabled = confirmation.isGlobalToneMappingEnabled
            state.postToggleBayerRAWAvailable = postToggleBayerRAW
            state.lastReadbackMinDuration = confirmation.minDurationString
            state.lastReadbackMaxDuration = confirmation.maxDurationString
            state.exposureTargetOffset = targetOffset
            state.liveISO = currentISO
            state.liveDurationSeconds = currentDuration

            if syncExposureTargetsAndLimits {
                state.rawApertureValue = aperture
                state.currentAperture = apertureStr
                state.exposureLimits = limits
                if state.exposureMode == .manual {
                    if syncReadbackWhenManual {
                        state.readbackISO = currentISO
                        state.readbackDurationSeconds = currentDuration
                    }
                    state.targetISO = ExposureModel.clampISO(state.targetISO, limits: limits)
                    state.targetDurationSeconds = ExposureModel.clampDurationSeconds(
                        state.targetDurationSeconds,
                        limits: limits
                    )
                } else {
                    state.readbackISO = currentISO
                    state.readbackDurationSeconds = currentDuration
                    state.targetISO = ExposureModel.clampISO(currentISO, limits: limits)
                    state.targetDurationSeconds = ExposureModel.clampDurationSeconds(
                        currentDuration,
                        limits: limits
                    )
                }
            } else if syncReadbackWhenManual || state.exposureMode != .manual {
                state.readbackISO = currentISO
                state.readbackDurationSeconds = currentDuration
            }
        }
    }

    private func makeExposureLimits(from format: AVCaptureDevice.Format) -> ExposureLimits {
        let minDur = CMTimeGetSeconds(format.minExposureDuration)
        let maxDur = CMTimeGetSeconds(format.maxExposureDuration)
        let safeMin = (minDur.isFinite && minDur > 0) ? minDur : ExposureLimits.fallbackDefault.minDurationSeconds
        let safeMax = (maxDur.isFinite && maxDur > 0) ? maxDur : ExposureLimits.maxManualShutterSeconds
        return ExposureLimits(
            minISO: format.minISO,
            maxISO: format.maxISO,
            minDurationSeconds: safeMin,
            maxDurationSeconds: min(safeMax, ExposureLimits.maxManualShutterSeconds)
        )
    }

    private func clampedExposureParameters(
        iso: Float,
        durationSeconds: Double,
        for device: AVCaptureDevice
    ) -> (iso: Float, duration: CMTime, durationSeconds: Double) {
        let format = device.activeFormat
        let limits = makeExposureLimits(from: format)

        let clampedISO = ExposureModel.clampISO(iso, limits: limits)
        let hardwareISO = min(max(clampedISO, format.minISO), format.maxISO)

        let clampedSeconds = ExposureModel.clampDurationSeconds(durationSeconds, limits: limits)
        var candidateCMTime = CMTimeMakeWithSeconds(clampedSeconds, preferredTimescale: 1_000_000_000)

        let formatMinCMTime = format.minExposureDuration
        let capCMTime = CMTime(value: 1, timescale: 30)
        let formatMaxCMTime = format.maxExposureDuration
        let effectiveMaxCMTime = CMTimeCompare(formatMaxCMTime, capCMTime) < 0 ? formatMaxCMTime : capCMTime

        if !candidateCMTime.isValid || candidateCMTime.isIndefinite {
            candidateCMTime = formatMinCMTime
        }
        if CMTimeCompare(candidateCMTime, formatMinCMTime) < 0 {
            candidateCMTime = formatMinCMTime
        }
        if CMTimeCompare(candidateCMTime, effectiveMaxCMTime) > 0 {
            candidateCMTime = effectiveMaxCMTime
        }
        if CMTimeCompare(candidateCMTime, formatMaxCMTime) > 0 {
            candidateCMTime = formatMaxCMTime
        }

        return (hardwareISO, candidateCMTime, CMTimeGetSeconds(candidateCMTime))
    }

    private func invalidateExposureObservers() {
        isoObservation?.invalidate()
        isoObservation = nil
        durationObservation?.invalidate()
        durationObservation = nil

        kvoLock.lock()
        kvoState.generation += 1
        kvoState.latestISO = nil
        kvoState.latestDurationSeconds = nil
        kvoState.latestTargetOffset = nil
        kvoState.flushScheduled = false
        kvoLock.unlock()
    }

    private func attachExposureObservers(to device: AVCaptureDevice) {
        invalidateExposureObservers()

        kvoLock.lock()
        let generation = kvoState.generation
        kvoLock.unlock()

        isoObservation = device.observe(\.iso, options: [.initial, .new]) { [weak self] dev, _ in
            self?.handleKVOUpdate(
                generation: generation,
                iso: dev.iso,
                durationSeconds: CMTimeGetSeconds(dev.exposureDuration),
                targetOffset: dev.exposureTargetOffset
            )
        }

        durationObservation = device.observe(\.exposureDuration, options: [.initial, .new]) { [weak self] dev, _ in
            self?.handleKVOUpdate(
                generation: generation,
                iso: dev.iso,
                durationSeconds: CMTimeGetSeconds(dev.exposureDuration),
                targetOffset: dev.exposureTargetOffset
            )
        }
    }

    private func handleKVOUpdate(
        generation: Int,
        iso: Float,
        durationSeconds: Double,
        targetOffset: Float
    ) {
        guard iso.isFinite, iso > 0, durationSeconds.isFinite, durationSeconds > 0 else { return }
        let safeOffset = targetOffset.isFinite ? targetOffset : 0.0

        let now = CACurrentMediaTime()
        var dispatchImmediate = false
        var scheduleDelay: Double?

        kvoLock.lock()
        guard generation == kvoState.generation else {
            kvoLock.unlock()
            return
        }
        kvoState.latestISO = iso
        kvoState.latestDurationSeconds = durationSeconds
        kvoState.latestTargetOffset = safeOffset

        let elapsed = now - kvoState.lastDispatchTime
        if kvoState.lastDispatchTime == 0 || elapsed >= 0.075 {
            kvoState.lastDispatchTime = now
            kvoState.flushScheduled = false
            dispatchImmediate = true
        } else if !kvoState.flushScheduled {
            kvoState.flushScheduled = true
            scheduleDelay = max(0.005, 0.075 - elapsed + 0.001)
        }
        kvoLock.unlock()

        if dispatchImmediate {
            dispatchLiveExposureToMainActor(
                generation: generation,
                iso: iso,
                durationSeconds: durationSeconds,
                targetOffset: safeOffset
            )
        } else if let delay = scheduleDelay {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self = self else { return }
                var flushed: (Float, Double, Float)?
                self.kvoLock.lock()
                if generation == self.kvoState.generation,
                   self.kvoState.flushScheduled,
                   let latestISO = self.kvoState.latestISO,
                   let latestDuration = self.kvoState.latestDurationSeconds,
                   let latestOffset = self.kvoState.latestTargetOffset {
                    self.kvoState.flushScheduled = false
                    self.kvoState.lastDispatchTime = CACurrentMediaTime()
                    flushed = (latestISO, latestDuration, latestOffset)
                } else {
                    self.kvoState.flushScheduled = false
                }
                self.kvoLock.unlock()

                if let (fISO, fDuration, fOffset) = flushed {
                    self.dispatchLiveExposureToMainActor(
                        generation: generation,
                        iso: fISO,
                        durationSeconds: fDuration,
                        targetOffset: fOffset
                    )
                }
            }
        }
    }

    private func currentKVOGeneration() -> Int {
        kvoLock.lock()
        defer { kvoLock.unlock() }
        return kvoState.generation
    }

    private func dispatchLiveExposureToMainActor(
        generation: Int,
        iso: Float,
        durationSeconds: Double,
        targetOffset: Float
    ) {
        Task { @MainActor [weak self] in
            guard let self = self, let state = self.state else { return }
            guard generation == self.currentKVOGeneration() else { return }

            state.liveISO = iso
            state.liveDurationSeconds = durationSeconds
            state.exposureTargetOffset = targetOffset
            if state.exposureMode == .auto {
                state.targetISO = ExposureModel.clampISO(iso, limits: state.exposureLimits)
                state.targetDurationSeconds = ExposureModel.clampDurationSeconds(
                    durationSeconds,
                    limits: state.exposureLimits
                )
            }
        }
    }

    // MARK: - Multi-Lens Switching

    public func switchLens(to option: LensOption, tapTimestamp: Double = CACurrentMediaTime()) {
        Task { @MainActor [weak self] in
            guard let self = self, let state = self.state else { return }
            state.pendingLens = option
            state.lensWarning = nil

            let isPhysicalSwap = option != state.selectedLens &&
                !(state.selectedLens == .wide && option == .sensorCrop) &&
                !(state.selectedLens == .sensorCrop && option == .wide)

            if isPhysicalSwap {
                withAnimation(.easeInOut(duration: 0.15)) {
                    state.isLensTransitioning = true
                }
            }
        }

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.applyLensSwitch(to: option, tapTimestamp: tapTimestamp)
        }
    }

    private func applyLensSwitch(to option: LensOption, tapTimestamp: Double) {
        guard isConfigured else { return }
        guard !isCaptureInFlight else {
            logger.info("Ignoring lens switch to \(option.displayName) while capture is in flight.")
            Task { @MainActor [weak self] in
                self?.state?.pendingLens = nil
                self?.state?.isLensTransitioning = false
            }
            return
        }

        // Case 1: Switching between 1x (wide) and 2x (sensor crop on wide)
        if (currentLens == .wide && option == .sensorCrop) ||
           (currentLens == .sensorCrop && option == .wide) {
            guard let device = currentDevice else { return }
            do {
                try device.lockForConfiguration()
                let targetZoom = option.zoomFactor
                let clampedZoom = min(max(targetZoom, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
                device.ramp(toVideoZoomFactor: clampedZoom, withRate: 16.0)
                device.unlockForConfiguration()
            } catch {
                logger.error("Failed to ramp zoom for sensor crop: \(error.localizedDescription)")
            }

            currentLens = option
            updatePhotoPipelineSnapshotOnSessionQueue()
            let tapToFirstFrameMs = (CACurrentMediaTime() - tapTimestamp) * 1000.0
            Task { @MainActor in
                self.state?.selectedLens = option
                self.state?.pendingLens = nil
                self.state?.lastSessionReconfigMs = 0.0
                self.state?.lastTapToFirstFrameMs = tapToFirstFrameMs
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
                self.state?.isLensTransitioning = false
            }
            return
        }

        currentSwapToken += 1
        let swapToken = currentSwapToken

        // Defensive fallback: prevent transition overlay from hanging if hardware stalls
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            if self?.state?.isLensTransitioning == true {
                withAnimation(.easeInOut(duration: 0.15)) {
                    self?.state?.isLensTransitioning = false
                    self?.state?.pendingLens = nil
                }
            }
        }

        let startReconfig = CACurrentMediaTime()
        session.beginConfiguration()

        // 1. Remove old device input
        if let oldInput = currentInput {
            session.removeInput(oldInput)
        }

        // 2. Attach new device input
        do {
            let newInput = try AVCaptureDeviceInput(device: targetDevice)
            if session.canAddInput(newInput) {
                invalidateExposureObservers()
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

        let kind = option.targetDeviceKind
        let verifiedEntry = verifiedMaxBayerByLens[kind]?[resolutionPreference]

        // 3. Apply verified format (or best 30fps subtype candidate at 1.0x zoom) in ONE atomic transaction
        if let verified = verifiedEntry,
           let verifiedFmt = resolveVerifiedFormat(on: targetDevice, cached: verified) {
            configureDeviceAndPhotoOutputInTransaction(
                device: targetDevice,
                format: verifiedFmt,
                targetMaxPhotoDimensions: verified.maxPhotoDimensions,
                zoomFactor: CGFloat(option.zoomFactor)
            )
        } else {
            let candidateFormat = candidateFormatsForSession(on: targetDevice).first
            let topDim = candidateFormat.flatMap {
                topCandidatePhotoDimension(for: $0, preference: resolutionPreference)
            } ?? topCandidatePhotoDimension(for: targetDevice.activeFormat, preference: resolutionPreference)
            configureDeviceAndPhotoOutputInTransaction(
                device: targetDevice,
                format: candidateFormat,
                targetMaxPhotoDimensions: topDim,
                zoomFactor: 1.0
            )
        }

        // EXACTLY ONE commitConfiguration() for the entire physical swap!
        session.commitConfiguration()
        let reconfigMs = (CACurrentMediaTime() - startReconfig) * 1000.0

        // 4. Pinned post-commit ordering:
        // (a) Post-commit Video HDR / GTM toggle + (b) unverified Bayer-first negotiation at 1.0 zoom & zoom apply
        let pipelineConfirmation: VideoPipelineConfirmation
        if let verified = verifiedEntry {
            pipelineConfirmation = applyVideoHDRAndToneMapping(
                to: targetDevice,
                enabled: isDiagnosticVideoHDRAndGTMEnabled
            )
            lastBayerDimensionProbeSummary = verified.probeSummary
        } else {
            (pipelineConfirmation, _) = runPostCommitHDRAndNegotiation(
                on: targetDevice,
                kind: kind,
                preference: resolutionPreference,
                hdrEnabled: isDiagnosticVideoHDRAndGTMEnabled,
                alwaysNegotiate: true
            )
            if abs(Double(option.zoomFactor) - 1.0) > 0.001 {
                do {
                    try targetDevice.lockForConfiguration()
                    let targetZoom = CGFloat(option.zoomFactor)
                    let clampedZoom = min(max(targetZoom, targetDevice.minAvailableVideoZoomFactor), targetDevice.maxAvailableVideoZoomFactor)
                    targetDevice.videoZoomFactor = clampedZoom
                    targetDevice.unlockForConfiguration()
                } catch {
                    logger.error("Failed to apply post-probe zoom factor on \(targetDevice.localizedName): \(error.localizedDescription)")
                }
            }
        }

        currentLens = option

        // (c) Arm strictly AFTER step (b) so 2x zoom and maxPhotoDimensions settle before revealing frames
        cameraFrameCounter.setPendingSwap(token: swapToken, tapTimestamp: tapTimestamp, option: option)

        // (d) Final postToggleBayerRAWAvailable & pipeline snapshot from final negotiated state
        let (finalPostToggleBayerRAW, hasVerifiedBayer) = effectiveBayerRAWAvailable(
            on: targetDevice,
            lens: option,
            preference: resolutionPreference
        )
        let warningMessage: String? = (hasVerifiedBayer || finalPostToggleBayerRAW) ? nil : "⚠️ No Bayer RAW"

        updatePhotoPipelineSnapshotOnSessionQueue()
        attachExposureObservers(to: targetDevice)

        let wasManual = isManualExposureActive
        if wasManual {
            flushGeneration += 1
            pendingFlushWorkItem?.cancel()
            pendingFlushWorkItem = nil
            exposureThrottleGate.reset()
            let carryTarget = ExposureTarget(
                iso: queuedTargetISO,
                durationSeconds: queuedTargetDurationSeconds
            )
            applyManualExposureToDevice(targetDevice, target: carryTarget, at: CACurrentMediaTime())
        } else if targetDevice.exposureMode != .continuousAutoExposure,
                  targetDevice.isExposureModeSupported(.continuousAutoExposure) {
            do {
                try targetDevice.lockForConfiguration()
                targetDevice.exposureMode = .continuousAutoExposure
                targetDevice.unlockForConfiguration()
            } catch {
                logger.error("Failed to restore continuousAutoExposure on lens swap: \(error.localizedDescription)")
            }
        }

        syncDeviceStateToMainActor(
            device: targetDevice,
            confirmation: pipelineConfirmation,
            postToggleBayerRAW: finalPostToggleBayerRAW,
            syncExposureTargetsAndLimits: true,
            syncReadbackWhenManual: false,
            lensWarning: .some(warningMessage),
            reconfigMs: reconfigMs
        )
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

                if let selected = self.candidateFormatsForSession(on: device).first {
                    let dims = selected.formatDescription.dimensions
                    let maxFPS = selected.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0.0
                    let supports30 = self.formatSupports30FPS(selected)
                    let bayerFormats = self.photoOutput.availableRawPhotoPixelFormatTypes.filter {
                        AVCapturePhotoOutput.isBayerRAWPixelFormat($0) &&
                        !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
                    }
                    report += "Selected Format: \(dims.width) x \(dims.height)\n"
                    report += "Max Frame Rate: \(maxFPS) fps\n"
                    report += "Supports 30fps: \(supports30)\n"
                    report += "Bayer RAW Available: \(!bayerFormats.isEmpty) (Formats: \(bayerFormats.count))\n"
                    report += "Max Photo Dimensions:\n"
                    for d in selected.supportedMaxPhotoDimensions {
                        report += "  - \(d.width) x \(d.height)\n"
                    }
                } else {
                    report += "Decision: Unsupported (No Bayer RAW format supporting 30fps found)\n"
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
            session.sessionPreset = .photo
            if session.canAddInput(input) {
                session.addInput(input)
                currentInput = input
            } else {
                logger.error("Cannot add wide device input to session.")
                session.commitConfiguration()
                return
            }

            if !session.outputs.contains(photoOutput) && session.canAddOutput(photoOutput) {
                session.addOutput(photoOutput)
            }
            photoOutput.isAppleProRAWEnabled = false

            let initialFormat = candidateFormatsForSession(on: wide).first
            let topDim = initialFormat.flatMap {
                topCandidatePhotoDimension(for: $0, preference: resolutionPreference)
            } ?? topCandidatePhotoDimension(for: wide.activeFormat, preference: resolutionPreference)
            configureDeviceAndPhotoOutputInTransaction(
                device: wide,
                format: initialFormat,
                targetMaxPhotoDimensions: topDim,
                zoomFactor: 1.0
            )

            // Attach video data output for frame rate counting
            videoDataOutput.alwaysDiscardsLateVideoFrames = true
            videoDataOutput.setSampleBufferDelegate(cameraFrameCounter, queue: videoDataQueue)
            if !session.outputs.contains(videoDataOutput) && session.canAddOutput(videoDataOutput) {
                session.addOutput(videoDataOutput)
            }

            if let photoConnection = photoOutput.connection(with: .video),
               photoConnection.isVideoRotationAngleSupported(90) {
                photoConnection.videoRotationAngle = 90
            }

            session.commitConfiguration()
        } catch {
            logger.error("Failed to setup initial wide input: \(error.localizedDescription)")
            let errText = "Error setting up wide input: \(error.localizedDescription)"
            Task { @MainActor in
                self.state?.debugTelemetry = errText
            }
            return
        }

        // Pinned post-commit ordering:
        // (a) Post-commit Video HDR / GTM toggle + 1/30s lock, then (b) Bayer-first negotiation at 1.0 zoom
        let (pipelineConfirmation, _) = runPostCommitHDRAndNegotiation(
            on: wide,
            kind: .wide,
            preference: resolutionPreference,
            hdrEnabled: isDiagnosticVideoHDRAndGTMEnabled,
            alwaysNegotiate: true
        )
        let (finalPostToggleBayerRAW, _) = effectiveBayerRAWAvailable(
            on: wide,
            lens: .wide,
            preference: resolutionPreference
        )

        // Build available lenses list
        var lenses: [LensOption] = []
        if ultraWideDevice != nil { lenses.append(.ultraWide) }
        lenses.append(.wide)
        lenses.append(.sensorCrop)
        if telephotoDevice != nil { lenses.append(.telephoto(factor: telephotoFactor)) }

        let initialLimits = makeExposureLimits(from: wide.activeFormat)
        if !isManualExposureActive {
            queuedTargetISO = ExposureModel.clampISO(wide.iso, limits: initialLimits)
            queuedTargetDurationSeconds = ExposureModel.clampDurationSeconds(
                CMTimeGetSeconds(wide.exposureDuration),
                limits: initialLimits
            )
        }

        attachExposureObservers(to: wide)

        let telemetry = buildTelemetryReport(
            device: wide,
            configuredMaxDimensions: photoOutput.maxPhotoDimensions
        )

        logger.info("\n\(telemetry)")

        syncDeviceStateToMainActor(
            device: wide,
            confirmation: pipelineConfirmation,
            postToggleBayerRAW: finalPostToggleBayerRAW,
            syncExposureTargetsAndLimits: true,
            syncReadbackWhenManual: true,
            availableLenses: lenses,
            debugTelemetry: telemetry
        )

        isConfigured = true
        updatePhotoPipelineSnapshotOnSessionQueue()

        if isManualExposureActive {
            let carryTarget = ExposureTarget(
                iso: queuedTargetISO,
                durationSeconds: queuedTargetDurationSeconds
            )
            applyManualExposureToDevice(wide, target: carryTarget, at: CACurrentMediaTime())
        }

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
                self.pendingCaptureAspectRatio = nil
                self.isCaptureInFlight = false
                self.inFlightDelegates.removeAll()
                self.verifiedMaxBayerByLens.removeAll()
                Task { @MainActor in
                    self.activeCaptureIDs.removeAll()
                    self.state?.isCapturingPhoto = false
                    self.state?.isShutterFlashVisible = false
                }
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
        configuredMaxDimensions: CMVideoDimensions
    ) -> String {
        let format = device.activeFormat
        let dims = format.formatDescription.dimensions
        let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0.0
        let rawFormats = photoOutput.availableRawPhotoPixelFormatTypes
        let bayerFormats = rawFormats.filter {
            AVCapturePhotoOutput.isBayerRAWPixelFormat($0) &&
            !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
        }

        var report = "=== RawCam Hardware Telemetry ===\n"
        report += "Device: \(device.localizedName) (\(device.deviceType.rawValue))\n"
        report += "Physical Aperture: ƒ/\(String(format: "%.1f", device.lensAperture))\n\n"

        report += "[Active Sensor Dimensions]\n"
        report += "Video: \(dims.width) x \(dims.height) (\(CapturePipeline.formatFourCC(CMFormatDescriptionGetMediaSubType(format.formatDescription))))\n"
        report += "Max Frame Rate: \(maxFPS) fps (Locked to 30 fps)\n"
        report += "Frame Duration Read-back: Min \(formatCMTime(device.activeVideoMinFrameDuration)), Max \(formatCMTime(device.activeVideoMaxFrameDuration))\n"
        report += "Configured Max Photo Dimensions: \(configuredMaxDimensions.width) x \(configuredMaxDimensions.height)\n"
        report += "Available RAW Formats (\(rawFormats.count)):\n"
        for fmt in rawFormats {
            let isBayer = bayerFormats.contains(fmt)
            report += "  - \(CapturePipeline.formatFourCC(fmt)) | True Bayer: \(isBayer)\n"
        }
        report += "Has Bayer RAW: \(!bayerFormats.isEmpty)\n"
        return report
    }

    private func formatCMTime(_ time: CMTime) -> String {
        if !time.isValid || time.isIndefinite {
            return "invalid"
        }
        if time.value == 1 {
            return "1/\(time.timescale)s"
        } else if time.timescale > 0 && time.value > 0 {
            let fps = Double(time.timescale) / Double(time.value)
            if abs(fps - round(fps)) < 0.01 {
                return "1/\(Int(round(fps)))s"
            }
            return "\(time.value)/\(time.timescale)s"
        }
        return "\(time.value)/\(time.timescale)s"
    }

    // MARK: - True Bayer RAW Capture Pipeline (Brief 005)

    public func setPhotoResolutionPreference(_ preference: PhotoResolutionPreference) {
        runOnMain { [weak self] in
            guard let self = self, let state = self.state else { return }
            state.resolutionPreference = preference
            if preference == .standard12MP {
                state.suggestedFallbackDimensions = nil
            }
        }

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.resolutionPreference = preference
            guard self.isConfigured, !self.isCaptureInFlight, let device = self.currentDevice else { return }
            self.reconcileMaxPhotoDimensionsForActiveLens(
                on: device,
                lens: self.currentLens,
                preference: preference
            )
        }
    }

    public func capturePhoto() {
        runOnMain { [weak self] in
            guard let self = self else { return }
            let aspectRatio = self.state?.selectedAspectRatio ?? .photo4x3
            self.handleCaptureAuthorizationAndDispatch(aspectRatio: aspectRatio)
        }
    }

    public func retryLastCaptureAt12MP() {
        runOnMain { [weak self] in
            guard let self = self else { return }
            self.state?.lastCaptureError = nil
            self.state?.suggestedFallbackDimensions = nil
            self.setPhotoResolutionPreference(.standard12MP)
            self.capturePhoto()
        }
    }

    @MainActor
    private func refreshPhotoAuthorizationState() {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        state?.photoAuthorizationStatusText = formatPhotoAuthStatus(status)
        state?.photoPermissionDenied = (status == .denied || status == .restricted)
    }

    @MainActor
    private func handleCaptureAuthorizationAndDispatch(aspectRatio: AspectRatio) {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        state?.photoAuthorizationStatusText = formatPhotoAuthStatus(status)

        switch status {
        case .authorized, .limited:
            state?.photoPermissionDenied = false
            sessionQueue.async { [weak self] in
                self?.performCaptureOnSessionQueue(aspectRatio: aspectRatio)
            }

        case .notDetermined:
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] newStatus in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.state?.photoAuthorizationStatusText = self.formatPhotoAuthStatus(newStatus)
                    switch newStatus {
                    case .authorized, .limited:
                        self.state?.photoPermissionDenied = false
                        self.sessionQueue.async { [weak self] in
                            guard let self = self else { return }
                            if self.isConfigured && self.session.isRunning {
                                self.performCaptureOnSessionQueue(aspectRatio: aspectRatio)
                            } else {
                                // Photos permission alert temporarily deactivated scenePhase; start() will fire capture.
                                self.pendingCaptureAspectRatio = aspectRatio
                            }
                        }
                    case .denied, .restricted:
                        self.state?.photoPermissionDenied = true
                        self.state?.lastCaptureError = "Photos add-only permission denied. Enable Add Photos Only in Settings."
                    case .notDetermined:
                        break
                    @unknown default:
                        self.state?.photoPermissionDenied = true
                        self.state?.lastCaptureError = "Photos permission unavailable."
                    }
                }
            }

        case .denied, .restricted:
            state?.photoPermissionDenied = true
            state?.lastCaptureError = "Photos add-only permission denied. Enable Add Photos Only in Settings."

        @unknown default:
            state?.photoPermissionDenied = true
            state?.lastCaptureError = "Photos permission unavailable."
        }
    }

    private func formatPhotoAuthStatus(_ status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized:
            return "Authorized"
        case .limited:
            return "Limited"
        case .denied:
            return "Denied"
        case .restricted:
            return "Restricted"
        case .notDetermined:
            return "Not Determined"
        @unknown default:
            return "Unknown"
        }
    }

    // MARK: - Bayer-First Format & Dimension Negotiation (Session Queue)

    private func formatSupports30FPS(_ format: AVCaptureDevice.Format) -> Bool {
        format.videoSupportedFrameRateRanges.contains {
            $0.minFrameRate <= 30.01 && $0.maxFrameRate >= 29.99
        }
    }

    private func mediaSubTypePriority(_ subType: FourCharCode) -> Int {
        switch subType {
        case 0x34323066: // '420f'
            return 0
        case 0x34323076: // '420v'
            return 1
        default:
            let firstByte = UInt8((subType >> 24) & 0xff)
            return firstByte == 0x78 ? 3 : 2 // 'x...' (10-bit e.g. 'x420') ranked last
        }
    }

    private func candidateFormatsForSession(
        on device: AVCaptureDevice,
        targetDimensions: PixelDimensions? = nil
    ) -> [AVCaptureDevice.Format] {
        let eligible = device.formats.filter { format in
            CMFormatDescriptionGetMediaType(format.formatDescription) == kCMMediaType_Video &&
            formatSupports30FPS(format)
        }

        return eligible.sorted { lhs, rhs in
            if let target = targetDimensions {
                let lDims = lhs.formatDescription.dimensions
                let rDims = rhs.formatDescription.dimensions
                let lMatch = Int(lDims.width) == target.width && Int(lDims.height) == target.height
                let rMatch = Int(rDims.width) == target.width && Int(rDims.height) == target.height
                if lMatch != rMatch {
                    return lMatch
                }
            }

            let lPriority = mediaSubTypePriority(CMFormatDescriptionGetMediaSubType(lhs.formatDescription))
            let rPriority = mediaSubTypePriority(CMFormatDescriptionGetMediaSubType(rhs.formatDescription))
            if lPriority != rPriority {
                return lPriority < rPriority
            }

            let lMaxPhoto = lhs.supportedMaxPhotoDimensions.map { Int($0.width) * Int($0.height) }.max() ?? 0
            let rMaxPhoto = rhs.supportedMaxPhotoDimensions.map { Int($0.width) * Int($0.height) }.max() ?? 0
            if lMaxPhoto != rMaxPhoto {
                return lMaxPhoto > rMaxPhoto
            }

            let lMaxFPS = lhs.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0.0
            let rMaxFPS = rhs.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0.0
            if abs(lMaxFPS - rMaxFPS) > 0.1 {
                return lMaxFPS < rMaxFPS
            }

            let lDims = lhs.formatDescription.dimensions
            let rDims = rhs.formatDescription.dimensions
            return (Int(lDims.width) * Int(lDims.height)) > (Int(rDims.width) * Int(rDims.height))
        }
    }

    private func topCandidatePhotoDimension(
        for format: AVCaptureDevice.Format,
        preference: PhotoResolutionPreference
    ) -> PixelDimensions? {
        let supported = format.supportedMaxPhotoDimensions.map {
            PixelDimensions(width: Int($0.width), height: Int($0.height))
        }
        return CapturePipeline.candidatePhotoDimensionsDescending(
            supported: supported,
            preference: preference
        ).first
    }

    private func resolveVerifiedFormat(
        on device: AVCaptureDevice,
        cached: VerifiedBayerConfig
    ) -> AVCaptureDevice.Format? {
        if cached.formatIndex >= 0 && cached.formatIndex < device.formats.count {
            let fmt = device.formats[cached.formatIndex]
            let sub = CMFormatDescriptionGetMediaSubType(fmt.formatDescription)
            let dims = fmt.formatDescription.dimensions
            if sub == cached.formatMediaSubType &&
               Int(dims.width) == cached.formatDimensions.width &&
               Int(dims.height) == cached.formatDimensions.height {
                return fmt
            }
        }
        let matching = candidateFormatsForSession(on: device, targetDimensions: cached.formatDimensions)
        return matching.first {
            CMFormatDescriptionGetMediaSubType($0.formatDescription) == cached.formatMediaSubType
        } ?? matching.first
    }

    private func configureDeviceAndPhotoOutputInTransaction(
        device: AVCaptureDevice,
        format: AVCaptureDevice.Format?,
        targetMaxPhotoDimensions: PixelDimensions?,
        zoomFactor: CGFloat
    ) {
        do {
            try device.lockForConfiguration()
            if let format = format {
                device.activeFormat = format
            }
            apply30FPSLockIfSupported(on: device)
            let clampedZoom = min(max(zoomFactor, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            device.videoZoomFactor = clampedZoom
            device.unlockForConfiguration()
        } catch {
            logger.error("Failed to configure device format/zoom in transaction: \(error.localizedDescription)")
        }

        photoOutput.isAppleProRAWEnabled = false
        let activeFmt = device.activeFormat
        if let target = targetMaxPhotoDimensions,
           let cmDim = activeFmt.supportedMaxPhotoDimensions.first(where: {
               Int($0.width) == target.width && Int($0.height) == target.height
           }) {
            photoOutput.maxPhotoDimensions = cmDim
        } else if let top = topCandidatePhotoDimension(for: activeFmt, preference: resolutionPreference),
                  let cmDim = activeFmt.supportedMaxPhotoDimensions.first(where: {
                      Int($0.width) == top.width && Int($0.height) == top.height
                  }) {
            photoOutput.maxPhotoDimensions = cmDim
        }

        if let photoConnection = photoOutput.connection(with: .video),
           photoConnection.isVideoRotationAngleSupported(90) {
            photoConnection.videoRotationAngle = 90
        }
    }

    private func checkCurrentBayerDNGSupport() -> (
        decision: BayerFormatDecision,
        rawFormats: [UInt32],
        fileTypes: [AVFileType],
        dngSupported: [UInt32]
    ) {
        if photoOutput.isAppleProRAWEnabled {
            photoOutput.isAppleProRAWEnabled = false
        }
        let rawFormats = photoOutput.availableRawPhotoPixelFormatTypes
        let bayerFormats = rawFormats.filter {
            AVCapturePhotoOutput.isBayerRAWPixelFormat($0) &&
            !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
        }
        let fileTypes = photoOutput.availableRawPhotoFileTypes
        let dngSupported: [UInt32] = fileTypes.contains(.dng)
            ? photoOutput.supportedRawPhotoPixelFormatTypes(for: .dng)
            : []
        let decision = CapturePipeline.selectBayerRawPixelFormat(
            bayerFormats: bayerFormats,
            dngSupportedFormats: dngSupported
        )
        return (decision, rawFormats, fileTypes, dngSupported)
    }

    @discardableResult
    private func negotiateAndApplyBayerMaxPhotoDimensions(
        for device: AVCaptureDevice,
        kind: DeviceKind,
        preference: PhotoResolutionPreference
    ) -> (succeeded: Bool, didChangeFormat: Bool) {
        let initialActiveFormat = device.activeFormat
        var probeTrace: [String] = []
        var didChangeFormat = false

        func probeFormat(
            _ format: AVCaptureDevice.Format,
            label: String,
            switchFormat: Bool
        ) -> VerifiedBayerConfig? {
            let fmtSubType = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            let fmtSubTypeStr = CapturePipeline.formatFourCC(fmtSubType)
            let fmtDims = format.formatDescription.dimensions
            let fmtPixelDims = PixelDimensions(width: Int(fmtDims.width), height: Int(fmtDims.height))
            let supported = format.supportedMaxPhotoDimensions.map {
                PixelDimensions(width: Int($0.width), height: Int($0.height))
            }
            let candidates = CapturePipeline.candidatePhotoDimensionsDescending(
                supported: supported,
                preference: preference
            )
            guard !candidates.isEmpty else {
                probeTrace.append("\(label)[\(fmtSubTypeStr) \(fmtPixelDims.width)x\(fmtPixelDims.height)]: no candidates")
                return nil
            }

            var needsFormatAssign = switchFormat && (device.activeFormat !== format)
            for candidate in candidates {
                let currentOut = PixelDimensions(
                    width: Int(photoOutput.maxPhotoDimensions.width),
                    height: Int(photoOutput.maxPhotoDimensions.height)
                )
                if needsFormatAssign || currentOut != candidate || photoOutput.isAppleProRAWEnabled {
                    session.beginConfiguration()
                    configureDeviceAndPhotoOutputInTransaction(
                        device: device,
                        format: needsFormatAssign ? format : nil,
                        targetMaxPhotoDimensions: candidate,
                        zoomFactor: 1.0
                    )
                    session.commitConfiguration()
                    if needsFormatAssign {
                        didChangeFormat = true
                        _ = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)
                        needsFormatAssign = false
                    }
                }

                let check = checkCurrentBayerDNGSupport()
                switch check.decision {
                case .selected(_, let fourCC):
                    probeTrace.append("\(label)[\(fmtSubTypeStr) \(fmtPixelDims.width)x\(fmtPixelDims.height)]@\(candidate.width)x\(candidate.height)->OK(\(fourCC))")
                    let summary = probeTrace.joined(separator: " ; ")
                    let fmtIndex = device.formats.firstIndex(where: { $0 === format }) ?? 0
                    return VerifiedBayerConfig(
                        formatIndex: fmtIndex,
                        formatMediaSubType: fmtSubType,
                        formatDimensions: fmtPixelDims,
                        maxPhotoDimensions: candidate,
                        bayerFourCC: fourCC,
                        probeSummary: summary
                    )
                case .unsupported:
                    let rawSummary = check.rawFormats.map { CapturePipeline.formatFourCC($0) }.joined(separator: ",")
                    probeTrace.append("\(label)[\(fmtSubTypeStr) \(fmtPixelDims.width)x\(fmtPixelDims.height)]@\(candidate.width)x\(candidate.height)->NO_BAYER(raw=[\(rawSummary)])")
                }
            }
            return nil
        }

        // Tier 1: Probe candidatePhotoDimensionsDescending on currently active format
        if let verified = probeFormat(device.activeFormat, label: "init", switchFormat: false) {
            verifiedMaxBayerByLens[kind, default: [:]][preference] = verified
            lastBayerDimensionProbeSummary = verified.probeSummary
            return (true, device.activeFormat !== initialActiveFormat || didChangeFormat)
        }

        // Tier 2: Probe alternative 30fps-capable formats
        let orderedFormats = candidateFormatsForSession(on: device)
        for altFormat in orderedFormats where altFormat !== initialActiveFormat {
            if let verified = probeFormat(altFormat, label: "alt", switchFormat: true) {
                verifiedMaxBayerByLens[kind, default: [:]][preference] = verified
                lastBayerDimensionProbeSummary = verified.probeSummary
                return (true, device.activeFormat !== initialActiveFormat || didChangeFormat)
            }
        }

        // Tier 3: Fall back to sessionPreset = .photo with 1/30s frame-duration lock
        session.beginConfiguration()
        session.sessionPreset = .photo
        photoOutput.isAppleProRAWEnabled = false
        if let photoConnection = photoOutput.connection(with: .video),
           photoConnection.isVideoRotationAngleSupported(90) {
            photoConnection.videoRotationAngle = 90
        }
        session.commitConfiguration()

        do {
            try device.lockForConfiguration()
            apply30FPSLockIfSupported(on: device)
            device.videoZoomFactor = 1.0
            device.unlockForConfiguration()
        } catch {
            logger.error("Failed to lock 30fps after .photo preset fallback: \(error.localizedDescription)")
        }

        didChangeFormat = didChangeFormat || (device.activeFormat !== initialActiveFormat)
        _ = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)

        if let verified = probeFormat(device.activeFormat, label: "preset(.photo)", switchFormat: false) {
            verifiedMaxBayerByLens[kind, default: [:]][preference] = verified
            lastBayerDimensionProbeSummary = verified.probeSummary
            return (true, device.activeFormat !== initialActiveFormat || didChangeFormat)
        }

        lastBayerDimensionProbeSummary = probeTrace.joined(separator: " ; ")
        logger.warning("Bayer RAW probe exhausted all candidates for \(kind.rawValue): \(self.lastBayerDimensionProbeSummary)")
        return (false, device.activeFormat !== initialActiveFormat || didChangeFormat)
    }

    private func reconcileMaxPhotoDimensionsForActiveLens(
        on device: AVCaptureDevice,
        lens: LensOption,
        preference: PhotoResolutionPreference
    ) {
        let kind = lens.targetDeviceKind
        let currentOutDims = PixelDimensions(
            width: Int(photoOutput.maxPhotoDimensions.width),
            height: Int(photoOutput.maxPhotoDimensions.height)
        )
        let activeFmt = device.activeFormat
        let activeSubType = CMFormatDescriptionGetMediaSubType(activeFmt.formatDescription)
        let activeFmtDims = PixelDimensions(
            width: Int(activeFmt.formatDescription.dimensions.width),
            height: Int(activeFmt.formatDescription.dimensions.height)
        )

        if let cached = verifiedMaxBayerByLens[kind]?[preference] {
            if currentOutDims == cached.maxPhotoDimensions &&
               activeSubType == cached.formatMediaSubType &&
               activeFmtDims == cached.formatDimensions {
                if Double(device.videoZoomFactor) <= 1.001 && !device.isRampingVideoZoom {
                    let check = checkCurrentBayerDNGSupport()
                    if case .selected = check.decision {
                        lastBayerDimensionProbeSummary = cached.probeSummary
                        updatePhotoPipelineSnapshotOnSessionQueue()
                        return
                    }
                } else {
                    lastBayerDimensionProbeSummary = cached.probeSummary
                    updatePhotoPipelineSnapshotOnSessionQueue()
                    return
                }
            }

            if let verifiedFmt = resolveVerifiedFormat(on: device, cached: cached) {
                let formatChanging = (verifiedFmt !== activeFmt)
                session.beginConfiguration()
                configureDeviceAndPhotoOutputInTransaction(
                    device: device,
                    format: formatChanging ? verifiedFmt : nil,
                    targetMaxPhotoDimensions: cached.maxPhotoDimensions,
                    zoomFactor: CGFloat(lens.zoomFactor)
                )
                session.commitConfiguration()

                if formatChanging {
                    _ = finishReconciledFormatChange(on: device)
                }
                lastBayerDimensionProbeSummary = cached.probeSummary
                updatePhotoPipelineSnapshotOnSessionQueue()
                return
            }
        }

        // Uncached for (kind, preference): check at 1.0x zoom; skip reconfig if top candidate already active & Bayer passes
        let needsZoomReset = device.isRampingVideoZoom || abs(Double(device.videoZoomFactor) - 1.0) > 0.001
        let needsZoomRestore = abs(Double(lens.zoomFactor) - 1.0) > 0.001
        if needsZoomReset {
            do {
                try resetZoomTo1x(on: device)
            } catch {
                logger.error("Failed to reset zoom during resolution reconcile: \(error.localizedDescription)")
            }
        }

        if let topCandidate = topCandidatePhotoDimension(for: activeFmt, preference: preference),
           currentOutDims == topCandidate {
            let check = checkCurrentBayerDNGSupport()
            if case .selected(_, let fourCC) = check.decision {
                let fmtIndex = device.formats.firstIndex(where: { $0 === activeFmt }) ?? 0
                let summary = "reconcile[\(CapturePipeline.formatFourCC(activeSubType)) \(activeFmtDims.width)x\(activeFmtDims.height)]@\(topCandidate.width)x\(topCandidate.height)->OK(\(fourCC))"
                verifiedMaxBayerByLens[kind, default: [:]][preference] = VerifiedBayerConfig(
                    formatIndex: fmtIndex,
                    formatMediaSubType: activeSubType,
                    formatDimensions: activeFmtDims,
                    maxPhotoDimensions: topCandidate,
                    bayerFourCC: fourCC,
                    probeSummary: summary
                )
                lastBayerDimensionProbeSummary = summary
                if needsZoomRestore {
                    restoreZoomIfNeeded(targetZoom: CGFloat(lens.zoomFactor), on: device, expectedLens: lens)
                }
                updatePhotoPipelineSnapshotOnSessionQueue()
                return
            }
        }

        let negotiated = negotiateAndApplyBayerMaxPhotoDimensions(
            for: device,
            kind: kind,
            preference: preference
        )
        if negotiated.didChangeFormat {
            _ = finishReconciledFormatChange(on: device)
        }

        if needsZoomRestore {
            restoreZoomIfNeeded(targetZoom: CGFloat(lens.zoomFactor), on: device, expectedLens: lens)
        }

        let (postToggleBayer, _) = effectiveBayerRAWAvailable(on: device, lens: lens, preference: preference)
        Task { @MainActor [weak self] in
            self?.state?.postToggleBayerRAWAvailable = postToggleBayer
        }
        updatePhotoPipelineSnapshotOnSessionQueue()
    }

    private func finishReconciledFormatChange(on device: AVCaptureDevice) -> VideoPipelineConfirmation {
        let confirmation = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)
        let newLimits = makeExposureLimits(from: device.activeFormat)
        if isManualExposureActive {
            let carryTarget = ExposureTarget(iso: queuedTargetISO, durationSeconds: queuedTargetDurationSeconds)
            applyManualExposureToDevice(device, target: carryTarget, at: CACurrentMediaTime())
        }
        Task { @MainActor [weak self] in
            guard let state = self?.state else { return }
            state.exposureLimits = newLimits
            state.isVideoHDREnabled = confirmation.isVideoHDREnabled
            state.isGlobalToneMappingEnabled = confirmation.isGlobalToneMappingEnabled
            state.lastReadbackMinDuration = confirmation.minDurationString
            state.lastReadbackMaxDuration = confirmation.maxDurationString
        }
        return confirmation
    }

    private func formatPipelineDiagnostics(
        rawFormats: [UInt32],
        fileTypes: [AVFileType],
        dngSupported: [UInt32],
        device: AVCaptureDevice?
    ) -> (
        rawFormatsDebug: String,
        rawFileTypesDebug: String,
        dngSupportedDebug: String,
        supportedMaxDimsDebug: String
    ) {
        let rawFormatsDebug = "[\(rawFormats.map { CapturePipeline.formatFourCC($0) }.joined(separator: ", "))]"
        let rawFileTypesDebug = "[\(fileTypes.map(\.rawValue).joined(separator: ", "))]"
        let dngSupportedDebug = "[\(dngSupported.map { CapturePipeline.formatFourCC($0) }.joined(separator: ", "))]"
        let supportedMaxDims = (device?.activeFormat.supportedMaxPhotoDimensions ?? []).map {
            "\($0.width)x\($0.height)"
        }
        let supportedMaxDimsDebug = "[\(supportedMaxDims.joined(separator: ", "))]"
        return (rawFormatsDebug, rawFileTypesDebug, dngSupportedDebug, supportedMaxDimsDebug)
    }

    private func updatePhotoPipelineSnapshotOnSessionQueue() {
        let check = checkCurrentBayerDNGSupport()
        let proRAWEnabled = photoOutput.isAppleProRAWEnabled
        let formatDecision = check.decision

        let currentZoom = Double(currentDevice?.videoZoomFactor ?? 1.0)
        let verifiedWide = verifiedMaxBayerByLens[.wide]?[resolutionPreference] ?? verifiedMaxBayerByLens[.wide]?.values.first

        let bayerDesc: String
        switch formatDecision {
        case .selected(_, let fourCC):
            bayerDesc = fourCC
        case .unsupported(let reason):
            if currentLens == .sensorCrop && currentZoom > 1.001 && check.rawFormats.isEmpty,
               let verifiedWide = verifiedWide {
                bayerDesc = "\(verifiedWide.bayerFourCC) [at 1.0x capture reset]"
            } else {
                bayerDesc = "Unsupported (\(reason))"
            }
        }

        let maxDims = photoOutput.maxPhotoDimensions
        let dimsString = "\(maxDims.width)x\(maxDims.height)"
        let conn = photoOutput.connection(with: .video)
        let angle = Double(conn?.videoRotationAngle ?? 0.0)
        let scale = Double(conn?.videoScaleAndCropFactor ?? 1.0)

        let diag = formatPipelineDiagnostics(
            rawFormats: check.rawFormats,
            fileTypes: check.fileTypes,
            dngSupported: check.dngSupported,
            device: currentDevice
        )
        let probeSummary = lastBayerDimensionProbeSummary

        Task { @MainActor [weak self] in
            guard let state = self?.state else { return }
            state.isAppleProRAWEnabled = proRAWEnabled
            state.activeBayerFormatDescription = bayerDesc
            state.configuredPhotoMaxDimensions = dimsString
            state.availableRawFormatsDebug = diag.rawFormatsDebug
            state.availableRawFileTypesDebug = diag.rawFileTypesDebug
            state.dngSupportedFormatsDebug = diag.dngSupportedDebug
            state.supportedMaxPhotoDimsDebug = diag.supportedMaxDimsDebug
            state.bayerDimensionProbeSummary = probeSummary
            state.photoConnectionRotationAngle = angle
            state.photoConnectionScaleFactor = scale
        }
    }

    private func performCaptureOnSessionQueue(aspectRatio: AspectRatio) {
        guard !isCaptureInFlight else {
            logger.info("Ignoring duplicate capturePhoto() while capture is already in flight.")
            return
        }

        guard isConfigured, session.isRunning else {
            surfacePreCaptureError("Capture session is not running.")
            return
        }

        guard let device = currentDevice,
              let initialConnection = photoOutput.connection(with: .video),
              initialConnection.isActive,
              initialConnection.isEnabled else {
            surfacePreCaptureError("Photo output connection is inactive.")
            return
        }

        if photoOutput.isAppleProRAWEnabled {
            photoOutput.isAppleProRAWEnabled = false
        }
        guard !photoOutput.isAppleProRAWEnabled else {
            surfacePreCaptureError("Apple ProRAW must remain disabled for Bayer RAW capture.")
            return
        }

        if initialConnection.isVideoRotationAngleSupported(90) &&
           abs(Double(initialConnection.videoRotationAngle) - 90.0) > 0.5 {
            initialConnection.videoRotationAngle = 90
        }

        let savedZoom = device.videoZoomFactor
        let isRamping = device.isRampingVideoZoom
        let capturedLens = currentLens
        let logicalZoom = Double(capturedLens.zoomFactor)
        let targetRestoreZoom = CGFloat(capturedLens.zoomFactor)
        let needsPreCaptureZoomReset = isRamping || abs(Double(savedZoom) - 1.0) > 0.001
        let needsPostCaptureZoomRestore = abs(Double(targetRestoreZoom) - 1.0) > 0.001

        // Reset videoZoomFactor = 1.0 BEFORE verifying videoScaleAndCropFactor and selectBayerRawPixelFormat
        if needsPreCaptureZoomReset {
            do {
                try resetZoomTo1x(on: device)
            } catch {
                surfacePreCaptureError("Failed to reset 2x zoom before Bayer RAW capture: \(error.localizedDescription)")
                return
            }
        }

        let abortWithZoomRestore: (String) -> Void = { [weak self] message in
            guard let self = self else { return }
            let restoreTarget: (CGFloat, AVCaptureDevice, LensOption)? = needsPostCaptureZoomRestore
                ? (targetRestoreZoom, device, capturedLens)
                : nil
            self.surfacePreCaptureError(message, restoreZoom: restoreTarget)
        }

        guard !device.isRampingVideoZoom, abs(Double(device.videoZoomFactor) - 1.0) < 0.001 else {
            abortWithZoomRestore("Device videoZoomFactor must be 1.0 for Bayer RAW capture.")
            return
        }

        // Reconcile photoOutput.maxPhotoDimensions at 1.0x zoom if out of sync with resolutionPreference or Bayer unavailable
        reconcileMaxPhotoDimensionsForActiveLens(
            on: device,
            lens: capturedLens,
            preference: resolutionPreference
        )
        // Reconcile helper may restore 2x zoom when finished if lens == .sensorCrop; ensure zoom == 1.0 for capture
        if device.isRampingVideoZoom || abs(Double(device.videoZoomFactor) - 1.0) > 0.001 {
            do {
                try resetZoomTo1x(on: device)
            } catch {
                abortWithZoomRestore("Failed to enforce 1.0x zoom after dimension reconcile: \(error.localizedDescription)")
                return
            }
        }

        guard let photoConnection = photoOutput.connection(with: .video),
              photoConnection.isActive,
              photoConnection.isEnabled else {
            abortWithZoomRestore("Photo output connection is inactive.")
            return
        }

        if photoConnection.isVideoRotationAngleSupported(90) &&
           abs(Double(photoConnection.videoRotationAngle) - 90.0) > 0.5 {
            photoConnection.videoRotationAngle = 90
        }

        let scaleAndCrop = Double(photoConnection.videoScaleAndCropFactor)
        guard abs(scaleAndCrop - 1.0) < 0.001 else {
            abortWithZoomRestore("Cannot capture Bayer RAW with videoScaleAndCropFactor=\(scaleAndCrop).")
            return
        }

        let check = checkCurrentBayerDNGSupport()
        guard case .selected(let bayerPixelFormat, let fourCC) = check.decision else {
            if case .unsupported(let reason) = check.decision {
                logger.error("Bayer RAW unsupported: \(reason)")
            }
            abortWithZoomRestore("Bayer RAW unsupported on active lens/format")
            return
        }

        let supportedCM = device.activeFormat.supportedMaxPhotoDimensions
        let supportedPixels = supportedCM.map { PixelDimensions(width: Int($0.width), height: Int($0.height)) }
        let outputMax = photoOutput.maxPhotoDimensions
        let boundedPixels = supportedPixels.filter {
            $0.width <= Int(outputMax.width) && $0.height <= Int(outputMax.height)
        }
        let selectionPool = boundedPixels.isEmpty ? supportedPixels : boundedPixels

        guard let targetDims = CapturePipeline.candidatePhotoDimensionsDescending(
            supported: selectionPool,
            preference: resolutionPreference
        ).first else {
            abortWithZoomRestore("No supported photo dimensions available on active format.")
            return
        }
        let targetCM = supportedCM.first {
            Int($0.width) == targetDims.width && Int($0.height) == targetDims.height
        } ?? CMVideoDimensions(
            width: Int32(min(targetDims.width, Int(outputMax.width))),
            height: Int32(min(targetDims.height, Int(outputMax.height)))
        )

        let settings = AVCapturePhotoSettings(
            rawPixelFormatType: bayerPixelFormat,
            rawFileType: .dng,
            processedFormat: nil,
            processedFileType: nil
        )
        settings.photoQualityPrioritization = .speed
        settings.flashMode = .off
        settings.isAutoRedEyeReductionEnabled = false
        settings.maxPhotoDimensions = targetCM
        if settings.availableRawEmbeddedThumbnailPhotoCodecTypes.contains(.jpeg) {
            settings.rawEmbeddedThumbnailPhotoFormat = [AVVideoCodecKey: AVVideoCodecType.jpeg]
        }

        guard !device.isRampingVideoZoom, abs(Double(device.videoZoomFactor) - 1.0) < 0.001 else {
            abortWithZoomRestore("Device videoZoomFactor must be 1.0 for Bayer RAW capture.")
            return
        }

        let currentISO = device.iso
        let currentExposureSeconds = CMTimeGetSeconds(device.exposureDuration)
        let currentApertureValue = device.lensAperture
        let captureID = settings.uniqueID
        let lensName = capturedLens.displayName
        let isProRAW = photoOutput.isAppleProRAWEnabled

        let delegate = RawPhotoCaptureDelegate(
            uniqueID: captureID,
            lensName: lensName,
            aspectRatio: aspectRatio,
            logicalZoomFactor: logicalZoom,
            pixelFormatFourCC: fourCC,
            isAppleProRAWEnabled: isProRAW,
            requestedDimensions: targetDims,
            supportedDimensions: selectionPool,
            iso: currentISO,
            exposureDurationSeconds: currentExposureSeconds,
            aperture: currentApertureValue,
            captureProcessingQueue: captureProcessingQueue,
            onWillCapture: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let state = self?.state else { return }
                    state.isShutterFlashVisible = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
                        self?.state?.isShutterFlashVisible = false
                    }
                }
            },
            onHardwareCaptureFinished: { [weak self] finishedID, _, _ in
                self?.sessionQueue.async { [weak self] in
                    guard let self = self else { return }
                    self.inFlightDelegates.removeValue(forKey: finishedID)
                    self.isCaptureInFlight = false
                    if needsPostCaptureZoomRestore {
                        self.restoreZoomIfNeeded(targetZoom: targetRestoreZoom, on: device, expectedLens: capturedLens)
                    }
                    self.updatePhotoPipelineSnapshotOnSessionQueue()
                }
            },
            onCaptureCompleted: { [weak self] completedID, record, diagnostics, fallback, isDenied in
                Task { @MainActor [weak self] in
                    guard let self = self, let state = self.state else { return }
                    self.activeCaptureIDs.remove(completedID)
                    state.isCapturingPhoto = !self.activeCaptureIDs.isEmpty
                    state.lastCaptureRecord = record
                    state.captureDiagnosticsLog = diagnostics
                    state.suggestedFallbackDimensions = fallback
                    if isDenied {
                        state.photoPermissionDenied = true
                    }
                    if record.savedToPhotos {
                        state.lastCaptureSummary = CapturePipeline.formatCaptureSummary(record)
                        state.captureToastSequence += 1
                        state.lastCaptureError = nil
                    } else {
                        state.lastCaptureError = record.errorMessage ?? "Bayer RAW capture failed."
                    }
                    self.refreshPhotoAuthorizationState()
                }
            }
        )

        isCaptureInFlight = true
        inFlightDelegates[captureID] = delegate
        updatePhotoPipelineSnapshotOnSessionQueue()

        Task { @MainActor [weak self] in
            guard let self = self, let state = self.state else { return }
            self.activeCaptureIDs.insert(captureID)
            state.isCapturingPhoto = true
            state.lastCaptureError = nil
            state.suggestedFallbackDimensions = nil
        }

        photoOutput.capturePhoto(with: settings, delegate: delegate)
    }

    private func restoreZoomIfNeeded(
        targetZoom: CGFloat,
        on capturedDevice: AVCaptureDevice,
        expectedLens: LensOption
    ) {
        guard abs(Double(targetZoom) - 1.0) > 0.001,
              let active = currentDevice,
              active === capturedDevice,
              currentLens == expectedLens else {
            return
        }
        do {
            try active.lockForConfiguration()
            let clamped = min(max(targetZoom, active.minAvailableVideoZoomFactor), active.maxAvailableVideoZoomFactor)
            active.videoZoomFactor = clamped
            active.unlockForConfiguration()
        } catch {
            logger.error("Failed to restore zoom factor after capture: \(error.localizedDescription)")
        }
    }

    private func surfacePreCaptureError(
        _ message: String,
        restoreZoom: (targetZoom: CGFloat, device: AVCaptureDevice, expectedLens: LensOption)? = nil
    ) {
        logger.error("\(message)")

        let rawFormats = photoOutput.availableRawPhotoPixelFormatTypes
        let fileTypes = photoOutput.availableRawPhotoFileTypes
        let dngSupported: [UInt32] = fileTypes.contains(.dng)
            ? photoOutput.supportedRawPhotoPixelFormatTypes(for: .dng)
            : []
        let diag = formatPipelineDiagnostics(
            rawFormats: rawFormats,
            fileTypes: fileTypes,
            dngSupported: dngSupported,
            device: currentDevice
        )
        let activeSubTypeStr = currentDevice.map {
            CapturePipeline.formatFourCC(CMFormatDescriptionGetMediaSubType($0.activeFormat.formatDescription))
        } ?? "<none>"
        let outMax = photoOutput.maxPhotoDimensions
        let zoomStr = String(format: "%.2f", Double(currentDevice?.videoZoomFactor ?? 1.0))

        let diagLines = [
            "Pre-capture check failed: \(message)",
            "Lens: \(currentLens.displayName) | videoZoomFactor: \(zoomStr)",
            "activeFormat.mediaSubType: \(activeSubTypeStr)",
            "activeFormat.supportedMaxPhotoDimensions: \(diag.supportedMaxDimsDebug)",
            "photoOutput.maxPhotoDimensions: \(outMax.width)x\(outMax.height)",
            "isAppleProRAWEnabled: \(photoOutput.isAppleProRAWEnabled)",
            "availableRawPhotoPixelFormatTypes: \(diag.rawFormatsDebug)",
            "availableRawPhotoFileTypes: \(diag.rawFileTypesDebug)",
            "supportedRawPhotoPixelFormatTypes(for: .dng): \(diag.dngSupportedDebug)",
            "bayerDimensionProbeSummary: \(lastBayerDimensionProbeSummary.isEmpty ? "<none>" : lastBayerDimensionProbeSummary)"
        ].joined(separator: "\n")

        if let restore = restoreZoom {
            restoreZoomIfNeeded(
                targetZoom: restore.targetZoom,
                on: restore.device,
                expectedLens: restore.expectedLens
            )
        }

        updatePhotoPipelineSnapshotOnSessionQueue()

        Task { @MainActor [weak self] in
            guard let self = self, let state = self.state else { return }
            state.isCapturingPhoto = !self.activeCaptureIDs.isEmpty
            state.lastCaptureError = message
            state.captureDiagnosticsLog = diagLines
        }
    }
}
#endif
