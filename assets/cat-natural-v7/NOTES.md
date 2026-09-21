# Natural gaze transitions

Native Aseprite source: `motion/` (72 ordered transitions, neutral plus eight directions).
Each source clip has ten 40 ms frames. The app uses eased 12–30 ms frame intervals (about 165 ms overall), responding quickly with the eyes and allowing the head more time to settle.
The expression moves first; the head contour follows with a modest overshoot and settle.
Eye, mouth and cheek clusters keep their exact pixel shapes and relative spacing.

The runtime atlas is `Resources/CatMotion/CatTransitions.png` plus its JSON manifest.
On new input the player immediately replans from the displayed frame, using the nearest predecoded head/gaze pose along a route to the new destination. It preserves the current first image and never waits for the previous clip to finish. All artwork remains crisp; no image interpolation or runtime drawing is used.
Idle returns to neutral before entering the existing three sleep states.

Author a new revision (choose an unused output directory):

```sh
/Applications/Aseprite.app/Contents/MacOS/aseprite --batch \
  --script-param out="$PWD/assets/cat-natural-next" --script scripts/draw-cat-transitions.lua
```

Export `motion/*.aseprite` using `--sheet-type rows --sheet-width 2560 --sheet-height 4608`
and `--format json-array` to the runtime atlas paths. Validate with
`python3 scripts/validate-cat-transitions.py` and `./scripts/test.sh`.
The validator uses this revision's neutral pose as the rigid-feature reference.

`motion-demo.aseprite` / `.gif` demonstrate several joined directions as a loop.
The app's Cat Preview window now uses the actual mouse tracking player.
