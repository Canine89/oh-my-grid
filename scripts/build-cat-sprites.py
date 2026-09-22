#!/usr/bin/env python3
"""assets/cats-128-dot/ (Aseprite 내보내기) → 그리드 오버레이용 고양이 스프라이트 에셋.

입력
  motion-sheet.png + .json   8방향 × 7프레임 전환 애니메이션(프레임별 duration 포함)
  png/*-dot.png              정적 포즈(졸림 0.5/1/2, 화남)

시트 구조는 JSON 에서 읽는다. 확인된 사실:
  - 모든 시퀀스의 **첫 프레임이 동일**하다 → 중립(정면). 한 번만 내보낸다.
  - 각 시퀀스의 **마지막 프레임 == 해당 방향 정적 포즈**. 따로 내보낼 필요가 없다.
  - 왼쪽 시퀀스가 이미 들어 있어 **좌우 반전이 필요 없다**.

⚠️ 픽셀아트다(반투명 픽셀 0개). 리샘플링하면 뭉개지므로
  - @1x 는 원본 그대로(128px), @2x 는 **정수 2배 nearest** 로만 확대한다.
  - 앱에서도 레이어 크기를 128pt 로 두고 magnificationFilter 를 nearest 로 해야 한다.

사용: python3 scripts/build-cat-sprites.py
"""
import json, os, sys
import numpy as np
from PIL import Image

# 앱은 이제 외곽선 버전(assets/cat-outlined-v9)을 쓴다. 이 스크립트는 옛 cats-128-dot 그림으로
# Resources/Assets.xcassets/Cat 을 덮어써 정적 포즈와 전환 atlas 가 서로 다른 그림이 된다.
if "--legacy-overwrite" not in sys.argv:
    sys.exit("✗ 옛 스프라이트로 현재 고양이 에셋을 덮어씁니다. 정말 필요하면 --legacy-overwrite 를 붙이세요.")

SRC = "assets/cats-128-dot"
OUT = "Resources/Assets.xcassets/Cat"

# 시트의 시퀀스 이름 → 에셋 접두사
DIRECTIONS = {
    "up": "up", "down": "down", "left": "left", "right": "right",
    "up-left": "up-left", "up-right": "up-right",
    "down-left": "down-left", "down-right": "down-right",
}
# 정적 포즈: 원본 파일명 → 에셋 이름
STATIC = {
    "졸림0.5": "cat-doze0",
    "졸림1": "cat-doze1",
    "졸림2": "cat-doze2",
    "화남": "cat-angry",
}
NEUTRAL = "cat-neutral"


def write_imageset(image, name):
    d = os.path.join(OUT, name + ".imageset")
    os.makedirs(d, exist_ok=True)
    for mult in (1, 2):
        # NEAREST 로만 확대한다. LANCZOS 를 쓰면 도트가 흐려진다.
        scaled = image if mult == 1 else image.resize(
            (image.width * 2, image.height * 2), Image.NEAREST)
        scaled.save(os.path.join(d, f"{name}@{mult}x.png"))
    with open(os.path.join(d, "Contents.json"), "w") as f:
        json.dump({"images": [{"filename": f"{name}@{m}x.png", "idiom": "universal",
                               "scale": f"{m}x"} for m in (1, 2)],
                   "info": {"author": "xcode", "version": 1},
                   "properties": {"template-rendering-intent": "original"}}, f, indent=2)


def main():
    meta = json.load(open(os.path.join(SRC, "motion-sheet.json")))
    sheet = Image.open(os.path.join(SRC, "motion-sheet.png")).convert("RGBA")

    seqs = {}
    for f in meta["frames"]:
        key = f["filename"].rsplit(" ", 1)[0].replace(".aseprite", "")
        seqs.setdefault(key, []).append(f)
    unknown = set(seqs) - set(DIRECTIONS)
    if unknown:
        raise SystemExit(f"모르는 시퀀스: {sorted(unknown)} — 시트 구성이 바뀌었는지 확인하세요")
    missing = set(DIRECTIONS) - set(seqs)
    if missing:
        raise SystemExit(f"시퀀스 없음: {sorted(missing)}")

    def cell(entry):
        r = entry["frame"]
        return sheet.crop((r["x"], r["y"], r["x"] + r["w"], r["y"] + r["h"]))

    # 첫 프레임이 정말 모두 같은지 확인하고 중립으로 한 번만 내보낸다.
    firsts = [np.array(cell(v[0])) for v in seqs.values()]
    if not all(np.array_equal(firsts[0], a) for a in firsts[1:]):
        raise SystemExit("시퀀스마다 첫 프레임이 다릅니다 — 중립 프레임 가정이 깨졌습니다")

    size = firsts[0].shape[0]
    if any(np.logical_and(a[..., 3] > 0, a[..., 3] <= 200).any() for a in firsts):
        print("⚠️ 반투명 픽셀이 있습니다 — 픽셀아트 가정(하드 엣지)이 깨졌을 수 있습니다")

    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "Contents.json"), "w") as f:
        json.dump({"info": {"author": "xcode", "version": 1},
                   "properties": {"provides-namespace": False}}, f, indent=2)

    write_imageset(cell(next(iter(seqs.values()))[0]), NEUTRAL)

    # 프레임 1…N-1 만 내보낸다(0 은 중립과 같다). duration 은 Swift 쪽에 넘길 표로 출력.
    timings = {}
    count = 1
    for key, name in DIRECTIONS.items():
        frames = seqs[key]
        for i, entry in enumerate(frames[1:], start=1):
            write_imageset(cell(entry), f"cat-{name}-{i}")
            count += 1
        timings[name] = [e["duration"] for e in frames[1:]]

    for ko, name in STATIC.items():
        path = os.path.join(SRC, "png", f"{ko}-dot.png")
        if not os.path.exists(path):
            raise SystemExit(f"정적 포즈 없음: {path}")
        write_imageset(Image.open(path).convert("RGBA"), name)
        count += 1

    print(f"프레임 {size}×{size}px · 시퀀스 {len(seqs)}개 × {len(next(iter(seqs.values())))}프레임")
    print(f"→ {OUT} 에 {count}개 imageset 생성 (중립 1 + 전환 {len(DIRECTIONS) * 6} + 정적 {len(STATIC)})")

    durations = {tuple(v) for v in timings.values()}
    if len(durations) == 1:
        print(f"   전환 duration(ms): {list(durations)[0]} — 8방향 모두 동일")
    else:
        for k, v in timings.items():
            print(f"   {k}: {v}")

    # 검증: 전환 마지막 프레임들을 겹쳐 찍는다. 8방향이 또렷하게 달라야 정상.
    stack = Image.new("RGBA", (size, size), (255, 255, 255, 255))
    for key in DIRECTIONS:
        layer = cell(seqs[key][-1])
        faded = layer.copy()
        faded.putalpha(layer.getchannel("A").point(lambda v: v // 6))
        stack.alpha_composite(faded)
    stack.resize((size * 3, size * 3), Image.NEAREST).convert("RGB").save("/tmp/cat-align-check.png")
    print("→ /tmp/cat-align-check.png (8방향 최종 프레임 겹침)")


main()
