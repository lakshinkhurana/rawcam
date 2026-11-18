# Builder Brief: Bayer RAW Shutter Capture Crash Fix & Pipeline Hardening

**Source input:**  
"its smoother but still crashes when i click images , look into it"

---

## 1. Goal
Completely resolve the shutter-click crash when capturing photos. Investigate root causes using crash logs and AVFoundation specifications, and harden the entire photo capture pipeline against `NSInvalidArgumentException` / `SIGABRT` crashes.

---

## 2. Root Cause Analysis
Analysis of the iOS crash log (`RawCam-2026-11-19-003706.ips` and `003656.ips`) shows the crash occurs inside `-[AVCapturePhotoOutput capturePhotoWithSettings:delegate:]` via `objc_exception_throw`.

AVFoundation enforces multiple strict invariants when capturing uncompressed Bayer RAW (`isBayerRAWPixelFormat`):

1. **Auto Still Image Stabilization Incompatibility:**
   - Apple requires `s.isAutoStillImageStabilizationEnabled = false` for all RAW captures (`init(rawPixelFormatType:)`).
   - If left `true` (the default for `AVCapturePhotoSettings`), AVFoundation throws `NSInvalidArgumentException: Still image stabilization is not supported when capturing RAW photos`.
   - In our current code, `s.isAutoStillImageStabilizationEnabled` was never set to `false`.

2. **Strict Device Video Zoom Factor Constraint:**
   - Apple strictly requires: *"When specifying Bayer raw capture, the videoZoomFactor of the video device must be set to 1.0"*.
   - In our current code, `prevZoom > 1.001` skipped zoom factors between 1.000 and 1.001. Additionally, if a hardware zoom ramp was in progress (`dev.isRampingVideoZoom`), setting `dev.videoZoomFactor` failed without calling `dev.cancelVideoZoomRamp()`.
   - Fix: Cancel any active ramp via `cancelVideoZoomRamp()` and unconditionally set `dev.videoZoomFactor = 1.0` whenever `dev.videoZoomFactor != 1.0`.

3. **Photo Quality Prioritization Mismatch:**
   - In `setup()`, `photoOutput.maxPhotoQualityPrioritization` was left unconfigured (defaulting to `.balanced`).
   - When `s.photoQualityPrioritization` defaulted to `.balanced` or `.quality`, or if `s.photoQualityPrioritization > photoOutput.maxPhotoQualityPrioritization`, AVFoundation throws an exception.
   - For pure Bayer RAW (zero computational photography), `photoOutput.maxPhotoQualityPrioritization` must be set to `.speed` and `s.photoQualityPrioritization` must be set to `.speed`.

4. **Connection State Guard:**
   - If `photoOutput.connection(with: .video)` is inactive or not enabled during session transitions, calling `capturePhoto` immediately crashes with `NSInvalidArgumentException: No active and enabled video connection`.
   - Fix: Guard that `photoOutput.connection(with: .video)?.isActive == true` and `isEnabled == true`.

5. **Capture Delegate Retention and Lifecycle:**
   - `capturePhoto(with:delegate:)` holds only a weak reference to the delegate. Overwriting `self.photoDelegate` or deallocating it before `didFinishProcessingPhoto` causes dropped callbacks and crashes.
   - Fix: Manage active delegates in an array `photoDelegates: [CaptureDelegate]` and remove on completion. Implement both modern `didFinishProcessingPhoto` and legacy `didFinishProcessingRawPhoto` callbacks to satisfy all runtime selector checks.

---

## 3. Files Involved
- `Sources/RawCam/ContentView.swift`:
  - `setup()`: Set `photoOutput.maxPhotoQualityPrioritization = .speed`.
  - `capturePhoto()`:
    - Ensure active video connection is valid and enabled.
    - Set `s.isAutoStillImageStabilizationEnabled = false`.
    - Set `s.photoQualityPrioritization = .speed`.
    - If `dev.isRampingVideoZoom`, call `dev.cancelVideoZoomRamp()`.
    - If `dev.videoZoomFactor != 1.0`, lock and set `dev.videoZoomFactor = 1.0`.
    - Safely retain `CaptureDelegate` in a thread-safe list until completion.
  - `CaptureDelegate`: Add dual selector conformance to satisfy all AVFoundation delegate checks.
- `BACKLOG.md`: Update item 7 and item 8 status.
- `LOG.md`: Append iteration 11 log entry.

---

## 4. Technical Constraints
- Capture session mutations must stay on `sessionQueue`.
- Zero Apple computational photography (Bayer RAW only, no ProRAW, no Smart HDR, no Deep Fusion).
- Minimal whitespace, zero comments in Swift code, compact style per AGENTS.md.

---

## 5. Acceptance Criteria
- [ ] Tapping the shutter button captures a DNG photo with zero crashes across all zoom levels and lenses.
- [ ] Shutter button tap at 1x, 2x, .5, and 5x captures cleanly without throwing `NSInvalidArgumentException`.
- [ ] DNG is written to temporary storage and saved to the Photos library.
- [ ] Rapid consecutive shutter taps do not crash or leak delegates.
- [ ] `xtool dev build` compiles with 0 errors and installs cleanly on device via `xtool dev run --usb`.

---

## 6. On-Device Test Checklist
1. Launch RawCam on the device at 1x: tap the shutter button. Verify the white flash fires and the thumbnail updates with zero crash.
2. Tap "2x": tap the shutter button. Verify photo captures with zero crash.
3. Tap ".5" (Ultra-Wide): tap the shutter button. Verify photo captures with zero crash.
4. Pinch zoom to any intermediate factor (e.g. 1.7x, 3.4x): tap the shutter button. Verify photo captures and zooms back to the previous zoom factor smoothly.
5. Tap the shutter rapidly 5 times in a row: verify all 5 photos capture without crashing.
6. Open the in-app gallery: verify all captured photos are viewable and swipeable.
