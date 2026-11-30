# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `004` (`briefs/004.md` — Manual Exposure Engine, Honest Aperture Readout & Edge-to-Edge 16:9 Layout)
- **Stage:** `awaiting device results`
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `f6b538972762ad9499c915436e437697230b22d1`
- **Orchestration Loop:** Stopped at Step 6 (`awaiting device results`) — awaiting developer's on-device verification results for `tests/004.md` (with the `plan-verifier` Step 2 workflow active for any fix brief or Brief 005).
- **Next Step:** Wait for the developer to paste on-device results from `tests/004.md` (or confirm whether the revised Brief 004 build still needs to be installed via `xtool dev run`). If fixes are needed, draft a fix brief through `prompter` -> `plan-verifier` (Step 2 / Step 7). Once Brief 004 is verified on device, start Brief 005 through the `prompter` -> `plan-verifier` loop upon developer instruction.

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **`plan-reviews/004.md`:** None (Brief 004 predated adding the `plan-verifier` role; any Brief 004 fix brief or Brief 005 will run through `plan-verifier` first).
- **`reviews/004.md` (Verdict: PASS):** Zero blocking findings across all 15 Reviewer Criteria and Hard Rules. Two minor non-blocking observations:
  1. `Sources/RawCam/Camera/CameraEngine.swift:484-493`: In the diagnostic `enabled == true` branch of `applyVideoHDRAndToneMapping(to:enabled:)`, `isVideoHDREnabled = true` and `isGlobalToneMappingEnabled = true` force both flags ON when supported rather than restoring `automaticallyAdjustsVideoHDREnabled = true` (intentional for controlled ON vs OFF comparison at `minISO`, and both are honestly read back afterward at lines 522–523).
  2. `Sources/RawCam/Views/ContentView.swift:64-76`: The bottom gradient scrim has a fixed `height: 112` tailored for the collapsed `~79 pt` deck; when `expandedControls` opens (`~160 pt`), the upper card uses its own `Color.black.opacity(0.65)` fill + `0.75 pt` hairline border.
- **`tests/004.md` (Linux Host 42/42 PASS; Physical iPhone Verification Pending):**
  - Linux `swift test -Xswiftc -warnings-as-errors`: **42/42** tests passed across 5 suites (`ExposureModelTests` 15, `PreviewGeometryTests` 9, `FormatSelectorTests` 9, `LensModelTests` 7, `FormatCacheTests` 2) in `0.004s`–`0.107s`; `xtool dev build -c release` (`13.38s`) and `xtool dev build` (`2.44s`) passed with 0 errors and 0 warnings.
  - **On-device verification still pending** for `tests/004.md` Sections A–H:
    - `16:9` edge-to-edge width with zero side black bars (collapsed & expanded) + `4:3` / `1:1` top/bottom framing bars and collapsed `~79 pt` deck fit vs letterbox bar heights (`LOG.md` computed clearance: `+14.0 pt` / `+16.5 pt` / `+31.8 pt` for `4:3` on `375x686` / `393x715` / `430x795`).
    - All 4 post-commit HDR/GTM confirmations (`Video HDR Enabled: false`, `Global Tone Mapping Enabled: false`, `Post-Toggle Bayer RAW Available: true`, `Min 1/30s / Max 1/30s`) across initial launch and lens swaps.
    - **Unverified Hypothesis (`ISO 50` / `minISO` Brightness):** Controlled ON vs OFF comparison using `Diagnostic: Allow Video HDR / GTM` at `minISO` on device (do not claim resolved unless a visual brightness difference is observed).
    - Live `AUTO` KVO metering, honest read-only `ƒ/X.X` across `.5`/`1x`/`2x`/`4x`, 120Hz slider scrubbing + left-edge `0.0` (`minISO`) flush + `1/30s` shutter cap + `~10–15 Hz` lock rate + mid-drag `AUTO` cancellation, unconditional 30fps lock in total darkness, cross-lens manual carry-over & clamping, and Debug Panel telemetry export.

---

## 3. Completed & Active Briefs
- **Brief 001 (Complete & Device-Verified):** Project skeleton (`Package.swift`, `Info.plist`), 30fps Bayer RAW live preview, dual-FPS diagnostics (Cam/UI), 2-configuration RAW capability probe, and in-app debug panel with clipboard copy.
- **Brief 002 (Complete & Device-Verified):** Spatially matched viewfinder aspect ratio framing (`4:3`, `16:9`, `1:1`) with solid black bars, 30fps low-light lock, ProMotion 120Hz opt-in, and pure normalized landscape sensor crop math.
- **Brief 003 (Complete & Device-Verified):** Optical lens switching (`.5`, `1x`, `2x`, `4x` Tele), `RawCamCore` pure library target, one-time persistent format cache (`DeviceFormatCache`), post-commit first-frame reveal with dark dissolve mask, smooth 2x zoom ramping, direct `.5 -> 2x` / `4x -> 2x` transitions, and on-demand per-lens reporting.
- **Brief 004 (`awaiting device results` — Revision Built, Reviewed PASS, Tested):** Manual ISO & Shutter exposure engine (`ExposureModel` + `ExposureThrottleGate` at ~13.3 Hz with trailing flush in `RawCamCore`), shutter capped at `1/30s` with unconditional 30fps lock, `\.iso`/`\.exposureDuration` KVO without fighting manual drags, single-read `device.lensAperture` per lens attach, post-commit carried-over manual exposure + hardware read-back, post-commit Video HDR & Global Tone Mapping disabling + 4 read-back confirmations + diagnostic ON/OFF comparison switch, and compacted translucent `bottomControlBar` overlay eliminating `16:9` side black bars while keeping `4:3`/`1:1` top/bottom bars and existing animations intact.

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
- **Preview Frame Rate & Shutter Cap:** `1/30s` frame-duration lock stays unconditionally active in both `AUTO` and `MANUAL` modes; manual shutter in Brief 004 is capped at `1/30s` (slow shutter `> 1/30s` deferred to backlog).
- **Manual Exposure & Hardware Integrity:** Simultaneous `setExposureModeCustom` with active-format clamping and immediate `device.iso` / `exposureDuration` read-back; hardware writes coalesced at `0.075s` (~13.3 Hz) on `com.rawcam.sessionQueue`; `device.lensAperture` read once on device attach with no KVO.
- **Post-Commit Device Pipeline Extensions:** Both carried-over manual exposure on lens swaps and Video HDR / Global Tone Mapping toggles run after active format assignment and `session.commitConfiguration()`, followed by immediate read-back verification (`isVideoHDREnabled`, `isGlobalToneMappingEnabled`, Bayer RAW availability, and `1/30s` frame-duration lock).
- **Viewfinder & Bottom Control Architecture:** `GeometryReader` spans full remaining safe-area height below `topBar` with `bottomControlBar` overlaid via translucent dark capsules + non-interactive scrim (`zero .ultraThinMaterial`), giving `16:9` full-width edge-to-edge framing via unmodified `calculatePreviewRect` while preserving `4:3`/`1:1` top/bottom black bars.

---

## 5. Open Questions & Backlog Items
- **Base ISO (`ISO 50` / `minISO`) Brightness Hypothesis:** Pending on-device HDR/GTM ON vs OFF visual brightness comparison (`tests/004.md` Section C).
- **48MP Bayer RAW Validation:** True Bayer RAW capture at 48MP (`8064x6048`) unverified until direct capture validation in Brief 005.
- **2x Sensor Crop RAW Delivery:** Open question for Brief 005: whether `AVCapturePhotoOutput` Bayer RAW capture applies `videoZoomFactor` at sensor/DNG level or delivers unzoomed full-sensor RAW requiring `calculateNormalizedCropRect` alignment.
- **Future Backlog:** Slow manual shutter (`> 1/30s`) with conditional frame-duration relaxation; virtual multi-camera (`TripleCamera`/`DualWideCamera`) Bayer RAW lens-switching probe.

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
  - **Prompter:** `2cdd7753-74e5-4c0c-82bb-85bafbfbc742`
  - **Builder:** `fd2628c9-103f-44fc-a440-0a732d3f88b8`
  - **Reviewer:** `6fe51b58-e54f-4c78-b583-f2749de08048`
  - **Tester:** `04123cbb-576f-41a7-b9b2-a2f7bc1cc4cd`
- **Brief 003 Subagent Conversation IDs (Prior Reference):**
  - **Prompter:** `06c04bdc-086e-4db1-9ffa-3eed4484dc90`
  - **Builder:** `b5e47a99-f9e4-4f28-9a74-af8b36462f09`
  - **Reviewer:** `3a6ef4c4-3ab3-4613-aaae-ac43ebe907db`
  - **Tester:** `22f80086-bea8-43f8-8c6b-1b7602792983`
