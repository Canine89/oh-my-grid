"""Validate the bundled Aseprite cat example and its exported motion sheet."""
import argparse
import json
from collections import Counter
from pathlib import Path

from PIL import Image


def clusters(image):
    points = {(x, y) for y in range(64) for x in range(64)
              if image.getpixel((x * 2, y * 2))[3] > 0
              and image.getpixel((x * 2, y * 2))[0] < 20}
    result = []
    while points:
        seed = points.pop()
        group, pending = {seed}, [seed]
        while pending:
            x, y = pending.pop()
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    point = (x + dx, y + dy)
                    if point in points:
                        points.remove(point)
                        group.add(point)
                        pending.append(point)
        min_x = min(x for x, _ in group)
        min_y = min(y for _, y in group)
        result.append(tuple(sorted((x - min_x, y - min_y) for x, y in group)))
    return Counter(result)


def check_canvas(image, name):
    assert image.size == (128, 128), f'{name}: incorrect canvas'
    box = image.getbbox()
    assert box and min(box[:2]) > 0 and max(box[2:]) < 128, f'{name}: empty or touches edge'
    for y in range(0, 128, 2):
        for x in range(0, 128, 2):
            color = image.getpixel((x, y))
            assert color[3] in (0, 255), f'{name}: antialiasing'
            assert all(image.getpixel((x + dx, y + dy)) == color
                       for dx in (0, 1) for dy in (0, 1)), f'{name}: broken 2x2 block'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    root = parser.parse_args().output
    base_files = list((root / 'png').glob('*.png'))
    assert len(base_files) == 10, 'Expected 10 base poses'
    for path in base_files:
        check_canvas(Image.open(path).convert('RGBA'), path.name)
    neutral = Image.open(root / 'png/정면-dot.png').convert('RGBA')
    assert neutral.tobytes() == neutral.transpose(Image.Transpose.FLIP_LEFT_RIGHT).tobytes(), 'Neutral is asymmetric'
    baseline = clusters(neutral)
    frames = json.loads((root / 'motion-sheet.json').read_text())['frames']
    assert len(frames) == 56, 'Expected 56 transition frames'
    sheet = Image.open(root / 'motion-sheet.png').convert('RGBA')
    for frame in frames:
        box = frame['frame']
        image = sheet.crop((box['x'], box['y'], box['x'] + box['w'], box['y'] + box['h']))
        check_canvas(image, frame['filename'])
        assert clusters(image) == baseline, f"{frame['filename']}: altered feature shape"
        assert frame['duration'] > 0, 'Invalid frame duration'
    print('PASS: 10 poses, 56 frames, symmetric neutral, crisp grid, stable features, no edge clipping')


if __name__ == '__main__':
    main()
