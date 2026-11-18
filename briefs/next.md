# Builder Brief: Fix Tap-to-Focus Accuracy, Clamp Gallery Zoom, & One-Tap Lightroom Share

**Source input:**  
- "the tap to focus seems a little buggy , i click somewhere it focuses somewhere else , get to work on that , rest works fine"  
- "for open in lightroom , basically how it happens is that you share the file to lightroom and it pops right up , for example , i click the share button , i select lightroom and im where i want to be , i want that but with a click of a button"  
- "the zoom in the gallery is also a little buggy , i can zoom to the edge and then i see a lot of black space and unless i cross out i cannot exactly slide through"

---

## 1. Goal
1. **Fix Tap-to-Focus Accuracy:**
   - Configure `previewLayer.connection?.videoOrientation = .portrait` so `previewLayer.captureDevicePointConverted(fromLayerPoint:)` maps portrait view coordinates to the sensor without 90° orientation rotation.
   - Fix reticle overlay positioning so the yellow reticle renders in the exact local coordinate space of the tapped preview point instead of being shifted by vertical letterbox offsets.
   - Configure active auto-focus and auto-exposure modes (`.autoFocus` and `.autoExpose`) on `currentDevice` when tapped.
2. **Fix Gallery Zoom & Pan Clamping:**
   - Implement mathematical offset clamping based on image dimensions and current zoom scale so the image cannot be dragged into empty black space.
   - Reset offsets (`lastOffset = .zero`, `offset = .zero`) on zoom-out or double-tap so returning to 1.0x immediately re-enables horizontal page swiping without getting stuck.
3. **One-Tap Lightroom Flow:**
   - Connect the blue "Lightroom" button in the gallery to directly invoke the system share sheet (`UIActivityViewController`) with the currently viewed DNG file, matching the user's exact workflow ("click share, select Lightroom, pops right up").

---

## 2. Files Involved
- `Sources/RawCam/ContentView.swift`: Preview layer orientation, focus reticle overlay hierarchy, zoom pan clamping, and Lightroom share action.
- `agent docs/BACKLOG.md`: Update task notes.
- `agent docs/LOG.md`: Append iteration 4 log.

---

## 3. Technical Constraints
- Connection video orientation must only be updated when `isVideoOrientationSupported` is true.
- Zoom pan clamping must dynamically calculate maximum horizontal and vertical bounds using `(containerSize * (scale - 1)) / 2`.
- When scale reaches 1.0x, all drag gestures must yield to the parent `TabView` for page transitions.

---

## 4. Acceptance Criteria
- [ ] **Accurate Tap-to-Focus:** Tapping on any object in the viewfinder focuses exactly on that object. The yellow reticle box appears directly centered under the tapped finger.
- [ ] **No Black Space on Zoom:** Zooming into a photo and panning to any edge stops cleanly at the edge of the image with zero black void showing.
- [ ] **Fluid Gallery Paging:** Double-tapping to reset to 1.0x or pinching down to 1.0x immediately allows swiping left/right to neighbor photos without needing to exit the gallery.
- [ ] **Lightroom One-Tap Action:** Tapping the "Lightroom" button in the gallery opens the share sheet targeting the active DNG file.

---

## 5. Risks & Mitigations
- **Risk:** Clamping math on images with different aspect ratios than the screen (e.g. 4:3 image in portrait container).  
  *Mitigation:* Calculate fitted image rect inside container geometry, and compute allowable offset based on the scaled fitted rect.

---

## 6. On-Device Test Checklist
1. **Tap-to-Focus Check:**
   - [ ] Tap near the top-left of the preview: verify the yellow box appears exactly at that touch point, and the camera focuses on that area.
   - [ ] Tap near the bottom-right of the preview: verify reticle aligns directly under touch.
2. **Gallery Zoom & Pan:**
   - [ ] Double-tap to zoom to 2.5x: pan to the left edge, top edge, right edge. Verify image stops at borders without showing black borders.
   - [ ] Double-tap again to reset to 1.0x: swipe horizontally. Verify next and previous photos page smoothly.
3. **Lightroom Button:**
   - [ ] In gallery view, tap the blue "Lightroom" button: confirm share sheet opens with the DNG file ready to send to Lightroom.
