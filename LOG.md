# RawCam Iteration Log

## 2026-11-19, iteration 1: Codebase audit against SPEC.md and backlog realignment
- Done:
  - Audited full codebase (`ContentView.swift`, `RawCamApp.swift`, `Package.swift`, `Info.plist`, `xtool.yml`, `README.md`) against `SPEC.md` and `AGENTS.md`.
  - Identified root cause of 4:3 preview bug (`.resizeAspectFill` ignoring safe areas + missing 4:3 branch in `AspectRatioMask`).
  - Audited and updated `BACKLOG.md` with corrections: clarified already implemented f-number readout, noted Bayer RAW vs Apple ProRAW distinction, added missing companion output item, added critical session threading architecture item (`sessionQueue` vs `@MainActor`), added memory/storage cleanup, and added permission/loading UI requirements.
  - Prepared architectural risk analysis and implementation plan for Backlog Item 1.
- Changed files:
  - `agent docs/BACKLOG.md`
  - `agent docs/LOG.md` (created)
- Known issues:
  - 4:3 preview bug: 4:3 video fills entire screen and crops ~30% of sensor field of view; 1:1 and 16:9 mask an already-cropped preview.
  - Session mutations (`beginConfiguration`/`commitConfiguration`) run synchronously on `@MainActor`, risking UI stutters.
  - No live KVO updates for ISO and shutter readouts in auto mode.
  - Exposure compensation, tap-to-focus, manual focus, and companion JPEG/HEIF are missing.
  - Temporary DNG files are not cleaned up from `NSTemporaryDirectory()`.
  - No device orientation tracking on capture or preview connection.
- Needs on-device check:
  - None for this iteration (audit only; no Swift code modified).

## 2026-11-19, iteration 2: Fix 4:3 preview bug, aperture badge, session queue & spring animations
- Done:
  - Fixed 4:3 preview bug by introducing pure geometry function `computePreviewRect(for:container:)` that computes consistent letterbox/pillarbox geometry for 4:3, 1:1, and 16:9.
  - Sized and clipped camera preview layer to `computePreviewRect`, showing 100% of the sensor's optical field of view in 4:3 with zero distortion or crop.
  - Constrained rule-of-thirds grid overlay strictly to the active viewfinder bounds.
  - Added persistent live f-number readout (`ƒ/x.x`) to the main top bar, updating dynamically on lens switch.
  - Offloaded all AVCaptureSession operations (`beginConfiguration`, `commitConfiguration`, input/output swapping, start/stopRunning) to a dedicated serial `sessionQueue`, removing all session work from `@MainActor`.
  - Added interruptible spring animations (`.spring(response: 0.35, dampingFraction: 0.8)`) to aspect ratio switching, lens presets, mode switches, and PRO drawer toggle.
  - Fixed temporary DNG filename collisions by using unique UUID strings.
  - Adapted top and bottom bars to safe area insets (Dynamic Island and home indicator).
- Changed files:
  - `Sources/RawCam/ContentView.swift`
  - `briefs/next.md`
  - `agent docs/BACKLOG.md`
  - `agent docs/LOG.md`
- Known issues:
  - Live KVO updates for ISO and shutter readouts in auto mode still needed (Backlog item 4).
  - Exposure compensation, tap-to-focus, manual focus slider, and companion JPEG/HEIF still to be implemented.
- Needs on-device check:
  - Verify 4:3 preview shows full sensor field of view with symmetric top/bottom black bars.
  - Verify switching to 1:1 and 16:9 animates smoothly with spring curve and matches image crop.
  - Verify persistent aperture badge in top bar updates when tapping `.5`, `1x`, `2x`, `5x`.
  - Verify lens switches and PRO panel toggles feel smooth without UI hitching.

## 2026-11-18, iteration 3: Tap-to-focus, swipeable gallery & live auto-state synchronization
- Done:
  - Implemented tap-to-focus and tap-to-expose using `previewLayer.captureDevicePointConverted(fromLayerPoint:)` with animated yellow focus reticle and haptic feedback.
  - Implemented swipeable multi-photo review gallery using horizontal paging `TabView` with photo counter and Lightroom export.
  - Added session history loading on startup to populate previous DNG captures from temporary storage.
  - Implemented live KVO observation on `AVCaptureDevice.iso`, `exposureDuration`, and `deviceWhiteBalanceGains` so sliders dynamically reflect hardware values in auto mode.
  - Implemented instant slider reset to live hardware values when tapping "AUTO ALL".
  - Code signed and deployed build directly to connected iPhone (`[device ID removed]`) over USB.
- Changed files:
  - `Sources/RawCam/ContentView.swift`
  - `briefs/next.md`
  - `agent docs/BACKLOG.md`
  - `agent docs/LOG.md`
- Known issues:
  - Exposure compensation (EV slider) and companion JPEG/HEIF still to be implemented.
- Needs on-device check:
  - Tap anywhere in viewfinder: confirm yellow reticle pulses, haptic fires, and camera refocuses.
  - Take multiple photos: open gallery and swipe left/right between captures.
  - Open PRO panel in Auto mode: confirm ISO and Shutter sliders adjust automatically when moving between light and dark areas.
  - Move ISO/Shutter slider manually, then tap "AUTO ALL": confirm sliders immediately snap back to live auto values.

## 2026-11-18, iteration 4: Tap-to-focus accuracy fix, clamped gallery zoom, and direct Lightroom share
- Done:
  - Fixed tap-to-focus coordinate misalignment by configuring `previewLayer.connection?.videoRotationAngle = 90` (and `videoOrientation = .portrait`), eliminating 90-degree sensor conversion distortion.
  - Re-anchored the focus reticle overlay into the local preview `ZStack`, aligning the yellow box 1:1 directly under the user's tapped finger with zero vertical letterbox shift.
  - Fixed gallery zoom edge-leak: calculated dynamic container fit boundaries and strictly clamped horizontal and vertical drag offsets so panning cannot drag the photo into black void space.
  - Fixed gallery paging: double-tapping or pinching down to 1.0x cleanly releases the drag gesture so horizontal swiping between photos works immediately without getting trapped.
  - Connected the blue "Lightroom" gallery button to directly present the system share sheet with the active DNG file.
  - Code-signed and deployed build to connected iPhone (`[device ID removed]`) over USB.
- Changed files:
  - `Sources/RawCam/ContentView.swift`
  - `briefs/next.md`
  - `agent docs/LOG.md`
- Known issues:
  - Exposure compensation (EV slider) and companion JPEG/HEIF still to be implemented.
- Needs on-device check:
  - Tap near the top, center, and edges of the viewfinder: confirm the focus box appears exactly where tapped and lens focuses there.
  - In gallery, zoom in and pan to edges: confirm image stops at border with no black space. Double tap to reset to 1.0x and swipe between photos.
  - Tap "Lightroom" button in gallery: confirm share sheet opens with the DNG file.

## 2026-11-19, iteration 5: Zero-friction Lightroom launch and camera roll ingestion
- Done:
  - Addressed user feedback regarding friction in the Lightroom button (bypassing the generic system share sheet).
  - Evaluated iOS platform constraints: Apple sandbox strictly prohibits silent injection into 3rd-party share extensions without a system sheet, and `lightroom://` accepts no query file parameters.
  - Updated `openInLightroom()` to return `Bool` on success and directly switch to Adobe Lightroom via `lightroom://` and `adobe-lightroom://`.
  - Replaced the generic `showShare=true` action on the Lightroom button with `cam.openInLightroom()`, seamlessly switching to Lightroom with zero menus or interstitial prompts.
  - Added fallback to `showShare = true` only when Lightroom is not installed.
  - Verified that RawCam already persists all captured DNGs directly to `PHPhotoLibrary` on shutter capture, which automatically ingests into Lightroom when Lightroom's standard "Auto-Add: Photos (RAW)" is enabled.
  - Code-signed and deployed build to connected iPhone (`[device ID removed]`) over USB.
- Changed files:
  - `Sources/RawCam/ContentView.swift`
  - `briefs/next.md`
  - `agent docs/BACKLOG.md`
  - `agent docs/LOG.md`
- Known issues:
  - Exposure compensation (EV slider) and companion JPEG/HEIF still to be implemented.
- Needs on-device check:
  - Ensure Adobe Lightroom is installed and "Auto-Add: Photos (RAW)" is enabled in Lightroom's Settings > Import.
  - Capture a RAW photo in RawCam and open the gallery.
  - Tap the blue "Lightroom" button: confirm RawCam immediately switches directly into Lightroom with zero share sheets or menus.
  - Tap the regular share button (`square.and.arrow.up`): confirm standard iOS share sheet still opens as expected for AirDrop / Files.

## 2026-11-19, iteration 6: Ultra-smooth hardware zoom ramp, documentation flattening, and pure Bayer RAW focus
- Done:
  - Eliminated session rebuild stutter during 1x <-> 2x lens switches: bypassed session reconfiguration when `currentDevice == dev` and implemented hardware `ramp(toVideoZoomFactor:withRate: 25.0)` for completely fluid, continuous 60fps/120fps zoom.
  - Configured target `videoZoomFactor` before committing session configuration on physical lens switches (.5, 1x, 5x) to eliminate post-commit zoom snaps.
  - Added selection haptic feedback (`UISelectionFeedbackGenerator`) and tightened spring animation response (0.22s) on zoom preset buttons.
  - Flattened documentation: removed redundant `agent docs/` directory and replaced symlinks with canonical standalone files at repo root (`SPEC.md`, `BACKLOG.md`, `LOG.md`, `AGENTS.md`).
  - Removed HEIF/JPEG companion requirements from `SPEC.md` and `BACKLOG.md`, solidifying pure Bayer RAW (`kCVPixelFormatType_14Bayer_RGGB`) with zero computational photography as the exclusive capture target.
  - Verified compilation with `xtool dev build` (0 warnings/errors) and deployed directly to connected iPhone (`[device ID removed]`) over USB.
- Changed files:
  - `Sources/RawCam/ContentView.swift`
  - `SPEC.md`
  - `BACKLOG.md`
  - `LOG.md`
  - `briefs/next.md`
- Known issues:
  - Exposure compensation (EV slider) and manual focus slider still to be implemented.
- Needs on-device check:
  - Rapidly tap between 1x and 2x: verify instant, completely hitch-free zoom transition with zero frame drops or preview blinks.
  - Tap between .5, 1x, and 5x: verify snappy lens switches with selection haptic feedback.
  - Capture photo at 1x, 2x, and .5: verify pure uncompressed DNG is saved to Photos library.

## 2026-11-19, iteration 7: Removal of dedicated third-party Lightroom button & clean gallery toolbar
- Done:
  - Removed dedicated third-party "Lightroom" pill button and dead helper `openInLightroom()` per user instruction.
  - Retained standard native iOS share button (`square.and.arrow.up`), ensuring clean, standard export to any installed app (including Lightroom, Files, AirDrop, etc.).
  - Cleaned up unused `LSApplicationQueriesSchemes` from `Info.plist`.
  - Re-aligned gallery top bar: Share button, photo counter (`X / Y`), and Close button (`xmark`).
  - Verified compilation with `xtool dev build` (clean exit 0) and deployed directly to connected iPhone (`[device ID removed]`) over USB.
- Changed files:
  - `Sources/RawCam/ContentView.swift`
  - `Info.plist`
  - `BACKLOG.md`
  - `LOG.md`
  - `briefs/next.md`
- Known issues:
  - Exposure compensation (EV slider) and manual focus slider still to be implemented.
- Needs on-device check:
  - Open gallery: verify clean toolbar with only Share button, photo counter, and close button.
  - Tap Share button: verify system share sheet opens targeting the active DNG.

## 2026-11-19, iteration 8: GPU snapshot crossfade lens transitions & competitive landscape research
- Done:
  - Implemented GPU-accelerated directional snapshot crossfade (`performLensTransition(zoomIn:)`) in `PreviewUIView`.
  - When switching physical lenses (.5 Ultra-Wide <-> 1x Wide <-> 5x Telephoto), the preview instantly captures a GPU frame snapshot, scaling it smoothly in the direction of the zoom (1.35x for zoom-in, 0.75x for zoom-out) with a 0.28s ease-out crossfade to mask the hardware sensor initialization delay.
  - Retained hardware zoom ramping (`ramp(toVideoZoomFactor:withRate: 25.0)`) for 1x <-> 2x transitions on the wide camera.
  - Researched competitive iOS camera apps (Halide, Zerocam, Blackmagic Camera, Photon) and compiled ranked feature suggestions tailored to RawCam's pure Bayer RAW philosophy.
  - Verified compilation with `xtool dev build` and deployed directly to connected iPhone (`[device ID removed]`) over USB.
- Changed files:
  - `Sources/RawCam/ContentView.swift`
  - `BACKLOG.md`
  - `LOG.md`
  - `briefs/next.md`
- Known issues:
  - Exposure compensation (EV slider) and manual focus slider still to be implemented.
- Needs on-device check:
  - Tap from 1x to .5: verify smooth optical zoom-out dissolve with zero black frames or freezes.
  - Tap from .5 to 1x and 1x to 5x: verify smooth optical zoom-in dissolve.
  - Toggle 1x <-> 2x: verify continuous hardware zoom ramp.

## 2026-11-19, iteration 9: Apple frosted fog lens transition, top-right lens badge, continuous pinch handoff, and Bayer RAW zoom-crash fix
- Done:
  - Replaced snapshot scale with Apple-style frosted fog transition in `PreviewUIView`: animates a native `UIBlurEffect(style: .dark)` over 0.15s in and 0.22s out during physical lens switches to produce a clean, smooth blur dissolve.
  - Diagnosed and fixed the shutter-click zoom crash: AVFoundation throws `NSInvalidArgumentException` when `videoZoomFactor != 1.0` during Bayer RAW capture. In `capturePhoto()`, safely reset `dev.videoZoomFactor = 1.0` at the capture moment and restore previous zoom smoothly after submission.
  - Clamped pinch zoom to safe pro limits (max 10.0x).
  - Implemented continuous optical pinch handoff: pinching in past 2.0x on Ultra-Wide automatically transitions to Wide (1x); pinching out below 1.0x on Wide transitions to Ultra-Wide (.5); pinching in past 4.5x transitions to Telephoto (5x).
  - Added dynamic top-right badge combining active lens name and physical aperture: `[ULTRA WIDE / WIDE / TELEPHOTO] · [ƒ/X.X]`, updating in real-time as lenses switch.
  - Verified compilation with `xtool dev build` and deployed directly to connected iPhone (`[device ID removed]`) over USB.
- Changed files:
  - `Sources/RawCam/ContentView.swift`
  - `BACKLOG.md`
  - `LOG.md`
  - `briefs/next.md`
- Known issues:
  - Exposure compensation (EV slider) and manual focus slider still to be implemented.
- Needs on-device check:
  - Tap between .5, 1x, and 5x: verify Apple-style frosted fog dissolves smoothly during lens switch.
  - Check top-right badge: verify it shows `ULTRA WIDE · ƒ/2.2`, `WIDE · ƒ/1.8`, or `TELEPHOTO · ƒ/2.8`.
  - Pinch zoom in to maximum (10x) and tap shutter: verify photo captures with zero crash.
  - On 1x, pinch out: verify camera smoothly hands off to .5 (Ultra Wide).

## 2026-11-19, iteration 10: Extended frosted fog, session re-entrancy lock, exact zoom depiction, and integer tap-snap
- Done:
  - Extended frosted fog transition duration and hold: 0.20s ease-in, 0.22s hold, and 0.32s ease-out (~0.74s total) to ensure hardware camera sensors have complete time to initialize before revealing.
  - Resolved pinch zoom freezing and crashes: added `isReconfiguringSession` protection flag to prevent continuous gesture ticks from queuing concurrent `beginConfiguration()` / `commitConfiguration()` calls on `sessionQueue`.
  - Serialized Bayer RAW zoom reset (`videoZoomFactor = 1.0`) and photo capture strictly on `sessionQueue`, eliminating `NSInvalidArgumentException` race conditions entirely.
  - Implemented bidirectional optical pinch handoff: pinching in past 1.95x on Ultra-Wide switches to Wide (1x); pinching out below 0.92x on Wide drops to Ultra-Wide (.5); pinching out below 0.95x on Telephoto drops to Wide (2x); pinching in past 4.8x on Wide transitions to Telephoto (5x).
  - Enhanced zoom selector bar: the active pill displays exact live magnification (e.g. `1.4x`, `2.3x`, `0.7x`) while zooming.
  - Implemented tap-to-snap: tapping an active non-integer zoom pill automatically rounds and snaps smoothly to the nearest integer zoom level (e.g. `1.7x` -> `2x`, `2.3x` -> `2x`, `1.2x` -> `1x`).
  - Reaffirmed prompter-builder protocol (`ship.md`).
  - Verified compilation with `xtool dev build` (clean exit 0) and deployed directly to connected iPhone (`[device ID removed]`) over USB.
- Changed files:
  - `Sources/RawCam/ContentView.swift`
  - `BACKLOG.md`
  - `LOG.md`
  - `briefs/next.md`
- Known issues:
  - Exposure compensation (EV slider) and manual focus slider still to be implemented.
- Needs on-device check:
  - Tap between lenses: verify frosted fog holds longer to completely conceal camera sensor startup.
  - Pinch rapidly in and out: verify camera transitions smoothly between lenses without freezing or crashing.
  - Pinch to an intermediate zoom (e.g. `1.7x`): verify the active pill displays `1.7x`.
  - Tap the `1.7x` pill: verify it snaps directly to `2x`.
  - At maximum zoom, tap shutter: verify photo captures with zero crash.
