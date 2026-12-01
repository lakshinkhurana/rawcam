# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `004` (`briefs/004.md` — Manual Exposure Engine, Honest Aperture Readout, Edge-to-Edge 16:9 Layout & 4:3/1:1 Vertical Centering Fix)
- **Stage:** `complete (device-verified)` — transitioning to Brief 005 (`True Bayer RAW Capture Pipeline & 48MP Validation`)
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `9062ab5c10535d0665b0deda81e39f6d8ec29ed8`
- **Orchestration Loop:** Step 7 complete for Brief 004 ("works great go next"); launching Step 1 (`prompter`) for **Brief 005**.
- **Next Step:** Invoke `prompter` to mark Brief 004 `[x]` in `BACKLOG.md` and write `briefs/005.md` (`True Bayer RAW Capture Pipeline & 48MP Validation`), then proceed through `plan-verifier` (`Step 2`).

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **Brief 004 On-Device Verification:** Developer confirmed on physical iPhone: *"works great go next"*.
- **`plan-reviews/004-r2.md` (Round 2 Verdict: `APPROVE`):** Zero blocking, zero should-fix, and zero minor findings.
- **`reviews/004.md` (Revision 2 Verdict: `PASS`):** Zero blocking findings across all 13 Reviewer Criteria and Hard Rules.
- **`tests/004.md`:** `45/45` Linux tests passed with `-warnings-as-errors`; debug & release `xtool dev build` passed with 0 errors/warnings; on-device verification passed ("works great").

---

## 3. Completed & Active Briefs
- **Brief 001 (Complete & Device-Verified):** Project skeleton (`Package.swift`, `Info.plist`), 30fps Bayer RAW live preview, dual-FPS diagnostics (Cam/UI), 2-configuration RAW capability probe, and in-app debug panel with clipboard copy.
- **Brief 002 (Complete & Device-Verified):** Spatially matched viewfinder aspect ratio framing (`4:3`, `16:9`, `1:1`) with solid black bars, 30fps low-light lock, ProMotion 120Hz opt-in, and pure normalized landscape sensor crop math.
- **Brief 003 (Complete & Device-Verified):** Optical lens switching (`.5`, `1x`, `2x`, `4x` Tele), `RawCamCore` pure library target, one-time persistent format cache (`DeviceFormatCache`), post-commit first-frame reveal with dark dissolve mask, smooth 2x zoom ramping, direct `.5 -> 2x` / `4x -> 2x` transitions, and on-demand per-lens reporting.
- **Brief 004 (Complete & Device-Verified):** Manual ISO & Shutter engine (`ExposureModel` + `ExposureThrottleGate`), `1/30s` shutter cap + 30fps lock, KVO without fighting manual drags, single-read `device.lensAperture`, post-commit lens-swap carry-over + Video HDR/GTM toggles & 4 confirmations, compacted translucent `16:9` edge-to-edge deck, and true symmetric vertical centering for `4:3` and `1:1`.

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
- **Preview Frame Rate & Shutter Cap:** `1/30s` frame-duration lock stays unconditionally active in both `AUTO` and `MANUAL` modes; manual shutter in Brief 004 capped at `1/30s`.
- **Single Shared Preview-Rect Function:** `calculatePreviewRect(containerSize:aspectRatio:bottomOverlayInset:)` computes sizes against `containerSize` (keeping `16:9` edge-to-edge with zero side black bars) and vertically centers `4:3` and `1:1` inside `containerSize.height - bottomOverlayInset`, applied explicitly via `.frame` -> `.clipped()` -> `.offset(x: rect.origin.x, y: rect.origin.y)` -> `.animation(...)` in `ContentView.swift`.
- **Autonomous Plan Approval:** Developer instructed orchestrator to follow `plan-verifier` verdicts directly without looping developer in for brief approval.

---

## 5. Open Questions & Backlog Items (Addressing Brief 005 Now)
- **48MP Bayer RAW Validation:** Verify whether 48MP (`8064x6048`) true Bayer RAW (`'bgg4'`) capture succeeds cleanly via `AVCapturePhotoOutput` and produces genuine Bayer DNGs (`CFAPattern`, linear Bayer, zero Apple ProRAW/processed flags).
- **2x Sensor Crop RAW Delivery:** Verify whether `AVCapturePhotoOutput` Bayer RAW capture applies `videoZoomFactor` at the sensor/DNG level or delivers unzoomed full-sensor RAW requiring `calculateNormalizedCropRect` / crop metadata alignment so saved DNG matches the `2x` / `4:3` / `16:9` / `1:1` preview framing.
- **Base ISO (`ISO 50` / `minISO`) Inspection:** Captured linear DNGs in Brief 005 will also confirm true linear sensor data vs SDR preview tone curve.
- **Future Backlog:** Slow manual shutter (`> 1/30s`); virtual multi-camera (`TripleCamera`/`DualWideCamera`) Bayer RAW lens-switching probe.

---

## 6. Reference Hardware Timings (from Brief 003 LOG.md)
- **1x <-> 2x (Optical Zoom Ramp):** Reconfig `0.0 ms`, Tap -> First Frame `~80–120 ms`
- **1x <-> .5x (Physical Swap):** Reconfig `~25–45 ms`, Tap -> First Frame `~160–220 ms`
- **1x <-> 4x Telephoto (Physical Swap):** Reconfig `~30–50 ms`, Tap -> First Frame `~170–240 ms`
- **Frame Duration Read-back:** Min: `1/30s`, Max: `1/30s` (locked at 30.0 fps in total darkness)

---

## 7. Conversation & Agent IDs
- **Orchestrator Conversation ID:** `a786b357-5e1c-4247-bd40-8f1adeaf6e31`
- **Brief 004 Subagent Conversation IDs:**
  - **Prompter (Initial & Fix):** `2cdd7753-74e5-4c0c-82bb-85bafbfbc742`
  - **Prompter (Round 1 Amendments):** `e9f7dee9-c186-4915-a0b0-1198124db8c7`
  - **Plan Verifier (Round 1):** `56e2cdc5-f9e1-438a-8ac1-e9bb965efcac`
  - **Plan Verifier (Round 2):** `cbe1ddaa-d01c-4e25-85ad-f141e6848fd2`
  - **Builder (Prior Revision):** `fd2628c9-103f-44fc-a440-0a732d3f88b8`
  - **Builder (Centering Fix):** `c872fe63-d837-4e4d-b4e6-287aeda8ccd7`
  - **Reviewer (Prior Revision):** `6fe51b58-e54f-4c78-b583-f2749de08048`
  - **Reviewer (Centering Fix):** `9d4aaff4-6055-4ee4-8525-21a467b733e7`
  - **Tester (Prior Revision):** `04123cbb-576f-41a7-b9b2-a2f7bc1cc4cd`
  - **Tester (Centering Fix):** `94ae4ffd-fc5f-4b5a-b8e4-17ebf7d8c880`
- **Brief 003 Subagent Conversation IDs (Prior Reference):**
  - **Prompter:** `06c04bdc-086e-4db1-9ffa-3eed4484dc90`
  - **Builder:** `b5e47a99-f9e4-4f28-9a74-af8b36462f09`
  - **Reviewer:** `3a6ef4c4-3ab3-4613-aaae-ac43ebe907db`
  - **Tester:** `22f80086-bea8-43f8-8c6b-1b7602792983`
