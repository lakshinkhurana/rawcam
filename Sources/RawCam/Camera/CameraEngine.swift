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
    public var whiteBalanceAutoSupported = false
    public var whiteBalanceManualSupported = false
    public var whiteBalanceMode = "Unavailable"
    public var whiteBalanceTemperature: Float = 5000
    public var focusAutoSupported = false
    public var focusManualSupported = false
    public var focusMode = "Unavailable"
    public var focusPosition: Float = 0.5
    public var whiteBalancePending = false
    public var focusPending = false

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
    public var diagnosticArmed = false
    public var diagnosticStatus = "Arm a capture on Wide 1x or 2x."
    public var diagnostic1xFiles: [URL] = []
    public var diagnostic2xFiles: [URL] = []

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
    let minDurationString: String
    let maxDurationString: String
}

private struct BayerConfiguration: Equatable {
    let preset: AVCaptureSession.Preset
    let formatIndex: Int
    let formatMediaSubType: FourCharCode
    let formatDimensions: PixelDimensions
    let maxPhotoDimensions: PixelDimensions
}

private struct BayerCacheEntry {
    let configuration: BayerConfiguration
    let verified: Bool

    var cacheStatusLabel: String { verified ? "HIT" : "UNAVAILABLE" }
}

private struct BayerCheck {
    var decision: BayerFormatDecision
    let rawFormats: [UInt32]
    let fileTypes: [AVFileType]
    let dngSupported: [UInt32]

    var isSupported: Bool {
        if case .selected = decision { return true }
        return false
    }
}

fileprivate struct CameraSetupIntent: Equatable, Sendable {
    var lensRequestID = 0
    var preference: PhotoResolutionPreference = .maxSupported48MP
    var preferenceRevision = 0
}

public struct ManualControlToken: Sendable {
    fileprivate let intent: CameraSetupIntent
    fileprivate let epoch: Int
}

private struct BayerRecovery {
    let preferenceRevision: Int
    var waited = false
    var negotiatedOutputs: Set<ObjectIdentifier> = []
    var replacementAttempted = false
    var fallbackToRestore: BayerConfiguration?
    var configuration: BayerConfiguration?
    var latest1xCheck: BayerCheck?
    var hadLiveSuccess = false
    var exhausted = false
    var trace: [String] = []
}

private struct PendingLensSetup {
    var tapTimestamp: Double
    var hasActiveTransitionMask: Bool
    let reconfigMs: Double
    var cacheStatus: String
    let replacementAttempted: Bool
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
    private let diagnosticQueue = DispatchQueue(label: "com.rawcam.diagnostic", qos: .utility)
    private var diagnosticArmed = false
    private var diagnosticArmedGeneration = 0
    @MainActor private var diagnosticGeneration = 0
    @MainActor private var diagnosticCleanupError: String?
    @MainActor private var activeDiagnosticShares: Set<URL> = []
    @MainActor private var pendingDiagnosticCleanup: Set<URL> = []

    public let session = AVCaptureSession()
    public private(set) var photoOutput = AVCapturePhotoOutput()
    public let videoDataOutput = AVCaptureVideoDataOutput()

    private let cameraFrameCounter = CameraFrameCounter()
    private let uiFrameCounter = UIFrameCounter()

    private weak var state: CameraState?
    private var isConfigured: Bool = false
    private var shouldBeRunning: Bool = false
    private let lensSwitchLock = NSLock()
    private var latestSetupIntent = CameraSetupIntent()
    private var manualControlEpoch = 0
    private var nextFirstFrameToken = 0
    private var armedFirstFrame: (token: Int, intent: CameraSetupIntent, tapTimestamp: Double)?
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
    private var pendingLensSetup: PendingLensSetup?
    private var whiteBalanceGeneration = 0
    private var focusGeneration = 0
    private var whiteBalanceInFlight = false
    private var focusInFlight = false
    private var whiteBalanceInFlightRequestID: Int?
    private var focusInFlightRequestID: Int?
    @MainActor private var whiteBalanceRequestID = 0
    @MainActor private var focusRequestID = 0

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
    private var bayerCache: [DeviceKind: [PhotoResolutionPreference: BayerCacheEntry]] = [:]
    private var bayerRecovery = BayerRecovery(preferenceRevision: 0)
    private var hasCapturedWithCurrentPhotoOutput: Bool = false
    private var isNegotiatingBayerDimensions: Bool = false
    private var photoOutputResetCount: Int = 0
    private var lastPhotoOutputResetReason: String = "none"
    private var rawFormatsObserver: PhotoOutputRawFormatsObserver?
    @MainActor private var activeCaptureIDs: Set<Int64> = []

    public init() {
        diagnosticQueue.async { [weak self] in
            let root = FileManager.default.temporaryDirectory
            do {
                let urls = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                for url in urls where url.lastPathComponent.hasPrefix("RawCam-diagnostic-") {
                    try FileManager.default.removeItem(at: url)
                }
            } catch {
                let message = "Diagnostic cleanup failed: \(error.localizedDescription)"
                self?.runOnMain { [weak self] in
                    self?.diagnosticCleanupError = message
                    self?.state?.diagnosticStatus = message
                }
            }
        }
        registerNotifications()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        rawFormatsObserver?.detach()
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
        if let diagnosticCleanupError { state.diagnosticStatus = diagnosticCleanupError }
        refreshPhotoAuthorizationState()

        cameraFrameCounter.setUpdateHandler { [weak self] fps in
            Task { @MainActor in
                self?.state?.cameraFPS = fps
            }
        }

        cameraFrameCounter.setFirstFrameHandler { [weak self] token, option, tapToFirstFrameMs in
            Task { @MainActor [weak self] in
                guard let self,
                      self.lensRequestForFirstFrame(token: token) == self.activeTransitionRequestID else { return }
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
                if isRunningNow, let device = self.currentDevice {
                    self.refreshManualControls(on: device, intent: self.currentSetupIntent())
                }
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
        invalidateManualInteractions()
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.shouldBeRunning = false
            self.cancelManualApplications()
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

    public func manualControlToken() -> ManualControlToken {
        lensSwitchLock.lock()
        defer { lensSwitchLock.unlock() }
        return ManualControlToken(intent: latestSetupIntent, epoch: manualControlEpoch)
    }

    private func invalidateManualInteractions() {
        lensSwitchLock.lock()
        manualControlEpoch += 1
        lensSwitchLock.unlock()
    }

    private func cancelManualApplications() {
        let wbRequest = whiteBalanceInFlightRequestID
        let focusRequest = focusInFlightRequestID
        whiteBalanceGeneration += 1
        focusGeneration += 1
        whiteBalanceInFlight = false
        focusInFlight = false
        whiteBalanceInFlightRequestID = nil
        focusInFlightRequestID = nil
        runOnMain { [weak self] in
            guard let self else { return }
            if let wbRequest, self.whiteBalanceRequestID == wbRequest { self.state?.whiteBalancePending = false }
            if let focusRequest, self.focusRequestID == focusRequest { self.state?.focusPending = false }
        }
    }

    private func acceptsManualControl(_ token: ManualControlToken, on device: AVCaptureDevice) -> Bool {
        let current = manualControlToken()
        return token.intent == current.intent && token.epoch == current.epoch &&
            isConfigured && shouldBeRunning && session.isRunning && !session.isInterrupted &&
            pendingLensSetup == nil && !isCaptureInFlight && !isNegotiatingBayerDimensions &&
            bayerRecovery.preferenceRevision == token.intent.preferenceRevision &&
            ownsSetup(token.intent, device: device, output: photoOutput)
    }

    private func refreshManualControls(on device: AVCaptureDevice, intent: CameraSetupIntent) {
        guard ownsSetup(intent, device: device, output: photoOutput) else { return }
        let wbAuto = device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance)
        let wbManual = device.isWhiteBalanceModeSupported(.locked) && device.isLockingWhiteBalanceWithCustomDeviceGainsSupported
        let focusAuto = device.isFocusModeSupported(.continuousAutoFocus)
        let focusManual = device.isFocusModeSupported(.locked) && device.isLockingFocusWithCustomLensPositionSupported
        let wbMode = device.whiteBalanceMode == .continuousAutoWhiteBalance ? "Auto" : device.whiteBalanceMode == .locked ? "Manual" : "Other"
        let focusMode = device.focusMode == .continuousAutoFocus ? "Auto" : device.focusMode == .locked ? "Manual" : "Other"
        let temperature = device.temperatureAndTintValues(for: device.deviceWhiteBalanceGains).temperature
        let position = device.lensPosition
        DispatchQueue.main.async { [weak self] in
            guard let self, let state = self.state, intent == self.currentSetupIntent() else { return }
            state.whiteBalanceAutoSupported = wbAuto
            state.whiteBalanceManualSupported = wbManual
            state.whiteBalanceMode = wbMode
            if temperature.isFinite { state.whiteBalanceTemperature = temperature }
            state.focusAutoSupported = focusAuto
            state.focusManualSupported = focusManual
            state.focusMode = focusMode
            if position.isFinite { state.focusPosition = position }
        }
    }

    @MainActor public func setWhiteBalance(temperature: Float?, manual: Bool = false, token: ManualControlToken? = nil) {
        guard state?.whiteBalancePending != true else { return }
        whiteBalanceRequestID += 1
        let requestID = whiteBalanceRequestID
        state?.whiteBalancePending = true
        let token = token ?? manualControlToken()
        let intent = token.intent
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let device = self.currentDevice, self.acceptsManualControl(token, on: device) else {
                self.runOnMain { [weak self] in
                    guard let self, self.whiteBalanceRequestID == requestID else { return }
                    self.state?.whiteBalancePending = false
                }
                return
            }
            self.whiteBalanceGeneration += 1
            let generation = self.whiteBalanceGeneration
            var awaitingCompletion = false
            defer {
                if !awaitingCompletion {
                    self.runOnMain { [weak self] in
                        guard let self, self.whiteBalanceRequestID == requestID else { return }
                        self.state?.whiteBalancePending = false
                    }
                }
            }
            do {
                if manual || temperature != nil {
                    let temperature = temperature ?? device.temperatureAndTintValues(for: device.deviceWhiteBalanceGains).temperature
                    guard temperature.isFinite, device.isWhiteBalanceModeSupported(.locked),
                          device.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { return }
                    let maxGain = device.maxWhiteBalanceGain
                    guard maxGain.isFinite, maxGain >= 1 else { return }
                    var gains = device.deviceWhiteBalanceGains(for: AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
                        temperature: min(max(temperature, 2500), 8000), tint: 0
                    ))
                    guard gains.redGain.isFinite, gains.greenGain.isFinite, gains.blueGain.isFinite,
                          gains.redGain > 0, gains.greenGain > 0, gains.blueGain > 0 else { return }
                    let minimum = min(gains.redGain, gains.greenGain, gains.blueGain)
                    gains.redGain = min(max(gains.redGain / minimum, 1), maxGain)
                    gains.greenGain = min(max(gains.greenGain / minimum, 1), maxGain)
                    gains.blueGain = min(max(gains.blueGain / minimum, 1), maxGain)
                    try device.lockForConfiguration()
                    awaitingCompletion = true
                    self.whiteBalanceInFlight = true
                    self.whiteBalanceInFlightRequestID = requestID
                    device.setWhiteBalanceModeLocked(with: gains) { [weak self] _ in
                        self?.sessionQueue.async { [weak self] in
                            guard let self, generation == self.whiteBalanceGeneration else { return }
                            self.whiteBalanceGeneration += 1
                            self.whiteBalanceInFlight = false
                            self.whiteBalanceInFlightRequestID = nil
                            self.refreshManualControls(on: device, intent: self.currentSetupIntent())
                            self.runOnMain { [weak self] in
                                guard let self, self.whiteBalanceRequestID == requestID else { return }
                                self.state?.whiteBalancePending = false
                            }
                        }
                    }
                    device.unlockForConfiguration()
                } else {
                    guard device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) else { return }
                    try device.lockForConfiguration()
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                    device.unlockForConfiguration()
                    self.refreshManualControls(on: device, intent: intent)
                }
            } catch {
                logger.error("White balance configuration failed: \(error.localizedDescription)")
                self.refreshManualControls(on: device, intent: intent)
            }
        }
    }

    @MainActor public func setFocus(position: Float?, manual: Bool = false, token: ManualControlToken? = nil) {
        guard state?.focusPending != true else { return }
        focusRequestID += 1
        let requestID = focusRequestID
        state?.focusPending = true
        let token = token ?? manualControlToken()
        let intent = token.intent
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let device = self.currentDevice, self.acceptsManualControl(token, on: device) else {
                self.runOnMain { [weak self] in
                    guard let self, self.focusRequestID == requestID else { return }
                    self.state?.focusPending = false
                }
                return
            }
            self.focusGeneration += 1
            let generation = self.focusGeneration
            var awaitingCompletion = false
            defer {
                if !awaitingCompletion {
                    self.runOnMain { [weak self] in
                        guard let self, self.focusRequestID == requestID else { return }
                        self.state?.focusPending = false
                    }
                }
            }
            do {
                if manual || position != nil {
                    let position = position ?? device.lensPosition
                    guard position.isFinite, device.isFocusModeSupported(.locked),
                          device.isLockingFocusWithCustomLensPositionSupported else { return }
                    try device.lockForConfiguration()
                    awaitingCompletion = true
                    self.focusInFlight = true
                    self.focusInFlightRequestID = requestID
                    device.setFocusModeLocked(lensPosition: min(max(position, 0), 1)) { [weak self] _ in
                        self?.sessionQueue.async { [weak self] in
                            guard let self, generation == self.focusGeneration else { return }
                            self.focusGeneration += 1
                            self.focusInFlight = false
                            self.focusInFlightRequestID = nil
                            self.refreshManualControls(on: device, intent: self.currentSetupIntent())
                            self.runOnMain { [weak self] in
                                guard let self, self.focusRequestID == requestID else { return }
                                self.state?.focusPending = false
                            }
                        }
                    }
                    device.unlockForConfiguration()
                } else {
                    guard device.isFocusModeSupported(.continuousAutoFocus) else { return }
                    try device.lockForConfiguration()
                    device.focusMode = .continuousAutoFocus
                    device.unlockForConfiguration()
                    self.refreshManualControls(on: device, intent: intent)
                }
            } catch {
                logger.error("Focus configuration failed: \(error.localizedDescription)")
                self.refreshManualControls(on: device, intent: intent)
            }
        }
    }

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

            let intent = self.currentSetupIntent()
            guard self.ownsSetup(intent, device: device, output: self.photoOutput) else { return }
            self.bayerRecovery = BayerRecovery(preferenceRevision: self.bayerRecovery.preferenceRevision)
            let initialConfirmation = self.applyVideoHDRAndToneMapping(to: device, enabled: enabled)
            if self.pendingLensSetup != nil {
                self.completePostCommitLensSwitch(on: device, intent: intent)
                return
            }
            guard let resolved = self.reconcileMaxPhotoDimensionsForActiveLens(
                on: device, intent: intent, stage: "hdrGtm"
            ) else { return }
            self.syncDeviceStateToMainActor(
                device: device,
                confirmation: resolved.confirmation ?? initialConfirmation,
                syncExposureTargetsAndLimits: false,
                syncReadbackWhenManual: true,
                diagnosticHDRFlag: enabled,
                intent: intent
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
        let hasBayer = checkCurrentBayerDNGSupport().isSupported
        let minStr = formatCMTime(readMin)
        let maxStr = formatCMTime(readMax)

        logger.info("Post-commit Video HDR: \(hdrEnabled), GTM: \(gtmEnabled), BayerRAW: \(hasBayer), Duration: \(minStr)/\(maxStr)")

        return VideoPipelineConfirmation(
            isVideoHDREnabled: hdrEnabled,
            isGlobalToneMappingEnabled: gtmEnabled,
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
        guard device.minAvailableVideoZoomFactor <= 1.0, device.maxAvailableVideoZoomFactor >= 1.0 else {
            throw NSError(domain: "RawCam.Zoom", code: 1, userInfo: [NSLocalizedDescriptionKey: "1.0x hardware zoom is unavailable"])
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.cancelVideoZoomRamp()
        device.videoZoomFactor = 1.0
        guard !device.isRampingVideoZoom, device.videoZoomFactor == 1.0 else {
            throw NSError(domain: "RawCam.Zoom", code: 2, userInfo: [NSLocalizedDescriptionKey: "1.0x hardware zoom was not established"])
        }
    }

    private func currentCacheStatusLabel(for kind: DeviceKind, preference: PhotoResolutionPreference) -> String {
        bayerCache[kind]?[preference]?.cacheStatusLabel ?? "MISS"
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
        bayerRecovery.replacementAttempted = true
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
        let intent = currentSetupIntent()
        guard isConfigured, pendingLensSetup == nil, !isCaptureInFlight, !isNegotiatingBayerDimensions,
              bayerRecovery.preferenceRevision == intent.preferenceRevision,
              let device = currentDevice, ownsSetup(intent, device: device, output: output),
              !device.isRampingVideoZoom, Double(device.videoZoomFactor) <= 1.001 else { return }

        let check = checkCurrentBayerDNGSupport()
        guard ownsSetup(intent, device: device, output: output) else { return }
        let config = currentBayerConfiguration(on: device)
        guard bayerRecovery.configuration == config else {
            _ = reconcileMaxPhotoDimensionsForActiveLens(on: device, intent: intent, stage: "configurationChanged")
            return
        }
        if bayerRecovery.latest1xCheck?.decision != check.decision {
            traceBayerCheck("rawFormatsChanged", check: check, device: device)
            recordBayerResult(check, on: device, intent: intent)
        }
        updatePhotoPipelineSnapshotOnSessionQueue(intent: intent)
    }

    private func syncDeviceStateToMainActor(
        device: AVCaptureDevice,
        confirmation: VideoPipelineConfirmation,
        syncExposureTargetsAndLimits: Bool,
        syncReadbackWhenManual: Bool,
        availableLenses: [LensOption]? = nil,
        reconfigMs: Double? = nil,
        postCommitHDRMs: Double? = nil,
        bayerNegotiationMs: Double? = nil,
        totalSwapMs: Double? = nil,
        swapCacheStatus: String? = nil,
        diagnosticHDRFlag: Bool? = nil,
        intent: CameraSetupIntent,
        lensSelection: (option: LensOption, clearPending: Bool)? = nil
    ) {
        refreshManualControls(on: device, intent: intent)
        let aperture = device.lensAperture
        let apertureStr = ExposureModel.formatAperture(aperture)
        let limits = makeExposureLimits(from: device.activeFormat)
        let currentISO = device.iso
        let currentDuration = CMTimeGetSeconds(device.exposureDuration)
        let targetOffset = device.exposureTargetOffset
        let deviceID = ObjectIdentifier(device)
        let outputID = ObjectIdentifier(photoOutput)

        DispatchQueue.main.async { [weak self] in
            guard let self, let state = self.state else { return }
            if let availableLenses {
                state.availableLenses = availableLenses
            }
            guard intent == self.currentSetupIntent() else { return }
            if let lensSelection {
                state.selectedLens = lensSelection.option
                if lensSelection.clearPending {
                    state.pendingLens = nil
                }
            }
            if let diagnosticHDRFlag {
                state.isDiagnosticVideoHDRAndGTMEnabled = diagnosticHDRFlag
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
            state.isVideoHDREnabled = confirmation.isVideoHDREnabled
            state.isGlobalToneMappingEnabled = confirmation.isGlobalToneMappingEnabled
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
            if lensSelection != nil {
                self.sessionQueue.async { [weak self] in
                    guard let self, let active = self.currentDevice,
                          ObjectIdentifier(active) == deviceID, ObjectIdentifier(self.photoOutput) == outputID,
                          self.ownsSetup(intent, device: active, output: self.photoOutput) else { return }
                    self.pendingLensSetup = nil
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

    private func nextLensSwitchRequestID() -> Int {
        lensSwitchLock.lock()
        defer { lensSwitchLock.unlock() }
        latestSetupIntent.lensRequestID += 1
        return latestSetupIntent.lensRequestID
    }

    private func currentSetupIntent() -> CameraSetupIntent {
        lensSwitchLock.lock()
        defer { lensSwitchLock.unlock() }
        return latestSetupIntent
    }

    private func recordResolutionPreference(_ preference: PhotoResolutionPreference) -> CameraSetupIntent {
        lensSwitchLock.lock()
        defer { lensSwitchLock.unlock() }
        if latestSetupIntent.preference != preference {
            latestSetupIntent.preference = preference
            latestSetupIntent.preferenceRevision += 1
        }
        return latestSetupIntent
    }

    private func currentLatestLensSwitchRequestID() -> Int {
        currentSetupIntent().lensRequestID
    }

    private func ownsSetup(
        _ intent: CameraSetupIntent,
        device: AVCaptureDevice,
        output: AVCapturePhotoOutput
    ) -> Bool {
        intent.lensRequestID == currentLensSwitchRequestID && intent == currentSetupIntent() &&
            device === currentDevice && output === photoOutput
    }

    private func lensRequestForFirstFrame(token: Int) -> Int? {
        lensSwitchLock.lock()
        defer { lensSwitchLock.unlock() }
        guard let armedFirstFrame, armedFirstFrame.token == token,
              armedFirstFrame.intent == latestSetupIntent else { return nil }
        self.armedFirstFrame = nil
        return armedFirstFrame.intent.lensRequestID
    }

    private func armLensSwapFrameIfCurrent(intent: CameraSetupIntent, tapTimestamp: Double, option: LensOption) {
        lensSwitchLock.lock()
        defer { lensSwitchLock.unlock() }
        guard intent == latestSetupIntent else { return }
        nextFirstFrameToken += 1
        armedFirstFrame = (nextFirstFrameToken, intent, tapTimestamp)
        cameraFrameCounter.setPendingSwap(token: nextFirstFrameToken, tapTimestamp: tapTimestamp, option: option)
    }

    private func pendingFirstFrameTap(for intent: CameraSetupIntent) -> Double? {
        lensSwitchLock.lock()
        defer { lensSwitchLock.unlock() }
        guard let armedFirstFrame, armedFirstFrame.intent.lensRequestID == intent.lensRequestID else { return nil }
        return armedFirstFrame.tapTimestamp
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
        let intent = currentSetupIntent()
        guard requestID == intent.lensRequestID else { return }
        currentLensSwitchRequestID = requestID
        guard isConfigured, let device = currentDevice else {
            clearTransitionMaskOnMainIfCurrent(requestID: requestID)
            return
        }
        guard !isCaptureInFlight else {
            logger.info("Ignoring lens switch to \(option.displayName) while capture is in flight.")
            let warning = bayerRecovery.latest1xCheck?.isSupported == true ? nil : "⚠️ No Bayer RAW"
            clearTransitionMaskOnMainIfCurrent(requestID: requestID, selectedLens: currentLens, lensWarning: .some(warning))
            return
        }

        if currentLens.targetDeviceKind == option.targetDeviceKind {
            if pendingLensSetup != nil || device.isRampingVideoZoom || device.videoZoomFactor != 1.0 ||
                bayerRecovery.configuration == nil ||
                bayerRecovery.preferenceRevision != intent.preferenceRevision ||
                !ownsSetup(intent, device: device, output: photoOutput) {
                currentLens = option
                if var setup = pendingLensSetup {
                    setup.tapTimestamp = tapTimestamp
                    setup.hasActiveTransitionMask = hasActiveTransitionMask
                    pendingLensSetup = setup
                } else {
                    pendingLensSetup = PendingLensSetup(
                        tapTimestamp: tapTimestamp,
                        hasActiveTransitionMask: hasActiveTransitionMask,
                        reconfigMs: 0,
                        cacheStatus: currentCacheStatusLabel(for: option.targetDeviceKind, preference: intent.preference),
                        replacementAttempted: false
                    )
                }
                completePostCommitLensSwitch(on: device, intent: intent)
                return
            }

            currentLens = option
            if hasActiveTransitionMask {
                armLensSwapFrameIfCurrent(intent: intent, tapTimestamp: tapTimestamp, option: option)
            } else {
                clearTransitionMaskOnMainIfCurrent(requestID: requestID, selectedLens: option)
            }
            updatePhotoPipelineSnapshotOnSessionQueue(intent: intent)
            return
        }

        guard let targetDevice = deviceForKind(option.targetDeviceKind) else {
            logger.error("Target physical device unavailable for kind: \(option.targetDeviceKind.rawValue)")
            finishFailedLensSwitch(
                requestID: requestID, tapTimestamp: tapTimestamp, lensWarning: .some("Lens hardware unavailable")
            )
            return
        }
        let newInput: AVCaptureDeviceInput
        do {
            newInput = try AVCaptureDeviceInput(device: targetDevice)
        } catch {
            logger.error("Failed to create device input for target device: \(error.localizedDescription)")
            finishFailedLensSwitch(requestID: requestID, tapTimestamp: tapTimestamp)
            return
        }

        let kind = option.targetDeviceKind
        let oldOutput = photoOutput
        let startReconfig = CACurrentMediaTime()
        // A preference arriving before the input transaction can be adopted before replay.
        let attachIntent = currentSetupIntent()
        guard attachIntent.lensRequestID == requestID else { return }
        let attachEntry = bayerCache[kind]?[attachIntent.preference]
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
        invalidateExposureObservers()
        session.addInput(newInput)
        cancelManualApplications()
        currentInput = newInput
        currentDevice = targetDevice
        currentLens = option
        resolutionPreference = attachIntent.preference
        bayerRecovery = BayerRecovery(preferenceRevision: attachIntent.preferenceRevision)

        if hasCapturedWithCurrentPhotoOutput {
            replacePhotoOutputInTransaction(reason: "postCapturePhysicalSwap(\(option.displayName))")
        }
        replayBayerConfigurationInTransaction(
            attachEntry?.configuration, on: targetDevice, preference: attachIntent.preference
        )
        session.commitConfiguration()

        let reconfigMs = (CACurrentMediaTime() - startReconfig) * 1000.0
        pendingLensSetup = PendingLensSetup(
            tapTimestamp: tapTimestamp,
            hasActiveTransitionMask: hasActiveTransitionMask,
            reconfigMs: reconfigMs,
            cacheStatus: attachEntry?.cacheStatusLabel ?? "MISS",
            replacementAttempted: bayerRecovery.replacementAttempted
        )
        let disposition = photoOutput !== oldOutput ? "replaced" : bayerRecovery.replacementAttempted ? "replacement failed" : "reused"
        bayerRecovery.trace.append("physicalSwap output=\(disposition)")
        observePhotoOutputRawFormats(photoOutput)
        attachExposureObservers(to: targetDevice)
        completePostCommitLensSwitch(on: targetDevice, intent: attachIntent)
    }

    private func finishFailedLensSwitch(requestID: Int, tapTimestamp: Double, lensWarning: String?? = nil) {
        if var setup = pendingLensSetup, let device = currentDevice {
            setup.tapTimestamp = tapTimestamp
            setup.hasActiveTransitionMask = false
            pendingLensSetup = setup
            let intent = currentSetupIntent()
            if intent.lensRequestID == requestID {
                completePostCommitLensSwitch(on: device, intent: intent)
            }
            if device.isRampingVideoZoom || device.videoZoomFactor != 1.0 { return }
        }
        clearTransitionMaskOnMainIfCurrent(requestID: requestID, selectedLens: currentLens, lensWarning: lensWarning)
    }

    private func completePostCommitLensSwitch(on device: AVCaptureDevice, intent: CameraSetupIntent) {
        guard var setup = pendingLensSetup, ownsSetup(intent, device: device, output: photoOutput) else { return }
        if bayerRecovery.preferenceRevision != intent.preferenceRevision {
            setup.cacheStatus = currentCacheStatusLabel(for: currentLens.targetDeviceKind, preference: intent.preference)
            pendingLensSetup = setup
        }

        let hdrStart = CACurrentMediaTime()
        let initialConfirmation = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)
        let hdrMs = (CACurrentMediaTime() - hdrStart) * 1000.0
        let searchStart = CACurrentMediaTime()
        guard let resolved = reconcileMaxPhotoDimensionsForActiveLens(
            on: device, intent: intent, stage: "lensSetup", publish: false
        ) else { return }
        let negotiationMs = resolved.didRecover ? (CACurrentMediaTime() - searchStart) * 1000.0 : 0
        let output = photoOutput
        guard ownsSetup(intent, device: device, output: output) else { return }
        let activeLens = currentLens
        let confirmation = resolved.confirmation ?? initialConfirmation

        if isManualExposureActive {
            flushGeneration += 1
            pendingFlushWorkItem?.cancel()
            pendingFlushWorkItem = nil
            exposureThrottleGate.reset()
            let carryTarget = ExposureTarget(iso: queuedTargetISO, durationSeconds: queuedTargetDurationSeconds)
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

        guard ownsSetup(intent, device: device, output: output) else { return }
        if setup.reconfigMs > 0 || setup.hasActiveTransitionMask {
            armLensSwapFrameIfCurrent(intent: intent, tapTimestamp: setup.tapTimestamp, option: activeLens)
        }

        updatePhotoPipelineSnapshotOnSessionQueue(intent: intent)
        syncDeviceStateToMainActor(
            device: device,
            confirmation: confirmation,
            syncExposureTargetsAndLimits: true,
            syncReadbackWhenManual: false,
            reconfigMs: setup.reconfigMs,
            postCommitHDRMs: hdrMs,
            bayerNegotiationMs: negotiationMs,
            totalSwapMs: (CACurrentMediaTime() - setup.tapTimestamp) * 1000.0,
            swapCacheStatus: setup.cacheStatus,
            intent: intent,
            lensSelection: (activeLens, !setup.hasActiveTransitionMask)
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

        let intent = currentSetupIntent()
        currentDevice = wide
        currentLens = .wide
        resolutionPreference = intent.preference
        bayerRecovery = BayerRecovery(preferenceRevision: intent.preferenceRevision)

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
                    if wide.minAvailableVideoZoomFactor <= 1.0, wide.maxAvailableVideoZoomFactor >= 1.0 {
                        wide.cancelVideoZoomRamp()
                        wide.videoZoomFactor = 1.0
                    } else {
                        logger.error("1.0x hardware zoom is unavailable during initial configuration")
                    }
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
                    targetMaxPhotoDimensions: topDim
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

        let hdrStart = CACurrentMediaTime()
        let initialConfirmation = applyVideoHDRAndToneMapping(to: wide, enabled: isDiagnosticVideoHDRAndGTMEnabled)
        let hdrMs = (CACurrentMediaTime() - hdrStart) * 1000.0
        let negotiationStart = CACurrentMediaTime()
        let resolved = reconcileMaxPhotoDimensionsForActiveLens(
            on: wide, intent: intent, stage: "coldLaunch", publish: false, forceNegotiation: true
        )
        let negotiationMs = (CACurrentMediaTime() - negotiationStart) * 1000.0
        let totalSwapMs = reconfigMs + hdrMs + negotiationMs
        if resolved == nil {
            pendingLensSetup = PendingLensSetup(
                tapTimestamp: negotiationStart, hasActiveTransitionMask: false, reconfigMs: reconfigMs,
                cacheStatus: "COLD", replacementAttempted: bayerRecovery.replacementAttempted
            )
        }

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

        syncDeviceStateToMainActor(
            device: wide,
            confirmation: resolved?.confirmation ?? initialConfirmation,
            syncExposureTargetsAndLimits: true,
            syncReadbackWhenManual: true,
            availableLenses: lenses,
            reconfigMs: reconfigMs,
            postCommitHDRMs: hdrMs,
            bayerNegotiationMs: negotiationMs,
            totalSwapMs: totalSwapMs,
            swapCacheStatus: "COLD",
            intent: intent
        )

        isConfigured = true
        if resolved != nil { updatePhotoPipelineSnapshotOnSessionQueue(intent: intent) }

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
        invalidateManualInteractions()
        sessionQueue.async { [weak self] in self?.cancelManualApplications() }
        Task { @MainActor [weak self] in
            self?.state?.isInterrupted = true
        }
    }

    @objc private func handleInterruptionEnded(notification: Notification) {
        logger.info("Capture session interruption ended.")
        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentDevice else { return }
            self.refreshManualControls(on: device, intent: self.currentSetupIntent())
        }
        Task { @MainActor [weak self] in
            self?.state?.isInterrupted = false
        }
    }

    @objc private func handleRuntimeError(notification: Notification) {
        guard let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError else { return }
        logger.error("Capture session runtime error: \(error.localizedDescription) (code: \(error.code.rawValue))")
        if error.code == .mediaServicesWereReset {
            invalidateManualInteractions()
            sessionQueue.async { [weak self] in
                guard let self = self else { return }
                self.cancelManualApplications()
                self.pendingCaptureAspectRatio = nil
                self.isCaptureInFlight = false
                self.hasCapturedWithCurrentPhotoOutput = false
                self.inFlightDelegates.removeAll()
                self.bayerCache.removeAll()
                self.bayerRecovery = BayerRecovery(preferenceRevision: self.bayerRecovery.preferenceRevision)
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
        let check = checkCurrentBayerDNGSupport()
        let dngFormats = check.dngSupported.map { CapturePipeline.formatFourCC($0) }.joined(separator: ", ")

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
        report += "DNG-compatible RAW formats: [\(dngFormats)]\n"
        report += "Has Bayer DNG at live zoom: \(check.isSupported)\n"
        report += "Resolution preference: \(resolutionPreference.rawValue)\n"
        report += "Bayer Cache Status: \(cacheStatus)\n"
        report += "Hardware zoom: \(String(format: "%.2f", Double(device.videoZoomFactor)))x | Preview crop: \(String(format: "%.1f", Double(currentLens.zoomFactor)))x\n"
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
        let requested = recordResolutionPreference(preference)
        runOnMain { [weak self] in
            guard let self, let state = self.state,
                  requested.preferenceRevision == self.currentSetupIntent().preferenceRevision else { return }
            state.resolutionPreference = preference
            if preference == .standard12MP {
                state.suggestedFallbackDimensions = nil
            }
        }

        sessionQueue.async { [weak self] in
            guard let self else { return }
            let intent = self.currentSetupIntent()
            guard requested.preferenceRevision == intent.preferenceRevision else { return }
            self.applyPendingResolutionPreference(intent)
        }
    }

    private func applyPendingResolutionPreference(_ intent: CameraSetupIntent) {
        guard isConfigured, !isCaptureInFlight, let device = currentDevice,
              ownsSetup(intent, device: device, output: photoOutput),
              bayerRecovery.preferenceRevision != intent.preferenceRevision else { return }
        if pendingLensSetup != nil {
            completePostCommitLensSwitch(on: device, intent: intent)
        } else if reconcileMaxPhotoDimensionsForActiveLens(on: device, intent: intent, stage: "resolutionReconcile") != nil,
                  let tapTimestamp = pendingFirstFrameTap(for: intent),
                  device.videoZoomFactor == 1.0 {
            armLensSwapFrameIfCurrent(intent: intent, tapTimestamp: tapTimestamp, option: currentLens)
        }
    }

    @MainActor public func setDiagnosticArmed(_ armed: Bool) {
        let generation = diagnosticGeneration
        sessionQueue.async { [weak self] in
            guard let self = self else { return }
            self.diagnosticArmed = armed
            self.diagnosticArmedGeneration = generation
            self.runOnMain { [weak self] in
                guard self?.diagnosticGeneration == generation else { return }
                self?.state?.diagnosticArmed = armed
                self?.state?.diagnosticStatus = armed ? "Armed: take a Wide 1x or 2x capture." : "Diagnostic capture cancelled."
            }
        }
    }

    @MainActor private func cleanupDiagnosticDirectories(_ directories: Set<URL>) {
        let deferred = directories.intersection(activeDiagnosticShares)
        pendingDiagnosticCleanup.formUnion(deferred)
        let removable = directories.subtracting(deferred)
        diagnosticQueue.async { [weak self] in
            for directory in removable {
                do {
                    if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
                } catch {
                    let message = "Diagnostic cleanup failed: \(error.localizedDescription)"
                    self?.runOnMain { [weak self] in
                        self?.diagnosticCleanupError = message
                        self?.state?.diagnosticStatus = message
                    }
                }
            }
        }
    }

    @MainActor public func beginDiagnosticShare(_ url: URL) {
        activeDiagnosticShares.insert(url.deletingLastPathComponent())
    }

    @MainActor public func finishDiagnosticShare(_ url: URL, completed: Bool, error: Error?) {
        let directory = url.deletingLastPathComponent()
        activeDiagnosticShares.remove(directory)
        if pendingDiagnosticCleanup.remove(directory) != nil { cleanupDiagnosticDirectories([directory]) }
        if let error {
            state?.diagnosticStatus = "Sharing failed: \(error.localizedDescription)"
        } else {
            state?.diagnosticStatus = completed ? "Share completed; confirm the destination file manually." : "Share cancelled."
        }
    }

    @MainActor public func clearDiagnosticFiles() {
        diagnosticGeneration += 1
        let directories = Set(((state?.diagnostic1xFiles ?? []) + (state?.diagnostic2xFiles ?? [])).map { $0.deletingLastPathComponent() })
        state?.diagnosticArmed = false
        state?.diagnostic1xFiles = []
        state?.diagnostic2xFiles = []
        state?.diagnosticStatus = "Diagnostic files cleared. Active shares remain available until sharing completes."
        cleanupDiagnosticDirectories(directories)
        sessionQueue.async { [weak self] in self?.diagnosticArmed = false }
    }

    private func stageDiagnostic(id: Int64, zoom: Double, native: Data?, customized: Data?, info: String, generation: Int) {
        diagnosticQueue.async { [weak self] in
            guard let self = self else { return }
            let root = FileManager.default.temporaryDirectory
            let directory = root.appendingPathComponent("RawCam-diagnostic-\(id)-\(UUID().uuidString)", isDirectory: true)
            do {
                guard let native = native, !native.isEmpty else { throw NSError(domain: "RawCam", code: 1, userInfo: [NSLocalizedDescriptionKey: "Native DNG serialization failed."]) }
                let existing = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("RawCam-diagnostic-") }
                var totalBytes = native.count + (customized?.count ?? 0) + info.utf8.count
                for folder in existing {
                    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
                    for file in files {
                        guard let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                            throw NSError(domain: "RawCam", code: 3, userInfo: [NSLocalizedDescriptionKey: "Cannot determine retained diagnostic size."])
                        }
                        totalBytes += size
                    }
                }
                guard existing.count < 4, totalBytes <= 1024 * 1024 * 1024 else {
                    throw NSError(domain: "RawCam", code: 2, userInfo: [NSLocalizedDescriptionKey: "Diagnostic storage is full. Clear files or finish active shares, then retry."])
                }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let suffix = zoom > 1.5 ? "2x" : "1x"
                var files: [URL] = []
                let nativeURL = directory.appendingPathComponent("\(id)-native-\(suffix).dng")
                try native.write(to: nativeURL, options: .atomic)
                files.append(nativeURL)
                if let customized = customized, !customized.isEmpty, zoom > 1.5 {
                    let url = directory.appendingPathComponent("\(id)-customized-2x.dng")
                    try customized.write(to: url, options: .atomic)
                    files.append(url)
                }
                let infoURL = directory.appendingPathComponent("\(id)-diagnostics.txt")
                try info.write(to: infoURL, atomically: true, encoding: .utf8)
                files.append(infoURL)
                let filesToPublish = files
                self.runOnMain { [weak self] in
                    guard let self = self else { return }
                    guard let state = self.state, self.diagnosticGeneration == generation else {
                        self.cleanupDiagnosticDirectories([directory])
                        return
                    }
                    let previous = zoom > 1.5 ? state.diagnostic2xFiles : state.diagnostic1xFiles
                    if zoom > 1.5 { state.diagnostic2xFiles = filesToPublish } else { state.diagnostic1xFiles = filesToPublish }
                    self.cleanupDiagnosticDirectories(Set(previous.map { $0.deletingLastPathComponent() }))
                    state.diagnosticStatus = zoom > 1.5 && filesToPublish.count < 3 ? "2x capture failed; native diagnostic ready. See diagnostics for the reason." : "Diagnostic files ready. Save each file using Share; destination saving is not verified."
                }
            } catch {
                var message = "Diagnostic export preparation failed: \(error.localizedDescription)"
                if FileManager.default.fileExists(atPath: directory.path) {
                    do { try FileManager.default.removeItem(at: directory) }
                    catch { message += " Cleanup failed: \(error.localizedDescription)" }
                }
                let errorMessage = message
                self.runOnMain { [weak self] in
                    guard self?.diagnosticGeneration == generation else { return }
                    self?.state?.diagnosticStatus = errorMessage
                }
            }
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
        if status == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .addOnly) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.refreshPhotoAuthorizationState()
                    self.sessionQueue.async { [weak self] in
                        guard let self else { return }
                        if self.isConfigured && self.session.isRunning {
                            self.performCaptureOnSessionQueue(aspectRatio: aspectRatio)
                        } else {
                            self.pendingCaptureAspectRatio = aspectRatio
                        }
                    }
                }
            }
        } else {
            refreshPhotoAuthorizationState()
            sessionQueue.async { [weak self] in
                self?.performCaptureOnSessionQueue(aspectRatio: aspectRatio)
            }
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
        targetMaxPhotoDimensions: PixelDimensions?
    ) {
        do {
            try device.lockForConfiguration()
            if let format = format {
                device.activeFormat = format
            }
            apply30FPSLockIfSupported(on: device)
            if device.minAvailableVideoZoomFactor <= 1.0, device.maxAvailableVideoZoomFactor >= 1.0 {
                device.cancelVideoZoomRamp()
                device.videoZoomFactor = 1.0
            } else {
                logger.error("1.0x hardware zoom is unavailable during configuration")
            }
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
        } else {
            clampMaxPhotoDimensionsIfUnsupported(for: device)
        }

        if let photoConnection = photoOutput.connection(with: .video),
           photoConnection.isVideoRotationAngleSupported(90) {
            photoConnection.videoRotationAngle = 90
        }
    }

    private func checkCurrentBayerDNGSupport() -> BayerCheck {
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
        return BayerCheck(decision: decision, rawFormats: rawFormats, fileTypes: fileTypes, dngSupported: dngSupported)
    }

    private func currentBayerConfiguration(on device: AVCaptureDevice) -> BayerConfiguration {
        let format = device.activeFormat
        let dims = format.formatDescription.dimensions
        let maxDims = photoOutput.maxPhotoDimensions
        return BayerConfiguration(
            preset: session.sessionPreset,
            formatIndex: device.formats.firstIndex(where: { $0 === format }) ?? -1,
            formatMediaSubType: CMFormatDescriptionGetMediaSubType(format.formatDescription),
            formatDimensions: PixelDimensions(width: Int(dims.width), height: Int(dims.height)),
            maxPhotoDimensions: PixelDimensions(width: Int(maxDims.width), height: Int(maxDims.height))
        )
    }

    private func replayBayerConfigurationInTransaction(
        _ configuration: BayerConfiguration?,
        on device: AVCaptureDevice,
        preference: PhotoResolutionPreference
    ) {
        let preset = configuration?.preset ?? .photo
        let format: AVCaptureDevice.Format?
        if preset != .inputPriority, session.canSetSessionPreset(preset) {
            session.sessionPreset = preset
            format = nil
        } else if let configuration, preset == .inputPriority {
            format = resolveFormat(
                on: device,
                formatIndex: configuration.formatIndex,
                mediaSubType: configuration.formatMediaSubType,
                dimensions: configuration.formatDimensions
            )
        } else {
            format = candidateFormatsForSession(on: device).first
        }
        configureDeviceAndPhotoOutputInTransaction(
            device: device,
            format: format,
            targetMaxPhotoDimensions: configuration?.maxPhotoDimensions
        )
    }

    private func validatedBayerCheck(on device: AVCaptureDevice, matching expected: BayerConfiguration?) -> BayerCheck {
        var check = checkCurrentBayerDNGSupport()
        guard check.isSupported else { return check }
        let configuration = currentBayerConfiguration(on: device)
        if let expected, configuration != expected {
            check.decision = .unsupported(reason: "Preset, format, or dimensions differed from requested configuration")
        } else if device.isRampingVideoZoom || Double(device.videoZoomFactor) != 1.0 ||
                    !session.outputs.contains(photoOutput) ||
                    !device.activeFormat.supportedMaxPhotoDimensions.contains(where: {
                        Int($0.width) == configuration.maxPhotoDimensions.width &&
                        Int($0.height) == configuration.maxPhotoDimensions.height
                    }) {
            check.decision = .unsupported(reason: "Photo configuration is invalid at 1.0x")
        }
        return check
    }

    private func traceBayerCheck(_ stage: String, check: BayerCheck, device: AVCaptureDevice) {
        let maxDims = photoOutput.maxPhotoDimensions
        let diagnostic = formatPipelineDiagnostics(
            rawFormats: check.rawFormats, fileTypes: check.fileTypes, dngSupported: check.dngSupported, device: device
        )
        let zoom = String(format: "%.2f", Double(device.videoZoomFactor))
        let result: String
        switch check.decision {
        case .selected(_, let fourCC):
            result = "OK(\(fourCC))"
        case .unsupported(let reason):
            result = "NO_BAYER(\(reason))"
        }
        let line = "\(stage) \(result) | \(buildActiveFormatSummary(device: device)) | " +
            "out=\(maxDims.width)x\(maxDims.height) zoom=\(zoom) RAW=\(diagnostic.rawFormatsDebug) " +
            "DNG=\(diagnostic.dngSupportedDebug) resets=\(photoOutputResetCount) (\(lastPhotoOutputResetReason))"
        bayerRecovery.trace.append(line)
        logger.info("\(line)")
    }

    private func recordBayerResult(_ check: BayerCheck, on device: AVCaptureDevice, intent: CameraSetupIntent) {
        let config = currentBayerConfiguration(on: device)
        bayerRecovery.configuration = config
        bayerRecovery.latest1xCheck = check
        bayerRecovery.hadLiveSuccess = bayerRecovery.hadLiveSuccess || check.isSupported
        bayerCache[currentLens.targetDeviceKind, default: [:]][intent.preference] =
            BayerCacheEntry(configuration: config, verified: check.isSupported)
    }

    private func recheckBayerAfterReadinessPause(
        on device: AVCaptureDevice,
        output: AVCapturePhotoOutput,
        intent: CameraSetupIntent,
        matching expected: BayerConfiguration?
    ) -> BayerCheck? {
        guard ownsSetup(intent, device: device, output: output) else { return nil }
        bayerRecovery.waited = true
        Thread.sleep(forTimeInterval: 0.05)
        guard ownsSetup(intent, device: device, output: output) else { return nil }
        let check = validatedBayerCheck(on: device, matching: expected)
        traceBayerCheck("readinessRecheck", check: check, device: device)
        return check
    }

    private func negotiateAndApplyBayerMaxPhotoDimensions(
        for device: AVCaptureDevice,
        intent: CameraSetupIntent
    ) -> (check: BayerCheck, confirmation: VideoPipelineConfirmation?)? {
        let output = photoOutput
        guard ownsSetup(intent, device: device, output: output) else { return nil }
        bayerRecovery.negotiatedOutputs.insert(ObjectIdentifier(output))
        isNegotiatingBayerDimensions = true
        defer { isNegotiatingBayerDimensions = false }

        var confirmation: VideoPipelineConfirmation?
        if session.sessionPreset != .photo, session.canSetSessionPreset(.photo) {
            session.beginConfiguration()
            replayBayerConfigurationInTransaction(nil, on: device, preference: intent.preference)
            session.commitConfiguration()
        }
        let baseline = currentBayerConfiguration(on: device)
        let baselineFormat = device.activeFormat
        let fallback = BayerConfiguration(
            preset: baseline.preset,
            formatIndex: baseline.formatIndex,
            formatMediaSubType: baseline.formatMediaSubType,
            formatDimensions: baseline.formatDimensions,
            maxPhotoDimensions: topCandidatePhotoDimension(for: baselineFormat, preference: intent.preference)
                ?? baseline.maxPhotoDimensions
        )
        bayerRecovery.fallbackToRestore = fallback
        guard ownsSetup(intent, device: device, output: output) else { return nil }
        confirmation = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)

        func probe(_ format: AVCaptureDevice.Format, assignFormat: Bool) -> BayerCheck? {
            let supported = format.supportedMaxPhotoDimensions.map {
                PixelDimensions(width: Int($0.width), height: Int($0.height))
            }
            let ranked = CapturePipeline.candidatePhotoDimensionsDescending(supported: supported, preference: intent.preference)
            var candidates = ranked
            if assignFormat, ranked.count > 1, let first = ranked.first, let last = ranked.last {
                candidates = [first, last]
            }

            let subType = CMFormatDescriptionGetMediaSubType(format.formatDescription)
            let dims = format.formatDescription.dimensions
            let videoDimensions = PixelDimensions(width: Int(dims.width), height: Int(dims.height))
            let formatIndex = device.formats.firstIndex(where: { $0 === format }) ?? -1
            let preset: AVCaptureSession.Preset = assignFormat ? .inputPriority : baseline.preset
            for candidate in candidates {
                guard ownsSetup(intent, device: device, output: output) else { return nil }
                let expected = BayerConfiguration(
                    preset: preset, formatIndex: formatIndex, formatMediaSubType: subType,
                    formatDimensions: videoDimensions, maxPhotoDimensions: candidate
                )
                let before = currentBayerConfiguration(on: device)
                if before != expected {
                    session.beginConfiguration()
                    configureDeviceAndPhotoOutputInTransaction(
                        device: device,
                        format: assignFormat && (device.activeFormat !== format || before.preset != preset) ? format : nil,
                        targetMaxPhotoDimensions: candidate
                    )
                    session.commitConfiguration()
                    guard ownsSetup(intent, device: device, output: output) else { return nil }
                    confirmation = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)
                }
                var check = validatedBayerCheck(on: device, matching: expected)
                traceBayerCheck(assignFormat ? "alternateProbe" : "baselineProbe", check: check, device: device)
                if check.rawFormats.isEmpty, !bayerRecovery.waited,
                   bayerCache[currentLens.targetDeviceKind]?.contains(where: { preference, entry in
                       preference != intent.preference && entry.verified &&
                           entry.configuration.formatMediaSubType == subType &&
                           entry.configuration.formatDimensions == videoDimensions
                   }) == true {
                    guard let recheck = recheckBayerAfterReadinessPause(
                        on: device, output: output, intent: intent, matching: expected
                    ) else { return nil }
                    check = recheck
                }
                if check.isSupported { return check }
            }
            return nil
        }

        if let check = probe(baselineFormat, assignFormat: false) {
            guard ownsSetup(intent, device: device, output: output) else { return nil }
            bayerRecovery.configuration = currentBayerConfiguration(on: device)
            bayerRecovery.fallbackToRestore = nil
            return (check, confirmation)
        }

        guard ownsSetup(intent, device: device, output: output) else { return nil }
        var seen = Set<FormatDedupKey>()
        for format in candidateFormatsForSession(on: device) where format !== baselineFormat {
            let dims = format.formatDescription.dimensions
            let maxPixels = format.supportedMaxPhotoDimensions.map { Int($0.width) * Int($0.height) }.max() ?? 0
            let key = FormatDedupKey(
                mediaSubType: CMFormatDescriptionGetMediaSubType(format.formatDescription),
                videoWidth: dims.width, videoHeight: dims.height,
                isVideoBinned: format.isVideoBinned, maxPhotoPixels: maxPixels
            )
            guard seen.insert(key).inserted else { continue }
            if let check = probe(format, assignFormat: true) {
                guard ownsSetup(intent, device: device, output: output) else { return nil }
                bayerRecovery.configuration = currentBayerConfiguration(on: device)
                bayerRecovery.fallbackToRestore = nil
                return (check, confirmation)
            }
            guard ownsSetup(intent, device: device, output: output) else { return nil }
            if seen.count == 3 { break }
        }

        guard let restored = restoreBayerFallback(on: device, intent: intent) else { return nil }
        return (restored.check, restored.confirmation ?? confirmation)
    }

    private func restoreBayerFallback(
        on device: AVCaptureDevice, intent: CameraSetupIntent
    ) -> (check: BayerCheck, confirmation: VideoPipelineConfirmation?)? {
        let output = photoOutput
        guard let fallback = bayerRecovery.fallbackToRestore,
              ownsSetup(intent, device: device, output: output) else { return nil }
        var confirmation: VideoPipelineConfirmation?
        if currentBayerConfiguration(on: device) != fallback {
            session.beginConfiguration()
            replayBayerConfigurationInTransaction(fallback, on: device, preference: intent.preference)
            session.commitConfiguration()
            guard ownsSetup(intent, device: device, output: output) else { return nil }
            confirmation = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)
        }
        let check = validatedBayerCheck(on: device, matching: fallback)
        traceBayerCheck("restoredFallback", check: check, device: device)
        bayerRecovery.fallbackToRestore = nil
        return (check, confirmation)
    }

    private func reconcileMaxPhotoDimensionsForActiveLens(
        on device: AVCaptureDevice,
        intent: CameraSetupIntent,
        stage: String,
        publish: Bool = true,
        forceNegotiation: Bool = false
    ) -> (didRecover: Bool, confirmation: VideoPipelineConfirmation?)? {
        invalidateManualInteractions()
        defer { refreshManualControls(on: device, intent: intent) }
        var output = photoOutput
        guard ownsSetup(intent, device: device, output: output) else { return nil }
        let lens = currentLens
        let changedPreference = bayerRecovery.preferenceRevision != intent.preferenceRevision
        let changedConfiguration = bayerRecovery.configuration.map { $0 != currentBayerConfiguration(on: device) } ?? false
        if changedPreference || changedConfiguration {
            let trace = pendingLensSetup != nil ? bayerRecovery.trace : []
            let replacementAlreadyAttempted = pendingLensSetup?.replacementAttempted ?? false
            bayerRecovery = BayerRecovery(
                preferenceRevision: intent.preferenceRevision, replacementAttempted: replacementAlreadyAttempted, trace: trace
            )
        }
        resolutionPreference = intent.preference

        if device.isRampingVideoZoom || Double(device.videoZoomFactor) != 1.0 {
            guard stage != "capture" else { return nil }
            do {
                try resetZoomTo1x(on: device)
            } catch {
                logger.error("Failed to reset zoom for Bayer validation: \(error.localizedDescription)")
                guard ownsSetup(intent, device: device, output: output) else { return nil }
                var failure = checkCurrentBayerDNGSupport()
                failure.decision = .unsupported(reason: "Could not reach 1.0x to check Bayer DNG support")
                traceBayerCheck(stage, check: failure, device: device)
                recordBayerResult(failure, on: device, intent: intent)
                if publish { updatePhotoPipelineSnapshotOnSessionQueue(intent: intent) }
                reportZoomRestoreFailure(on: device, lens: lens, intent: intent)
                return nil
            }
        }

        let before = currentBayerConfiguration(on: device)
        let cached = bayerCache[lens.targetDeviceKind]?[intent.preference]?.configuration
        var expected = bayerRecovery.configuration ?? cached
        var confirmation: VideoPipelineConfirmation?
        var didRecover = false
        let preferredDimensions = topCandidatePhotoDimension(for: device.activeFormat, preference: intent.preference)
        if expected == nil, let preferredDimensions {
            expected = BayerConfiguration(
                preset: before.preset, formatIndex: before.formatIndex, formatMediaSubType: before.formatMediaSubType,
                formatDimensions: before.formatDimensions, maxPhotoDimensions: preferredDimensions
            )
        }

        if changedPreference, before != expected {
            guard ownsSetup(intent, device: device, output: output) else { return nil }
            let replaceOutput = hasCapturedWithCurrentPhotoOutput && !bayerRecovery.replacementAttempted
            session.beginConfiguration()
            if replaceOutput {
                replacePhotoOutputInTransaction(reason: "postCaptureResolutionReconcile(\(lens.displayName),\(intent.preference.rawValue))")
            }
            replayBayerConfigurationInTransaction(cached, on: device, preference: intent.preference)
            session.commitConfiguration()
            if replaceOutput {
                bayerRecovery.trace.append(photoOutput !== output ? "resolutionReconcile output=replaced" : "resolutionReconcile output=replacement failed")
                output = photoOutput
                observePhotoOutputRawFormats(output)
            }
            guard ownsSetup(intent, device: device, output: output) else { return nil }
            confirmation = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)
            if cached == nil { expected = nil }
            didRecover = true
        }

        var check: BayerCheck
        if bayerRecovery.fallbackToRestore != nil {
            guard let restored = restoreBayerFallback(on: device, intent: intent) else { return nil }
            check = restored.check
            confirmation = restored.confirmation ?? confirmation
            expected = nil
            didRecover = true
        } else {
            check = validatedBayerCheck(on: device, matching: expected)
        }

        if !check.isSupported && bayerRecovery.hadLiveSuccess {
            bayerRecovery = BayerRecovery(preferenceRevision: intent.preferenceRevision)
        }
        let firstCheck = bayerRecovery.configuration == nil
        if firstCheck || bayerRecovery.latest1xCheck?.decision != check.decision {
            traceBayerCheck(stage, check: check, device: device)
        }

        if !check.isSupported, !forceNegotiation, !bayerRecovery.exhausted, !bayerRecovery.waited {
            guard let recheck = recheckBayerAfterReadinessPause(
                on: device, output: output, intent: intent, matching: expected
            ) else { return nil }
            check = recheck
            didRecover = true
        }

        if (!check.isSupported || forceNegotiation), !bayerRecovery.exhausted,
           !bayerRecovery.negotiatedOutputs.contains(ObjectIdentifier(output)) {
            guard let negotiated = negotiateAndApplyBayerMaxPhotoDimensions(for: device, intent: intent) else { return nil }
            check = negotiated.check
            confirmation = negotiated.confirmation ?? confirmation
            didRecover = true
        }

        if !check.isSupported, !bayerRecovery.exhausted, !bayerRecovery.replacementAttempted {
            guard ownsSetup(intent, device: device, output: output) else { return nil }
            let fallback = currentBayerConfiguration(on: device)
            let reason = "bayerRecovery(\(stage),\(lens.displayName))"
            session.beginConfiguration()
            replacePhotoOutputInTransaction(reason: reason)
            replayBayerConfigurationInTransaction(fallback, on: device, preference: intent.preference)
            session.commitConfiguration()
            let didReplace = photoOutput !== output
            output = photoOutput
            observePhotoOutputRawFormats(output)
            guard ownsSetup(intent, device: device, output: output) else { return nil }
            confirmation = applyVideoHDRAndToneMapping(to: device, enabled: isDiagnosticVideoHDRAndGTMEnabled)
            check = validatedBayerCheck(on: device, matching: fallback)
            traceBayerCheck(didReplace ? "recovery output=replaced" : "recovery output=replacement failed", check: check, device: device)
            didRecover = true
            if didReplace, !check.isSupported {
                if !bayerRecovery.waited {
                    guard let recheck = recheckBayerAfterReadinessPause(
                        on: device, output: output, intent: intent, matching: fallback
                    ) else { return nil }
                    check = recheck
                }
                if !check.isSupported {
                    guard let negotiated = negotiateAndApplyBayerMaxPhotoDimensions(for: device, intent: intent) else { return nil }
                    check = negotiated.check
                    confirmation = negotiated.confirmation ?? confirmation
                }
            }
        }

        guard ownsSetup(intent, device: device, output: output) else { return nil }
        bayerRecovery.exhausted = !check.isSupported
        recordBayerResult(check, on: device, intent: intent)
        guard ownsSetup(intent, device: device, output: output) else { return nil }
        if publish {
            if let confirmation { finishReconciledFormatChange(on: device, confirmation: confirmation, intent: intent) }
            updatePhotoPipelineSnapshotOnSessionQueue(intent: intent)
        }
        return (didRecover, confirmation)
    }

    private func finishReconciledFormatChange(
        on device: AVCaptureDevice, confirmation: VideoPipelineConfirmation, intent: CameraSetupIntent
    ) {
        let newLimits = makeExposureLimits(from: device.activeFormat)
        if isManualExposureActive {
            let carryTarget = ExposureTarget(iso: queuedTargetISO, durationSeconds: queuedTargetDurationSeconds)
            applyManualExposureToDevice(device, target: carryTarget, at: CACurrentMediaTime())
        }
        Task { @MainActor [weak self] in
            guard let self, let state = self.state, intent == self.currentSetupIntent() else { return }
            state.exposureLimits = newLimits
            state.isVideoHDREnabled = confirmation.isVideoHDREnabled
            state.isGlobalToneMappingEnabled = confirmation.isGlobalToneMappingEnabled
            state.lastReadbackMinDuration = confirmation.minDurationString
            state.lastReadbackMaxDuration = confirmation.maxDurationString
        }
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

    private func updatePhotoPipelineSnapshotOnSessionQueue(
        intent: CameraSetupIntent,
        swapTiming: (totalMs: Double, cacheStatus: String)? = nil
    ) {
        guard let device = currentDevice, ownsSetup(intent, device: device, output: photoOutput) else { return }
        let check = checkCurrentBayerDNGSupport()
        let proRAWEnabled = photoOutput.isAppleProRAWEnabled
        let decision = bayerRecovery.latest1xCheck?.decision ??
            .unsupported(reason: "1.0x Bayer DNG support has not been checked")

        let bayerDesc: String
        let isSupported: Bool
        switch decision {
        case .selected(_, let fourCC):
            isSupported = true
            bayerDesc = fourCC
        case .unsupported(let reason):
            isSupported = false
            bayerDesc = "Unsupported (\(reason))"
        }

        let maxDims = photoOutput.maxPhotoDimensions
        let dimsString = "\(maxDims.width)x\(maxDims.height)"
        let conn = photoOutput.connection(with: .video)
        let angle = Double(conn?.videoRotationAngle ?? 0.0)
        let scale = Double(conn?.videoScaleAndCropFactor ?? 1.0)

        let diag = formatPipelineDiagnostics(
            rawFormats: check.rawFormats, fileTypes: check.fileTypes, dngSupported: check.dngSupported, device: device
        )
        let probeSummary = bayerRecovery.trace.joined(separator: "\n")
        let telemetry = buildTelemetryReport(device: device, configuredMaxDimensions: maxDims)
        let activeFormatSummary = buildActiveFormatSummary(device: device)

        DispatchQueue.main.async { [weak self] in
            guard let self, let state = self.state, intent == self.currentSetupIntent() else { return }
            state.postToggleBayerRAWAvailable = isSupported
            state.lensWarning = isSupported ? nil : "⚠️ No Bayer RAW"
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
            state.activeFormatSummary = activeFormatSummary
            state.debugTelemetry = telemetry
            if let swapTiming {
                state.lastSessionReconfigMs = 0
                state.lastPostCommitHDRMs = 0
                state.lastBayerNegotiationMs = 0
                state.lastTotalSwapMs = swapTiming.totalMs
                state.lastSwapCacheStatus = swapTiming.cacheStatus
            }
        }
    }

    private func performCaptureOnSessionQueue(aspectRatio: AspectRatio) {
        guard !whiteBalanceInFlight, !focusInFlight else {
            runOnMain { [weak self] in
                self?.state?.lastCaptureError = "Wait for white balance or focus to finish adjusting."
            }
            return
        }
        invalidateManualInteractions()
        guard !isCaptureInFlight else {
            logger.info("Ignoring duplicate capturePhoto() while capture is already in flight.")
            return
        }

        let intent = currentSetupIntent()
        guard pendingLensSetup == nil, currentLensSwitchRequestID == intent.lensRequestID else {
            runOnMain { [weak self] in
                self?.state?.lastCaptureError = "The lens is switching. Try again once it settles."
            }
            return
        }

        guard isConfigured, session.isRunning else {
            surfacePreCaptureError("Capture session is not running.")
            return
        }

        guard let device = currentDevice else {
            surfacePreCaptureError("Camera device is inactive.")
            return
        }

        let savedZoom = device.videoZoomFactor
        let isRamping = device.isRampingVideoZoom
        let capturedLens = currentLens
        let logicalZoom = Double(capturedLens.zoomFactor)
        let abortCapture: (String) -> Void = { [weak self] message in
            self?.surfacePreCaptureError(message)
        }

        guard !device.isRampingVideoZoom, Double(device.videoZoomFactor) == 1.0 else {
            reportZoomRestoreFailure(on: device, lens: capturedLens, intent: intent)
            abortCapture("Device videoZoomFactor must be 1.0 for Bayer RAW capture.")
            return
        }

        guard let resolved = reconcileMaxPhotoDimensionsForActiveLens(
            on: device, intent: intent, stage: "capture", publish: false
        ) else {
            if ownsSetup(intent, device: device, output: photoOutput),
               device.isRampingVideoZoom || device.videoZoomFactor != 1.0 {
                reportZoomRestoreFailure(on: device, lens: capturedLens, intent: intent)
                abortCapture("Device videoZoomFactor must be 1.0 for Bayer RAW capture.")
            } else {
                abortCapture("The lens or resolution is switching. Try again once it settles.")
            }
            return
        }
        let output = photoOutput
        guard ownsSetup(intent, device: device, output: output) else {
            abortCapture("The lens or resolution is switching. Try again once it settles.")
            return
        }
        guard !device.isRampingVideoZoom, Double(device.videoZoomFactor) == 1.0 else {
            reportZoomRestoreFailure(on: device, lens: capturedLens, intent: intent)
            abortCapture("Device videoZoomFactor must be 1.0 for Bayer RAW capture.")
            return
        }
        if let confirmation = resolved.confirmation {
            finishReconciledFormatChange(on: device, confirmation: confirmation, intent: intent)
        }

        guard let photoConnection = output.connection(with: .video),
              photoConnection.isActive,
              photoConnection.isEnabled else {
            abortCapture("Photo output connection is inactive.")
            return
        }

        if photoConnection.isVideoRotationAngleSupported(90) &&
           abs(Double(photoConnection.videoRotationAngle) - 90.0) > 0.5 {
            photoConnection.videoRotationAngle = 90
        }

        let scaleAndCrop = Double(photoConnection.videoScaleAndCropFactor)
        guard scaleAndCrop == 1.0 else {
            abortCapture("Cannot capture Bayer RAW with videoScaleAndCropFactor=\(scaleAndCrop).")
            return
        }

        let check = checkCurrentBayerDNGSupport()
        guard !output.isAppleProRAWEnabled else {
            abortCapture("Apple ProRAW must remain disabled for Bayer RAW capture.")
            return
        }
        guard bayerRecovery.latest1xCheck?.isSupported == true,
              case .selected(let bayerPixelFormat, let fourCC) = check.decision else {
            if bayerRecovery.latest1xCheck?.isSupported == true && !check.isSupported {
                traceBayerCheck("captureDispatch", check: check, device: device)
                recordBayerResult(check, on: device, intent: intent)
            }
            if case .unsupported(let reason) = check.decision {
                logger.error("Bayer RAW unsupported: \(reason)")
            }
            abortCapture("Bayer RAW unsupported on active lens/format")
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
            abortCapture("No supported photo dimensions available on active format.")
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

        guard !device.isRampingVideoZoom, Double(device.videoZoomFactor) == 1.0 else {
            abortCapture("Device videoZoomFactor must be 1.0 for Bayer RAW capture.")
            return
        }

        let currentISO = device.iso
        let currentExposureSeconds = CMTimeGetSeconds(device.exposureDuration)
        let currentApertureValue = device.lensAperture
        let captureID = settings.uniqueID
        let lensName = capturedLens.displayName
        let isProRAW = photoOutput.isAppleProRAWEnabled

        let diagnosticCapture = diagnosticArmed && (capturedLens == .wide || capturedLens == .sensorCrop)
        let diagnosticCaptureGeneration = diagnosticArmedGeneration
        let diagnosticContext = "Hardware zoom before capture: \(savedZoom), ramping: \(isRamping); preview crop: \(logicalZoom)x; capture zoom: \(device.videoZoomFactor), ramping: \(device.isRampingVideoZoom); white balance gains: \(device.deviceWhiteBalanceGains)"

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
            diagnosticCapture: diagnosticCapture,
            onDiagnostic: { [weak self] id, zoom, native, customized, info in
                self?.stageDiagnostic(id: id, zoom: zoom, native: native, customized: customized, info: diagnosticContext + "\n" + info, generation: diagnosticCaptureGeneration)
            },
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
                    let latest = self.currentSetupIntent()
                    if latest.preferenceRevision != self.bayerRecovery.preferenceRevision {
                        self.applyPendingResolutionPreference(latest)
                    } else if self.pendingLensSetup == nil {
                        self.updatePhotoPipelineSnapshotOnSessionQueue(intent: latest)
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

        guard ownsSetup(intent, device: device, output: output) else {
            abortCapture("The lens or resolution is switching. Try again once it settles.")
            return
        }
        if diagnosticCapture {
            diagnosticArmed = false
            runOnMain { [weak self] in
                guard self?.diagnosticGeneration == diagnosticCaptureGeneration else { return }
                self?.state?.diagnosticArmed = false
                self?.state?.diagnosticStatus = "Preparing diagnostic files…"
            }
        }
        isCaptureInFlight = true
        hasCapturedWithCurrentPhotoOutput = true
        inFlightDelegates[captureID] = delegate
        updatePhotoPipelineSnapshotOnSessionQueue(intent: intent)

        Task { @MainActor [weak self] in
            guard let self = self, let state = self.state else { return }
            self.activeCaptureIDs.insert(captureID)
            state.isCapturingPhoto = true
            state.lastCaptureError = nil
            state.suggestedFallbackDimensions = nil
        }

        output.capturePhoto(with: settings, delegate: delegate)
    }

    private func reportZoomRestoreFailure(on device: AVCaptureDevice, lens: LensOption, intent: CameraSetupIntent) {
        guard currentLens == lens, ownsSetup(intent, device: device, output: photoOutput) else { return }
        if pendingLensSetup == nil {
            pendingLensSetup = PendingLensSetup(
                tapTimestamp: CACurrentMediaTime(), hasActiveTransitionMask: false, reconfigMs: 0,
                cacheStatus: currentCacheStatusLabel(for: currentLens.targetDeviceKind, preference: intent.preference),
                replacementAttempted: bayerRecovery.replacementAttempted
            )
        }
        pendingLensSetup?.hasActiveTransitionMask = false
        lensSwitchLock.lock()
        if armedFirstFrame?.intent == intent { armedFirstFrame = nil }
        lensSwitchLock.unlock()
        clearTransitionMaskOnMainIfCurrent(
            requestID: intent.lensRequestID, selectedLens: lens,
            lensWarning: .some("Unable to establish 1.0x hardware zoom. Select a lens to retry.")
        )
    }

    private func surfacePreCaptureError(_ message: String) {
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

        let probeSummary = bayerRecovery.trace.joined(separator: "\n")
        let diagLines = [
            "Pre-capture check failed: \(message)",
            "Lens: \(currentLens.displayName) | Hardware zoom: \(zoomStr)x | Preview crop: \(currentLens.zoomFactor)x",
            "Session Preset: \(session.sessionPreset.rawValue)",
            "PhotoOutput Resets: \(photoOutputResetCount) (last: \(lastPhotoOutputResetReason)) | hasCapturedSinceReset: \(hasCapturedWithCurrentPhotoOutput)",
            "activeFormat.mediaSubType: \(activeSubTypeStr)",
            "activeFormat.supportedMaxPhotoDimensions: \(diag.supportedMaxDimsDebug)",
            "photoOutput.maxPhotoDimensions: \(outMax.width)x\(outMax.height)",
            "isAppleProRAWEnabled: \(photoOutput.isAppleProRAWEnabled)",
            "availableRawPhotoPixelFormatTypes: \(diag.rawFormatsDebug)",
            "availableRawPhotoFileTypes: \(diag.rawFileTypesDebug)",
            "supportedRawPhotoPixelFormatTypes(for: .dng): \(diag.dngSupportedDebug)",
            "bayerDimensionProbeSummary: \(probeSummary.isEmpty ? "<none>" : probeSummary)"
        ].joined(separator: "\n")

        if pendingLensSetup == nil {
            updatePhotoPipelineSnapshotOnSessionQueue(intent: currentSetupIntent())
        }

        Task { @MainActor [weak self] in
            guard let self = self, let state = self.state else { return }
            state.isCapturingPhoto = !self.activeCaptureIDs.isEmpty
            state.lastCaptureError = message
            state.captureDiagnosticsLog = diagLines
        }
    }
}
#endif
