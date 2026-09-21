# Outlined active-gaze cat

Native Aseprite generation from `scripts/draw-cat-transitions.lua`.
Adds a separate `Outline` layer in charcoal (35, 35, 35) around the original face.
The line is one logical pixel / two image pixels and follows each deformed contour.
Existing opaque face/marking pixels, expression geometry, independent eyes, and
playback timings remain unchanged. Prior v8 artwork is preserved.

Includes ten expressions and 72 transitions × ten frames, with runtime atlas and
separate eyes in `runtime/`. The runtime catalog's thirteen used static/fallback
poses were exported through Aseprite at 1× and 2× as well.

Validation: all 720 transitions pass the existing geometry, feature, eye-clearance,
pixel-grid, and shared-endpoint checks. The neutral retains symmetry and all
original opaque pixels. The outline is intentionally distinct from feature ink.
