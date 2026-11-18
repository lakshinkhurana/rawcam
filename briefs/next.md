# Builder Brief: Longer Frosted Fog, Bidirectional Optical Handoff, Zoom-Crash Prevention, & Integer Snap

**Source input:**  
"frost for a little longer , when i zoom back out , switch back to the older lenses as well like telephoto to wide , still freezing and crashing a lot when i do the zoom in and out , make it so that the middle value depicts the exact amount of zoom as well and then when i press the current zoom , it moves to the nearest integer zoom amount , are you still using the prompter builder protocol?"

---

## 1. Goal
1. **Longer & Richer Apple Frosted Fog Transition:**
   - Extend the frosted blur animation in `PreviewUIView.performLensTransition`: 0.20s fade in to full dark blur, 0.18s hold to give the new camera sensor full time to calibrate and deliver stable frames, and 0.30s ease-out clear.
2. **Prevent Freezing & Crashing During Continuous Pinch Zoom:**
   - Root cause identified: continuous `UIPinchGestureRecognizer` ticks were firing 30-60 times/sec across thresholds, queuing dozens of redundant `beginConfiguration()` / `commitConfiguration()` calls on `sessionQueue`, causing hardware starvation and watchdog crashes.
   - Fix: introduce `isReconfiguringSession` gating flag in `CameraModel`. Block any secondary lens handoff while a reconfiguration is already executing.
   - Synchronize Bayer RAW `dev.videoZoomFactor = 1.0` reset on `sessionQueue` before `photoOutput.capturePhoto` so the AVFoundation `NSInvalidArgumentException` can never trigger.
3. **Reliable Bidirectional Lens Handoff on Pinch:**
   - Ultra-Wide (.5) $\rightarrow$ Wide (1x) when pinching in $\ge 2.0x$.
   - Wide (1x) $\rightarrow$ Ultra-Wide (.5) when pinching out $\le 0.95x$.
   - Wide (1x) $\rightarrow$ Telephoto (5x) when pinching in $\ge 4.8x$ (if telephoto device present).
   - Telephoto (5x) $\rightarrow$ Wide (1x) when pinching out $\le 0.95x$.
4. **Exact Zoom Value Display & Nearest Integer Tap Snap:**
   - When zooming between presets, the active zoom selector pill displays the exact real-time magnification (e.g. `1.4x`, `2.3x`, `0.7x`).
   - Tapping the active zoom pill calculates `round(currentZoom)` and snaps smoothly to the nearest integer factor (e.g., `1.7x` $\rightarrow$ `2x`, `2.3x` $\rightarrow$ `2x`, `1.2x` $\rightarrow$ `1x`), using hardware ramping without stutter.

---

## 2. Files Involved
- `Sources/RawCam/ContentView.swift`:
  - `PreviewUIView`: Lengthen frosted fog transition duration and hold time.
  - `CameraModel`: Add `isReconfiguringSession` protection flag; serialize Bayer RAW zoom reset on `sessionQueue`; implement bidirectional pinch handoff thresholds; add `snapToNearestIntegerZoom()`; expose `displayZoomString`.
  - `zoomSelector` & `zoomPill`: Display live exact zoom on active pill; wire tap to snap to nearest integer.
- `BACKLOG.md`: Update iteration notes.
- `LOG.md`: Append iteration 10 log entry.

---

## 3. Technical Constraints
- `session.beginConfiguration()` and `session.commitConfiguration()` must never be called re-entrantly or spammed.
- Bayer RAW capture strictly requires `dev.videoZoomFactor == 1.0` at invocation.
- Digital zoom is safely clamped between 1.0x and 10.0x.

---

## 4. Acceptance Criteria
- [ ] Frosted fog transition holds longer (~0.68s total), completely masking sensor wake-up time.
- [ ] Rapid pinching in and out does NOT freeze preview or crash the app.
- [ ] Zooming out on Telephoto drops cleanly to Wide; zooming out on Wide drops cleanly to Ultra-Wide.
- [ ] Active zoom pill shows the exact magnification (e.g., `1.7x`).
- [ ] Tapping the active zoom pill snaps smoothly to the nearest integer zoom level.
- [ ] App builds cleanly via `xtool dev build` and installs on device.

---

## 5. On-Device Test Checklist
1. Tap between lenses: verify the frosted fog holds long enough to completely conceal sensor startup.
2. Pinch continuously back and forth rapidly: verify camera smoothly switches back and forth between Ultra-Wide, Wide, and Telephoto with zero freezes.
3. Pinch to `1.7x`: verify the zoom pill displays `1.7x`.
4. Tap the `1.7x` pill: verify it snaps directly to `2x`.
5. At high zoom, tap shutter: verify photo captures with zero crash.
