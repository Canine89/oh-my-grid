# Inset paw cursor and grip animation

Reference: user's supplied four pixel-art paw variants; gray upper-right paw.
Drawn in Aseprite with `scripts/draw-inset-paw-cursor.lua`, using native pixel
contours. No image resizing/tracing or image generation is used for artwork.

The silhouette is broad and padded. Smaller rounded pink beans are surrounded
by gray fur, dark inset edges, a little inner shadow, and small pale highlights.

- `PawPoses.aseprite`: ten editable grip poses, 64×64; separate fur, pads, highlights.
- `PawCursor.aseprite`: seventeen-frame grip, short hold, slower release, open rest.
- `PawCursorMotion.png` / `.json`: runtime atlas and native frame timing.
- `PawCursor.png`: open fallback, 64×64 displayed at 32×32 points.
- `preview-6x.png`: enlarged open pose, exported by Aseprite.
- `preview.gif`: Aseprite animation preview at 4×; intentionally loops for review.

Runtime: movement starts a complete grip/release cycle, sustained movement repeats,
rest finishes the release and settles open. New events never restart an active cycle.
Reduce Motion uses the static open pose. Teardown resets the animation.
The fixed hotspot is (16, 2) in display points for every frame.
