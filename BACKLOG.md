# RawCam v2 Backlog

## Vertical Slices & Sprints

- [ ] **Brief 001: Project Skeleton, Live Preview, Dual-FPS Counter, 2-Config RAW Probe & Debug Panel**
  - Package.swift, xtool.yml, Info.plist (portrait lock, NSCameraUsageDescription).
  - Dedicated serial session queue (`CameraEngine`) with modern `@Observable` state mutated strictly on `@MainActor`.
  - Viewfinder preview using `AVCaptureVideoPreviewLayer` in `UIViewRepresentable`.
  - Frame rate range: min frame duration 1/60s, max frame duration 1/30s (60fps cap in daylight, 1/30s exposure in low light for SNR).
  - Dual-FPS diagnostics (Camera FPS via `AVCaptureVideoDataOutput` on dedicated `com.rawcam.videoDataQueue` + UI FPS via `CADisplayLink`), throttled to 2Hz updates.
  - In-app debug panel displaying Probe A & Probe B telemetry and fallback status with a "Copy to Clipboard" button (`UIPasteboard.general.string = text`).
  - Strict probe sequence: Probe A (`.photo` preset) -> Probe B (candidate 60fps format) -> pure format selection function evaluation -> attach video data output.
  - Pure format selection function over value types (`FormatDescriptor`) with Bayer fallback logic.
  - Modern `supportedMaxPhotoDimensions` API instead of deprecated dimensions API.
  - Interruption handling (`AVCaptureSessionWasInterrupted`, `AVCaptureSessionInterruptionEnded`, `AVCaptureSessionRuntimeError`).
  - Permission-denied fallback screen with "Open Settings" button (`UIApplication.openSettingsURLString`).
  - SwiftUI `scenePhase`-driven start/stop.

- [ ] **Brief 002: Lens Switching & Aspect Ratio Framing**
  - Implement shared pure `calculatePreviewRect(containerSize:aspectRatio:)`.
  - Viewfinder mask overlays for 4:3, 1:1, and 16:9.
  - Lens switching between Ultra-Wide (.5x), Wide (1x), and Sensor Crop / Telephoto (2x).
  - Clamp hardware zoom factors.

- [ ] **Brief 003: Manual Exposure Engine & Honest Aperture Readout**
  - Throttled ISO and shutter speed manual controls.
  - Background device configuration locks (`lockForConfiguration`).
  - Dynamic read-only physical aperture readout (`AVCaptureDevice.lensAperture`).

- [ ] **Brief 004: Manual White Balance & Focus Controls**
  - White balance Kelvin slider (2500K - 8000K) mapped to device temperature/tint.
  - Optional manual focus distance slider / tap to focus.

- [ ] **Brief 005: True Bayer RAW Capture Pipeline**
  - Select active Bayer pixel format (`isBayerRAWPixelFormat == true`).
  - DNG creation and direct saving to iOS Photo Library via `PHAssetCreationRequest`.
  - Explicit error handling if Bayer RAW is unsupported on active device.

- [ ] **Brief 006: CoreMotion Horizon Level & Zerocam UI**
  - High-contrast, distraction-free minimalist viewfinder interface.
  - CoreMotion accelerometer/gyro horizon indicator isolated from main view body updates.

- [ ] **Brief 007: In-App RAW Review & Lightroom Handoff**
  - Recent photo thumbnail display.
  - Full-screen high-resolution RAW photo inspector with zoom/pan.
  - One-tap URL scheme export to Adobe Lightroom Mobile (`lightroom://`).
