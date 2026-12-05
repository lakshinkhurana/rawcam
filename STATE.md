brief: 011
stage: awaiting device DNGs
review_round: 3
last_commit: fe3fc17
notes: Independent review passed at 5f84d7f. Debug and release built without compiler warnings (33.00 s and 67.14 s). The unrestricted Swift suite passed 74/74 with warnings treated as errors, including three new 2x crop and serialization tests (18.45 s build, 0.219 s tests). The branch has no GitHub Actions workflow. Install xtool/RawCam.app and use tests/011.md to export the native/customized 2x pair and the optional 1x control. The magenta cause and repair are pending that affected-device evidence.
