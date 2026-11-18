# Builder Brief: Ultra-Smooth Lens Switching & Pure Bayer RAW Focus

**Source input:**  
- "i also want there the zoom lens switching animation to be smooth af , as fast as possible and dont want it to look choppy at all"
- "okay i dont want heif/jpeg , only bayer raw for this app"
- "also delete redundant documentation , keep it how you prefer it"

---

## 1. Goal
1. **Ultra-Smooth & Fast Lens/Zoom Switching:**
   - Eliminate session rebuild stutter: when switching between 1x and 2x (both powered by `wideDev`), do NOT reconfigure the `AVCaptureSession` (`removeInput`/`addInput`/`commitConfiguration`). Instead, smoothly adjust zoom directly on hardware using `ramp(toVideoZoomFactor:withRate:)`.
   - On physical lens changes (Ultra-Wide <-> Wide <-> Telephoto), set target zoom factor *before* committing session configuration so frames don't visually jump from 1.0x to target.
   - Re-apply `videoRotationAngle = 90` / `videoOrientation = .portrait` immediately on connection recreation.
   - Add snappy selection haptic feedback (`UISelectionFeedbackGenerator`) on zoom pill taps.
2. **Pure Bayer RAW Focus (No HEIF/JPEG):**
   - Strike JPEG/HEIF companion toggle from `SPEC.md` and `BACKLOG.md`. Reaffirm exclusive focus on 14-bit linear Bayer RAW (`kCVPixelFormatType_14Bayer_RGGB`) with `isAppleProRAWEnabled = false`.
3. **Streamline Repository Documentation:**
   - Eliminate redundant `agent docs/` directory and replace root symlinks (`SPEC.md`, `BACKLOG.md`, `LOG.md`, `AGENTS.md`) with canonical first-class files at root.
   - Clean up `README.md` references.

---

## 2. Files Involved
- `Sources/RawCam/ContentView.swift`: Optimize `switchTo(_:zoom:)` and `setPresetZoom(_:)` with `ramp(toVideoZoomFactor:withRate:)` and eliminate redundant session reconfigurations for digital zoom; add selection haptic feedback.
- `SPEC.md`: Remove HEIF/JPEG companion requirement; reaffirm pure Bayer RAW only.
- `BACKLOG.md`: Update item 7 to pure Bayer RAW verification without companion output.
- `LOG.md`: Append iteration 6.
- `README.md`: Update paths and remove outdated references.
- `agent docs/`: Remove redundant folder.

---

## 3. Technical Constraints
- True Bayer RAW requires constitutive device inputs (`.builtInUltraWideCamera`, `.builtInWideAngleCamera`, `.builtInTelephotoCamera`), not virtual fusion cameras.
- Modifying `videoZoomFactor` and `ramp(toVideoZoomFactor:withRate:)` requires `lockForConfiguration()`.
- Zoom factor must be clamped to `[1.0, activeFormat.videoMaxZoomFactor]`.

---

## 4. Acceptance Criteria
- [ ] 1x to 2x switching is instantaneous and completely hitch-free, using hardware zoom ramping without session tear-down.
- [ ] Physical lens switches (.5, 1x, 5x) do not jump zoom levels after committing configuration.
- [ ] Haptic feedback fires cleanly on zoom preset taps.
- [ ] Redundant `agent docs/` directory is deleted, and root docs are standalone files.
- [ ] `SPEC.md` and `BACKLOG.md` reflect pure Bayer RAW with no companion formats.
- [ ] Builds cleanly via `xtool dev build` and deploys to device.

---

## 5. On-Device Test Checklist
1. Tap rapidly between **1x** and **2x**: verify zero camera freeze, zero preview blink, and smooth zoom transition.
2. Tap between **.5**, **1x**, and **5x**: verify fast, clean lens switching with selection haptic feedback.
3. Capture a photo at 1x, 2x, and .5: verify pure DNG RAW is captured and saved to Photos library.
