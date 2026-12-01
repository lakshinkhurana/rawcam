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
    public var isInitialSetup: Bool = false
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
    private var formatCache: DeviceFormatCache?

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
    @MainActor private var activeCaptureIDs: Set<Int64> = []

    public init() {
        registerNotifications()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        isoObservation?.invalidate()
        durationObservation?.invalidate()
        pendingFlushWorkItem?.cancel()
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
                self.stopUIFrameCounter()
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

    // MARK: - Manual Exposure Control

    public func setAutoExposure() {
        let updateState: @MainActor () -> Void = { [weak self] in
            guard let self = self, let state = self.state else { return }
            state.exposureMode = .auto
            state.targetISO = ExposureModel.clampISO(state.liveISO, limits: state.exposureLimits)
            state.targetDurationSeconds = ExposureModel.clampDurationSeconds(
                state.liveDurationSeconds,
                limits: state.exposureLimits
            )
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(updateState)
        } else {
            Task { @MainActor in
                updateState()
            }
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
                    let targetDuration = CMTime(value: 1, timescale: 30)
                    if CMTimeCompare(device.activeVideoMinFrameDuration, targetDuration) != 0 ||
                       CMTimeCompare(device.activeVideoMaxFrameDuration, targetDuration) != 0 {
                        let supports30 = device.activeFormat.videoSupportedFrameRateRanges.contains {
                            $0.minFrameRate <= 30.01 && $0.maxFrameRate >= 29.99
                        }
                        if supports30 {
                            device.activeVideoMinFrameDuration = targetDuration
                            device.activeVideoMaxFrameDuration = targetDuration
                        }
                    }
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
        let updateState: @MainActor () -> Void = { [weak self] in
            self?.state?.isDiagnosticVideoHDRAndGTMEnabled = enabled
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(updateState)
        } else {
            Task { @MainActor in
                updateState()
            }
        }

        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.isDiagnosticVideoHDRAndGTMEnabled = enabled
            guard self.isConfigured, let device = self.currentDevice else { return }

            let confirmation = self.applyVideoHDRAndToneMapping(to: device, enabled: enabled)
            let currentISO = device.iso
            let currentDuration = CMTimeGetSeconds(device.exposureDuration)
            let targetOffset = device.exposureTargetOffset

            Task { @MainActor [weak self] in
                guard let self = self, let state = self.state else { return }
                state.isDiagnosticVideoHDRAndGTMEnabled = enabled
                state.isVideoHDREnabled = confirmation.isVideoHDREnabled
                state.isGlobalToneMappingEnabled = confirmation.isGlobalToneMappingEnabled
                state.postToggleBayerRAWAvailable = confirmation.hasBayerRAW
                state.lastReadbackMinDuration = confirmation.minDurationString
                state.lastReadbackMaxDuration = confirmation.maxDurationString
                state.exposureTargetOffset = targetOffset
                state.liveISO = currentISO
                state.liveDurationSeconds = currentDuration
                state.readbackISO = currentISO
                state.readbackDurationSeconds = currentDuration
            }
        }
    }

    public func setManualExposure(iso: Float, durationSeconds: Double) {
        let updateState: @MainActor () -> Void = { [weak self] in
            guard let self = self, let state = self.state else { return }
            state.exposureMode = .manual
            state.targetISO = ExposureModel.clampISO(iso, limits: state.exposureLimits)
            state.targetDurationSeconds = ExposureModel.clampDurationSeconds(
                durationSeconds,
                limits: state.exposureLimits
            )
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(updateState)
        } else {
            Task { @MainActor in
                updateState()
            }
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

            let targetDuration = CMTime(value: 1, timescale: 30)
            if CMTimeCompare(device.activeVideoMinFrameDuration, targetDuration) != 0 ||
               CMTimeCompare(device.activeVideoMaxFrameDuration, targetDuration) != 0 {
                let supports30 = format.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= 30.01 && $0.maxFrameRate >= 29.99
                }
                if supports30 {
                    device.activeVideoMinFrameDuration = targetDuration
                    device.activeVideoMaxFrameDuration = targetDuration
                }
            }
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

        // 3. Apply pre-cached optimal format directly in atomic block (ZERO runtime format probing)
        var warningMessage: String? = nil
        if let cachedEntry = formatCache?.entry(for: option.targetDeviceKind),
           let matchingFormat = targetDevice.formats.first(where: {
               let d = $0.formatDescription.dimensions
               return Int(d.width) == cachedEntry.formatDimensions.width && Int(d.height) == cachedEntry.formatDimensions.height
           }) {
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
                let targetZoom = option.zoomFactor
                let clampedZoom = min(max(targetZoom, targetDevice.minAvailableVideoZoomFactor), targetDevice.maxAvailableVideoZoomFactor)
                targetDevice.videoZoomFactor = clampedZoom
                targetDevice.unlockForConfiguration()
            } catch {
                logger.error("Failed to configure target device in atomic block: \(error.localizedDescription)")
            }

            if let maxDim = matchingFormat.supportedMaxPhotoDimensions.first(where: {
                Int($0.width) == cachedEntry.maxPhotoDimensions.width && Int($0.height) == cachedEntry.maxPhotoDimensions.height
            }) ?? matchingFormat.supportedMaxPhotoDimensions.max(by: { ($0.width * $0.height) < ($1.width * $1.height) }) {
                photoOutput.maxPhotoDimensions = maxDim
            }

            if !cachedEntry.hasBayerRAW {
                warningMessage = "⚠️ No Bayer RAW"
            }
        } else {
            // Fallback if cache missing
            do {
                try targetDevice.lockForConfiguration()
                let targetZoom = option.zoomFactor
                let clampedZoom = min(max(targetZoom, targetDevice.minAvailableVideoZoomFactor), targetDevice.maxAvailableVideoZoomFactor)
                targetDevice.videoZoomFactor = clampedZoom
                targetDevice.unlockForConfiguration()
            } catch {
                logger.error("Failed to reset zoom on target device: \(error.localizedDescription)")
            }
        }

        photoOutput.isAppleProRAWEnabled = false
        if let photoConnection = photoOutput.connection(with: .video),
           photoConnection.isVideoRotationAngleSupported(90) {
            photoConnection.videoRotationAngle = 90
        }

        // EXACTLY ONE commitConfiguration() for the entire physical swap!
        session.commitConfiguration()
        let reconfigMs = (CACurrentMediaTime() - startReconfig) * 1000.0

        // Arm strictly POST-COMMIT:
        cameraFrameCounter.setPendingSwap(token: swapToken, tapTimestamp: tapTimestamp, option: option)
        updatePhotoPipelineSnapshotOnSessionQueue()

        // 4. Post-commit Video HDR / GTM toggle + 4 mandatory confirmations (HDR, GTM, Bayer RAW, 1/30s lock)
        let pipelineConfirmation = applyVideoHDRAndToneMapping(
            to: targetDevice,
            enabled: isDiagnosticVideoHDRAndGTMEnabled
        )
        let minStr = pipelineConfirmation.minDurationString
        let maxStr = pipelineConfirmation.maxDurationString
        let aperture = targetDevice.lensAperture
        let apertureStr = ExposureModel.formatAperture(aperture)
        let newLimits = makeExposureLimits(from: targetDevice.activeFormat)
        currentLens = option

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

        let postSwapISO = targetDevice.iso
        let postSwapDuration = CMTimeGetSeconds(targetDevice.exposureDuration)
        let postSwapOffset = targetDevice.exposureTargetOffset

        Task { @MainActor in
            guard let state = self.state else { return }
            state.rawApertureValue = aperture
            state.currentAperture = apertureStr
            state.exposureLimits = newLimits
            state.lensWarning = warningMessage
            state.lastSessionReconfigMs = reconfigMs
            state.lastReadbackMinDuration = minStr
            state.lastReadbackMaxDuration = maxStr
            state.isVideoHDREnabled = pipelineConfirmation.isVideoHDREnabled
            state.isGlobalToneMappingEnabled = pipelineConfirmation.isGlobalToneMappingEnabled
            state.postToggleBayerRAWAvailable = pipelineConfirmation.hasBayerRAW
            state.exposureTargetOffset = postSwapOffset
            state.liveISO = postSwapISO
            state.liveDurationSeconds = postSwapDuration
            if state.exposureMode == .manual {
                state.targetISO = ExposureModel.clampISO(state.targetISO, limits: newLimits)
                state.targetDurationSeconds = ExposureModel.clampDurationSeconds(
                    state.targetDurationSeconds,
                    limits: newLimits
                )
            } else {
                state.readbackISO = postSwapISO
                state.readbackDurationSeconds = postSwapDuration
                state.targetISO = ExposureModel.clampISO(postSwapISO, limits: newLimits)
                state.targetDurationSeconds = ExposureModel.clampDurationSeconds(
                    postSwapDuration,
                    limits: newLimits
                )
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

        // Persistent format cache check & one-time setup sweep
        let cacheKey = computeCacheKey()
        let cached = loadFormatCache(for: cacheKey)
        let needsSetup = cached == nil ||
            cached?.entry(for: .wide) == nil ||
            (ultraWideDevice != nil && cached?.entry(for: .ultraWide) == nil) ||
            (telephotoDevice != nil && cached?.entry(for: .telephoto) == nil)

        if needsSetup {
            logger.info("Persistent format cache missing or incomplete for key '\(cacheKey)'. Running initial setup sweep...")
            Task { @MainActor in
                self.state?.isInitialSetup = true
            }

            session.beginConfiguration()
            if !session.outputs.contains(photoOutput) && session.canAddOutput(photoOutput) {
                session.addOutput(photoOutput)
            }
            photoOutput.isAppleProRAWEnabled = false
            session.commitConfiguration()

            var entries: [String: FormatCacheEntry] = [:]
            let camerasToProbe: [(DeviceKind, AVCaptureDevice?)] = [
                (.wide, wideDevice),
                (.ultraWide, ultraWideDevice),
                (.telephoto, telephotoDevice)
            ]

            for (kind, device) in camerasToProbe {
                guard let device = device else { continue }
                do {
                    let probeInput = try AVCaptureDeviceInput(device: device)
                    session.beginConfiguration()
                    session.sessionPreset = .photo
                    if session.canAddInput(probeInput) {
                        session.addInput(probeInput)
                    }
                    session.commitConfiguration()

                    let candidates = device.formats.enumerated().map { index, format in
                        makeFormatDescriptor(from: format, id: "\(kind.rawValue)_\(index)")
                    }
                    let decision = selectOptimalFormat(candidates: candidates)
                    switch decision {
                    case .selected(let descriptor):
                        let maxPhoto = descriptor.supportedMaxPhotoDimensions.max(by: { $0.pixelCount < $1.pixelCount }) ?? descriptor.dimensions
                        entries[kind.rawValue] = FormatCacheEntry(
                            deviceKind: kind,
                            formatDimensions: descriptor.dimensions,
                            maxPhotoDimensions: maxPhoto,
                            hasBayerRAW: descriptor.hasBayerRAW
                        )
                    case .unsupported:
                        let dims = PixelDimensions(width: Int(device.activeFormat.formatDescription.dimensions.width), height: Int(device.activeFormat.formatDescription.dimensions.height))
                        let maxPhoto = device.activeFormat.supportedMaxPhotoDimensions.map { PixelDimensions(width: Int($0.width), height: Int($0.height)) }.max(by: { $0.pixelCount < $1.pixelCount }) ?? dims
                        entries[kind.rawValue] = FormatCacheEntry(
                            deviceKind: kind,
                            formatDimensions: dims,
                            maxPhotoDimensions: maxPhoto,
                            hasBayerRAW: false
                        )
                    }

                    session.beginConfiguration()
                    session.removeInput(probeInput)
                    session.commitConfiguration()
                } catch {
                    logger.error("Failed probing device for kind \(kind.rawValue): \(error.localizedDescription)")
                }
            }

            let newCache = DeviceFormatCache(cacheKey: cacheKey, entries: entries)
            saveFormatCache(newCache)
            self.formatCache = newCache

            Task { @MainActor in
                self.state?.isInitialSetup = false
            }
        } else {
            self.formatCache = cached
            logger.info("Loaded valid persistent format cache for key '\(cacheKey)'. Zero startup probing.")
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

            if let cachedWide = formatCache?.entry(for: .wide),
               let matchingFormat = wide.formats.first(where: {
                   let d = $0.formatDescription.dimensions
                   return Int(d.width) == cachedWide.formatDimensions.width && Int(d.height) == cachedWide.formatDimensions.height
               }) {
                try wide.lockForConfiguration()
                wide.activeFormat = matchingFormat
                let supports30 = matchingFormat.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= 30.01 && $0.maxFrameRate >= 29.99
                }
                if supports30 {
                    wide.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
                    wide.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
                }
                wide.videoZoomFactor = 1.0
                wide.unlockForConfiguration()

                if let maxDim = matchingFormat.supportedMaxPhotoDimensions.first(where: {
                    Int($0.width) == cachedWide.maxPhotoDimensions.width && Int($0.height) == cachedWide.maxPhotoDimensions.height
                }) ?? matchingFormat.supportedMaxPhotoDimensions.max(by: { ($0.width * $0.height) < ($1.width * $1.height) }) {
                    photoOutput.maxPhotoDimensions = maxDim
                }
            } else {
                let supports30 = wide.activeFormat.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= 30.01 && $0.maxFrameRate >= 29.99
                }
                if supports30 {
                    try wide.lockForConfiguration()
                    wide.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
                    wide.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
                    wide.unlockForConfiguration()
                }
                if let maxDim = wide.activeFormat.supportedMaxPhotoDimensions.max(by: { ($0.width * $0.height) < ($1.width * $1.height) }) {
                    photoOutput.maxPhotoDimensions = maxDim
                }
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
        } catch {
            logger.error("Failed to setup initial wide input: \(error.localizedDescription)")
            let errText = "Error setting up wide input: \(error.localizedDescription)"
            Task { @MainActor in
                self.state?.debugTelemetry = errText
            }
            return
        }

        // Post-commit Video HDR / GTM toggle + 4 mandatory confirmations (HDR, GTM, Bayer RAW, 1/30s lock)
        let pipelineConfirmation = applyVideoHDRAndToneMapping(
            to: wide,
            enabled: isDiagnosticVideoHDRAndGTMEnabled
        )
        let initialMinStr = pipelineConfirmation.minDurationString
        let initialMaxStr = pipelineConfirmation.maxDurationString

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

        // Build available lenses list
        var lenses: [LensOption] = []
        if ultraWideDevice != nil { lenses.append(.ultraWide) }
        lenses.append(.wide)
        lenses.append(.sensorCrop)
        if telephotoDevice != nil { lenses.append(.telephoto(factor: telephotoFactor)) }

        let aperture = wide.lensAperture
        let apertureStr = ExposureModel.formatAperture(aperture)
        let initialLimits = makeExposureLimits(from: wide.activeFormat)
        let initialISO = wide.iso
        let initialDuration = CMTimeGetSeconds(wide.exposureDuration)
        let initialOffset = wide.exposureTargetOffset
        if !isManualExposureActive {
            queuedTargetISO = ExposureModel.clampISO(initialISO, limits: initialLimits)
            queuedTargetDurationSeconds = ExposureModel.clampDurationSeconds(initialDuration, limits: initialLimits)
        }

        attachExposureObservers(to: wide)

        let telemetry = buildTelemetryReport(
            device: wide,
            descriptor: probeADescriptor,
            configuredMaxDimensions: photoOutput.maxPhotoDimensions
        )

        logger.info("\n\(telemetry)")

        Task { @MainActor in
            guard let state = self.state else { return }
            state.availableLenses = lenses
            state.rawApertureValue = aperture
            state.currentAperture = apertureStr
            state.exposureLimits = initialLimits
            state.liveISO = initialISO
            state.liveDurationSeconds = initialDuration
            state.readbackISO = initialISO
            state.readbackDurationSeconds = initialDuration
            state.exposureTargetOffset = initialOffset
            state.isVideoHDREnabled = pipelineConfirmation.isVideoHDREnabled
            state.isGlobalToneMappingEnabled = pipelineConfirmation.isGlobalToneMappingEnabled
            state.postToggleBayerRAWAvailable = pipelineConfirmation.hasBayerRAW
            if state.exposureMode == .auto {
                state.targetISO = ExposureModel.clampISO(initialISO, limits: initialLimits)
                state.targetDurationSeconds = ExposureModel.clampDurationSeconds(
                    initialDuration,
                    limits: initialLimits
                )
            }
            state.debugTelemetry = telemetry
            state.lastReadbackMinDuration = initialMinStr
            state.lastReadbackMaxDuration = initialMaxStr
        }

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
                self.pendingCaptureAspectRatio = nil
                self.isCaptureInFlight = false
                self.inFlightDelegates.removeAll()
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
        descriptor: FormatDescriptor,
        configuredMaxDimensions: CMVideoDimensions
    ) -> String {
        var report = "=== RawCam Hardware Telemetry ===\n"
        report += "Device: \(device.localizedName) (\(device.deviceType.rawValue))\n"
        report += "Physical Aperture: ƒ/\(String(format: "%.1f", device.lensAperture))\n\n"

        report += "[Active Sensor Dimensions]\n"
        report += "Video: \(descriptor.dimensions.width) x \(descriptor.dimensions.height)\n"
        report += "Max Frame Rate: \(descriptor.maxFrameRate) fps (Locked to 30 fps)\n"
        report += "Frame Duration Read-back: Min \(formatCMTime(device.activeVideoMinFrameDuration)), Max \(formatCMTime(device.activeVideoMaxFrameDuration))\n"
        report += "Configured Max Photo Dimensions: \(configuredMaxDimensions.width) x \(configuredMaxDimensions.height)\n"
        report += "Available RAW Formats (\(descriptor.rawFormats.count)):\n"
        for fmt in descriptor.rawFormats {
            let isBayer = descriptor.bayerRawFormats.contains(fmt)
            report += "  - \(formatFourCC(fmt)) | True Bayer: \(isBayer)\n"
        }
        report += "Has Bayer RAW: \(descriptor.hasBayerRAW)\n"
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

    private func formatFourCC(_ code: UInt32) -> String {
        CapturePipeline.formatFourCC(code)
    }

    // MARK: - True Bayer RAW Capture Pipeline (Brief 005)

    public func setPhotoResolutionPreference(_ preference: PhotoResolutionPreference) {
        let updateState: @MainActor () -> Void = { [weak self] in
            guard let self = self, let state = self.state else { return }
            state.resolutionPreference = preference
            if preference == .standard12MP {
                state.suggestedFallbackDimensions = nil
            }
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(updateState)
        } else {
            Task { @MainActor in
                updateState()
            }
        }

        sessionQueue.async { [weak self] in
            self?.resolutionPreference = preference
        }
    }

    public func capturePhoto() {
        let readAspectAndAuth: @MainActor () -> Void = { [weak self] in
            guard let self = self else { return }
            let aspectRatio = self.state?.selectedAspectRatio ?? .photo4x3
            self.handleCaptureAuthorizationAndDispatch(aspectRatio: aspectRatio)
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(readAspectAndAuth)
        } else {
            Task { @MainActor in
                readAspectAndAuth()
            }
        }
    }

    public func retryLastCaptureAt12MP() {
        let triggerRetry: @MainActor () -> Void = { [weak self] in
            guard let self = self else { return }
            self.state?.lastCaptureError = nil
            self.state?.suggestedFallbackDimensions = nil
            self.setPhotoResolutionPreference(.standard12MP)
            self.capturePhoto()
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(triggerRetry)
        } else {
            Task { @MainActor in
                triggerRetry()
            }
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

    private func updatePhotoPipelineSnapshotOnSessionQueue() {
        if photoOutput.isAppleProRAWEnabled {
            photoOutput.isAppleProRAWEnabled = false
        }
        let proRAWEnabled = photoOutput.isAppleProRAWEnabled
        let rawFormats = photoOutput.availableRawPhotoPixelFormatTypes
        let bayerFormats = rawFormats.filter {
            AVCapturePhotoOutput.isBayerRAWPixelFormat($0) &&
            !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
        }
        let dngSupported: [UInt32] = photoOutput.availableRawPhotoFileTypes.contains(.dng)
            ? photoOutput.supportedRawPhotoPixelFormatTypes(for: .dng)
            : []
        let formatDecision = CapturePipeline.selectBayerRawPixelFormat(
            bayerFormats: bayerFormats,
            dngSupportedFormats: dngSupported
        )
        let bayerDesc: String
        switch formatDecision {
        case .selected(_, let fourCC):
            bayerDesc = fourCC
        case .unsupported(let reason):
            bayerDesc = "Unsupported (\(reason))"
        }

        let maxDims = photoOutput.maxPhotoDimensions
        let dimsString = "\(maxDims.width)x\(maxDims.height)"
        let conn = photoOutput.connection(with: .video)
        let angle = Double(conn?.videoRotationAngle ?? 0.0)
        let scale = Double(conn?.videoScaleAndCropFactor ?? 1.0)

        Task { @MainActor [weak self] in
            guard let state = self?.state else { return }
            state.isAppleProRAWEnabled = proRAWEnabled
            state.activeBayerFormatDescription = bayerDesc
            state.configuredPhotoMaxDimensions = dimsString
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
              let photoConnection = photoOutput.connection(with: .video),
              photoConnection.isActive,
              photoConnection.isEnabled else {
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

        if photoConnection.isVideoRotationAngleSupported(90) &&
           abs(Double(photoConnection.videoRotationAngle) - 90.0) > 0.5 {
            photoConnection.videoRotationAngle = 90
        }

        let scaleAndCrop = Double(photoConnection.videoScaleAndCropFactor)
        guard abs(scaleAndCrop - 1.0) < 0.001 else {
            surfacePreCaptureError("Cannot capture Bayer RAW with videoScaleAndCropFactor=\(scaleAndCrop).")
            return
        }

        let rawFormats = photoOutput.availableRawPhotoPixelFormatTypes
        let bayerFormats = rawFormats.filter {
            AVCapturePhotoOutput.isBayerRAWPixelFormat($0) &&
            !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
        }
        let dngSupported: [UInt32] = photoOutput.availableRawPhotoFileTypes.contains(.dng)
            ? photoOutput.supportedRawPhotoPixelFormatTypes(for: .dng)
            : []

        let formatDecision = CapturePipeline.selectBayerRawPixelFormat(
            bayerFormats: bayerFormats,
            dngSupportedFormats: dngSupported
        )
        guard case .selected(let bayerPixelFormat, let fourCC) = formatDecision else {
            if case .unsupported(let reason) = formatDecision {
                logger.error("Bayer RAW unsupported: \(reason)")
            }
            surfacePreCaptureError("Bayer RAW unsupported on active lens/format")
            return
        }

        let supportedCM = device.activeFormat.supportedMaxPhotoDimensions
        let supportedPixels = supportedCM.map { PixelDimensions(width: Int($0.width), height: Int($0.height)) }
        let outputMax = photoOutput.maxPhotoDimensions
        let boundedPixels = supportedPixels.filter {
            $0.width <= Int(outputMax.width) && $0.height <= Int(outputMax.height)
        }
        let selectionPool = boundedPixels.isEmpty ? supportedPixels : boundedPixels

        guard let targetDecision = CapturePipeline.selectTargetPhotoDimensions(
            supported: selectionPool,
            preference: resolutionPreference
        ) else {
            surfacePreCaptureError("No supported photo dimensions available on active format.")
            return
        }

        let targetDims = targetDecision.dimensions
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

        let savedZoom = device.videoZoomFactor
        let isRamping = device.isRampingVideoZoom
        let logicalZoom = Double(currentLens.zoomFactor)
        let capturedLens = currentLens
        let targetRestoreZoom = CGFloat(capturedLens.zoomFactor)
        let needsPreCaptureZoomReset = isRamping || abs(Double(savedZoom) - 1.0) > 0.001
        let needsPostCaptureZoomRestore = abs(Double(targetRestoreZoom) - 1.0) > 0.001

        if needsPreCaptureZoomReset {
            do {
                try device.lockForConfiguration()
                device.cancelVideoZoomRamp()
                device.videoZoomFactor = 1.0
                device.unlockForConfiguration()
            } catch {
                surfacePreCaptureError("Failed to reset 2x zoom before Bayer RAW capture: \(error.localizedDescription)")
                return
            }
        }

        guard !device.isRampingVideoZoom, abs(Double(device.videoZoomFactor) - 1.0) < 0.001 else {
            if needsPostCaptureZoomRestore {
                restoreZoomIfNeeded(targetZoom: targetRestoreZoom, on: device, expectedLens: capturedLens)
            }
            surfacePreCaptureError("Device videoZoomFactor must be 1.0 for Bayer RAW capture.")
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

    private func surfacePreCaptureError(_ message: String) {
        logger.error("\(message)")
        updatePhotoPipelineSnapshotOnSessionQueue()
        Task { @MainActor [weak self] in
            guard let self = self, let state = self.state else { return }
            state.isCapturingPhoto = !self.activeCaptureIDs.isEmpty
            state.lastCaptureError = message
            state.captureDiagnosticsLog = "Pre-capture check failed: \(message)"
        }
    }

    private func computeCacheKey() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machineMirror = Mirror(reflecting: systemInfo.machine)
        let identifier = machineMirror.children.reduce("") { identifier, element in
            guard let value = element.value as? Int8, value != 0 else { return identifier }
            return identifier + String(UnicodeScalar(UInt8(value)))
        }
        let deviceModel = identifier.isEmpty ? UIDevice.current.model : identifier
        let osVersion = UIDevice.current.systemVersion
        return "\(deviceModel)_\(osVersion)"
    }

    private func loadFormatCache(for key: String) -> DeviceFormatCache? {
        guard let data = UserDefaults.standard.data(forKey: "RawCam.DeviceFormatCache"),
              let cache = try? JSONDecoder().decode(DeviceFormatCache.self, from: data),
              cache.cacheKey == key else {
            return nil
        }
        return cache
    }

    private func saveFormatCache(_ cache: DeviceFormatCache) {
        if let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: "RawCam.DeviceFormatCache")
        }
    }
}
#endif
