# RawCam v2 Backlog

## Vertical Slices & Sprints

- [x] **Brief 001: Project Skeleton, Live Preview, Dual-FPS Counter, 2-Config RAW Probe & Debug Panel**
  - **Verdict:** PASS (Verified on physical device)
  - **Telemetry Summary:**
    - Sensor: Back Wide Camera (`AVCaptureDeviceTypeBuiltInWideAngleCamera`)
    - Probe A: `4032x3024` @ 30.0 fps, Bayer format `'bgg4'` (0x62676734) supported.
    - Probe B: `4224x3024` @ 60.0 fps, zero RAW formats supported.
    - Fallback: Successfully fell back to Probe A format to protect Priority #1 (True Bayer RAW).
    - Camera FPS: 30fps in daylight.
    - UI FPS: 60fps (ProMotion 120Hz queued for Brief 002).
    - In-app debug panel and clipboard copy verified working on device.

- [x] **Brief 002: Aspect Ratio Framing, 30fps Lock, ProMotion 120Hz & Normalized Crop**
  - **Verdict:** PASS (Verified on physical device)
  - **Verification Summary:**
    - Camera FPS holds a rock-solid 30fps floor in all conditions (including dark room / covered lens) via 1/30s min/max duration lock on Probe A Bayer format.
    - UI FPS reaches a fluid 120fps on ProMotion displays (`CADisableMinimumFrameDurationOnPhone: true`).
    - Aspect ratio framing (4:3, 16:9, 1:1) renders with exact spatial dimensions, stable view identity, solid black letterboxing, and interruptible spring animations.
    - Unit tests in `RawCamTests/PreviewGeometryTests.swift` pass, verifying preview rects and landscape sensor crop rects.

- [ ] **Brief 003: Optical Lens Switching & Per-Lens RAW/Framerate Probe**
  - Optical lens switching: Ultra-Wide (.5x), Wide (1x), and Sensor Crop (2x) using `AVCaptureDevice.DiscoverySession`.
  - Systematically probe and log Bayer RAW format support and frame-rate capabilities across all physical lenses.
  - Answer open question: *Are other candidate 60fps formats on any lens RAW-capable?*
  - Display per-lens probe findings and physical aperture readout (`device.lensAperture`) in the UI and debug panel.
  - Clamp hardware zoom factors and preserve aspect ratio framing across lens transitions.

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
