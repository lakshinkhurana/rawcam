# RawCam v2 Project State

## 1. Current Status
- **Current Status:** Brief 003 is complete and device-verified on physical iPhone.
- **Orchestration Loop:** Idle (no brief in progress).
- **Latest Commit:** `e561102d0e57addcb3ec517c7075b606c2eae188`
- **Git Branch:** `v2`
- **Next Suggested Step:** Brief 004: Manual Exposure Engine & Honest Aperture Readout (do not start until developer approves).

---

## 2. Completed Briefs
- **Brief 001:** Project skeleton (`Package.swift`, `Info.plist`), 30fps Bayer RAW live preview, dual-FPS diagnostics (Cam/UI), 2-configuration RAW capability probe, and in-app debug panel with clipboard copy.
- **Brief 002:** Spatially matched viewfinder aspect ratio framing (4:3, 16:9, 1:1) with solid black bars, 30fps low-light lock, ProMotion 120Hz opt-in, and pure normalized landscape sensor crop math.
- **Brief 003:** Optical lens switching (.5x, 1x, 2x, 4x Tele), `RawCamCore` pure library target with 26 unit tests on Linux, one-time persistent format cache, post-commit first-frame reveal with dark dissolve mask, smooth 2x optical zoom ramping, direct `.5x -> 2x` and `4x -> 2x` transitions, and on-demand per-lens reporting.

---

## 3. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
- **Preview Frame Rate:** 30fps preview is acceptable as long as true Bayer RAW output is preserved. The empirical 60fps format sweep was dropped after confirming candidate 60fps formats lack Bayer RAW support.
- **Optical Lens Switching Architecture:** Single atomic configuration transaction (`beginConfiguration` ... `commitConfiguration`) per physical swap on `com.rawcam.sessionQueue`.
- **Persistent Format Cache:** Evaluated once on fresh install behind a setup splash and persisted to disk keyed by device model and OS version; runtime swaps load from memory and strictly never probe formats.
- **Transition Masking:** Clean, deterministic dark dissolve (`Color.black` opacity transition) activated on tap and dismissed strictly on first post-commit frame arrival matching the monotonic swap token.
- **Hardware-Honest Controls:** iPhone physical lens irises are immutable; dynamic read-only f-number readouts (`device.lensAperture`) are displayed without simulated aperture adjustments.

---

## 4. Open Questions & Backlog Items
- **48MP Bayer RAW Validation:** While `supportedMaxPhotoDimensions` reports 48MP (`8064x6048`) capability on Wide, true Bayer RAW capture at 48MP remains unverified until direct capture validation in the RAW capture brief (Milestone 5).
- **2x Sensor Crop RAW Delivery:** Open question for Milestone 5: Does `AVCapturePhotoOutput` Bayer RAW capture apply `videoZoomFactor` at the sensor/DNG level, or does it deliver the unzoomed full-sensor frame requiring post-capture crop rect application? The preview at 2x must match the saved photo framing.
- **Virtual Multi-Camera Exploration:** Future exploration to probe whether Bayer RAW capture works when switching lenses through a virtual multi-camera device (e.g. `AVCaptureDeviceTypeBuiltInTripleCamera` / `DualWideCamera`) by zoom factor to eliminate physical input swaps entirely.
- **Unresolved Review/Test Items:** None. All acceptance criteria for Briefs 001, 002, and 003 pass code review and on-device testing.

---

## 5. Final Hardware Timings (from LOG.md)
Measured on physical device with persistent format cache:
- **1x <-> 2x (Optical Zoom Ramp):** Reconfig `0.0 ms`, Tap -> First Frame `~80–120 ms`
- **1x <-> .5x (Physical Swap):** Reconfig `~25–45 ms`, Tap -> First Frame `~160–220 ms`
- **1x <-> 4x Telephoto (Physical Swap):** Reconfig `~30–50 ms`, Tap -> First Frame `~170–240 ms`
- **Frame Duration Read-back:** Min: `1/30s`, Max: `1/30s` (locked at 30.0 fps in total darkness)

---

## 6. Conversation & Agent IDs
- **Orchestrator Conversation ID:** `a786b357-5e1c-4247-bd40-8f1adeaf6e31`
- **Subagent Conversation IDs (Best-Effort):**
  - **Prompter:** `06c04bdc-086e-4db1-9ffa-3eed4484dc90`
  - **Builder:** `b5e47a99-f9e4-4f28-9a74-af8b36462f09`
  - **Reviewer:** `3a6ef4c4-3ab3-4613-aaae-ac43ebe907db`
  - **Tester:** `22f80086-bea8-43f8-8c6b-1b7602792983`
