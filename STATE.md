brief: 015
stage: awaiting device results
review_round: 2
last_commit: e582c97
notes: The viewfinder now has a rule-of-thirds grid and tap-to-focus in place of the Near–Far slider. Logical 2x is accounted for during tap conversion. White balance retains its independent control. Independent review passed in round two, both local iOS builds passed without compiler warnings (32.37 s debug and 88.21 s release), and all 78 Swift tests passed with warnings treated as errors. The branch has no GitHub Actions workflow. Install xtool/RawCam.app and run tests/015.md to verify optical focus and interaction on the iPhone. The developer described the Brief 014 build as fine; individual checklist results were not supplied.
