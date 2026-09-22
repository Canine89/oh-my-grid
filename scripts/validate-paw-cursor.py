"""Validate the native Aseprite paw cycle and its installed resource exports."""
import json
from pathlib import Path
from PIL import Image

root = Path(__file__).resolve().parents[1]
art = root / 'assets/paw-cursor-v4'
atlas = Image.open(art / 'PawCursorMotion.png').convert('RGBA')
manifest = json.loads((art / 'PawCursorMotion.json').read_text())
frames = []
for entry in manifest['frames']:
    r = entry['frame']
    assert (r['w'], r['h']) == (64, 64)
    assert entry['duration'] > 0
    image = atlas.crop((r['x'], r['y'], r['x'] + 64, r['y'] + 64))
    assert {color[3] for _, color in image.getcolors()} == {0, 255}
    box = image.getbbox()
    assert box and min(box[:2]) > 0 and max(box[2:]) < 64
    frames.append(image)
assert len(frames) == 17
assert len({image.tobytes() for image in frames}) == 10
assert frames[0].tobytes() == frames[-1].tobytes()
assert frames[0].tobytes() == Image.open(art / 'PawCursor.png').convert('RGBA').tobytes()
for name in ('PawCursor.png', 'PawCursorMotion.png', 'PawCursorMotion.json'):
    assert (art / name).read_bytes() == (root / 'Resources/Cursors' / name).read_bytes()
print('PASS: 17 frames, 10 poses, open endpoints, transparency, bounds, runtime exports')
