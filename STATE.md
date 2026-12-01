# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `005` (`briefs/005.md` — True Bayer RAW Capture Pipeline & 48MP Validation)
- **Stage:** `plan review round 1 APPROVE WITH AMENDMENTS`
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `c8bc44347c11399fc8f571e52ee1291687f2e21e`
- **Orchestration Loop:** Step 2 (Round 1 of 2) — `plan-verifier` returned `APPROVE WITH AMENDMENTS` in `plan-reviews/005.md` (3 blocking + 5 should-fix + 2 minor items); sending the 9 numbered "Amendments for the prompter" back to `prompter`, then running Round 2 `plan-verifier`.
- **Next Step:** `prompter` applies all 9 amendments to `briefs/005.md` (and `ARCHITECTURE.md` if needed), update `STATE.md` to `brief amended`, then run Round 2 `plan-verifier` (`plan-reviews/005-r2.md`).

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **`plan-reviews/005.md` (Round 1 Verdict: `APPROVE WITH AMENDMENTS`):**
  1. **[Blocking]** Fix receiver: `settings.availableRawEmbeddedThumbnailPhotoCodecTypes` (not `photoOutput`) and avoid deprecated `isAutoStillImageStabilizationEnabled`.
  2. **[Blocking]** Remove deprecated `options.uniformTypeIdentifier` in `< iOS 26.0` branch; rely on `.dng` extension inference (`if #available(iOS 26.0, *) { options.contentType = .dng }`).
  3. **[Blocking]** Add live `photoOutput`/`photoConnection` read-back properties to `CameraState` populated on `com.rawcam.sessionQueue` so `DebugPanelView` never accesses `engine.photoOutput` on `@MainActor`.
  4. **[Should-Fix]** Leave `isFullSensor == true` (`4:3` `1x`) native DNG crop tags untouched and clamp `!isFullSensor` crops against `ActiveArea` / existing crop bounds.
  5. **[Should-Fix]** Keep `photoOutput.maxPhotoDimensions` configured during `beginConfiguration()`/`commitConfiguration()` and toggle only `settings.maxPhotoDimensions` per capture on `MAX`/`12MP` changes (`standard12MP` fallback to smallest if all > 13MP).
  6. **[Should-Fix]** Strongly retain `AVCapturePhotoCaptureDelegate` keyed by `uniqueID` until `didFinishCaptureFor`; guard `isCaptureInFlight` / zoom changes during capture + `stop()`/`.mediaServicesWereReset` cleanup; guard `isConfigured`, `session.isRunning`, and active/enabled `photoConnection` for `.notDetermined` Photos dialog pause.
  7. **[Should-Fix]** Wire `CapturePipeline.nextFallbackDimensions` caller (or remove) and pass `dngSupportedFormats: []` (not `nil`) when `.dng` is absent.
  8. **[Should-Fix]** Add `ShutterRowHeightPreferenceKey` (`64.0` seed) with `.onPreferenceChange` outside `.overlay(alignment: .bottom)`, isolate floating capture status/error pill in `.overlay(...)`, and specify `isShutterFlashVisible` `.frame` -> `.offset` -> `.animation` chain.
  9. **[Minor]** Use `exiftool -a -G -DNGVersion ...` in Tester Checklist Item 4 and `Telephoto (e.g. 4x, if present)`.

---

## 3. Completed & Active Briefs
- **Brief 001–004:** Complete & Device-Verified.
- **Brief 005 (`plan review round 1 APPROVE WITH AMENDMENTS`):** True Bayer RAW capture (`AVCapturePhotoOutput`, `isAppleProRAWEnabled = false`, `isBayerRAWPixelFormat`), 48MP vs 12MP `maxPhotoDimensions`, `2x` zoom compliance, non-destructive DNG crop metadata, temp `.dng` + `PHAssetCreationRequest` Photos save, shutter button + blink + telemetry.

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
- **Autonomous Plan Approval:** Developer instructed orchestrator to follow `plan-verifier` verdicts directly without looping developer in for brief approval.

---

## 5. Open Questions & Backlog Items
- **48MP Bayer RAW Validation & 2x/Aspect Crop DNG Verification:** Actively targeted in Brief 005 device checklist (`exiftool` inspection).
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
  - **Plan Verifier (Round 1):** `4e45bc86-821c-4791-81a2-a0b5c51cffc2`
- **Brief 004 Subagent Conversation IDs (Prior Reference):**
  - **Prompter:** `2cdd7753-74e5-4c0c-82bb-85bafbfbc742`, `e9f7dee9-c186-4915-a0b0-1198124db8c7`
  - **Plan Verifier:** `56e2cdc5-f9e1-438a-8ac1-e9bb965efcac`, `cbe1ddaa-d01c-4e25-85ad-f141e6848fd2`
  - **Builder:** `fd2628c9-103f-44fc-a440-0a732d3f88b8`, `c872fe63-d837-4e4d-b4e6-287aeda8ccd7`
  - **Reviewer:** `6fe51b58-e54f-4c78-b583-f2749de08048`, `9d4aaff4-6055-4ee4-8525-21a467b733e7`
  - **Tester:** `04123cbb-576f-41a7-b9b2-a2f7bc1cc4cd`, `94ae4ffd-fc5f-4b5a-b8e4-17ebf7d8c880`
