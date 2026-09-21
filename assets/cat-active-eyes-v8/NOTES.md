# Independent active gaze

The editable Aseprite sprites now contain a separate `Eyes` layer. The runtime atlas is exported with `--ignore-layer Eyes`, and the neutral eye pair is exported as `Resources/CatMotion/CatEyes.png`.

The runtime moves this eye pair on the original 2px grid, independently from the mouth and head. The eye target uses the continuous pointer angle and distance, including movement inside the same head sector. Extra horizontal reach is limited to one logical pixel, upward reach to two, and downward reach to half a pixel before snapping, to avoid collisions with cheek marks.

The head retains the existing 72 direct transitions and immediate retargeting. Sleep and angry sprites still use their complete original images, hiding the independent eyes.

Validation: `python3 scripts/validate-cat-transitions.py` checks all 720 body frames and 16 gaze angles per frame for eye/marking collisions and bounds. The in-app playback check also moves the cursor within a single head sector and verifies that the eyes move while the head stays settled.
