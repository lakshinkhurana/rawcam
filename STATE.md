# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `004` (`briefs/004.md` — Manual Exposure Engine, Honest Aperture Readout, Edge-to-Edge 16:9 Layout & 4:3/1:1 Vertical Centering Fix)
- **Stage:** `awaiting device results`
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `05bf5ab42df8c203fa456a4bbb5bfbdd77a61c96`
- **Orchestration Loop:** Step 6 STOP (`awaiting device results`) — Tester completed (`45/45` Linux tests passing with `-warnings-as-errors`, debug & release `xtool dev build` green, `tests/004.md` updated). Waiting for developer's on-device verification results.
- **Next Step:** Developer tests `tests/004.md` on their physical iPhone and pastes results back (or asks to run `xtool dev run` if needed). If defects remain, run a fix brief through `prompter` -> `plan-verifier` (Step 7); once all device checks pass, proceed to Brief 005 via `prompter` -> `plan-verifier` when requested.

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **`plan-reviews/004-r2.md` (Round 2 Verdict: `APPROVE`):** Zero blocking, zero should-fix, and zero minor findings.
- **`reviews/004.md` (Revision 2 Verdict: `PASS`):** Zero blocking findings across all 13 Reviewer Criteria and Hard Rules. Three minor non-blocking observations (`CameraEngine.swift:484-493`, `ContentView.swift:87-93`, `ExposureControlView.swift:11-12` / `ContentView.swift:10-12`).
- **`tests/004.md` (Linux Host `45/45` PASS; Physical iPhone Verification Pending):**
  - `swift test -Xswiftc -warnings-as-errors`: **45/45** tests passed across 5 suites (`ExposureModelTests` 15, `PreviewGeometryTests` 12, `FormatSelectorTests` 9, `LensModelTests` 7, `FormatCacheTests` 2) in `0.115s` with 0 warnings; `xtool dev build` (`1.48s`) and `xtool dev build -c release` (`17.49s`) passed with 0 errors and 0 warnings.
  - **On-device verification pending across Sections A–H:**
    - `4:3` and `1:1` true vertical centering between `topBar` and collapsed bottom deck, exposure drawer open/closed/mid-animation stationary framing, `16:9` edge-to-edge zero side black bars, and unchanged animations.
    - All 4 post-commit HDR/GTM confirmations (`Video HDR Enabled: false`, `Global Tone Mapping Enabled: false`, `Post-Toggle Bayer RAW Available: true`, `Min 1/30s, Max 1/30s`) across initial launch and lens swaps.
    - **Unverified Hypothesis (`ISO 50` / `minISO` Brightness):** Controlled ON vs OFF comparison via `Diagnostic: Allow Video HDR / GTM` at `minISO` on device.
    - Live `AUTO` KVO metering, honest read-only `ƒ/X.X` across `.5`/`1x`/`2x`/`4x`, 120Hz slider scrubbing + left-edge `0.0` (`minISO`) flush + `1/30s` shutter cap + `~10–15 Hz` lock rate + mid-drag `AUTO` cancellation, unconditional 30fps lock in total darkness, cross-lens manual carry-over & clamping, and Debug Panel clipboard export.

---

## 3. Completed & Active Briefs
- **Brief 001 (Complete & Device-Verified):** Project skeleton (`Package.swift`, `Info.plist`), 30fps Bayer RAW live preview, dual-FPS diagnostics (Cam/UI), 2-configuration RAW capability probe, and in-app debug panel with clipboard copy.
- **Brief 002 (Complete & Device-Verified):** Spatially matched viewfinder aspect ratio framing (`4:3`, `16:9`, `1:1`) with solid black bars, 30fps low-light lock, ProMotion 120Hz opt-in, and pure normalized landscape sensor crop math.
- **Brief 003 (Complete & Device-Verified):** Optical lens switching (`.5`, `1x`, `2x`, `4x` Tele), `RawCamCore` pure library target, one-time persistent format cache (`DeviceFormatCache`), post-commit first-frame reveal with dark dissolve mask, smooth 2x zoom ramping, direct `.5 -> 2x` / `4x -> 2x` transitions, and on-demand per-lens reporting.
- **Brief 004 (`awaiting device results` — Revision 2 Built, Reviewed PASS, Tested 45/45):** Manual ISO & Shutter engine (`ExposureModel` + `ExposureThrottleGate`), `1/30s` shutter cap + 30fps lock, KVO without fighting manual drags, single-read `device.lensAperture`, post-commit lens-swap carry-over + Video HDR/GTM toggles & 4 confirmations, compacted translucent `16:9` edge-to-edge deck, and `4:3`/`1:1` vertical centering fix.

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
- **Preview Frame Rate & Shutter Cap:** `1/30s` frame-duration lock stays unconditionally active in both `AUTO` and `MANUAL` modes; manual shutter in Brief 004 capped at `1/30s`.
- **Single Shared Preview-Rect Function:** `calculatePreviewRect(containerSize:aspectRatio:bottomOverlayInset:)` computes sizes against `containerSize` (keeping `16:9` edge-to-edge with zero side black bars) and vertically centers `4:3` and `1:1` inside `containerSize.height - bottomOverlayInset`, applied explicitly via `.frame` -> `.clipped()` -> `.offset(x: rect.origin.x, y: rect.origin.y)` -> `.animation(...)` in `ContentView.swift`.
- **Autonomous Plan Approval:** Developer instructed orchestrator to follow `plan-verifier` verdicts directly without looping developer in for brief approval.

---

## 5. Open Questions & Backlog Items
- **Base ISO (`ISO 50` / `minISO`) Brightness Hypothesis:** Pending on-device HDR/GTM ON vs OFF visual brightness comparison (`tests/004.md` Section C).
- **48MP Bayer RAW Validation:** Unverified until direct capture validation in Brief 005.
- **2x Sensor Crop RAW Delivery:** Open question for Brief 005 (RAW capture framing vs `videoZoomFactor`).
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
