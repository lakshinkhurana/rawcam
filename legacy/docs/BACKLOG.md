# RawCam Backlog

Ranked by priority. Status: todo, in progress, done.

## 1. Fix 4:3 preview bug (done)
4:3 covers the whole screen, while the other two aspect ratios show black bars.
- Root cause identified: `CameraPreview` preview layer uses `.resizeAspectFill` across the full display (`ignoresSafeArea()`), and `AspectRatioMask` has conditions only for `1:1` and `16:9`, drawing nothing for `4:3`. Because the iPhone screen is ~19.5:9, 4:3 is zoomed and cropped by ~30% vertically/horizontally. In addition, 1:1 and 16:9 mask an already-cropped preview rather than framing the true sensor feed.
- Introduced one shared pure function `computePreviewRect(for ratio: String, container: CGSize) -> CGRect` that computes the preview rect, letterbox/pillarbox bars, safe areas, grid overlay bounds, and capture crop.
- Configured preview layer with `.frame(width: geom.width, height: geom.height).position(x: geom.midX, y: geom.midY).clipped()` inside `Color.black.ignoresSafeArea()`, rendering consistent black bars and showing 100% of the sensor FOV on 4:3.
- Acceptance: all three ratios show consistent, mathematically correct black bars on every supported iPhone size, and the saved image crop matches the preview precisely.

## 2. Capture Session Threading & Queue Architecture (done)
*Added from audit (AGENTS.md hard rule & stability)*
- Current code executes `session.beginConfiguration()`, `commitConfiguration()`, and input/output reconfiguration directly on `@MainActor` in `setup()`, `switchTo(dev:zoom:)`, and `switchMode(toVideo:)`.
- Moved all session configuration, device locks (`lockForConfiguration()`), and input/output changes onto a dedicated serial `sessionQueue`.
- Eliminated potential UI hitches (100-300ms) and deadlocks during lens switching and app lifecycle transitions.
- Acceptance: zero session operations run on the main thread; smooth 60fps/120fps UI during lens switching.

## 3. Aperture control and depth feasibility (done)
- Note from audit: Read-only physical f-number readout (`cam.currentAperture` from `dev.lensAperture`) is implemented in `proPanel`.
- Added dynamic top-right indicator displaying active lens name and real physical aperture in real-time (`[ULTRA WIDE / WIDE / TELEPHOTO] · [ƒ/X.X]`).
- Verified that f-number updates dynamically when switching between ultra-wide, wide, and telephoto lenses.
- Hardware constraint documentation: True Bayer RAW capture and AVFoundation portrait disparity/depth data are mutually exclusive. Document that simulated aperture/DoF cannot run simultaneously with Bayer RAW.
- Acceptance: honest representation of fixed aperture; readout updates on lens switch; no false physical aperture controls.

## 4. Manual exposure controls & Focus audit (done)
- Implemented live KVO observation on `AVCaptureDevice` for `iso`, `exposureDuration`, and `deviceWhiteBalanceGains` so sliders and readouts continuously reflect the hardware's real-time values in auto mode.
- In `setAutoExposure()` and `setAutoWhiteBalance()`, tapping "AUTO ALL" immediately resets the sliders and readouts to the live device state.
- Implemented tap-to-focus and tap-to-expose converting viewfinder touch coordinates via `previewLayer.captureDevicePointConverted(fromLayerPoint:)`.
- Acceptance: readouts match real device values in auto mode; auto button restores live hardware state.

## 5. Haptics and gesture controls (done)
- Tap to focus and exposure: maps viewfinder taps to `device.focusPointOfInterest` and `exposurePointOfInterest`.
- Animated yellow focus reticle with spring scale-in and automatic 1.5s fade out.
- Haptics using `UIImpactFeedbackGenerator(style: .light)` on tap-to-focus.
- Multi-photo swipeable review gallery (`TabView` with page style) allowing paging through all session captures.
- Clamped zoom gesture on review photos preventing panning into black space; double tap resets zoom cleanly.
- Native system share sheet (`square.and.arrow.up`): standard, clean export of uncompressed DNGs to any destination (AirDrop, Files, Lightroom, etc.); removed redundant dedicated third-party app button per user request.
- Acceptance: responsive touch feedback across interactions; focus reticle fades reliably; gallery is swipeable; clean share flow.

## 6. Animation, zoom controls & transition polish (done)
- Interruptible spring animations (`.spring(response: 0.22, dampingFraction: 0.85)`) for aspect-ratio changes, lens switches, and panel open/close.
- Ultra-smooth zoom switching: eliminated session rebuild during 1x <-> 2x transitions; uses hardware `ramp(toVideoZoomFactor:withRate:)` for hitch-free, continuous 60fps/120fps zoom.
- Extended Apple-style frosted fog (`performLensTransition(zoomIn:)`): 0.20s blur in, 0.22s hold, and 0.32s ease-out clear (~0.74s total) to fully conceal camera sensor initialization.
- Session re-entrancy lock (`isReconfiguringSession`): eliminates gesture spam deadlocks and freezing during rapid continuous pinch zoom.
- Bidirectional optical pinch handoff (.5 <-> 1x <-> 5x) with exact live zoom readout on active pill and nearest-integer tap snap.
- Extended telephoto zoom controls beyond 5x:
  - Enabled 5x <-> 10x toggle on the telephoto zoom pill (tapping 5x toggles cleanly to 10x; tapping 10x returns to 5x).
  - Supported pinch and integer snap to any zoom level beyond 5x (e.g. 6x, 7x, 8x, 10x) utilizing `teleDev` digital zoom (`val / 5.0`) instead of incorrectly routing to `wideDev`.
  - Live total magnification display on the active pill during zoom (e.g. `6.4x`, `8.2x`).
- Snappy selection haptic feedback on zoom pill taps (`UISelectionFeedbackGenerator`).
- Acceptance: no visible jumps or layout snaps; 1x to 2x and 5x to 10x switching is completely hitch-free; rapid toggles do not break view state.

## 7. RAW pipeline verification & Bayer RAW Capture Hardening (done)
- Clarify Bayer RAW vs Apple ProRAW: The app captures uncompressed Bayer RAW (`kCVPixelFormatType_14Bayer_RGGB`) with `isAppleProRAWEnabled = false` to guarantee zero Apple computational processing.
- Resolved shutter-click `SIGABRT` crash & magenta tint:
  - Eliminated magenta cast on intermediate zooms (e.g. 3.5x): introduced 80ms 3A settling delay on `sessionQueue` after zoom reset so sensor auto-exposure and white balance adapt to the wide 1.0x frame before capture, preventing green photosite clipping.
  - Configured `s.rawEmbeddedThumbnailPhotoFormat` with `s.availableRawEmbeddedThumbnailPhotoCodecTypes.first` (1024x768), embedding an Apple ISP color-calibrated hardware thumbnail into the DNG for natural, accurate colors in gallery and Photos/Lightroom.
  - Resolved RAW formats on `sessionQueue` via `supportedRawPhotoPixelFormatTypes(for: .dng)` and `availableRawPhotoPixelFormatTypes` to avoid race conditions with input reconfigurations.
  - Explicitly set `s.isAutoStillImageStabilizationEnabled = false` (still image stabilization is strictly incompatible with RAW captures).
  - Explicitly aligned quality prioritization: set `photoOutput.maxPhotoQualityPrioritization = .speed` and `s.photoQualityPrioritization = .speed`.
  - Enforced exact hardware zoom constraint: cancelled active zoom ramps via `dev.cancelVideoZoomRamp()` and unconditionally locked `dev.videoZoomFactor = 1.0` before capture, restoring previous factor smoothly post-capture.
  - Added video connection guards (`conn.isActive && conn.isEnabled`) before capture.
  - Retained `CaptureDelegate` instances in `photoDelegates` array until completion, preventing premature garbage collection or delegate overwrites during rapid shutter taps.
- Device orientation integration: synced `AVCaptureConnection.videoRotationAngle` (90°) on photo output connection to ensure captured DNGs contain correct EXIF orientation.
- Resolved shutter double-click perception and zoom-restore freeze:
  - Fired visual shutter flash (`triggerFlash()`) and haptic actuation (`UIImpactFeedbackGenerator(style: .rigid)`) instantly on button tap; configured `cancelsTouchesInView = false` on preview gestures.
  - Eliminated arbitrary 0.15s `videoZoomFactor` restore timer that mutated hardware zoom during active sensor exposure; restored zoom factor safely inside `CaptureDelegate.onCaptured` callback once sensor readout completes.
  - Masked hardware 1.0x capture moment behind an immediate 0.18s white flash curtain (0.85 opacity), completely eliminating visible zoom jumping and freezing.
- Acceptance: verified Bayer RAW settings with no computational photography; zero crashes on shutter clicks across all zoom levels and lenses; natural colors with zero magenta cast; correct EXIF orientation; instant single-click actuation with zero freezing.

## 8. Memory, storage & delegate lifecycle cleanup (todo)
*Added from audit*
- In `capturePhoto()`, ensure `CaptureDelegate` instances do not get overwritten or leak during rapid shutter taps.
- Generate unique UUIDs for temporary DNG files and clean them up from `NSTemporaryDirectory()` after saving to `PHPhotoLibrary` to prevent storage bloat.
- Manage memory for thumbnail and full-resolution review images to prevent RAM spikes.
- Acceptance: memory remains stable across 50+ consecutive captures; temp directory does not accumulate orphaned files.

## 9. Empty, loading and permission states (todo)
*Added from audit (SPEC.md item 23)*
- Add explicit UI for camera/photo library permission denied or restricted with settings link.
- Add loading indicator while camera session initializes.
- Acceptance: clear visual state on cold launch and when permissions are missing.

## 10. Overlays: grid, histogram, focus peaking (todo)
- Confine grid overlay to the computed `previewRect` instead of the full screen.
- Add grid options (rule of thirds, square).
- Evaluate lightweight real-time histogram / focus peaking without dropping preview frame rates.
- Acceptance: each overlay toggles independently with no frame drops.

## 11. CI and delivery (todo)
- GitHub Actions workflow (`.github/workflows/build.yml`) using macOS runner to verify compilation on push.
- Build unsigned IPA artifact for sideloading.
- Document repeatable sideload flow.
- Acceptance: green build on push and functional artifact.

## 12. README and known limitations (todo)
- Reconcile SPEC.md, README.md, and implementation details (e.g., Bayer RAW vs ProRAW, hardware aperture, video mode scope).
