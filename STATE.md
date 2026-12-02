# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `005` (`briefs/005.md` — True Bayer RAW Capture Pipeline & 48MP Validation, Bayer-First `maxPhotoDimensions` Fix Revision)
- **Stage:** `brief written`
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `cbf58c48462495a35ebd190ddf900defd7c7b59c`
- **Orchestration Loop:** Step 7 -> Step 1 complete (`briefs/005.md`, `ARCHITECTURE.md`, `BACKLOG.md` updated to resolve `"Bayer RAW unsupported on active lens/format"` across all lenses); proceeding immediately to Step 2 (`plan-verifier` Round 1).
- **Next Step:** Invoke `plan-verifier` (`plan-reviews/005.md`). Following developer's standing instruction, automatically proceed through amendments -> `builder` -> `reviewer` -> `tester` once `plan-verifier` approves.

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **Device Test Report (`tests/005.md`):** Developer reported `"i dont understand why but bayer raw is unsupported in all lenses i use and i cannot seem to click any photos and hence cannot test before it"` — diagnosed as `photoOutput.maxPhotoDimensions = 8064x6048` causing AVFoundation to drop `'bgg4'` Bayer RAW when `isAppleProRAWEnabled == false` (plus stale `8064x6048` in `DeviceFormatCache`, `setPhotoResolutionPreference` not re-negotiating `photoOutput.maxPhotoDimensions`, and `2x` checking formats before resetting zoom to `1.0`). Fix scoped into `briefs/005.md`.
- **`plan-reviews/005.md`:** Pending Round 1 verification of fix revision.

---

## 3. Completed & Active Briefs
- **Brief 001–004:** Complete & Device-Verified.
- **Brief 005 (`brief written` — Bayer-First `maxPhotoDimensions` Fix Revision):** Adds `CapturePipeline.candidatePhotoDimensionsDescending`, `negotiateAndApplyBayerMaxPhotoDimensions` with `(DeviceKind, PhotoResolutionPreference)` in-memory cache + probe trace, `2x` pre-capture zoom reset before Bayer format inspection, and full raw format/probe debug telemetry in `CameraState` + `DebugPanelView`.

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third. `photoOutput.maxPhotoDimensions` is always negotiated down from `8064x6048` -> `5712x4284` -> `4032x3024` as needed so True Bayer RAW DNG capture succeeds out of the box on all lenses.
- **Autonomous Plan Approval:** Active per developer instruction.

---

## 5. Open Questions & Backlog Items
- **48MP Bayer RAW Validation & 2x/Aspect Crop DNG Verification:** Pending physical device + `exiftool -a -G` results once the Bayer-first negotiation fix lands.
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
  - **Prompter (Initial & Amended):** `d7ad19cb-1f7d-499f-86cd-d22dde2ff20b`
  - **Prompter (Bayer Unsupported Fix):** `fd46ec87-ab0c-4b26-b7fb-55586e3c4d36`
  - **Plan Verifier (Prior Rounds 1 & 2):** `4e45bc86-821c-4791-81a2-a0b5c51cffc2`
  - **Builder:** `3b4f022b-12d0-4ff9-a948-1a36147ffcb2`
  - **Reviewer (Round 1 & 2):** `d8dc1394-5d6e-4c55-8b21-4d1713228903`
  - **Tester:** `7c616c27-2420-4f9b-9ec5-bd1a41d6ccdc`
