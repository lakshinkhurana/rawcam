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
    public var lastPostCommitHDRMs: Double = 0.0
    public var lastBayerNegotiationMs: Double = 0.0
    public var lastTotalSwapMs: Double = 0.0
    public var lastTapToFirstFrameMs: Double = 0.0
    public var lastSwapCacheStatus: String = "N/A"
    public var activeFormatSummary: String = "Unknown"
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

private struct UnavailableBayerConfig {
    let formatIndex: Int
    let formatMediaSubType: FourCharCode
    let formatDimensions: PixelDimensions
    let maxPhotoDimensions: PixelDimensions?
    let probeSummary: String
}

private enum VerifiedBayerCacheEntry {
    case verified(VerifiedBayerConfig)
    case unavailable(UnavailableBayerConfig)

    var probeSummary: String {
        switch self {
        case .verified(let config):
            return config.probeSummary
        case .unavailable(let config):
            return config.probeSummary
        }
    }

    var cacheStatusLabel: String {
        switch self {
        case .verified:
            return "HIT"
        case .unavailable:
            return "UNAVAILABLE"
        }
    }
}

private struct FormatDedupKey: Hashable {
    let mediaSubType: FourCharCode
    let videoWidth: Int32
    let videoHeight: Int32
    let isVideoBinned: Bool
    let maxPhotoPixels: Int
}

private final class PhotoOutputRawFormatsObserver: NSObject {
    private var observedOutput: AVCapturePhotoOutput?
    private let onChange: (AVCapturePhotoOutput) -> Void

    init(onChange: @escaping (AVCapturePhotoOutput) -> Void) {
        self.onChange = onChange
        super.init()
    }

    func observe(_ output: AVCapturePhotoOutput) {
        detach()
        observedOutput = output
        output.addObserver(
            self,
            forKeyPath: "availableRawPhotoPixelFormatTypes",
            options: [.new],
            context: nil
        )
    }

    func detach() {
        guard let output = observedOutput else { return }
        output.removeObserver(
            self,
            forKeyPath: "availableRawPhotoPixelFormatTypes",
            context: nil
        )
        observedOutput = nil
    }

    override func observeValue(
        forKeyPath keyPath: String?,
        of object: Any?,
        change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        if keyPath == "availableRawPhotoPixelFormatTypes",
           let output = object as? AVCapturePhotoOutput {
            onChange(output)
            return
        }
        super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
    }

    deinit {
        detach()
    }
}

public final class CameraEngine: @unchecked Sendable {
    private let sessionQueue = DispatchQueue(label: "com.rawcam.sessionQueue", qos: .userInitiated)
    private let videoDataQueue = DispatchQueue(label: "com.rawcam.videoDataQueue", qos: .userInteractive)
    private let captureProcessingQueue = DispatchQueue(label: "com.rawcam.captureProcessingQueue", qos: .userInitiated)

    public let session = AVCaptureSession()
    public private(set) var photoOutput = AVCapturePhotoOutput()
    public let videoDataOutput = AVCaptureVideoDataOutput()

    private let cameraFrameCounter = CameraFrameCounter()
    private let uiFrameCounter = UIFrameCounter()

    private weak var state: CameraState?
    private var isConfigured: Bool = false
    private var shouldBeRunning: Bool = false
    private let lensSwitchLock = NSLock()
    private var latestLensSwitchRequestID: Int = 0
    @MainActor private var activeTransitionRequestID: Int = 0

    // Hardware device management
    private var ultraWideDevice: AVCaptureDevice?
    private var wideDevice: AVCaptureDevice?
    private var telephotoDevice: AVCaptureDevice?
    private var telephotoFactor: Int = 3

    private var currentDevice: AVCaptureDevice?
    private var currentInput: AVCaptureDeviceInput?
    private var currentLens: LensOption = .wide
    private var currentLensSwitchRequestID = 0
    private var needsPostCommitSyncForCurrentDevice = false
    private var isAwaitingZoomRampTo1x = false
    private var pendingZoomRampRefresh: DispatchWorkItem?

    // Manual exposure & KVO state (sessionQueue-confined except kvoLock/kvoState)
    private var isoObservation: NSKeyValueObservation?
    private var durationObservation: NSKeyValueObservation?
    private var rampingZoomObservation: NSKeyValueObservation?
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
    private var verifiedMaxBayerByLens: [DeviceKind: [PhotoResolutionPreference: VerifiedBayerCacheEntry]] = [:]
    private var lastBayerDimensionProbeSummary: String = ""
    private var hasCapturedWithCurrentPhotoOutput: Bool = false
    private var isNegotiatingBayerDimensions: Bool = false
    private var photoOutputResetCount: Int = 0
    private var lastPhotoOutputResetReason: String = "none"
    private var rawFormatsObserver: PhotoOutputRawFormatsObserver?
    @MainActor private var activeCaptureIDs: Set<Int64> = []

    public init() {
        registerNotifications()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        rawFormatsObserver?.detach()
        isoObservation?.invalidate()
        durationObservation?.invalidate()
        rampingZoomObservation?.invalidate()
        pendingZoomRampRefresh?.cancel()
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

        cameraFrameCounter.setFirstFrameHandler { [weak self] token, option, tapToFirstFrameMs in
            Task { @MainActor [weak self] in
                guard let self = self,
                      token == self.activeTransitionRequestID,
                      token == self.currentLatestLensSwitchRequestID() else {
                    return
                }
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

        sessionQueue.async { [weak self] in
            guard let self else { return }
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized:
                self.finishCameraAuthorization(granted: true)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    self?.sessionQueue.async { [weak self] in
                        self?.finishCameraAuthorization(granted: granted)
                    }
                }
            case .denied, .restricted:
                self.finishCameraAuthorization(granted: false)
            @unknown default:
                self.finishCameraAuthorization(granted: false)
            }
        }
    }

    private func finishCameraAuthorization(granted: Bool) {
        guard granted else {
            runOnMain { [weak self] in
                self?.state?.isPermissionDenied = true
            }
            return
        }
        shouldBeRunning = true
        configureSession()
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

            let kind = self.currentLens.targetDeviceKind
            let (confirmation, _, _, _) = self.runPostCommitHDRAndNegotiation(
                on: device,
                kind: kind,
                preference: self.resolutionPreference,
                hdrEnabled: enabled,
                alwaysNegotiate: false
            )
            let (finalBayerAvailable, _) = self.effectiveBayerRAWAvailable(
                on: device,
                lens: self.currentLens,
                preference: self.resolutionPreference
            )
            let cacheStatus = self.currentCacheStatusLabel(for: kind, preference: self.resolutionPreference)
            let telemetry = self.buildTelemetryReport(
                device: device,
                configuredMaxDimensions: self.photoOutput.maxPhotoDimensions
            )
            let formatSummary = self.buildActiveFormatSummary(device: device)
            self.updatePhotoPipelineSnapshotOnSessionQueue()
            self.syncDeviceStateToMainActor(
                device: device,
                confirmation: confirmation,
                postToggleBayerRAW: finalBayerAvailable,
                syncExposureTargetsAndLimits: false,
                syncReadbackWhenManual: true,
                lensWarning: .some(finalBayerAvailable ? nil : "⚠️ No Bayer RAW"),
                swapCacheStatus: cacheStatus,
                activeFormatSummary: formatSummary,
                debugTelemetry: telemetry,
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
        clearZoomRampTracking()
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.cancelVideoZoomRamp()
        device.videoZoomFactor = 1.0
    }

    private func clearZoomRampTracking() {
        isAwaitingZoomRampTo1x = false
        pendingZoomRampRefresh?.cancel()
        pendingZoomRampRefresh = nil
    }

    private func isTrackingWideZoomRamp(on device: AVCaptureDevice, rawFormatsAreEmpty: Bool) -> Bool {
        (Double(device.videoZoomFactor) > 1.001 && (device.isRampingVideoZoom || isAwaitingZoomRampTo1x)) ||
            (rawFormatsAreEmpty && (isAwaitingZoomRampTo1x || pendingZoomRampRefresh != nil))
    }

    private func currentCacheStatusLabel(
        for kind: DeviceKind,
        preference: PhotoResolutionPreference
    ) -> String {
        verifiedMaxBayerByLens[kind]?[preference]?.cacheStatusLabel ?? "MISS"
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
        let hasVerified: Bool
        if case .verified = verifiedMaxBayerByLens[lens.targetDeviceKind]?[preference] {
            hasVerified = true
        } else {
            hasVerified = false
        }
        let zoom = Double(device.videoZoomFactor)
        let isZoomedCropWithVerifiedWide = (lens == .sensorCrop) &&
            (zoom > 1.001) &&
            hasVerified
        let isActiveRampFrom2xWithVerifiedWide = (lens == .wide) &&
            isTrackingWideZoomRamp(on: device, rawFormatsAreEmpty: check.rawFormats.isEmpty) &&
            hasVerified
        return (liveHasBayer || isZoomedCropWithVerifiedWide || isActiveRampFrom2xWithVerifiedWide, hasVerified)
    }

    private func detachPhotoOutputObserver() {
        rawFormatsObserver?.detach()
    }

    private func observePhotoOutputRawFormats(_ output: AVCapturePhotoOutput) {
        if rawFormatsObserver == nil {
            rawFormatsObserver = PhotoOutputRawFormatsObserver { [weak self] changedOutput in
                self?.sessionQueue.async { [weak self] in
                    self?.handleObservedRawFormatsChange(for: changedOutput)
                }
            }
        }
        rawFormatsObserver?.observe(output)
    }

    // Must be called strictly inside an open session.beginConfiguration() / session.commitConfiguration() on sessionQueue.
    private func replacePhotoOutputInTransaction(reason: String) {
        detachPhotoOutputObserver()
        let priorOutput = photoOutput
        session.removeOutput(priorOutput)

        let freshOutput = AVCapturePhotoOutput()
        if session.canAddOutput(freshOutput) {
            session.addOutput(freshOutput)
            photoOutput = freshOutput
            hasCapturedWithCurrentPhotoOutput = false
            photoOutputResetCount += 1
            lastPhotoOutputResetReason = reason
        } else if session.canAddOutput(priorOutput) {
            session.addOutput(priorOutput)
        }

        photoOutput.isAppleProRAWEnabled = false
        photoOutput.maxPhotoQualityPrioritization = .speed
        if let photoConnection = photoOutput.connection(with: .video),
           photoConnection.isVideoRotationAngleSupported(90) {
            photoConnection.videoRotationAngle = 90
        }
    }

    private func handleObservedRawFormatsChange(for output: AVCapturePhotoOutput) {
        let requestID = currentLensSwitchRequestID
        guard output === photoOutput,
              requestID == currentLatestLensSwitchRequestID(),
              isConfigured,
              !isCaptureInFlight,
              !isNegotiatingBayerDimensions,
              let device = currentDevice else {
            return
        }
        guard Double(device.videoZoomFactor) <= 1.001 else {
            return
        }

        if currentLens == .wide, isAwaitingZoomRampTo1x, !device.isRampingVideoZoom {
            isAwaitingZoomRampTo1x = false
            refreshBayerStateAfterZoomRampOnSessionQueue(device: device)
            return
        }

        let check = checkCurrentBayerDNGSupport()
        if pendingZoomRampRefresh != nil {
            guard case .selected = check.decision else { return }
            clearZoomRampTracking()
        }
        let kind = currentLens.targetDeviceKind
        let activeFmt = device.activeFormat
        let maxDimsCM = photoOutput.maxPhotoDimensions
        let maxDims = PixelDimensions(width: Int(maxDimsCM.width), height: Int(maxDimsCM.height))

        if !device.isRampingVideoZoom,
           formatSupports30FPS(activeFmt),
           maxDims.width > 0,
           maxDims.height > 0,
           case .selected(_, let fourCC) = check.decision,
           case .unavailable(let previous) = verifiedMaxBayerByLens[kind]?[resolutionPreference] {
            let fmtIndex = device.formats.firstIndex(where: { $0 === activeFmt }) ?? 0
            let subType = CMFormatDescriptionGetMediaSubType(activeFmt.formatDescription)
            let dimsCM = activeFmt.formatDescription.dimensions
            let fmtDims = PixelDimensions(width: Int(dimsCM.width), height: Int(dimsCM.height))
            let updatedSummary = "\(previous.probeSummary) ; kvo-recovered@\(maxDims.width)x\(maxDims.height)->OK(\(fourCC))"
            verifiedMaxBayerByLens[kind, default: [:]][resolutionPreference] = .verified(
                VerifiedBayerConfig(
                    formatIndex: fmtIndex,
                    formatMediaSubType: subType,
                    formatDimensions: fmtDims,
                    maxPhotoDimensions: maxDims,
                    bayerFourCC: fourCC,
                    probeSummary: updatedSummary
                )
            )
            lastBayerDimensionProbeSummary = updatedSummary
        }

        let isSelected: Bool
        if case .selected = check.decision {
            isSelected = true
        } else {
            isSelected = false
        }
        guard isSelected || !device.isRampingVideoZoom else {
            return
        }

        updatePhotoPipelineSnapshotOnSessionQueue(requestID: requestID)
        refreshTelemetryAndMetricsOnMainActor(
            device: device,
            lens: currentLens,
            preference: resolutionPreference,
            requestID: requestID
        )
    }

    private func refreshBayerStateAfterZoomRampOnSessionQueue(device: AVCaptureDevice) {
        let check = checkCurrentBayerDNGSupport()
        if currentLens == .wide,
           case .verified = verifiedMaxBayerByLens[.wide]?[resolutionPreference],
           case .unsupported = check.decision,
           check.rawFormats.isEmpty {
            guard pendingZoomRampRefresh == nil else { return }
            let refresh = DispatchWorkItem { [weak self, weak device] in
                guard let self else { return }
                self.pendingZoomRampRefresh = nil
                guard self.isConfigured,
                      !self.isCaptureInFlight,
                      !self.isNegotiatingBayerDimensions,
                      let device, device === self.currentDevice,
                      self.currentLens == .wide,
                      !device.isRampingVideoZoom,
                      Double(device.videoZoomFactor) <= 1.001 else { return }
                self.handleObservedRawFormatsChange(for: self.photoOutput)
            }
            pendingZoomRampRefresh = refresh
            sessionQueue.asyncAfter(deadline: .now() + 0.05, execute: refresh)
        } else {
            handleObservedRawFormatsChange(for: photoOutput)
        }
    }

    private func runPostCommitHDRAndNegotiation(
        on device: AVCaptureDevice,
        kind: DeviceKind,
        preference: PhotoResolutionPreference,
        hdrEnabled: Bool,
        alwaysNegotiate: Bool
    ) -> (confirmation: VideoPipelineConfirmation, didChangeFormat: Bool, hdrMs: Double, negotiationMs: Double) {
        let hdrStart = CACurrentMediaTime()
        var confirmation = applyVideoHDRAndToneMapping(to: device, enabled: hdrEnabled)
        var hdrMs = (CACurrentMediaTime() - hdrStart) * 1000.0

        let shouldNegotiate = alwaysNegotiate ||
            (!confirmation.hasBayerRAW && Double(device.videoZoomFactor) <= 1.001 && !device.isRampingVideoZoom)
        guard shouldNegotiate else {
            return (confirmation, false, hdrMs, 0.0)
        }

        let negStart = CACurrentMediaTime()
        let negotiated = negotiateAndApplyBayerMaxPhotoDimensions(
            for: device,
            kind: kind,
            preference: preference
        )
        let negotiationMs = (CACurrentMediaTime() - negStart) * 1000.0

        if negotiated.didChangeFormat {
            let reapplyStart = CACurrentMediaTime()
            confirmation = applyVideoHDRAndToneMapping(to: device, enabled: hdrEnabled)
            hdrMs += (CACurrentMediaTime() - reapplyStart) * 1000.0
        }
        return (confirmation, negotiated.didChangeFormat, hdrMs, negotiationMs)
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
        postCommitHDRMs: Double? = nil,
        bayerNegotiationMs: Double? = nil,
        totalSwapMs: Double? = nil,
        swapCacheStatus: String? = nil,
        activeFormatSummary: String? = nil,
        debugTelemetry: String? = nil,
        diagnosticHDRFlag: Bool? = nil,
        lensSelection: (option: LensOption, requestID: Int, clearPending: Bool)? = nil
    ) {
        let aperture = device.lensAperture
        let apertureStr = ExposureModel.formatAperture(aperture)
        let limits = makeExposureLimits(from: device.activeFormat)
        let currentISO = device.iso
        let currentDuration = CMTimeGetSeconds(device.exposureDuration)
        let targetOffset = device.exposureTargetOffset

        DispatchQueue.main.async { [weak self] in
            guard let self, let state = self.state else { return }
            if let lensSelection {
                guard lensSelection.requestID == self.currentLatestLensSwitchRequestID() else { return }
                state.selectedLens = lensSelection.option
                if lensSelection.clearPending {
                    state.pendingLens = nil
                }
            }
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
            if let postCommitHDRMs {
                state.lastPostCommitHDRMs = postCommitHDRMs
            }
            if let bayerNegotiationMs {
                state.lastBayerNegotiationMs = bayerNegotiationMs
            }
            if let totalSwapMs {
                state.lastTotalSwapMs = totalSwapMs
            }
            if let swapCacheStatus {
                state.lastSwapCacheStatus = swapCacheStatus
            }
            if let activeFormatSummary {
                state.activeFormatSummary = activeFormatSummary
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
            if let lensSelection {
                self.sessionQueue.async { [weak self] in
                    guard let self, lensSelection.requestID == self.currentLatestLensSwitchRequestID() else { return }
                    self.needsPostCommitSyncForCurrentDevice = false
                }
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
        rampingZoomObservation?.invalidate()
        rampingZoomObservation = nil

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

        rampingZoomObservation = device.observe(\.isRampingVideoZoom, options: [.new]) { [weak self] device, change in
            guard change.newValue == false else { return }
            self?.sessionQueue.async { [weak self] in
                guard let self,
                      self.isConfigured,
                      !self.isCaptureInFlight,
                      !self.isNegotiatingBayerDimensions,
                      let active = self.currentDevice, active === device,
                      self.currentLens == .wide,
                      self.isAwaitingZoomRampTo1x,
                      !active.isRampingVideoZoom,
                      Double(active.videoZoomFactor) <= 1.001 else { return }
                self.isAwaitingZoomRampTo1x = false
                self.refreshBayerStateAfterZoomRampOnSessionQueue(device: active)
            }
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

    private func nextLensSwitchRequestID() -> Int {
        lensSwitchLock.lock()
        defer { lensSwitchLock.unlock() }
        latestLensSwitchRequestID += 1
        return latestLensSwitchRequestID
    }

    private func currentLatestLensSwitchRequestID() -> Int {
        lensSwitchLock.lock()
        defer { lensSwitchLock.unlock() }
        return latestLensSwitchRequestID
    }

    private func armLensSwapFrameIfCurrent(requestID: Int, tapTimestamp: Double, option: LensOption) {
        lensSwitchLock.lock()
        defer { lensSwitchLock.unlock() }
        guard requestID == latestLensSwitchRequestID else { return }
        cameraFrameCounter.setPendingSwap(token: requestID, tapTimestamp: tapTimestamp, option: option)
    }

    private func clearTransitionMaskOnMainIfCurrent(
        requestID: Int,
        selectedLens: LensOption? = nil,
        lensWarning: String?? = nil
    ) {
        Task { @MainActor [weak self] in
            guard let self = self, let state = self.state else { return }
            guard requestID == self.currentLatestLensSwitchRequestID() else { return }
            if let selectedLens {
                state.selectedLens = selectedLens
            }
            if let lensWarning {
                state.lensWarning = lensWarning
            }
            guard self.activeTransitionRequestID == requestID else {
                return
            }
            state.pendingLens = nil
            withAnimation(.easeInOut(duration: 0.15)) {
                state.isLensTransitioning = false
            }
        }
    }

    private func refreshTelemetryAndMetricsOnMainActor(
        device: AVCaptureDevice,
        lens: LensOption,
        preference: PhotoResolutionPreference,
        reconfigMs: Double? = nil,
        postCommitHDRMs: Double? = nil,
        bayerNegotiationMs: Double? = nil,
        totalSwapMs: Double? = nil,
        swapCacheStatus: String? = nil,
        requestID: Int? = nil
    ) {
        let (postToggleBayer, _) = effectiveBayerRAWAvailable(
            on: device,
            lens: lens,
            preference: preference
        )
        let warningMessage: String? = postToggleBayer ? nil : "⚠️ No Bayer RAW"
        let telemetry = buildTelemetryReport(
            device: device,
            configuredMaxDimensions: photoOutput.maxPhotoDimensions
        )
        let formatSummary = buildActiveFormatSummary(device: device)
        DispatchQueue.main.async { [weak self] in
            guard let self, let state = self.state else { return }
            if let requestID, requestID != self.currentLatestLensSwitchRequestID() { return }
            state.postToggleBayerRAWAvailable = postToggleBayer
            state.lensWarning = warningMessage
            if let reconfigMs { state.lastSessionReconfigMs = reconfigMs }
            if let postCommitHDRMs { state.lastPostCommitHDRMs = postCommitHDRMs }
            if let bayerNegotiationMs { state.lastBayerNegotiationMs = bayerNegotiationMs }
            if let totalSwapMs { state.lastTotalSwapMs = totalSwapMs }
            if let swapCacheStatus { state.lastSwapCacheStatus = swapCacheStatus }
            state.activeFormatSummary = formatSummary
            state.debugTelemetry = telemetry
        }
    }

    public func switchLens(to option: LensOption, tapTimestamp: Double = CACurrentMediaTime()) {
        let requestID = nextLensSwitchRequestID()

        runOnMain { [weak self] in
            guard let self = self, let state = self.state else { return }
            guard requestID == self.currentLatestLensSwitchRequestID() else { return }
            let baselineLens = state.pendingLens ?? state.selectedLens
            let isPhysicalSwap = option.targetDeviceKind != baselineLens.targetDeviceKind
            let hasActiveTransitionMask = isPhysicalSwap || state.isLensTransitioning
            self.activeTransitionRequestID = requestID
            state.pendingLens = option

            if hasActiveTransitionMask {
                if isPhysicalSwap { state.lensWarning = nil }
                if !state.isLensTransitioning {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        state.isLensTransitioning = true
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    guard let self = self,
                          let state = self.state,
                          self.activeTransitionRequestID == requestID,
                          self.currentLatestLensSwitchRequestID() == requestID,
                          state.isLensTransitioning else {
                        return
                    }
                    withAnimation(.easeInOut(duration: 0.15)) {
                        state.isLensTransitioning = false
                        state.pendingLens = nil
                    }
                }
            }

            self.sessionQueue.async { [weak self] in
                self?.applyLensSwitch(
                    to: option,
                    tapTimestamp: tapTimestamp,
                    requestID: requestID,
                    hasActiveTransitionMask: hasActiveTransitionMask
                )
            }
        }
    }

    private func applyLensSwitch(
        to option: LensOption,
        tapTimestamp: Double,
        requestID: Int,
        hasActiveTransitionMask: Bool
    ) {
        guard requestID == currentLatestLensSwitchRequestID() else { return }
        currentLensSwitchRequestID = requestID
        guard isConfigured else {
            clearTransitionMaskOnMainIfCurrent(requestID: requestID)
            return
        }
        guard !isCaptureInFlight else {
            logger.info("Ignoring lens switch to \(option.displayName) while capture is in flight.")
            let warningMessage: String?? = currentDevice.map { device in
                let (postToggleBayer, _) = effectiveBayerRAWAvailable(
                    on: device,
                    lens: currentLens,
                    preference: resolutionPreference
                )
                return .some(postToggleBayer ? nil : "⚠️ No Bayer RAW")
            } ?? nil
            clearTransitionMaskOnMainIfCurrent(requestID: requestID, selectedLens: currentLens, lensWarning: warningMessage)
            return
        }

        if needsPostCommitSyncForCurrentDevice,
           let device = currentDevice,
           currentLens.targetDeviceKind == option.targetDeviceKind {
            completePostCommitLensSwitch(
                on: device,
                option: option,
                cachedEntry: verifiedMaxBayerByLens[option.targetDeviceKind]?[resolutionPreference],
                tapTimestamp: tapTimestamp,
                requestID: requestID,
                hasActiveTransitionMask: hasActiveTransitionMask,
                rampZoom: currentLens != option
            )
            return
        }

        // Case 1: Switching between 1x (wide) and 2x (sensor crop on wide)
        if (currentLens == .wide && option == .sensorCrop) ||
           (currentLens == .sensorCrop && option == .wide) {
            guard let device = currentDevice else {
                clearTransitionMaskOnMainIfCurrent(requestID: requestID)
                return
            }
            guard rampZoomForLensSwitch(on: device, option: option) else {
                finishFailedLensSwitch(requestID: requestID, tapTimestamp: tapTimestamp)
                return
            }
            armLensSwapFrameIfCurrent(requestID: requestID, tapTimestamp: tapTimestamp, option: option)
            guard requestID == currentLatestLensSwitchRequestID() else { return }
            updatePhotoPipelineSnapshotOnSessionQueue(requestID: requestID)
            let (postToggleBayer, _) = effectiveBayerRAWAvailable(
                on: device,
                lens: option,
                preference: resolutionPreference
            )
            let warningMessage: String? = postToggleBayer ? nil : "⚠️ No Bayer RAW"
            let totalSwapMs = (CACurrentMediaTime() - tapTimestamp) * 1000.0
            let telemetry = buildTelemetryReport(
                device: device,
                configuredMaxDimensions: photoOutput.maxPhotoDimensions
            )
            let formatSummary = buildActiveFormatSummary(device: device)
            DispatchQueue.main.async { [weak self] in
                guard let self, let state = self.state,
                      requestID == self.currentLatestLensSwitchRequestID() else { return }
                state.selectedLens = option
                state.postToggleBayerRAWAvailable = postToggleBayer
                state.lensWarning = warningMessage
                state.lastSessionReconfigMs = 0.0
                state.lastPostCommitHDRMs = 0.0
                state.lastBayerNegotiationMs = 0.0
                state.lastTotalSwapMs = totalSwapMs
                state.lastSwapCacheStatus = "RAMP"
                state.activeFormatSummary = formatSummary
                state.debugTelemetry = telemetry
                if !hasActiveTransitionMask {
                    state.pendingLens = nil
                }
            }
            return
        }

        if currentLens == option {
            if hasActiveTransitionMask {
                armLensSwapFrameIfCurrent(requestID: requestID, tapTimestamp: tapTimestamp, option: option)
            } else {
                clearTransitionMaskOnMainIfCurrent(requestID: requestID, selectedLens: option)
            }
            if let device = currentDevice {
                updatePhotoPipelineSnapshotOnSessionQueue(requestID: requestID)
                refreshTelemetryAndMetricsOnMainActor(
                    device: device,
                    lens: option,
                    preference: resolutionPreference,
                    reconfigMs: hasActiveTransitionMask ? 0.0 : nil,
                    postCommitHDRMs: hasActiveTransitionMask ? 0.0 : nil,
                    bayerNegotiationMs: hasActiveTransitionMask ? 0.0 : nil,
                    totalSwapMs: hasActiveTransitionMask ? (CACurrentMediaTime() - tapTimestamp) * 1000.0 : nil,
                    swapCacheStatus: hasActiveTransitionMask
                        ? currentCacheStatusLabel(for: option.targetDeviceKind, preference: resolutionPreference)
                        : nil,
                    requestID: requestID
                )
            }
            return
        }

        // Case 2: Physical Sensor Switch (.ultraWide <-> .wide / .telephoto)
        guard let targetDevice = deviceForKind(option.targetDeviceKind) else {
            logger.error("Target physical device unavailable for kind: \(option.targetDeviceKind.rawValue)")
            finishFailedLensSwitch(
                requestID: requestID,
                tapTimestamp: tapTimestamp,
                lensWarning: .some("Lens hardware unavailable")
            )
            return
        }
        let kind = option.targetDeviceKind
        var cachedEntry = verifiedMaxBayerByLens[kind]?[resolutionPreference]
        var verifiedFormat: AVCaptureDevice.Format?
        if case .verified(let verified) = cachedEntry {
            verifiedFormat = resolveVerifiedFormat(on: targetDevice, cached: verified)
            if verifiedFormat == nil { cachedEntry = nil }
        }

        let newInput: AVCaptureDeviceInput
        do {
            newInput = try AVCaptureDeviceInput(device: targetDevice)
        } catch {
            logger.error("Failed to create device input for target device: \(error.localizedDescription)")
            finishFailedLensSwitch(requestID: requestID, tapTimestamp: tapTimestamp)
            return
        }
        let startReconfig = CACurrentMediaTime()
        session.beginConfiguration()

        if let oldInput = currentInput {
            session.removeInput(oldInput)
        }
        guard session.canAddInput(newInput) else {
            if let oldInput = currentInput, session.canAddInput(oldInput) {
                session.addInput(oldInput)
            }
            logger.error("Cannot add new device input to session")
            session.commitConfiguration()
            finishFailedLensSwitch(requestID: requestID, tapTimestamp: tapTimestamp)
            return
        }
        clearZoomRampTracking()
        invalidateExposureObservers()
        session.addInput(newInput)
        currentInput = newInput
        currentDevice = targetDevice

        // 2b. Replace post-capture photoOutput inside the SAME atomic transaction to avoid stale RAW pipeline state
        if hasCapturedWithCurrentPhotoOutput {
            replacePhotoOutputInTransaction(reason: "postCapturePhysicalSwap(\(option.displayName))")
        }

        // 3. Apply verified/unavailable format OR .photo preset in ONE atomic transaction
        switch cachedEntry {
        case .verified(let verified):
            configureDeviceAndPhotoOutputInTransaction(
                device: targetDevice,
                format: verifiedFormat,
                targetMaxPhotoDimensions: verified.maxPhotoDimensions,
                zoomFactor: CGFloat(option.zoomFactor)
            )
        case .unavailable(let unavailable):
            let fallbackFmt = resolveFallbackFormat(on: targetDevice, cached: unavailable)
            configureDeviceAndPhotoOutputInTransaction(
                device: targetDevice,
                format: fallbackFmt,
                targetMaxPhotoDimensions: unavailable.maxPhotoDimensions,
                zoomFactor: CGFloat(option.zoomFactor)
            )
        case nil:
            if session.canSetSessionPreset(.photo) {
                session.sessionPreset = .photo
                photoOutput.isAppleProRAWEnabled = false
                photoOutput.maxPhotoQualityPrioritization = .speed
                do {
                    try targetDevice.lockForConfiguration()
                    targetDevice.videoZoomFactor = 1.0
                    apply30FPSLockIfSupported(on: targetDevice)
                    targetDevice.unlockForConfiguration()
                } catch {
                    logger.error("Failed to configure zoom/30fps on .photo preset swap: \(error.localizedDescription)")
                }
                let activeFormat = targetDevice.activeFormat
                if let top = topCandidatePhotoDimension(for: activeFormat, preference: resolutionPreference),
                   let cmDim = activeFormat.supportedMaxPhotoDimensions.first(where: {
                       Int($0.width) == top.width && Int($0.height) == top.height
                   }) {
                    photoOutput.maxPhotoDimensions = cmDim
                } else {
                    clampMaxPhotoDimensionsIfUnsupported(for: targetDevice)
                }
                if let photoConnection = photoOutput.connection(with: .video),
                   photoConnection.isVideoRotationAngleSupported(90) {
                    photoConnection.videoRotationAngle = 90
                }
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
        }

        session.commitConfiguration()
        let reconfigMs = (CACurrentMediaTime() - startReconfig) * 1000.0
        needsPostCommitSyncForCurrentDevice = true
        currentLens = option
        observePhotoOutputRawFormats(photoOutput)
        attachExposureObservers(to: targetDevice)
        guard requestID == currentLatestLensSwitchRequestID() else { return }

        completePostCommitLensSwitch(
            on: targetDevice,
            option: option,
            cachedEntry: cachedEntry,
            tapTimestamp: tapTimestamp,
            requestID: requestID,
            hasActiveTransitionMask: hasActiveTransitionMask,
            reconfigMs: reconfigMs
        )
    }

    private func finishFailedLensSwitch(requestID: Int, tapTimestamp: Double, lensWarning: String?? = nil) {
        if needsPostCommitSyncForCurrentDevice, let device = currentDevice {
            completePostCommitLensSwitch(
                on: device,
                option: currentLens,
                cachedEntry: verifiedMaxBayerByLens[currentLens.targetDeviceKind]?[resolutionPreference],
                tapTimestamp: tapTimestamp,
                requestID: requestID,
                hasActiveTransitionMask: false
            )
            clearTransitionMaskOnMainIfCurrent(requestID: requestID, selectedLens: currentLens)
        } else {
            clearTransitionMaskOnMainIfCurrent(requestID: requestID, selectedLens: currentLens, lensWarning: lensWarning)
        }
    }

    private func rampZoomForLensSwitch(on device: AVCaptureDevice, option: LensOption) -> Bool {
        do {
            try device.lockForConfiguration()
            clearZoomRampTracking()
            let targetZoom = option.zoomFactor
            let clampedZoom = min(max(targetZoom, device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
            device.ramp(toVideoZoomFactor: clampedZoom, withRate: 16.0)
            device.unlockForConfiguration()
        } catch {
            logger.error("Failed to ramp zoom for sensor crop: \(error.localizedDescription)")
            return false
        }
        currentLens = option
        isAwaitingZoomRampTo1x = option == .wide &&
            (device.isRampingVideoZoom || Double(device.videoZoomFactor) > 1.001)
        if option == .wide && !isAwaitingZoomRampTo1x && photoOutput.availableRawPhotoPixelFormatTypes.isEmpty {
            refreshBayerStateAfterZoomRampOnSessionQueue(device: device)
        }
        return true
    }

    private func completePostCommitLensSwitch(
        on device: AVCaptureDevice,
        option: LensOption,
        cachedEntry: VerifiedBayerCacheEntry?,
        tapTimestamp: Double,
        requestID: Int,
        hasActiveTransitionMask: Bool,
        reconfigMs: Double? = nil,
        rampZoom: Bool = false
    ) {
        guard requestID == currentLatestLensSwitchRequestID() else { return }
        let shouldArmFirstFrame = reconfigMs != nil || hasActiveTransitionMask || rampZoom
        let armBeforePostCommitSetup = reconfigMs != nil && cachedEntry != nil
        if armBeforePostCommitSetup {
            armLensSwapFrameIfCurrent(requestID: requestID, tapTimestamp: tapTimestamp, option: option)
        }

        let pipelineConfirmation: VideoPipelineConfirmation
        let hdrMs: Double
        let negotiationMs: Double
        let swapCacheStatus: String

        if let cachedEntry {
            let hdrStart = CACurrentMediaTime()
            pipelineConfirmation = applyVideoHDRAndToneMapping(
                to: device,
                enabled: isDiagnosticVideoHDRAndGTMEnabled
            )
            hdrMs = (CACurrentMediaTime() - hdrStart) * 1000.0
            lastBayerDimensionProbeSummary = cachedEntry.probeSummary
            negotiationMs = 0.0
            swapCacheStatus = cachedEntry.cacheStatusLabel
        } else {
            (pipelineConfirmation, _, hdrMs, negotiationMs) = runPostCommitHDRAndNegotiation(
                on: device,
                kind: option.targetDeviceKind,
                preference: resolutionPreference,
                hdrEnabled: isDiagnosticVideoHDRAndGTMEnabled,
                alwaysNegotiate: true
            )
            swapCacheStatus = "MISS"
        }

        let didApplyZoom: Bool
        if rampZoom {
            if cachedEntry == nil, !device.isRampingVideoZoom, Double(device.videoZoomFactor) <= 1.001 {
                currentLens = .wide
            }
            didApplyZoom = rampZoomForLensSwitch(on: device, option: option)
        } else {
            currentLens = option
            if cachedEntry == nil && abs(Double(option.zoomFactor) - 1.0) > 0.001 {
                restoreZoomIfNeeded(targetZoom: option.zoomFactor, on: device, expectedLens: option)
            }
            didApplyZoom = true
        }
        guard requestID == currentLatestLensSwitchRequestID() else { return }
        let activeLens = currentLens

        if !didApplyZoom {
            clearTransitionMaskOnMainIfCurrent(requestID: requestID, selectedLens: activeLens)
        } else if shouldArmFirstFrame && !armBeforePostCommitSetup {
            armLensSwapFrameIfCurrent(requestID: requestID, tapTimestamp: tapTimestamp, option: activeLens)
        }

        let totalSwapMs = (CACurrentMediaTime() - tapTimestamp) * 1000.0
        let (finalPostToggleBayerRAW, _) = effectiveBayerRAWAvailable(
            on: device,
            lens: activeLens,
            preference: resolutionPreference
        )
        let warningMessage: String? = finalPostToggleBayerRAW ? nil : "⚠️ No Bayer RAW"

        if isManualExposureActive {
            flushGeneration += 1
            pendingFlushWorkItem?.cancel()
            pendingFlushWorkItem = nil
            exposureThrottleGate.reset()
            let carryTarget = ExposureTarget(
                iso: queuedTargetISO,
                durationSeconds: queuedTargetDurationSeconds
            )
            applyManualExposureToDevice(device, target: carryTarget, at: CACurrentMediaTime())
        } else if device.exposureMode != .continuousAutoExposure,
                  device.isExposureModeSupported(.continuousAutoExposure) {
            do {
                try device.lockForConfiguration()
                device.exposureMode = .continuousAutoExposure
                device.unlockForConfiguration()
            } catch {
                logger.error("Failed to restore continuousAutoExposure on lens swap: \(error.localizedDescription)")
            }
        }

        updatePhotoPipelineSnapshotOnSessionQueue(requestID: requestID)
        let telemetry = buildTelemetryReport(
            device: device,
            configuredMaxDimensions: photoOutput.maxPhotoDimensions
        )
        let formatSummary = buildActiveFormatSummary(device: device)

        syncDeviceStateToMainActor(
            device: device,
            confirmation: pipelineConfirmation,
            postToggleBayerRAW: finalPostToggleBayerRAW,
            syncExposureTargetsAndLimits: true,
            syncReadbackWhenManual: false,
            lensWarning: .some(warningMessage),
            reconfigMs: reconfigMs ?? 0.0,
            postCommitHDRMs: hdrMs,
            bayerNegotiationMs: negotiationMs,
            totalSwapMs: totalSwapMs,
            swapCacheStatus: swapCacheStatus,
            activeFormatSummary: formatSummary,
            debugTelemetry: telemetry,
            lensSelection: (activeLens, requestID, !hasActiveTransitionMask)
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

        let reconfigMs: Double
        do {
            let input = try AVCaptureDeviceInput(device: wide)
            let startReconfig = CACurrentMediaTime()
            session.beginConfiguration()
            let usesPhotoPreset = session.canSetSessionPreset(.photo)
            if usesPhotoPreset {
                session.sessionPreset = .photo
            }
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
            photoOutput.maxPhotoQualityPrioritization = .speed
            hasCapturedWithCurrentPhotoOutput = false
            photoOutputResetCount = 0
            lastPhotoOutputResetReason = "none"

            if usesPhotoPreset {
                clampMaxPhotoDimensionsIfUnsupported(for: wide)
                do {
                    try wide.lockForConfiguration()
                    wide.videoZoomFactor = 1.0
                    apply30FPSLockIfSupported(on: wide)
                    wide.unlockForConfiguration()
                } catch {
                    logger.error("Failed to lock zoom/30fps during initial configuration: \(error.localizedDescription)")
                }
                if let photoConnection = photoOutput.connection(with: .video),
                   photoConnection.isVideoRotationAngleSupported(90) {
                    photoConnection.videoRotationAngle = 90
                }
            } else {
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
            }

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
            reconfigMs = (CACurrentMediaTime() - startReconfig) * 1000.0
            observePhotoOutputRawFormats(photoOutput)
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
        let (pipelineConfirmation, _, hdrMs, negotiationMs) = runPostCommitHDRAndNegotiation(
            on: wide,
            kind: .wide,
            preference: resolutionPreference,
            hdrEnabled: isDiagnosticVideoHDRAndGTMEnabled,
            alwaysNegotiate: true
        )
        let totalSwapMs = reconfigMs + hdrMs + negotiationMs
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
        let formatSummary = buildActiveFormatSummary(device: wide)

        logger.info("\n\(telemetry)")

        syncDeviceStateToMainActor(
            device: wide,
            confirmation: pipelineConfirmation,
            postToggleBayerRAW: finalPostToggleBayerRAW,
            syncExposureTargetsAndLimits: true,
            syncReadbackWhenManual: true,
            availableLenses: lenses,
            lensWarning: .some(finalPostToggleBayerRAW ? nil : "⚠️ No Bayer RAW"),
            reconfigMs: reconfigMs,
            postCommitHDRMs: hdrMs,
            bayerNegotiationMs: negotiationMs,
            totalSwapMs: totalSwapMs,
            swapCacheStatus: "COLD",
            activeFormatSummary: formatSummary,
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
            let isRunningNow = session.isRunning
            Task { @MainActor in
                self.state?.isRunning = isRunningNow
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
                self.hasCapturedWithCurrentPhotoOutput = false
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
                    let isRunningNow = self.session.isRunning
                    Task { @MainActor in
                        self.state?.isRunning = isRunningNow
                        self.startUIFrameCounter()
                    }
                }
            }
        }
    }

    private func formatSessionPresetLabel(_ preset: AVCaptureSession.Preset) -> String {
        switch preset {
        case .photo:
            return ".photo"
        case .inputPriority:
            return ".inputPriority"
        default:
            return preset.rawValue
        }
    }

    private func buildActiveFormatSummary(device: AVCaptureDevice) -> String {
        let format = device.activeFormat
        let dims = format.formatDescription.dimensions
        let subType = CapturePipeline.formatFourCC(CMFormatDescriptionGetMediaSubType(format.formatDescription))
        let fpsRanges = format.videoSupportedFrameRateRanges
            .map { String(format: "%.1f-%.1f", $0.minFrameRate, $0.maxFrameRate) }
            .joined(separator: ",")
        let presetLabel = formatSessionPresetLabel(session.sessionPreset)
        return "\(dims.width)x\(dims.height) '\(subType)' binned=\(format.isVideoBinned) FPS=[\(fpsRanges)] preset=\(presetLabel)"
    }

    private func buildTelemetryReport(
        device: AVCaptureDevice,
        configuredMaxDimensions: CMVideoDimensions
    ) -> String {
        let format = device.activeFormat
        let dims = format.formatDescription.dimensions
        let subType = CapturePipeline.formatFourCC(CMFormatDescriptionGetMediaSubType(format.formatDescription))
        let fpsRanges = format.videoSupportedFrameRateRanges
            .map { String(format: "%.1f-%.1f fps", $0.minFrameRate, $0.maxFrameRate) }
            .joined(separator: ", ")
        let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0.0
        let rawFormats = photoOutput.availableRawPhotoPixelFormatTypes
        let bayerFormats = rawFormats.filter {
            AVCapturePhotoOutput.isBayerRAWPixelFormat($0) &&
            !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
        }
        let cacheStatus = currentCacheStatusLabel(for: currentLens.targetDeviceKind, preference: resolutionPreference)

        var report = "=== RawCam Hardware Telemetry ===\n"
        report += "Active Lens: \(currentLens.displayName)\n"
        report += "Device: \(device.localizedName) (\(device.deviceType.rawValue))\n"
        report += "Session Preset: \(session.sessionPreset.rawValue)\n"
        report += "Physical Aperture: ƒ/\(String(format: "%.1f", device.lensAperture))\n\n"

        report += "[Active Sensor Dimensions & Format]\n"
        report += "Video: \(dims.width) x \(dims.height) (\(subType))\n"
        report += "Binned: \(format.isVideoBinned) | VideoHDRSupported: \(format.isVideoHDRSupported) | GTMSupported: \(format.isGlobalToneMappingSupported)\n"
        report += "Supported FPS Ranges: [\(fpsRanges)] (Max: \(maxFPS) fps, Locked to 30 fps)\n"
        report += "Frame Duration Read-back: Min \(formatCMTime(device.activeVideoMinFrameDuration)), Max \(formatCMTime(device.activeVideoMaxFrameDuration))\n"
        report += "Configured Max Photo Dimensions: \(configuredMaxDimensions.width) x \(configuredMaxDimensions.height)\n"
        report += "Available RAW Formats (\(rawFormats.count)):\n"
        for fmt in rawFormats {
            let isBayer = bayerFormats.contains(fmt)
            report += "  - \(CapturePipeline.formatFourCC(fmt)) | True Bayer: \(isBayer)\n"
        }
        report += "Has Bayer RAW: \(!bayerFormats.isEmpty)\n"
        report += "Bayer Cache Status: \(cacheStatus)\n"
        report += "Video Zoom Factor: \(String(format: "%.2f", Double(device.videoZoomFactor)))\n"
        report += "PhotoOutput Resets: \(photoOutputResetCount) (last: \(lastPhotoOutputResetReason)) | hasCapturedSinceReset: \(hasCapturedWithCurrentPhotoOutput)\n"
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

    private func makeRankCandidate(for format: AVCaptureDevice.Format) -> FormatRankCandidate {
        let dims = format.formatDescription.dimensions
        let width = Int(dims.width)
        let height = Int(dims.height)
        let subType = CMFormatDescriptionGetMediaSubType(format.formatDescription)
        let maxPhotoPixels = format.supportedMaxPhotoDimensions.map { Int($0.width) * Int($0.height) }.max() ?? 0
        let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0.0
        return FormatRankCandidate(
            is4x3: width > 0 && height > 0 && (width * 3 == height * 4),
            mediaSubTypePriority: FormatSelector.mediaSubTypePriority(subType),
            maxPhotoPixels: maxPhotoPixels,
            isVideoBinned: format.isVideoBinned,
            maxFrameRate: maxFPS,
            videoPixels: width * height
        )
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
            return FormatSelector.ranksHigher(makeRankCandidate(for: lhs), makeRankCandidate(for: rhs))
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

    private func resolveFormat(
        on device: AVCaptureDevice,
        formatIndex: Int,
        mediaSubType: FourCharCode,
        dimensions: PixelDimensions
    ) -> AVCaptureDevice.Format? {
        if formatIndex >= 0 && formatIndex < device.formats.count {
            let fmt = device.formats[formatIndex]
            let sub = CMFormatDescriptionGetMediaSubType(fmt.formatDescription)
            let dims = fmt.formatDescription.dimensions
            if sub == mediaSubType &&
               Int(dims.width) == dimensions.width &&
               Int(dims.height) == dimensions.height {
                return fmt
            }
        }
        let matching = candidateFormatsForSession(on: device, targetDimensions: dimensions)
        return matching.first {
            CMFormatDescriptionGetMediaSubType($0.formatDescription) == mediaSubType
        } ?? matching.first
    }

    private func resolveVerifiedFormat(
        on device: AVCaptureDevice,
        cached: VerifiedBayerConfig
    ) -> AVCaptureDevice.Format? {
        resolveFormat(
            on: device,
            formatIndex: cached.formatIndex,
            mediaSubType: cached.formatMediaSubType,
            dimensions: cached.formatDimensions
        )
    }

    private func resolveFallbackFormat(
        on device: AVCaptureDevice,
        cached: UnavailableBayerConfig
    ) -> AVCaptureDevice.Format? {
        resolveFormat(
            on: device,
            formatIndex: cached.formatIndex,
            mediaSubType: cached.formatMediaSubType,
            dimensions: cached.formatDimensions
        ) ?? candidateFormatsForSession(on: device).first
    }

    private func clampMaxPhotoDimensionsIfUnsupported(for device: AVCaptureDevice) {
        let supported = device.activeFormat.supportedMaxPhotoDimensions
        let currentOut = photoOutput.maxPhotoDimensions
        let isSupported = supported.contains {
            $0.width == currentOut.width && $0.height == currentOut.height
        }
        if !isSupported,
           let smallest = supported.min(by: {
               (Int($0.width) * Int($0.height)) < (Int($1.width) * Int($1.height))
           }) {
            photoOutput.maxPhotoDimensions = smallest
        }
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
        photoOutput.maxPhotoQualityPrioritization = .speed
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
        isNegotiatingBayerDimensions = true
        defer { isNegotiatingBayerDimensions = false }

        let initialActiveFormat = device.activeFormat
        var probedFormats: [AVCaptureDevice.Format] = [initialActiveFormat]
        var probeTrace: [String] = []
        var didChangeFormat = false
        var didRecheckEmptyRawFormats = false

        func probeFormat(
            _ format: AVCaptureDevice.Format,
            label: String,
            switchFormat: Bool,
            maxDimensionsToProbe: Int?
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

            let dimsToProbe: [PixelDimensions]
            if maxDimensionsToProbe == 2, let first = candidates.first {
                if let last = candidates.last, last != first {
                    dimsToProbe = [first, last]
                } else {
                    dimsToProbe = [first]
                }
            } else {
                dimsToProbe = candidates
            }

            var needsFormatAssign = switchFormat && (device.activeFormat !== format)
            for candidate in dimsToProbe {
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

                var check = checkCurrentBayerDNGSupport()
                if check.rawFormats.isEmpty, !didRecheckEmptyRawFormats,
                   verifiedMaxBayerByLens[kind]?.contains(where: { siblingPreference, entry in
                       guard siblingPreference != preference, case .verified(let sibling) = entry else { return false }
                       return sibling.formatMediaSubType == fmtSubType && sibling.formatDimensions == fmtPixelDims
                   }) == true {
                    // A freshly committed photo output can briefly report no RAW formats.
                    didRecheckEmptyRawFormats = true
                    Thread.sleep(forTimeInterval: 0.05)
                    check = checkCurrentBayerDNGSupport()
                }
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
        if let verified = probeFormat(device.activeFormat, label: "init", switchFormat: false, maxDimensionsToProbe: nil) {
            verifiedMaxBayerByLens[kind, default: [:]][preference] = .verified(verified)
            lastBayerDimensionProbeSummary = verified.probeSummary
            return (true, device.activeFormat !== initialActiveFormat || didChangeFormat)
        }

        // Tier 2a: Ensure .photo preset was tested once if not currently active
        var photoPresetFallbackFormat: AVCaptureDevice.Format? = (session.sessionPreset == .photo) ? initialActiveFormat : nil
        if session.sessionPreset != .photo && session.canSetSessionPreset(.photo) {
            session.beginConfiguration()
            session.sessionPreset = .photo
            photoOutput.isAppleProRAWEnabled = false
            photoOutput.maxPhotoQualityPrioritization = .speed
            clampMaxPhotoDimensionsIfUnsupported(for: device)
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
                logger.error("Failed to lock 30fps after .photo preset transition: \(error.localizedDescription)")
            }

            didChangeFormat = didChangeFormat || (device.activeFormat !== initialActiveFormat)
            _ = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)

            let presetFormat = device.activeFormat
            photoPresetFallbackFormat = presetFormat
            if !probedFormats.contains(where: { $0 === presetFormat }) {
                probedFormats.append(presetFormat)
                if let verified = probeFormat(presetFormat, label: "preset(.photo)", switchFormat: false, maxDimensionsToProbe: nil) {
                    verifiedMaxBayerByLens[kind, default: [:]][preference] = .verified(verified)
                    lastBayerDimensionProbeSummary = verified.probeSummary
                    return (true, device.activeFormat !== initialActiveFormat || didChangeFormat)
                }
            }
        }

        // Tier 2b: Probe at most 3 deduplicated 30fps-capable candidate formats (max 2 dims each)
        var seenDedupKeys = Set<FormatDedupKey>()
        var boundedAltFormats: [AVCaptureDevice.Format] = []
        for format in candidateFormatsForSession(on: device) {
            if probedFormats.contains(where: { $0 === format }) {
                continue
            }
            let dims = format.formatDescription.dimensions
            let maxPhotoPixels = format.supportedMaxPhotoDimensions.map { Int($0.width) * Int($0.height) }.max() ?? 0
            let key = FormatDedupKey(
                mediaSubType: CMFormatDescriptionGetMediaSubType(format.formatDescription),
                videoWidth: dims.width,
                videoHeight: dims.height,
                isVideoBinned: format.isVideoBinned,
                maxPhotoPixels: maxPhotoPixels
            )
            if seenDedupKeys.insert(key).inserted {
                boundedAltFormats.append(format)
                if boundedAltFormats.count >= 3 {
                    break
                }
            }
        }

        for altFormat in boundedAltFormats {
            probedFormats.append(altFormat)
            if let verified = probeFormat(altFormat, label: "alt", switchFormat: true, maxDimensionsToProbe: 2) {
                verifiedMaxBayerByLens[kind, default: [:]][preference] = .verified(verified)
                lastBayerDimensionProbeSummary = verified.probeSummary
                return (true, device.activeFormat !== initialActiveFormat || didChangeFormat)
            }
        }

        // Exhausted failure: restore fallback format before caching negative entry so device isn't stranded on Tier 2b altFormat
        let fallbackFormat = photoPresetFallbackFormat
            ?? candidateFormatsForSession(on: device).first
            ?? device.activeFormat
        let fallbackMaxPhoto = topCandidatePhotoDimension(for: fallbackFormat, preference: preference)
        if device.activeFormat !== fallbackFormat {
            session.beginConfiguration()
            configureDeviceAndPhotoOutputInTransaction(
                device: device,
                format: fallbackFormat,
                targetMaxPhotoDimensions: fallbackMaxPhoto,
                zoomFactor: 1.0
            )
            session.commitConfiguration()
            didChangeFormat = true
            _ = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)
        }

        let fallbackIndex = device.formats.firstIndex(where: { $0 === fallbackFormat }) ?? 0
        let fallbackSubType = CMFormatDescriptionGetMediaSubType(fallbackFormat.formatDescription)
        let fallbackCMDims = fallbackFormat.formatDescription.dimensions
        let fallbackDims = PixelDimensions(width: Int(fallbackCMDims.width), height: Int(fallbackCMDims.height))
        let summary = probeTrace.joined(separator: " ; ")

        verifiedMaxBayerByLens[kind, default: [:]][preference] = .unavailable(
            UnavailableBayerConfig(
                formatIndex: fallbackIndex,
                formatMediaSubType: fallbackSubType,
                formatDimensions: fallbackDims,
                maxPhotoDimensions: fallbackMaxPhoto,
                probeSummary: summary
            )
        )
        lastBayerDimensionProbeSummary = summary
        logger.warning("Bayer RAW probe exhausted bounded candidates for \(kind.rawValue): \(summary)")
        return (false, device.activeFormat !== initialActiveFormat || didChangeFormat)
    }

    private func reconcileMaxPhotoDimensionsForActiveLens(
        on device: AVCaptureDevice,
        lens: LensOption,
        preference: PhotoResolutionPreference,
        allowZoomRestore: Bool = true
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

        if case .unavailable(let unavailable) = verifiedMaxBayerByLens[kind]?[preference] {
            lastBayerDimensionProbeSummary = unavailable.probeSummary
            updatePhotoPipelineSnapshotOnSessionQueue()
            refreshTelemetryAndMetricsOnMainActor(
                device: device,
                lens: lens,
                preference: preference,
                swapCacheStatus: "UNAVAILABLE"
            )
            return
        }

        if case .verified(let cached) = verifiedMaxBayerByLens[kind]?[preference] {
            if currentOutDims == cached.maxPhotoDimensions &&
               activeSubType == cached.formatMediaSubType &&
               activeFmtDims == cached.formatDimensions {
                lastBayerDimensionProbeSummary = cached.probeSummary
                if !allowZoomRestore { return }
                if Double(device.videoZoomFactor) > 1.001 || device.isRampingVideoZoom ||
                   effectiveBayerRAWAvailable(on: device, lens: lens, preference: preference).hasBayer {
                    updatePhotoPipelineSnapshotOnSessionQueue()
                    refreshTelemetryAndMetricsOnMainActor(
                        device: device,
                        lens: lens,
                        preference: preference,
                        swapCacheStatus: "HIT"
                    )
                    return
                }
            }

            if let verifiedFmt = resolveVerifiedFormat(on: device, cached: cached) {
                let formatChanging = (verifiedFmt !== activeFmt)
                let replaceOutput = hasCapturedWithCurrentPhotoOutput
                session.beginConfiguration()
                if replaceOutput {
                    replacePhotoOutputInTransaction(
                        reason: "postCaptureResolutionReconcile(\(lens.displayName),\(preference.rawValue))"
                    )
                }
                configureDeviceAndPhotoOutputInTransaction(
                    device: device,
                    format: formatChanging ? verifiedFmt : nil,
                    targetMaxPhotoDimensions: cached.maxPhotoDimensions,
                    zoomFactor: allowZoomRestore ? lens.zoomFactor : 1.0
                )
                session.commitConfiguration()
                if replaceOutput {
                    observePhotoOutputRawFormats(photoOutput)
                }

                if formatChanging {
                    _ = finishReconciledFormatChange(on: device)
                }
                lastBayerDimensionProbeSummary = cached.probeSummary
                updatePhotoPipelineSnapshotOnSessionQueue()
                refreshTelemetryAndMetricsOnMainActor(
                    device: device,
                    lens: lens,
                    preference: preference,
                    swapCacheStatus: "HIT"
                )
                return
            }
        }

        // Uncached for (kind, preference): check at 1.0x zoom; skip reconfig if top candidate already active & Bayer passes
        let needsZoomReset = device.isRampingVideoZoom || abs(Double(device.videoZoomFactor) - 1.0) > 0.001
        let needsZoomRestore = allowZoomRestore && abs(Double(lens.zoomFactor) - 1.0) > 0.001
        if needsZoomReset {
            do {
                try resetZoomTo1x(on: device)
            } catch {
                logger.error("Failed to reset zoom during resolution reconcile: \(error.localizedDescription)")
            }
        }

        let topCandidate = topCandidatePhotoDimension(for: activeFmt, preference: preference)
        if let topCandidate, currentOutDims == topCandidate {
            let check = checkCurrentBayerDNGSupport()
            if case .selected(_, let fourCC) = check.decision {
                let fmtIndex = device.formats.firstIndex(where: { $0 === activeFmt }) ?? 0
                let summary = "reconcile[\(CapturePipeline.formatFourCC(activeSubType)) \(activeFmtDims.width)x\(activeFmtDims.height)]@\(topCandidate.width)x\(topCandidate.height)->OK(\(fourCC))"
                verifiedMaxBayerByLens[kind, default: [:]][preference] = .verified(
                    VerifiedBayerConfig(
                        formatIndex: fmtIndex,
                        formatMediaSubType: activeSubType,
                        formatDimensions: activeFmtDims,
                        maxPhotoDimensions: topCandidate,
                        bayerFourCC: fourCC,
                        probeSummary: summary
                    )
                )
                lastBayerDimensionProbeSummary = summary
                if needsZoomRestore {
                    restoreZoomIfNeeded(targetZoom: CGFloat(lens.zoomFactor), on: device, expectedLens: lens)
                }
                updatePhotoPipelineSnapshotOnSessionQueue()
                refreshTelemetryAndMetricsOnMainActor(
                    device: device,
                    lens: lens,
                    preference: preference,
                    swapCacheStatus: "MISS"
                )
                return
            }
        }

        if hasCapturedWithCurrentPhotoOutput {
            let topCandidate = topCandidatePhotoDimension(for: device.activeFormat, preference: preference)
            session.beginConfiguration()
            replacePhotoOutputInTransaction(
                reason: "postCaptureResolutionReconcile(\(lens.displayName),\(preference.rawValue))"
            )
            configureDeviceAndPhotoOutputInTransaction(
                device: device,
                format: nil,
                targetMaxPhotoDimensions: topCandidate,
                zoomFactor: 1.0
            )
            session.commitConfiguration()
            observePhotoOutputRawFormats(photoOutput)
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

        updatePhotoPipelineSnapshotOnSessionQueue()
        let finalStatus = negotiated.succeeded ? "MISS" : "UNAVAILABLE"
        refreshTelemetryAndMetricsOnMainActor(
            device: device,
            lens: lens,
            preference: preference,
            swapCacheStatus: finalStatus
        )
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

    private func updatePhotoPipelineSnapshotOnSessionQueue(requestID: Int? = nil) {
        let check = checkCurrentBayerDNGSupport()
        let proRAWEnabled = photoOutput.isAppleProRAWEnabled
        let formatDecision = check.decision

        let currentZoom = Double(currentDevice?.videoZoomFactor ?? 1.0)
        let isRampingWide: Bool
        if currentLens == .wide, let currentDevice,
           case .verified = verifiedMaxBayerByLens[.wide]?[resolutionPreference] {
            isRampingWide = isTrackingWideZoomRamp(on: currentDevice, rawFormatsAreEmpty: check.rawFormats.isEmpty)
        } else {
            isRampingWide = false
        }
        let isZoomedCropOrRamp = (currentLens == .sensorCrop && currentZoom > 1.001) || isRampingWide
        let verifiedWide: VerifiedBayerConfig? = {
            if case .verified(let config) = verifiedMaxBayerByLens[.wide]?[resolutionPreference] {
                return config
            }
            for entry in verifiedMaxBayerByLens[.wide]?.values ?? [:].values {
                if case .verified(let config) = entry {
                    return config
                }
            }
            return nil
        }()

        let bayerDesc: String
        switch formatDecision {
        case .selected(_, let fourCC):
            bayerDesc = fourCC
        case .unsupported(let reason):
            if isZoomedCropOrRamp && check.rawFormats.isEmpty,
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

        DispatchQueue.main.async { [weak self] in
            guard let self, let state = self.state else { return }
            if let requestID, requestID != self.currentLatestLensSwitchRequestID() { return }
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

        guard !needsPostCommitSyncForCurrentDevice,
              currentLensSwitchRequestID == currentLatestLensSwitchRequestID() else {
            runOnMain { [weak self] in
                self?.state?.lastCaptureError = "The lens is switching. Try again once it settles."
            }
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
            preference: resolutionPreference,
            allowZoomRestore: false
        )
        guard !device.isRampingVideoZoom, abs(Double(device.videoZoomFactor) - 1.0) < 0.001 else {
            abortWithZoomRestore("Device videoZoomFactor must remain 1.0 after dimension reconciliation.")
            return
        }

        // Bounded single-attempt recovery strictly before photoOutput.connection checks if verified 1.0x lens unexpectedly lost RAW types
        var check = checkCurrentBayerDNGSupport()
        if case .unsupported = check.decision,
           check.rawFormats.isEmpty,
           case .verified(let cached) = verifiedMaxBayerByLens[capturedLens.targetDeviceKind]?[resolutionPreference] {
            logger.warning("Unexpected empty rawFormats on verified lens \(capturedLens.displayName); attempting single photoOutput recovery.")
            let verifiedFmt = resolveVerifiedFormat(on: device, cached: cached)
            let formatChanging = (verifiedFmt != nil && verifiedFmt !== device.activeFormat)

            session.beginConfiguration()
            replacePhotoOutputInTransaction(reason: "preCaptureEmptyRawRecovery(\(capturedLens.displayName))")
            configureDeviceAndPhotoOutputInTransaction(
                device: device,
                format: formatChanging ? verifiedFmt : nil,
                targetMaxPhotoDimensions: cached.maxPhotoDimensions,
                zoomFactor: 1.0
            )
            session.commitConfiguration()

            observePhotoOutputRawFormats(photoOutput)
            if formatChanging {
                _ = finishReconciledFormatChange(on: device)
            } else {
                _ = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)
            }

            check = checkCurrentBayerDNGSupport()
            let postRecoveryTelemetry = buildTelemetryReport(
                device: device,
                configuredMaxDimensions: photoOutput.maxPhotoDimensions
            )
            let postRecoveryFormatSummary = buildActiveFormatSummary(device: device)
            if case .selected = check.decision {
                updatePhotoPipelineSnapshotOnSessionQueue()
                Task { @MainActor [weak self] in
                    guard let state = self?.state else { return }
                    state.lensWarning = nil
                    state.postToggleBayerRAWAvailable = true
                    state.activeFormatSummary = postRecoveryFormatSummary
                    state.debugTelemetry = postRecoveryTelemetry
                }
            } else {
                Task { @MainActor [weak self] in
                    guard let state = self?.state else { return }
                    state.activeFormatSummary = postRecoveryFormatSummary
                    state.debugTelemetry = postRecoveryTelemetry
                }
                abortWithZoomRestore("Bayer RAW unsupported on active lens/format")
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
                    let activeDevice = self.currentDevice ?? device
                    let postCaptureTelemetry = self.buildTelemetryReport(
                        device: activeDevice,
                        configuredMaxDimensions: self.photoOutput.maxPhotoDimensions
                    )
                    Task { @MainActor [weak self] in
                        self?.state?.debugTelemetry = postCaptureTelemetry
                    }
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
        hasCapturedWithCurrentPhotoOutput = true
        inFlightDelegates[captureID] = delegate
        updatePhotoPipelineSnapshotOnSessionQueue()
        let captureDispatchTelemetry = buildTelemetryReport(
            device: device,
            configuredMaxDimensions: photoOutput.maxPhotoDimensions
        )

        Task { @MainActor [weak self] in
            guard let self = self, let state = self.state else { return }
            self.activeCaptureIDs.insert(captureID)
            state.isCapturingPhoto = true
            state.lastCaptureError = nil
            state.suggestedFallbackDimensions = nil
            state.debugTelemetry = captureDispatchTelemetry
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
            logger.error("Failed to restore zoom factor: \(error.localizedDescription)")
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
            "Lens: \(currentLens.displayName) | Video Zoom Factor: \(zoomStr)",
            "Session Preset: \(session.sessionPreset.rawValue)",
            "PhotoOutput Resets: \(photoOutputResetCount) (last: \(lastPhotoOutputResetReason)) | hasCapturedSinceReset: \(hasCapturedWithCurrentPhotoOutput)",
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
