#!/usr/bin/env python3
"""레거시 캐릭터용 생성기. 새/재제작 캐릭터는 프로젝트 스킬의 승인된 3×3 atlas 제작 방식을 쓴다.

사용: scripts/generate-character-gaze.py <아트 디렉터리> [파츠 이름...] [--force]
  파츠를 생략하면 순서대로 전부 만든다: head-center → 8방향 머리 → eyes-ref/*.
  (몸통 body 는 앱이 얼굴만 띄우므로 기본에서 뺐다. 필요하면 파츠 이름으로 직접 요청한다.)
캐릭터마다 <아트 디렉터리>/character.json 에 레퍼런스·외형·얼굴·몸통 설명을 둔다
(작성법은 .agents/skills/clay-gaze-character/SKILL.md).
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

HEAD_ONLY = (
    "Show ONLY the head (hair, face, ears) floating by itself: absolutely NO neck (the head ends at the jaw and "
    "chin, even when tilted back), no clothes, no body, no hands. "
    "The face is completely blank: NO eyes, NO mouth, NO nose, NO eyebrows, NO blush, just smooth clay skin. "
    "Head centered in the frame, filling about 70% of the canvas height, same size and same head center as the reference. "
    "Fully transparent background, no shadow, no floor, no text."
)

# 방향은 화면(보는 사람) 기준. 이미지 좌표의 왼쪽 = 캐릭터가 화면 왼쪽을 쳐다봄.
TURN = (
    "This is a real 3D rotation of the whole head ball, clearly visible: the blank cream face patch and the bangs "
    "move across the sphere toward that side, the far side of the face gets narrower and the far ear hides behind the "
    "head, the near ear moves toward the center, more hair shows on the opposite side."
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


def load_config(out: Path) -> dict:
    config = json.loads((out / "character.json").read_text())
    config["reference_path"] = (out / config["reference"]).resolve()
    return config


def parts(out: Path, config: dict):
    sheet, character = config["reference_path"], config["description"]
    neutral = out / "head-center.png"
    table = {
        "head-center": (
            [sheet],
            f"{character} Front view, facing the viewer straight on, perfectly symmetric. {HEAD_ONLY}",
        ),
        "body": (
            [sheet],
            f"{character} {config.get('body', 'Show ONLY the upper body, front view.')} NO head, NO hair, NO face: the neck opening is empty. "
            "Body centered horizontally in the lower half of the canvas. Fully transparent background, no shadow, no text.",
        ),
    }
    # 포즈 가이드: assets/pose-guide/head-<방향>.png (사용자가 준 3×3 머리 각도표를 자른 선화).
    # 가이드 없이 글로만 지시하면 모델이 특히 왼쪽으로 덜 돌려(16~25°) 눈 간격이 벌어져 보였다.
    guides = ROOT / "assets/pose-guide"
    use_guide = config.get("poseGuide", True)
    for name, direction in DIRECTIONS.items():
        guide = guides / f"{name}.png"
        if use_guide and guide.exists():
            table[name] = (
                [neutral, guide],
                "Redraw the SAME clay head from the FIRST image (identical hair shape, size, colors, clay texture and "
                "lighting) in the exact head angle of the SECOND image. The second image is a line-drawing head-angle "
                "chart: copy ONLY its rotation and tilt — where the face centre, eye line, ear and jaw sit on the head "
                "tells how far it is turned and tilted. Do not copy its bald head, neck, line style or face. "
                f"{direction} {HEAD_ONLY}",
            )
        else:
            table[name] = (
                [neutral],
                f"Redraw the SAME clay head from the reference image with identical hair shape, size, colors, clay texture "
                f"and lighting, but turned. {direction} {TURN} {HEAD_ONLY}",
            )


    # 눈 위치 기준용: 눈 없는 머리에 얼굴(눈과 캐릭터의 다른 얼굴 요소)을 그려 넣게 해서, 그 각도에서 눈이 놓일
    # 자리·크기·기울기를 얻는다. build 단계가 이 그림에서 눈만 지워 실제 머리 그림으로 쓴다
    # (입·볼터치 같은 나머지 얼굴 요소는 머리에 남아 머리와 함께 움직인다).
    for name in ["center", *[n.removeprefix("head-") for n in DIRECTIONS]]:
        guide = guides / f"head-{name}.png"
        eye_guide = (" The THIRD image is a head-angle chart for this exact angle: place the eyes where its eyes sit "
                     "relative to the face (the far eye closer to the edge of the face and narrower, both on the "
                     "same curved eye line)." if use_guide and guide.exists() else "")
        table[f"eyes-ref/head-{name}"] = (
            [out / f"head-{name}.png", sheet] + ([guide] if eye_guide else []),
            "Edit the FIRST image: it is a blank-faced clay head, and the output must be that same single floating head "
            "(never a full body, never the second image's pose or clothes). The second image is only a style guide for "
            f"the face. Add ONLY the face to the head: {config['face']} "
            "Place the features where they naturally sit for this head's exact angle and tilt: follow the direction the "
            "face is pointing, keep the eyes fully visible below the bangs, and draw the far eye slightly narrower on "
            "turned views. Do not change anything else: same head, hair, ears, size, position, lighting and transparent "
            "background." + eye_guide,
        )
    return table


# 서로 의존하므로 단계별로 만든다(방향 머리는 정면 머리를, 눈 기준 그림은 그 방향 머리를 입력으로 쓴다).
LEFT = ("left", "up-left", "down-left")
ALL_DIRS = ("left", "right", "up", "down", "up-left", "up-right", "down-left", "down-right")


def stages(config):
    mirror = config.get("mirrorLeft", False)
    dirs = [d for d in ALL_DIRS if not (mirror and d in LEFT)]
    out = [["head-center"], [f"head-{d}" for d in dirs], [f"eyes-ref/head-{n}" for n in ["center", *dirs]]]
    if mirror:
        out.append("mirror")
    return out


def make_mirrors(out: Path):
    """왼쪽 계열 = 오른쪽 계열의 좌우 반전(머리·eyes-ref 모두)."""
    from PIL import Image, ImageOps
    for left in LEFT:
        right = left.replace("left", "right")
        for sub in ("", "eyes-ref/"):
            src = out / f"{sub}head-{right}.png"
            if src.exists():
                ImageOps.mirror(Image.open(src)).save(out / f"{sub}head-{left}.png")
                print(f"mirror {sub}head-{right} → {sub}head-{left}")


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
    config = load_config(out)
    if config.get("preserveEyeSpacing", True):
        sys.exit("이 캐릭터는 승인된 atlas 제작 방식을 사용합니다. "
                 ".agents/skills/clay-gaze-character/SKILL.md를 따라 atlas/개별 포즈를 생성하고 "
                 "import-character-atlas.py와 build-character-gaze.py로 가져오세요.")
    table = parts(out, config)
    # 파츠를 지정하면 그것만(단, 반전 대상인 왼쪽 파츠는 반전으로 처리한다). "mirror" 로 반전만 다시 할 수 있다.
    if args[1:]:
        wanted = args[1:]
        mirrored = config.get("mirrorLeft", False) and any(
            a == "mirror" or a.removeprefix("eyes-ref/").removeprefix("head-") in LEFT for a in wanted)
        todo = [[a for a in wanted if a != "mirror" and not (config.get("mirrorLeft", False)
                 and a.removeprefix("eyes-ref/").removeprefix("head-") in LEFT)]]
        if mirrored:
            todo.append("mirror")
    else:
        todo = stages(config)
    env = load_env()
    for names in todo:
        if names == "mirror":
            make_mirrors(out)
            continue
        jobs = []
        with ThreadPoolExecutor(max_workers=4) as pool:
            for name in names:
                dest = out / f"{name}.png"
                dest.parent.mkdir(parents=True, exist_ok=True)
                if dest.exists() and not force:
                    print(f"skip {name} (exists)")
                    continue
                refs, prompt = table[name]
                missing = [r for r in refs if not r.exists()]
                if missing:
                    sys.exit(f"{name}: 레퍼런스 없음 {missing[0].name} (앞 단계를 먼저 생성)")
                jobs.append((name, pool.submit(generate_retry, env, refs, prompt, dest)))
            for name, job in jobs:
                print(job.result())


def generate_retry(env, refs, prompt, dest, attempts=3):
    """이미지 API 는 가끔 일시적 서버 오류를 낸다 → 몇 번 다시 시도한다."""
    for i in range(attempts):
        try:
            return generate(env, refs, prompt, dest)
        except RuntimeError as e:
            if i == attempts - 1:
                raise
            print(f"retry {dest.name}: {e}")


if __name__ == "__main__":
    main()
