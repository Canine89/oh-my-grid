# character-gaze-girl

그리드 중앙 캐릭터 에셋(sweater / 스웨터 소녀).
만드는 방법·파일 설명·검증 절차는 [.agents/skills/clay-gaze-character/SKILL.md](../../.agents/skills/clay-gaze-character/SKILL.md).

- `character.json`: 레퍼런스·외형·얼굴·배치 설정
- `head-*.png`: 눈 없는 머리(이미지 모델 원본, eyes-ref 생성의 입력)
- `eyes-ref/`: 얼굴을 그려 넣은 머리 — 여기서 눈을 재고 지워 실제 머리 그림을 만든다
- `runtime/`: 빌드 결과(정렬된 머리, 얼굴 마스크, 눈 스프라이트, poses.json/js)
- 테스트: `assets/character-preview.html?char=sweater`
