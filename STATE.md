# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `005` (`briefs/005.md` — True Bayer RAW Capture Pipeline & 48MP Validation)
- **Stage:** `brief written`
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `4df6e7705bba7a24e180dbde12cb18d3b011250a`
- **Orchestration Loop:** Step 1 complete (`briefs/005.md` written, `BACKLOG.md` & `ARCHITECTURE.md` updated); proceeding immediately to Step 2 (`plan-verifier` Round 1).
- **Next Step:** Invoke `plan-verifier` (`plan-reviews/005.md`). Following developer's standing instruction, automatically apply Round 1 amendments or proceed to `builder` once `plan-verifier` returns `APPROVE`.

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **`plan-reviews/005.md`:** Pending Round 1 verification.
- **Open Hardware Questions Scoped into Brief 005:**
  1. **48MP Bayer RAW Across Lenses:** Does `AVCapturePhotoOutput` deliver full 48MP (`8064x6048`) `'bgg4'` Bayer RAW on Wide / Ultra-Wide / Telephoto with `isAppleProRAWEnabled == false`, or fall back / reject on any lens?
  2. **`2x` & Aspect-Ratio DNG Crop Tag Preservation:** Does `AVCapturePhotoFileDataRepresentationCustomizer` preserve `DefaultCropOrigin`/`DefaultCropSize` into saved DNGs so Photos/Lightroom match preview framing?

---

## 3. Completed & Active Briefs
- **Brief 001 (Complete & Device-Verified):** Project skeleton (`Package.swift`, `Info.plist`), 30fps Bayer RAW live preview, dual-FPS diagnostics (Cam/UI), 2-configuration RAW capability probe, and in-app debug panel with clipboard copy.
- **Brief 002 (Complete & Device-Verified):** Spatially matched viewfinder aspect ratio framing (`4:3`, `16:9`, `1:1`) with solid black bars, 30fps low-light lock, ProMotion 120Hz opt-in, and pure normalized landscape sensor crop math.
- **Brief 003 (Complete & Device-Verified):** Optical lens switching (`.5`, `1x`, `2x`, `4x` Tele), `RawCamCore` pure library target, one-time persistent format cache (`DeviceFormatCache`), post-commit first-frame reveal with dark dissolve mask, smooth 2x zoom ramping, direct `.5 -> 2x` / `4x -> 2x` transitions, and on-demand per-lens reporting.
- **Brief 004 (Complete & Device-Verified):** Manual ISO & Shutter engine (`ExposureModel` + `ExposureThrottleGate`), `1/30s` shutter cap + 30fps lock, KVO without fighting manual drags, single-read `device.lensAperture`, post-commit lens-swap carry-over + Video HDR/GTM toggles & 4 confirmations, compacted translucent `16:9` edge-to-edge deck, and true symmetric vertical centering for `4:3` and `1:1`.
- **Brief 005 (`brief written`):** True Bayer RAW capture (`AVCapturePhotoOutput`, `isAppleProRAWEnabled = false`, strictly `isBayerRAWPixelFormat`), 48MP vs 12MP `maxPhotoDimensions`, `videoZoomFactor == 1.0` compliance for `2x`, non-destructive DNG crop metadata attempt, temp `.dng` + `PHAssetCreationRequest` Photos save (`NSPhotoLibraryAddUsageDescription`), shutter button + blink + telemetry.

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
- **True Bayer Capture Invariants:** `isAppleProRAWEnabled == false`, `photoQualityPrioritization = .speed`, `flashMode = .off`, `videoZoomFactor == 1.0` & `videoScaleAndCropFactor == 1.0` during Bayer capture, iOS 17+ compatible `AVFileType.dng.rawValue` / `@available(iOS 26.0, *)` `contentType = .dng`, and background `com.rawcam.captureProcessingQueue` for DNG serialization & Photos writes.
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
- **Brief 004 Subagent Conversation IDs (Prior Reference):**
  - **Prompter:** `2cdd7753-74e5-4c0c-82bb-85bafbfbc742`, `e9f7dee9-c186-4915-a0b0-1198124db8c7`
  - **Plan Verifier:** `56e2cdc5-f9e1-438a-8ac1-e9bb965efcac`, `cbe1ddaa-d01c-4e25-85ad-f141e6848fd2`
  - **Builder:** `fd2628c9-103f-44fc-a440-0a732d3f88b8`, `c872fe63-d837-4e4d-b4e6-287aeda8ccd7`
  - **Reviewer:** `6fe51b58-e54f-4c78-b583-f2749de08048`, `9d4aaff4-6055-4ee4-8525-21a467b733e7`
  - **Tester:** `04123cbb-576f-41a7-b9b2-a2f7bc1cc4cd`, `94ae4ffd-fc5f-4b5a-b8e4-17ebf7d8c880`
