# character-gaze-v1

클레이 캐릭터가 커서를 따라보는 파츠 세트. 앱 연결 전 아트·동작 검증용.

- `head-*.png`, `body.png`: 이미지 모델 원본(1024). 머리는 눈 없는 빈 얼굴 9방향.
- `runtime/`: `scripts/build-character-gaze.py` 결과. 정렬된 머리(512), 얼굴 마스크,
  캐릭터 시트 정면에서 떼어낸 클레이 눈 스프라이트, 포즈별 눈 기준점(`poses.json`).
- `preview.html`: 브라우저에서 바로 열어 커서로 확인. `?look=x,y`, `&from=x,y&frames=n` 으로 정지 화면 점검.

재생성: `scripts/generate-character-gaze.py assets/character-gaze-v1 [파츠...] [--force]`
→ `scripts/build-character-gaze.py assets/character-gaze-v1`

동작(`preview.html` 상단 주석 참고) — 점 눈 캐릭터의 실제 애니메이션 방식을 따른다:
- 피너츠 무비(Blue Sky)처럼 머리는 중간 프레임 없이 포즈를 1프레임 만에 바꿔 끼우고, 바꾸는 순간 깜빡임으로 가린다.
- 눈은 계속 미끄러지지 않고 휙 옮겨간 뒤 멈춘다(dart → hold). 눈이 먼저, 머리는 약 80ms 뒤.
- 얼굴 위 눈 오프셋은 항상 커서 쪽(흰자 없는 눈에서 VOR 식 역방향 보정은 "얼굴과 눈이 따로 논다"로 보여 쓰지 않음).
- 머리 그림은 `eyes-ref/`(이미지 모델이 눈까지 그린 머리)에서 눈을 지워 만든다(확산 인페인팅).
  그래서 검출한 눈 위치·크기·기울기가 그 그림의 앞머리·얼굴과 픽셀 단위로 맞는다.
  원래 눈 없는 `head-*.png` 는 eyes-ref 생성의 입력으로만 쓴다.
- 포즈 간 눈 사이 간격만 구(球) 모델(두 눈 = 머리 구 표면의 고정된 두 점)로 맞춘다. 가운데·기울기는 그림 그대로.
- 머리 포즈는 커서 방향(각도)으로 고른다. 포즈 위치(`node`)는 검출한 눈 한가운데. 눈은 얼굴 마스크 안에만 그려진다.

점검: `preview.html?probe` 는 커서를 원으로 돌린 눈 경로와 계단 응답을 DOM 에 JSON 으로 쓴다
(`--headless --dump-dom` 으로 읽는다).

`diagonals-try1/`: 위아래 기울기가 거의 없던 첫 대각선 포즈(백업).
