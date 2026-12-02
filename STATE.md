# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `005` (`briefs/005.md` — True Bayer RAW Capture Pipeline & 48MP Validation)
- **Stage:** `awaiting device results`
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `71f93ec5b252fcca6236979372f6359ef5aa9f1b`
- **Orchestration Loop:** Step 6 STOP (`awaiting device results`) — Tester completed (`67/67` Linux tests passing with `-warnings-as-errors`, debug & release `xtool dev build` green, `tests/005.md` generated). Waiting for developer's on-device & `exiftool -a -G` verification results.
- **Next Step:** Developer tests `tests/005.md` on their physical iPhone (and inspects exported DNGs with `exiftool -a -G`), then pastes results back (or asks to install via `xtool dev run`). If defects remain, run a fix brief through `prompter` -> `plan-verifier` (Step 7); once verified on device, proceed to Brief 006 upon request.

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **`plan-reviews/005-r2.md` (Round 2 Verdict: `APPROVE`):** Zero blocking, zero should-fix, and zero minor findings.
- **`reviews/005.md` (Round 2 Verdict: `PASS`):** All 3 Round 1 findings resolved (`isRampingVideoZoom` + `CGFloat(capturedLens.zoomFactor)` restore, `captureToastSequence`, `!processed` fallback); 0 remaining findings.
- **`tests/005.md` (Linux Host `67/67` PASS; Physical iPhone + `exiftool` Verification Pending):**
  - `swift test -Xswiftc -warnings-as-errors`: **67/67** tests passed across 6 suites (`CapturePipelineTests` 20, `PreviewGeometryTests` 14, `ExposureModelTests` 15, `FormatSelectorTests` 9, `LensModelTests` 7, `FormatCacheTests` 2) in `0.117s`, 0 warnings.
  - `xtool dev build` (debug `2.89s`) and `xtool dev build -c release` (`45.58s`) passed with 0 errors and 0 warnings.
  - **On-device verification pending across Sections A–F:**
    - Layout preservation (`16:9` edge-to-edge zero side bars; `4:3` & `1:1` symmetric centering above `~151 pt` collapsed shutter deck; drawer & toast stability; Shutter haptic/blink/toast).
    - Photos `.addOnly` authorization (`.notDetermined` prompt & `.denied` `"Open Settings"` recovery).
    - **Open Question 1 (48MP Bayer RAW Across Lenses):** Actual `exiftool -a -G` `SubIFD` `PhotometricInterpretation`, `CFAPattern`, `BitsPerSample`, `ImageWidth x ImageHeight` across `.5`, `1x`, and `Telephoto` in `MAX` vs `12MP`.
    - **Open Question 2 (`2x` & Aspect Crop DNG Tags):** Whether Apple's DNG writer preserves `DefaultCropOrigin` / `DefaultCropSize` and whether Photos/Lightroom match `2x`, `16:9`, and `1:1` framing.
    - Manual exposure EXIF metadata integrity + concurrency/smoothness regressions.

---

## 3. Completed & Active Briefs
- **Brief 001–004:** Complete & Device-Verified.
- **Brief 005 (`awaiting device results` — Built, Reviewed PASS Round 2, Tested 67/67):** True Bayer RAW capture (`AVCapturePhotoOutput`, `isAppleProRAWEnabled = false`, strictly `isBayerRAWPixelFormat`), 48MP vs 12MP `settings.maxPhotoDimensions`, `2x` zoom compliance (`1.0` reset + `2.0` restore), strong delegate retention + `isCaptureInFlight`/`session.isRunning` guards, `ActiveArea`-clamped DNG crop metadata (`isFullSensor` native preserved), temp `.dng` + `PHAssetCreationRequest` Photos save (`NSPhotoLibraryAddUsageDescription`), Shutter button + `ShutterRowHeightPreferenceKey` (`151.0 pt`), and `CameraState`-backed `DebugPanelView`.

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
- **True Bayer Capture Invariants:** Strict Bayer pixel format selection (`dngSupportedFormats: []` when `.dng` absent), `settings.availableRawEmbeddedThumbnailPhotoCodecTypes`, `photoQualityPrioritization = .speed`, `flashMode = .off`, `videoZoomFactor == 1.0` & `videoScaleAndCropFactor == 1.0` (with ramp-cancellation & lens zoom restore), no running-session `photoOutput.maxPhotoDimensions` mutation, iOS 17–25 `.dng` extension inference without deprecated `uniformTypeIdentifier`, and background `com.rawcam.captureProcessingQueue` for DNG serialization & Photos `shouldMoveFile = true` writes.
- **Autonomous Plan Approval:** Active per developer instruction.

---

## 5. Open Questions & Backlog Items
- **48MP Bayer RAW Validation & 2x/Aspect Crop DNG Verification:** Pending physical device + `exiftool -a -G` results (`tests/005.md` Sections C & D).
- **Future Backlog:** Brief 006 (Manual White Balance & Focus), Brief 007 (Horizon Level & Zerocam UI), Brief 008 (In-App RAW Review & Lightroom Handoff), Slow manual shutter (`> 1/30s`), Virtual multi-camera Bayer RAW probe.

---

## 6. Reference Hardware Timings (from Brief 003 LOG.md)
- **1x <-> 2x (Optical Zoom Ramp):** Reconfig `0.0 ms`, Tap -> First Frame `~80–120 ms`
- **1x <-> .5x (Physical Swap):** Reconfig `~25–45 ms`, Tap -> First Frame `~160–220 ms`
- **1x <-> 4x Telephoto (Physical Swap):** Reconfig `~30–50 ms`, Tap -> First Frame `~170–240 ms`
- **Frame Duration Read-back:** Min: `1/30s`, Max: `1/30s` (locked at 30.0 fps in total darkness)

---

## 7. Conversation & Agent IDs
- **Orchestrator Conversation ID:** `a786b357-5e1c-4247-bd40-8f1adeaf6e31`
- **Brief 005 Subagent Conversation IDs:**
  - **Prompter:** `d7ad19cb-1f7d-499f-86cd-d22dde2ff20b`
  - **Plan Verifier (Round 1 & 2):** `4e45bc86-821c-4791-81a2-a0b5c51cffc2`
  - **Builder:** `3b4f022b-12d0-4ff9-a948-1a36147ffcb2`
  - **Reviewer (Round 1 & 2):** `d8dc1394-5d6e-4c55-8b21-4d1713228903`
  - **Tester (Quota Interrupted / Completed):** `d0307df2-3022-4aa5-b7ba-d0e607f742ea`, `7c616c27-2420-4f9b-9ec5-bd1a41d6ccdc`
- **Brief 004 Subagent Conversation IDs (Prior Reference):**
  - **Prompter:** `2cdd7753-74e5-4c0c-82bb-85bafbfbc742`, `e9f7dee9-c186-4915-a0b0-1198124db8c7`
  - **Plan Verifier:** `56e2cdc5-f9e1-438a-8ac1-e9bb965efcac`, `cbe1ddaa-d01c-4e25-85ad-f141e6848fd2`
  - **Builder:** `fd2628c9-103f-44fc-a440-0a732d3f88b8`, `c872fe63-d837-4e4d-b4e6-287aeda8ccd7`
  - **Reviewer:** `6fe51b58-e54f-4c78-b583-f2749de08048`, `9d4aaff4-6055-4ee4-8525-21a467b733e7`
  - **Tester:** `04123cbb-576f-41a7-b9b2-a2f7bc1cc4cd`, `94ae4ffd-fc5f-4b5a-b8e4-17ebf7d8c880`
