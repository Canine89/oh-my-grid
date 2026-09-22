# Simple paw cursor

Drawn with Aseprite's native Lua pixel API using
`scripts/draw-simple-paw-cursor.lua`. The first revision remains in `../paw-cursor-v1`.

Four small toe pads and one central pad use flat pink with a one-pixel dark outline.
Removed the gray fur silhouette, shading, highlights, and light outer border.
The editable Aseprite file separates the outline and pink pads into two layers.

Canvas and runtime size remain 32×32; the (16, 2) top-left hotspot is unchanged.
`PawCursor.png` is the active export in `Resources/Cursors/PawCursor.png`.
`preview-8x.png` was enlarged in Aseprite for visual inspection.

Checked native-size and 8× appearance, two opaque colors, binary transparency,
and exact runtime export equality. Runtime code is unchanged in this revision.
