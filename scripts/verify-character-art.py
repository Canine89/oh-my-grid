#!/usr/bin/env python3
"""Check the authored 3×3 face geometry, not merely the cursor's chosen pose name.

python3 scripts/verify-character-art.py [staging-root]
The sign of the diagonal eye line follows the user's head-angle chart.
"""
import argparse
import json
import math
from pathlib import Path

FOLDERS = {"sweater": "girl", "rei": "rei", "cindy": "cindy", "jini": "jini", "toynbee": "toynbee"}
SLOPE_SIGN = {"up-left": -1, "up-right": 1, "down-left": 1, "down-right": -1}


def check(art):
    rig = json.loads((art / "runtime/poses.json").read_text())
    poses = rig["poses"]
    assert len(poses) == 9, f"{art}: nine poses required"
    front = poses["center"]["eyes"]
    front_gap = math.dist(front["left"]["pos"], front["right"]["pos"])
    assert abs(front["left"]["pos"][1] - front["right"]["pos"][1]) < 0.02, f"{art}: tilted front eye line"
    for name, pose in poses.items():
        left, right = pose["eyes"]["left"], pose["eyes"]["right"]
        gap = math.dist(left["pos"], right["pos"])
        assert left["pos"][0] < right["pos"][0], f"{art}/{name}: reversed eyes"
        assert 0.45 < gap / front_gap < 1.15, f"{art}/{name}: inconsistent spacing"
        for eye in (left, right):
            assert all(0.012 < v < 0.25 for v in eye["size"]), f"{art}/{name}: eye detector captured another feature"
        if name in SLOPE_SIGN:
            dy = right["pos"][1] - left["pos"][1]
            assert dy * SLOPE_SIGN[name] > 0.006, f"{art}/{name}: wrong eye-line slope {dy}"
        x, y = pose["node"]
        if "left" in name:
            assert x < -0.05, f"{art}/{name}: face not turned left"
        if "right" in name:
            assert x > 0.05, f"{art}/{name}: face not turned right"
        if "up" in name:
            assert y < -0.05, f"{art}/{name}: face not tilted up"
        if "down" in name:
            assert y > 0.05, f"{art}/{name}: face not tilted down"
        if name in ("up", "down"):
            assert abs(x) < 0.025, f"{art}/{name}: vertical pose drifts sideways"
    print(f"{rig['id']}: all 9 source poses pass pitch, yaw, diagonal eye line, eye size and spacing checks")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("staging_root", nargs="?", type=Path)
    parser.add_argument("--art-dir", action="append", type=Path, help="Validate one new or staged character")
    args = parser.parse_args()
    if args.art_dir and args.staging_root:
        parser.error("Choose a staging root or --art-dir")
    if args.art_dir:
        artwork = args.art_dir
    elif args.staging_root:
        artwork = [args.staging_root / id for id in FOLDERS]
    else:
        artwork = [p.parent for p in sorted(Path("assets").glob("character-gaze-*/character.json"))
                   if json.loads(p.read_text()).get("preserveEyeSpacing", False)]
        assert set(FOLDERS) <= {json.loads((p / "character.json").read_text())["id"] for p in artwork}, "Redrawn characters missing"
    for art in artwork:
        check(art)
