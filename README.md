# oh-my-grid 🪟

드래그하던 창을 그리드에 맞춰 배치하는 macOS 창 정렬 도구.
메뉴 막대 상주(`LSUIElement`), macOS 26 (Tahoe) 이상, English / 한국어.

> **비공개 저장소 — 1인 버전관리용.**
> 유료 전환(2026-09-21)으로 소스를 비공개로 돌리고 Homebrew 배포를 중단했다.
> 고객이 읽을 문서는 여기가 아니라 판매 사이트에 게시한다.

## 개발

```sh
xcodegen generate     # project.yml → Xcode 프로젝트 생성
./scripts/test.sh     # 회귀 테스트 (Tests/RegressionTests.swift)
```

`Sources/` 구조: `App`(수명주기·메뉴바·업데이터) / `Input`(이벤트 탭·단축키) /
`Grid`(오버레이·세션) / `Window`(AX 배치·크기 고정) / `Geometry`(화면 계산) /
`Settings` / `Onboarding` / `Permissions`.

UI 문자열은 영어로 쓰고 `Resources/Localizable.xcstrings` 에 ko 번역을 같이 넣는다.

## 배포

```sh
./scripts/release.sh                      # 서명·공증 → DMG + 업데이트용 ZIP
./scripts/release.sh <버전>                # 새 버전 패키지 + appcast 생성
./scripts/release.sh <버전> --publish      # 릴리스 게시 + appcast 갱신
```

DMG 설치 + Sparkle 자동 업데이트 방식. 서명에는 Developer ID 인증서(키체인)와
notarytool 프로필이 필요하다 — 자세한 준비물은 `scripts/release.sh` 헤더 주석 참고.

⚠️ **업데이트 경로는 현재 끊겨 있다.** 저장소 비공개 전환으로 `SUFeedURL` 이
404 이고, 유료 첫 배포 전에 키·호스팅을 새로 잡아야 한다 → [TODO.md](TODO.md)

## 문서

| 파일 | 내용 |
|---|---|
| [TODO.md](TODO.md) | 판매 사이트 오픈 시 할 일 |
| [CHANGELOG.md](CHANGELOG.md) | 버전별 변경 사항 |
| [LICENSE](LICENSE) | 독점 라이선스 |
| [PRIVACY.md](PRIVACY.md) | 개인정보 처리방침 (결제 도입 시 갱신 필요) |
| [INSTALL.md](INSTALL.md) | 설치 안내 — 사이트로 이전 예정 |
| [docs/site-copy.md](docs/site-copy.md) | 제품 소개·사용법 (판매 페이지 카피 원본) |

---

© 2026 Golden Rabbit · 문의: hgpark@goldenrabbit.co.kr
