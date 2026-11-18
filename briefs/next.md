# Builder Brief: Tap-to-Focus, Swipeable Gallery & Live Auto-State Synchronization

**Source input:** "okay lets do option 2 , also when i press the auto button after fiddling around , the sliders dont come back to the original state they are at the time , i want the sliders to be responsive to whatever state the auto mode is keeping them in"  
**Target Backlog Items:** Item 4 (Manual exposure controls & Focus audit), Item 5 (Haptics and gesture controls), Gallery Review Paging

---

## 1. Goal
1. **Tap-to-Focus & Exposure:** Implement viewfinder tap gesture that maps touch coordinates to `AVCaptureDevice.focusPointOfInterest` and `exposurePointOfInterest`, displaying an animated yellow focus reticle with spring scale-in and automatic 1.5s fade out.
2. **Swipeable Review Gallery:** Upgrade `galleryView` from displaying only a single latest photo to a horizontal paging gallery (`TabView` with page style) allowing the user to swipe through all photos captured during the session.
3. **Live Auto-State Synchronization:** Observe `AVCaptureDevice.iso`, `exposureDuration`, and white balance gains via KVO so that in Auto mode, sliders and text readouts continuously reflect the hardware's real-time values. When the user taps "AUTO ALL" after manual adjustments, sliders immediately snap back to the live auto state.

---

## 2. Files Involved
- `Sources/RawCam/ContentView.swift`: Tap gesture handling, focus reticle view, multi-capture collection, swipeable gallery, KVO device observers for live exposure/WB sync.
- `agent docs/BACKLOG.md`: Update status for completed items.
- `agent docs/LOG.md`: Append iteration 3 history.

---

## 3. Technical Constraints & Boundaries
- **No Faked Aperture:** Per agreement and AGENTS.md, aperture remains an honest, read-only hardware readout (`ƒ/1.6`, `ƒ/2.2`).
- **KVO Observer Lifecycle:** Invalidate previous KVO observers when switching lenses (`switchTo`) or tearing down to prevent dangling observations or retain cycles.
- **Thread Safety:** KVO closures must dispatch state mutations (`currentISO`, `currentDuration`, `currentWB`) to `@MainActor` / `DispatchQueue.main.async`. Hardware configuration locks (`lockForConfiguration()`) execute on background queues.
- **Code Style:** Compact Swift formatting, minimal whitespace, zero unnecessary comments.

---

## 4. Acceptance Criteria
- [ ] **Tap-to-Focus:** Tapping inside the active viewfinder sets both focus point of interest and exposure point of interest on `currentDevice`. An animated yellow focus square appears at the tapped coordinate, scales down smoothly, and fades out after 1.5 seconds.
- [ ] **Swipeable Gallery:** Opening the gallery displays the captured photos in a horizontally swipeable paging view. The user can swipe left and right between all session captures.
- [ ] **Live Auto Sync:** While in auto exposure mode (`!isManualExposure`), pointing the camera at darker or brighter areas dynamically updates the ISO and Shutter sliders and their numeric readouts in real time.
- [ ] **Auto All Reset:** After adjusting ISO, Shutter, or WB manually, tapping "AUTO ALL" immediately resets the sliders and readouts to the camera's live auto values.
- [ ] **Compilation:** `xtool dev build` compiles cleanly with zero errors.

---

## 5. Risks & Mitigations
- **Risk:** KVO notifications firing at 30Hz causing excessive SwiftUI re-renders.  
  *Mitigation:* Filter out negligible changes (e.g. fractional ISO drift) or throttle dispatch to avoid view evaluation thrashing.
- **Risk:** Coordinate translation error between SwiftUI Viewfinder and `AVCaptureVideoPreviewLayer`.  
  *Mitigation:* Use `previewLayer.captureDevicePointOfInterest(for:)` on the underlying preview layer for 100% accurate device normalization.

---

## 6. On-Device Test Checklist
1. **Tap-to-Focus:**
   - [ ] Point camera at nearby object, tap on a distant object. Confirm lens refocuses and a yellow square reticle pulses at the tap point and fades out after ~1.5s.
   - [ ] Tap on a dark or bright region. Confirm camera auto-exposes for that region.
2. **Swipeable Gallery:**
   - [ ] Take 3 photos in succession. Tap thumbnail in bottom-left.
   - [ ] Swipe left and right between all 3 captured photos smoothly.
   - [ ] Confirm double-tap to zoom and pinch-to-zoom still work on individual photos.
3. **Live Auto Sliders:**
   - [ ] Open PRO panel. Confirm ISO and Shutter sliders reflect current ambient lighting.
   - [ ] Point camera towards a light bulb or window: confirm ISO slider and Shutter slider move automatically.
   - [ ] Manually drag ISO slider to 1600. Notice "AUTO ALL" lights up.
   - [ ] Tap "AUTO ALL": confirm the ISO and Shutter sliders immediately snap back to the device's live auto reading.
