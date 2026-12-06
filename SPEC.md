# RawCam v2 Specification

## 1. Product Overview

RawCam v2 is a personal-use iOS camera application engineered for mobile photographers who demand unprocessed sensor data and uncompromised manual control. Rebuilt from scratch on branch `v2`, RawCam prioritizes absolute imaging truth and smooth responsiveness over computational effects.

---

## 2. Core Priorities & Hardware Realities

In order of non-negotiable priority:

1. **True Bayer RAW capture, no Apple processing:**
   Capture 14-bit linear Bayer RAW (`'bgg4'` / `kCVPixelFormatType_14Bayer_BGGR`) directly from the sensor and write standard Adobe DNG assets to the Photo Library. Under no circumstances should Apple ProRAW, Smart HDR, Deep Fusion, semantic rendering, or tone mapping be enabled.
   - *Empirical Hardware Observation:* On the physical test device's wide back camera (`AVCaptureDeviceTypeBuiltInWideAngleCamera`), the tested 60fps candidate format (`4224x3024`) exposed zero RAW formats (`availableRawPhotoPixelFormatTypes = []`). The photo-preset format (`sessionPreset = .photo`, 4032x3024 @ 30fps) provides genuine 14-bit linear Bayer RAW (`'bgg4'`).
   - *Open Hardware Question:* *Are other candidate 60fps formats on this device RAW-capable?* This will be systematically probed across all lenses in Milestone 3.
   - *48MP Bayer RAW Status:* While `supportedMaxPhotoDimensions` lists `8064x6048` as supported on the photo preset, full 48MP Bayer RAW capture is unverified by telemetry alone and must be directly tested during photo capture in Milestone 5.
   - *Format Fallback Invariant:* True Bayer RAW takes absolute precedence over viewfinder frame rate. The camera engine must prefer the Bayer-RAW-capable format.
2. **Smoothness (30fps camera cadence / 120Hz UI):**
   The viewfinder feed renders at 30fps in daylight, with `activeVideoMinFrameDuration` and `activeVideoMaxFrameDuration` both set to 1/30s (validated against supported frame rate ranges) to maintain a stable 30fps floor even in low light. UI animations, touch gestures, and overlays operate at up to 120Hz on ProMotion displays (`CADisableMinimumFrameDurationOnPhone`). All camera operations execute strictly off the main thread.
3. **Correct, honest manual controls:**
   Hardware capabilities must be honestly represented. iPhone lenses have fixed physical apertures; apertures are displayed as real-time read-only values (`ƒ/1.8`, `ƒ/2.2`, etc.) with zero simulated depth blur. Exposure sliders are clamped to actual device hardware limits.

---

## 3. Hardware & Toolchain Environment

- **Target Device:** Tested on physical hardware running iOS 17+. *(Note: Device model labels like "iPhone 16 / iPhone18,1" originated from legacy workspace notes, not runtime hardware telemetry. Runtime telemetry identifies the sensor as `Back Camera (AVCaptureDeviceTypeBuiltInWideAngleCamera)`).*
- **Host Development OS:** Linux Mint 22.3 / Ubuntu 24.04 LTS (x86_64).
- **Toolchain:** `swiftly` (Swift 6.4.2), Darwin SDK `iPhoneOS27.2.sdk` (`.swiftLanguageMode(.v5)`).
- **Packaging & Deployment:** `xtool` 1.24.0 (`xtool build`, `xtool run`).
- **Orientation:** Portrait-only application mode (`UISupportedInterfaceOrientations = [UIInterfaceOrientationPortrait]`).
- **Display Refresh:** ProMotion 120Hz opt-in via `CADisableMinimumFrameDurationOnPhone = true`.

---

## 4. Functional Specifications

### 4.1 Live Viewfinder & Preview
- Real-time video preview powered by `AVCaptureVideoPreviewLayer`.
- Frame duration on Bayer RAW format: both min and max durations set to `CMTime(value: 1, timescale: 30)`, validated against `videoSupportedFrameRateRanges`, holding a stable 30fps floor in low light.
- Preview view (`CameraPreviewView`) is explicitly sized to the rect computed by `calculatePreviewRect`, backed by `.resizeAspectFill`, with solid black letterboxing/pillarboxing behind it. Strictly no full-screen preview with overlay bars.
- Dual-FPS diagnostics overlay:
  - **Camera FPS:** Counted via lightweight `AVCaptureVideoDataOutput` (`alwaysDiscardsLateVideoFrames = true`, zero pixel processing) on serial queue `com.rawcam.videoDataQueue`.
  - **UI FPS:** Counted via `CADisplayLink` on the main runloop (up to 120fps with ProMotion).
  - Formatted side-by-side (`Cam: 30 fps | UI: 120 fps`) and throttled to ~2 updates per second (0.5s interval).
- Interruption handling: Graceful handling of `AVCaptureSessionWasInterruptedNotification`, `AVCaptureSessionInterruptionEndedNotification`, and `AVCaptureSessionRuntimeErrorNotification`.
- Lifecycle coordination: SwiftUI `@Environment(\.scenePhase)` stops session in background and resumes when active.

### 4.2 Aspect Ratio Framing & Normalized Crop Engine
- Framing for `4:3`, `16:9`, and `1:1` driven by a pure shared function `calculatePreviewRect(containerSize:aspectRatio:)`.
- Viewfinder container positioned between top bar (HUD / debug) and bottom control area (ratio selector), respecting safe areas, with solid black background space.
- Transitions animated via an interruptible spring animation, coordinating `CALayer` layout in `PreviewUIView` to eliminate lag, tearing, or black flashes.
- Normalized sensor crop rect computed via pure function `calculateNormalizedCropRect(aspectRatio:sensorDimensions:)` returning coordinates in unit space (0.0...1.0) for True Bayer RAW capture in Milestone 5.
- Single persistent `CameraPreviewView` instance (zero `if / else` view branching per aspect ratio).

### 4.3 In-App Debug Panel
- Accessible via a button in the UI.
- Displays a scrollable textual readout of Probe A, Probe B, active format details, and fallback decisions.
- Features a "Copy to Clipboard" button (`UIPasteboard.general.string = text`) for direct on-device telemetry export.
- Telemetry is simultaneously logged via `os_log`.

### 4.4 Permission Handling & Fallback UI
- Verify camera authorization (`AVCaptureDevice.authorizationStatus(for: .video)`).
- If denied or restricted: Display a clean, minimalist permission-denied screen with an "Open Settings" button linking directly to `UIApplication.openSettingsURLString`.

### 4.5 Lens & Zoom Management (Milestone 3)
- Rapid switching between physical optical sensors: Ultra-Wide (.5x), Wide (1x), and Sensor Crop (2x), plus Telephoto (e.g. 3x, 5x) labeled by actual optical factor.
- Pure lens model decoupled from AVFoundation (`DeviceKind`, `LensOption`, `LensDescriptor`).
- On-demand per-lens report in debug panel (Bayer RAW capability, active dimensions, max photo dimensions, physical aperture, frame rate).
- Re-run format selection on input swap, locking 30fps and resetting zoom to 1.0.
- Transition masking with snapshot/freeze frame during physical input swaps.

### 4.6 Manual Exposure & Optical Controls (Milestone 4)
- **ISO:** Manual slider bounded by device min/max ISO.
- **Shutter Speed:** Manual slider with photographic step mapping.
- **White Balance:** Kelvin temperature slider (2500K to 8000K).
- **Aperture Readout:** Real-time physical f-number readout (`AVCaptureDevice.lensAperture`), strictly read-only.
- **Throttling:** Slider updates throttle hardware calls (`lockForConfiguration`) to 10–15Hz max.

### 4.7 RAW Capture Pipeline (Milestone 5)
- Sensor capture via `AVCapturePhotoOutput`.
- Strict format filter: 14-bit linear Bayer RAW (`'bgg4'`).
- Direct validation of 48MP (`8064x6048`) Bayer RAW capture.
- Standard Adobe DNG serialization and Photos framework persistence.

### 4.8 Horizon Level & Minimalist UI (Milestone 6)
- CoreMotion accelerometer/gyro horizon indicator isolated from main view body updates.
- High-contrast, distraction-free minimalist viewfinder layout.

### 4.9 Gallery Review & Lightroom Handoff (Milestone 7)
- Recent photo thumbnail, full-screen RAW inspector, and one-tap deep link to Adobe Lightroom Mobile (`lightroom://`).

---

## 5. Non-Functional Requirements & Constraints

- **Observation Framework & MainActor Thread Safety:** Modern `@Observable` state macro. All observable state properties must be mutated strictly on `@MainActor`. Background callbacks hop to `@MainActor` before updating state.
- **Main Thread Hygiene:** Absolute zero calls to `AVCaptureSession` or `AVCaptureDevice` configuration on the `MainActor`.
- **UI Update Throttling:** Debug FPS overlay updates throttled to 2Hz (0.5s) to avoid UI churn.
- **Pure Function Testability:** Key decision logic (format selection, preview rect calculations, normalized crop rects) is implemented as pure functions over value types for offline verification.
- **Minimalist Code Style:** Swift code is kept compact, readable, and free of extraneous boilerplate. Comments are permitted only when explaining non-obvious hardware quirks or rationale.
- **No Dependencies:** Zero external SPM dependencies beyond system frameworks (`AVFoundation`, `SwiftUI`, `UIKit`, `CoreMotion`, `Photos`, `Observation`).

---

## 6. Milestone Roadmap

| Milestone | Scope | Deliverables |
|---|---|---|
| **M1** | Project Skeleton, Dual-FPS Preview, 2-Config RAW Probe & Debug Panel | SwiftPM project, `Info.plist` (portrait lock), permission handling with Settings link, background serial session queue, 30fps Bayer RAW active format, dual Cam/UI FPS diagnostic, in-app debug panel with clipboard copy, 2-config RAW probe with pure Bayer fallback function [COMPLETED] |
| **M2** | Framing, 30fps Low-Light Floor & ProMotion 120Hz | Pure `calculatePreviewRect` and `calculateNormalizedCropRect` functions, explicitly sized `CameraPreviewView` with black background, spring animation, UI aspect ratio selector, 30fps lock (`min`/`max` frame duration = 1/30s validated), ProMotion 120Hz opt-in [COMPLETED] |
| **M3** | Lens Switching, On-Demand Bayer Report & Smoothness | Physical lens switching (.5x, 1x, 2x, 4x Tele), pure `RawCamCore` target, on-demand per-lens report, first-frame reveal, 2x zoom ramp, 30fps lock restoration [IN PROGRESS] |
| **M4** | Manual Exposure Controls | Throttled ISO and shutter speed sliders, honest physical f-number readout, device locking queue |
| **M5** | True Bayer RAW Capture & 48MP Validation | `AVCapturePhotoOutput` Bayer format selection, direct 48MP Bayer RAW capture validation, DNG export, `Photos` library persistence |
| **M6** | Manual White Balance & Focus Controls | White balance Kelvin slider (2500K - 8000K), manual focus distance slider |
| **M7** | Zerocam Minimalist UI & Level | CoreMotion dual-axis level in isolated subview, clean black/white high-contrast layout |
| **M8** | Gallery Review & Lightroom Handoff | Last-capture thumbnail, full-screen RAW preview, Lightroom Mobile deep-link handoff |
