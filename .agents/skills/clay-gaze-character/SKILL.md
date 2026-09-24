---
name: clay-gaze-character
description: Make a cursor-tracking "face" companion from one character image (clay/3D style, dot or button eyes) — generate 9 head directions with an image model, cut out the eyes, and play it with the dart-and-hold / snap-and-blink gaze model in the web preview and the app (CharacterCompanion). Use for 캐릭터 추가, 얼굴이 마우스 따라보기, 시선 추적 에셋, 캐릭터 선택 메뉴.
---

# Clay gaze character

A character is a **floating head only** (no upper body — the user found busts awkward on the overlay).
The head swaps between 9 pre-drawn directions; the eyes are separate sprites that move on the face.
Everything below was reached by user feedback on real runs; don't "simplify" back to the rejected versions.

## Files

| What | Where |
|---|---|
| Per-character config | `assets/character-gaze-<name>/character.json` |
| Generator (image model) | `scripts/generate-character-gaze.py <art dir> [parts…] [--force]` |
| Build (clean, align, detect, inpaint, export) | `scripts/build-character-gaze.py <art dir> --app Resources/CharacterGaze` |
| Web test page (all characters) | `assets/character-preview.html?char=<id>` |
| App player | `Sources/Grid/CharacterCompanion.swift` (grid overlay centre) |
| Menu | `MenuBarController.makeCharacterMenu()` → `Settings.companionCharacter` |
| Debug window | `OH_MY_GRID_COMPANION_PREVIEW=1 [OH_MY_GRID_COMPANION_TOUR=1] [OH_MY_GRID_COMPANION_CHARACTER=<id>]` |

Existing characters (menu order = `Resources/CharacterGaze/Characters.json`): `hoodie` (`assets/character-gaze-v1`, default), `sweater` (`-girl`), `rei`, `cindy`, `jini`, `toynbee` (`assets/character-gaze-<id>`). Four full-body reference images at once took one parallel generation run (~18 calls each) plus a couple of single-part retries.

## Add a character

1. `mkdir assets/character-gaze-<name>`; copy the user's image to `reference.png`.
2. Write `character.json`:
   ```json
   {
     "id": "<short id>",
     "name": {"en": "…", "ko": "…"},
     "reference": "reference.png",
     "description": "The character from the attached reference: … hair …, skin …, ears/accessories …, outfit colour. Keep the exact same clay material, colors, proportions and soft studio lighting from the reference.",
     "face": "two tall black glossy clay ovals for eyes (no whites), <mouth / blush / other face marks exactly as in the reference>. No nose, no eyebrows.",
     "layout": {"headSize": 0.66, "headTop": 0.17}
   }
   ```
   - The eye sprite is cut from the model-drawn front face (`eyes-ref/head-center.png`), not from the reference: full-body references fool the detector (hands, clothing prints), and some references have closed/smiling eyes. `"eyeSource": "reference"` uses the reference instead; with a multi-face character sheet also give `"eyeBoxes": {"left": [x0,y0,x1,y1], "right": […]}` (only `hoodie` does).
   - Describe the face the character **should have with open eyes**, even if the reference shows `^^` closed eyes; say "OPEN … (never winking, never closed)" if the model tends to wink.
   - Mouth, blush, whiskers, glasses, earrings stay baked into each head drawing and turn with the head. Only the eyes (with their eyelash flicks) are separate.
3. Put `OPENAI_API_KEY` / `OPENAI_IMAGE_MODEL` in `.env` (git-ignored). Run
   `python3 scripts/generate-character-gaze.py assets/character-gaze-<name>` — stages: front blank head → 8 directions from it → `eyes-ref/` (same heads with the face drawn in). About 18 calls.
4. **Look at every image** (contact sheet) before building. Regenerate a single part with `… <part> --force`; move rejects to `rejected/`. Known failures:
   - eyes-ref that redraws the whole reference figure instead of the head (prompt now forbids it; retry);
   - a neck column under the chin on up-tilted heads (retry — the head must end at the jaw);
   - diagonals that barely tilt up/down (the direction prompts demand both rotations; retry);
   - checkerboard painted into the background (requests use `background=transparent`);
   - a winking or closed eye in one eyes-ref pose (build stops with "눈 두 개를 찾지 못했다") — regenerate that pose.
5. `python3 scripts/build-character-gaze.py assets/character-gaze-<name> --app Resources/CharacterGaze`. It prints per-pose yaw/pitch and eye spacing; big jumps between poses mean a bad drawing.
6. Add the id → folder to `CHARACTERS` in `assets/character-preview.html`, open it, and verify with real input (below). `Characters.json` (menu order) is updated by the export; the app needs no code change for a new character. Then `xcodegen generate`, `./scripts/test.sh`, build.

## How the assets are made (and why)

- **Heads come from the eyed references.** Eye positions are measured on `eyes-ref/head-*.png`, and the eyes are then erased from that same image (alpha-weighted diffusion inpaint, 8px margin, hair protected). Using the separately generated blank head instead misplaces eyes, because the model redraws the bangs slightly differently each time — eyes end up under the hair.
- **Eye geometry per pose is the model's drawing**: position, size and tilt of each eye, so the far eye is narrower and the eye line tilts on diagonals (anime 3/4-view rules). A sphere model is used **only** to keep the eye spacing consistent between poses; recomputing positions from the sphere made eyes float into the bangs.
- **Eye detection** (`find_eye_blobs`): dark blobs inside the face hull (largest skin region plus skin pieces within a glasses-frame gap of it, holes filled), mostly ringed by skin, tall once lashes are ignored. This excludes hair clips (white is not skin), glasses frames, whiskers and mouths. With `"eyelashes": true` (rei, jini) small dark strokes just above an eye are merged as lashes and move/erase with it — leave it off for characters whose bangs sit right above the eyes (it grabbed hoodie's bang tips). When detection changes, render boxes on all 9 poses of **every** character before building — a fix for one character broke others twice.
- **Eye sprite** is cut from the front face (skin-colour alpha unmix, keeps the clay rim shadow) and rotated upright; per-pose tilt is applied at runtime.
- **Inpainting** never blends dark features (hair, glasses frames, whiskers) into the filled skin.
- **Face mask** (skin region) clips the eyes, so they slide behind bangs when looking down.
- Each pose's `node` = measured eye-centre displacement from the front pose; poses are chosen by *direction* of this space, not by name (generated diagonals often don't match their labels).

## Motion model (web page and Swift share the numbers)

- Eyes **dart then hold** (half-life 12 ms, move only when the target leaves the held spot by 35% of the eye range). Continuous sliding looked like "floating eyes".
- Eye offset on the face always points **toward the cursor**. No VOR-style counter-motion: with button eyes it reads as "face right, eyes left". The far (narrow) eye is not pushed outward past the face edge.
- Head: pose by cursor **angle** (with hysteresis) and distance dead-zone; eyes go first, the head **swaps with no crossfade** ~80 ms later while a blink starts (Peanuts Movie technique). Crossfades showed two overlapping faces.
- A pending swap keeps its time when the wanted pose changes again — restarting the timer let the head lag far behind a moving cursor.
- Blink 0.10 / 0.05 / 0.15 s, random 1.2–6.5 s, also on big gaze jumps (min gap 0.7 s). Idle micro-glances when the cursor rests. Reduce Motion: no springs, no blinks.

## Verify with real input, not stills

Static `?look=x,y` shots missed every real problem. Drive the page with actual mouse events and read the frames:
puppeteer-core in `/tmp` against system Chrome, move the mouse in a circle around the head, a horizontal and a vertical sweep, screenshot every ~90 ms, build contact sheets, and inspect them. Check: head direction matches the cursor side, both eyes stay on the face, spacing does not jump between poses, no ghost frames on swaps. For the app, run the debug window with `OH_MY_GRID_COMPANION_TOUR=1` and capture only that window (`screencapture -l <windowID>`); never touch the user's installed app.
