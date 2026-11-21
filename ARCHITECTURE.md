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
  - This holds a rock-solid 30fps floor in low light while matching the sensor's maximum Bayer RAW readout cadence.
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
- **In-App Debug Panel:** Accessible via button, presents active format telemetry, fallback decisions, on-demand per-lens reports, and a "Copy to Clipboard" button (`UIPasteboard.general.string = text`).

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

## 7. Multi-Lens Switching & Discovery Architecture

RawCam provides honest, physical lens switching without software blur or simulated aperture effects.

### Pure Model Decoupling (Zero AVFoundation in Model)
`LensDescriptor`, `LensOption`, and `DeviceKind` reside in `RawCamCore/LensManager.swift` with zero Apple framework imports:
```swift
public enum DeviceKind: String, Equatable, Sendable {
    case ultraWide
    case wide
    case telephoto
}

public enum LensOption: Equatable, Hashable, Identifiable, Sendable {
    case ultraWide              // ".5"
    case wide                   // "1x"
    case sensorCrop             // "2x"
    case telephoto(factor: Int) // e.g. "3x" or "5x"
    
    public var id: String { displayName }
    public var displayName: String {
        switch self {
        case .ultraWide: return ".5"
        case .wide: return "1x"
        case .sensorCrop: return "2x"
        case .telephoto(let factor): return "\(factor)x"
        }
    }
    public var zoomFactor: CGFloat {
        switch self {
        case .sensorCrop: return 2.0
        default: return 1.0
        }
    }
}

public struct LensDescriptor: Equatable, Sendable {
    public let option: LensOption
    public let deviceKind: DeviceKind
    public let physicalAperture: Float
    public var formattedAperture: String { "ƒ/\(String(format: "%.1f", physicalAperture))" }
}
```
`DeviceKind` is mapped to `AVCaptureDevice.DeviceType` strictly inside `CameraEngine`, enabling `RawCamTests` to run offline on Linux without Darwin frameworks.

### Physical Input Swap & Bayer RAW Verification
1. **Input Swap on `com.rawcam.sessionQueue`:**
   - On physical lens changes (`.ultraWide` <-> `.wide` / `.telephoto`), the engine swaps `AVCaptureDeviceInput` on `sessionQueue`.
   - Resets `device.videoZoomFactor = 1.0`.
   - Re-runs format selection (`selectOptimalFormat`) on the newly attached device to verify and lock in a format supporting `isBayerRAWPixelFormat == true`.
   - Re-applies 30fps lock (`activeVideoMinFrameDuration` and `activeVideoMaxFrameDuration` = 1/30s).
   - If a lens lacks true Bayer RAW support, a prominent warning is posted to `CameraState` (displayed in HUD and debug panel).
2. **Sensor Crop Switch (`1x` <-> `2x`):**
   - Operates on the same physical Wide sensor (`builtInWideAngleCamera`).
   - Does NOT swap device inputs or restart the capture session.
   - Sets `device.videoZoomFactor = 2.0` in `lockForConfiguration()`, safely clamped.
3. **Smooth Transition Mask & Fallback:**
   - Physical input swaps (100–200ms) are masked with a brief snapshot/freeze overlay that fades out smoothly once preview resumes.
   - If layer snapshotting is unreliable or empty, fall back to a brief blur/opaque overlay that fades out after the swap.
4. **Pending Lens Highlight & Tap Coalescing:**
   - When a lens button is tapped, immediately show a pending visual highlight on that button in the UI.
   - Rapid lens selector taps coalesce so the last tapped lens wins.
   - `CameraState.selectedLens` is confirmed on `@MainActor` only after the hardware transition and format selection are completed on `sessionQueue`.

### On-Demand Per-Lens Report (Clean Diagnostic Inspection)
- Triggered via an on-demand button in `DebugPanelView`.
- Inspects and displays the actual configuration for each discovered lens: physical aperture, active dimensions, max photo dimensions, Bayer RAW availability, frame rate, and the derived telephoto optical magnification factor.

### Open Architectural Question for Milestone 5 (Bayer RAW at 2x)
> [!IMPORTANT]
> **Milestone 5 Open Question:** Does `AVCapturePhotoOutput` Bayer RAW capture apply `videoZoomFactor` at the sensor/DNG level, or does it deliver the unzoomed full-sensor frame requiring post-capture crop rect application? The preview at 2x must match the saved photo framing.
