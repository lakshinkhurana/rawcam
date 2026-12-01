# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `004` (`briefs/004.md` — Manual Exposure Engine, Honest Aperture Readout, Edge-to-Edge 16:9 Layout & 4:3/1:1 Vertical Centering Fix)
- **Stage:** `review round 1 PASS`
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `adc7edd41666548d8d299b8753a198128b56e11d`
- **Orchestration Loop:** Step 5 PASS (`reviews/004.md` verified PASS with 0 blocking findings across all 13 Reviewer Criteria); proceeding to Step 6 (`tester`).
- **Next Step:** Invoke `tester` to verify `RawCamTests/` and update `tests/004.md`, then update `STATE.md` to `awaiting device results` and stop for on-device testing.

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **`plan-reviews/004-r2.md` (Round 2 Verdict: `APPROVE`):** Zero blocking, zero should-fix, and zero minor findings.
- **`reviews/004.md` (Revision 2 Verdict: `PASS`):** Zero blocking findings across all 13 Reviewer Criteria and Hard Rules. Three minor non-blocking observations:
  1. `CameraEngine.swift:484-493`: Diagnostic `enabled == true` path forces `isVideoHDREnabled`/`isGlobalToneMappingEnabled = true` rather than `automaticallyAdjustsVideoHDREnabled = true` (intentional for controlled ON vs OFF testing at `minISO`, read back at 522–523).
  2. `ContentView.swift:87-93`: Bottom gradient scrim uses fixed `height: 112` for collapsed deck; expanded drawer relies on its own `Color.black.opacity(0.65)` card fill + `0.75 pt` border.
  3. `ExposureControlView.swift:11-12` & `ContentView.swift:10-12`: `PreferenceKey.reduce` checks `next > 0`; `.onPreferenceChange` guards `height.isFinite, height > 0`.
- **`tests/004.md`:** Awaiting Tester update for the `4:3`/`1:1` vertical-centering checks and updated `swift test` (`44/44`) + `xtool` output.

---

## 3. Completed & Active Briefs
- **Brief 001 (Complete & Device-Verified):** Project skeleton (`Package.swift`, `Info.plist`), 30fps Bayer RAW live preview, dual-FPS diagnostics (Cam/UI), 2-configuration RAW capability probe, and in-app debug panel with clipboard copy.
- **Brief 002 (Complete & Device-Verified):** Spatially matched viewfinder aspect ratio framing (`4:3`, `16:9`, `1:1`) with solid black bars, 30fps low-light lock, ProMotion 120Hz opt-in, and pure normalized landscape sensor crop math.
- **Brief 003 (Complete & Device-Verified):** Optical lens switching (`.5`, `1x`, `2x`, `4x` Tele), `RawCamCore` pure library target, one-time persistent format cache (`DeviceFormatCache`), post-commit first-frame reveal with dark dissolve mask, smooth 2x zoom ramping, direct `.5 -> 2x` / `4x -> 2x` transitions, and on-demand per-lens reporting.
- **Brief 004 (`review round 1 PASS`):** Manual ISO & Shutter engine (`ExposureModel` + `ExposureThrottleGate`), `1/30s` shutter cap + 30fps lock, KVO without fighting manual drags, single-read `device.lensAperture`, post-commit lens-swap carry-over + Video HDR/GTM toggles & 4 confirmations, compacted translucent `16:9` edge-to-edge deck, and `4:3`/`1:1` vertical centering fix.

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
- **Preview Frame Rate & Shutter Cap:** `1/30s` frame-duration lock stays unconditionally active in both `AUTO` and `MANUAL` modes; manual shutter in Brief 004 capped at `1/30s`.
- **Single Shared Preview-Rect Function:** `calculatePreviewRect(containerSize:aspectRatio:bottomOverlayInset:)` computes sizes against `containerSize` (keeping `16:9` edge-to-edge with zero side black bars) and vertically centers `4:3` and `1:1` inside `containerSize.height - bottomOverlayInset`, applied explicitly via `.frame` -> `.clipped()` -> `.offset(x: rect.origin.x, y: rect.origin.y)` -> `.animation(...)` in `ContentView.swift`.
- **Autonomous Plan Approval:** Developer instructed orchestrator to follow `plan-verifier` verdicts directly without looping developer in for brief approval.

---

## 5. Open Questions & Backlog Items
- **Base ISO (`ISO 50` / `minISO`) Brightness Hypothesis:** Pending on-device HDR/GTM ON vs OFF visual brightness comparison (`tests/004.md`).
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
- **Brief 003 Subagent Conversation IDs (Prior Reference):**
  - **Prompter:** `06c04bdc-086e-4db1-9ffa-3eed4484dc90`
  - **Builder:** `b5e47a99-f9e4-4f28-9a74-af8b36462f09`
  - **Reviewer:** `3a6ef4c4-3ab3-4613-aaae-ac43ebe907db`
  - **Tester:** `22f80086-bea8-43f8-8c6b-1b7602792983`
