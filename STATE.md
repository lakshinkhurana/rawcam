# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `004` (`briefs/004.md` — Manual Exposure Engine, Honest Aperture Readout, Edge-to-Edge 16:9 Layout & 4:3/1:1 Vertical Centering Fix)
- **Stage:** `brief amended`
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `2b4a865c0e7a55737ca4c6c647c4314cfcfa6799`
- **Orchestration Loop:** Step 2 (Round 2 of 2) — `prompter` applied all 4 amendments from `plan-reviews/004.md`; launching `plan-verifier` Round 2 (`plan-reviews/004-r2.md`).
- **Next Step:** Re-invoke `plan-verifier` for Round 2 verification (`plan-reviews/004-r2.md`), then stop and present the final `briefs/004.md` and verifier verdict to the developer for final approval before invoking `builder`.

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **`plan-reviews/004.md` (Round 1 Verdict: `APPROVE WITH AMENDMENTS`):** All 4 amendments applied to `briefs/004.md`:
  1. `.frame` -> `.clipped()` -> `.offset` -> `.animation(..., value: state.selectedAspectRatio)` modifier order specified on `CameraPreviewView`.
  2. Two separate `internal` `PreferenceKey`s (`compactHUDStrip` and bottom `HStack`), `.onPreferenceChange` outside/after `.overlay(alignment: .bottom)`, and `<= 0` ignore guard.
  3. `.animation(.easeInOut(duration: 0.15), value: state.isLensTransitioning)` directly after `.opacity(...)` on the dark dissolve mask, with `.animation(springAnimation, value: state.selectedAspectRatio)` after `.offset(...)`.
  4. Tester Checklist Items 2 & 3 updated for cross-screen proportions and `Frame Duration Lock (Post-Toggle): Min 1/30s, Max 1/30s`.
- **`plan-reviews/004-r2.md`:** Pending Round 2 verification.
- **`reviews/004.md` (Prior Revision Verdict: PASS):** 0 blocking findings; 2 non-blocking observations (`CameraEngine.swift:484-493`, `ContentView.swift:64-76`).
- **`tests/004.md` (Prior Host Tests 42/42 PASS):** Physical iPhone verification pending across Sections A–H (including the `4:3`/`1:1` centering fix once built).

---

## 3. Completed & Active Briefs
- **Brief 001 (Complete & Device-Verified):** Project skeleton (`Package.swift`, `Info.plist`), 30fps Bayer RAW live preview, dual-FPS diagnostics (Cam/UI), 2-configuration RAW capability probe, and in-app debug panel with clipboard copy.
- **Brief 002 (Complete & Device-Verified):** Spatially matched viewfinder aspect ratio framing (`4:3`, `16:9`, `1:1`) with solid black bars, 30fps low-light lock, ProMotion 120Hz opt-in, and pure normalized landscape sensor crop math.
- **Brief 003 (Complete & Device-Verified):** Optical lens switching (`.5`, `1x`, `2x`, `4x` Tele), `RawCamCore` pure library target, one-time persistent format cache (`DeviceFormatCache`), post-commit first-frame reveal with dark dissolve mask, smooth 2x zoom ramping, direct `.5 -> 2x` / `4x -> 2x` transitions, and on-demand per-lens reporting.
- **Brief 004 (`brief amended`):** Manual ISO & Shutter engine (`ExposureModel` + `ExposureThrottleGate`), `1/30s` shutter cap + 30fps lock, KVO without fighting manual drags, single-read `device.lensAperture`, post-commit lens-swap carry-over + Video HDR/GTM toggles & 4 confirmations, compacted translucent `16:9` edge-to-edge deck, and `4:3`/`1:1` vertical centering fix (with Round 1 plan-review amendments incorporated).

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
- **Preview Frame Rate & Shutter Cap:** `1/30s` frame-duration lock stays unconditionally active in both `AUTO` and `MANUAL` modes; manual shutter in Brief 004 capped at `1/30s`.
- **Single Shared Preview-Rect Function:** `calculatePreviewRect(containerSize:aspectRatio:bottomOverlayInset:)` computes sizes against `containerSize` (keeping `16:9` edge-to-edge with zero side black bars) and vertically centers `4:3` and `1:1` inside `containerSize.height - bottomOverlayInset`, applied explicitly via `.frame` -> `.clipped()` -> `.offset(x: rect.origin.x, y: rect.origin.y)` -> `.animation(...)` in `ContentView.swift`.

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
  - **Builder:** `fd2628c9-103f-44fc-a440-0a732d3f88b8`
  - **Reviewer:** `6fe51b58-e54f-4c78-b583-f2749de08048`
  - **Tester:** `04123cbb-576f-41a7-b9b2-a2f7bc1cc4cd`
- **Brief 003 Subagent Conversation IDs (Prior Reference):**
  - **Prompter:** `06c04bdc-086e-4db1-9ffa-3eed4484dc90`
  - **Builder:** `b5e47a99-f9e4-4f28-9a74-af8b36462f09`
  - **Reviewer:** `3a6ef4c4-3ab3-4613-aaae-ac43ebe907db`
  - **Tester:** `22f80086-bea8-43f8-8c6b-1b7602792983`
