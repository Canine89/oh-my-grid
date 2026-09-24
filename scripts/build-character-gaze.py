#!/usr/bin/env python3
"""생성된 캐릭터 파츠를 런타임용으로 정리한다.

사용: scripts/build-character-gaze.py <아트 디렉터리> [--app <앱 리소스 디렉터리>]
  캐릭터 설정은 <아트 디렉터리>/character.json (방법은 .agents/skills/clay-gaze-character/SKILL.md).
  --app 을 주면 앱 번들용 리소스(Character-<id>-*.png, Character-<id>.json, Characters.json)도 쓴다.
- 배경 잔여물 제거: 알파 마스크의 가장 큰 연결 영역만 남긴다.
- 머리 정렬: 정면 머리와 같은 높이·같은 중심으로 맞춘다(방향마다 생성 크기가 달라서).
- 얼굴 측정: 앞머리 아래 크림색 피부 영역에서 눈 기준점을 잡아 poses.json 에 기록한다.
결과는 <아트 디렉터리>/runtime/ 에 쓴다. 원본은 건드리지 않는다.
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

SIZE = 512


def largest_component(mask: np.ndarray) -> np.ndarray:
    """4-연결 영역 중 가장 큰 것만 True 인 마스크(scipy 없이 BFS)."""
    seen = np.zeros_like(mask, dtype=bool)
    h, w = mask.shape
    best = []
    for y0, x0 in zip(*np.nonzero(mask)):
        if seen[y0, x0]:
            continue
        seen[y0, x0] = True
        stack, comp = [(y0, x0)], []
        while stack:
            y, x = stack.pop()
            comp.append((y, x))
            for ny, nx in ((y + 1, x), (y - 1, x), (y, x + 1), (y, x - 1)):
                if 0 <= ny < h and 0 <= nx < w and mask[ny, nx] and not seen[ny, nx]:
                    seen[ny, nx] = True
                    stack.append((ny, nx))
        if len(comp) > len(best):
            best = comp
    out = np.zeros_like(mask, dtype=bool)
    if best:
        ys, xs = zip(*best)
        out[list(ys), list(xs)] = True
    return out


def dilate(mask: np.ndarray, radius: int) -> np.ndarray:
    im = Image.fromarray(mask.astype(np.uint8) * 255).filter(ImageFilter.MaxFilter(2 * radius + 1))
    return np.asarray(im) > 0


HEAD_HEIGHT = 0.80  # 캔버스 대비 머리 높이
DIRS = {
    "center": (0, 0), "left": (-1, 0), "right": (1, 0), "up": (0, -1), "down": (0, 1),
    "up-left": (-1, -1), "up-right": (1, -1), "down-left": (-1, 1), "down-right": (1, 1),
}


def clean(im: Image.Image) -> Image.Image:
    a = np.asarray(im.convert("RGBA")).copy()
    # 가장자리 반투명 픽셀은 남기되 본체와 떨어진 얼룩은 지운다
    keep = dilate(largest_component(a[..., 3] > 128), 3)
    a[..., 3] = np.where(keep, a[..., 3], 0)
    return Image.fromarray(a)


def normalize_head(im: Image.Image, *others: Image.Image) -> list:
    """정면 머리와 같은 높이·중심으로 맞춘다. others 에는 같은 변환을 그대로 적용한다(눈 기준 그림)."""
    a = np.asarray(im)
    ys, xs = np.nonzero(a[..., 3] > 128)
    top, bottom = ys.min(), ys.max()
    cx = xs.mean()  # 귀가 한쪽만 보이면 bbox 중심이 흔들려서 무게중심을 쓴다
    scale = HEAD_HEIGHT * SIZE / (bottom - top)
    ox = round(SIZE / 2 - cx * scale)
    oy = round((1 - HEAD_HEIGHT) / 2 * SIZE - top * scale)
    result = []
    for src in (im, *others):
        w, h = src.size
        scaled = src.convert("RGBA").resize((round(w * scale), round(h * scale)), Image.LANCZOS)
        out = Image.new("RGBA", (SIZE, SIZE))
        out.alpha_composite(scaled, (max(ox, 0), max(oy, 0)), (max(-ox, 0), max(-oy, 0)))
        result.append(out)
    return result


def extract_eye(sheet: Image.Image, box, pad=10, comp: np.ndarray = None) -> Image.Image:
    """피부 위의 눈을 알파가 있는 스프라이트로 떼어낸다(가장자리 그림자 포함).

    피부색 S 위에 전경 F 가 알파 a 로 얹혔다고 보고, 휘도로 a 를 구한 뒤 F 를 역산한다.
    comp(전체 그림 크기의 눈 마스크, 속눈썹 포함)가 있으면 그것을 눈 몸체로 쓴다.
    """
    x0, y0, x1, y1 = box
    crop = np.asarray(sheet.crop((x0 - pad, y0 - pad, x1 + pad, y1 + pad)).convert("RGB")).astype(float)
    lum = crop @ [0.299, 0.587, 0.114]
    ring = np.ones(lum.shape, bool)
    ring[4:-4, 4:-4] = False
    skin = np.median(crop[ring], axis=0)
    skin_l = skin @ [0.299, 0.587, 0.114]
    if comp is not None:
        core = np.pad(comp, pad)[y0:y1 + 2 * pad, x0:x1 + 2 * pad]
    else:
        core = largest_component(lum < (skin_l + lum.min()) / 2)
    eye_l = np.percentile(lum[core], 20)
    alpha = np.clip((skin_l - lum) / (skin_l - eye_l), 0, 1)
    solid = ~dilate(~core, 1)  # 테두리 1px 안쪽은 완전 불투명(클레이 하이라이트가 비치지 않게)
    alpha[solid] = 1
    alpha[~dilate(core, 4)] = 0  # 눈과 떨어진 피부 결 노이즈 제거
    fg = np.where(alpha[..., None] > 0.02,
                  (crop - (1 - alpha[..., None]) * skin) / np.maximum(alpha[..., None], 0.02), 0)
    rgba = np.dstack([np.clip(fg, 0, 255), alpha * 255]).astype(np.uint8)
    out = Image.fromarray(rgba)
    # 비스듬한 레퍼런스에서 뗀 눈은 기울어 있다 → 세로로 세운다(포즈별 기울기는 런타임이 따로 준다)
    ys, xs = np.nonzero(core)
    vals, vecs = np.linalg.eigh(np.cov(np.vstack([xs - xs.mean(), ys - ys.mean()])))
    major = vecs[:, 1] if vecs[1, 1] >= 0 else -vecs[:, 1]
    tilt = float(np.degrees(np.arctan2(-major[0], major[1])))
    if abs(tilt) > 2:
        out = out.rotate(tilt, resample=Image.BICUBIC, expand=True)
    return out.crop(out.getbbox())


def components(mask: np.ndarray, min_size: int) -> list:
    """크기 순 연결 영역들(min_size 이상)."""
    out, remaining = [], mask.copy()
    while True:
        c = largest_component(remaining)
        if c.sum() < min_size:
            return out
        out.append(c)
        remaining &= ~c


def face_mask(im: Image.Image) -> np.ndarray:
    """피부 영역. 가장 큰 크림색 덩어리 + 안경테 등으로 갈라진 다른 피부 덩어리(안경알 안쪽)."""
    a = np.asarray(im).astype(int)
    r, b, al = a[..., 0], a[..., 2], a[..., 3]
    skin = (al > 200) & (r > 170) & (r - b > 8) & (r - b < 60) & (b < 232)
    parts = components(skin, 150)
    return np.logical_or.reduce(parts) if parts else skin


def find_eye_blobs(ref: Image.Image, lashes: bool = False) -> list:
    """눈을 그려 넣은 머리에서 두 눈의 픽셀 영역(속눈썹 포함).

    눈 = 얼굴 피부(가장 큰 피부 덩어리들)에 둘러싸인 어두운 세로 덩어리. 머리핀·안경테·수염처럼
    피부 밖이거나 가로로 긴 것은 제외한다. 속눈썹이 붙어 뚱뚱해진 덩어리는 가장 어두운 핵으로 모양을 본다.
    """
    a = np.asarray(ref).astype(float)
    lum = a[..., :3] @ [0.299, 0.587, 0.114]
    r, b = a[..., 0], a[..., 2]
    skin = (a[..., 3] > 200) & (r > 170) & (r - b > 8) & (r - b < 60) & (b < 232)
    # 얼굴 = 가장 큰 피부 덩어리를 조금 넓힌 영역의 구멍 메움. 가장자리의 먼 쪽 눈도 들어오고,
    # 머리카락 위의 머리핀 같은 흰·검 장식은 얼굴 밖이라 빠진다.
    # 안경테가 피부를 나누면 안경알 안쪽 피부도 얼굴이다: 가장 큰 덩어리와 가까운(안경테 두께 이내) 조각을 합친다.
    parts = components(skin, 150)
    face = parts[0] if parts else skin
    for part in parts[1:]:
        if (dilate(part, 14) & face).any():
            face = face | part
    face_hull = fill_holes(dilate(face, 6))
    dark = (lum < 90) & (a[..., 3] > 200)
    comps = []
    for c in components(dark & face_hull, 60):
        ring = dilate(c, 3) & ~c
        if skin[ring].mean() < 0.55:
            continue
        ys, xs = np.nonzero(c)
        core = c & (lum < np.percentile(lum[c], 40))
        cy, cx = np.nonzero(core) if core.sum() > 20 else (ys, xs)
        body_h, body_w = cy.max() - cy.min() + 1, cx.max() - cx.min() + 1
        if body_h >= 1.2 * body_w:
            comps.append(c)
    # 가장 큰 두 개를 가로 순서로
    comps = sorted(comps, key=lambda c: -c.sum())[:2]
    if len(comps) < 2:
        raise RuntimeError(f"눈 두 개를 찾지 못했다({len(comps)}개)")
    # 속눈썹이 있는 캐릭터만(character.json "eyelashes": true). 앞머리가 눈 바로 위에 있으면 머리카락 끝을 속눈썹으로 착각한다.
    return [attach_lashes(c, dark) for c in comps] if lashes else comps


def fill_holes(mask: np.ndarray) -> np.ndarray:
    """마스크 안의 구멍(눈·입 자리)을 메운다: 가장자리에서 닿지 않는 바깥 영역을 채운다."""
    outside = np.zeros_like(mask)
    h, w = mask.shape
    stack = [(y, x) for y in (0, h - 1) for x in range(w) if not mask[y, x]] + \
            [(y, x) for x in (0, w - 1) for y in range(h) if not mask[y, x]]
    for y, x in stack:
        outside[y, x] = True
    while stack:
        y, x = stack.pop()
        for ny, nx in ((y + 1, x), (y - 1, x), (y, x + 1), (y, x - 1)):
            if 0 <= ny < h and 0 <= nx < w and not mask[ny, nx] and not outside[ny, nx]:
                outside[ny, nx] = True
                stack.append((ny, nx))
    return ~outside


def attach_lashes(eye: np.ndarray, dark: np.ndarray) -> np.ndarray:
    """눈 위쪽에 붙은 속눈썹 획을 눈에 합친다(눈과 함께 움직이고, 머리 그림에서도 같이 지워진다).

    눈 주변 창 안에서 창 가장자리에 닿지 않는 작은 어두운 조각만 고른다 — 창 밖으로 이어지는 앞머리·안경테는 제외.
    볼 수염·입처럼 눈 아래에 있는 것은 제외한다.
    """
    ys, xs = np.nonzero(eye)
    h = ys.max() - ys.min() + 1
    reach = max(2, round(0.28 * h))
    y0, y1 = max(0, ys.min() - reach - 2), min(eye.shape[0], ys.max() + reach + 3)
    x0, x1 = max(0, xs.min() - reach - 2), min(eye.shape[1], xs.max() + reach + 3)
    near = dilate(eye, reach)[y0:y1, x0:x1]
    window = (dark & ~eye)[y0:y1, x0:x1]
    out = eye.copy()
    for piece in components(window, 3):
        py, px = np.nonzero(piece)
        touches_edge = py.min() == 0 or px.min() == 0 or py.max() == piece.shape[0] - 1 or px.max() == piece.shape[1] - 1
        above = py.mean() + y0 < ys.mean()
        small = piece.sum() < 0.35 * eye.sum()  # 속눈썹 획은 눈보다 훨씬 작다(옆 눈·수염 덩어리 제외)
        if not touches_edge and above and small and (piece & near).any():
            out[y0:y1, x0:x1] |= piece
    return out


def hair_mask(ref: Image.Image, eyes: list) -> np.ndarray:
    """눈을 뺀 어두운 영역(머리카락·안경테·수염 등). 눈 자리를 지울 때 이것들까지 피부색으로 번지지 않게 한다."""
    a = np.asarray(ref).astype(float)
    dark = ((a[..., :3] @ [0.299, 0.587, 0.114]) < 110) & (a[..., 3] > 200)
    return dark & ~dilate(eyes[0] | eyes[1], 2)


def inpaint(im: Image.Image, mask: np.ndarray, iters: int = 600, protect: np.ndarray = None) -> Image.Image:
    """mask 영역을 주변 색으로 메운다(확산). 매끈한 클레이 피부라 눈 자리가 티 나지 않는다.

    머리 윤곽 밖의 투명 픽셀은 색 값이 검정이라 섞으면 얼룩이 생기므로 불투명도로 가중해 평균한다.
    알파는 건드리지 않는다(윤곽선에 걸친 먼 쪽 눈을 지워도 머리 모양이 그대로).
    """
    a = np.asarray(im).astype(float).copy()
    rgb, alpha = a[..., :3], a[..., 3] / 255
    known = np.where(mask, 0.0, alpha)
    if protect is not None:
        known = np.where(protect, 0.0, known)  # 안경테·머리카락 색이 피부 메움에 섞이지 않게
    seed = ~mask & dilate(mask, 3) & (alpha > 0.9) & (known > 0)
    rgb[mask] = rgb[seed].mean(axis=0)
    weight = np.where(mask, 1.0, known)
    for _ in range(iters):
        num = sum(np.roll(rgb * weight[..., None], sh, ax) for sh, ax in ((1, 0), (-1, 0), (1, 1), (-1, 1)))
        den = sum(np.roll(weight, sh, ax) for sh, ax in ((1, 0), (-1, 0), (1, 1), (-1, 1)))
        fill = num / np.maximum(den, 1e-6)[..., None]
        rgb[mask] = fill[mask]
    a[..., :3] = rgb
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))


def detect_eyes(comps: list, sprite_core: dict) -> dict:
    """두 눈 영역의 위치·크기·기울기.

    이미지 모델이 그 각도에 맞게 원근을 넣어 그린다: 먼 쪽 눈은 좁고 얼굴 가장자리 쪽에 붙고,
    대각선에서는 눈선이 얼굴 곡면을 따라 기운다. 그 값을 그대로 런타임 눈 스프라이트에 적용한다.
    """
    eyes = []
    for c in comps[:2]:
        ys, xs = np.nonzero(c)
        mx, my = xs.mean(), ys.mean()
        cov = np.cov(np.vstack([xs - mx, ys - my]))
        vals, vecs = np.linalg.eigh(cov)  # 오름차순: [짧은 축, 긴 축]
        major = vecs[:, 1]
        if major[1] < 0:
            major = -major
        rot = float(np.degrees(np.arctan2(-major[0], major[1])))  # 세로축에서 기운 각(시계 방향 +)
        # 균일한 타원에서 축 방향 분산 = (반지름)²/4 → 지름 = 4·sqrt(분산)
        core_w, core_h = 4 * np.sqrt(vals[0]), 4 * np.sqrt(vals[1])
        eyes.append({
            "x": mx / SIZE, "y": my / SIZE, "rot": rot,
            # 스프라이트는 테두리 그림자까지 포함하므로 검출한 눈 몸체 크기를 스프라이트 크기로 늘린다
            "w": core_w / SIZE * sprite_core["w"], "h": core_h / SIZE * sprite_core["h"],
        })
    left, right = sorted(eyes, key=lambda e: e["x"])
    r4 = lambda v: round(float(v), 4)
    return {
        side: {"pos": [r4(e["x"]), r4(e["y"])], "size": [r4(e["w"]), r4(e["h"])], "rot": round(e["rot"], 1)}
        for side, e in (("left", left), ("right", right))
    }


def sprite_core_ratio(eye: Image.Image) -> dict:
    """스프라이트 전체 크기 / 불투명한 눈 몸체 크기."""
    a = np.asarray(eye)[..., 3] > 230
    ys, xs = np.nonzero(a)
    return {"w": eye.width / (xs.max() - xs.min() + 1), "h": eye.height / (ys.max() - ys.min() + 1)}


# ── 구(球) 눈 모델 ─────────────────────────────────────────────────────
# 포즈마다 이미지 모델이 그린 눈은 간격·크기가 조금씩 달라서(위를 보면 벌어지고, 좌우 대각선이 비대칭)
# 머리를 바꿀 때 눈이 벌어졌다 좁아진다. 머리를 구로 보고 두 눈을 표면의 고정된 두 점으로 둔 뒤,
# 포즈마다 요·피치만 검출한 눈 한가운데 위치에서 역산한다. 간격·먼 쪽 눈 압축·눈선 기울기는 모두 이 모델에서 나온다.
# 좌표: 머리 캔버스 비율, x 오른쪽, y 아래, z 화면 밖(보는 사람 쪽).
SPHERE_CENTER = (0.5, 0.5)  # 머리 높이를 0.1~0.9 로 맞췄으므로 가운데
SPHERE_R = 0.4


def rot(v, yaw, pitch):
    """피치(x 축, 음수 = 위를 봄) 후 요(y 축, 양수 = 화면 오른쪽을 봄)."""
    x, y, z = v
    y, z = y * np.cos(pitch) + z * np.sin(pitch), -y * np.sin(pitch) + z * np.cos(pitch)
    x, z = x * np.cos(yaw) + z * np.sin(yaw), -x * np.sin(yaw) + z * np.cos(yaw)
    return np.array([x, y, z])


def fit_sphere(center_eyes: dict) -> dict:
    """정면 포즈의 두 눈으로 눈의 위도(φ)·경도(±λ)와 기본 크기를 정한다."""
    (lx, ly), (rx, ry) = center_eyes["left"]["pos"], center_eyes["right"]["pos"]
    my = (ly + ry) / 2 - SPHERE_CENTER[1]
    phi = np.arcsin(my / SPHERE_R)
    lam = np.arcsin((rx - lx) / 2 / (SPHERE_R * np.cos(phi)))
    w = np.mean([center_eyes[s]["size"][0] for s in ("left", "right")])
    h = np.mean([center_eyes[s]["size"][1] for s in ("left", "right")])
    # 정면에서도 표면이 비스듬해 폭은 cosλ, 높이는 cosφ 만큼 줄어 보인다 → 표면 위 실제 크기로 되돌린다
    return {"R": SPHERE_R, "center": list(SPHERE_CENTER), "phi": float(phi), "lam": float(lam),
            "w": float(w / np.cos(lam)), "h": float(h / np.cos(phi))}


def eye_point(sp, side, dlam=0.0, dphi=0.0):
    lam, phi = sp["lam"] * side + dlam, sp["phi"] + dphi
    return sp["R"] * np.array([np.sin(lam) * np.cos(phi), np.sin(phi), np.cos(lam) * np.cos(phi)])


def mid_point(sp):
    return sp["R"] * np.array([0.0, np.sin(sp["phi"]), np.cos(sp["phi"])])


def solve_angles(sp, node) -> tuple:
    """눈 한가운데의 화면 변위(node)가 되도록 하는 요·피치(격자 탐색 후 다듬기)."""
    base = rot(mid_point(sp), 0, 0)[:2]
    target = base + np.array(node)
    best = (1e9, 0.0, 0.0)
    for step, span in ((np.radians(2), np.radians(80)), (np.radians(0.1), np.radians(3))):
        c = (best[1], best[2])
        for yaw in np.arange(c[0] - span, c[0] + span + 1e-9, step):
            for pitch in np.arange(c[1] - span, c[1] + span + 1e-9, step):
                e = np.sum((rot(mid_point(sp), yaw, pitch)[:2] - target) ** 2)
                if e < best[0]:
                    best = (e, yaw, pitch)
    return float(best[1]), float(best[2])


def model_eyes(sp, yaw, pitch):
    """구 모델로 계산한 두 눈(검증용 출력)."""
    out = {}
    for name, side in (("left", -1), ("right", 1)):
        p = rot(eye_point(sp, side), yaw, pitch)
        out[name] = [round(float(p[0] + sp["center"][0]), 4), round(float(p[1] + sp["center"][1]), 4)]
    return out


def main():
    art = Path(sys.argv[1]).resolve()
    out = art / "runtime"
    out.mkdir(exist_ok=True)
    config = json.loads((art / "character.json").read_text())
    # 눈은 머리와 따로 움직이도록 레퍼런스에서 떼어낸 클레이 눈 스프라이트를 쓴다.
    # 레퍼런스에 얼굴이 여럿이면(캐릭터 시트) eyeBoxes 로 정면 눈 위치를 지정하고, 아니면 자동으로 찾는다.
    # 기본은 모델이 그린 정면 얼굴(eyes-ref/head-center)에서 뗀다: 모든 포즈와 같은 그림체이고, 전신 레퍼런스의
    # 손·옷 무늬에 속지 않으며, 눈 감은 표정의 레퍼런스도 처리된다. eyeSource: "reference" 면 레퍼런스에서 뗀다.
    if config.get("eyeSource") == "reference" or config.get("eyeBoxes"):  # eyeBoxes 는 레퍼런스 좌표
        sheet = Image.open((art / config["reference"]).resolve()).convert("RGBA")
    else:
        sheet = normalize_head(clean(Image.open(art / "eyes-ref/head-center.png")))[0]
    boxes = config.get("eyeBoxes")
    if boxes:
        eyes = {side: extract_eye(sheet, tuple(box)) for side, box in boxes.items()}
    else:
        found = sorted(find_eye_blobs(sheet, lashes=config.get("eyelashes", False)), key=lambda c: np.nonzero(c)[1].mean())
        eyes = {}
        for side, c in zip(("left", "right"), found):
            ys, xs = np.nonzero(c)
            box = (int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1)
            eyes[side] = extract_eye(sheet, box, comp=c)
            print(f"레퍼런스 {side} 눈:", box)
    for side, eye in eyes.items():
        eye.save(out / f"eye-{side}.png")
    core = {k: np.mean([sprite_core_ratio(e)[k] for e in eyes.values()]) for k in ("w", "h")}
    poses = {}
    for name, (dx, dy) in DIRS.items():
        # 머리 그림은 눈을 그려 넣은 그림에서 눈을 지워 만든다. 원래 눈 없는 머리를 쓰면 이미지 모델이 다시 그리며
        # 앞머리 모양이 조금 달라져서, 잰 눈 위치가 다른 앞머리 밑으로 들어가 잘린다(특히 먼 쪽 눈).
        ref = normalize_head(clean(Image.open(art / "eyes-ref" / f"head-{name}.png")))[0]
        comps = find_eye_blobs(ref, lashes=config.get("eyelashes", False))
        # 클레이 눈은 피부에 옅은 그림자 테두리를 남기므로 넉넉히(8px) 지운다. 좁으면 눈 자리가 보조개처럼 남는다.
        # 얼굴 가장자리에 붙은 먼 쪽 눈은 머리카락 쪽으로 번진 어두운 가장자리도 함께 지운다.
        protect = hair_mask(ref, comps)
        erase = dilate(comps[0] | comps[1], 8) & ~protect
        head = inpaint(ref, erase, protect=protect)
        head.save(out / f"head-{name}.png")
        face = face_mask(head)
        # 눈은 이 마스크 안에만 그린다: 고개를 숙이거나 돌리면 앞머리·볼 뒤로 자연스럽게 가려진다
        mask = Image.fromarray(dilate(face, 2).astype(np.uint8) * 255).filter(ImageFilter.GaussianBlur(1))
        Image.merge("RGBA", [mask, mask, mask, mask]).save(out / f"face-{name}.png")
        poses[name] = {"dir": [dx, dy], "eyes": detect_eyes(comps, core)}
    # 포즈의 실제 방향: 이름표(dir)가 아니라 그림에서 잰 눈 한가운데의 위치를 쓴다.
    mid = lambda e: ((e["left"]["pos"][0] + e["right"]["pos"][0]) / 2, (e["left"]["pos"][1] + e["right"]["pos"][1]) / 2)
    cx, cy = mid(poses["center"]["eyes"])
    for pose in poses.values():
        mx, my = mid(pose["eyes"])
        pose["node"] = [round(mx - cx, 4), round(my - cy, 4)]
    sphere = fit_sphere(poses["center"]["eyes"])
    for pose in poses.values():
        yaw, pitch = solve_angles(sphere, pose["node"])
        pose["yaw"], pose["pitch"] = round(yaw, 4), round(pitch, 4)
        # 눈 위치·크기·기울기는 그 포즈 그림에 이미지 모델이 그린 눈을 그대로 쓴다(구 모델로 통째로 다시 계산하면
        # 그림과 어긋나 눈이 앞머리로 떠오른다). 구 모델은 포즈 간 눈 사이 간격을 맞추는 데만 쓴다:
        # 두 눈의 가운데와 눈선 방향은 그대로 두고 간격만 모델 값으로 늘리거나 줄인다.
        e, m = pose["eyes"], model_eyes(sphere, yaw, pitch)
        L, R = np.array(e["left"]["pos"]), np.array(e["right"]["pos"])
        gap_det = np.hypot(*(R - L))
        gap_mod = np.hypot(*(np.array(m["right"]) - m["left"]))
        mid, half = (L + R) / 2, (R - L) / 2 * gap_mod / gap_det
        e["left"]["pos"] = [round(float(v), 4) for v in mid - half]
        e["right"]["pos"] = [round(float(v), 4) for v in mid + half]
        e["gapScale"] = round(float(gap_mod / gap_det), 3)
    rig = {"id": config["id"], "name": config["name"], "layout": config["layout"], "poses": poses, "sphere": {k: (round(v, 5) if isinstance(v, float) else v) for k, v in sphere.items()}}
    text = json.dumps(rig, indent=2, ensure_ascii=False)
    (out / "poses.json").write_text(text + "\n")
    # file:// 로 연 미리보기에서도 읽히도록 스크립트 형태로도 둔다
    (out / "poses.js").write_text(f"window.RIG = {text};\n")
    print("sphere", rig["sphere"], f"λ={np.degrees(sphere['lam']):.1f}° φ={np.degrees(sphere['phi']):.1f}°")
    for name, pose in poses.items():
        e = pose["eyes"]
        gap = np.hypot(*(np.array(e["right"]["pos"]) - e["left"]["pos"]))
        print(f"{name:11s} yaw={np.degrees(pose['yaw']):6.1f}° pitch={np.degrees(pose['pitch']):6.1f}°  "
              f"간격 {gap:.3f} (검출 대비 ×{e['gapScale']})")


def export_app(art: Path, dest: Path, size: int = 256):
    """앱 번들용. 번들에서 이름으로 찾으므로 Character-<id>- 접두사를 붙이고, 작게 표시하니 256px 로 줄인다.
    Characters.json 에 캐릭터 순서(메뉴 순서)를 모아 둔다."""
    runtime = art / "runtime"
    config = json.loads((art / "character.json").read_text())
    cid = config["id"]
    dest.mkdir(parents=True, exist_ok=True)
    for old in dest.glob(f"Character-{cid}-*"):
        old.unlink()
    rig = json.loads((runtime / "poses.json").read_text())
    for name in rig["poses"]:
        for kind, label in (("head", "Head"), ("face", "Face")):
            Image.open(runtime / f"{kind}-{name}.png").resize((size, size), Image.LANCZOS) \
                .save(dest / f"Character-{cid}-{label}-{name}.png")
    for side in ("left", "right"):
        Image.open(runtime / f"eye-{side}.png").save(dest / f"Character-{cid}-Eye-{side}.png")
    slim = {"id": cid, "name": config["name"], "layout": config["layout"],
            "poses": {n: {"node": p["node"], "eyes": {s: p["eyes"][s] for s in ("left", "right")}}
                      for n, p in rig["poses"].items()}}
    (dest / f"Character-{cid}.json").write_text(json.dumps(slim, ensure_ascii=False, indent=1) + "\n")
    manifest = dest / "Characters.json"
    order = json.loads(manifest.read_text())["order"] if manifest.exists() else []
    if cid not in order:
        order.append(cid)
    manifest.write_text(json.dumps({"order": order}, indent=1) + "\n")
    print("앱 리소스:", dest, cid)


if __name__ == "__main__":
    if "--app" in sys.argv:
        i = sys.argv.index("--app")
        app_dest = Path(sys.argv[i + 1]).resolve()
        del sys.argv[i:i + 2]
        main()
        export_app(Path(sys.argv[1]).resolve(), app_dest)
    else:
        main()
