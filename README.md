# RawCam

A pro-grade, minimalist iOS camera app built from scratch on Linux Mint without macOS or Xcode. RawCam captures **true uncompressed Bayer RAW (DNG)** directly from the sensor with zero Apple computational photography, tone mapping, or Smart HDR processing.

---

## 1. Project Overview & Philosophy

- **True Bayer RAW:** Utilizes `AVCapturePhotoOutput` with `rawPhotoPixelFormatType` set to 14-bit linear Bayer RAW (`kCVPixelFormatType_14Bayer_RGGB`), exported directly as standard Adobe DNG. No Apple ProRAW processing, no dynamic range compression, and no synthetic sharpening.
- **Zerocam-Inspired Minimalist Interface:** Clean, high-contrast, distraction-free viewfinder with essential exposure controls.
- **Pure Linux Development:** Engineered and deployed entirely on Linux Mint 22.3 (Ubuntu 24.04 noble base) targeting an iPhone 16 (iOS 27.2) via USB-C using open-source toolchains (`swiftly`, `xtool`, `usbmuxd`).
- **Code Style Constraints:**
  - Compact Swift formatting with minimal whitespace.
  - **Strictly zero comments** in all Swift source code.

---

## 2. Hardware & Toolchain Environment

- **Host OS:** Linux Mint 22.3 / Ubuntu 24.04 LTS (x86_64)
- **Target Device:** iPhone 16 (`iPhone18,1`), iOS 27.2
- **Device UDID:** `[device ID removed]`
- **Apple ID / Team:** `[Apple Account email removed]` (Free Developer Account, Team ID: `[team ID removed]`)
- **Swift Toolchain:** Swift 6.4.2 (`swiftly` managed at `~/.local/share/swiftly/bin/swift`)
- **Build / Packaging Tool:** `xtool` 1.24.0 (`/usr/local/bin/xtool`)
- **Darwin SDK:** `iPhoneOS27.2.sdk` installed at `~/.swiftpm/swift-sdks/darwin.artifactbundle` (extracted from `Xcode_27.2.xip`)
- **USB Stack:** `usbmuxd` 1.1.1 + `libimobiledevice-utils` 1.3.0

---

## 3. Directory & File Structure

```
LKCAM/
├── README.md
└── RawCam/
    ├── README.md
    ├── Package.swift
    ├── xtool.yml
    ├── Info.plist
    └── Sources/
        └── RawCam/
            ├── RawCamApp.swift
            └── ContentView.swift
```

- [Package.swift](file://~/code/LKCAM/RawCam/Package.swift): SwiftPM manifest configured for iOS 17+ and Swift 5 language mode (`.swiftLanguageMode(.v5)`).
- [xtool.yml](file://~/code/LKCAM/RawCam/xtool.yml): Bundler configuration (`bundleID: com.lakshin05.RawCam`, `infoPath: Info.plist`).
- [Info.plist](file://~/code/LKCAM/RawCam/Info.plist): Camera and Photo Library permissions, plus URL schemes for Adobe Lightroom (`lightroom`, `adobe-lightroom`).
- [RawCamApp.swift](file://~/code/LKCAM/RawCam/Sources/RawCam/RawCamApp.swift): `@main` SwiftUI application entry point.
- [ContentView.swift](file://~/code/LKCAM/RawCam/Sources/RawCam/ContentView.swift): Complete camera engine, AVFoundation pipeline, manual exposure controls, gyroscope level, and in-app RAW gallery.

---

## 4. Current Feature Set

1. **Bayer RAW Capture:** Direct DNG file creation via `PHAssetCreationRequest.forAsset().addResource(with: .photo, data: dngData, options: nil)`.
2. **Multi-Lens Switching:** Fast switching between `.5` (Ultra-Wide), `1x` (Wide), `2x` (48MP Sensor Crop), and `5x` (Telephoto).
3. **Pinch-to-Zoom:** Smooth hardware zoom via `UIPinchGestureRecognizer` clamped between `minAvailableVideoZoomFactor` and `maxAvailableVideoZoomFactor`.
4. **Dual-Orientation Horizon Level:** CoreMotion-driven accelerometer/gyro level indicating tilt degrees in both portrait and landscape orientations.
5. **Aspect Ratio Masking:** Switchable framing for `4:3`, `1:1`, and `16:9`.
6. **Manual Exposure Controls:**
   - **ISO:** 50 to 3200
   - **Shutter Speed:** 1/10000s to 0.5s
   - **White Balance:** Kelvin temperature slider (2500K to 8000K)
   - **Aperture Display:** Real-time physical f-number readout (`ƒ/1.8`, `ƒ/2.2`, `ƒ/2.8`).
7. **In-App Review Gallery:**
   - Review captured RAW frames without leaving the camera app.
   - High-resolution interactive zoom and pan.
   - One-tap direct launch into **Adobe Lightroom Mobile** (`lightroom://`).

---

## 5. Critical Technical Lessons & Gotchas

### Linux Kernel USB Conflict (`apple_mfi_fastcharge`)
- **Symptom:** `idevice_id -l` fails with `error -71` (`EPROTO`) or `LIBUSB_ERROR_OTHER`.
- **Cause:** The Linux kernel module `apple_mfi_fastcharge` attempts to negotiate fast charging configurations at the same time `usbmuxd` requests the communication interface.
- **Fix:** Unload and blacklist the kernel module:
  ```bash
  sudo modprobe -r apple_mfi_fastcharge
  echo "blacklist apple_mfi_fastcharge" | sudo tee /etc/modprobe.d/blacklist-apple-mfi.conf
  ```

### AVFoundation Simultaneous RAW + Video Deadlock
- **Symptom:** Attaching `AVCaptureMovieFileOutput` and `AVCapturePhotoOutput` (configured for Bayer RAW) simultaneously to the same `AVCaptureSession` freezes iOS `mediaserverd` and bricks camera subsystem until device reboot.
- **Rule:** Never keep both outputs active simultaneously. Dynamically remove/add outputs when transitioning between photo and video modes.

### Physical vs. Simulated Aperture
- iPhone lenses have fixed physical irises. `AVCaptureDevice.lensAperture` is strictly read-only.
- Software portrait blur (disparity depth data) is mutually exclusive with raw Bayer capture in AVFoundation.
- The honest approach implemented is a dynamic, accurate read-only f-number readout per lens.

### SwiftUI 120Hz View Stutter
- Pushing high-frequency CoreMotion sensor updates (30Hz) directly into top-level `@MainActor` `@Published` properties causes SwiftUI to re-evaluate the full view hierarchy 30 times per second.
- Sensor rendering must be isolated to dedicated subviews, and camera configuration locks (`lockForConfiguration()`) must execute on background queues.

---

## 6. Build, Sign & Deployment Commands

Run all commands from within `~/code/LKCAM/RawCam`:

```bash
cd ~/code/LKCAM/RawCam

# 1. Verify iPhone connection over USB
idevice_id -l

# 2. Compile and link for iOS
xtool dev build

# 3. Build, code-sign with free Apple ID, and deploy to connected iPhone
xtool dev run --usb
```

### Remote Device Diagnostics
```bash
# View live device system logs
idevicesyslog

# Restart device remotely over USB if mediaserverd ever hangs
idevicediagnostics restart

# Uninstall application
ideviceinstaller -U XTL-[team ID removed].com.lakshin05.RawCam
```

---

## 7. Next Feature Iteration Roadmap

1. **Unified Viewfinder Geometry:** Replace ad-hoc aspect ratio overlays with a single pure function `previewRect(for ratio: String, container: CGSize) -> CGRect` so that `4:3`, `1:1`, and `16:9` share identical letterbox/pillarbox math and match the sensor capture crop precisely.
2. **Tap-to-Focus & Exposure Bias:**
   - Tap gesture converting view coordinates to normalized device coordinates (`device.focusPointOfInterest`, `device.exposurePointOfInterest`).
   - Animated yellow focus reticle with spring scale-down and automatic 1.5s fade out.
   - Vertical drag gesture on the reticle to adjust `device.exposureTargetBias`.
3. **Animation & Haptic Polish:**
   - Interruptible spring animations (`.spring(response: 0.35, dampingFraction: 0.8)`) for ratio changes, lens switches, and drawer toggles.
   - Native haptics using `UIImpactFeedbackGenerator(style: .rigid)` on shutter release and `UISelectionFeedbackGenerator()` on slider detents.
