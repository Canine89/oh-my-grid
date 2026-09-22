# Round cat design study

Native Aseprite pixel drawing via `scripts/draw-round-cat-study.lua`.
128×128 transparent canvas, exact 2×2 pixel blocks.

Changes from shipped v9: wider cheeks, shorter chin, shorter blunt ears,
rounder 6×7 eyes, compact double-curved mouth, short horizontal whiskers,
lighter gray fur, muted pink inner ears. Face remains front-facing and symmetric.

Editable layers: Face and outline, Inner ears, Nose mouth and whiskers, Eyes.
`comparison-3x.png`: shipped v9 on the left, this study on the right.
`CatRound.aseprite` is the editable source; `CatRound.png` is the native-size export.

Validated native-size and 3× appearance, 2×2 pixel grid, binary alpha, canvas
clearance, neutral symmetry, and two independent eye clusters.
This is a neutral-pose artwork study; runtime resources and the released app
are unchanged. Directional/expression frames would need authoring and gaze
clearance validation before integration.
