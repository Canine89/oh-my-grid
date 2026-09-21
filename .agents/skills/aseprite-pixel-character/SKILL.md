---
name: aseprite-pixel-character
description: Draw pixel characters directly in Aseprite, with independent pointer-tracking eyes, elastic heads, consistent expressions, and interruptible gaze transitions. Use for this project's 도트 고양이, 시선 추적, 표정, 모찌 변형, and related sprite work.
---

# Aseprite pixel characters

Use native Aseprite Lua drawing for this project's character artwork. The user explicitly chose drawing in Aseprite; do not substitute image generation, vectors, or resized reference art. Describe batch scripting honestly. Follow a different medium if the user explicitly requests it.

## Accepted direction

The latest user-accepted behavior is **independent, attentive eyes with a softer head following behind**. Read [references/active-gaze.md](references/active-gaze.md) for authoring, export, runtime integration, and validation commands.

- Default cat canvas: 128×128 transparent pixels; 64×64 logical geometry drawn as exact 2×2 blocks; gray face and near-black features. Adapt these defaults to another character's brief.
- Establish a genuinely frontal, symmetric neutral face before creating directional poses. Keep the head's center, size, and eye baseline consistent.
- Rebuild deformed silhouettes from contour geometry. Do not warp a raster repeatedly, blur it, or add antialiasing to hide stray pixels.
- Keep eye, mouth and cheek clusters crisp and consistent in thickness. Author deliberate eyelid changes as new shapes.
- Separate the editable `Eyes` layer from the head, mouth and cheek markings. Keep space for independent eye travel. Do not force the eyes and mouth to move as one rigid expression merely to avoid collisions.
- Let eyes actively follow pointer angle and distance, including movement **inside the same head-direction sector**. The head can keep eight directions while eye aim remains continuous and snapped to the pixel grid.
- Give the head a modest directional stretch and a small overshoot/settle. Eyes lead; the softer head settles later. Do not introduce runtime scaling that distorts the pixel grid.
- Retarget from the currently displayed frame immediately. Do not wait for the old clip to finish, restart from neutral, or show only the final two frames of an adjacent direction.
- Return the head to neutral before sleep. Hide independent eyes for full-frame sleep/angry expressions; restore them when tracking resumes.

These are the accepted cat's design principles, not a requirement that every future character use the exact same palette, frame count, or timings.

## Reusable project resources

Paths below are relative to this skill folder (the repository root is three levels up).

- [Current native generator](../../../scripts/draw-cat-transitions.lua): ten base poses, separate Eyes layer, 72 ordered transitions × ten frames.
- [Artwork validation](../../../scripts/validate-cat-transitions.py): geometry, endpoints, pixel clusters and eye clearance.
- [Current editable artwork](../../../assets/cat-outlined-v9/): native Aseprite reference, including independent eyes and a separate one-logical-pixel charcoal Outline layer.
- [Neutral visual reference](assets/neutral-reference.png): view when matching this character.
- [Runtime player](../../../Sources/Grid/CatCompanion.swift) and [pose/atlas loader](../../../Sources/Grid/CatTransitionLibrary.swift): immediate retargeting and independent eye aim.
- [Interactive preview/check](../../../Sources/Grid/CatPreviewWindowController.swift): test the real player, not an unrelated static mockup.

The older bundled `scripts/draw-mochi-cat.lua` and `assets/clean-motion-reference.png` are earlier, coupled-eye examples. Do not choose them as the default for the accepted interactive behavior. `scripts/validate-cat.py` also supplies reusable pixel-cluster checks used by the current validator.

## Scope and handoff

Inspect existing artwork and save each revision in a new directory. Preserve hand-edited sprites; a generator is not permission to overwrite them.

For artwork-only requests, export and verify in the revision directory. App integration requires the user to request it; existing authorization in the conversation counts. When integrating, update artwork, pose metadata, exports and validations together. Keep decoding/drawing out of mouse-event callbacks.

Inspect native-size and integer-zoom output, then test actual motion. A passing static-image check does not establish that tracking feels lively. When requested, launch the separate preview-only app mode without activating global window hooks or interrupting the user's running main app.

Hand off the editable files and preview, name the changes, and accurately state what was tested and whether the runtime was updated.
