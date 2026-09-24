#!/usr/bin/env python3
"""Pack a generated 3×3 head atlas into separate source sprites, without redrawing pixels.

Usage: python3 scripts/import-character-atlas.py ATLAS ORIGINAL_ART STAGING_ART
The atlas order is up-left/up/up-right, left/center/right, down-left/down/down-right.
Find transparent gutters near thirds, since generated sheets do not have exact cell boundaries.
Build and inspect STAGING_ART before replacing the live character assets.
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image


def cuts(profile):
    size = len(profile)
    result = [0]
    for fraction in (1 / 3, 2 / 3):
        lo, hi = round(size * (fraction - 0.09)), round(size * (fraction + 0.09))
        candidates = np.arange(lo, hi)
        # Prefer the closest clear gutter, tolerating isolated transparent-edge speckles.
        score = profile[lo:hi] + np.abs(candidates - size * fraction) * 0.0001
        cut = int(candidates[np.argmin(score)])
        if profile[cut] > profile.max() * 0.04:
            raise ValueError("No clear atlas gutter; inspect the generated sheet")
        result.append(cut)
    return result + [size]


def main():
    atlas, original, staging = map(Path, sys.argv[1:4])
    im = Image.open(atlas).convert("RGBA")
    opaque = np.asarray(im)[..., 3] > 200
    rows = cuts(opaque.sum(axis=1))
    names = [("up-left", "up", "up-right"), ("left", "center", "right"),
             ("down-left", "down", "down-right")]
    (staging / "eyes-ref").mkdir(parents=True, exist_ok=True)
    manifest = {}
    for row, row_names in enumerate(names):
        columns = cuts(opaque[rows[row]:rows[row + 1]].sum(axis=0))
        for col, name in enumerate(row_names):
            box = (columns[col], rows[row], columns[col + 1], rows[row + 1])
            sprite = im.crop(box)
            side = max(sprite.size)
            square = Image.new("RGBA", (side, side))
            square.alpha_composite(sprite, ((side - sprite.width) // 2, (side - sprite.height) // 2))
            square.save(staging / "eyes-ref" / f"head-{name}.png")
            manifest[name] = list(box)
    config = json.loads((original / "character.json").read_text())
    config["reference"] = str((original / config["reference"]).resolve())
    config["mirrorLeft"] = False
    config["preserveEyeSpacing"] = True
    config["poseGuide"] = True
    config["sourceAtlas"] = str(atlas.resolve())
    (staging / "character.json").write_text(json.dumps(config, indent=2, ensure_ascii=False) + "\n")
    (staging / "atlas-cells.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(staging, manifest)


if __name__ == "__main__":
    main()
