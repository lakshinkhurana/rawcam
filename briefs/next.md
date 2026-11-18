# Builder Brief: Fix Magenta Tint & Enable Telephoto Zoom/Capture Beyond 5x

**Source input:**  
"the colors are weirdly magenta toned in some images , lets say 3.5x , also cant click beyond 5x"

---

## 1. Goal
1. **Eliminate Magenta Tint on Captures (e.g. 3.5x and zoomed shots):**
   - Resolve highlight channel saturation and uncalibrated linear DNG decoding that causes photos taken at intermediate zooms (like 3.5x) to display a weird magenta color cast.
   - Embed an Apple ISP hardware-color-calibrated JPEG thumbnail inside the DNG via `s.rawEmbeddedThumbnailPhotoFormat` so preview rendering in-app and in Photos/Lightroom displays accurate, true-to-life colors.
   - Allow hardware sensor 3A (Auto-Exposure and Auto-White-Balance) to settle on the 1.0x field of view after zoom reset before triggering the raw readout, eliminating green-channel clipping / magenta blowout.
2. **Enable Full Zooming, Tapping, and Capturing Beyond 5x:**
   - Fix `snapToNearestIntegerZoom()` which hard-clamped all zoom levels $\ge 5$ back to 5x.
   - Update `setPresetZoom` to handle $\ge 5.0x$ on the telephoto camera (`teleDev` at `zoom = val / 5.0`) instead of incorrectly falling back to `wideDev`.
   - Update `updateZoomLabel()` on `teleDev` to reflect the true total magnification (e.g. `5x`, `6.4x`, `10x`).
   - Add 5x $\leftrightarrow$ 10x toggle behavior on the telephoto zoom pill: tapping `5x` when at 5.0x toggles cleanly to `10x` (2x digital on the 5x optical lens); tapping `10x` returns to `5x`.
   - Move RAW format resolution in `capturePhoto()` strictly onto `sessionQueue` so `supportedRawPhotoPixelFormatTypes(for: .dng)` and `availableRawPhotoPixelFormatTypes` are evaluated after session input reconfiguration has committed.

---

## 2. Root Cause Analysis
1. **Magenta Tint at Intermediate Zooms (3.5x):**
   - When shooting at 3.5x, the camera sensor meters exposure and white balance for the zoomed 3.5x crop.
   - In `capturePhoto()`, `dev.videoZoomFactor = 1.0` was set immediately followed by `capturePhoto` on the very next line without allowing a single frame for the hardware sensor's 3A engine to adjust to the wide FOV.
   - The wide 1.0x frame was captured using 3.5x exposure gains, overexposing ambient highlights. On Bayer sensors, green photosites saturate first when overexposed, causing clipped highlights to turn magenta.
   - Furthermore, `s.rawEmbeddedThumbnailPhotoFormat` was not configured on `AVCapturePhotoSettings`. Without an embedded hardware thumbnail, `CGImageSourceCreateThumbnailAtIndex` renders raw linear Bayer data without ISP color calibration, exhibiting a magenta cast.
2. **Cannot Click Beyond 5x:**
   - In `snapToNearestIntegerZoom()`, `else if (nearest >= 5 && hasTelephoto) { setPresetZoom("5x") }` prevented any snap beyond 5x.
   - In `setPresetZoom()`, `default:` routed all custom zoom values to `wideDev`, failing to utilize `teleDev` for $\ge 5.0x$.
   - In `updateZoomLabel()`, `teleDev` was hardcoded to `activeZoomLabel = "5x"`.
   - In `zoomSelector`, tapping `5x` when already at 5x performed a no-op instead of allowing higher zoom (10x).

---

## 3. Files Involved
- `Sources/RawCam/ContentView.swift`:
  - `CameraModel`:
    - In `capturePhoto()`: Configure `s.rawEmbeddedThumbnailPhotoFormat`; add 80ms 3A settling delay after zoom reset before raw capture; resolve `fmt` on `sessionQueue`.
    - In `setPresetZoom`: Route $\ge 5.0x$ to `teleDev` with `zoom: val / 5.0`.
    - In `snapToNearestIntegerZoom`: Allow snapping to integer values beyond 5x (e.g. 6x, 7x, 8x, 10x).
    - In `updateZoomLabel`: Compute exact total zoom string for `teleDev`.
    - In `setZoomPinch`: Support pinch zoom up to 15x / 25x on `teleDev`.
  - `zoomSelector` & `zoomPill`: Support 5x <-> 10x toggle on tap when exact preset is active.
- `BACKLOG.md`: Update backlog items.
- `LOG.md`: Append iteration 12 entry.

---

## 4. Technical Constraints
- Bayer RAW capture must strictly adhere to `isAppleProRAWEnabled = false` and `videoZoomFactor = 1.0` during capture.
- Telephoto digital zoom factor on `teleDev` is `totalZoom / 5.0`.
- Session mutations must remain strictly on `sessionQueue`.
- Minimal whitespace, zero comments in Swift code, compact style.

---

## 5. Acceptance Criteria
- [ ] Photos captured at 3.5x and other zoom factors render with natural, accurate colors with zero magenta cast.
- [ ] DNG files contain an embedded hardware-calibrated JPEG thumbnail.
- [ ] Pinching beyond 5x zooms up to 10x+ smoothly on the telephoto camera.
- [ ] Tapping the `5x` pill when at 5.0x toggles smoothly to `10x`; tapping at `10x` toggles back to `5x`.
- [ ] Tapping an active non-integer zoom pill beyond 5x (e.g. `6.7x`) snaps to the nearest integer (`7x`).
- [ ] Shutter button captures photos cleanly across all zoom levels beyond 5x with zero crash.
- [ ] `xtool dev build` compiles with 0 errors and installs on device via `xtool dev run --usb`.

---

## 6. On-Device Test Checklist
1. Pinch zoom to 3.5x and tap the shutter button. Open the gallery: verify the photo has natural colors and no magenta tint.
2. At 1x, tap the shutter button. Open the gallery: verify accurate colors.
3. Tap "5x" to switch to Telephoto. Tap "5x" again: verify it toggles smoothly to "10x".
4. At 10x, tap the shutter button: verify photo captures with zero crash.
5. At 5x, pinch zoom in to 7.4x. Tap the active pill: verify it snaps to 7x.
6. Pinch zoom out below 4.5x: verify camera hands off smoothly to Wide (2x/1x).
