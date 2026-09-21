# Active gaze: current project workflow

Run commands from the repository root. Choose an unused revision directory. The generator refuses to overwrite an existing directory.

## Draw and export locally

```sh
art_revision="$PWD/assets/cat-active-next"
/Applications/Aseprite.app/Contents/MacOS/aseprite --batch \
  --script-param "out=$art_revision" --script scripts/draw-cat-transitions.lua
mkdir -p "$art_revision/runtime"
/Applications/Aseprite.app/Contents/MacOS/aseprite --batch --ignore-layer Eyes \
  "$art_revision"/motion/*.aseprite --sheet-type rows --sheet-width 2560 --sheet-height 4608 \
  --sheet "$art_revision/runtime/CatTransitions.png" \
  --data "$art_revision/runtime/CatTransitions.json" --format json-array
/Applications/Aseprite.app/Contents/MacOS/aseprite --batch --layer Eyes \
  "$art_revision/aseprite/정면-dot.aseprite" --save-as "$art_revision/runtime/CatEyes.png"
python3 scripts/validate-cat-transitions.py --art "$art_revision" --resources "$art_revision/runtime"
```

Dependencies: native Aseprite and Python with Pillow. Resolve another Aseprite executable if the Mac app path is absent. Do not generate replacement art through an image model.

The example produces ten base poses, 720 individual frames, and 72 ordered native timelines linking neutral plus eight directions. The head/expression layers and `Eyes` remain editable. The runtime body atlas **excludes Eyes**; the eye pair is exported separately at full 128×128 canvas size. Exporting both together and drawing independent eyes again produces duplicate eyes.

For another character, adapt contour geometry, feature clusters, layer separation and clearances first. Do not blindly reuse the cat's coordinate assumptions or validator thresholds.

## Motion contract

- Head interpolation amounts: `[0, .05, .16, .35, .60, .83, 1.05, 1.08, 1.025, 1]`.
- Authored expression progression: `[0, .4, .75, 1, 1, 1, 1, 1, 1, 1]`.
- Stretch: about 10.5% along gaze; compression: about 2.5% across it at full strength.
- Source timing is 40 ms per frame. Runtime timing differs: `0.012 + 0.018 * progress²` seconds per interval, about 165 ms for nine intervals. Fast initial attention and slower settling matter more than these precise numbers.
- The player records current head/gaze state. On retargeting it preserves the displayed frame and continues from the closest decoded pose along a route to the new destination. It does not queue a completed turn before reacting.
- Independent eyes use actual pointer angle and distance, not just the head's selected sector. For the current cat, reach is 3–5.2 logical pixels and eye response is about 45 ms when the head is settled.
- Current clearances relative to the expression rig: horizontal ±1 logical pixel, upward 2, downward 0.5 before rounding. Snap final offsets to exact 2px blocks. These asymmetric bounds prevent eyes from merging with cheek marks below; remeasure them for redesigned features.
- The image coordinate system points down; AppKit view/layer coordinates point up. Keep this sign conversion explicit.
- Sleep/angry states are complete images. Hide independent eyes while showing them. Waking toward the same previous direction must still restore tracking.

The generator, `CatTransitionLibrary.Pose`, and validator encode the same geometry/interpolation contract. Change all three when changing that contract. Shared endpoints must match pixel-for-pixel.

## Runtime integration and testing

Only when integration is in scope, copy the three verified runtime exports into `Resources/CatMotion`, preserve the app's static expression assets, and regenerate the Xcode project if resource paths changed. Decode images at startup; pointer callbacks only select cached frames and update positions.

```sh
./scripts/test.sh
xcodegen generate
xcodebuild -project oh-my-grid.xcodeproj -scheme oh-my-grid -configuration Debug \
  -derivedDataPath build/NaturalCat CODE_SIGNING_ALLOWED=NO build
env OH_MY_GRID_CAT_PREVIEW_ONLY=1 OH_MY_GRID_CAT_PLAYBACK_CHECK=1 \
  build/NaturalCat/Build/Products/Debug/oh-my-grid.app/Contents/MacOS/oh-my-grid
```

This launches an unsigned local preview, not a release/install. It skips accessibility prompts, window-event hooks and updater startup. Do not terminate the user's main app to replace a preview. If replacing an earlier preview you launched, resolve its exact PID/path first.

The playback check briefly suppresses real pointer input, then leaves the interactive window open. Check its PASS output, then review these visible behaviors:

1. Move around the head: eyes attend quickly and the soft head follows.
2. Move slightly up/down within one direction: eyes move while the head stays in that sector.
3. Reverse direction mid-turn: preserve the current picture and react without a neutral jump or a queued turn.
4. Pause: return to neutral, close eyes, sleep. Move toward the same prior direction: wake and track again.

Validation covers all 720 body frames and 16 candidate gaze angles per frame, preserving feature shapes, eye clearance, canvas bounds and shared endpoints. Still inspect real playback: static geometry and frame-count checks cannot establish perceived responsiveness.

Timer callbacks must hop onto the main actor safely. Use cancellation/generation guards so stale completion or idle callbacks cannot override newer pointer input. The earlier `MainActor.assumeIsolated` timer callback crashed in the live preview; the current player uses `Task { @MainActor ... }` with generation checks.
