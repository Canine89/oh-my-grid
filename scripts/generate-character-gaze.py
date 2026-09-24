#!/usr/bin/env python3
"""캐릭터 시선 추적용 파츠(머리 방향별·몸통)를 이미지 모델로 생성한다.

사용: scripts/generate-character-gaze.py <출력 디렉터리> <파츠 이름...>
키와 모델은 저장소 루트의 .env(OPENAI_API_KEY, OPENAI_IMAGE_MODEL)에서 읽는다.
이미 있는 파일은 덮어쓰지 않는다(--force 로 재생성).
"""
import base64
import json
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SHEET = ROOT / "assets/app-icon-character/reference-character.png"

CHARACTER = (
    "The character from the attached character sheet: a small soft matte clay/felt figure with a large round "
    "black bob haircut with blunt bangs split into a few chunky locks, a cream-colored face, small round cream ears, "
    "a black hoodie and round cream mitten hands. Keep the exact same clay material, colors, proportions and "
    "soft studio lighting from the sheet."
)
HEAD_ONLY = (
    "Show ONLY the head (hair, face, ears) floating by itself: no neck, no hoodie, no body, no hands. "
    "The face is completely blank: NO eyes, NO mouth, NO nose, NO eyebrows, NO blush, just smooth cream clay skin. "
    "Head centered in the frame, filling about 70% of the canvas height, same size and same head center as the reference. "
    "Fully transparent background, no shadow, no floor, no text."
)

# 방향은 화면(보는 사람) 기준. 이미지 좌표의 왼쪽 = 캐릭터가 화면 왼쪽을 쳐다봄.
TURN = (
    "This is a real 3D rotation of the whole head ball, clearly visible: the blank cream face patch and the bangs "
    "move across the sphere toward that side, the far side of the face gets narrower and the far ear hides behind the "
    "head, the near ear moves toward the center, more black hair shows on the opposite side."
)
DIRECTIONS = {
    "head-left": "Three-quarter view: the head is rotated 40 degrees so the face points toward the LEFT edge of the image.",
    "head-right": "Three-quarter view: the head is rotated 40 degrees so the face points toward the RIGHT edge of the image.",
    "head-up": "The head is tilted back 30 degrees so the face points UP toward the top edge of the image; the face patch moves up on the sphere and the underside of the chin shows, less hair on top visible.",
    "head-down": "The head is tilted forward 30 degrees so the face points DOWN toward the bottom edge of the image; the face patch moves down and gets shorter, much more of the top of the hair is visible.",
    "head-up-left": "Diagonal pose combining BOTH rotations: turned 35 degrees so the face points toward the LEFT edge of the image, AND tilted BACK 25 degrees: the face patch moves UP on the sphere, the chin underside shows, less hair on top. The face must point clearly toward the up-left corner, not just sideways.",
    "head-up-right": "Diagonal pose combining BOTH rotations: turned 35 degrees so the face points toward the RIGHT edge of the image, AND tilted BACK 25 degrees: the face patch moves UP on the sphere, the chin underside shows, less hair on top. The face must point clearly toward the up-right corner, not just sideways.",
    "head-down-left": "Diagonal pose combining BOTH rotations: turned 35 degrees so the face points toward the LEFT edge of the image, AND tilted FORWARD 25 degrees: the face patch moves DOWN on the sphere and gets shorter, much more of the top of the hair shows. The face must point clearly toward the down-left corner, not just sideways.",
    "head-down-right": "Diagonal pose combining BOTH rotations: turned 35 degrees so the face points toward the RIGHT edge of the image, AND tilted FORWARD 25 degrees: the face patch moves DOWN on the sphere and gets shorter, much more of the top of the hair shows. The face must point clearly toward the down-right corner, not just sideways.",
}


def parts(out: Path):
    neutral = out / "head-center.png"
    table = {
        "head-center": (
            [SHEET],
            f"{CHARACTER} Front view, facing the viewer straight on, perfectly symmetric. {HEAD_ONLY}",
        ),
        "body": (
            [SHEET],
            f"{CHARACTER} Show ONLY the body, front view: the black hoodie shoulders with the hood around the neck "
            "opening and the two round cream hands resting in front on an invisible table edge, exactly like the "
            "front view in the sheet. NO head, NO hair, NO face: the neck opening of the hoodie is empty. "
            "Body centered horizontally in the lower half of the canvas. Fully transparent background, no shadow, no text.",
        ),
    }
    for name, direction in DIRECTIONS.items():
        table[name] = (
            [neutral],
            f"Redraw the SAME clay head from the reference image with identical hair shape, size, colors, clay texture "
            f"and lighting, but turned. {direction} {TURN} {HEAD_ONLY}",
        )
    # 눈 위치 기준용: 눈 없는 머리에 눈만 그려 넣게 해서, 그 각도에서 눈이 놓일 자리를 얻는다.
    # 결과 그림은 쓰지 않고 build 단계가 눈 좌표만 검출한다(eyes-ref/).
    for name in ["center", *[n.removeprefix("head-") for n in DIRECTIONS]]:
        table[f"eyes-ref/head-{name}"] = (
            [out / f"head-{name}.png", SHEET],
            "The first image is a blank-faced clay head. Add ONLY its two eyes, exactly in the style of the character "
            "sheet (second image): two tall black glossy clay ovals, no whites, no highlights of other colors. "
            "Place them where this head's eyes naturally sit for its exact angle and tilt: follow the direction the face "
            "is pointing, keep them fully visible below the bangs, and draw the far eye slightly narrower on turned views. "
            "Do not change anything else: same head, hair, ears, size, position, lighting and transparent background. "
            "No mouth, no nose, no blush.",
        )
    return table


def load_env():
    env = {}
    for line in (ROOT / ".env").read_text().splitlines():
        if "=" in line and not line.lstrip().startswith("#"):
            key, value = line.split("=", 1)
            env[key.strip()] = value.strip()
    return env


def generate(env, refs, prompt, dest: Path):
    with tempfile.NamedTemporaryFile(suffix=".json") as resp:
        cmd = [
            "curl", "-sS", "https://api.openai.com/v1/images/edits",
            "-H", f"Authorization: Bearer {env['OPENAI_API_KEY']}",
            "-F", f"model={env['OPENAI_IMAGE_MODEL']}",
            "-F", f"prompt={prompt}",
            "-F", "size=1024x1024",
            "-F", "background=transparent",
            "-F", "output_format=png",
            "-o", resp.name,
        ]
        for ref in refs:
            cmd[5:5] = ["-F", f"image[]=@{ref}"]
        subprocess.run(cmd, check=True)
        data = json.load(open(resp.name))
    if "error" in data:
        raise RuntimeError(f"{dest.name}: {data['error'].get('message')}")
    dest.write_bytes(base64.b64decode(data["data"][0]["b64_json"]))
    return dest


def main():
    args = [a for a in sys.argv[1:] if a != "--force"]
    force = "--force" in sys.argv
    out = Path(args[0]).resolve()
    out.mkdir(parents=True, exist_ok=True)
    table = parts(out)
    names = args[1:] or list(table)
    env = load_env()
    jobs = []
    with ThreadPoolExecutor(max_workers=4) as pool:
        for name in names:
            dest = out / f"{name}.png"
            dest.parent.mkdir(parents=True, exist_ok=True)
            if dest.exists() and not force:
                print(f"skip {dest.name} (exists)")
                continue
            refs, prompt = table[name]
            missing = [r for r in refs if not r.exists()]
            if missing:
                sys.exit(f"{name}: 레퍼런스 없음 {missing[0].name} (head-center 먼저 생성)")
            jobs.append(pool.submit(generate, env, refs, prompt, dest))
        for job in jobs:
            print(job.result())


if __name__ == "__main__":
    main()
