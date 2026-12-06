# RawCam v1 Spec

v1 is done when every box below is checked and two consecutive on-device test rounds find no new bugs.

## Capture
- [x] Captures uncompressed Bayer RAW (DNG) directly from sensor (zero Apple computational photography or tone mapping)
- [x] No Apple post-processing applied to the RAW output (isAppleProRAWEnabled = false, verified photo settings)
- [x] Saves to Photos library without altering the DNG
- [x] Exclusively pure Bayer RAW (JPEG/HEIF companions excluded by design)
- [x] Lens switching (ultra-wide, wide, telephoto where available) with smooth hardware ramping
- [ ] Capture works reliably across rapid taps, backgrounding and orientation changes

## Manual controls
- [ ] ISO slider
- [ ] Shutter speed slider
- [ ] Exposure compensation
- [ ] Focus control (tap to focus plus manual focus slider)
- [ ] White balance control
- [ ] Aperture: honest implementation (read-only f-number per lens, plus simulated depth-of-field control only if the device supports depth data)
- [ ] Auto/manual toggle per control, with live readout of real device values

## Preview and framing
- [ ] Aspect ratios 4:3, 16:9 and 1:1 all render with consistent black bars
- [ ] Preview rect, bars, safe areas and capture crop come from one shared calculation
- [ ] Grid overlay options
- [ ] Histogram and/or focus peaking
- [ ] Correct layout on all supported iPhone sizes

## UX and polish
- [ ] Spring animations on aspect-ratio change, lens switch, panel open/close
- [ ] Animations are interruptible and hold 60fps (120fps on ProMotion)
- [ ] Haptics on shutter, mode change and slider detents
- [ ] Gesture controls: tap to focus, drag for exposure bias
- [ ] Clear empty, loading and permission-denied states
- [ ] Consistent visual design, readable in bright sun and in the dark

## Performance and stability
- [ ] No main-thread blocking from capture or session work
- [ ] Cold start to live preview in under 2 seconds on target device
- [ ] No crashes across a 30-minute shooting session
- [ ] Memory stays stable across repeated captures

## Build and delivery
- [ ] CI builds green on every push
- [ ] Repeatable sideload flow documented in the repo
- [ ] README with setup and known limitations