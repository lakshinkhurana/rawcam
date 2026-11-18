# Builder Brief: Apple Frosted Fog Lens Transition, Top-Right Lens/Aperture Badge, and Bayer RAW Zoom-Crash Fix

**Source input:**  
"the animation between lenses okay , lets use the apple approach , fog the screen while switching , secondly , when in a particular lens , i can zoom as much as possible but as i click the app crashes , i want you to display in the top right what lens i am using , ultra wide , wide , or telephoto , we need to switch to the other lens when lets say the zoom is too much while toggling the state of the top right indicator with respect to the f stop value as well"

---

## 1. Goal
1. **Apple-Style Frosted Fog Lens Transition:**
   - Implement native Gaussian blur/frost effect (`UIBlurEffect(style: .dark)` via `UIVisualEffectView`) over the preview view during physical lens switches. The view smoothly frosts in (0.15s) and un-fogs out (0.22s) to cleanly mask the hardware sensor reconfiguration.
2. **Fix Bayer RAW Zoom-to-Max Shutter Crash:**
   - Root cause identified: AVFoundation throws `NSInvalidArgumentException: When specifying Bayer raw capture, the videoZoomFactor of the video device must be set to 1.0`.
   - Fix: in `capturePhoto()`, ensure `dev.videoZoomFactor` is set to 1.0 at the instant `photoOutput.capturePhoto(with:delegate:)` is called, and smoothly restore the zoom level afterwards. Clamp pinch zoom to safe optical/digital limits (`maxZoom = 10.0x`).
3. **Top-Right Active Lens & Aperture Badge:**
   - Display a combined badge in the top right: `[LENS NAME] · [ƒ/X.X]` (e.g. `WIDE · ƒ/1.8`, `ULTRA WIDE · ƒ/2.2`, `TELEPHOTO · ƒ/2.8`).
   - Dynamically updates whenever the active lens changes or when zoom triggers a lens switch.
4. **Intelligent Continuous Pinch Lens Handoff:**
   - On Ultra-Wide: pinching in past 2.0x automatically transitions to the Wide lens (`1x`).
   - On Wide: pinching out below 1.0x switches to Ultra-Wide (`.5`), and pinching in past 4.8x (when telephoto is available) switches to Telephoto (`5x`).
   - On Telephoto: pinching out below 1.0x switches back to Wide (`1x`).

---

## 2. Files Involved
- `Sources/RawCam/ContentView.swift`:
  - `PreviewUIView`: Implement frosted fog transition (`performLensTransition()`) using `UIVisualEffectView`.
  - `CameraModel`: Add `activeLensName` computed property, safe zoom reset in `capturePhoto()`, continuous pinch zoom lens handoff in `setZoomPinch()`.
  - `topBar`: Combine active lens name badge with live aperture readout in the top right.
- `BACKLOG.md`: Update task status.
- `LOG.md`: Append iteration 9 log entry.

---

## 3. Technical Constraints
- Bayer RAW capture strictly requires `videoZoomFactor == 1.0` at the moment of capture invocation.
- UIVisualEffectView must animate on the main thread and properly remove itself from the view hierarchy upon completion.
- Device configuration locks (`lockForConfiguration()`) must be cleanly unlocked in all execution branches.

---

## 4. Acceptance Criteria
- [ ] Switching lenses displays Apple-style frosted fog transition that dissolves cleanly.
- [ ] Zooming to maximum and tapping the shutter does NOT crash the app; captures a pure Bayer RAW DNG reliably.
- [ ] Top-right indicator clearly displays current lens (`ULTRA WIDE`, `WIDE`, `TELEPHOTO`) and corresponding live f-number (`ƒ/1.8`, `ƒ/2.2`, `ƒ/2.8`).
- [ ] Pinching past zoom boundaries automatically switches to the appropriate physical camera lens.
- [ ] App builds cleanly via `xtool dev build` and deploys to device.

---

## 5. On-Device Test Checklist
1. Tap between `.5`, `1x`, and `5x`: confirm the frosted fog transition smoothly blurs and reveals the new lens.
2. Verify top-right badge shows `ULTRA WIDE · ƒ/2.2`, `WIDE · ƒ/1.8`, or `TELEPHOTO · ƒ/2.8`.
3. Pinch to zoom in all the way to maximum, then tap the shutter: confirm the photo captures without crashing.
4. On 1x, pinch out to zoom out: confirm camera smoothly switches to .5 (Ultra Wide).
