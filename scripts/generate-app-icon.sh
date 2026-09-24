#!/usr/bin/env bash
# 캐릭터 레퍼런스 이미지를 바탕으로 앱 아이콘 후보를 생성한다.
# 사용: scripts/generate-app-icon.sh [변형 이름] [추가 프롬프트]
# 키와 모델은 저장소 루트의 .env(OPENAI_API_KEY, OPENAI_IMAGE_MODEL)에서 읽는다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
set -a; source "$ROOT/.env"; set +a

OUT_DIR="$ROOT/assets/app-icon-character"
REF="$OUT_DIR/reference-character.png"
NAME="${1:-candidate}"
EXTRA="${2:-}"

PROMPT="macOS app icon for 'oh-my-grid', a window-tiling utility that snaps windows into a grid.
Use the attached character sheet as the mascot: a small clay/felt figure with a large round black bob haircut with blunt bangs,
cream-colored face with two tall black oval eyes (no mouth), small round cream ears, black hoodie, round cream hands.
Keep the same soft matte clay material, proportions, and minimal face exactly.
Composition: the character's head and shoulders, front view, peeking over / resting its hands on the edge of a glossy
rounded-square icon plate that shows a glowing blue-violet window grid (tiles of frosted glass, one larger highlighted window).
Apple macOS Big Sur+ icon style: rounded-square (squircle) plate, soft studio lighting, subtle depth and shadow,
centered, readable at small sizes, no text, no letters. Fully transparent background (alpha) outside the icon; do not draw a checkerboard.
$EXTRA"

mkdir -p "$OUT_DIR"
RESP="$(mktemp)"
trap 'rm -f "$RESP"' EXIT

curl -sS https://api.openai.com/v1/images/edits \
  -H "Authorization: Bearer $OPENAI_API_KEY" \
  -F "model=$OPENAI_IMAGE_MODEL" \
  -F "image[]=@$REF" \
  -F "prompt=$PROMPT" \
  -F "size=1024x1024" \
  -F "n=1" \
  -F "background=transparent" \
  -F "output_format=png" \
  -o "$RESP"

python3 - "$RESP" "$OUT_DIR/$NAME.png" <<'PY'
import base64, json, sys
data = json.load(open(sys.argv[1]))
if "error" in data:
    sys.exit(f"API 오류: {data['error'].get('message')}")
open(sys.argv[2], "wb").write(base64.b64decode(data["data"][0]["b64_json"]))
print(sys.argv[2])
PY
