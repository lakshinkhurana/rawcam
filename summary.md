# RawCam v2 — Parent Source of Truth & Agent Handoff (`summary.md`)

> **If you are a new AI coding agent reading this file:** Treat this document as your authoritative bootstrap prompt and parent index for **RawCam v2** (`~/code/rawcam`). Verify current repository files on disk before acting, follow all **Hard Rules**, and resume **strictly** from [Section 5: Exact Resume Point & Step-by-Step Next Actions](#5-exact-resume-point--step-by-step-next-actions).

---

## 1. Repository, Git & Build Environment

- **Repo Root:** `~/code/rawcam`
- **GitHub Remote:** `origin` -> `https://github.com/lakshinkhurana/rawcam.git` (`isPrivate: true`, owner account `@lakshinkhurana`, author `Lakshin Khurana <177559294+lakshinkhurana@users.noreply.github.com>`)
- **Active Development Branch:** `v2` (tracking `origin/v2`).
  - Note: GitHub's `defaultBranchRef` is still `main` (`b201afb` — *"snapshot before v2 rebuild"*), so all v2 history lives on **`v2`**. Always commit and push to **`origin/v2`**.
- **Stack & Packaging (`Package.swift`, `xtool.yml`, `Info.plist`, `SPEC.md`):**
  - **Language/Tools:** Swift (`swift-tools-version: 6.0`, target setting `.swiftLanguageMode(.v5)`), SwiftUI, AVFoundation, `xtool` (`version: 1`, `bundleID: com.lakshin05.RawCam`, `product: RawCam`), `.iOS(.v17)` deployment target, portrait-only (`UISupportedInterfaceOrientations = [UIInterfaceOrientationPortrait]`), ProMotion 120Hz opt-in (`CADisableMinimumFrameDurationOnPhone = true`), Photos add-only (`NSPhotoLibraryAddUsageDescription`).
  - **Host Environment:** Linux Mint (`swift` 6.4.2 + `xtool`). There is **no local Mac / iPhone attached to the agent**; builds and pure-Swift unit tests are verified locally on Linux, and the developer sideloads `~/code/rawcam/xtool/RawCam.app` onto their physical iPhone for hardware verification.
  - **CI Status:** There are no `.github/workflows` runs on `v2` (`gh run list --branch v2` returns `no runs found`). Always run all three local checks before claiming a build passes:
    1. `swift test -Xswiftc -warnings-as-errors` (runs `RawCamTests` on Linux against `Sources/RawCamCore/`)
    2. `xtool dev build` (debug iOS cross-compilation -> `xtool/RawCam.app`, 0 errors, 0 warnings)
    3. `xtool dev build -c release` (release iOS cross-compilation -> `xtool/RawCam.app`, 0 errors, 0 warnings)

---

## 2. Priorities, Hard Rules & Multi-Agent Role Protocol

Read `AGENTS.md`, `.agents/rules/tool-restrictions.md`, `SPEC.md`, and `ARCHITECTURE.md` before making changes.

### Non-Negotiable Priorities (in strict order)
1. **True Bayer RAW capture, no Apple processing:** Linear Bayer pixel formats (`AVCapturePhotoOutput.isBayerRAWPixelFormat == true && !AVCapturePhotoOutput.isAppleProRAWPixelFormat`, observed `'bgg4'` / `0x62676734` on all 3 back cameras). `photoOutput.isAppleProRAWEnabled` MUST remain `false`; `photoQualityPrioritization = .speed`. Never fall back to Apple ProRAW, Smart HDR, Deep Fusion, or Global Tone Mapping.
2. **Smoothness (30fps camera / 120fps ProMotion UI):** Both `activeVideoMinFrameDuration` and `activeVideoMaxFrameDuration` locked to `CMTime(value: 1, timescale: 30)` in `.auto` and `.manual` modes. Physical lens swaps run in **one atomic `beginConfiguration()` / `commitConfiguration()` cycle**, masked by an opaque dark transition overlay dismissed on the next live sample buffer (`CameraFrameCounter`) or `1.0s` safety timeout.
3. **Correct, honest manual controls:** Fixed physical iPhone apertures (`ƒ/2.2` Ultrawide, `ƒ/1.8` Wide, `ƒ/2.8` Telephoto) are **read-only** (`AVCaptureDevice.lensAperture`); never simulate depth blur. Exposure sliders (`ISO`, `SHUTTER` capped at `1/30s`) clamp to active format `ExposureLimits` and throttle hardware writes via `ExposureThrottleGate` (`0.075s` / ~13.3Hz + trailing flush).

### Hard Engineering Rules (`AGENTS.md` & `ARCHITECTURE.md`)
- **Zero camera calls on `@MainActor`:** All `AVCaptureSession`, `AVCaptureDevice`, and `AVCapturePhotoOutput` work runs serially off the main thread on `com.rawcam.sessionQueue` (`.userInitiated`). Background KVO/capture callbacks dispatch back to `sessionQueue` or `@MainActor` safely.
- **`Sources/RawCamCore/` stays pure Swift/Foundation:** ZERO `AVFoundation`, `UIKit`, or `CoreMedia` imports so `swift test` runs natively on Linux.
- **UI Preview Invariant:** `CameraPreviewView` (`UIViewRepresentable` wrapping `AVCaptureVideoPreviewLayer`) stays mounted cleanly inside `ContentView` with zero `if/else` branching across `4:3` / `16:9` / `1:1`; sizing and symmetric vertical centering use one shared function `calculatePreviewRect(containerSize:aspectRatio:bottomOverlayInset:)`.
- **No drive-by refactors & no new SPM dependencies.** Keep code compact; comment only non-obvious hardware/AVFoundation quirks.
- **Never edit or build `legacy/`.**

### Verified AVFoundation / iOS SDK Traps (Empirical Lessons)
- **KVO Crash Trap (`AVCapturePhotoOutput.availableRawPhotoPixelFormatTypes`):** `@nonobjc` in Swift's AVFoundation overlay (`NS_REFINED_FOR_SWIFT` in Objective-C). Using `\AVCapturePhotoOutput.availableRawPhotoPixelFormatTypes` crashes at runtime with `Fatal error: Could not extract a String from KeyPath`. Use **string-based Objective-C KVO** (`"availableRawPhotoPixelFormatTypes"` via `PhotoOutputRawFormatsObserver`), and deterministically call `removeObserver` before swapping `photoOutput` and in `deinit` while `observedOutput` is still strongly retained.
- **KVO Safe (`AVCaptureDevice.isRampingVideoZoom`):** `@objc`-backed (`@property(readonly, getter=isRampingVideoZoom) BOOL rampingVideoZoom`), KVO-compliant via `device.observe(\.isRampingVideoZoom, options: [.new])`.
- **Bayer RAW + Zoom Constraint:** AVFoundation throws `NSInvalidArgumentException` if `capturePhoto` requests Bayer RAW while `device.videoZoomFactor != 1.0` or `connection.videoScaleAndCropFactor != 1.0`. Therefore `2x` (`sensorCrop`) captures cancel zoom ramps, reset `videoZoomFactor = 1.0` before capture, rely on clamped even-aligned `DefaultCropOrigin`/`DefaultCropSize` tags, and restore `2.0x` post-capture.
- **60fps Format Constraint on Hardware:** `4224x3024` 60fps formats expose `availableRawPhotoPixelFormatTypes == []`. Always start from `session.sessionPreset = .photo` (`4032x3024` `'420f'` @ `30.0 fps`, max photo dims `[4032x3024, 5712x4284, 8064x6048]`).
- **Post-Capture `AVCapturePhotoOutput` Pipeline Binding:** After `capturePhoto(with:delegate:)` runs once, physically swapping inputs (`removeInput`/`addInput`) while keeping the same `AVCapturePhotoOutput` instance can cause `availableRawPhotoPixelFormatTypes` to drop to `[]` across lenses — mitigated in Brief 008 by `replacePhotoOutputInTransaction(reason:)` inside the single atomic swap transaction.

### Workflow Roles & Tool Separation (`.agents/`)
The project uses an orchestrated multi-role file-handoff workflow (see `.agents/agents/` and `.agents/rules/tool-restrictions.md`):
- **Prompter** (`.agents/agents/prompter.md`): writes `briefs/NNN.md`, updates `BACKLOG.md` / `ARCHITECTURE.md` (no app source edits).
- **Plan Verifier** (`.agents/agents/plan-verifier.md`): read-only verification before code is written; writes `plan-reviews/NNN.md` and `plan-reviews/NNN-r2.md` (max 2 rounds).
- **Builder** (`.agents/agents/builder.md`): implements exactly one approved brief, updates `LOG.md`, verifies `swift test` + `xtool dev build` (debug & release), pushes.
- **Reviewer** (`.agents/agents/reviewer.md`): read-only diff review vs brief + `AGENTS.md`; writes `reviews/NNN.md` (`PASS` or `FAIL`, max 3 fix rounds).
- **Tester** (`.agents/agents/tester.md`): writes `RawCamTests/` unit tests + `tests/NNN.md` device checklist (never edits app source files).
- **Orchestrator** (`.agents/agents/orchestrator.md`): updates `STATE.md` at every stage and coordinates strictly through files.
- *Note:* If operating as a single standalone coding agent (not orchestrator+subagents), still follow the exact same verification gates (Brief -> Plan Review -> Implementation + `swift test` + `xtool dev build` debug/release -> Diff Review against brief & `AGENTS.md` -> Checklist in `tests/NNN.md` -> `LOG.md` & `STATE.md` update) and **always ask developer approval before building unless already approved**.

---

## 3. Complete Project & Hardware History

### Confirmed Physical Hardware Profile (Developer's iPhone, Telemetry `2026-12-04`)
| UI Option | `DeviceKind` | Physical Camera | Aperture | Active Video Format | Raw Pixel Format | `supportedMaxPhotoDimensions` |
|---|---|---|---|---|---|---|
| `.5` | `.ultraWide` | Back Ultra Wide Camera | `ƒ/2.2` | `4032x3024` `'420f'` `30fps` | `'bgg4'` (`0x62676734`) | `4032x3024`, `5712x4284`, `8064x6048` |
| `1x` | `.wide` | Back Camera | `ƒ/1.8` | `4032x3024` `'420f'` `30fps` | `'bgg4'` (`0x62676734`) | `4032x3024`, `5712x4284`, `8064x6048` |
| `2x` | `.sensorCrop` | Back Camera (`zoom=2.0`) | `ƒ/1.8` | `4032x3024` `'420f'` `30fps` | `'bgg4'` (`0x62676734`) | `4032x3024`, `5712x4284`, `8064x6048` |
| `4x` | `.telephoto` | Back Telephoto Camera | `ƒ/2.8` | `4032x3024` `'420f'` `30fps` | `'bgg4'` (`0x62676734`) | `4032x3024`, `5712x4284`, `8064x6048` |

### Completed & Active Vertical Slices (`briefs/001.md` – `briefs/009.md`)
- **Briefs 001–004 (`[x]` Verified PASS on device):** Project skeleton, `RawCamCore` split, dual-FPS `30fps / 120Hz` preview, `4:3`/`16:9`/`1:1` `calculatePreviewRect`, optical lens switching, manual ISO & `1/30s`-capped shutter (`ExposureThrottleGate`), read-only aperture, edge-to-edge `16:9` bottom control deck, HDR/GTM disable + read-backs.
- **Brief 005 (`reviews/005.md` PASS, `tests/005.md`):** True Bayer RAW capture pipeline (`RawPhotoCaptureDelegate`), `MAX (48MP)` vs `12MP` negotiation, `2x` zoom-reset DNG crop metadata, `PHAssetCreationRequest` `.dng` persistence.
- **Brief 006 (`reviews/006.md` PASS, `tests/006.md`):** Ponytail audit deduplication refactor (`-687` net lines total, removed unused `FormatCache` cold splash). On-device testing revealed `0.5x`/`4x` switch choppiness.
- **Brief 007 (`reviews/007.md` PASS, `tests/007.md`):** Pure `FormatSelector` ranking (`RawCamCore/FormatSelector.swift`, `FormatSelectorTests.swift`), `.photo` preset cold/unverified baseline, bounded `<= 3x2` negotiation + `.unavailable` caching, synchronous `requestID` tap coalescing, Debug Panel active format & step timing metrics.
  - *Device Result (`tests/007.md`):* **A, C, D, E, F PASS** (verified EXIF & `2x` crop); **B partial FAIL** (repeated captures on same lens work, switching lenses post-capture lost Bayer RAW across all lenses).
- **Brief 008 (`918d9a6`, `d730899` LOG, `reviews/008.md` PASS `39b654e`, `tests/008.md` `2509fec`):** Post-capture `AVCapturePhotoOutput` replacement (`replacePhotoOutputInTransaction`), bounded pre-capture recovery, string-based KVO (`PhotoOutputRawFormatsObserver`), `fallbackFormat` restoration, live telemetry fields.
  - **Device Results Reported on `tests/008.md` (Developer test on physical iPhone):**
    - **A1 PASS:** Cold launch `1x` `MAX (48MP)`, 2+ captures on `1x`, then `.5 -> 2x -> 4x -> 1x` captures succeeded on every lens.
    - **A2 FAIL:** Interleaved cross-lens captures + post-capture `MAX <-> 12MP` switching failed.
    - **B FAIL completely:** Post-capture rapid coalesced lens taps (`B1`) and `2x -> 1x` ramp Bayer snapshot/warning refresh (`B2`) failed.
    - **C FAIL completely:** Repeated-capture vs post-capture `PhotoOutput Resets` / `hasCapturedSinceReset` and post-capture swap/reconcile timing metrics (`C1`, `C2`) failed.
    - **D1 & D2 PASS:** Layout, `30fps` cam / `120fps` UI, manual exposure carry-over, read-only aperture, HDR/GTM OFF read-backs passed.
    - **D3 NOT DONE:** `exiftool` Bayer DNG sweep & rapid-shutter/background regression not yet re-run.

#### Exact Telemetry Snippet Captured During `tests/008.md` Failure
Key anomalous lines observed in the developer's pasted report:
- `Last Record Requested: 4032x3024` / `Resolved: 4032x3024` / `Actual Buffer: 4224x3024` / `DNG Size: 11000689 bytes` while `Resolution Preference: MAX`, `Configured photoOutput.maxPhotoDimensions: 8064x6048`
- `Session Reconfig: 291.6 ms | HDR/GTM Lock: 0.0 ms | Bayer Probe: 0.0 ms | Total Swap: 291.6 ms`
- `Tap -> First Frame: 0.0 ms (Target: < 350ms)` (stale `0.0 ms` alongside `291.6 ms` reconfig)
- `PhotoOutput Resets: 2 (last: postCaptureResolutionReconcile(1x,MAX)) | hasCapturedSinceReset: false` (capture-path `reconcileMaxPhotoDimensionsForActiveLens` ran unexpectedly on `1x MAX`)

### Current Offline Verification Baseline (Verified on `4a12754` / `d730899`)
- `swift test -Xswiftc -warnings-as-errors`: **71/71 tests passed** in `0.526s`, **0 warnings** (`CapturePipelineTests` 27/27, `ExposureModelTests` 15/15, `FormatSelectorTests` 9/9, `LensModelTests` 6/6, `PreviewGeometryTests` 14/14).
- `xtool dev build` (debug): **PASS** (`7.07s` / `15.77s`, 0 errors, 0 warnings).
- `xtool dev build -c release`: **PASS** (`50.06s` / `56.28s`, 0 errors, 0 warnings).

---

## 4. Current State of Brief 009 (Planned & Verified — NOT Built Yet)

In response to the `tests/008.md` results, the developer instructed: **`"create only the plan and verify it for now , do not build yet"`**.
That planning and verification cycle is **100% complete** with **zero unbuilt code edits in `Sources/`**:

- **Plan (`briefs/009.md`, commit `c674153`):**
  1. **Section 4.1 (`2x -> 1x` Ramp KVO & `t = 0 ms` Race):** Add `rampingZoomObservation = device.observe(\.isRampingVideoZoom, options: [.new])` (invalidated in `invalidateExposureObservers()` and `deinit`) + `sessionQueue` flag `isAwaitingZoomRampTo1x`. Include `isAwaitingZoomRampTo1x` in `effectiveBayerRAWAvailable` and `updatePhotoPipelineSnapshotOnSessionQueue()`. At ramp completion (`!active.isRampingVideoZoom && zoom <= 1.001`), run `refreshBayerStateAfterZoomRampOnSessionQueue(device:)` with at most one guarded `0.05s` `asyncAfter` re-check on a `.verified` `.wide` lens (deferring `"⚠️ No Bayer RAW"` / `"Unsupported"` flashes while waiting).
  2. **Section 4.2 (Coalesced Rapid Taps & Deferred Post-Commit Completion):** Compute `hasActiveTransitionMask = isPhysicalSwap || state.isLensTransitioning` on `@MainActor` inside `switchLens` (preserving transition mask & `1.0s` safety timeout for `2x -> Telephoto -> .5 -> 1x`). Add `sessionQueue` flag `needsPostCommitSyncForCurrentDevice` (set `true` at Case 2 `commitConfiguration()`, cleared after HDR/GTM + `.unverified` negotiation + zoom + exposure + snapshot + `syncDeviceStateToMainActor`). Re-check `requestID == currentLatestLensSwitchRequestID()` post-commit and inside Case 1's `@MainActor` `Task`; if a superseded Case 2 swap skipped post-commit setup, finish deferred setup when the winning tap lands on `currentLens == option` or Case 1. Arm `cameraFrameCounter.setPendingSwap(...)` when `hasActiveTransitionMask == true` on Case 1 or `currentLens == option` without clearing `isLensTransitioning` eagerly; arm `setPendingSwap` immediately post-commit on `.verified`/`.unavailable` Case 2 swaps.
  3. **Section 4.3 (Capture-Path Guard, Single-Commit `topCandidate` & Honest Swap Metrics):** Add `allowZoomRestore: Bool = true` to `reconcileMaxPhotoDimensionsForActiveLens` (`CameraEngine.swift:2583–2756`), passing `false` from `performCaptureOnSessionQueue`, guarding `needsZoomRestore` on BOTH cached and uncached branches, and returning early on matching `.verified` `(maxPhotoDimensions, formatMediaSubType, formatDimensions)` so repeated captures (`C1`) never trigger `postCaptureResolutionReconcile` or restore `2.0x` zoom mid-capture. Configure `topCandidatePhotoDimension(...)` inside the single `beginConfiguration()`/`commitConfiguration()` cycle on both `.unverified` Case 2 and uncached `hasCapturedWithCurrentPhotoOutput` reconciles, add at most one off-main-thread `Thread.sleep(forTimeInterval: 0.05)` re-check in `negotiateAndApplyBayerMaxPhotoDimensions` on sibling-verified formats (`MAX <-> 12MP`), and make timing params optional (`Double? = nil`) in `refreshTelemetryAndMetricsOnMainActor` so non-swap calls (`reconcileMaxPhotoDimensionsForActiveLens`, HDR/GTM toggle) stop overwriting `lastSessionReconfigMs` / `lastTotalSwapMs`.
- **Plan Verification Verdicts:**
  - Round 1: `plan-reviews/009.md` (`7978667`) -> `APPROVE WITH AMENDMENTS` (caught `needsPostCommitSyncForCurrentDevice`, `hasActiveTransitionMask`, uncached line `2668` `allowZoomRestore` guard, `0.05s` re-check guards, `isAwaitingZoomRampTo1x` guard, and `291.6 ms` single-commit attribution).
  - Round 2: `plan-reviews/009-r2.md` (`2581088`) -> **`APPROVE` (0 Blocking, 0 Should-Fix, 0 Minor)**.
- **Backlog Shift (`BACKLOG.md` updated in `d864507`):**
  - Brief 010: Manual White Balance & Focus Controls
  - Brief 011: CoreMotion Horizon Level & Zerocam Minimalist UI
  - Brief 012: In-App RAW Review & Lightroom Handoff
  - Future Explorations: Virtual Multi-Camera Bayer RAW Evaluation; Slow Manual Shutter (`> 1/30s`)

---

## 5. Exact Resume Point & Step-by-Step Next Actions

Read `STATE.md` first. At the time of writing:
- **Branch / Commit:** `v2` at `2581088` (clean working tree once `summary.md` is pushed).
- **Current Stage:** `brief: 009`, `stage: plan verified round 2 APPROVE`.
- **Blocking Question Pending Developer Input:** `briefs/009.md` is verified and **waiting for explicit developer approval to build** (*"create only the plan and verify it for now , do not build yet"*).

### What to Do Next
1. **Before writing any code:** Confirm the developer wants to proceed with building `briefs/009.md` (unless the user prompt resuming you explicitly says `"build"`, `"approve"`, `"go"`, `"continue"`, or `"implement briefs/009.md"`).
2. **When approved -> Build Phase (`briefs/009.md`):**
   - Update `STATE.md` -> `stage: approved`, commit, and push.
   - Implement `briefs/009.md` **strictly inside `Sources/RawCam/Camera/CameraEngine.swift`** (zero changes to `Sources/RawCamCore/`, `RawCamTests/`, `Sources/RawCam/Views/`, or `legacy/`).
   - Verify all 3 local checks pass with **0 errors, 0 warnings**:
     - `swift test -Xswiftc -warnings-as-errors` (`71/71`)
     - `xtool dev build` (debug)
     - `xtool dev build -c release` (release)
   - Append a concise entry to `LOG.md`, commit + push to `origin/v2`, update `STATE.md` -> `stage: built`.
3. **Code Review Phase (`reviews/009.md`):**
   - Perform an independent strict review (or invoke `reviewer`) against every Reviewer Criterion (`#1`–`#4`) in `briefs/009.md` and every Hard rule in `AGENTS.md`.
   - Write `reviews/009.md` (`PASS` or `FAIL`; fix loop max 3 rounds). Commit + push, update `STATE.md` -> `stage: review round N PASS`.
4. **Testing & Device Checklist Phase (`tests/009.md`):**
   - Re-verify `swift test -Xswiftc -warnings-as-errors`, `xtool dev build` (debug & release), and write `tests/009.md` covering `A2`, `B1`, `B2`, `C1`, `C2`, `D1`–`D3`, plus **investigating `Last Record Requested: 4032x3024` vs `Configured photoOutput.maxPhotoDimensions: 8064x6048` on 48MP `1x` if still present on device**.
   - Update `STATE.md` -> `stage: awaiting device results`, commit + push to `origin/v2`, and present `tests/009.md` to the developer for on-device testing.
5. **After `tests/009.md` Passes on Device:** Mark Brief 009 complete in `BACKLOG.md` & `STATE.md`, and proceed to Brief 010 (Manual White Balance & Focus) only when the developer requests.

---

## 6. Complete Verified Workspace Index

| Path | Purpose |
|---|---|
| `AGENTS.md` | Project-wide priorities, stack, role rules, and Hard engineering rules |
| `SPEC.md` | Full product specification and M1–M8 milestone roadmap |
| `ARCHITECTURE.md` | Threading invariants (`com.rawcam.sessionQueue`), `RawCamCore` boundary, preview math, Bayer & exposure architecture |
| `BACKLOG.md` | Vertical slice backlog (`001`–`012`) and latest on-device status notes |
| `STATE.md` | Live orchestrator state (`brief`, `stage`, `review_round`, `last_commit`, conversation IDs, `notes`) |
| `LOG.md` | Chronological implementation & verification log through Brief 008 (`d730899`) |
| `Package.swift`, `xtool.yml`, `Info.plist` | SwiftPM targets (`RawCamCore`, `RawCam`, `RawCamTests`), bundle `com.lakshin05.RawCam`, portrait/ProMotion/Photos plist keys |
| `Sources/RawCamCore/*.swift` | Pure Foundation logic: `CapturePipeline.swift`, `ExposureModel.swift`, `FormatSelector.swift`, `LensManager.swift`, `PreviewGeometry.swift` |
| `Sources/RawCam/Camera/*.swift` | AVFoundation/UIKit layer: `CameraEngine.swift`, `CameraFrameCounter.swift`, `CameraPreviewView.swift`, `RawPhotoCaptureDelegate.swift`, `UIFrameCounter.swift` |
| `Sources/RawCam/Views/*.swift` | SwiftUI UI: `ContentView.swift`, `DebugPanelView.swift`, `ExposureControlView.swift`, `LensSelectorView.swift`, `PermissionDeniedView.swift` (+ `Sources/RawCam/RawCamApp.swift`) |
| `RawCamTests/*.swift` | Linux XCTest suites (`71` tests): `CapturePipelineTests.swift`, `ExposureModelTests.swift`, `FormatSelectorTests.swift`, `LensModelTests.swift`, `PreviewGeometryTests.swift` |
| `briefs/001.md`–`009.md` | Slice specs (`briefs/009.md` at `c674153` is current approved plan) |
| `plan-reviews/004.md`–`009-r2.md` | Pre-code verification verdicts (`plan-reviews/009-r2.md` at `2581088` is `APPROVE`) |
| `reviews/001.md`–`008.md` | Post-build code review verdicts (`reviews/008.md` at `39b654e` is `PASS`) |
| `tests/001.md`–`008.md` | CI/build logs & on-device test checklists (`tests/008.md` at `2509fec` is latest) |
| `.agents/` | Agent prompts (`agents/*.md`, `roles/*.md`), `rules/tool-restrictions.md`, `workflows/ship.md` |
| `legacy/` | V1 reference-only directory (**never edit or build**) |
