# RawCam v2 Backlog

## Vertical Slices & Sprints

- [x] **Brief 001: Project Skeleton, Live Preview, Dual-FPS Counter, 2-Config RAW Probe & Debug Panel**
  - **Verdict:** PASS (Verified on physical device)
  - Sensor: Back Wide Camera (`AVCaptureDeviceTypeBuiltInWideAngleCamera`)
  - Camera FPS: 30fps in daylight. UI FPS: 60fps.

- [x] **Brief 002: Aspect Ratio Framing, 30fps Lock, ProMotion 120Hz & Normalized Crop**
  - **Verdict:** PASS (Verified on physical device)
  - 30fps floor in low light, 120Hz ProMotion UI, 4:3 / 16:9 / 1:1 framing, normalized landscape crop math.

- [x] **Brief 003: Optical Lens Switching, On-Demand Bayer Report & Smoothness Restoration**
  - **Verdict:** PASS (All on-device tests verified: persistent cache, direct .5x/4x->2x switches, dark dissolve transition mask, 30fps lock, zoom ramp)
  - **Hardware Telemetry Verified:**
    - Discovered 3 physical back cameras: Ultrawide (.5, ƒ/2.2), Wide (1x/2x, ƒ/1.8), Telephoto (4x, ƒ/2.8).
    - All 3 physical lenses verified to support True Bayer RAW `'bgg4'` at 4032x3024 @ 30.0 fps with photo dims up to 8064x6048.
    - Pure model partitioned into `RawCamCore` target passing native `swift test` on Linux.
  - **Key Features & Smoothness Validated on Physical Device:**
    - One-time persistent format cache saved to disk (JSON) keyed by `cacheKey = "\(deviceModel)_\(systemVersion)"`, built behind initial setup splash screen and loaded on subsequent launches with zero runtime format probing.
    - Deterministic dark dissolve transition mask (`Color.black` opacity transition) eliminating frosting inconsistencies across all physical switches.
    - Single atomic `beginConfiguration()` / `commitConfiguration()` cycle on `sessionQueue`.
    - Monotonic swap token armed strictly post-commit for first-frame reveal.
    - Smooth 2x optical zoom ramping via `device.ramp(toVideoZoomFactor:withRate: 16.0)`.
    - Direct transitions from .5x and 4x to 2x engaging sensor crop immediately (`videoZoomFactor = 2.0`).
    - 30fps duration clamp and read-back restoration verified in total darkness (`Cam:` FPS solid at ~30.0 fps).

- [x] **Brief 004: Manual Exposure Engine, Honest Aperture Readout & Edge-to-Edge 16:9 Layout**
  - **Verdict:** PASS (Verified on physical device: *"works great go next"*; 45/45 Linux unit tests; `reviews/004.md` PASS)
  - Pure `RawCamCore/ExposureModel.swift` (logarithmic ISO mapping, 1/3-stop photographic shutter step mapping capped at `1/30s`, formatting, and `ExposureThrottleGate` 10–15Hz coalescer) verified via `swift test` on Linux.
  - Throttled ISO and shutter speed manual controls (`lockForConfiguration` coalesced to 10–15Hz max with trailing-edge flush on `com.rawcam.sessionQueue`, and immediate hardware `iso` / `exposureDuration` read-back).
  - Live KVO hardware sync (`iso`, `exposureDuration` only) in Auto mode without slider thumb-fighting in Manual mode, plus symmetric slider drag protection and resilient trailing flush.
  - Per-lens hardware bounds clamping (`activeFormat.minISO`/`maxISO`, `minExposureDuration`/`min(maxExposureDuration, 1/30s)`), post-commit carried-over manual apply on lens swaps, unconditional `1/30s` frame-duration lock in both `.auto` and `.manual` modes, and post-commit Video HDR / Global Tone Mapping toggles with 4 read-back confirmations + diagnostic ON/OFF check.
  - Dynamic read-only physical aperture readout (`AVCaptureDevice.lensAperture` read once per device attach) with zero simulated depth blur.
  - Compacted translucent bottom control deck overlay eliminating `16:9` side black bars while centering `4:3` and `1:1` symmetrically between `topBar` and the collapsed bottom deck via `calculatePreviewRect(..., bottomOverlayInset:)` and explicit `rect.origin` placement.

- [ ] **Brief 005: True Bayer RAW Capture Pipeline & 48MP Validation**
  - Select strictly Bayer pixel formats where `AVCapturePhotoOutput.isBayerRAWPixelFormat` is true (`isAppleProRAWEnabled = false`, `photoQualityPrioritization = .speed`).
  - Negotiate `photoOutput.maxPhotoDimensions` (and `AVCapturePhotoSettings.maxPhotoDimensions`) to the largest dimension per `(DeviceKind, PhotoResolutionPreference)` that preserves True Bayer RAW DNG formats (preventing `8064x6048` / `5712x4284` from dropping Bayer RAW on hardware while logging empirical probe telemetry per lens).
  - Enforce `videoZoomFactor == 1.0` & `videoScaleAndCropFactor == 1.0` during Bayer RAW capture (temporarily resetting `2x` sensor crop for capture and restoring on error or post-capture), compute even-aligned sensor crop rects from `calculateNormalizedCropRect` + zoom factor, and evaluate DNG crop metadata (`DefaultCropOrigin`/`DefaultCropSize`) + portrait EXIF orientation via `exiftool`.
  - Add Shutter button + haptic/visual shutter feedback in `ContentView` without regressing `16:9` edge-to-edge width or `4:3`/`1:1` vertical centering.
  - Save DNGs via `PHAssetCreationRequest` (`shouldMoveFile = true`), add `NSPhotoLibraryAddUsageDescription` to `Info.plist`, and handle Photos permission denial & Bayer RAW errors explicitly.
  - **Device Status:** Sections A & C verified on device during `tests/006.md`; Sections D, E, F blocked by `0.5x`/`4x` switch choppiness/freeze (addressed in Brief 007).

- [ ] **Brief 006: Codebase Simplification & Deduplication Refactor**
  - Apply `/ponytail:ponytail-audit` findings (~587-line cut across `Sources/RawCamCore/` and `Sources/RawCam/`) with zero changes to Brief 001–005 runtime behavior, UI layout, or Hard Rules:
    - Cut dead/redundant `FormatCache.swift` (`needsSetup` blind startup probe & `InitialSetupSplashView`), `FormatDescriptor`/`makeFormatDescriptor`/`selectOptimalFormat`, `LensDescriptor`, and `TargetDimensionsDecision`/`highRes48MPThreshold`/`selectTargetPhotoDimensions`.
    - Deduplicate `CameraEngine` post-commit pipeline/state sync, `runOnMain`, `resetZoomTo1x`/`apply30FPSLockIfSupported`, and raw diagnostic formatting; consolidate `RawPhotoCaptureDelegate` `CaptureResultRecord` builder; merge `UIFrameCounter` `DisplayLinkTarget` into `NSObject`; extract `PreviewUIView.enforcePortraitRotation()`.
    - Consolidate `ContentView` & `ExposureControlView` height-measurement `PreferenceKey`s, preview/overlay container, auto-to-manual slider handoff & rows, and `DebugPanelView` timing metrics formatting, plus corresponding `RawCamTests/` updates.
  - **Device Status (`tests/006.md`):** Section A & C PASS; Section B FAIL (`0.5x`/`4x` choppy/unusable); Sections D, E, F blocked pending Brief 007.

- [ ] **Brief 007: `0.5x` & `4x` Lens Switch Smoothness, Bounded Bayer Negotiation & Per-Lens Telemetry**
  - Fix unbounded live-session Tier 2 format sweep in `negotiateAndApplyBayerMaxPhotoDimensions` (`CameraEngine.swift`) with `.photo` preset initial baseline on cold launch & unverified physical swaps, bounded deduplicated fallback (`<= 3` formats, `<= 2` dims), and negative `.unavailable` caching (with fallback format metadata) in `verifiedMaxBayerByLens`.
  - Add pure `FormatSelector.mediaSubTypePriority` and `FormatSelector.ranksHigher` (`Sources/RawCamCore/FormatSelector.swift`) prioritizing `4:3`, `'420f'`/`'420v'`, `maxPhotoPixels`, and `isVideoBinned` over low-res or non-`4:3` high-bandwidth formats.
  - Coalesce rapid lens taps synchronously (`latestLensSwitchRequestID`) and guard `1.0s` timeout, `CameraFrameCounter` first-frame reveal, and all early-return/`1x <-> 2x` mask cleanups with the same `requestID` token.
  - Refresh `debugTelemetry` on every lens switch and expose active format (`videoDims`, subtype, `isVideoBinned`, FPS range, `sessionPreset`), cache status, and deterministic per-step swap timing in `DebugPanelView` (unblocking full `tests/006.md` Sections B, D, E, F on device).
  - **Device Status (`tests/007.md`):** Sections A, C, D, E, and F **PASS** (repeated captures on same lens work, EXIF metadata & `2x` crop verified); **Section B partial FAIL** — after capturing an image on one lens (e.g., `1x`), repeated captures on that same zoom succeed, but switching to another lens afterward shows Bayer RAW unsupported on every lens (addressed in Brief 008).

- [ ] **Brief 008: Post-Capture Lens Switch Bayer RAW Loss Fix**
  - Replace `AVCapturePhotoOutput` cleanly inside the single atomic physical-swap `beginConfiguration()`/`commitConfiguration()` transaction when `hasCapturedWithCurrentPhotoOutput == true` (with `maxPhotoQualityPrioritization = .speed` and `isAppleProRAWEnabled = false`), plus a bounded single-attempt pre-capture recovery guard if a `.verified` `1.0x` lens unexpectedly reports empty raw types.
  - Observe `photoOutput.availableRawPhotoPixelFormatTypes` via string-based Objective-C KVO to recover from transient post-commit empty raw arrays and refresh `Active Bayer RAW Format` after `2x -> 1x` zoom ramps settle.
  - Restore `fallbackFormat` cleanly if `negotiateAndApplyBayerMaxPhotoDimensions` Tier 2b exhausts all candidates, base `lensWarning` honestly on `finalPostToggleBayerRAW`, and log `photoOutput` reset/zoom/capture state in `debugTelemetry` and `captureDiagnosticsLog`.
  - **Device Status (`tests/008.md`):** **A1**, **D1**, and **D2** **PASS** (`MAX (48MP)` post-capture sweep `.5 -> 2x -> 4x -> 1x` captures Bayer DNGs on every lens); **A2** **FAIL**, **B** **FAIL completely** (rapid coalesced taps & `2x -> 1x` ramp refresh), **C** **FAIL completely** (`PhotoOutput Resets` / `hasCapturedSinceReset` / post-capture swap & reconcile metrics), **D3** not yet run (addressed in Brief 009).

- [ ] **Brief 009: `tests/008.md` Stabilization — Ramp KVO, Coalesced Tap Guarding & Single-Commit Reconcile**
  - Observe `AVCaptureDevice.isRampingVideoZoom` (with `isAwaitingZoomRampTo1x` guard) for deterministic `2x -> 1x` ramp completion refresh without `"⚠️ No Bayer RAW"` or `"Unsupported"` flashes.
  - Guard `applyLensSwitch` post-commit & Case 1 UI/telemetry writes against superseded `requestID`s, keep transition mask & `1.0s` timeout active across mixed rapid tap bursts, and arm `setPendingSwap` consistently on coalesced round-trips.
  - Prevent `reconcileMaxPhotoDimensionsForActiveLens(..., allowZoomRestore: false)` from triggering `postCaptureResolutionReconcile` or restoring `2.0x` zoom mid-capture, configure `topCandidate` inside the single swap/reset transaction for `.unverified` swaps and uncached `MAX <-> 12MP` reconciles with transient empty-RAW protection for sibling-verified formats, and stop `reconcileMaxPhotoDimensionsForActiveLens` from overwriting lens-swap timing metrics.
  - **Device status (`tests/009.md`, release `98ea6c6`) — Test A FAIL.** Wide captures Bayer DNG on launch, then shows `No Bayer RAW` when selected at `1x` or `2x` from `.5x` or Telephoto. **Sections B–D BLOCKED** by Test A. Brief 010 addresses the regression.

- [ ] **Brief 010 — Restore Bayer RAW when returning to Wide**
  - Revalidate the live Wide output at capture zoom after a physical return, reuse the verified configuration when possible, and recover with bounded negotiation and output replacement when needed.
  - Device report: photos are capturing successfully again across zooms. The exact Brief 010 / 009 checklist coverage, resolution combinations, metadata and timing remain unknown; do not mark those checks passed without evidence. A separate 2× color failure is tracked in Brief 011.

- [x] **Brief 011: Diagnose magenta 2× Bayer DNG output**
  - The native and cropped exports have identical RAW samples. Both declare 2×2 Bayer but contain a 4×4 Quad Bayer–style pattern. The color returns when the samples are decoded using the observed pattern. Brief 012 addresses capture from the affected sensor mode.

- [ ] **Brief 012: Keep 2× on the Wide 1× Bayer path**
  - Crop the viewfinder and the saved DNG without changing hardware zoom. Verify normal color and framing on the affected iPhone.

- [ ] **Brief 013: Main camera RAW resolution control**
  - Put MAX and 12 MP on the viewfinder. Report the resolved Bayer RAW dimensions on save when available, including a larger request that delivered a smaller frame. The developer reported 12 MP in EXIF after selecting MAX.

- [ ] **Brief 014: Complete the remaining camera features**
  - Manual white balance and focus with hardware capability checks and independent Auto modes.
  - Compact, dual-axis CoreMotion level with view-local updates.
  - Last-capture thumbnail, full-screen RAW review with zoom and pan, and original DNG sharing to Lightroom or Files.

- [ ] **Brief 015: Viewfinder grid and tap to focus**
  - Add a rule-of-thirds grid and replace the Near–Far slider with focus taps mapped to the viewed scene, including the 2x software crop.
  - The developer reports the grid and focus build work well on the phone.

- [x] **Brief 016: UI cleanup and sideways level**
  - Group Diagnostics, put verbose readbacks in disclosures, and simplify the shooting controls. Recognize upright, sideways, and near-flat phone positions in the viewfinder level.
  - The developer tested the build on an iPhone and reported that it works great.

- [ ] **Brief 017: RawCam Home Screen icon**
  - Packaged the supplied logo as a proportionally resized app icon. Brief 018 replaces this artwork.

- [ ] **Brief 018: Redrawn aperture icon**
  - Redrew the colored blades as a squircle aperture on a graphite background. Brief 019 replaces this artwork.

- [ ] **Brief 019: Full-bleed aperture icon**
  - Use the reference's soft blade gradients in an edge-to-edge icon with a squircle center. The iPhone appearance check is in `tests/019.md`.

- [ ] **Future Exploration: Virtual Multi-Camera Bayer RAW Evaluation**
  - Probe whether Bayer RAW capture works when switching lenses through a virtual multi-camera device (e.g. `AVCaptureDeviceTypeBuiltInTripleCamera` / `DualWideCamera`) by zoom factor, to eliminate physical input swaps entirely.

- [ ] **Future Enhancement: Slow Manual Shutter (> 1/30s)**
  - Extend manual shutter speed beyond the `1/30s` live-preview cadence (e.g. `1/15s`–`1.0s`) with controlled preview frame-duration relaxation and automatic `1/30s` restoration on fast shutter or Auto mode.
