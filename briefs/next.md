# Builder Brief: Instant Shutter Feedback & Shutter Zoom-Restore Freeze Elimination

**Source input:**  
"why do i need to click twice to press any photo , also want to understand why when i click it flashes to the nearest int for a slight second and then moves back to the zoom i was at and then freezes"

---

## 1. Goal
1. **Explain the Root Causes:**
   - Explain why two clicks were required (delayed completion-based feedback and UIKit tap gesture touch-cancellation).
   - Explain why the zoom flashed to 1.0x and froze (AVFoundation Bayer RAW `videoZoomFactor == 1.0` requirement, combined with an arbitrary 0.15s timer that mutated hardware zoom while sensor exposure was active).
2. **Instant Shutter Actuation & Feedback (First Click):**
   - Provide immediate sensory feedback on shutter button touch: `UIImpactFeedbackGenerator(style: .rigid).impactOccurred()` and instant visual shutter flash (`triggerFlash()`).
   - Configure `cancelsTouchesInView = false` on `PreviewUIView`'s tap gesture so touches on the shutter button and UI are never cancelled or delayed.
   - Add `isCapturing` gating state so rapid double-clicks don't collide.
3. **Eliminate the Zoom Flash & Pipeline Freezing:**
   - Remove the unsafe `DispatchQueue.main.asyncAfter(deadline: .now() + 0.15)` timer that mutated `videoZoomFactor` during active sensor exposure.
   - Restore `videoZoomFactor` smoothly on `sessionQueue` only *after* AVFoundation has finished capturing (`didFinishProcessingPhoto` / `onComplete`), eliminating pipeline deadlocks and freezing.
   - Conceal the hardware 1.0x capture moment behind the immediate white shutter flash curtain (0.22s), ensuring the user never sees the viewfinder flash or jump to 1.0x.

---

## 2. Root Cause Analysis
1. **Clicking Twice:**
   - `triggerFlash()` was previously invoked inside `PHPhotoLibrary.shared().performChanges` completion (1.5-2 seconds after tap). Without immediate touch feedback, users perceived the first tap as dropped and tapped a second time.
   - `PreviewUIView`'s `UITapGestureRecognizer` had default UIKit `cancelsTouchesInView = true`, occasionally intercepting and cancelling initial button touches.
2. **Zoom Flash to 1.0x and Freeze:**
   - AVFoundation strictly requires `videoZoomFactor == 1.0` for linear Bayer RAW capture.
   - The capture code set `dev.videoZoomFactor = 1.0`, causing the viewfinder to visibly zoom out to 1.0x.
   - A 0.15s timer then set `dev.videoZoomFactor = prevZoom`. At $t = 0.15$s, AVFoundation was still exposing and transferring the raw sensor frame. Mutating hardware zoom mid-capture caused the camera pipeline to hitch and freeze.

---

## 3. Files Involved
- `Sources/RawCam/ContentView.swift`:
  - `CameraModel`:
    - Add `isCapturing` state.
    - Fire `shutterHaptic` and `triggerFlash()` immediately on shutter tap.
    - Remove 0.15s zoom restore timer from `capturePhoto()`.
    - Restore `videoZoomFactor` only after capture completion on `sessionQueue`.
  - `PreviewUIView`: Set `cancelsTouchesInView = false` on `UITapGestureRecognizer`.
  - `bottomBar`: Bind shutter button with immediate feedback.
- `BACKLOG.md`: Update backlog items.
- `LOG.md`: Append iteration 13 entry.

---

## 4. Technical Constraints
- Bayer RAW capture must strictly satisfy `dev.videoZoomFactor == 1.0` at the moment of `capturePhoto`.
- No timer-based hardware mutations during capture.
- Minimal whitespace, zero comments in Swift code.

---

## 5. Acceptance Criteria
- [ ] First tap of the shutter button immediately triggers haptic and visual flash feedback; photo captures on the single click.
- [ ] Viewfinder does NOT visibly flash or jump to 1.0x when capturing at any zoom level (e.g. 2x, 3.5x, 7x).
- [ ] Camera does NOT freeze after capture.
- [ ] `xtool dev build` compiles with 0 errors and installs cleanly via `xtool dev run --usb`.

---

## 6. On-Device Test Checklist
1. Tap the shutter button once at 1x: verify immediate haptic and white flash; photo captures on that single tap.
2. Pinch zoom to 3.5x and tap the shutter button: verify the screen flashes white smoothly with zero visible zoom jumping or flickering, and the camera does NOT freeze.
3. Tap 5x or 10x and tap the shutter button: verify single-click capture with zero freezing.
4. Tap the gallery thumbnail: verify captured photos are present and intact.
