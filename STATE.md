# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `005` (`briefs/005.md` — True Bayer RAW Capture Pipeline & 48MP Validation)
- **Stage:** `approved` (after `plan verified round 2 APPROVE` in `plan-reviews/005-r2.md`)
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `4ef36d739059aa955f7090de73ba8bfd1928bb87`
- **Orchestration Loop:** Step 3 (`approved`) — proceeding directly to `builder` per developer's standing instruction ("follow whatever the plan verifier says , do not loop me in anymore").
- **Next Step:** Invoke `builder` to implement `briefs/005.md`, update `LOG.md`, push to `origin/v2`, and verify `swift test -Xswiftc -warnings-as-errors` and `xtool dev build` cleanly, then proceed to Step 4 (`reviewer`).

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **`plan-reviews/005-r2.md` (Round 2 Verdict: `APPROVE`):** Zero blocking, zero should-fix, and zero minor findings remaining. All 9 Round 1 amendments cleanly applied.
- **Open Hardware Questions Scoped into Brief 005 (to verify on device post-build):**
  1. **48MP Bayer RAW Across Lenses:** Empirical `MAX` vs `12MP` resolution verification across `.5`, `1x`, `4x` via `exiftool -a -G`.
  2. **`2x` & Aspect-Ratio DNG Crop Tag Preservation:** Empirical check of `DefaultCropOrigin` / `DefaultCropSize` preservation in saved DNGs vs Photos/Lightroom framing.

---

## 3. Completed & Active Briefs
- **Brief 001–004:** Complete & Device-Verified.
- **Brief 005 (`approved`):** True Bayer RAW capture (`AVCapturePhotoOutput`, `isAppleProRAWEnabled = false`, strictly `isBayerRAWPixelFormat`), 48MP vs 12MP `settings.maxPhotoDimensions`, `2x` zoom compliance (`1.0` reset + post-capture restore), strong delegate retention + `isCaptureInFlight` / `session.isRunning` guards, `ActiveArea`-clamped DNG crop metadata (native preserved on `isFullSensor`), `.dng` extension inference on iOS 17–25, shutter button + `ShutterRowHeightPreferenceKey` (`151.0 pt` inset), and `CameraState`-backed `DebugPanelView` telemetry.

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
- **True Bayer Capture Invariants:** Strict Bayer pixel format selection (`dngSupportedFormats: []` when `.dng` absent), `settings.availableRawEmbeddedThumbnailPhotoCodecTypes`, `photoQualityPrioritization = .speed`, `flashMode = .off`, `videoZoomFactor == 1.0` & `videoScaleAndCropFactor == 1.0`, no running-session `photoOutput.maxPhotoDimensions` mutation, iOS 17–25 `.dng` extension inference without deprecated `uniformTypeIdentifier`, and background `com.rawcam.captureProcessingQueue` for DNG serialization & Photos `shouldMoveFile = true` writes.
- **Autonomous Plan Approval:** Active per developer instruction.

---

## 5. Open Questions & Backlog Items
- **48MP Bayer RAW Validation & 2x/Aspect Crop DNG Verification:** Actively targeted in Brief 005 device checklist.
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
- **Brief 004 Subagent Conversation IDs (Prior Reference):**
  - **Prompter:** `2cdd7753-74e5-4c0c-82bb-85bafbfbc742`, `e9f7dee9-c186-4915-a0b0-1198124db8c7`
  - **Plan Verifier:** `56e2cdc5-f9e1-438a-8ac1-e9bb965efcac`, `cbe1ddaa-d01c-4e25-85ad-f141e6848fd2`
  - **Builder:** `fd2628c9-103f-44fc-a440-0a732d3f88b8`, `c872fe63-d837-4e4d-b4e6-287aeda8ccd7`
  - **Reviewer:** `6fe51b58-e54f-4c78-b583-f2749de08048`, `9d4aaff4-6055-4ee4-8525-21a467b733e7`
  - **Tester:** `04123cbb-576f-41a7-b9b2-a2f7bc1cc4cd`, `94ae4ffd-fc5f-4b5a-b8e4-17ebf7d8c880`
