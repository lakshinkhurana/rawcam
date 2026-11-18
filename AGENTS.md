# RawCam: Builder Rules

RawCam is a personal-use iOS camera app that captures RAW with no Apple post-processing. It is in testing, and the goal is a polished v1.

## Stack
- Swift, SwiftUI for UI, AVFoundation for capture
- Capture session work runs on a dedicated serial queue, never the main thread
- Developer has no Mac. Builds are verified by GitHub Actions (macOS runner) and installed by sideloading

## Files you must use
- `SPEC.md`: the v1 definition of done. Do not edit unless told to.
- `BACKLOG.md`: ranked work items with acceptance criteria
- `LOG.md`: iteration history

## Iteration protocol
1. Read `SPEC.md`, `BACKLOG.md`, `LOG.md` before doing anything.
2. Work on exactly one backlog item (or the prompt's stated task). No drive-by refactors.
3. Before coding, state a short plan: files touched, approach, risks.
4. Implement in small commits with clear messages.
5. Before finishing, append an entry to `LOG.md` (format below) and update item status in `BACKLOG.md`.
6. Push. Wait for CI. If CI fails, fix it before anything else.
7. End with a short on-device test checklist for the developer.

## Hard rules
- Never fake a hardware capability. If the device cannot do something (for example a physical aperture change on iPhone), say so and propose an honest alternative.
- Never introduce Apple post-processing paths for RAW capture. No Smart HDR, Deep Fusion, noise reduction or auto-enhancement on the RAW output. Verify the photo settings you set.
- Never block the main thread with capture or session work.
- Do not add dependencies without asking.
- Do not remove or weaken existing working behavior to make a new feature easier.
- If a requirement is ambiguous or conflicts with `SPEC.md`, ask before building.

## UI and UX standards
- Spring animations for state changes. Animations must be interruptible.
- Target 60fps minimum, 120fps on ProMotion devices
- One shared function computes the preview rect for each aspect ratio. The preview, black bars, safe areas and capture crop all derive from it.
- Haptics on shutter, mode changes and slider detents
- Every control shows its current value and reflects the real device state
- Respect safe areas on all iPhone sizes

## Code style
- Keep code compact with minimal whitespace
- Comments only where the reason is non-obvious
- Small focused types and functions. Capture logic, UI and state stay separated.

## LOG.md entry format
```
## YYYY-MM-DD, iteration N: <title>
- Done: ...
- Changed files: ...
- Known issues: ...
- Needs on-device check: ...
```

## Reporting
Be brief. Say what changed, what to test and what is still broken. Do not oversell.