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

## 3. Preview Layer, Sizing & Frame Rate Diagnostics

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
- **Fixed 30fps Frame Duration on Probe A:**
  - To prevent camera frame rate from dropping to ~17fps in low-light conditions under auto-exposure, BOTH `activeVideoMinFrameDuration` and `activeVideoMaxFrameDuration` are explicitly set to `CMTime(value: 1, timescale: 30)`.
  - Durations must be validated against `videoSupportedFrameRateRanges` prior to assignment.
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
- **In-App Debug Panel:** Accessible via button, presents Probe A/B capabilities, active format details, fallback decisions, and a "Copy to Clipboard" button (`UIPasteboard.general.string = text`) for direct on-device telemetry export.

---

## 4. State Management & Decoupling

To sustain smooth UI without hitching:
- **Observation Framework:** Use Swift's `@Observable` macro from `Observation` for lightweight, property-level tracking without full-view re-render cascades.
- **Strict MainActor Mutation Invariant:**
  - `@Observable` state properties are mutated **strictly on `@MainActor`**.
  - All background callbacks, delegate invocations from `sessionQueue` or `videoDataQueue`, and timer ticks must hop to `@MainActor` before updating any observable properties.
- **One-Way Data Flow:**
  - UI triggers user actions (e.g., tap lens button, slide exposure, switch aspect ratio).
  - Actions dispatch intent payloads to `CameraEngine` on the serial queue.
  - `CameraEngine` applies hardware changes and posts immutable state updates back to `MainActor`.
- **Permission State Handling:**
  - If camera authorization is denied or restricted, display a clean fallback view with an "Open Settings" button targeting `UIApplication.openSettingsURLString`.
- **Throttled Hardware Configuration:**
  - Continuous gestures (such as ISO, shutter speed, or zoom sliders) must not invoke `lockForConfiguration()` at frame rate.
  - Sliders update local UI state immediately, but hardware dispatch is debounced/throttled (maximum update rate: 10–15Hz or trailing-edge commits).
- **High-Frequency Isolation:**
  - Accelerometer/gyroscope data (e.g. 30Hz horizon leveling) must be isolated to dedicated subviews or Canvas layers so they do not invalidate the entire root view hierarchy.

---

## 5. Aspect-Ratio Preview-Rect & Normalized Crop Engine

Framing for different aspect ratios (4:3, 1:1, 16:9) is driven by pure mathematical functions located in `PreviewGeometry.swift`, operating on standard Foundation types with zero AVFoundation/CoreMedia dependencies.

### Pure Function Definitions
```swift
enum AspectRatio: String, CaseIterable, Identifiable {
    case photo4x3 = "4:3"
    case widescreen16x9 = "16:9"
    case square1x1 = "1:1"
    
    var id: String { rawValue }
    
    var portraitRatio: CGFloat {
        switch self {
        case .photo4x3: return 3.0 / 4.0      // portrait width / height
        case .widescreen16x9: return 9.0 / 16.0
        case .square1x1: return 1.0
        }
    }
}

func calculatePreviewRect(containerSize: CGSize, aspectRatio: AspectRatio) -> CGRect {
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

func calculateNormalizedCropRect(aspectRatio: AspectRatio, sensorWidth: Int, sensorHeight: Int) -> CGRect {
    guard sensorWidth > 0, sensorHeight > 0 else { return .zero }
    
    // Sensor is physically landscape (e.g. 4032 wide x 3024 high).
    // In portrait orientation:
    // - portrait height maps along the sensor's width axis (sensorWidth)
    // - portrait width maps along the sensor's height axis (sensorHeight)
    let sW = CGFloat(sensorWidth)
    let sH = CGFloat(sensorHeight)
    let targetPortraitRatio = aspectRatio.portraitRatio // (portrait w / portrait h)
    
    switch aspectRatio {
    case .photo4x3:
        // Native full sensor: (3024 / 4032) == (3 / 4)
        return CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        
    case .square1x1:
        // Portrait width = sH (3024). Portrait height cropped to match = sH (3024).
        // Normalized along sensor width (4032): 3024 / 4032 = 0.75
        let cropW = sH / sW // 0.75
        let originX = (1.0 - cropW) / 2.0 // 0.125
        return CGRect(x: originX, y: 0.0, width: cropW, height: 1.0)
        
    case .widescreen16x9:
        // Portrait height = sW (4032). Portrait width cropped to (9/16 * 4032) = 2268.
        // Normalized along sensor height (3024): 2268 / 3024 = 0.75
        let cropH = (sW * targetPortraitRatio) / sH // 0.75
        let originY = (1.0 - cropH) / 2.0 // 0.125
        return CGRect(x: 0.0, y: originY, width: 1.0, height: cropH)
    }
}
```

### Landscape Sensor Space & Normalized Values
- Physical camera sensors are arranged in landscape (`sensorWidth: 4032, sensorHeight: 3024`).
- `calculateNormalizedCropRect` takes plain `Int` parameters (`sensorWidth: Int, sensorHeight: Int`) so the unit math is 100% testable on Linux without Darwin CoreMedia headers.
- Returned unit coordinates `(0.0...1.0)` for a 4032x3024 sensor evaluate to:
  - `4:3`: `CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)`
  - `1:1`: `CGRect(x: 0.125, y: 0.0, width: 0.75, height: 1.0)`
  - `16:9`: `CGRect(x: 0.0, y: 0.125, width: 1.0, height: 0.75)`

---

## 6. RAW Format Selection & Empirical Hardware Truth

RawCam guarantees genuine Bayer RAW capture without Apple computational processing.

### Rules & Invariants
- **Strict True Bayer RAW:** The capture format must satisfy:
  ```swift
  AVCapturePhotoOutput.isBayerRAWPixelFormat(pixelFormat) == true
  ```
- **ProRAW Exclusion:** Apple ProRAW formats (`kCVPixelFormatType_LossyLinearBayer_...` or Apple ProRAW processed containers) are strictly forbidden for the RAW path.
- **Priority Invariant (Bayer RAW > 60fps):**
  - Priority #1 is True Bayer RAW. If a candidate 60fps format strips true Bayer RAW support from `photoOutput.availableRawPhotoPixelFormatTypes`, the engine **must reject** that format, fall back to the format supporting Bayer RAW, and log the fallback decision.
- **Modern Dimensions API:** Query dimensions using `photoOutput.supportedMaxPhotoDimensions` / `photoOutput.maxPhotoDimensions` (`CMVideoDimensions`) instead of deprecated APIs (`highResolutionStillImageDimensions`).

### Empirical Hardware Telemetry (Back Wide Camera)
Runtime telemetry from Brief 001 on the physical test device (`AVCaptureDeviceTypeBuiltInWideAngleCamera`):
*(Note: Device model references such as "iPhone 16 / iPhone18,1" originated from legacy workspace notes, not runtime hardware telemetry.)*

```
=== RawCam Hardware Telemetry ===
Device: Back Camera (AVCaptureDeviceTypeBuiltInWideAngleCamera)

[Probe A: Default Photo Preset]
Dimensions: 4032 x 3024
Max Frame Rate: 30.0 fps
Supported Max Photo Dims:
  - 4032 x 3024
  - 5712 x 4284
  - 8064 x 6048
Available RAW Formats (1):
  - 'bgg4' (0x62676734) | True Bayer: true
Has Bayer RAW: true

[Probe B: Candidate 60fps Format]
Dimensions: 4224 x 3024
Max Frame Rate: 60.0 fps
Supported Max Photo Dims:
  - 4224 x 3024
Available RAW Formats (0):
Has Bayer RAW: false

[Format Selection Decision]
FALLBACK: 60fps candidate format lacks true Bayer RAW support; reverting to default format. Reverting to: Probe A (photo preset)

[Active Final Hardware State]
Active Video Dimensions: 4032 x 3024
Active Max Frame Rate: 30.0 fps
Configured Max Photo Dimensions: 8064 x 6048
VideoDataOutput Active: true
```

### Empirical Observations & Open Questions
1. **Candidate 60fps Format Observation:** On this device, the tested 60fps candidate format (`4224x3024`) exposes zero RAW formats (`availableRawPhotoPixelFormatTypes == []`).
2. **Open Hardware Question:** *Are other candidate 60fps formats on this device RAW-capable?* This will be systematically cataloged across all lenses during the lens probe in Brief 003.
3. **48MP Bayer RAW Verification:** While `supportedMaxPhotoDimensions` reports capability up to `8064x6048`, actual Bayer RAW capture at 48MP is unverified by telemetry alone and must be directly validated during photo capture in Brief 005.

### Explicit Probe Ordering
1. **Probe A (Default Photo Preset):**
   - Configure `session.sessionPreset = .photo`.
   - Add `photoOutput` to session.
   - Commit configuration (`session.commitConfiguration()`).
   - Query and record: format dimensions, `photoOutput.supportedMaxPhotoDimensions`, `photoOutput.availableRawPhotoPixelFormatTypes`, and `AVCapturePhotoOutput.isBayerRAWPixelFormat($0)`.
2. **Probe B (Candidate 60fps Format):**
   - Select candidate 60fps format from `device.formats`.
   - In `device.lockForConfiguration()`, set `activeFormat`, set frame duration range (1/60s min, 1/30s max).
   - Commit configuration (`session.commitConfiguration()`).
   - Query and record the same properties under the candidate format.
3. **Format Decision & Fallback:**
   - Execute the pure format selection function.
   - If Probe B yields zero Bayer formats, revert to Probe A format, lock frame duration to 30fps (both min and max = 1/30s, validated against supported ranges), and log the fallback decision.
4. **Attach Video Data Output:**
   - Attach `AVCaptureVideoDataOutput` **only after** both probes are complete and the final active format is selected and committed.

### Pure Format Selection Function (Testable Architecture)
```swift
struct FormatDescriptor: Equatable {
    let id: String
    let dimensions: CMVideoDimensions
    let supportedMaxPhotoDimensions: [CMVideoDimensions]
    let maxFrameRate: Double
    let rawFormats: [OSType]
    let bayerRawFormats: [OSType]
    var hasBayerRAW: Bool { !bayerRawFormats.isEmpty }
}

enum FormatSelectionDecision: Equatable {
    case use60fps(FormatDescriptor)
    case fallbackToBayer(chosen: FormatDescriptor, reason: String)
    case unsupported(reason: String)
}

func selectOptimalFormat(photoPresetFormat: FormatDescriptor, candidate60fpsFormat: FormatDescriptor?) -> FormatSelectionDecision {
    guard let candidate = candidate60fpsFormat else {
        return photoPresetFormat.hasBayerRAW 
            ? .use60fps(photoPresetFormat) 
            : .unsupported(reason: "No Bayer RAW format available")
    }
    
    if candidate.hasBayerRAW {
        return .use60fps(candidate)
    } else if photoPresetFormat.hasBayerRAW {
        return .fallbackToBayer(chosen: photoPresetFormat, reason: "60fps candidate format lacks true Bayer RAW support")
    } else {
        return .unsupported(reason: "Neither candidate nor default format supports true Bayer RAW")
    }
}
```
