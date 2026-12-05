brief: 012
stage: awaiting device results
review_round: 2
last_commit: ada189b
notes: The original device files confirmed a mismatch between a Quad Bayer-style 2x RAW mosaic and its regular Bayer tag. RawCam now keeps the Wide camera at 1x and crops the preview and saved DNG at logical 2x. Independent review passed; local iOS debug and release built without compiler warnings (15.35 s and 24.80 s), and the Swift suite passed 74/74 with warnings treated as errors. This branch has no GitHub Actions workflow. Install xtool/RawCam.app and follow tests/012.md to verify color and framing on the affected iPhone.
