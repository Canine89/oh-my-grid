"""Check direct Aseprite transitions and their pixel-art continuity."""
import importlib.util
import argparse
import json
import math
from pathlib import Path
from PIL import Image

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--art', type=Path, default=root / 'assets/cat-active-eyes-v8', help='Artwork revision containing png/정면-dot.png')
parser.add_argument('--resources', type=Path, default=root / 'Resources/CatMotion', help='Directory containing the body atlas, manifest and separate eyes')
args = parser.parse_args()
spec = importlib.util.spec_from_file_location('cat_validation', root / '.agents/skills/aseprite-pixel-character/scripts/validate-cat.py')
checks = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checks)
sheet = Image.open(args.resources / 'CatTransitions.png').convert('RGBA')
manifest = json.loads((args.resources / 'CatTransitions.json').read_text())
groups = {}
baseline = checks.clusters(Image.open(args.art / 'png/정면-dot.png').convert('RGBA'))
eyes = Image.open(args.resources / 'CatEyes.png').convert('RGBA')
assert sum(checks.clusters(eyes).values()) == 2, 'Expected two independent eyes'
baseline -= checks.clusters(eyes)
eye_points = {(x, y) for y in range(64) for x in range(64) if eyes.getpixel((x * 2, y * 2))[3]}
positions = {'neutral': (0, 0), 'left': (-4, 0), 'right': (4, 0), 'up': (0, -4), 'down': (0, 4),
             'up-left': (-3, -3), 'up-right': (3, -3), 'down-left': (-3, 3), 'down-right': (3, 3)}
head_steps = [0, .05, .16, .35, .60, .83, 1.05, 1.08, 1.025, 1]
eye_steps = [0, .4, .75, 1, 1, 1, 1, 1, 1, 1]
for entry in manifest['frames']:
    name, index = entry['filename'].split(' ')
    index = int(index.split('.')[0])
    b = entry['frame']
    im = sheet.crop((b['x'], b['y'], b['x'] + b['w'], b['y'] + b['h']))
    checks.check_canvas(im, entry['filename'])
    assert checks.clusters(im) == baseline, f"Changed feature shape: {entry['filename']}"
    origin, destination = [positions[p] for p in name.split('_to_')]
    hx, hy = [a + (b - a) * head_steps[index] for a, b in zip(origin, destination)]
    gx, gy = [a + (b - a) * eye_steps[index] for a, b in zip(origin, destination)]
    strength = math.hypot(hx, hy) / 4
    shift_x = shift_y = 0
    if strength:
        ux, uy = hx / (4 * strength), hy / (4 * strength)
        ax, ay = 31.5 - ux * 12, 32 - uy * 10
        rx, ry = 31.5 - ax, 34 - ay
        a = (rx * ux + ry * uy) * (1 + .105 * strength)
        b = (-rx * uy + ry * ux) * (1 - .025 * strength)
        shift_x, shift_y = ax + a * ux - b * uy - 31.5, ay + a * uy + b * ux - 34
    rig_x, rig_y = math.floor(shift_x + gx * .75 + .5), math.floor(shift_y + gy * .75 + .5)
    ink = {(x, y) for y in range(64) for x in range(64)
           if im.getpixel((2*x, 2*y))[3] and im.getpixel((2*x, 2*y))[0] < 20}
    for sector in range(16):
        theta = sector * math.pi / 8
        target_x, target_y = 5.2 * math.cos(theta), 5.2 * math.sin(theta)
        dx = math.floor(min(rig_x + 1, max(rig_x - 1, shift_x + target_x * 1.1)) + .5)
        dy = math.floor(min(rig_y + .5, max(rig_y - 2, shift_y + target_y * 1.1)) + .5)
        for x, y in eye_points:
            x, y = x + dx, y + dy
            assert 0 <= x < 64 and 0 <= y < 64 and im.getpixel((2*x, 2*y))[3], f'Eye outside face: {name}'
            assert all((x+ox, y+oy) not in ink for ox in (-1, 0, 1) for oy in (-1, 0, 1)), f'Eye touches marking: {name}'
    groups.setdefault(name, {})[index] = im
    assert entry['duration'] == 40
assert len(groups) == 72
endpoints = {}
for name, frames in groups.items():
    assert set(frames) == set(range(10)), name
    start, end = name.split('_to_')
    for pose, index in ((start, 0), (end, 9)):
        pixels = frames[index].tobytes()
        assert endpoints.setdefault(pose, pixels) == pixels, f'Endpoint jump: {name}'
    assert frames[0].tobytes() != frames[9].tobytes(), f'No movement: {name}'
assert len(endpoints) == 9
print('PASS: 72 clips / 720 frames; shared endpoints match, body features intact, two independent eyes, no clipping')
