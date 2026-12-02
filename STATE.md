# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `005` (`briefs/005.md` — True Bayer RAW Capture Pipeline & 48MP Validation, Bayer-First `maxPhotoDimensions` Fix Revision)
- **Stage:** `plan review round 1 APPROVE WITH AMENDMENTS`
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `2f241ee9ccaaebb06b23e278905560a6c9bf761a`
- **Orchestration Loop:** Step 2 (Round 1 of 2) — `plan-verifier` (`4488d84b`) returned `APPROVE WITH AMENDMENTS` in `plan-reviews/005.md` (1 blocking finding on `FormatCache` `device.formats.first` picking non-RAW `4032x3024` formats without `supports30fps`/subtype verification, plus 2 should-fix + 1 minor items); sending verbatim amendments back to `prompter`, then running Round 2 `plan-verifier`.
- **Next Step:** `prompter` applies all 4 amendments from `plan-reviews/005.md` to `briefs/005.md`, update `STATE.md` to `brief amended`, then run Round 2 `plan-verifier` (`plan-reviews/005-r2.md`).

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **`plan-reviews/005.md` (Round 1 Verdict: `APPROVE WITH AMENDMENTS`):**
  1. **[Blocking]** `FormatCache` resolves `device.formats.first(where: { d == 4032x3024 })` without `supports30fps`/subtype/Bayer RAW verification (`needsSetup` never changed `activeFormat`); must filter `supports30fps`, fall back across alternative `30fps` formats matching `formatDimensions` / `.photo` preset inside `negotiateAndApplyBayerMaxPhotoDimensions`, cache winning format subtype/identifier + `maxPhotoDimensions` in memory on `sessionQueue`, and log `mediaSubType` FourCC.
  2. **[Should-Fix]** Pin exact post-commit ordering across `applyVideoHDRAndToneMapping`, `negotiateAndApplyBayerMaxPhotoDimensions`, `2x` zoom, `cameraFrameCounter.setPendingSwap`, `postToggleBayerRAWAvailable`, and `updatePhotoPipelineSnapshotOnSessionQueue()`.
  3. **[Should-Fix]** Annotate `2x` verified `1.0x` Bayer format in snapshot when zoomed, call `restoreZoomIfNeeded` on all `performCaptureOnSessionQueue` early-return errors after `2x` zoom reset, disable `MAX`/`12MP` picker while `isCapturingPhoto`, and synchronize `resolutionPreference` cleanly.
  4. **[Minor]** Specify full `surfacePreCaptureError` telemetry dump into `captureDiagnosticsLog` and `candidatePhotoDimensionsDescending` dedup/sort/tie-break/12MP fallback rules.

---

## 3. Completed & Active Briefs
- **Brief 001–004:** Complete & Device-Verified.
- **Brief 005 (`plan review round 1 APPROVE WITH AMENDMENTS` — Bayer-First Fix Revision):** Adds `CapturePipeline.candidatePhotoDimensionsDescending`, runtime Bayer-first `maxPhotoDimensions` + format-subtype negotiation with `(DeviceKind, PhotoResolutionPreference)` in-memory caching, `2x` pre-capture zoom reset before Bayer inspection, and full raw format/probe telemetry.

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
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
  - **Plan Verifier (Fix Round 1):** `4488d84b-89bc-47a8-955c-e321214d113d`
  - **Builder:** `3b4f022b-12d0-4ff9-a948-1a36147ffcb2`
  - **Reviewer (Round 1 & 2):** `d8dc1394-5d6e-4c55-8b21-4d1713228903`
  - **Tester:** `7c616c27-2420-4f9b-9ec5-bd1a41d6ccdc`
