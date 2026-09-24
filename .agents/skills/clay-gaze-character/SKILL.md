---
name: clay-gaze-character
description: Create and rebuild this project's cursor-tracking clay head assets from a strict 3×3 orientation chart, preserve the drawn eye geometry, and verify the web/app player. Use for 캐릭터 추가, 얼굴 시선 추적, 캐릭터 에셋 재생성, 눈 위치 수정, CharacterCompanion, 캐릭터 선택 메뉴. Artwork-only requests do not authorize app integration or deployment.
---

# Clay gaze character

Use the approved atlas workflow below for every new or redrawn character. The user rejected the old assets themselves, not just their motion. Do not restore the blank-head-first generator, mirrored left poses, forced eye-spacing ratios, or sphere-derived eye positions. Fix a wrong drawing by redrawing it.

Preserve existing worktree changes. Keep artwork scoped to the requested characters. Integrate or deploy when the user requests it; existing session authorization remains valid. Use a separate debug build for UI QA, not the user's installed app.

## Sources of truth

Paths below are relative to the project root.

| Purpose | Path |
|---|---|
| Required head-angle chart | `assets/pose-guide/sheet.png` and `head-<direction>.png` |
| Approved character sets | `assets/character-redraw-v2/*-final.png` |
| Recorded generation/correction prompts | `assets/character-redraw-v2/*prompts.json` |
| Character identity and config | `assets/character-gaze-<folder>/reference.png`, `character.json` |
| Authoritative eyed pose drawings | `assets/character-gaze-<folder>/eyes-ref/head-<direction>.png` |
| Atlas slicing | `scripts/import-character-atlas.py ATLAS ORIGINAL_ART STAGING_ART` |
| Build and app export | `scripts/build-character-gaze.py ART [--app Resources/CharacterGaze]` |
| Artwork validation | `scripts/verify-character-art.py [--art-dir ART]` |
| Runtime validation | `scripts/verify-character-gaze.cjs [output-directory]` |
| Players | `assets/character-preview.html`, `Sources/Grid/CharacterCompanion.swift` |
| Character menu/order | `MenuBarController.makeCharacterMenu()`, `Resources/CharacterGaze/Characters.json` |

Folders: `hoodie` → `character-gaze-v1`, `sweater` → `character-gaze-girl`; `rei`, `cindy`, `jini`, `toynbee` → `character-gaze-<id>`. Hoodie is a retained legacy asset, not a template for generating new artwork.

## Required geometry

Generate a floating **head only**: hair, face, ears and existing accessories. The head ends at the chin. No neck, body, shoulders, clothes or props, even when looking up. Preserve the character's material, colors, hairstyle, accessories and expression.

All directions are screen-relative. A square transparent atlas has nine cells:

| up-left | up | up-right |
|---|---|---|
| left | center | right |
| down-left | down | down-right |

Use real yaw and pitch of the same head, not a sideways roll or a rotated 2D cutout. Start around 30° yaw and 22° pitch and judge the drawn result against the chart. Front is upright with a level eye line. Up raises the chin and shows less crown; down tucks the chin and shows more crown. Vertical poses do not drift sideways.

The diagonal eye line is mandatory:

| Pose | Eye-height relationship |
|---|---|
| up-left | near eye on image right is higher than far eye on image left |
| up-right | near eye on image left is higher than far eye on image right |
| down-left | near eye on image right is lower than far eye on image left |
| down-right | near eye on image left is lower than far eye on image right |

The far eye is narrower, spacing foreshortens naturally, and both eyes remain on visible skin below the bangs. Glasses, cheeks, mouth and lashes belong to the same rotated face plane. Every source pose has **open eyes**. Pupils must be separated from glasses frames and hair by visible skin; fused dark shapes are defective source art.

## Generate and approve the artwork

1. Read the installed `imagegen` skill and inspect every local reference before generation. Use the built-in image-generation tool by default. Do not silently switch to the repository's legacy API generator. CLI/API fallback requires the user's explicit choice and must still follow this atlas/geometry method.
2. Supply the identity reference and the required chart with distinct roles. The identity image's leaning pose is not the pose guide. Use [references/atlas-prompt.md](references/atlas-prompt.md) as the reusable prompt; existing successful prompts and individual fixes are in `assets/character-redraw-v2/`.
3. Generate one consistent 3×3 atlas per character, genuine alpha, clear gutters, complete heads, no labels or checkerboard. Save the generated source in the workspace and record the prompt. Back up the current source/runtime/app assets before replacing them.
4. Inspect all nine cells. In particular, a raised chin with the wrong diagonal eye slope is still a failure. Regenerate failing cells individually against the corresponding accepted pose, preserving identity. Keep successful cells. For glasses, repair touching pupil/frame pixels in the drawing rather than overriding the detector to include the frame.
5. Slice into a staging directory with `import-character-atlas.py`. Copy any separately approved pose into the staging `eyes-ref/head-<direction>.png` **after** slicing. Record the overrides in `sourcePoseOverrides`; a raw atlas with superseded cells is not the final approved sheet.
6. Build the staged artwork and run `verify-character-art.py --art-dir STAGING_ART`. Inspect the detected eye boxes and reconstructed poses as well as the numbers. Stage the approved sources into the actual character directory only after this passes.

Configuration for all new/redrawn assets:

```json
{
  "id": "character-id",
  "name": {"en": "Character name", "ko": "캐릭터 이름"},
  "reference": "reference.png",
  "description": "Character identity, hair, material, colors and accessories",
  "face": "OPEN black oval button eyes and this character's existing facial marks",
  "layout": {"headSize": 0.66, "headTop": 0.17},
  "mirrorLeft": false,
  "preserveEyeSpacing": true,
  "poseGuide": true
}
```

Enable `eyelashes` only when the artwork has them. Record `sourceAtlas` and any `sourcePoseOverrides` with portable relative paths. The assembled `*-final.png` must include the approved overrides, not rejected cells.

## Build eyes from the same drawing

- Measure each pose's eye centers, size, tilt **and spacing** from its approved eyed drawing. Preserve all four; do not force chart gap multipliers or recompute geometry on a sphere. `preserveEyeSpacing` defaults to true. Only an explicitly marked legacy asset may retain old spacing behavior.
- Derive the blank runtime head by erasing eyes from that **same** drawing, not an independently generated blank head. This keeps bangs, glasses and eye anchors aligned.
- Cut the reusable eye sprites from the approved front pose. Measure the eye body, excluding lash flicks, when finding its axes, size and anchor. Include lashes only in sprite alpha and eye erasure. Keep the body center at the sprite center.
- Protect hair, glasses, mouth, blush and whiskers during inpainting. Clip eyes to the face mask. Compute per-pose travel so both eyes stay on skin and do not cross other face marks; cap extra travel toward an already-turned direction at 0.006 of the head canvas.
- If eye detection changes, inspect detection overlays for every pose of every character. Never accept an eye-sized value merely because a script ran successfully.
- `node` is measured eye-center displacement for subtle head translation only. Choose head poses using the 3×3 directional angles, not a direction inferred from an asymmetric drawing's centroid.

## Runtime eye motion

Swift and the web preview use the same model and constants:

- Eyes dart then hold: half-life 12 ms; threshold 35% of range, small refresh after 0.45 s. Direction reversals update promptly. Eyes always aim toward the cursor, without counter-rotation.
- Move both eyes by the **same offset**, scaled by the narrower eye's perspective. Constrain the whole vector to the travel ellipse so both spacing and direction are preserved. Range: x 0.018, up 0.012, down 0.014 of the head canvas. Do not independently clamp x/y or move the two eyes by different multipliers.
- Eyes lead. Head swaps without crossfade, at least 80 ms later and only when eyes are closed. A pending swap keeps its deadline if its target changes. Transition blinks are not blocked by the natural-blink cooldown.
- Blink close/hold/open: 0.04 / 0.06 / 0.08 s. Hold exceeds the 50 ms maximum simulation step. Natural interval 1.2–6.5 s, large-gaze-jump cooldown 0.7 s.
- Idle amplitude 0.0015, bounded so it cannot reverse cursor direction. Head translation 0.08, damping 0.85. Reduce Motion removes springs, blinking and idle drift and applies targets immediately.

## Integrate and verify

For an authorized integration, export with `--app Resources/CharacterGaze`. Existing character IDs keep their menu order and settings. For a new character, add the ID/folder mapping to the web preview and verify the manifest and localized menu name. Include all nine heads/masks, both eye sprites and pose metadata in the app bundle.

Run the artwork checker, `./scripts/test.sh`, and real pointer input at 2× resolution:

```sh
NODE_PATH=<directory-containing-puppeteer-core> node scripts/verify-character-gaze.cjs /tmp/character-qa
```

Cover nine directions, circles, horizontal/vertical sweeps, reversals, slow frames and Reduce Motion. Inspect captured moving frames for missing eyes, clipping, spacing jumps, bad pose geometry and ghost images. Static `?look=` shots and checking the pose name alone are insufficient.

For native QA use a separate debug build with `OH_MY_GRID_COMPANION_PREVIEW=1`, optional `OH_MY_GRID_COMPANION_TOUR=1`, and `OH_MY_GRID_COMPANION_CHARACTER=<id>`. Capture only the preview window. If native capture fails, report that limit; do not claim the browser capture verifies the native renderer.

Deploy only within the user's authorized scope. The release workflow runs artwork and bundle checks before signing, notarization, release upload and Sparkle publication. Keep private source/art prompts in the private source repository; publish only the release artifacts and release notes.
