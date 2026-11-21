# RawCam v2 Specification

## 1. Product Overview

RawCam v2 is a personal-use iOS camera application engineered for mobile photographers who demand unprocessed sensor data and uncompromised manual control. Rebuilt from scratch on branch `v2`, RawCam prioritizes absolute imaging truth and rock-solid 60fps responsiveness over computational effects.

---

## 2. Core Priorities

In order of non-negotiable priority:

1. **True Bayer RAW capture, no Apple processing:**
   Capture 14-bit linear Bayer RAW (`kCVPixelFormatType_14Bayer_...`) directly from the sensor and write standard Adobe DNG assets to the Photo Library. Under no circumstances should Apple ProRAW, Smart HDR, Deep Fusion, semantic rendering, or tone mapping be enabled.
   - *Format Fallback Invariant:* If selecting a high-framerate format eliminates true Bayer RAW support, the engine must fall back to the Bayer-RAW-capable format. Bayer RAW takes absolute precedence over 60fps.
2. **Smoothness (60fps guaranteed in good light):**
   The camera viewfinder and user interface must never hitch, lag, or stutter. Live preview targets 60fps in daylight/good light with a dynamic low-light floor of 30fps to maintain sensor SNR. All camera subsystem work runs off the main thread on dedicated serial queues. High-frequency sensor updates and UI controls are decoupled and throttled.
3. **Correct, honest manual controls:**
   Hardware capabilities must be honestly represented. iPhone lenses have fixed physical apertures; apertures are displayed as real-time read-only values (`ƒ/1.8`, `ƒ/2.2`, etc.) with zero simulated depth blur. Exposure sliders are clamped to actual device hardware limits.

---

## 3. Hardware & Toolchain Environment

- **Target Device:** iPhone 16 (`iPhone18,1`) and compatible iOS 17+ devices.
- **Host Development OS:** Linux Mint 22.3 / Ubuntu 24.04 LTS (x86_64).
- **Toolchain:** `swiftly` (Swift 6.4.2), Darwin SDK `iPhoneOS27.2.sdk` (`.swiftLanguageMode(.v5)`).
- **Packaging & Deployment:** `xtool` 1.24.0 (`xtool build`, `xtool run`).
- **Orientation:** Portrait-only application mode (`UISupportedInterfaceOrientations = [UIInterfaceOrientationPortrait]`).
- **CI / Secondary Verification:** GitHub Actions workflow (when active).

---

## 4. Functional Specifications

### 4.1 Live Viewfinder & Preview
- Real-time video preview powered by `AVCaptureVideoPreviewLayer`.
- Frame duration range: `minFrameDuration = 1/60s` (60fps cap in daylight) and `maxFrameDuration = 1/30s` (allowing up to 1/30s sensor exposure in dim light for superior SNR).
- Dual-FPS diagnostics overlay:
  - **Camera FPS:** Counted via lightweight `AVCaptureVideoDataOutput` (`alwaysDiscardsLateVideoFrames = true`, zero pixel processing) on serial queue `com.rawcam.videoDataQueue`.
  - **UI FPS:** Counted via `CADisplayLink` on the main runloop.
  - Formatted side-by-side (`Cam: 60 fps | UI: 60 fps`) and throttled to ~2 updates per second (0.5s interval) to eliminate view churn.
- Interruption handling: Graceful handling of `AVCaptureSessionWasInterruptedNotification`, `AVCaptureSessionInterruptionEndedNotification`, and `AVCaptureSessionRuntimeErrorNotification`.
- Lifecycle coordination: SwiftUI `@Environment(\.scenePhase)` stops session in background and resumes when active.
- Unified aspect ratio framing driven by `calculatePreviewRect`:
  - `4:3`: Native full sensor frame.
  - `1:1`: Square format center mask.
  - `16:9`: Widescreen cinematic crop.

### 4.2 In-App Debug Panel
- Accessible via a button/toggle in the UI.
- Displays a scrollable textual readout of:
  - Probe A results (under `sessionPreset = .photo`)
  - Probe B results (under candidate 60fps format)
  - Chosen active format details and `supportedMaxPhotoDimensions`
  - Any format fallback decision
- Includes a "Copy to Clipboard" button (`UIPasteboard.general.string = text`) so on-device testers can directly copy telemetry without relying on a host tethered terminal.
- Telemetry is simultaneously logged via `os_log`.

### 4.3 Permission Handling & Fallback UI
- Verify camera authorization (`AVCaptureDevice.authorizationStatus(for: .video)`).
- If denied or restricted: Display a clean, minimalist permission-denied screen with an "Open Settings" button linking directly to `UIApplication.openSettingsURLString`.

### 4.4 Lens & Zoom Management
- Rapid switching between physical optical sensors:
  - Ultra-Wide (`0.5x` / 13mm equivalent)
  - Wide (`1x` / 24mm equivalent - 48MP Bayer sensor)
  - 2x Sensor Crop (`2x` / 48mm equivalent)
  - Telephoto (if physically present on hardware)
- Continuous pinch-to-zoom safely clamped to hardware limits (`minAvailableVideoZoomFactor` ... `maxAvailableVideoZoomFactor`).

### 4.5 Manual Exposure & Optical Controls
- **ISO:** Manual slider bounded by device min/max ISO (typically 50 to 3200+).
- **Shutter Speed:** Manual slider with logarithmic or photographic step mapping (e.g. 1/10000s to 0.5s).
- **White Balance:** Kelvin temperature slider (2500K to 8000K) mapped to device temperature/tint gains.
- **Aperture Readout:** Real-time physical f-number readout (`AVCaptureDevice.lensAperture`), strictly read-only.
- **Throttling:** Slider updates throttle hardware calls (`lockForConfiguration`) to 10–15Hz max to eliminate bus congestion.

### 4.6 RAW Capture Pipeline, Two-Configuration Probe & Pure Fallback Engine
- Two-configuration capability probe executed in strict sequence before attaching video data outputs:
  - **Probe A:** Run under `sessionPreset = .photo`.
  - **Probe B:** Run under candidate 60fps format.
- Queries `availableRawPhotoPixelFormatTypes`, `isBayerRAWPixelFormat`, and modern `supportedMaxPhotoDimensions` (`CMVideoDimensions`).
- Format selection implemented as a pure function over value types (`FormatDescriptor`), completely unit-testable offline.
- Fallback guard: If candidate 60fps format eliminates Bayer RAW support, revert to Bayer-RAW-capable format and log the decision.
- Direct DNG serialization using standard AVFoundation photo delegate (Milestone 4).
- Asset persistence to iOS Photo Library via `PHAssetCreationRequest`.

### 4.7 Horizon Level Indicator
- Dual-orientation horizon indicator driven by CoreMotion (pitch and roll).
- Sensor update cycle strictly decoupled from SwiftUI root view body to prevent frame dropping.

### 4.8 In-App Review & Workflow Handoff
- Quick review thumbnail displaying the most recently captured Bayer RAW image.
- Tap to open high-resolution review sheet with interactive pan/zoom.
- One-tap handoff opening the captured image directly into **Adobe Lightroom Mobile** via custom URL scheme (`lightroom://`).

---

## 5. Non-Functional Requirements & Constraints

- **Observation Framework & MainActor Thread Safety:** Modern `@Observable` state macro. All observable state properties must be mutated strictly on `@MainActor`. Background callbacks hop to `@MainActor` before updating state.
- **Main Thread Hygiene:** Absolute zero calls to `AVCaptureSession` or `AVCaptureDevice` configuration on the `MainActor`.
- **UI Update Throttling:** Debug FPS overlay updates throttled to 2Hz (0.5s) to avoid UI churn.
- **Pure Function Testability:** Key decision logic (format selection, preview rect calculations) is implemented as pure functions over value types for offline verification.
- **Minimalist Code Style:** Swift code is kept compact, readable, and free of extraneous boilerplate. Comments are permitted only when explaining non-obvious hardware quirks or rationale.
- **No Dependencies:** Zero external SPM dependencies beyond system frameworks (`AVFoundation`, `SwiftUI`, `UIKit`, `CoreMotion`, `Photos`, `Observation`).

---

## 6. Milestone Roadmap

| Milestone | Scope | Deliverables |
|---|---|---|
| **M1** | Project Skeleton, Dual-FPS Preview, 2-Config RAW Probe & Debug Panel | SwiftPM project, `Info.plist` (portrait lock), permission handling with Settings link, background serial session queue, 60fps-capable frame rate range (1/60s min, 1/30s max), dual Cam/UI FPS diagnostic throttled to 2Hz, in-app debug panel with clipboard copy, 2-config RAW probe with pure Bayer fallback function, interruption & scenePhase lifecycle |
| **M2** | Framing & Lens Management | Shared `calculatePreviewRect` function, 4:3 / 1:1 / 16:9 overlays, optical lens switching (0.5x, 1x, 2x) |
| **M3** | Manual Exposure Controls | Throttled ISO and shutter speed sliders, honest physical f-number readout, device locking queue |
| **M4** | True Bayer RAW Capture | `AVCapturePhotoOutput` Bayer format selection, DNG export, `Photos` library persistence |
| **M5** | Zerocam Minimalist UI & Level | CoreMotion dual-axis level in isolated subview, clean black/white high-contrast layout |
| **M6** | Gallery Review & Lightroom Handoff | Last-capture thumbnail, full-screen RAW preview, Lightroom Mobile deep-link handoff |
