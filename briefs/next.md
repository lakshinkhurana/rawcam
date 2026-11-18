# Builder Brief: Remove Dedicated Lightroom Button & Clean Gallery Toolbar

**Source input:**  
"lets remove this feature all together"

---

## 1. Goal
Remove the dedicated "Lightroom" pill button from the gallery review viewer and its associated `openInLightroom()` helper method. Retain the standard native share button (`square.and.arrow.up`), which provides clean, standard export to any installed target (including Lightroom, Files, AirDrop) via the system share sheet.

---

## 2. Files Involved
- `Sources/RawCam/ContentView.swift`: Remove the blue Lightroom button from the gallery toolbar; remove `openInLightroom()` from `CameraModel`.
- `Info.plist`: Clean up unused `LSApplicationQueriesSchemes`.
- `BACKLOG.md`: Update task notes.
- `LOG.md`: Append iteration 7 log entry.

---

## 3. Technical Constraints
- The standard share button (`square.and.arrow.up`) and `ShareActivityView` sheet must remain intact.
- The photo index counter (`X / Y`) and gallery close button (`xmark`) must remain properly aligned with `Spacer()`.

---

## 4. Acceptance Criteria
- [ ] No "Lightroom" pill button is visible in the gallery toolbar.
- [ ] Tapping the share button (`square.and.arrow.up`) opens `ShareActivityView` targeting the active DNG.
- [ ] Dead `openInLightroom()` code removed from `CameraModel`.
- [ ] Project builds cleanly via `xtool dev build` and deploys to device.

---

## 5. On-Device Test Checklist
1. Open RawCam and take a photo.
2. Tap the bottom-left thumbnail to open the gallery review viewer.
3. Confirm toolbar shows only the Share button (`square.and.arrow.up`), the photo counter, and the Close button (`xmark`).
4. Tap the Share button: confirm standard iOS share sheet opens with the DNG file.
