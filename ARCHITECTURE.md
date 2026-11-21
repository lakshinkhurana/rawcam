# RawCam v2 Architecture

## 1. System Overview & Principles

RawCam v2 is built around three uncompromising engineering priorities:
1. **True Bayer RAW capture:** Pure linear sensor data without computational processing or Apple ProRAW tone mapping.
2. **Smoothness:** Viewfinder and UI must maintain 60fps without hitches, stutters, or frame drops.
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

## 3. Preview Layer & Frame Rate Diagnostics

The camera viewfinder uses `AVCaptureVideoPreviewLayer` embedded in SwiftUI via `UIViewRepresentable`.

### Lifecycle & Stability Guarantees
- **Dedicated UIView Subclass:** An internal `UIView` subclass overrides `layerClass` returning `AVCaptureVideoPreviewLayer.self`:
  ```swift
  final class PreviewUIView: UIView {
      override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
      var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
  }
  ```
- **Zero unnecessary re-layouts:** SwiftUI state re-evaluations must never re-create or re-attach the preview layer.
- **`updateUIView` restraint:** `updateUIView` must be a no-op or strictly limited to non-destructive updates. Layout adjustments are handled by UIKit layout cycles (`layoutSubviews`) or explicit geometry updates.
- **Gravity:** Standard video gravity is `.resizeAspectFill` to ensure a responsive, unskewed live feed across all device screens.
- **Orientation:** App is locked to portrait via `Info.plist` (`UISupportedInterfaceOrientations = [UIInterfaceOrientationPortrait]`). Preview layer orientation remains aligned to `.portrait`.

### Frame Rate & Exposure Tradeoff
- **Frame Duration Range:** Rather than locking frame duration to a fixed 1/60s, the camera device is configured with a dynamic range:
  - `activeVideoMinFrameDuration = CMTime(value: 1, timescale: 60)` (maximum frame rate: 60fps)
  - `activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)` (minimum frame rate: 30fps)
- **Exposure-Time Tradeoff:** This allows up to 1/30s exposure time under low-light conditions to maximize sensor signal-to-noise ratio (SNR) and avoid excessive digital noise, while sustaining a smooth 60fps in good light.

### Dual-FPS Diagnostics & In-App Debug Panel
- **Camera FPS:** Counted via a debug-only `AVCaptureVideoDataOutput` configured with `alwaysDiscardsLateVideoFrames = true` and zero pixel processing, running on a dedicated serial queue (`com.rawcam.videoDataQueue`). It measures the true delivery cadence of camera hardware frames.
- **UI FPS:** Counted independently via `CADisplayLink` on the main runloop, measuring actual screen rendering refresh.
- **Display & Throttling:** Both readouts are presented side-by-side (e.g. `Cam: 60 fps | UI: 60 fps`). State updates to the UI are throttled to ~2Hz (every 0.5s) to eliminate unnecessary view evaluation churn.
- **In-App Debug Panel:** An overlay sheet/panel accessible via button presents:
  - Formatted Probe A and Probe B hardware capabilities.
  - Active format details and still dimensions.
  - Fallback decisions.
  - A "Copy to Clipboard" button (`UIPasteboard.general.string`) allowing on-device testers to export diagnostic telemetry directly without host console access. Telemetry is also logged via `os_log`.

---

## 4. State Management & Decoupling

To sustain 60fps without hitching:
- **Observation Framework:** Use Swift's `@Observable` macro from `Observation` for lightweight, property-level tracking without full-view re-render cascades.
- **Strict MainActor Mutation Invariant:**
  - `@Observable` state properties are mutated **strictly on `@MainActor`**.
  - All background callbacks, delegate invocations from `sessionQueue` or `videoDataQueue`, and timer ticks must hop to `@MainActor` before updating any observable properties.
- **One-Way Data Flow:**
  - UI triggers user actions (e.g., tap lens button, slide exposure).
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

## 5. Aspect-Ratio Preview-Rect Engine

Framing for different aspect ratios (4:3, 1:1, 16:9) is driven by a single pure function.

### Pure Function Definition
```swift
enum AspectRatio: CaseIterable {
    case photo4x3
    case square1x1
    case widescreen16x9
}

func calculatePreviewRect(containerSize: CGSize, aspectRatio: AspectRatio) -> CGRect {
    guard containerSize.width > 0, containerSize.height > 0 else { return .zero }
    
    let targetRatio: CGFloat
    switch aspectRatio {
    case .photo4x3:
        targetRatio = 3.0 / 4.0 // Portrait aspect (w / h)
    case .square1x1:
        targetRatio = 1.0
    case .widescreen16x9:
        targetRatio = 9.0 / 16.0
    }
    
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
```

### Guarantees
- Single source of truth for viewfinder masking and coordinate transformation.
- Pure calculation with zero side-effects.
- Letterboxing/pillarboxing overlays derive their dimensions directly from the complement of the computed rect.

---

## 6. RAW Format Selection & Pure Decision Engine

RawCam guarantees genuine Bayer RAW capture without Apple computational processing.

### Rules & Invariants
- **Strict True Bayer RAW:** The capture format must satisfy:
  ```swift
  AVCapturePhotoOutput.isBayerRAWPixelFormat(pixelFormat) == true
  ```
- **ProRAW Exclusion:** Apple ProRAW formats (`kCVPixelFormatType_LossyLinearBayer_...` or Apple ProRAW processed containers) are strictly forbidden for the RAW path.
- **Priority Invariant (Bayer RAW > 60fps):**
  - Priority #1 is True Bayer RAW. If a chosen 60fps format strips true Bayer RAW support from `photoOutput.availableRawPhotoPixelFormatTypes`, the engine **must reject** that format, fall back to the format supporting Bayer RAW, and log the fallback decision.
- **Modern Dimensions API:** Query dimensions using `photoOutput.supportedMaxPhotoDimensions` / `photoOutput.maxPhotoDimensions` (`CMVideoDimensions`) instead of deprecated APIs (`highResolutionStillImageDimensions`).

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
   - Query and record the same properties under the 60fps candidate format.
3. **Format Decision & Fallback:**
   - Execute the pure format selection function.
   - If Probe B yields zero formats with `isBayerRAWPixelFormat == true`, revert device configuration to the format from Probe A and record the fallback notice.
4. **Attach Video Data Output:**
   - Attach `AVCaptureVideoDataOutput` **only after** both probes are complete and the final active format is selected and committed.

### Pure Format Selection Function (Testable Architecture)
To ensure complete testability without requiring hardware or mock AVFoundation objects:
```swift
struct FormatDescriptor: Equatable {
    let id: String
    let dimensions: CMVideoDimensions
    let maxPhotoDimensions: [CMVideoDimensions]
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
