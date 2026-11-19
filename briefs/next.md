# Builder Brief: Unified Viewfinder Geometry, Aperture Readout & Animation Polish

**Source input:** "fix the 4:3 thing, add the aperture readout, make everything feel smoother"  
**Target Backlog Items:** Item 1 (4:3 Preview Bug), Item 2 (Session Queue / Threading), Item 3 (Aperture Readout), Item 6 (Spring Animations)

---

## 1. Goal
1. Fix the 4:3 viewfinder bug by introducing a single pure geometry function that computes the exact preview rectangle and letterbox/pillarbox black bars for 4:3, 1:1, and 16:9, eliminating sensor cropping on 4:3 and ensuring 1:1 and 16:9 frame the true sensor feed.
2. Display a persistent, honest, read-only f-number readout (`ƒ/1.8`, `ƒ/2.2`, etc.) in the main top bar / viewfinder header that dynamically updates on lens switch.
3. Make all UI transitions feel silky and responsive by applying interruptible spring animations to aspect ratio changes, lens switching, and PRO panel open/close, and moving blocking capture session mutations from `@MainActor` to a dedicated serial `sessionQueue`.

---

## 2. Files Involved
- `Sources/RawCam/ContentView.swift`: All viewfinder geometry, preview layer hosting, aperture pill presentation in top bar, animation modifiers, and session queue refactoring.
- `agent docs/BACKLOG.md`: Status updates for items completed or progressed.
- `agent docs/LOG.md`: Iteration log entry.

---

## 3. Technical Constraints & Hardware Boundaries
- **No Faked Aperture:** iPhone lenses have fixed physical apertures (`dev.lensAperture` is strictly read-only). The UI must only display the true hardware f-number; no simulated mechanical iris or aperture slider.
- **No Main Thread Session Work:** Per `AGENTS.md`, `session.beginConfiguration()`, `session.commitConfiguration()`, input removal/addition, and device configuration locks must run on a serial `sessionQueue`, never blocking `@MainActor`.
- **Zero Apple Post-Processing on RAW:** Bayer RAW capture settings (`kCVPixelFormatType_14Bayer_RGGB` with `photoQualityPrioritization = .speed` and `isAppleProRAWEnabled = false`) must remain completely untouched.
- **Safe Area Insets:** Geometry calculations must take safe area insets into account so black bars and overlay controls respect Dynamic Island, notch, and home bar across all iPhone models.
- **Code Style:** Compact Swift formatting with minimal whitespace, zero unnecessary comments, small focused functions.

---

## 4. Acceptance Criteria
- [ ] **4:3 Viewfinder Accuracy:** In 4:3 mode, the preview displays the entire optical sensor stream without cropping the edges. Symmetric black bars appear at top and bottom.
- [ ] **Consistent Geometry:** In 1:1 and 16:9 modes, black bars frame the preview from the exact same mathematical container, and the visible area precisely matches the crop of the captured photo.
- [ ] **Grid Overlay Framing:** Grid lines are confined to the active `previewRect`, not spilling onto the black bars.
- [ ] **Persistent Aperture Readout:** An f-number badge (e.g. `ƒ/1.8`) is visible in the main viewfinder interface without needing to open the PRO panel. Switching between `.5`, `1x`, `2x`, and `5x` updates the readout to the active lens's true hardware aperture.
- [ ] **Spring Animations:** Aspect ratio switches, lens changes, and PRO panel toggle use interruptible spring animations (`.spring(response: 0.35, dampingFraction: 0.8)`). Rapid taps do not break state or cause visual glitching.
- [ ] **Zero Main Thread Hitching:** Lens switching executes session changes asynchronously on `sessionQueue`, keeping the UI responsive at 60fps/120fps.
- [ ] **Build Verification:** Project compiles cleanly via `xtool dev build`.

---

## 5. Risks & Mitigations
- **Risk:** Geometry calculation causing preview layer layout loops or flickering during rotation/resize.  
  *Mitigation:* Compute geometry purely from container `CGSize` and `EdgeInsets` in SwiftUI without mutating UIKit layout passes in `updateUIView`.
- **Risk:** AVFoundation thread deadlock between `sessionQueue` and `@MainActor`.  
  *Mitigation:* Dispatch device locking and session configuration asynchronously on a dedicated serial `sessionQueue`, returning updates to `@MainActor` via `await MainActor.run` or `Task { @MainActor in }`.
- **Risk:** Pinch-to-zoom gesture coordinate space offset.  
  *Mitigation:* Keep pinch gesture bounded to the preview container so scale applies consistently.

---

## 6. On-Device Test Checklist
1. **Aspect Ratio Framing:**
   - [ ] Launch app in 4:3 mode. Confirm distinct black bars appear at top and bottom. Align an object at the very corner of the preview; take a shot; check Photos to verify the captured frame shows the identical field of view without cropping.
   - [ ] Switch to 1:1. Confirm black bars expand smoothly with spring animation to form a square.
   - [ ] Switch to 16:9. Confirm black bars adjust smoothly with spring animation to standard widescreen framing.
   - [ ] Verify grid lines stay strictly within the active preview frame in all three modes.
2. **Aperture Display:**
   - [ ] Confirm `ƒ/x.x` readout is visible in the top bar / viewfinder header with the PRO panel closed.
   - [ ] Tap `.5` (Ultra-Wide). Verify readout changes to `ƒ/2.2` (or hardware spec).
   - [ ] Tap `1x` (Wide). Verify readout changes to `ƒ/1.6` or `ƒ/1.8`.
   - [ ] Tap `2x`. Verify readout reflects wide sensor crop.
   - [ ] Tap `5x` (if available on hardware). Verify readout reflects telephoto aperture.
3. **Motion & Fluidity:**
   - [ ] Rapidly toggle between `4:3`, `1:1`, and `16:9`. Verify animations interrupt smoothly without jump cuts or blank frames.
   - [ ] Tap the "PRO" pill toggle. Confirm the drawer slides open and closed with a bouncy spring animation.
   - [ ] Rapidly tap between `.5`, `1x`, `2x`. Confirm the UI never freezes or hitches during lens switching.
