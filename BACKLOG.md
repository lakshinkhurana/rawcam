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

- [ ] **Brief 002: Aspect Ratio Framing, 30fps Lock, ProMotion 120Hz & Normalized Crop**
  - Implement pure `calculatePreviewRect(containerSize:aspectRatio:)` and `calculateNormalizedCropRect(aspectRatio:sensorDimensions:)` in `PreviewGeometry.swift`.
  - Explicitly size `CameraPreviewView` to calculated rect (no full-screen overlay bars) with solid black background.
  - Stable SwiftUI view identity with interruptible spring animation between aspect ratios (4:3, 16:9, 1:1) and synchronized `CALayer` layout.
  - Lock both `activeVideoMinFrameDuration` and `activeVideoMaxFrameDuration` to 1/30s (`CMTime(value: 1, timescale: 30)`), validated against `videoSupportedFrameRateRanges`.
  - Enable 120Hz ProMotion UI rendering via `CADisableMinimumFrameDurationOnPhone` in `Info.plist` and `preferredFrameRateRange` on `CADisplayLink`.
  - Add unit tests for preview-rect and normalized-crop math across multiple portrait viewport dimensions (e.g., 393x852, 430x932, 375x812).

- [ ] **Brief 003: Optical Lens Switching & Per-Lens RAW/Framerate Probe**
  - Optical lens switching: Ultra-Wide (.5x), Wide (1x), and Sensor Crop (2x) using `AVCaptureDevice.DiscoverySession`.
  - Systematically probe and log Bayer RAW format support and frame-rate capabilities across all physical lenses.
  - Answer open question: *Are other candidate 60fps formats on any lens RAW-capable?*
  - Clamp hardware zoom factors.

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
