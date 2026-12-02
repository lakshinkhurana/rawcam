# RawCam v2 Architecture

## 1. System Overview & Principles

RawCam v2 is built around three uncompromising engineering priorities:
1. **True Bayer RAW capture:** Pure linear sensor data without computational processing or Apple ProRAW tone mapping.
2. **Smoothness:** Viewfinder and UI must maintain rock-solid responsiveness without hitches, stutters, or frame drops.
3. **Correct, honest manual controls:** Physical lens apertures are immutable; controls reflect actual hardware capabilities and throttle hardware commands to prevent bus starvation.

---

## 2. Capture Session Threading & Lifecycle

All AVFoundation capture session and device configuration work must execute strictly off the main thread.

```
       [ SwiftUI UI (MainActor) ]
                   │
                   ▼ (Asynchronous Intent Commands / scenePhase)
       [ CameraEngine (Session Queue: Serial GCD Queue) ]
                   │
     ┌─────────────┴─────────────┐
     ▼                           ▼
[ AVCaptureSession ]     [ AVCaptureDevice (lockForConfiguration) ]
     │                           │
     ▼                           ▼
[ AVCaptureVideoPreviewLayer ]   [ NotificationCenter / Async State Updates ]
                                 │
                                 ▼ (Dispatched to MainActor)
                         [ CameraState (@Observable) ]
```

### Threading Invariants
- **No camera calls on the main thread:** Under no circumstances should `AVCaptureSession.startRunning()`, `stopRunning()`, `beginConfiguration()`, `commitConfiguration()`, `addInput()`, or `addOutput()` be called from `MainActor`.
- **Serial execution:** A single dedicated serial queue (`com.rawcam.sessionQueue`, QoS `.userInitiated`) manages all session interactions.
- **Device locking:** `AVCaptureDevice.lockForConfiguration()` and `unlockForConfiguration()` are executed strictly on the serial session queue.
- **Interruption & Runtime Error Handling:**
  - Listen for `AVCaptureSessionWasInterruptedNotification` (e.g. phone call, Control Center, camera in another app) to update UI state.
  - Listen for `AVCaptureSessionInterruptionEndedNotification` to resume the session smoothly.
  - Listen for `AVCaptureSessionRuntimeErrorNotification`: inspect `AVCaptureSessionErrorKey` and attempt recovery or restart if `AVError.mediaServicesWereReset`.
- **Lifecycle Coordination:**
  - SwiftUI `@Environment(\.scenePhase)` drives `start()` and `stop()` commands to `CameraEngine` to cleanly release camera hardware when backgrounded or inactive.

---

## 3. Package Target Architecture & `RawCamCore`

To achieve 100% offline testability on Linux Mint without cross-compilation harness constraints, the codebase is partitioned into two clean SPM targets:

```
[ Sources/RawCamCore ]  (Pure Swift / Foundation - ZERO Apple Framework Imports)
       ▲
       │ Depends on
[ Sources/RawCam ]      (AVFoundation, SwiftUI, UIKit, Observation)
       │
[ RawCamTests ]         (Tests RawCamCore via native `swift test` on Linux)
```

### `RawCamCore` Target Scope
Located at `Sources/RawCamCore/`, this target contains zero AVFoundation, UIKit, or CoreMedia imports:
- `PreviewGeometry.swift`: `AspectRatio`, `calculatePreviewRect`, `calculateNormalizedCropRect`.
- `LensManager.swift`: `DeviceKind`, `LensOption`, `LensDescriptor`.
- `FormatSelector.swift`: `PixelDimensions`, `FormatDescriptor`, `selectOptimalFormat`.
- `FormatCache.swift`: `FormatCacheEntry`, `DeviceFormatCache`.
- `ExposureModel.swift`: `ExposureControlMode`, `ExposureLimits`, `ShutterStep`, `ExposureModel`, `ExposureThrottleGate`.
- `CapturePipeline.swift`: `BayerFormatDecision`, `PhotoResolutionPreference`, `DNGCropRect`, `CaptureResultRecord`, pure Bayer format selection, resolution selection/fallback, even-aligned crop rect calculation, and capture summary formatting.

### `RawCam` Target Scope
Located at `Sources/RawCam/`, this target contains platform-specific hardware integration:
- `CameraEngine.swift`: Maps `DeviceKind` to `AVCaptureDevice.DeviceType`, manages `AVCaptureSession`, serial queues, KVO hardware telemetry, throttled exposure locks, Bayer RAW `AVCapturePhotoOutput` capture delegate flow, DNG serialization, and `PHPhotoLibrary` add-only persistence.
- `CameraPreviewView.swift`: `UIViewRepresentable` backed by `AVCaptureVideoPreviewLayer`.
- Views: SwiftUI presentation layer (`ContentView`, `LensSelectorView`, `ExposureControlView`, `DebugPanelView`).

---

## 4. Preview Layer, Sizing & Frame Rate Diagnostics

The camera viewfinder uses `AVCaptureVideoPreviewLayer` embedded in SwiftUI via `UIViewRepresentable`.

### Preview View Sizing & Geometry Guarantees
- **Explicit Frame Sizing (No Full-Screen Uncropped Preview):**
  - `CameraPreviewView` is explicitly sized to the rect returned by `calculatePreviewRect(containerSize:aspectRatio:bottomOverlayInset:)`, with `.resizeAspectFill` inside it and a solid black background behind it, and positioned at `rect.origin` inside `ZStack(alignment: .topLeading)`.
  - Strictly **no full-screen uncropped preview**: the preview view itself is physically cropped to the aspect ratio rect to preserve an exact 1:1 spatial match between preview rendering and capture framing.
  - The viewfinder `GeometryReader` spans remaining safe-area height below `topBar`, while the compacted bottom control deck overlays cleanly at the bottom edge with translucent dark capsules (`Color.black.opacity(0.55)`) and a soft non-interactive gradient scrim (no `.ultraThinMaterial`). Passing the collapsed bottom-deck inset (`collapsedBottomDeckInset`) to `calculatePreviewRect` keeps `16:9` full-width edge-to-edge (zero side black bars) while vertically centering `4:3` and `1:1` symmetrically in the unobstructed gap between `topBar` and the collapsed bottom deck (remaining stationary when exposure sliders expand).
- **Stable SwiftUI View Identity:**
  - Zero `if / else` view branching per aspect ratio. The single persistent `CameraPreviewView` instance remains mounted across transitions, with aspect ratio changes driving only `.frame(width:height:)` and layout geometry.
- **Spring Animation & CALayer Synchronization:**
  - Aspect-ratio transitions animate via an interruptible spring animation.
  - In `PreviewUIView`, CALayer layout updates (`layoutSubviews`) are coordinated (e.g. disabling implicit `CATransaction` actions or synchronizing layer frame animations) to eliminate visual lag, frame tearing, or black flashes during resize.
- **Orientation:** App is locked to portrait via `Info.plist` (`UISupportedInterfaceOrientations = [UIInterfaceOrientationPortrait]`). Preview layer orientation remains aligned to `.portrait`.

### Camera vs. UI Frame Rates & Hardware Realities
- **Fixed 30fps Frame Duration on Bayer RAW:**
  - A steady 30fps camera cadence is accepted across the app as long as true linear Bayer RAW is preserved. 60fps exploration is dropped.
  - BOTH `activeVideoMinFrameDuration` and `activeVideoMaxFrameDuration` are explicitly set to `CMTime(value: 1, timescale: 30)`.
  - Durations are validated against `videoSupportedFrameRateRanges` prior to assignment.
  - If validation or duration assignment fails, the error must be logged explicitly in the debug panel rather than failing silently.
- **UI Refresh Rate & ProMotion (120Hz):**
  - By default, iOS caps `CADisplayLink` and UIKit rendering to 60Hz on iPhone, even on ProMotion displays.
  - To enable 120Hz ProMotion UI rendering, `Info.plist` must specify:
    ```xml
    <key>CADisableMinimumFrameDurationOnPhone</key>
    <true/>
    ```
  - `CADisplayLink.preferredFrameRateRange` is set to `CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)`.

### Dual-FPS Diagnostics & In-App Debug Panel
- **Camera FPS:** Counted via a debug-only `AVCaptureVideoDataOutput` configured with `alwaysDiscardsLateVideoFrames = true` and zero pixel processing, running on serial queue `com.rawcam.videoDataQueue`.
- **UI FPS:** Counted independently via `CADisplayLink` on the main runloop, reflecting the display link's true refresh cadence.
- **Display & Throttling:** Both readouts are presented side-by-side (e.g. `Cam: 30 fps | UI: 120 fps`). Updates to the UI are throttled to ~2Hz (every 0.5s).
- **In-App Debug Panel:** Accessible via button, presents active format telemetry, fallback decisions, on-demand per-lens reports, lens swap timings, and a "Copy to Clipboard" button (`UIPasteboard.general.string = text`).

---

## 5. Aspect-Ratio Preview-Rect & Normalized Crop Engine

Framing for different aspect ratios (4:3, 1:1, 16:9) is driven by pure mathematical functions located in `RawCamCore/PreviewGeometry.swift`, operating on standard Foundation types with zero AVFoundation/CoreMedia dependencies.

### Pure Function Definitions
```swift
public enum AspectRatio: String, CaseIterable, Identifiable, Sendable {
    case photo4x3 = "4:3"
    case widescreen16x9 = "16:9"
    case square1x1 = "1:1"
    
    public var id: String { rawValue }
    
    public var portraitRatio: CGFloat {
        switch self {
        case .photo4x3: return 3.0 / 4.0      // portrait width / height
        case .widescreen16x9: return 9.0 / 16.0
        case .square1x1: return 1.0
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

public func calculateNormalizedCropRect(aspectRatio: AspectRatio, sensorWidth: Int, sensorHeight: Int) -> CGRect {
    guard sensorWidth > 0, sensorHeight > 0 else { return .zero }
    
    let sW = CGFloat(sensorWidth)
    let sH = CGFloat(sensorHeight)
    let targetPortraitRatio = aspectRatio.portraitRatio
    
    switch aspectRatio {
    case .photo4x3:
        return CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        
    case .square1x1:
        let cropW = sH / sW
        let originX = (1.0 - cropW) / 2.0
        return CGRect(x: originX, y: 0.0, width: cropW, height: 1.0)
        
    case .widescreen16x9:
        let cropH = (sW * targetPortraitRatio) / sH
        let originY = (1.0 - cropH) / 2.0
        return CGRect(x: 0.0, y: originY, width: 1.0, height: cropH)
    }
}
```

---

## 6. Format Selection & Explicit Bayer Rule

RawCam guarantees genuine Bayer RAW capture without Apple computational processing.

### Explicit Format Selection Rule
Per lens, format selection is defined as a pure function in `RawCamCore/FormatSelector.swift`:
```swift
public struct PixelDimensions: Equatable, Hashable, Sendable {
    public let width: Int
    public let height: Int
    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
    public var pixelCount: Int { width * height }
}

public struct FormatDescriptor: Equatable, Sendable {
    public let id: String
    public let dimensions: PixelDimensions
    public let supportedMaxPhotoDimensions: [PixelDimensions]
    public let minFrameRate: Double
    public let maxFrameRate: Double
    public let rawFormats: [UInt32]
    public let bayerRawFormats: [UInt32]
    public var hasBayerRAW: Bool { !bayerRawFormats.isEmpty }
    
    public var supports30fps: Bool {
        maxFrameRate >= 29.9 && minFrameRate <= 30.01
    }
}

public enum FormatSelectionDecision: Equatable, Sendable {
    case selected(FormatDescriptor)
    case unsupported(reason: String)
}

public func selectOptimalFormat(candidates: [FormatDescriptor]) -> FormatSelectionDecision {
    let eligible = candidates.filter { $0.supports30fps && $0.hasBayerRAW }
    guard let best = eligible.max(by: {
        let maxA = $0.supportedMaxPhotoDimensions.map(\.pixelCount).max() ?? 0
        let maxB = $1.supportedMaxPhotoDimensions.map(\.pixelCount).max() ?? 0
        return maxA < maxB
    }) else {
        return .unsupported(reason: "No Bayer RAW format supporting 30fps found")
    }
    return .selected(best)
}
```

---

## 7. Multi-Lens Switching & Smoothness Architecture

RawCam provides honest, physical lens switching without software blur or simulated aperture effects.

### Empirical Physical Lens Profile (Verified on Hardware)
Runtime telemetry confirmed three physical back cameras on the test device:
1. **Ultrawide (`.5`):** `Back Ultra Wide Camera`, `ƒ/2.2`, `4032x3024`, True Bayer RAW `'bgg4'`, max photo dims up to `8064x6048`.
2. **Wide (`1x` / `2x`):** `Back Camera`, `ƒ/1.8`, `4032x3024`, True Bayer RAW `'bgg4'`, max photo dims up to `8064x6048`.
3. **Telephoto (`4x`):** `Back Telephoto Camera`, `ƒ/2.8`, Optical Factor `4x`, `4032x3024`, True Bayer RAW `'bgg4'`, max photo dims up to `8064x6048`.

### Smoothness & Latency Architecture
1. **Immediate Pending Highlight (Zero Main-Thread Latency):**
   - The button tap action in `LensSelectorView` directly and synchronously sets `state.pendingLens = option` on `@MainActor`.
   - Strictly zero snapshotting, zero image encoding, and zero `sessionQueue` calls on the tap path.
2. **Single Atomic Configuration Transaction:**
   - Physical input swaps must execute **exactly one** `beginConfiguration()` / `commitConfiguration()` cycle on `sessionQueue`.
   - Format candidates are resolved *within* or *prior to* committing the transaction.
   - Strictly DO NOT commit input change and then commit format change in separate transactions.
3. **First-Frame Reveal Mechanism:**
   - During a physical swap, a lightweight opaque/blur overlay masks the viewfinder.
   - The overlay remains visible until the **first sample buffer** arrives from the newly attached device via `AVCaptureVideoDataOutputSampleBufferDelegate`.
   - Once the first frame is confirmed on `videoDataQueue`, the engine posts to `@MainActor` to fade out the mask, completely concealing sensor initialization latency.
4. **Smooth 2x Zoom Ramping:**
   - Switching between `1x` and `2x` (same physical Wide sensor) uses:
     ```swift
     device.ramp(toVideoZoomFactor: targetZoom, withRate: rampRate)
     ```
   - Ramping provides smooth continuous optical interpolation instead of an abrupt single-frame step jump.
5. **30fps Lock Enforcement:**
   - Both `activeVideoMinFrameDuration` and `activeVideoMaxFrameDuration` are set to `CMTime(value: 1, timescale: 30)` after every swap.
   - Validation against `videoSupportedFrameRateRanges` must log any failure to the debug panel instead of skipping silently.
6. **Timing Instrumentation in Debug Panel:**
   - Tap-to-highlight time (`< 16ms`).
   - Tap-to-first-frame time.
   - Session reconfiguration duration (`session.beginConfiguration()` to `commitConfiguration()`).

### Open Architectural Question for Milestone 5 (Bayer RAW at 2x & 48MP Validation)
> [!IMPORTANT]
> **SDK Constraint & Milestone 5 Empirical Questions:** Per `AVCapturePhotoOutput.h`, requesting a Bayer RAW capture (`AVCapturePhotoOutput.isBayerRAWPixelFormat`) **forbids** `device.videoZoomFactor != 1.0` or `connection.videoScaleAndCropFactor != 1.0` (throwing `NSInvalidArgumentException`) and requires `photoQualityPrioritization = .speed`. Therefore, `2x` (`sensorCrop`) captures must reset `videoZoomFactor` to `1.0` before `capturePhoto` and restore `2.0` after capture completion, relying on DNG crop metadata (`kCGImagePropertyDNGDefaultCropOrigin` / `kCGImagePropertyDNGDefaultCropSize`) for framing alignment — whose preservation by `AVCapturePhoto.fileDataRepresentation(with:)` and empirical 48MP (`8064x6048`) vs 12MP delivery across lenses must be directly validated on device via `exiftool`.

---

## 8. Manual Exposure Engine, Hardware Clamping & Throttling Architecture

RawCam models exposure honestly around iPhone hardware constraints:

1. **Single `exposureMode` & Auto-to-Manual Seeding:**
   - `AVCaptureDevice.exposureMode = .custom` locks both exposure duration and ISO simultaneously via `setExposureModeCustom(duration:iso:completionHandler:)`.
   - When transitioning from `.auto` (`continuousAutoExposure`) to `.manual`, the engine seeds the untouched parameter from the device's current metered readout (`liveISO` / `liveDurationSeconds`) clamped to active hardware bounds.
   - Switching back to `AUTO` restores `.continuousAutoExposure` and cancels any queued manual throttle flush.

2. **Coalesced 10–15Hz Hardware Throttling:**
   - SwiftUI sliders mutate UI target state at 120Hz on `@MainActor` with zero blocking.
   - `ExposureThrottleGate` (`RawCamCore/ExposureModel.swift`) gates hardware writes to a minimum `0.075s` interval (~13.3 Hz), coalescing intermediate drag updates and scheduling a trailing-edge flush on `com.rawcam.sessionQueue` so final finger-lift positions always apply.

3. **Per-Lens Bounds Clamping, Post-Commit Carry-Over & 30fps Lock:**
   - `ExposureLimits` (`minISO`, `maxISO`, `minExposureDuration`, `min(maxExposureDuration, 1/30s)`) are read dynamically from `currentDevice.activeFormat` on startup and on every physical lens swap, and target values are re-clamped right before `setExposureModeCustom`.
   - Manual shutter is capped at `1/30s` (`1.0 / 30.0` seconds), keeping the `1/30s` frame-duration lock (`activeVideoMinFrameDuration = 1/30s`, `activeVideoMaxFrameDuration = 1/30s`) in place across both `.auto` and `.manual` modes.
   - Physical lens apertures (`AVCaptureDevice.lensAperture`) are read once per device attach on `sessionQueue` (no aperture KVO), strictly read-only, and never simulated.
   - On physical lens swaps in `.manual` mode, the atomic `beginConfiguration()` / `commitConfiguration()` transaction performs only input swap, pre-cached format, 30fps lock, and zoom; carried-over clamped manual exposure is applied **after `commitConfiguration()`** on `sessionQueue`.
   - Every `setExposureModeCustom` call immediately reads back actual `device.iso` and `device.exposureDuration` from hardware for diagnostics.
   - **After** active format assignment and **after `session.commitConfiguration()` completes** on each device attach, `automaticallyAdjustsVideoHDREnabled`, `isVideoHDREnabled` (if supported), and `isGlobalToneMappingEnabled` (if supported) are disabled under `lockForConfiguration()` (with a diagnostic-only ON/OFF toggle in `DebugPanelView` to evaluate on device the unverified hypothesis that HDR/GTM lifts base-ISO brightness), immediately followed by read-backs confirming `isVideoHDREnabled`, `isGlobalToneMappingEnabled`, post-toggle Bayer RAW availability, and the `1/30s` frame-duration lock intact.

4. **KVO Readout Separation:**
   - `NSKeyValueObservation` handles on `\.iso` and `\.exposureDuration` (never `\.lensAperture`) are invalidated cleanly across device swaps and `deinit`.
   - Live hardware values (`liveISO`, `liveDurationSeconds`) update cleanly on `@MainActor` without overwriting `targetISO` / `targetDurationSeconds` while `.manual` is active.

---

## 9. True Bayer RAW Capture Pipeline & Photos Persistence (Brief 005)

1. **Strict Bayer Format & Zero-Processing Guardrails:**
   - `photoOutput.isAppleProRAWEnabled` stays strictly `false` at all times.
   - `RawCamCore.selectBayerRawPixelFormat` picks strictly from formats where `AVCapturePhotoOutput.isBayerRAWPixelFormat` is `true` (preferring `'bgg4'`, never falling back to ProRAW or JPEG/HEIC, and passing `dngSupportedFormats: []` if `.dng` is absent from `availableRawPhotoFileTypes`).
   - `photoOutput.maxPhotoDimensions` (and 30fps Bayer-capable `activeFormat` selection, rather than bare `first(where:)` matching on `FormatCacheEntry.formatDimensions`) is negotiated to the largest dimension in `activeFormat.supportedMaxPhotoDimensions` (matching `resolutionPreference`) that preserves a valid Bayer RAW DNG format (`isBayerRAWPixelFormat && !isAppleProRAWPixelFormat` in `supportedRawPhotoPixelFormatTypes(for: .dng)`), caching the verified format subtype + dimension per `(DeviceKind, PhotoResolutionPreference)` on `sessionQueue` so warm lens switches stay single-transaction (with unverified swaps holding `setPendingSwap` until HDR/GTM, dimension probe, and zoom settle) and `setPhotoResolutionPreference` skips reconfiguration whenever the dimension already matches. `AVCapturePhotoSettings(rawPixelFormatType:)` explicitly sets `photoQualityPrioritization = .speed` (without touching deprecated `isAutoStillImageStabilizationEnabled`), `flashMode = .off`, `isAutoRedEyeReductionEnabled = false`, optional `rawEmbeddedThumbnailPhotoFormat` checked on `settings.availableRawEmbeddedThumbnailPhotoCodecTypes`, and `maxPhotoDimensions` to the selected target dimension (`<= photoOutput.maxPhotoDimensions`).
   - `photoOutput.connection(with: .video)` configures portrait EXIF orientation (`videoRotationAngle = 90` when supported) and verifies `videoScaleAndCropFactor == 1.0`.
   - `CameraEngine` retains each active `AVCapturePhotoCaptureDelegate` strongly (keyed by `settings.uniqueID`) until `didFinishCaptureForResolvedSettings` completes, and guards `isCaptureInFlight`, `isConfigured`, `session.isRunning`, and `photoConnection.isActive && photoConnection.isEnabled` on `com.rawcam.sessionQueue`.

2. **2x Zoom & Aspect Ratio Framing Alignment:**
   - Because AVFoundation throws `NSInvalidArgumentException` if `device.videoZoomFactor != 1.0` when capturing Bayer RAW, `2x` captures cancel any ramp and reset `device.videoZoomFactor = 1.0` on `com.rawcam.sessionQueue` immediately prior to `capturePhoto(with:delegate:)`, then restore `2.0` after `didFinishCaptureForResolvedSettings` (while gating concurrent zoom ramps/swaps until capture finishes).
   - `RawCamCore.calculateCaptureCrop` combines `calculateNormalizedCropRect` with `zoomFactor` and aligns `originX`, `originY`, `width`, `height` to even integers to preserve the 2x2 Bayer CFA grid phase. When `isFullSensor == true` (`4:3` `1x`), Apple's native crop tags are left untouched; when `!isFullSensor`, `AVCapturePhotoFileDataRepresentationCustomizer` clamps the even-aligned crop within `ActiveArea`/existing crop bounds when present (with automatic fallback to `photo.fileDataRepresentation()` if customizer flattening returns `nil`).

3. **Off-Main-Thread Serialization & Photos Persistence:**
   - `AVCapturePhotoCaptureDelegate` serializes the DNG and writes a temporary `.dng` file on a dedicated background capture-processing queue (`com.rawcam.captureProcessingQueue`), then saves via `PHPhotoLibrary.shared().performChanges` using `PHAssetCreationRequest.forAsset()` with `PHAssetResourceType.photo` and `shouldMoveFile = true` (using `options.contentType = .dng` on iOS 26+ and `.dng` URL extension inference on iOS 17–25 without deprecated `uniformTypeIdentifier`, avoiding 48MP in-memory buffer duplication).
   - Requires `NSPhotoLibraryAddUsageDescription` in `Info.plist` and checks `PHPhotoLibrary.authorizationStatus(for: .addOnly)` with explicit denied/restricted error messaging and Settings deep-link.
