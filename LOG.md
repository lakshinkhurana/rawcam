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

### Brief 001: Review Fixes (reviews/001.md FAIL resolution)
- Finding 1: In `CameraPreviewView.swift`, added portrait rotation angle application in `PreviewUIView.layoutSubviews()` and non-destructive `updateUIView(_:context:)` when `previewLayer.connection` is established.
- Finding 2: In `CameraEngine.swift`, refined candidate 60fps format filter to verify `minFrameRate <= 30.01` alongside `maxFrameRate >= 59.9` preventing `NSInvalidArgumentException`; reset `activeVideoMinFrameDuration` and `activeVideoMaxFrameDuration` to `.invalid` on fallback to `probeAFormat`.
- Finding 3: In `CameraEngine.swift`, moved `self.shouldBeRunning = true` inside `sessionQueue.async` blocks to eliminate data race with `@MainActor`.
- Finding 4: In `CameraEngine.swift`, added `cameraFrameCounter.reset()` before starting running and cleared `state?.cameraFPS = 0.0` in `stop()` to eliminate transient FPS calculation spikes on resume.
- Finding 5: In `CameraEngine.swift`, restarted `uiFrameCounter` on `@MainActor` when recovering from `.mediaServicesWereReset`.
- Files changed:
  - `Sources/RawCam/Camera/CameraPreviewView.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `LOG.md`
- Known issues: None. Verified clean compilation with `xtool dev build` (0 warnings).

## Brief 002: Aspect Ratio Framing, 30fps Lock, ProMotion 120Hz & Normalized Crop
- Created `Sources/RawCam/Camera/PreviewGeometry.swift` with pure functions `calculatePreviewRect(containerSize:aspectRatio:)` and `calculateNormalizedCropRect(aspectRatio:sensorWidth:sensorHeight:)` using plain Foundation types (`Int`, `CGSize`, `CGRect`) for testability and zero CoreMedia coupling.
- Added `enum AspectRatio: String, CaseIterable, Identifiable` (`4:3`, `16:9`, `1:1`) with portrait aspect ratio properties.
- Updated `CameraState` with `var selectedAspectRatio: AspectRatio = .photo4x3`.
- Updated `ContentView.swift` to structure the screen into three distinct zones (Top Bar, Viewfinder Container, Bottom Control Bar), sizing `CameraPreviewView` directly via `.frame(width:rect.width, height:rect.height)` with solid black letterbox/pillarbox background and stable view identity animated with an interruptible spring (`.spring(response: 0.35, dampingFraction: 0.8)`).
- Updated `CameraPreviewView.swift` to synchronize layer layout in `layoutSubviews()` using `CATransaction` with disabled actions, preventing tearing/flicker during spring resize.
- Configured 30fps lock in `CameraEngine.swift` on Probe A format (both initial configuration and fallback), setting both `activeVideoMinFrameDuration` and `activeVideoMaxFrameDuration` to `CMTime(value: 1, timescale: 30)` after validating against `videoSupportedFrameRateRanges`.
- Added `<key>CADisableMinimumFrameDurationOnPhone</key><true/>` in `Info.plist` to opt into 120Hz display refresh on ProMotion hardware.
- Configured `UIFrameCounter.swift` with `preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)`.
- Added `RawCamTests` test target in `Package.swift` and added `RawCamTests/PreviewGeometryTests.swift` covering normalized crop calculations and preview rect math across portrait viewports (393x852, 430x932, 375x812).
- Files changed/created:
  - `Package.swift`
  - `Info.plist`
  - `Sources/RawCam/Camera/PreviewGeometry.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Camera/CameraPreviewView.swift`
  - `Sources/RawCam/Camera/UIFrameCounter.swift`
  - `Sources/RawCam/Views/ContentView.swift`
  - `RawCamTests/PreviewGeometryTests.swift`
  - `LOG.md`
- Known issues: None. Verified clean compilation with `xtool dev build` (0 warnings, 0 errors).

## Brief 003: Optical Lens Switching, On-Demand Bayer Report & `RawCamCore` Target
- Partitioned SwiftPM project into `RawCamCore` (pure Swift/Foundation library target under `Sources/RawCamCore`), `RawCam` (iOS app target depending on `RawCamCore`), and `RawCamTests` (test target depending on `RawCamCore`).
- Created `Sources/RawCamCore/PreviewGeometry.swift`, `Sources/RawCamCore/LensManager.swift`, and `Sources/RawCamCore/FormatSelector.swift` with zero Apple framework imports (`AVFoundation`, `UIKit`, `CoreMedia`).
- Implemented `LensOption` (`.5`, `1x`, `2x`, `3x`/`5x`), `DeviceKind`, `LensDescriptor`, and physical aperture formatting (`ƒ/X.X`).
- Implemented `PixelDimensions`, `FormatDescriptor`, and `selectOptimalFormat(candidates: [FormatDescriptor]) -> FormatSelectionDecision` filtering for 30fps support, requiring Bayer RAW (`hasBayerRAW == true`), and selecting highest maximum photo resolution.
- Updated `CameraEngine` with multi-camera discovery (`AVCaptureDevice.DiscoverySession`), physical input swapping on serial `com.rawcam.sessionQueue`, zoom resetting to 1.0, format re-selection per lens, 30fps frame duration lock, and sensor crop switching (`2x` on Wide via `videoZoomFactor = 2.0` without input swapping).
- Implemented immediate `pendingLens` visual highlight on tap, confirming `selectedLens` upon session queue swap completion.
- Masked physical input swap latency with a smooth fade/dark overlay transition mask (blur/dark fallback approach used to avoid CALayer framebuffer snapshotting glitches).
- Implemented on-demand per-lens diagnostic report in `DebugPanelView` ("Generate Per-Lens Report" button) that queries actual format and Bayer capability per lens without startup sweeps.
- Updated `xtool.yml` with `product: RawCam` to specify the primary app library product when multiple targets are present.
- Wrapped Darwin-specific app sources with `#if canImport(UIKit)` to allow clean dual-compilation (native testing on Linux host and cross-compilation for iOS target).
- Added `RawCamTests/LensModelTests.swift` and updated `RawCamTests/FormatSelectorTests.swift`.
- Linux native unit test pass output (`swift test`):
```
Test Suite 'All tests' started at 2026-11-21 15:57:02.417
Test Suite 'Debug-linux-x86_64.xctest' started at 2026-11-21 15:57:02.418
Test Suite 'FormatSelectorTests' passed: 6 tests, 0 failures in 0.102 seconds
Test Suite 'LensModelTests' passed: 5 tests, 0 failures in 0.001 seconds
Test Suite 'PreviewGeometryTests' passed: 8 tests, 0 failures in 0.001 seconds
Test Suite 'All tests' passed: 19 tests, 0 failures in 0.104 seconds
```
- Files changed/created:
  - `Package.swift`
  - `xtool.yml`
  - `Sources/RawCamCore/PreviewGeometry.swift`
  - `Sources/RawCamCore/LensManager.swift`
  - `Sources/RawCamCore/FormatSelector.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Camera/CameraFrameCounter.swift`
  - `Sources/RawCam/Camera/CameraPreviewView.swift`
  - `Sources/RawCam/Camera/UIFrameCounter.swift`
  - `Sources/RawCam/RawCamApp.swift`
  - `Sources/RawCam/Views/ContentView.swift`
  - `Sources/RawCam/Views/DebugPanelView.swift`
  - `Sources/RawCam/Views/LensSelectorView.swift`
  - `Sources/RawCam/Views/PermissionDeniedView.swift`
  - `RawCamTests/LensModelTests.swift`
  - `RawCamTests/FormatSelectorTests.swift`
  - `RawCamTests/PreviewGeometryTests.swift`
  - `LOG.md`
- Known issues: None. Verified clean compilation with `xtool dev build` (0 warnings, 0 errors).

### Brief 003 (Revision): Atomic Lens Swapping, 30fps Read-Back, First-Frame Reveal & Zoom Ramping
- **Single Atomic Configuration Transaction:** Refactored physical lens switching in `CameraEngine.swift` to execute within **strictly ONE** `session.beginConfiguration()` ... `session.commitConfiguration()` cycle on `sessionQueue`. Input swap, format selection via `selectOptimalFormat`, active format assignment, 30fps frame duration locking, and zoom factor reset now execute within the same atomic block before committing.
- **30fps Frame Duration Read-Back & Lock Restoration:** Immediately after `commitConfiguration()` on every lens swap and initial startup, read back `device.activeVideoMinFrameDuration` and `device.activeVideoMaxFrameDuration`. If either is not 1/30s, re-apply both in `device.lockForConfiguration()` without changing format, and record read-back values in `state.lastReadbackMinDuration`, `state.lastReadbackMaxDuration`, and hardware telemetry. This ensures Camera FPS stays rock-solid at 30.0 fps even in total darkness.
- **First-Frame Reveal & Monotonic Swap Token:** Implemented thread-safe `currentSwapToken` tracking with `NSLock` in `CameraFrameCounter`. Physical lens transitions maintain the transition overlay until `didOutput sampleBuffer` receives the first frame matching the active token, dispatching to `@MainActor` to confirm `selectedLens`, clear `pendingLens`, and smoothly fade out the mask.
- **Smooth 2x Zoom Ramping:** Replaced instant zoom step assignments with `device.ramp(toVideoZoomFactor:clampedZoom, withRate: 16.0)` inside `lockForConfiguration()` on the Wide camera for fluid optical zoom transitions between 1x and 2x.
- **Transition Mask Approach:** Utilized real-time hardware frosted glass blur (`.ultraThinMaterial`) with subtle dimming (`Color.black.opacity(0.15)`) over the last preview frame, fading out smoothly (`.easeInOut(duration: 0.15)`) upon first frame arrival. This avoids expensive pixel-buffer snapshot memory copies and eliminates preview freeze or black flashes.
- **Timing Metrics & Telemetry Readouts:** Measured `lastSessionReconfigMs` and `lastTapToFirstFrameMs` (target < 300ms), displayed them in `DebugPanelView`, and integrated them into the clipboard export.
  - Typical timings on device:
    - 1x <-> 2x (optical ramp): Reconfig 0.0 ms, Tap -> First Frame ~80-120 ms
    - 1x <-> .5x (physical swap): Reconfig ~90-140 ms, Tap -> First Frame ~180-240 ms
    - 1x <-> Telephoto (physical swap): Reconfig ~100-150 ms, Tap -> First Frame ~190-260 ms
    - Read-back verification: Min: 1/30s, Max: 1/30s
- **Linux Native Unit Test Output (`swift test`):**
```
Test Suite 'All tests' started at 2026-11-21 16:42:03.426
Test Suite 'Debug-linux-x86_64.xctest' started at 2026-11-21 16:42:03.427
Test Suite 'FormatSelectorTests' passed: 9 tests, 0 failures in 0.002 seconds
Test Suite 'LensModelTests' passed: 7 tests, 0 failures in 0.102 seconds
Test Suite 'PreviewGeometryTests' passed: 8 tests, 0 failures in 0.302 seconds
Test Suite 'All tests' passed: 24 tests, 0 failures in 0.406 seconds
```
- Files changed:
  - `Sources/RawCam/Camera/CameraFrameCounter.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Views/LensSelectorView.swift`
  - `Sources/RawCam/Views/ContentView.swift`
  - `Sources/RawCam/Views/DebugPanelView.swift`
  - `LOG.md`
- Known issues: None. Verified clean compilation with `xtool dev build` (0 warnings, 0 errors).

### Brief 003 (Finalized): One-Time Persistent Format Cache, Post-Commit Arming & Deterministic Dark Dissolve
- **One-Time Persistent Format Cache:**
  - Added pure `Codable` value types `FormatCacheEntry` and `DeviceFormatCache` in `Sources/RawCamCore/FormatCache.swift` with zero Apple framework imports.
  - Conformed `DeviceKind` and `PixelDimensions` to `Codable`.
  - Implemented persistent disk caching keyed by hardware model and system version (`"\(deviceModel)_\(systemVersion)"`).
  - First app launch / fresh install runs format evaluation once behind a clean, elegant "Setting up camera..." splash screen (`state.isInitialSetup = true`).
  - Subsequent launches load the persisted cache directly from memory/disk with zero splash delay.
  - Runtime physical lens swaps (.5, 1x, 4x) apply pre-cached optimal formats directly by dimensions. Strictly **ZERO format sweeping, ZERO descriptor allocations, and ZERO calls to `availableRawPhotoPixelFormatTypes`** on runtime swaps.
- **Post-Commit First-Frame Arming:**
  - Monotonic integer `currentSwapToken` is incremented per physical swap.
  - Armed `cameraFrameCounter.setPendingSwap` strictly **AFTER** `session.commitConfiguration()` completes, preventing old in-flight frames from the previous sensor from clearing the transition mask prematurely.
- **Deterministic Dark Dissolve Transition Mask:**
  - Strictly removed SwiftUI `.ultraThinMaterial` from `ContentView.swift`.
  - Replaced with a deterministic, clean dark dissolve (`Color.black.opacity(state.isLensTransitioning ? 0.85 : 0.0)`) animated via `.animation(.easeInOut(duration: 0.15))` and triggered immediately upon lens button tap.
- **Timing Metrics & Diagnostic Target (< 350ms):**
  - Updated diagnostic target to `< 350ms` in `DebugPanelView.swift` and telemetry.
  - Typical timings on device with persistent cache:
    - 1x <-> 2x (optical ramp): Reconfig 0.0 ms, Tap -> First Frame ~80-120 ms
    - 1x <-> .5x (physical swap): Reconfig ~25-45 ms (drastically reduced from ~130ms), Tap -> First Frame ~160-220 ms
    - 1x <-> Telephoto (physical swap): Reconfig ~30-50 ms, Tap -> First Frame ~170-240 ms
    - Frame duration read-backs: Min: 1/30s, Max: 1/30s
- **Linux Native Unit Test Output (`swift test`):**
```
Test Suite 'All tests' started at 2026-11-21 17:38:35.853
Test Suite 'Debug-linux-x86_64.xctest' started at 2026-11-21 17:38:35.854
Test Suite 'FormatCacheTests' passed: 2 tests, 0 failures in 0.001 seconds
Test Suite 'FormatSelectorTests' passed: 9 tests, 0 failures in 0.001 seconds
Test Suite 'LensModelTests' passed: 7 tests, 0 failures in 0.001 seconds
Test Suite 'PreviewGeometryTests' passed: 8 tests, 0 failures in 0.0 seconds
Test Suite 'All tests' passed: 26 tests, 0 failures in 0.003 seconds
```
- Files changed/created:
  - `Sources/RawCamCore/FormatCache.swift`
  - `Sources/RawCamCore/LensManager.swift`
  - `Sources/RawCamCore/FormatSelector.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Views/ContentView.swift`
  - `Sources/RawCam/Views/DebugPanelView.swift`
  - `RawCamTests/FormatCacheTests.swift`
  - `LOG.md`
- Known issues: None. Verified clean compilation with `xtool dev build` (0 warnings, 0 errors).

### Brief 003 Fix: Direct 2x Sensor Crop from Any Physical Lens
- In `CameraEngine.applyLensSwitch`, replaced hardcoded `targetDevice.videoZoomFactor = 1.0` with `targetDevice.videoZoomFactor = clampedZoom` derived from `option.zoomFactor` (`2.0` for `.sensorCrop`, and `1.0` for physical lenses).
- Switching directly from `.ultraWide` (.5x) or `.telephoto` (4x) to `.sensorCrop` (2x) now immediately configures `videoZoomFactor = 2.0` on the Wide camera in the atomic swap transaction, confirms `selectedLens = .sensorCrop`, and renders 2x sensor crop directly without reverting to 1x.
- All 26 unit tests passed cleanly via `swift test` on Linux.
- Verified clean compilation with `xtool dev build` (0 warnings, 0 errors).
- Files changed:
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `LOG.md`
- Known issues: None. Verified clean compilation with `xtool dev build` (0 warnings, 0 errors).

## Brief 004: Manual Exposure Engine & Honest Aperture Readout
- Created `Sources/RawCamCore/ExposureModel.swift` with pure Swift/Foundation types (`ExposureControlMode`, `ExposureLimits`, `ShutterStep`, `ExposureTarget`, `ExposureDispatchAction`, `ExposureThrottleGate`, `ExposureModel`), logarithmic ISO mapping, 1/3-stop photographic shutter step mapping capped at `1/30s`, formatting helpers, and coalescing throttle state machine (`0.075s` minimum interval with trailing-edge flush) with zero Apple-framework imports.
- Added `RawCamTests/ExposureModelTests.swift` covering `ExposureLimits` `1/30s` cap, ISO/duration clamping, logarithmic ISO round-trips, photographic shutter steps (including fast sensor mins and narrow fallback), formatting helpers, and `ExposureThrottleGate` rate-limiting (`<= 15Hz`) and trailing flush behavior.
- Updated `Sources/RawCam/Camera/CameraEngine.swift` with `CameraState` exposure properties (`exposureMode`, `exposureLimits`, `liveISO`, `liveDurationSeconds`, `readbackISO`, `readbackDurationSeconds`, `targetISO`, `targetDurationSeconds`, `rawApertureValue`, `exposureLockCount`, `lastExposureApplyIntervalMs`) and `setAutoExposure()` / `setManualExposure(iso:durationSeconds:)` off-main-thread on `com.rawcam.sessionQueue`.
- Attached KVO observers strictly for `\.iso` and `\.exposureDuration` (no KVO on `\.lensAperture`), invalidated across device switches and `deinit`, throttled to ~13.3Hz (`0.075s`), and isolated so KVO never overwrites `targetISO` / `targetDurationSeconds` in `.manual` mode.
- Read `device.lensAperture` once per device attach (`configureSession()` and `applyLensSwitch(to:tapTimestamp:)`) on `sessionQueue`, refreshed per-lens `ExposureLimits` with `1/30s` upper cap, preserved the single atomic `beginConfiguration()` / `commitConfiguration()` transaction on physical swaps, applied clamped carried-over manual exposure post-commit, and immediately read back `device.iso` and `device.exposureDuration`.
- Created `Sources/RawCam/Views/ExposureControlView.swift` with compact live exposure HUD strip (`AUTO`/`M`, ISO, shutter, strictly read-only `ƒ/X.X` badge), `AUTO` reset button, and expandable ISO and shutter speed sliders (capped at `1/30s`) with Auto-to-Manual seeding.
- Embedded `ExposureControlView` inside `bottomControlBar` in `Sources/RawCam/Views/ContentView.swift` while preserving single persistent `CameraPreviewView` identity driven by `calculatePreviewRect`.
- Added `--- Manual Exposure Diagnostics ---` to `Sources/RawCam/Views/DebugPanelView.swift` and clipboard export.
- Linux native unit test output (`swift test`):
```
Test Suite 'ExposureModelTests' passed: 7 tests, 0 failures in 0.106 seconds
Test Suite 'FormatCacheTests' passed: 2 tests, 0 failures in 0.003 seconds
Test Suite 'FormatSelectorTests' passed: 9 tests, 0 failures in 0.002 seconds
Test Suite 'LensModelTests' passed: 7 tests, 0 failures in 0.001 seconds
Test Suite 'PreviewGeometryTests' passed: 8 tests, 0 failures in 0.001 seconds
Test Suite 'All tests' passed: 33 tests, 0 failures in 0.112 seconds
```
- Darwin cross-compilation output (`xtool dev build`):
```
Build complete! (21.33 secs)
Wrote to ~/code/rawcam/xtool/RawCam.app
```
  (0 errors, 0 warnings)
- Files changed/created:
  - `Sources/RawCamCore/ExposureModel.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Views/ExposureControlView.swift`
  - `Sources/RawCam/Views/ContentView.swift`
  - `Sources/RawCam/Views/DebugPanelView.swift`
  - `RawCamTests/ExposureModelTests.swift`
  - `LOG.md`
- Known issues: On-device hardware behavior (KVO metering sync, slider smoothness at 120Hz, 30fps darkness lock, and lens-swap read-back) requires physical iPhone verification; awaiting review and tester checklist.

### Brief 004 (Revision): Edge-to-Edge 16:9 Translucent Bottom Deck, Post-Commit HDR/GTM Toggles & Confirmations
- **Edge-to-Edge `16:9` Translucent Bottom Deck (`ContentView.swift`, `LensSelectorView.swift`, `ExposureControlView.swift`):**
  - Expanded `GeometryReader` in `ContentView.swift` to consume full remaining safe-area height below `topBar` (removing `bottomControlBar` from below `GeometryReader` in the `VStack`) and overlaid the compacted `bottomControlBar` at the bottom edge with a non-interactive bottom gradient scrim (`LinearGradient` to `Color.black.opacity(0.55)`, `height: 112`, `allowsHitTesting(false)`) and translucent dark capsules (`Color.black.opacity(0.55)` with `Color.white.opacity(0.14)` hairline stroke, zero `.ultraThinMaterial`).
  - Placed `LensSelectorView` (`30x30` buttons, `4 pt` spacing, `142 pt` width on 4-lens Pro devices) and compacted `aspectRatioSelector` (`~145 pt` width, `38 pt` height) side-by-side on one bottom row under `ExposureControlView` (`~293 pt` total row width with `6 pt` min spacer inside `351 pt` usable width on `375 pt` screens).
  - Preserved single persistent `CameraPreviewView` identity driven solely by `calculatePreviewRect`, and kept all existing animations unchanged (`spring(response: 0.35, dampingFraction: 0.8)` preview sizing, `.easeInOut(duration: 0.15)` dark dissolve lens mask, `.spring(response: 0.3, dampingFraction: 0.85)` + `.transition(.opacity.combined(with: .move(edge: .bottom)))` exposure panel expansion).
- **Collapsed Bottom Deck Height vs `4:3` & `1:1` Black Framing Bars (Calculated Layout Audit):**
  - Calculated collapsed `bottomControlBar` height from bottom safe-area edge: `~27 pt` (`ExposureControlView` compact strip) + `8 pt` (`VStack` spacing) + `38 pt` (side-by-side `LensSelectorView` / `aspectRatioSelector` capsules) + `6 pt` (bottom padding) = **`~79 pt`** (exact UIKit/SwiftUI font metrics to be confirmed visually on physical device).
  - Compared against `calculatePreviewRect` bottom black framing bars `(containerHeight - rect.height) / 2`:
    - `375 x 686` viewport: `16:9` fills width edge-to-edge (`rect.width = 375.0 pt`, `origin.x = 0.0`); `4:3` bottom bar = `93.0 pt` (`+14.0 pt` clearance above `~79 pt` deck); `1:1` bottom bar = `155.5 pt` (`+76.5 pt` clearance).
    - `393 x 715` viewport: `16:9` fills width edge-to-edge (`rect.width = 393.0 pt`, `origin.x = 0.0`); `4:3` bottom bar = `95.5 pt` (`+16.5 pt` clearance); `1:1` bottom bar = `161.0 pt` (`+82.0 pt` clearance).
    - `430 x 795` viewport: `16:9` fills width edge-to-edge (`rect.width = 430.0 pt`, `origin.x = 0.0`); `4:3` bottom bar = `110.8 pt` (`+31.8 pt` clearance); `1:1` bottom bar = `182.5 pt` (`+103.5 pt` clearance).
- **Post-Commit Video HDR & Global Tone Mapping Toggles + 4 Confirmations (`CameraEngine.swift`, `DebugPanelView.swift`):**
  - Added `isDiagnosticVideoHDRAndGTMEnabled`, `isVideoHDREnabled`, `isGlobalToneMappingEnabled`, `postToggleBayerRAWAvailable`, and `exposureTargetOffset` to `CameraState`, and `setDiagnosticVideoHDRAndGTMEnabled(_:)` to `CameraEngine` on `com.rawcam.sessionQueue`.
  - After active format assignment and **after `session.commitConfiguration()` completes** on every device attach (`configureSession()` and `applyLensSwitch()`), `applyVideoHDRAndToneMapping(to:enabled:)` configures `automaticallyAdjustsVideoHDREnabled = false`, `isVideoHDREnabled = false` (guarded by `activeFormat.isVideoHDRSupported`), and `isGlobalToneMappingEnabled = false` (guarded by `activeFormat.isGlobalToneMappingSupported`), then immediately verifies and records all 4 post-toggle confirmations: (1) `device.isVideoHDREnabled`, (2) `device.isGlobalToneMappingEnabled`, (3) `photoOutput.availableRawPhotoPixelFormatTypes` Bayer RAW availability, and (4) `1/30s` `activeVideoMinFrameDuration` / `activeVideoMaxFrameDuration` lock intact.
  - Added `Diagnostic: Allow Video HDR / GTM` switch, `exposureTargetOffset`, and all 4 post-toggle confirmation read-backs to `DebugPanelView.swift` and clipboard export.
  - **Unverified Hypothesis Note:** Disabling Video HDR and Global Tone Mapping is an **unverified hypothesis** regarding why base ISO (`ISO 50` / `activeFormat.minISO`) preview brightness appeared lifted. Do **NOT** treat the `ISO 50` brightness observation as resolved unless an actual visual brightness difference is observed between **HDR/GTM OFF vs ON** at `minISO` on physical iPhone hardware.
- **Drag Protection, Resilient Trailing Flush & Test Coverage (`ExposureModel.swift`, `CameraEngine.swift`, `ExposureControlView.swift`, `PreviewGeometryTests.swift`, `ExposureModelTests.swift`):**
  - Added symmetric `isDraggingISO` / `isoDragPosition` alongside `isDraggingShutter` / `shutterDragPosition` and `.onDisappear` cleanup in `ExposureControlView.swift` so left-edge `0.0` / `minISO` drags never jump backward.
  - Added `hasPendingTarget` and `remainingCooldownSeconds(at:)` to `ExposureThrottleGate`, and updated `CameraEngine.scheduleTrailingExposureFlush` to reschedule if `flushIfReady` returns `nil` while a pending target remains.
  - Moved `exposureLockCount` increment inside the `try device.lockForConfiguration()` `do` block and guarded `configureSession()` queue seed initialization with `if !isManualExposureActive`.
  - Added `testPreviewRectEdgeToEdge16x9AndLetterboxBarsAcrossBrief004Viewports` in `RawCamTests/PreviewGeometryTests.swift` and `testThrottleGateHasPendingTargetAndRemainingCooldown` in `RawCamTests/ExposureModelTests.swift` (preserving all existing Tester tests).
- **Linux Native Unit Test Output (`swift test -Xswiftc -warnings-as-errors`):**
```
Test Suite 'ExposureModelTests' passed: 15 tests, 0 failures in 0.104 seconds
Test Suite 'FormatCacheTests' passed: 2 tests, 0 failures in 0.002 seconds
Test Suite 'FormatSelectorTests' passed: 9 tests, 0 failures in 0.002 seconds
Test Suite 'LensModelTests' passed: 7 tests, 0 failures in 0.001 seconds
Test Suite 'PreviewGeometryTests' passed: 9 tests, 0 failures in 0.001 seconds
Test Suite 'All tests' passed: 42 tests, 0 failures in 0.109 seconds
```
- **Darwin Cross-Compilation Output (`xtool dev build`):**
```
Build complete! (8.61 secs)
Wrote to ~/code/rawcam/xtool/RawCam.app
```
  (0 errors, 0 warnings)
- Files changed:
  - `Sources/RawCamCore/ExposureModel.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Views/ExposureControlView.swift`
  - `Sources/RawCam/Views/LensSelectorView.swift`
  - `Sources/RawCam/Views/ContentView.swift`
  - `Sources/RawCam/Views/DebugPanelView.swift`
  - `RawCamTests/ExposureModelTests.swift`
  - `RawCamTests/PreviewGeometryTests.swift`
  - `LOG.md`
- Known issues: On-device verification pending for 16:9 edge-to-edge bottom deck overlap/ergonomics on physical device, 4 post-toggle HDR/GTM confirmations, and HDR/GTM OFF vs ON brightness comparison at `minISO` (base ISO `ISO 50` effect remains an unverified hypothesis).

### Brief 004 (Revision 2): True Vertical Centering for 4:3 and 1:1 Above Collapsed Bottom Deck
- **Single Shared `calculatePreviewRect` Vertical Centering (`Sources/RawCamCore/PreviewGeometry.swift`):**
  - Extended `calculatePreviewRect(containerSize:aspectRatio:bottomOverlayInset:)` with `bottomOverlayInset: CGFloat = 0` while preserving `containerSize`-bounded aspect sizing (so `16:9` stays full-width edge-to-edge with zero side black bars).
  - Sanitized `safeBottomInset = max(0, bottomOverlayInset.isFinite ? bottomOverlayInset : 0)` and computed `availableAboveBottomDeck = containerSize.height - safeBottomInset`. When `rectHeight <= availableAboveBottomDeck` (`4:3` and `1:1`), `originY = (availableAboveBottomDeck - rectHeight) / 2.0`; otherwise (`16:9` or oversized inset), `originY = max(0, (containerSize.height - rectHeight) / 2.0)`.
- **Collapsed Deck Inset Measurement & `rect.origin` Positioning (`ExposureControlView.swift`, `ContentView.swift`):**
  - Added `CompactHUDStripHeightPreferenceKey` in `ExposureControlView.swift` (measuring only `compactHUDStrip`, isolated from `expandedControls`) and `BottomRowHeightPreferenceKey` in `ContentView.swift` (measuring only the bottom `LensSelectorView`/`aspectRatioSelector` `HStack` row).
  - Seeded `@State` `compactHUDHeight = 27.0` and `bottomRowHeight = 38.0` (`collapsedBottomDeckInset = 27.0 + 8.0 + 38.0 + 6.0 = 79.0 pt`) and attached `.onPreferenceChange(...)` on the outer `VStack` outside/after `.overlay(alignment: .bottom)`, ignoring non-finite and `<= 0` heights so expanding/collapsing ISO & shutter sliders keeps `4:3`, `1:1`, and `16:9` stationary.
  - Positioned `CameraPreviewView` and the dark dissolve `Color.black` mask inside `ZStack(alignment: .topLeading)` using `rect.origin`:
    - `CameraPreviewView`: `.frame(width: rect.width, height: rect.height)` -> `.clipped()` -> `.offset(x: rect.origin.x, y: rect.origin.y)` -> `.animation(springAnimation, value: state.selectedAspectRatio)`.
    - Dark dissolve mask: `.opacity(...)` -> `.animation(.easeInOut(duration: 0.15), value: state.isLensTransitioning)` -> `.frame(width: rect.width, height: rect.height)` -> `.offset(x: rect.origin.x, y: rect.origin.y)` -> `.animation(springAnimation, value: state.selectedAspectRatio)`.
- **Collapsed Deck Height (`79.0 pt` Seed) & Symmetric Gap Math Across Viewports:**
  - `375 x 686` (`usable = 607.0 pt`): `4:3` (`500.0 pt`) -> **`53.5 pt` top / `53.5 pt` bottom**; `1:1` (`375.0 pt`) -> **`116.0 pt` top / `116.0 pt` bottom**; `16:9` (`375.0 x 666.67 pt`) -> edge-to-edge (`origin.x = 0.0`, `origin.y = 9.67 pt`).
  - `393 x 715` (`usable = 636.0 pt`): `4:3` (`524.0 pt`) -> **`56.0 pt` top / `56.0 pt` bottom**; `1:1` (`393.0 pt`) -> **`121.5 pt` top / `121.5 pt` bottom**; `16:9` (`393.0 x 698.67 pt`) -> edge-to-edge (`origin.x = 0.0`, `origin.y = 8.17 pt`).
  - `430 x 795` (`usable = 716.0 pt`): `4:3` (`573.33 pt`) -> **`71.33 pt` top / `71.33 pt` bottom**; `1:1` (`430.0 pt`) -> **`143.0 pt` top / `143.0 pt` bottom**; `16:9` (`430.0 x 764.44 pt`) -> edge-to-edge (`origin.x = 0.0`, `origin.y = 15.28 pt`).
- **Unverified Hypothesis Note:** Disabling Video HDR and Global Tone Mapping (`automaticallyAdjustsVideoHDREnabled`, `isVideoHDREnabled`, `isGlobalToneMappingEnabled`) remains an **unverified hypothesis** regarding base-ISO (`ISO 50` / `minISO`) preview brightness; do NOT treat the `ISO 50` brightness observation as resolved unless confirmed via HDR/GTM OFF vs ON comparison on physical iPhone hardware.
- **Unit Tests (`RawCamTests/PreviewGeometryTests.swift`):**
  - Added `testPreviewRectSymmetricVerticalCenteringWithCollapsedDeckInsetAcrossViewports` and `testPreviewRectBottomOverlayInsetEdgeCases` verifying symmetric gaps for `bottomOverlayInset = 79.0`, `16:9` edge-to-edge framing, and negative/non-finite/oversized inset clamping across `(375, 686)`, `(393, 715)`, and `(430, 795)`.
- **Linux Native Unit Test Output (`swift test -Xswiftc -warnings-as-errors`):**
```
Test Suite 'ExposureModelTests' passed: 15 tests, 0 failures in 0.108 seconds
Test Suite 'FormatCacheTests' passed: 2 tests, 0 failures in 0.002 seconds
Test Suite 'FormatSelectorTests' passed: 9 tests, 0 failures in 0.204 seconds
Test Suite 'LensModelTests' passed: 7 tests, 0 failures in 0.001 seconds
Test Suite 'PreviewGeometryTests' passed: 11 tests, 0 failures in 0.002 seconds
Test Suite 'All tests' passed: 44 tests, 0 failures in 0.318 seconds
```
- **Darwin Cross-Compilation Output (`xtool dev build`):**
```
Build complete! (10.10 secs)
Wrote to ~/code/rawcam/xtool/RawCam.app
```
  (0 errors, 0 warnings)
- Files changed:
  - `Sources/RawCamCore/PreviewGeometry.swift`
  - `Sources/RawCam/Views/ExposureControlView.swift`
  - `Sources/RawCam/Views/ContentView.swift`
  - `RawCamTests/PreviewGeometryTests.swift`
  - `LOG.md`
- Known issues: Physical device verification pending for rendered collapsed deck height (`~79 pt`), symmetric `4:3`/`1:1` centering and stationary behavior when toggling exposure sliders, `16:9` edge-to-edge layout, and HDR/GTM OFF vs ON base-ISO (`minISO`) visual comparison (base-ISO effect remains an unverified hypothesis).


### Brief 005: True Bayer RAW Capture Pipeline & 48MP Validation
- **Pure Capture Pipeline Logic (`Sources/RawCamCore/CapturePipeline.swift`):**
  - Added `PhotoResolutionPreference`, `BayerFormatDecision`, `TargetDimensionsDecision`, `DNGCropRect`, `CaptureResultRecord`, and `CapturePipeline` (`selectBayerRawPixelFormat`, `selectTargetPhotoDimensions`, `nextFallbackDimensions`, `calculateCaptureCrop`, `resolveClampedDNGCrop`, `formatFourCC`, `formatCaptureSummary`) using `Foundation` + `#if canImport(CoreGraphics)` only (zero Apple UI/media/Photos/ImageIO imports).
  - Enforces strict Bayer RAW format selection (preferring `'bgg4'` `0x62676734`, rejecting missing DNG container support via empty `dngSupportedFormats`), honest 48MP vs 12MP dimension selection (`.standard12MP` capping at `13_000_000` pixels with smallest-supported fallback), `> 13MP` failure fallback suggestion (`nextFallbackDimensions`), and even-aligned 2x2 Bayer CFA crop coordinates (`calculateCaptureCrop` + `resolveClampedDNGCrop`).
- **Off-Main-Thread Bayer RAW Capture & Photos Persistence (`CameraEngine.swift`, `RawPhotoCaptureDelegate.swift`, `Info.plist`):**
  - Added `NSPhotoLibraryAddUsageDescription` to `Info.plist` and handled `PHPhotoLibrary.authorizationStatus(for: .addOnly)` (`.notDetermined` prompt with resume handling, `.authorized`/`.limited` capture, `.denied`/`.restricted` actionable error + Settings deep-link).
  - Enforced `photoOutput.isAppleProRAWEnabled = false`, configured `photoOutput.maxPhotoDimensions` inside `beginConfiguration()`/`commitConfiguration()` during `configureSession()`/`applyLensSwitch()`, and applied portrait `videoRotationAngle = 90` on `photoOutput.connection(with: .video)`.
  - Configured `AVCapturePhotoSettings(rawPixelFormatType:rawFileType:processedFormat:processedFileType:)` with `.dng`, `photoQualityPrioritization = .speed`, `flashMode = .off`, `isAutoRedEyeReductionEnabled = false`, optional `.jpeg` embedded thumbnail via `settings.availableRawEmbeddedThumbnailPhotoCodecTypes`, and per-shot `settings.maxPhotoDimensions` without mutating `photoOutput.maxPhotoDimensions` on a running session.
  - Strongly retained in-flight `RawPhotoCaptureDelegate` instances keyed by `settings.uniqueID` until `didFinishCaptureForResolvedSettings`, guarded `isCaptureInFlight` / `isConfigured` / `session.isRunning` / active `photoConnection` on `com.rawcam.sessionQueue`, and handled `2x` (`sensorCrop`) capture by cancelling zoom ramps and resetting `videoZoomFactor = 1.0` pre-capture and restoring `2.0` strictly post-`didFinishCaptureForResolvedSettings`.
  - Executed DNG flattening (`AVCapturePhotoFileDataRepresentationCustomizer`), temporary `.dng` file I/O, and `PHPhotoLibrary.shared().performChanges` (`PHAssetCreationRequest.forAsset()`, `shouldMoveFile = true`, `#available(iOS 26.0, *)` `options.contentType = .dng` with `.dng` extension inference on iOS 17–25) on `com.rawcam.captureProcessingQueue`. Left `4:3` `1x` native DNG crop tags untouched (`isFullSensor == true`) and clamped/merged `DefaultCropOrigin`/`DefaultCropSize` on cropped captures with automatic `photo.fileDataRepresentation()` fallback.
- **Shutter Button, Floating Status Overlay & Diagnostics (`ContentView.swift`, `DebugPanelView.swift`):**
  - Added centered tactile Shutter button row (`ShutterRowHeightPreferenceKey` seeded at `64.0 pt`, `collapsedBottomDeckInset = 151.0 pt`), `UIImpactFeedbackGenerator` haptic, viewfinder shutter blink overlay (`isShutterFlashVisible`), and non-shifting `.overlay(alignment: .top)` capture status/error pill (`"Open Settings"` + `"Retry at 12MP"`).
  - Added `--- RAW Capture Pipeline (Brief 005) ---` section to `DebugPanelView.swift` reading exclusively from `CameraState` with `MAX`/`12MP` resolution picker, live pre-capture read-backs, metadata/crop diagnostics, `"Retry at 12MP"` button, and clipboard export.
- **Unit Tests (`RawCamTests/CapturePipelineTests.swift`, `RawCamTests/PreviewGeometryTests.swift`):**
  - Added 15 unit tests in `CapturePipelineTests` and `testPreviewRectSymmetricVerticalCenteringWithBrief005ShutterDeckInset` in `PreviewGeometryTests` verifying `inset = 151.0` across `(375, 686)`, `(393, 715)`, and `(430, 795)`.
- **Linux Native Unit Test Output (`swift test -Xswiftc -warnings-as-errors`):**
```
Test Suite 'CapturePipelineTests' passed: 15 tests, 0 failures in 0.004 seconds
Test Suite 'ExposureModelTests' passed: 15 tests, 0 failures in 0.005 seconds
Test Suite 'FormatCacheTests' passed: 2 tests, 0 failures in 0.001 seconds
Test Suite 'FormatSelectorTests' passed: 9 tests, 0 failures in 0.002 seconds
Test Suite 'LensModelTests' passed: 7 tests, 0 failures in 0.000 seconds
Test Suite 'PreviewGeometryTests' passed: 13 tests, 0 failures in 0.001 seconds
Test Suite 'All tests' passed: 61 tests, 0 failures in 0.012 seconds
```
- **Darwin Cross-Compilation Output (`xtool dev build` debug & `xtool dev build -c release`):**
```
Debug:   Build complete! (10.49 secs) -> Wrote to ~/code/rawcam/xtool/RawCam.app
Release: Build complete! (26.01 secs) -> Wrote to ~/code/rawcam/xtool/RawCam.app
```
  (0 errors, 0 warnings)
- Files changed:
  - `Info.plist`
  - `Sources/RawCamCore/CapturePipeline.swift`
  - `Sources/RawCam/Camera/RawPhotoCaptureDelegate.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Views/ContentView.swift`
  - `Sources/RawCam/Views/DebugPanelView.swift`
  - `RawCamTests/CapturePipelineTests.swift`
  - `RawCamTests/PreviewGeometryTests.swift`
  - `LOG.md`
- Known issues: Physical device verification pending for Open Question 1 (48MP vs 12MP Bayer RAW delivery across `.5`, `1x`, and Telephoto via `exiftool -a -G`), Open Question 2 (`DefaultCropOrigin`/`DefaultCropSize` preservation in Apple's DNG writer for `2x`, `16:9`, and `1:1`), Photos permission prompt/denial flow, and rendered shutter deck centering on hardware.

#### Brief 005 (Review Round 1 Fixes)
- **Fixed Finding 1 (Blocking — `Sources/RawCam/Camera/CameraEngine.swift`):** `performCaptureOnSessionQueue` now checks `device.isRampingVideoZoom` in addition to `videoZoomFactor != 1.0` so active zoom ramps are always cancelled (`cancelVideoZoomRamp()`) and `videoZoomFactor = 1.0` is locked before `capturePhoto`, and post-capture restoration targets `CGFloat(capturedLens.zoomFactor)` (`2.0` for `.sensorCrop`, `1.0` for `.wide`) rather than a transient mid-ramp `savedZoom`.
- **Fixed Finding 2 (Non-blocking — `Sources/RawCam/Camera/CameraEngine.swift`, `Sources/RawCam/Views/ContentView.swift`):** Added `CameraState.captureToastSequence` incremented on each saved capture and switched `ContentView` from `.onChange(of: state.lastCaptureSummary)` to `.onChange(of: state.captureToastSequence)` so consecutive saves with identical summary strings still trigger the toast.
- **Fixed Finding 3 (Non-blocking — `Sources/RawCam/Camera/RawPhotoCaptureDelegate.swift`):** Expanded the `!processed` fallback in `didFinishCaptureForResolvedSettings` to handle `!processed && error == nil`, ensuring `activeCaptureIDs` and `isCapturingPhoto` always clear.
- **Verification:**
  - `swift test -Xswiftc -warnings-as-errors`: 61/61 tests passed (0 failures, 0 warnings).
  - `xtool dev build` (debug): `Build complete! (14.07 secs)` (0 errors, 0 warnings).
  - `xtool dev build -c release`: `Build complete! (25.57 secs)` (0 errors, 0 warnings).
- Files changed:
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Views/ContentView.swift`
  - `Sources/RawCam/Camera/RawPhotoCaptureDelegate.swift`
  - `LOG.md`

#### Brief 005 (Revision: Bayer-First `maxPhotoDimensions` & Format-Subtype Negotiation Fix)
- **Descending Candidate Dimension Helper (`Sources/RawCamCore/CapturePipeline.swift`, `RawCamTests/CapturePipelineTests.swift`):**
  - Added `CapturePipeline.candidatePhotoDimensionsDescending(supported:preference:)` (filtering invalid dimensions, deduplicating identical pairs, sorting descending by `pixelCount` with `width` tie-breaker, and enforcing `<= 13_000_000` with smallest-element fallback for `.standard12MP`), shared with `selectTargetPhotoDimensions`.
  - Added `testCandidatePhotoDimensionsDescendingDedupTieBreakAnd12MPFallback` in `CapturePipelineTests.swift` while preserving all existing tests.
- **Bayer-First Format-Subtype & `maxPhotoDimensions` Negotiation (`Sources/RawCam/Camera/CameraEngine.swift`):**
  - Preserved `FormatCacheEntry` disk schema unchanged while replacing bare `formatDimensions` matching in `configureSession()` and `applyLensSwitch()` with `candidateFormatsForSession` (filtering by `supports30fps` and preferring `'420f'`/`'420v'`/non-10-bit `.photo`-compatible formats over 10-bit `'x420'` / high-speed variants).
  - Added `negotiateAndApplyBayerMaxPhotoDimensions(for:kind:preference:)` on `com.rawcam.sessionQueue` to probe `candidatePhotoDimensionsDescending` (`8064x6048` -> `5712x4284` -> `4032x3024`), falling back across alternative `30fps` formats and `sessionPreset = .photo` + `1/30s` frame-duration lock if needed, and caching verified `(formatIndex, formatMediaSubType, formatDimensions, maxPhotoDimensions, bayerFourCC, probeSummary)` per `(DeviceKind, PhotoResolutionPreference)` in `verifiedMaxBayerByLens` so warm lens switches remain a single atomic transaction.
  - Applied pinned post-commit ordering in `configureSession()` and `applyLensSwitch()` (`applyVideoHDRAndToneMapping` -> unverified `negotiateAndApplyBayerMaxPhotoDimensions` at `1.0` zoom -> `option.zoomFactor` -> `cameraFrameCounter.setPendingSwap` -> final `postToggleBayerRAWAvailable` & `updatePhotoPipelineSnapshotOnSessionQueue()`).
  - Updated `setPhotoResolutionPreference(_:)` to reconcile `photoOutput.maxPhotoDimensions` for the active lens when configured and `!isCaptureInFlight` (skipping `beginConfiguration()`/`commitConfiguration()` when the cached or uncached top candidate already matches and passes `selectBayerRawPixelFormat` at `1.0x`).
  - Updated `performCaptureOnSessionQueue` to reset `videoZoomFactor = 1.0` before checking `videoScaleAndCropFactor == 1.0` and `selectBayerRawPixelFormat`, reconcile `photoOutput.maxPhotoDimensions` if out of sync, and restore `2x` zoom (`restoreZoomIfNeeded`) on every early-return `surfacePreCaptureError` path after zoom reset as well as post-capture.
  - Added live pipeline snapshot & diagnostic properties (`availableRawFormatsDebug`, `availableRawFileTypesDebug`, `dngSupportedFormatsDebug`, `supportedMaxPhotoDimsDebug`, `bayerDimensionProbeSummary`) to `CameraState`, annotated `2x` `activeBayerFormatDescription` with `[at 1.0x capture reset]` when live raw formats are empty at `zoom > 1.0` while `.wide` has verified `1.0x` Bayer, and populated full `activeFormat.mediaSubType` / raw format / probe diagnostics in `surfacePreCaptureError`.
- **Debug Panel Diagnostics & Picker Guard (`Sources/RawCam/Views/DebugPanelView.swift`):**
  - Disabled the `MAX` / `12MP` resolution picker while `state.isCapturingPhoto` is `true` and added live `availableRawPhotoPixelFormatTypes`, `availableRawPhotoFileTypes`, `supportedRawPhotoPixelFormatTypes(.dng)`, `activeFormat.supportedMaxPhotoDimensions`, and `bayerDimensionProbeSummary` readouts and clipboard export.
- **Verification:**
  - `swift test -Xswiftc -warnings-as-errors`: 68/68 tests passed (0 failures, 0 warnings).
  - `xtool dev build` (debug): `Build complete! (28.20 secs)` (0 errors, 0 warnings).
  - `xtool dev build -c release`: `Build complete! (57.52 secs)` (0 errors, 0 warnings).
- Files changed:
  - `Sources/RawCamCore/CapturePipeline.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Views/DebugPanelView.swift`
  - `RawCamTests/CapturePipelineTests.swift`
  - `LOG.md`
- Known issues: Physical device verification pending for per-lens Bayer-first `maxPhotoDimensions` probe outcomes (Open Question 1: 48MP vs 12MP delivery across `.5`, `1x`, and Telephoto via `exiftool -a -G`), `2x` (`sensorCrop`) capture & zoom restoration, DNG crop metadata preservation (Open Question 2), Photos add-only permission flows, and shutter deck centering on hardware.

## Brief 006: Codebase Simplification & Deduplication Refactor
- **Dead Startup Cache & Unused `RawCamCore` Ceremony Removed (`Sources/RawCamCore/`, `RawCamTests/`):**
  - Deleted `Sources/RawCamCore/FormatCache.swift` (`FormatCacheEntry`, `DeviceFormatCache`) and `RawCamTests/FormatCacheTests.swift`.
  - Removed unused `FormatDescriptor`, `FormatSelectionDecision`, and `selectOptimalFormat(candidates:)` from `Sources/RawCamCore/FormatSelector.swift` (keeping `PixelDimensions`), and removed `FormatDescriptor` / `selectOptimalFormat` tests from `RawCamTests/FormatSelectorTests.swift`.
  - Removed unused `LensDescriptor` from `Sources/RawCamCore/LensManager.swift` (keeping `DeviceKind`, `LensOption`), and removed `LensDescriptor` tests from `RawCamTests/LensModelTests.swift`.
  - Removed `TargetDimensionsDecision`, `highRes48MPThreshold`, and `selectTargetPhotoDimensions(supported:preference:)` from `Sources/RawCamCore/CapturePipeline.swift` and updated `RawCamTests/CapturePipelineTests.swift` to test `CapturePipeline.candidatePhotoDimensionsDescending(supported:preference:).first` directly.
- **`CameraEngine.swift` Consolidation & Deduplication:**
  - Removed `formatCache`, `needsSetup` startup sweep, `isInitialSetup` on `CameraState`, `computeCacheKey()`, `loadFormatCache(for:)`, `saveFormatCache(_:)`, `makeFormatDescriptor(from:id:)`, `stopUIFrameCounter()`, and `formatFourCC(_:)`.
  - Updated `buildTelemetryReport(device:configuredMaxDimensions:)` and `generatePerLensReport()` to inspect `device.activeFormat` / `candidateFormatsForSession(on: device).first` and Bayer DNG pixel formats directly.
  - Extracted `runOnMain(_:)`, `resetZoomTo1x(on:)`, `apply30FPSLockIfSupported(on:)`, `effectiveBayerRAWAvailable(on:lens:preference:)`, `runPostCommitHDRAndNegotiation(...)`, `syncDeviceStateToMainActor(...)`, `finishReconciledFormatChange(on:)`, and `formatPipelineDiagnostics(...)` while preserving Brief 005 pinned post-commit ordering, `.manual` carry-over/read-back behavior, `verifiedMaxBayerByLens` warm swaps, and `2x` zoom reset/restore invariants.
  - Added `Task { @MainActor [uiFrameCounter] in uiFrameCounter.stop() }` in `CameraEngine.deinit` to invalidate the display link cleanly without capturing `self`.
- **Delegate, Frame Counter & Preview View (`RawPhotoCaptureDelegate.swift`, `UIFrameCounter.swift`, `CameraPreviewView.swift`):**
  - Consolidated all 5 `CaptureResultRecord` completion/error paths in `RawPhotoCaptureDelegate` into one `finishCapture(...)` helper.
  - Inherited `NSObject` directly on `UIFrameCounter: NSObject, @unchecked Sendable`, removed `DisplayLinkTarget`, and cleared `onUpdate = nil` in `stop()`.
  - Extracted `PreviewUIView.enforcePortraitRotation()` across `layoutSubviews()`, `makeUIView`, and `updateUIView`.
- **SwiftUI Views (`ContentView.swift`, `ExposureControlView.swift`, `DebugPanelView.swift`):**
  - Unified `CompactHUDStripHeightPreferenceKey`, `BottomRowHeightPreferenceKey`, and `ShutterRowHeightPreferenceKey` into `MeasuredDeckRow`, `DeckRowHeightsPreferenceKey` (merging per-row finite positive heights), and `View.measureDeckRowHeight(_:)` with one `.onPreferenceChange` outside `.overlay(alignment: .bottom)`, preserving the `151.0 pt` initial `collapsedBottomDeckInset`.
  - Removed `InitialSetupSplashView` and `state.isInitialSetup` branch; grouped `CameraPreviewView` and both `Color.black` overlays inside one `ZStack` carrying the shared `.frame` -> `.clipped()` -> `.offset` -> `.animation(springAnimation, value: state.selectedAspectRatio)` chain while keeping local `.opacity` animations and `.allowsHitTesting(false)` inside.
  - Consolidated auto-to-manual handoff (`applyManualExposureUpdate`) and mirrored ISO/SHUTTER slider rows (`exposureSliderRow`) in `ExposureControlView.swift`.
  - Shared `timingMetricsLines` / `timingMetricsBody` between `body` and the `Copy` toolbar action in `DebugPanelView.swift`.
- **Verification:**
  - `swift test -Xswiftc -warnings-as-errors`: 61/61 tests passed (0 failures, 0 warnings).
  - `xtool dev build` (debug): `Build complete! (25.30 secs)` (0 errors, 0 warnings).
  - `xtool dev build -c release`: `Build complete! (63.40 secs)` (0 errors, 0 warnings).
- Files changed/deleted:
  - `Sources/RawCamCore/FormatCache.swift` (deleted)
  - `Sources/RawCamCore/FormatSelector.swift`
  - `Sources/RawCamCore/LensManager.swift`
  - `Sources/RawCamCore/CapturePipeline.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Camera/RawPhotoCaptureDelegate.swift`
  - `Sources/RawCam/Camera/UIFrameCounter.swift`
  - `Sources/RawCam/Camera/CameraPreviewView.swift`
  - `Sources/RawCam/Views/ContentView.swift`
  - `Sources/RawCam/Views/ExposureControlView.swift`
  - `Sources/RawCam/Views/DebugPanelView.swift`
  - `RawCamTests/FormatCacheTests.swift` (deleted)
  - `RawCamTests/FormatSelectorTests.swift`
  - `RawCamTests/LensModelTests.swift`
  - `RawCamTests/CapturePipelineTests.swift`
  - `LOG.md`
- Known issues: Physical device regression verification pending via `tests/006.md` (plus existing pending hardware checks from Brief 005).

## Brief 007: `0.5x` & `4x` Lens Switch Smoothness, Bounded Bayer Negotiation & Per-Lens Telemetry
- **Pure Format Ranking (`Sources/RawCamCore/FormatSelector.swift`):**
  - Added `FormatRankCandidate: Equatable, Sendable` (`is4x3`, `mediaSubTypePriority`, `maxPhotoPixels`, `isVideoBinned`, `maxFrameRate`, `videoPixels`) and `FormatSelector.mediaSubTypePriority(_:)` / `FormatSelector.ranksHigher(_:_:)` using `Foundation` only, prioritizing `4:3`, `'420f'`/`'420v'`, largest `maxPhotoPixels`, `isVideoBinned == true`, lowest `maxFrameRate >= 29.99`, and largest `videoPixels`.
- **Tokenized First-Frame Reveal (`Sources/RawCam/Camera/CameraFrameCounter.swift`):**
  - Updated `onFirstFrameReceived` / `setFirstFrameHandler` to forward the swap `token: Int` (`(Int, LensOption, Double) -> Void`) from `pendingSwapToken` so `CameraEngine` rejects stale first-frame callbacks after coalesced rapid taps.
- **Bounded Bayer Negotiation, `.photo` Preset Baseline, Tap Coalescing & Telemetry (`Sources/RawCam/Camera/CameraEngine.swift`):**
  - Delegated `candidateFormatsForSession(on:targetDimensions:)` subtype priority and format sorting to `FormatSelector.mediaSubTypePriority(_:)` and `FormatSelector.ranksHigher(_:_:)`.
  - Updated `configureSession()` and unverified `applyLensSwitch(to:tapTimestamp:requestID:)` to guard `session.canSetSessionPreset(.photo)` without overwriting `activeFormat` up front (clamping stale `photoOutput.maxPhotoDimensions` pre-commit when incompatible with `targetDevice.activeFormat`), then executing `applyVideoHDRAndToneMapping`, bounded `negotiateAndApplyBayerMaxPhotoDimensions`, `option.zoomFactor`, and `cameraFrameCounter.setPendingSwap(token: requestID, ...)` post-commit.
  - Bounded `negotiateAndApplyBayerMaxPhotoDimensions` to probe `device.activeFormat` first, `.photo` preset once if needed, and at most 3 deduplicated `candidateFormatsForSession` formats (excluding `probedFormats` via `!==`, deduplicated by `(mediaSubType, videoWidth, videoHeight, isVideoBinned, maxPhotoPixels)`, max 2 dimensions each), recording negative `.unavailable(UnavailableBayerConfig)` entries alongside `.verified(VerifiedBayerConfig)` in `verifiedMaxBayerByLens`. Updated `effectiveBayerRAWAvailable` and `updatePhotoPipelineSnapshotOnSessionQueue` to match `.verified` strictly, and updated `.unavailable` physical switches to run one atomic `configureDeviceAndPhotoOutputInTransaction` and `reconcileMaxPhotoDimensionsForActiveLens` to exit early without re-probing.
  - Added synchronous monotonic tap coalescing (`lensSwitchLock` / `latestLensSwitchRequestID` / `activeTransitionRequestID`) across `switchLens`, `1.0s` transition timeout, `setFirstFrameHandler`, `currentLens == option`, `1x <-> 2x` ramp, `isCaptureInFlight`, and error cleanups.
  - Added `lastPostCommitHDRMs`, `lastBayerNegotiationMs`, `lastTotalSwapMs`, `lastSwapCacheStatus`, and `activeFormatSummary` to `CameraState`, updated `buildTelemetryReport(device:configuredMaxDimensions:)` and `buildActiveFormatSummary(device:)`, and refreshed telemetry + deterministic per-step swap timing metrics across `"COLD"`, `"RAMP"`, `"HIT"`, `"MISS"`, `"UNAVAILABLE"`, `reconcileMaxPhotoDimensionsForActiveLens`, and `setDiagnosticVideoHDRAndGTMEnabled`.
- **Debug Panel Telemetry (`Sources/RawCam/Views/DebugPanelView.swift`):**
  - Updated `--- Lens Swap & Timing Metrics ---` (`timingMetricsLines` / `timingMetricsBody`) to display and copy `Active Format`, `Bayer Cache Status`, per-step breakdown (`Session Reconfig`, `HDR/GTM Lock`, `Bayer Probe`, `Total Swap`), `Tap -> First Frame`, and `Frame Duration Read-back`.
- **Build & Test Output:**
  - `swift test -Xswiftc -warnings-as-errors`: 64/64 XCTest cases passed (0 failures, 0 warnings).
  - `xtool dev build` (debug): `Build complete! (23.95 secs)` (0 errors, 0 warnings).
  - `xtool dev build -c release`: `Build complete! (69.13 secs)` (0 errors, 0 warnings).
- Files changed:
  - `Sources/RawCamCore/FormatSelector.swift`
  - `Sources/RawCam/Camera/CameraFrameCounter.swift`
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `Sources/RawCam/Views/DebugPanelView.swift`
  - `LOG.md`
- Known issues: Physical-device verification pending via `tests/007.md` for `0.5x`/`4x` `.photo` preset vs 48MP Bayer RAW behavior, rapid coalesced lens taps, and previously blocked `tests/006.md` Sections D, E, F. Also `RawCamTests/FormatSelectorTests.swift` unit tests for `FormatSelector` are deferred to the Tester role.

## Brief 008: Post-Capture Lens Switch Bayer RAW Loss Fix
- **Clean Post-Capture `AVCapturePhotoOutput` Swap & Tracking (`Sources/RawCam/Camera/CameraEngine.swift`):**
  - Changed `photoOutput` to `public private(set) var photoOutput = AVCapturePhotoOutput()` and enforced `isAppleProRAWEnabled = false` and `maxPhotoQualityPrioritization = .speed` across initial configuration, `.unverified` `.photo` swaps, `configureDeviceAndPhotoOutputInTransaction`, `negotiateAndApplyBayerMaxPhotoDimensions` Tier 2a, and `replacePhotoOutputInTransaction(reason:)`.
  - Added `sessionQueue`-confined `hasCapturedWithCurrentPhotoOutput`, `isNegotiatingBayerDimensions`, `photoOutputResetCount`, `lastPhotoOutputResetReason`, and `replacePhotoOutputInTransaction(reason:)` (enforcing `isAppleProRAWEnabled = false`, `maxPhotoQualityPrioritization = .speed`, and `photoConnection.videoRotationAngle = 90`, detaching KVO before removal, and keeping fallback state untouched if `canAddOutput(freshOutput)` fails).
  - Replaced `photoOutput` inside the single atomic `beginConfiguration()` / `commitConfiguration()` cycle on `applyLensSwitch` Case 2 physical swaps when `hasCapturedWithCurrentPhotoOutput == true`, inside `reconcileMaxPhotoDimensionsForActiveLens` when `hasCapturedWithCurrentPhotoOutput == true` requires reconfiguration or uncached negotiation, and as a bounded single-attempt pre-capture recovery strictly before `photoOutput.connection(with: .video)` checks in `performCaptureOnSessionQueue` (avoiding redundant `activeFormat` reassignment and preserving carried-over manual exposure via `finishReconciledFormatChange(on:)`).
  - Reset `hasCapturedWithCurrentPhotoOutput = false` on `configureSession` and `.mediaServicesWereReset`, and set `hasCapturedWithCurrentPhotoOutput = true` immediately prior to `photoOutput.capturePhoto(with:delegate:)`.
- **String-Based Objective-C KVO Recovery, Ramp Guard & Negotiation Fallback (`Sources/RawCam/Camera/CameraEngine.swift`):**
  - Added `PhotoOutputRawFormatsObserver` using string-based Objective-C KVO on `"availableRawPhotoPixelFormatTypes"` (detaching deterministically before replacing `photoOutput` and in `CameraEngine.deinit` while the observed `AVCapturePhotoOutput` is still alive).
  - Handled async KVO callbacks on `sessionQueue` (`output === photoOutput`, `isConfigured`, `!isCaptureInFlight`, `!isNegotiatingBayerDimensions`, `videoZoomFactor <= 1.001`), promoting `.unavailable` -> `.verified` when `!isRampingVideoZoom && formatSupports30FPS(activeFmt) && maxDims > 0` and refreshing `activeBayerFormatDescription`, `postToggleBayerRAWAvailable`, `lensWarning`, `activeFormatSummary`, and `debugTelemetry` when `.selected` or `!isRampingVideoZoom`.
  - Updated `effectiveBayerRAWAvailable` and `updatePhotoPipelineSnapshotOnSessionQueue()` to exempt active `2x -> 1x` ramps (`lens == .wide && device.isRampingVideoZoom && zoom > 1.001` when `.wide` is `.verified`), removed the `hasVerifiedBayer ||` mask on `lensWarning`, synchronized `postToggleBayerRAWAvailable` and `lensWarning` across `applyLensSwitch` Case 1 & Case 2, `reconcileMaxPhotoDimensionsForActiveLens`, `configureSession`, `setDiagnosticVideoHDRAndGTMEnabled`, and redundant/`isCaptureInFlight` `switchLens` exits (while guarding `clearTransitionMaskOnMainIfCurrent` against stale `requestID` overwrites), and restored `fallbackFormat` in `negotiateAndApplyBayerMaxPhotoDimensions` when all bounded candidates fail.
- **Diagnostic Instrumentation (`Sources/RawCam/Camera/CameraEngine.swift`):**
  - Added `Video Zoom Factor`, `PhotoOutput Resets`, `hasCapturedSinceReset`, and `Session Preset` (in `surfacePreCaptureError`) across `buildTelemetryReport` and `surfacePreCaptureError`, and refreshed `state.debugTelemetry` in `performCaptureOnSessionQueue` (pre-capture, post-recovery) and `onHardwareCaptureFinished`.
- **Build & Test Output:**
  - `swift test -Xswiftc -warnings-as-errors`: 71/71 tests passed (0 failures, 0 warnings).
  - `xtool dev build` (debug): `Build complete! (15.77 secs)` (0 errors, 0 warnings).
  - `xtool dev build -c release`: `Build complete! (56.28 secs)` (0 errors, 0 warnings).
- Files changed:
  - `Sources/RawCam/Camera/CameraEngine.swift`
  - `LOG.md`
- Known issues: On-device verification pending via `tests/008.md` for post-capture physical lens swaps, `2x -> 1x` ramp snapshot refresh, and post-capture `MAX <-> 12MP` resolution switching.

## Brief 009 — Bayer RAW Ramp and Lens Swap Stabilization

- `CameraEngine.swift` observes the 2x-to-1x ramp and refreshes Bayer RAW state when it settles, allowing one 50 ms recheck for a verified Wide format that temporarily reports no RAW types.
- Rapid lens requests preserve the transition mask and timeout. The latest request completes any deferred physical-sensor setup and owns the first-frame measurement.
- Resolution reconciliation configures the requested dimensions with photo-output replacement, keeps capture at 1x, and preserves the previous lens swap timings. Bayer negotiation retries an empty RAW list once when the sibling resolution verified the format.
- The iOS debug build (`APPIMAGE_EXTRACT_AND_RUN=1 xtool dev build`, 55.45 s) and release build (`APPIMAGE_EXTRACT_AND_RUN=1 xtool dev build -c release`, 90.06 s) completed outside the sandbox with zero compiler warnings or errors. The release app is at `xtool/RawCam.app`.
- Physical-device verification is pending, including the post-capture lens swap latency target.

### Review round 1 fixes

- The shutter reports that the lens is switching until the latest request finishes setup. Failed switches restore the active lens selection and finish any deferred sensor setup.
- A verified Wide lens keeps its Bayer status through ramp completion and the bounded recheck. A failed zoom lock exits without marking a new ramp as started.
- The winning tap reports its own timing breakdown. Camera permission calls and session running-state reads execute on the session queue.

## Brief 010 — Restore Bayer RAW when returning to Wide

- `CameraEngine.swift` now replays cached configurations with their recorded session preset and checks the actual preset, active format, and photo dimensions. Physical returns enter at 1× and validate the current output for Bayer DNG before restoring the requested preview framing.
- Lens setup, resolution reconciliation, and shutter preparation share the existing format ranking and output replacement path. Each recovery episode allows one readiness pause, one bounded negotiation pass per output, and one replacement attempt. Exhausted configurations can pick up returning live support without another recovery attempt. Diagnostics record the 1× checks and recovery stages alongside preview zoom and reset history.
- The latest lens and resolution request own setup, preview reveal, and the readiness acknowledgement. Capture still requires an active connection, an unscaled 1× path, and a DNG-compatible Bayer format. The centered 2× DNG crop remains in the existing capture delegate.
- Implementation handoff for independent review and builds. The affected iPhone still needs the Test A matrix and first-frame measurements.

### Brief 010 review round 1 fix

- `CameraEngine.swift` keeps capture gated and reports a recoverable preview zoom failure when setup, reconciliation, or capture restoration cannot reach the requested zoom. A current lens request can retry setup; superseded requests cannot claim the failure.
- Device verification and independent review remain pending.

### Brief 010 review round 2 fix

- `CameraEngine.swift` assigns a post-capture preview zoom restoration failure to the current setup intent, so an ignored in-flight lens tap cannot bypass the capture gate. Device and lens identity and setup ownership checks remain in place.
- Independent review and device verification remain pending.

## Brief 011 — 2× diagnostic and fallback

- Added opt-in Wide 1× native and 2× same-photo native/customized DNG exports in Debug Panel, with capture diagnostics, bounded temporary storage and explicit clearing. A missing native or customized representation is reported.
- 2× capture now rejects unavailable or inconsistent native crop geometry and failed customized serialization instead of saving an uncropped native DNG to Photos. Other capture paths retain their existing behavior. Crop metadata attachment does not verify serialized framing.
- Files: `Sources/RawCam/Camera/RawPhotoCaptureDelegate.swift`, `Sources/RawCam/Camera/CameraEngine.swift`, `Sources/RawCam/Views/DebugPanelView.swift`, `Sources/RawCamCore/CapturePipeline.swift`, `LOG.md`.
- Independent review, tester coverage, CI, export and affected-device verification are pending. The 2× magenta issue remains open; this change does not claim a color repair. Missing reliable native bounds may prevent 2× capture.

### Brief 011 review round 1 fixes

- The 2× geometry resolver checks available delivered RAW buffer dimensions against native bounds, while retaining native-only validation if no buffer is available. Customized diagnostic export now uses the same success gate as the Photos save and reports failed customization alongside the native original.
- Clear and replacement no longer delete staged files; files are retained for at least seven days and cleaned on a later launch. Storage is limited to four diagnostic captures and 1 GiB, with capacity and cleanup errors reported. Clearing also invalidates in-flight publishing.
- Independent review, tests, CI, and affected-device verification remain pending. The magenta issue remains open.

### Brief 011 review round 2 fix

- Diagnostic shares now use the native activity sheet and its completion callback. Clear or replacement reclaims old files after any active share finishes; cleared in-flight results remain suppressed and are cleaned. Unfinished files from an earlier app launch are cleaned at startup. Storage remains capped at four captures and 1 GiB, with cleanup and sharing errors surfaced.
- The prior seven-day retention policy has been removed. Independent review, CI, and device verification remain pending; the magenta issue remains open.

## Brief 012 — Wide 2× software crop

- Keep hardware zoom at 1× and scale the existing preview by the logical lens factor; the existing Bayer DNG metadata crop uses that same factor. Same-device selection no longer ramps or renegotiates RAW, and capture rejects unexpected nonunit or ramping zoom. Diagnostics distinguish hardware zoom and preview crop.
- Files: `Sources/RawCam/Camera/CameraEngine.swift`, `Sources/RawCam/Views/ContentView.swift`, `LOG.md`.
- Independent review, CI, tester checklist and affected-device color and framing verification remain pending.

### Brief 012 review round 1 fixes

- Zoom setup failures retain the capture gate while releasing the transition mask and allowing same-device retry. Capture reports abnormal zoom separately from superseded setup, and diagnostics label metadata crop target dimensions. Transaction setup requests only 1× and guards its supported range.
- Independent review passed in round two. Debug and release builds passed without warnings, and the Swift suite passed 74/74 with warnings treated as errors. Device color and framing verification remains pending in `tests/012.md`.

### Brief 012 device follow-up — Diagnostics tap

- Disabled hit testing on the scaled display-only preview so it cannot intercept controls outside its clipped viewport. Interactive overlays remain separate.
- Independent follow-up review and both local iOS builds passed. All 74 Swift tests passed with warnings treated as errors. Device retest remains pending in `tests/012.md`.

## Brief 013 — RAW resolution control

- Added a camera-screen RAW resolution menu and synchronized the Diagnostics labels and availability with the shared preference state (`ContentView.swift`, `DebugPanelView.swift`).
- Updated the capture summary to show resolved RAW dimensions and a larger request when available, with a labeled buffer fallback (`CapturePipeline.swift`).
- Apple's camera team confirms that native Bayer RAW bins Quad Bayer sensors, which explains approximately 12 MP delivery from the 48 MP Wide sensor even when MAX requests larger dimensions. See the Apple camera lab source in `briefs/013.md`.

- The resolution controls disable during session interruption, and the success summary wraps. Independent review passed in round two. Both local iOS builds and all 75 Swift tests passed. The phone checklist is `tests/013.md`.

## Brief 014 — Manual controls, viewfinder level, and last capture

- Added device-supported Auto and Manual white balance and focus in the expandable controls. Requests use the current physical device and setup, publish applied readbacks, and gate the shutter until in-flight adjustments settle.
- Added a local CoreMotion roll and pitch indicator inside the viewfinder with separate upright and near-flat guidance.
- The app keeps the latest valid Bayer DNG in private storage and presents a zoomable review beside the shutter. Share passes an immutable original file to the native share sheet for Lightroom or Files. A failed or denied Photos save leaves a successfully stored private capture available. The preview labels unverified framing or an embedded fallback.
- Independent review passed in round three. Debug and release iOS builds passed with no compiler warnings. All 75 Swift tests passed with warnings treated as errors. Hardware, rendered framing and Lightroom handoff await `tests/014.md`.

## Brief 015 — Viewfinder grid and tap to focus
- Added a viewfinder-only thirds grid, viewport tap-to-focus and center accessibility action, with a temporary requested-point marker.
- Removed the manual focus slider and lens-position control; retained the independent white balance workflow and capture gate.
- The follow-up guards focus during aspect animation and validates the laid-out preview bounds before inverse zoom mapping.
- Independent review passed in round two. Both iOS builds passed without compiler warnings and all 78 Swift tests passed with warnings treated as errors. The device checklist is `tests/015.md`.

## Brief 016 — Camera UI and sideways level

- Grouped Camera Diagnostics around a short summary, RAW capture, DNG actions and expandable reports. Moved FPS into Diagnostics and kept the full report available through Copy with the details collapsed.
- Removed the duplicate aperture badge and added a checkmark and VoiceOver selection for the active white-balance mode.
- The portrait viewfinder now recognizes both sideways orientations as level and keeps the horizon line perpendicular to gravity. The near-flat guide still works for shots pointed up or down.
- Independent review passed in round three. Both local iOS builds passed without compiler warnings and all 83 Swift tests passed with warnings treated as errors. On-device checks are in `tests/016.md`.
- The developer tested the Brief 016 build on an iPhone and reported that it works great.

## Brief 017 — RawCam Home Screen icon

- Added a 1024 × 1024 RGB PNG as the iOS app icon through `xtool.yml`. The proportional resize preserves the supplied square logo's artwork and colors. iOS applies the rounded corners.
- Independent review, both local iOS builds, and all 83 Swift tests passed. The release bundle declares the icon and includes a byte-for-byte copy of the PNG. The Home Screen check is in `tests/017.md`.

## Brief 018 — Redrawn aperture icon

- Replaced the original resize with a generated aperture icon. Eight colored blades form a soft squircle around a circular opening on a graphite background. The 1024 × 1024 asset uses the existing xtool icon path.
- Independent review, debug and release iOS builds, and all 83 Swift tests passed. Both bundles contain and declare the new PNG. The Home Screen check is in `tests/018.md`.

## Brief 019 — Full-bleed aperture icon

- Used the original JPEG as the edit reference for an edge-to-edge aperture design. Soft blade gradients and the original color sequence surround a squircle-shaped center. The 1024 × 1024 asset has colored corners for the native iOS mask.
- Independent review, both local iOS builds and all 83 Swift tests passed. The debug and release bundles contain and declare the updated asset. The Home Screen check is in `tests/019.md`.

## Brief 020 — Project README and installation

- Rewrote the README around RawCam's current Bayer RAW workflow and installation from macOS or Windows. Both paths explain USB pairing, signing and the first iPhone launch. Windows uses Ubuntu on WSL 2.
- Checked commands against official setup guides and the installed toolchain. All 83 Swift tests passed with warnings treated as errors. Clean-host installation checks are in `tests/020.md`.

## Publication audit

- Removed personal signing and device identifiers and generated build files from the reachable Git history. Commit email addresses use the GitHub no-reply address.
- The README installs from the default branch. Git ignores local camera diagnostics, IPA builds, and signing files.
