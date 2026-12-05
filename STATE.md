brief: 016
stage: device accepted
review_round: 3
last_commit: 33424e7
notes: Camera Diagnostics groups the summary, RAW controls, DNG actions, and expandable reports. The portrait viewfinder level now handles both sideways positions and preserves the near-flat guide. Independent review passed in round three. Both local iOS builds passed without compiler warnings (8.50 s debug and 59.55 s release), and all 83 Swift tests passed with warnings treated as errors. The developer tested the build on an iPhone and reported that it works great. The repeatable checklist is tests/016.md. The branch has no GitHub Actions workflow.
