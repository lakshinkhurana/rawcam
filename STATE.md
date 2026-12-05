brief: 016
stage: awaiting device results
review_round: 3
last_commit: 5612260
notes: Camera Diagnostics groups the summary, RAW controls, DNG actions, and expandable reports. The portrait viewfinder level now handles both sideways positions and preserves the near-flat guide. Independent review passed in round three. Both local iOS builds passed without compiler warnings (8.50 s debug and 59.55 s release), and all 83 Swift tests passed with warnings treated as errors. The branch has no GitHub Actions workflow. Install xtool/RawCam.app and use tests/016.md for iPhone checks. The developer reports the Brief 015 app works well on device.
