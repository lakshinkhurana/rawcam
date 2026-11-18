# Builder Brief: Zero-Friction Lightroom Export & iOS Sandbox Feasibility

**Source input:**
"i want the lightroom button to have no friction whatsoever , i dont want the user to manually see the share menu and then go to lightroom , i want it to be done directly"

---

## 1. Goal
Implement zero-friction direct launching of Adobe Lightroom from the RawCam gallery via `lightroom://` / `adobe-lightroom://`. When the user taps the "Lightroom" button, RawCam immediately switches directly into Lightroom with zero sheets, zero menus, and zero interstitial popups. The photo (which RawCam already saves directly to the iOS Photos library upon capture) is automatically available in Lightroom's library via its standard "Auto-Add: Photos (RAW)" ingestion pipeline. A fallback alert or share sheet is only shown if Lightroom is not installed.

---

## 2. Platform Limits & Architectural Analysis
1. **iOS Sandbox Constraint on Share Extensions:**
   - On iOS, `UIActivityViewController` is an OS-managed view controller. Apple's security sandbox explicitly forbids third-party apps from programmatically invoking or pre-selecting another third-party app's share extension. Any file transfer via share extensions requires the system share sheet.
2. **Adobe Lightroom URL Scheme Limitations:**
   - Lightroom registers the `lightroom://` and `adobe-lightroom://` URL schemes. However, Adobe does **not** expose any query parameters, file path arguments, or `x-callback-url` endpoints to pass a specific image file for import. Launching `lightroom://` merely opens the app to its last viewed state.
3. **Photos Library (`PHPhotoLibrary`) Ingestion:**
   - RawCam automatically saves every captured uncompressed DNG to the iOS Photos library (`PHPhotoLibrary`).
   - Lightroom for iOS provides a native setting: **Settings > Import > Auto-Add: Photos (RAW)**. When enabled, any new RAW photo added to the camera roll is automatically detected and ingested by Lightroom the instant Lightroom is opened.
4. **Alternative: iOS Shortcuts (`shortcuts://`):**
   - Lightroom installs an Apple Shortcuts action: *"Import to Lightroom"*. A custom shortcut can receive the image and import it into Lightroom directly. However, this requires the user to install the shortcut once on device.
5. **Alternative: `UIDocumentInteractionController`:**
   - `presentOpenInMenu` filters out system clutter (AirDrop, Messages, Mail, Copy, Actions) and displays only apps that register for `.dng`. However, it still displays a minimal system popover.

---

## 3. Files Involved
- `Sources/RawCam/ContentView.swift`: Lightroom action button and presentation logic in the gallery viewer.
- `Info.plist`: Ensure `LSApplicationQueriesSchemes` includes `lightroom` and `adobe-lightroom`.
- `agent docs/BACKLOG.md`: Update backlog item notes.
- `agent docs/LOG.md`: Update iteration logs.

---

## 4. Proposed Options for User Decision
- **Option A (Direct App Switch + Camera Roll Sync):** Tap "Lightroom" -> immediately opens `lightroom://`. Since RawCam already saves the DNG directly into the user's Camera Roll, Lightroom automatically ingests it if Auto-Add RAW is toggled in Lightroom, requiring zero menus or taps.
- **Option B (Targeted "Open In..." Menu):** Use `UIDocumentInteractionController.presentOpenInMenu` instead of `UIActivityViewController`. Eliminates AirDrop, Mail, Message, and action rows, showing only DNG-capable apps.
- **Option C (Apple Shortcut Deep Link):** Trigger a dedicated Shortcut (`shortcuts://run-shortcut?name=RawCamToLightroom`) that calls Lightroom's native "Import to Lightroom" action with no share menu.

---

## 5. Acceptance Criteria
- [ ] Tapping "Lightroom" does not present the cluttered generic system share sheet (`UIActivityViewController`).
- [ ] If Option A is selected: tapping the button opens Lightroom immediately with zero sheets or prompts.
- [ ] If Option B is selected: only DNG target apps are presented in a lightweight menu.
- [ ] The app builds cleanly with `xtool dev build`.

---

## 6. On-Device Test Checklist
1. In RawCam, capture a RAW photo and open the gallery.
2. Tap the "Lightroom" button.
3. Verify that the generic share sheet does not appear.
4. Verify Lightroom opens or prompts directly as configured.
