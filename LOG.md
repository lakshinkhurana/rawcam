# Work Log

## Brief 001: Project Skeleton, Live Preview, Dual-FPS, 2-Config RAW Probe & In-App Debug Panel
- Implemented SwiftPM project skeleton (`Package.swift` targeting iOS 17+, Swift 5 language mode).
- Configured `Info.plist` with camera usage description and portrait-only orientation lock.
- Created `FormatSelector.swift` with pure value types `FormatDescriptor` and `FormatSelectionDecision`, plus pure function `selectOptimalFormat(photoPresetFormat:candidate60fpsFormat:)` enforcing true Bayer RAW selection with fallback.
- Implemented `CameraEngine` with serial `com.rawcam.sessionQueue` for all AVFoundation calls and `@Observable` `CameraState` mutated strictly on `@MainActor`.
- Implemented two-configuration RAW capability probe sequence: Probe A (`.photo` preset) and Probe B (candidate 60fps format with 1/60s min, 1/30s max frame duration) using modern `supportedMaxPhotoDimensions` and `maxPhotoDimensions` APIs before attaching video outputs.
- Attached `AVCaptureVideoDataOutput` on `com.rawcam.videoDataQueue` with `alwaysDiscardsLateVideoFrames = true` and zero pixel processing for camera frame cadence monitoring (`CameraFrameCounter`).
- Implemented `UIFrameCounter` using `CADisplayLink` on the main runloop measuring UI rendering refresh rate with retain cycle prevention.
- Throttled debug dual-FPS overlay updates to ~2Hz (0.5s interval).
- Implemented `CameraPreviewView` backed by `AVCaptureVideoPreviewLayer` in a dedicated `UIView` subclass with non-destructive `updateUIView`.
- Implemented `DebugPanelView` featuring scrollable diagnostic telemetry and a "Copy to Clipboard" button (`UIPasteboard.general.string`).
- Implemented `PermissionDeniedView` with an "Open Settings" button linking to `UIApplication.openSettingsURLString`.
- Implemented session interruption observers, runtime error recovery (`.mediaServicesWereReset`), and SwiftUI `scenePhase` lifecycle coordination in `RawCamApp`.
- Files changed/created:
  - `Package.swift`
  - `Info.plist`
  - `Sources/RawCam/Camera/FormatSelector.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Camera/CameraPreviewView.swift`
  - `Sources/RawCam/Camera/CameraFrameCounter.swift`
  - `Sources/RawCam/Camera/UIFrameCounter.swift`
  - `Sources/RawCam/Views/ContentView.swift`
  - `Sources/RawCam/Views/DebugPanelView.swift`
  - `Sources/RawCam/Views/PermissionDeniedView.swift`
  - `Sources/RawCam/RawCamApp.swift`
  - `LOG.md`
- Known issues: None. Verified clean compilation with `xtool dev build` (0 warnings).
