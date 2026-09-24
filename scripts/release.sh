#!/usr/bin/env bash
#
# oh-my-grid 배포 빌더 (Sparkle 자동 업데이트 포함).
#
#   ./scripts/release.sh                      # 현재 버전으로 DMG만 빌드(로컬 테스트)
#   ./scripts/release.sh 1.0.1                # 1.0.1 로 올려 DMG+ZIP+appcast 생성 (게시 X)
#   ./scripts/release.sh 1.0.1 --publish      # 위 + appcast 푸시 + GitHub Release 업로드
#   (옵션) --skip-notary                       # 공증 건너뛰고 Developer ID 서명만 (빠른 로컬 테스트)
#
# 하는 일:
#   1) (버전 인자 있으면) project.yml 의 MARKETING_VERSION/CURRENT_PROJECT_VERSION 올림
#   2) project.yml → Xcode 프로젝트 재생성 → Release 빌드
#   3) Developer ID 서명(inside-out) + Apple 공증(notarytool --wait) + 스테이플
#   4) 사람이 받을 DMG(공증·스테이플) + Sparkle 업데이트용 ZIP 패키징
#   5) ZIP 을 EdDSA 개인키(키체인 'oh-my-grid' 계정)로 서명 → appcast.xml 생성
#   6) --publish: 소스 푸시(비공개) → 공개 배포 저장소에 자산 업로드 + appcast 푸시
#
# 🔑 공증 준비물 (1회): Apple Developer Program($99) 멤버십 활성 → 'Developer ID Application'
#    인증서(키체인) + notarytool 프로필. 프로필은 아래로 등록:
#      xcrun notarytool store-credentials "oh-my-opensnap" \
#        --apple-id <id> --team-id <TEAMID> --password <앱별-암호>
#    (프로필명을 바꾸면 OMOG_NOTARY_PROFILE 환경변수로 지정)
#
# ⚠️ 업데이트 서명용 EdDSA 개인키는 이 Mac 의 키체인에 있습니다. 분실하면 더 이상
#    기존 사용자에게 업데이트를 내보낼 수 없으니, 'generate_keys -x' 로 백업해 두세요.

set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

SCHEME="oh-my-grid"
PROJECT="oh-my-grid.xcodeproj"
APP_NAME="oh-my-grid.app"
VOL_NAME="oh-my-grid"
# 소스는 비공개, 배포는 공개 저장소로 나뉜다. Sparkle 이 appcast 를 **익명으로** 받아야
# 하는데 비공개 저장소의 raw/Release 자산은 인증을 요구해 앱 입장에선 404 이기 때문이다.
REPO="Canine89/oh-my-grid"                      # 소스(비공개)
RELEASE_REPO="Canine89/oh-my-grid-releases"     # appcast + 빌드 결과물(공개)
RELEASE_CLONE="$ROOT/build/releases-repo"       # build/ 는 gitignore 대상
DD="$ROOT/build/dd"
DIST="$ROOT/dist"
APPCAST="$ROOT/build/appcast.xml"   # 배포 저장소로 복사해 커밋한다

# --- 인자 파싱: [버전] [--publish] ---
VERSION_ARG=""
PUBLISH=0
SKIP_NOTARY=0
for a in "$@"; do
  case "$a" in
    --publish) PUBLISH=1 ;;
    --skip-notary) SKIP_NOTARY=1 ;;
    *) VERSION_ARG="$a" ;;
  esac
done

if [ "$PUBLISH" = "1" ]; then
  [ -n "$VERSION_ARG" ] || { echo "✗ --publish에는 새 버전 인자가 필요합니다."; exit 1; }
  [ "$SKIP_NOTARY" = "0" ] || { echo "✗ 공증을 생략한 빌드는 게시할 수 없습니다."; exit 1; }
  command -v gh >/dev/null || { echo "✗ GitHub CLI(gh)가 필요합니다."; exit 1; }
  [ -z "$(git status --porcelain)" ] || { echo "✗ 배포할 소스 변경 사항을 먼저 커밋하세요."; exit 1; }
  # Published assets are immutable: never replace bytes used by an existing appcast.
  if gh release view "v$VERSION_ARG" --repo "$RELEASE_REPO" >/dev/null 2>&1; then
    echo "✗ v$VERSION_ARG 릴리스가 이미 있습니다. 새 버전을 사용하세요."
    exit 1
  fi
fi

# --- 1) 버전 올림 (요청 버전이 현재와 다를 때만 → 재실행 시 중복 올림 방지) ---
if [ -n "$VERSION_ARG" ]; then
  CUR_MARKETING=$(grep 'MARKETING_VERSION:' project.yml | grep -oE '"[^"]*"' | tr -d '"' | head -1)
  if [ "$VERSION_ARG" != "$CUR_MARKETING" ]; then
    CUR_BUILD=$(grep 'CURRENT_PROJECT_VERSION:' project.yml | grep -oE '[0-9]+' | head -1)
    NEW_BUILD=$((CUR_BUILD + 1))
    echo "▸ 버전 올림: $CUR_MARKETING → $VERSION_ARG (빌드 $CUR_BUILD → $NEW_BUILD)"
    sed -i '' "s/MARKETING_VERSION: \"[^\"]*\"/MARKETING_VERSION: \"$VERSION_ARG\"/" project.yml
    sed -i '' "s/CURRENT_PROJECT_VERSION: \"[^\"]*\"/CURRENT_PROJECT_VERSION: \"$NEW_BUILD\"/" project.yml
  else
    echo "▸ 버전 동일($VERSION_ARG) → 올림 생략(재빌드)"
  fi
fi

echo "▸ 프로젝트 재생성 (xcodegen)"
command -v xcodegen >/dev/null || { echo "✗ 'brew install xcodegen' 필요"; exit 1; }
xcodegen generate >/dev/null

echo "▸ 회귀 테스트"
./scripts/test.sh
echo "▸ 캐릭터 원본 각도 검증"
python3 scripts/verify-character-art.py

echo "▸ Release 빌드"
rm -rf "$DD" "$DIST"
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$DD" \
  'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO clean build >/dev/null

APP="$DD/Build/Products/Release/$APP_NAME"
[ -d "$APP" ] || { echo "✗ 빌드 결과 앱 없음: $APP"; exit 1; }
python3 scripts/verify-release.py "$APP"

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")"
MINOS="$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" "$APP/Contents/Info.plist")"

# Developer ID 서명 → 공증(notarization) → 스테이플.
#  - Developer ID Application 인증서로 서명하면 고정 Team ID 가 신원이 되어,
#    같은 팀으로 서명한 모든 업데이트에서 TCC(손쉬운 사용) 권한이 유지된다.
#  - 공증에는 하드닝 런타임(--options runtime) + 보안 타임스탬프(--timestamp)가 필수.
#  - Sparkle 의 중첩 코드(XPC/Updater/Autoupdate/framework)를 안쪽→바깥(app) 순서로 서명한다.
#    codesign --deep 재서명에만 기대지 않는다.
DEV_ID="Developer ID Application"
NOTARY_PROFILE="${OMOG_NOTARY_PROFILE:-oh-my-opensnap}"
echo "▸ Developer ID 서명 ($DEV_ID)"
if ! security find-identity -v -p codesigning 2>/dev/null | grep -q "$DEV_ID"; then
  echo "✗ '$DEV_ID' 인증서가 키체인에 없습니다."
  echo "  Apple Developer Program 멤버십 활성 후, Xcode → Settings → Accounts →"
  echo "  Manage Certificates → '+' → 'Developer ID Application' 로 발급하세요."
  exit 1
fi
SIGN=(codesign --force --options runtime --timestamp --sign "$DEV_ID")
SIGN_PRESERVE=(codesign --force --options runtime --timestamp --sign "$DEV_ID" --preserve-metadata=entitlements)
FW="$APP/Contents/Frameworks/Sparkle.framework"
if [ -d "$FW" ]; then
  FWV="$(readlink "$FW/Versions/Current")"
  B="$FW/Versions/$FWV"
  for nested in \
    "$B/XPCServices/Downloader.xpc" \
    "$B/XPCServices/Installer.xpc" \
    "$B/Updater.app"; do
    [ -e "$nested" ] && "${SIGN_PRESERVE[@]}" "$nested"
  done
  [ -e "$B/Autoupdate" ] && "${SIGN[@]}" "$B/Autoupdate"
  [ -e "$B/Sparkle" ] && "${SIGN[@]}" "$B/Sparkle"
  "${SIGN_PRESERVE[@]}" "$FW"
fi
"${SIGN[@]}" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP" >/dev/null && echo "  서명 확인 ✓"

echo "▸ 패키징 (DMG)"
mkdir -p "$DIST"
# 사람이 받는 DMG (드래그-투-Applications)
STAGING="$(mktemp -d)"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"
DMG="$DIST/oh-my-grid-$VERSION.dmg"
hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGING"
"${SIGN[@]}" "$DMG"

if [ "$SKIP_NOTARY" = "0" ]; then
  echo "▸ 공증 제출 (notarytool, 보통 1~5분 소요)"
  if ! xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait; then
    echo "✗ 공증 실패. 원인 보기:"
    echo "    xcrun notarytool history --keychain-profile \"$NOTARY_PROFILE\""
    echo "    xcrun notarytool log <submission-id> --keychain-profile \"$NOTARY_PROFILE\""
    exit 1
  fi
  echo "▸ 스테이플 (DMG + .app)"
  xcrun stapler staple "$DMG"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$DMG" >/dev/null
  xcrun stapler validate "$APP" >/dev/null && echo "  스테이플 확인 ✓"
  spctl -a -vv "$APP"
  spctl -a -vv -t open --context context:primary-signature "$DMG"
else
  echo "▸ 공증 건너뜀(--skip-notary): Developer ID 서명만 (다운로드 시 Gatekeeper 경고 남음)"
fi

# Sparkle 업데이트용 ZIP (공증·스테이플된 앱으로)
ZIP="$DIST/oh-my-grid-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "✅ 빌드 산출물:"
echo "   $DMG"
echo "   $ZIP"

# 버전 인자가 없으면 여기서 끝(로컬 테스트용 DMG만).
if [ -z "$VERSION_ARG" ]; then
  echo
  echo "(버전 인자 없이 실행 → appcast/게시는 건너뜀. 예: ./scripts/release.sh 1.0.1 --publish)"
  exit 0
fi

echo "▸ EdDSA 서명 + appcast.xml 생성"
SIGN_UPDATE="$DD/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
[ -x "$SIGN_UPDATE" ] || { echo "✗ sign_update 도구를 못 찾음 (Sparkle 패키지 해석 필요)"; exit 1; }
# 키체인의 Sparkle 개인키가 앱에 박힌 SUPublicEDKey 와 같은 쌍인지 확인. 다른 앱(opensnap 등)이
# 같은 키체인 계정(ed25519)에 새 키를 만들면 여기서 잡힌다 — 안 맞는 키로 서명하면 모든 기존
# 설치본에서 "improperly signed" 오류가 난다(1.9.1에서 실제 발생).
GENERATE_KEYS="$(dirname "$SIGN_UPDATE")/generate_keys"
EXPECTED_PUB="$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" "$APP/Contents/Info.plist")"
# 기본 'ed25519' 계정은 다른 앱과 공유돼 덮어쓰이기 쉽다(1.9.1 사고, 1.10.0 직전 재발).
# oh-my-grid 전용 계정을 쓴다.
ACCOUNT_ARGS=(--account "${OMOG_SPARKLE_ACCOUNT:-oh-my-grid}")
ACTUAL_PUB="$("$GENERATE_KEYS" -p "${ACCOUNT_ARGS[@]}" 2>/dev/null || true)"
if [ "$EXPECTED_PUB" != "$ACTUAL_PUB" ]; then
  echo "✗ Sparkle 서명키 불일치 — 이 키로 서명하면 기존 설치본이 업데이트를 거부합니다."
  echo "  앱 SUPublicEDKey : $EXPECTED_PUB"
  echo "  키체인 공개키     : ${ACTUAL_PUB:-없음}"
  echo "  → 원래 키를 'generate_keys --account <이름> -f <백업파일>' 로 별도 계정에 넣고"
  echo "    OMOG_SPARKLE_ACCOUNT=<이름> 으로 실행하거나, 키를 교체하려면 project.yml 의 SUPublicEDKey 를 바꾸세요."
  exit 1
fi
SIG_ATTRS="$("$SIGN_UPDATE" "${ACCOUNT_ARGS[@]}" "$ZIP")"
SIGNATURE="$("$SIGN_UPDATE" "${ACCOUNT_ARGS[@]}" -p "$ZIP")"
"$SIGN_UPDATE" "${ACCOUNT_ARGS[@]}" --verify "$ZIP" "$SIGNATURE"
ZIP_URL="https://github.com/$RELEASE_REPO/releases/download/v$VERSION/oh-my-grid-$VERSION.zip"
PUBDATE="$(date -u "+%a, %d %b %Y %H:%M:%S +0000")"

# 릴리스 노트: CHANGELOG.en.md(영어)·CHANGELOG.md(한국어)의 "## <버전>" 섹션을 읽는다.
# 앱 기본 언어가 영어라 appcast 에 두 언어를 xml:lang 으로 넣는다 — Sparkle 이 사용자 언어에 맞는 쪽을 고른다.
NOTES="scripts/release-notes.py"
NOTES_EN_MD="$(python3 "$NOTES" section CHANGELOG.en.md "$VERSION" || true)"
NOTES_KO_MD="$(python3 "$NOTES" section CHANGELOG.md "$VERSION" || true)"
if [ -z "$NOTES_EN_MD" ]; then
  echo "  ⚠️ CHANGELOG.en.md 에 $VERSION 항목이 없어 기본 문구를 씁니다."
  NOTES_EN_MD="- Improvements and bug fixes."
fi
[ -n "$NOTES_KO_MD" ] || NOTES_KO_MD="- 개선 및 버그 수정"
# appcast 용 HTML(굵게·코드·하위 목록 변환, HTML 이스케이프).
NOTES_EN_HTML="$(printf '%s\n' "$NOTES_EN_MD" | python3 "$NOTES" html)"
NOTES_KO_HTML="$(printf '%s\n' "$NOTES_KO_MD" | python3 "$NOTES" html)"

cat > "$APPCAST" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>oh-my-grid</title>
    <link>https://raw.githubusercontent.com/$RELEASE_REPO/main/appcast.xml</link>
    <description>oh-my-grid updates</description>
    <language>en</language>
    <item>
      <title>$VERSION</title>
      <pubDate>$PUBDATE</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MINOS</sparkle:minimumSystemVersion>
      <description xml:lang="en"><![CDATA[<h2>oh-my-grid $VERSION</h2>
$NOTES_EN_HTML]]></description>
      <description xml:lang="ko"><![CDATA[<h2>oh-my-grid $VERSION</h2>
$NOTES_KO_HTML]]></description>
      <enclosure url="$ZIP_URL" type="application/octet-stream" $SIG_ATTRS />
    </item>
  </channel>
</rss>
XML
echo "  appcast.xml 작성 ✓ (버전 $VERSION / build $BUILD)"

if [ "$PUBLISH" = "1" ]; then
  TAG="v$VERSION"
  # Commit only a script-generated version bump; the reviewed app source was committed before the build.
  if ! git diff --quiet -- project.yml; then
    git add project.yml
    git commit -q -m "release: prepare v$VERSION (build $BUILD)"
  fi
  git push
  NOTES_FILE="$DIST/release-notes.md"
  # $NOTES_EN_MD/$NOTES_KO_MD 를 넣어야 해서 heredoc 을 따옴표로 막을 수 없다 →
  # 본문에 백틱을 쓰면 명령으로 실행된다(1.10.0 에서 실제로 단어가 사라졌다).
  cat > "$NOTES_FILE" <<NOTES
$NOTES_EN_MD

Open the downloaded .dmg and drag **oh-my-grid** to the Applications folder.
If it is already installed, the app updates itself.

---

$NOTES_KO_MD

내려받은 .dmg 를 열고 **oh-my-grid** 를 Applications 폴더로 드래그하세요.
이미 설치했다면 앱이 자동으로 업데이트합니다.
NOTES

  # 배포 저장소 준비(없으면 클론, 있으면 최신화)
  if [ -d "$RELEASE_CLONE/.git" ]; then
    git -C "$RELEASE_CLONE" fetch -q origin && git -C "$RELEASE_CLONE" reset -q --hard origin/main
  else
    rm -rf "$RELEASE_CLONE"
    gh repo clone "$RELEASE_REPO" "$RELEASE_CLONE" -- -q
  fi

  echo "▸ 릴리스 자산 업로드 (DMG + ZIP) → $RELEASE_REPO"
  gh release create "$TAG" "$DMG" "$ZIP" --repo "$RELEASE_REPO" --draft \
    --title "oh-my-grid $VERSION" --notes-file "$NOTES_FILE"
  gh release edit "$TAG" --repo "$RELEASE_REPO" --draft=false --latest
  # Only advertise an update after its public download exists.
  curl --fail --location --head --silent --show-error "$ZIP_URL" >/dev/null
  echo "▸ Sparkle appcast 게시"
  cp "$APPCAST" "$RELEASE_CLONE/appcast.xml"
  git -C "$RELEASE_CLONE" add appcast.xml
  git -C "$RELEASE_CLONE" commit -q -m "release: v$VERSION"
  git -C "$RELEASE_CLONE" push -q
  # appcast 가 정말 익명으로 받아지는지 확인한다. 여기서 실패하면 자동 업데이트가 죽는다.
  # raw.githubusercontent 는 최대 5분(max-age=300) 캐시하므로 푸시 직후에는 이전 판이 보인다 → 최대 6분 재시도.
  APPCAST_URL="https://raw.githubusercontent.com/$RELEASE_REPO/main/appcast.xml"
  for attempt in $(seq 1 24); do
    if curl --fail --location --silent --show-error "$APPCAST_URL" \
        | grep -q "<sparkle:shortVersionString>$VERSION<"; then
      break
    fi
    [ "$attempt" = 24 ] && { echo "✗ 공개된 appcast 에서 $VERSION 을 못 찾았습니다"; exit 1; }
    echo "  appcast 캐시 갱신 대기… ($attempt/24)"
    sleep 15
  done
  echo "✅ 게시 완료: $TAG"
else
  echo
  echo "다음 단계(게시): ./scripts/release.sh $VERSION --publish"
fi
