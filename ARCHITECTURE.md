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

### `RawCam` Target Scope
Located at `Sources/RawCam/`, this target contains platform-specific hardware integration:
- `CameraEngine.swift`: Maps `DeviceKind` to `AVCaptureDevice.DeviceType`, manages `AVCaptureSession` and serial queues.
- `CameraPreviewView.swift`: `UIViewRepresentable` backed by `AVCaptureVideoPreviewLayer`.
- Views: SwiftUI presentation layer (`ContentView`, `LensSelectorView`, `DebugPanelView`).

---

## 4. Preview Layer, Sizing & Frame Rate Diagnostics

The camera viewfinder uses `AVCaptureVideoPreviewLayer` embedded in SwiftUI via `UIViewRepresentable`.

### Preview View Sizing & Geometry Guarantees
- **Explicit Frame Sizing (No Full-Screen Overlays):**
  - `CameraPreviewView` is explicitly sized to the rect returned by `calculatePreviewRect(containerSize:aspectRatio:)`, with `.resizeAspectFill` inside it and a solid black background behind it.
  - Strictly **no full-screen preview with floating overlay bars**: the preview view itself is physically cropped to the aspect ratio rect to preserve an exact 1:1 spatial match between preview rendering and capture framing.
  - On tall iPhone screens, 4:3 native framing produces solid black letterbox bars at the top and bottom.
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

public func calculatePreviewRect(containerSize: CGSize, aspectRatio: AspectRatio) -> CGRect {
    guard containerSize.width > 0, containerSize.height > 0 else { return .zero }
    
    let targetRatio = aspectRatio.portraitRatio
    var rectWidth = containerSize.width
    var rectHeight = rectWidth / targetRatio
    
    if rectHeight > containerSize.height {
        rectHeight = containerSize.height
        rectWidth = rectHeight * targetRatio
    }
    
    let originX = (containerSize.width - rectWidth) / 2.0
    let originY = (containerSize.height - rectHeight) / 2.0
    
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

### Open Architectural Question for Milestone 5 (Bayer RAW at 2x)
> [!IMPORTANT]
> **Milestone 5 Open Question:** Does `AVCapturePhotoOutput` Bayer RAW capture apply `videoZoomFactor` at the sensor/DNG level, or does it deliver the unzoomed full-sensor frame requiring post-capture crop rect application? The preview at 2x must match the saved photo framing.
