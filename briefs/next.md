# Builder Brief: Buttery-Smooth Lens Switching Animation & Competitive Feature Research

**Source input:**  
- "i want you to improve the animations of the lens switching , make it smoother and try switching between lenses as well as smooth as possible"  
- "research what features do apps in this space offer that we dont have yet and what can be adde , offer suggestions"

---

## 1. Goal
1. **Buttery-Smooth Lens Switching Animation:**
   - Eliminate physical camera cut stutters: when switching physical lenses (.5 Ultra-Wide <-> 1x Wide <-> 5x Telephoto), capture a GPU snapshot view of the active viewfinder and animate it with a directional scale transform (`zoomIn` expands by 1.35x, `zoomOut` shrinks by 0.75x) and a 0.28s ease-out crossfade over the live view.
   - For same-device zoom (1x <-> 2x), continue using hardware `ramp(toVideoZoomFactor:withRate: 25.0)` combined with synchronized UI spring curves.
   - Result: continuous, cinematic optical zoom animation with zero black flicker, zero visible freeze, and ProMotion 120Hz smoothness.
2. **Competitive Landscape Research & Feature Proposal:**
   - Conduct deep research across leading minimalist and pro camera apps (Halide, Zerocam, Blackmagic Camera, Photon, Kino).
   - Detail high-impact features suitable for RawCam's pure Bayer RAW philosophy (e.g., Viewfinder EV Drag Gesture, Highlight Clipping / Zebra Warning, Live Real-time Histogram, Manual Focus Wheel with Peaking, Volume Button Shutter).

---

## 2. Files Involved
- `Sources/RawCam/ContentView.swift`:
  - `PreviewUIView`: Add `performLensTransition(zoomIn: Bool)` GPU snapshot crossfade and scale animation.
  - `CameraModel`: Track lens transition direction (`zoomIn: Bool`) on preset changes and notify the preview view.
  - `CameraPreview`: Bridge `onLensTransition` callback from `CameraModel` to `PreviewUIView`.
- `BACKLOG.md`: Update task notes and add new candidate items from research.
- `LOG.md`: Append iteration 8 log entry.

---

## 3. Technical Constraints
- Snapshot view must be created on `@MainActor` with `afterScreenUpdates: false` so it grabs the immediate current GPU frame without stalling the render loop.
- CoreAnimation properties (`transform`, `alpha`) must be used for GPU-accelerated 60fps/120fps animation.
- Snapshot must automatically detach (`removeFromSuperview()`) on animation completion to prevent memory leaks.

---

## 4. Acceptance Criteria
- [ ] Tapping between physical lenses (.5, 1x, 5x) performs a smooth directional scale-and-crossfade optical transition instead of a harsh freeze or black cut.
- [ ] 1x <-> 2x continues to use smooth hardware zoom ramping.
- [ ] No frame drops or memory leaks during rapid repeated lens switches.
- [ ] App builds cleanly via `xtool dev build` and deploys to device.
- [ ] Detailed research report and ranked suggestions provided to user.

---

## 5. On-Device Test Checklist
1. Tap from **1x** to **.5**: verify a smooth optical zoom-out dissolve into the ultra-wide lens with zero black flicker.
2. Tap from **.5** to **1x**: verify a smooth optical zoom-in dissolve into the wide lens.
3. Tap from **1x** to **5x**: verify smooth zoom-in dissolve into the telephoto lens.
4. Rapidly toggle **1x** <-> **2x**: verify smooth hardware ramping.
