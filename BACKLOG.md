# RawCam v2 Backlog

## Vertical Slices & Sprints

- [x] **Brief 001: Project Skeleton, Live Preview, Dual-FPS Counter, 2-Config RAW Probe & Debug Panel**
  - **Verdict:** PASS (Verified on physical device)
  - Sensor: Back Wide Camera (`AVCaptureDeviceTypeBuiltInWideAngleCamera`)
  - Camera FPS: 30fps in daylight. UI FPS: 60fps.

- [x] **Brief 002: Aspect Ratio Framing, 30fps Lock, ProMotion 120Hz & Normalized Crop**
  - **Verdict:** PASS (Verified on physical device)
  - 30fps floor in low light, 120Hz ProMotion UI, 4:3 / 16:9 / 1:1 framing, normalized landscape crop math.

- [ ] **Brief 003: Optical Lens Switching, On-Demand Bayer Report & Smoothness Restoration**
  - **Status:** IN PROGRESS (Working Brief: One-Time Persistent Format Cache & Transition Mask Refinement)
  - **Hardware Telemetry Verified:**
    - Discovered 3 physical back cameras: Ultrawide (.5, ƒ/2.2), Wide (1x/2x, ƒ/1.8), Telephoto (4x, ƒ/2.8).
    - All 3 physical lenses verified to support True Bayer RAW `'bgg4'` at 4032x3024 @ 30.0 fps with photo dims up to 8064x6048.
    - Pure model partitioned into `RawCamCore` target passing native `swift test` on Linux.
  - **Device Verification Progress:**
    - Section A (Pending tap highlight): PASS
    - Section B2 (Wide switch back): PASS
    - Section C (2x optical zoom ramp): PASS
    - Section E (30fps lock in darkness): PASS
    - Section F (Timing instrumentation & telemetry): PASS
    - Section G (Aspect ratio continuity across lenses): PASS
  - **Final Refinements in Progress (Option B):**
    - One-time persistent format cache saved to disk (keyed by device model and OS version), built once on first launch behind a clean "Setting up camera..." splash screen.
    - Runtime swaps load directly from persisted cache; strictly NEVER probe formats or call `availableRawPhotoPixelFormatTypes` at runtime.
    - Replace inconsistent SwiftUI `.ultraThinMaterial` frosting with deterministic, elegant dark dissolve transition mask (`Color.black` opacity transition).
    - Arm first-frame reveal token strictly post-commit to prevent old in-flight frames from prematurely clearing the transition mask.
    - Latency diagnostic target: track turnaround toward `< 350ms`, logging session reconfig and tap-to-first-frame separately.
    - Direct 2x switch fix: when transitioning from .5x or 4x directly to 2x, apply `videoZoomFactor = 2.0` on the Wide camera and confirm `selectedLens = .sensorCrop` (preventing reverting to 1x).

- [ ] **Brief 004: Manual Exposure Engine & Honest Aperture Readout**
  - Throttled ISO and shutter speed manual controls.
  - Background device configuration locks (`lockForConfiguration`).
  - Dynamic read-only physical aperture readout (`AVCaptureDevice.lensAperture`).

- [ ] **Brief 005: True Bayer RAW Capture Pipeline & 48MP Validation**
  - Select active Bayer pixel format (`'bgg4'`).
  - Configure maximum 48MP resolution (`8064x6048`) and directly validate 48MP Bayer RAW output.
  - Apply normalized sensor crop rect calculated by `PreviewGeometry`.
  - DNG creation and direct saving to iOS Photo Library via `PHAssetCreationRequest`.
  - Explicit error handling if Bayer RAW is unsupported on active device.

- [ ] **Brief 006: Manual White Balance & Focus Controls**
  - White balance Kelvin slider (2500K - 8000K) mapped to device temperature/tint.
  - Optional manual focus distance slider / tap to focus.

- [ ] **Brief 007: CoreMotion Horizon Level & Zerocam Minimalist UI**
  - High-contrast, distraction-free minimalist viewfinder interface.
  - CoreMotion accelerometer/gyro horizon indicator isolated from main view body updates.

- [ ] **Brief 008: In-App RAW Review & Lightroom Handoff**
  - Recent photo thumbnail display.
  - Full-screen high-resolution RAW photo inspector with zoom/pan.
  - One-tap URL scheme export to Adobe Lightroom Mobile (`lightroom://`).

- [ ] **Future Exploration: Virtual Multi-Camera Bayer RAW Evaluation**
  - Probe whether Bayer RAW capture works when switching lenses through a virtual multi-camera device (e.g. `AVCaptureDeviceTypeBuiltInTripleCamera` / `DualWideCamera`) by zoom factor, to eliminate physical input swaps entirely.
