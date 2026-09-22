# Grid paw cursor

Drawn with the native Aseprite Lua API using `scripts/draw-paw-cursor.lua`.
No image generation, vector drawing, or resized reference artwork was used.

- `PawCursor.aseprite`: editable 32×32 sprite, separate fur/outline and pink pad layers.
- `PawCursor.png`: transparent runtime export, copied to `Resources/Cursors/PawCursor.png`.
- `preview-8x.png`: Aseprite nearest-neighbor enlargement for inspection.
- Display size: 32×32 points, nearest-neighbor filtering on Retina displays.
- Hotspot: (16, 2) in image top-left coordinates, between the upper toes.

Generate future revisions into a new directory:

```sh
/Applications/Aseprite.app/Contents/MacOS/aseprite --batch \
  --script-param "out=$PWD/assets/paw-cursor-v2" --script scripts/draw-paw-cursor.lua
```

Integrated only into the visible grid session. Selection lock, cancel, watchdog,
and app termination share cursor teardown; ordinary edge previews keep the normal cursor.
The pointer window does not activate the app or receive mouse events.
Cursor hiding is paired once with showing per session (Core Graphics hide count).

Validated: native-size and 8× visual inspection, binary transparency, matching runtime
export, Debug build, 7,047 existing regression checks, and an isolated AppKit smoke
check for background display, hotspot, repeated start/stop, and restart.
An actual window-drag interaction in the running main app has not been manually tested.
