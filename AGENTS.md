# RawCam v2: Shared Rules (all agents)

RawCam is a personal-use iOS camera app. v2 is a rebuild from zero. Priorities, in order:
1. True Bayer RAW capture, no Apple processing
2. Smoothness: preview and UI never stutter
3. Correct, honest manual controls

## Stack
Swift, SwiftUI, AVFoundation. No Mac: builds are verified by GitHub Actions and sideloaded. Developer tests on device.

## Agent roles
Four strictly separate agents, each in its own chat. Your role file is in `.agents/roles/`. Do only your role's job. Never do another role's job, even if asked casually.
- prompter: writes briefs, no code
- builder: writes code, never reviews or tests its own work
- reviewer: reads code, never edits source
- tester: writes tests and device checklists, never edits app source

## Handoff by files only
Agents never assume what another agent said. Communicate only through:
- `briefs/NNN.md` (prompter -> builder)
- `reviews/NNN.md` (reviewer -> builder, verdict PASS or FAIL)
- `tests/NNN.md` (tester -> developer, plus test code under `RawCamTests/`)
- `LOG.md`, `BACKLOG.md`, `SPEC.md`, `ARCHITECTURE.md`

## Hard rules
- True Bayer RAW means a pixel format where `AVCapturePhotoOutput.isBayerRAWPixelFormat` is true. Apple ProRAW is not true Bayer and must not be used as the RAW path. Verify supported formats at runtime and log them.
- Never fake a hardware capability. iPhone apertures are fixed. Show f-number read-only, label anything simulated.
- Capture session work runs off the main thread on one serial queue (or actor). No camera calls on the main thread.
- The preview is an AVCaptureVideoPreviewLayer in a UIViewRepresentable. SwiftUI state changes must never re-create or re-layout it unnecessarily.
- Device configuration (lockForConfiguration) is batched and throttled for sliders. Never call it per frame.
- One shared function computes the preview rect for every aspect ratio.
- No new dependencies without asking.
- One brief per iteration. No drive-by refactors.
- Keep code compact, comments only where the reason is non-obvious.

## Definition of done for any change
Builds green in CI, reviewer PASS, tester checklist exists, LOG.md updated.

## Note 
legacy/ is reference only . Never edit or build it
