# RawCam v2 Project State

## 1. Current Status
- **Current Brief:** `005` (`briefs/005.md` — True Bayer RAW Capture Pipeline & 48MP Validation)
- **Stage:** `review round 1 FAIL`
- **Git Branch:** `v2`
- **Latest Commit Hash (prior to this state commit):** `0bff1a79dd915606d93f615f51a99ed4ab540142`
- **Orchestration Loop:** Step 5 (Fix Loop Round 1 of 3) — `reviews/005.md` returned `FAIL` with 1 blocking finding (`CameraEngine.swift` zoom-ramp cancellation/restore during `2x`/`1x` capture) and 2 non-blocking items; sending back to `builder`.
- **Next Step:** `builder` fixes the listed findings in `reviews/005.md`, updates `LOG.md`, pushes to `origin/v2`, then re-run `reviewer` (Round 2).

---

## 2. Open Issues & Findings (Latest Reviews & Tests)
- **`plan-reviews/005-r2.md` (Round 2 Verdict: `APPROVE`):** Zero blocking, zero should-fix, and zero minor findings.
- **`reviews/005.md` (Round 1 Verdict: `FAIL`):**
  1. **[Blocking]** `Sources/RawCam/Camera/CameraEngine.swift` (lines 817–823, 1809–1830, 1866–1868, 1908–1927): `performCaptureOnSessionQueue` only checks `abs(Double(savedZoom) - 1.0) > 0.001` without checking `device.isRampingVideoZoom` or `CGFloat(capturedLens.zoomFactor)` (`2.0`/`1.0`), risking uncancelled ramps when tapping Shutter immediately or restoring transient mid-ramp zoom values instead of `CGFloat(capturedLens.zoomFactor)`.
  2. **[Non-blocking]** `Sources/RawCam/Views/ContentView.swift` (lines 142–159): `.onChange(of: state.lastCaptureSummary)` skips the save toast if two consecutive shots format to the exact same string.
  3. **[Non-blocking]** `Sources/RawCam/Camera/RawPhotoCaptureDelegate.swift` (lines 180–215): `didFinishCaptureForResolvedSettings` should ensure `onCaptureCompleted` fires even in a `!processed && error == nil` edge case so `activeCaptureIDs` and `isCapturingPhoto` always clear.

---

## 3. Completed & Active Briefs
- **Brief 001–004:** Complete & Device-Verified.
- **Brief 005 (`review round 1 FAIL` — Round 1 of 3 fix loop):** True Bayer RAW capture (`AVCapturePhotoOutput`, `isAppleProRAWEnabled = false`, `isBayerRAWPixelFormat`), 48MP vs 12MP `settings.maxPhotoDimensions`, `2x` zoom compliance, strong delegate retention, `ActiveArea`-clamped DNG crop metadata, temp `.dng` + `PHAssetCreationRequest` Photos save, shutter button + `ShutterRowHeightPreferenceKey` (`151.0 pt`), and `CameraState`-backed `DebugPanelView`.

---

## 4. Key Architectural Decisions
- **Priorities Hierarchy:** True Bayer RAW first, smoothness second, honest manual controls third.
- **Autonomous Plan Approval:** Active per developer instruction.

---

## 5. Open Questions & Backlog Items
- **48MP Bayer RAW Validation & 2x/Aspect Crop DNG Verification:** Actively targeted in Brief 005 device checklist.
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
  - **Plan Verifier (Round 1 & 2):** `4e45bc86-821c-4791-81a2-a0b5c51cffc2`
  - **Builder:** `3b4f022b-12d0-4ff9-a948-1a36147ffcb2`
  - **Reviewer (Round 1):** `d8dc1394-5d6e-4c55-8b21-4d1713228903`
- **Brief 004 Subagent Conversation IDs (Prior Reference):**
  - **Prompter:** `2cdd7753-74e5-4c0c-82bb-85bafbfbc742`, `e9f7dee9-c186-4915-a0b0-1198124db8c7`
  - **Plan Verifier:** `56e2cdc5-f9e1-438a-8ac1-e9bb965efcac`, `cbe1ddaa-d01c-4e25-85ad-f141e6848fd2`
  - **Builder:** `fd2628c9-103f-44fc-a440-0a732d3f88b8`, `c872fe63-d837-4e4d-b4e6-287aeda8ccd7`
  - **Reviewer:** `6fe51b58-e54f-4c78-b583-f2749de08048`, `9d4aaff4-6055-4ee4-8525-21a467b733e7`
  - **Tester:** `04123cbb-576f-41a7-b9b2-a2f7bc1cc4cd`, `94ae4ffd-fc5f-4b5a-b8e4-17ebf7d8c880`
