# Directional head redraw

The five characters were redrawn with the built-in ImageGen tool against the user's 3×3 head-angle reference. This replaces the source artwork, including straight front/up/down views, rather than compensating for incorrect drawings in the player.

`review-sheet.jpg` shows all 45 accepted source poses. Each `*-final.png` is a transparent 3×3 atlas assembled from the accepted source drawings, in this order:

| up-left | up | up-right |
|---|---|---|
| left | center | right |
| down-left | down | down-right |

The individual accepted source images are in `assets/character-gaze-{girl,rei,cindy,jini,toynbee}/eyes-ref/`. Their rebuilt runtime files and `Resources/CharacterGaze/` exports use the same geometry.

Generation prompts are preserved in `prompts.json`, `correction-prompts.json`, and `cindy-clearance-prompts.json`. `*-atlas.png` are model-generated sheets; the separately generated `cindy-{up-left,down-left,down-right}.png`, `sweater-up-right.png`, and `toynbee-up-right.png` override the corresponding cells. Use the `*-final.png` files for the complete accepted sets.

The approved artwork is not mirrored. `mirrorLeft: false` retains actual directional drawings and accessory placement. `preserveEyeSpacing: true` keeps the model-drawn spacing rather than forcing a generic chart ratio that can misalign pupils and glasses. The eye detector itself is unchanged; Cindy's touching eye/glasses pixels were repaired by redrawing the source images.

Validation checks the geometry inside each pose, not just its filename: front eye-line alignment, yaw/pitch direction, opposite diagonal eye-line slopes for up/down, plausible eye sizes, and perspective spacing. Run `python3 scripts/verify-character-art.py`. Runtime input verification uses `scripts/verify-character-gaze.cjs` with puppeteer-core.

The local, git-ignored `before-redraw.zip` preserves all five characters' prior source/runtime assets and app resources, including the worktree changes present before this redraw. The hoodie character was not redrawn.
