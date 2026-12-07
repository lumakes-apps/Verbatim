#!/bin/zsh
# 打包要發布的版本：通用版（Apple Silicon + Intel）的 Verbatim.app → DMG → Sparkle 的 appcast.xml。
#
#   1. 改 project.yml 的 CFBundleShortVersionString，寫好 docs/release-notes/<版本>.md，commit
#   2. ./scripts/release.sh        建置、打包 dist/Verbatim-<版本>.dmg，更新 repo 根目錄的 appcast.xml
#   3. ./scripts/publish.sh        上傳到 GitHub Releases，再推送 appcast.xml（App 才會看到新版）
#
# 組建編號（CFBundleVersion）用 commit 數，每次發布都會變大，Sparkle 靠它判斷新舊。
# appcast 用鑰匙圈裡的 Sparkle 私鑰（EdDSA，帳號 verbatim，和 Tote 的分開）簽章；換電腦發布前要先把私鑰搬過去（見 README 的「發布新版本」）。
#
# 目前沒有 Developer ID 憑證，App 是 ad-hoc 簽章、沒有公證：第一次下載的人要到
# 「系統設定 → 隱私權與安全性」按「仍要打開」。之後透過 Sparkle 更新不用再做一次。
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -n "$(git status --porcelain)" ]]; then
  echo "還有沒 commit 的修改，先 commit 再打包，發布的檔案才對得上原始碼。" >&2
  exit 1
fi

version=$(grep -E '^\s+CFBundleShortVersionString:' project.yml | sed -E 's/.*"(.*)".*/\1/')
build=$(git rev-list --count HEAD)
notes="docs/release-notes/$version.md"
if [[ ! -f "$notes" ]]; then
  echo "找不到更新說明 $notes：GitHub Release 和 App 內的更新視窗都會用到它。" >&2
  exit 1
fi
if git rev-parse -q --verify "refs/tags/v$version" >/dev/null; then
  echo "v$version 已經發布過了，先改 project.yml 的版本號。" >&2
  exit 1
fi

xcodegen generate --quiet

# 用獨立的建置資料夾，不和 install.sh 的 build/ 共用，每次從乾淨的狀態建置
rm -rf build-release
xcodebuild -project Verbatim.xcodeproj -scheme Verbatim -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build-release \
  ONLY_ACTIVE_ARCH=NO CURRENT_PROJECT_VERSION="$build" build -quiet

app=build-release/Build/Products/Release/Verbatim.app
echo "Verbatim $version（$build）：$(lipo -archs "$app/Contents/MacOS/Verbatim")"
codesign --verify --deep --strict "$app"

# DMG：打開後看到 Verbatim.app 和「應用程式」捷徑，拖過去就裝好
mkdir -p dist
staging=$(mktemp -d)
ditto "$app" "$staging/Verbatim.app"
ln -s /Applications "$staging/Applications"
dmg="dist/Verbatim-$version.dmg"
rm -f "$dmg"
hdiutil create -volname "Verbatim $version" -srcfolder "$staging" -fs HFS+ -format UDZO -quiet "$dmg"
rm -rf "$staging"
shasum -a 256 "$dmg" | tee "$dmg.sha256"

# appcast：只放最新一版就夠了（Sparkle 只需要知道最新的是哪個）。
# 放進暫存資料夾的 DMG 和同名的 .md 會被讀出版本、簽章、嵌入更新說明
feed=$(mktemp -d)
cp "$dmg" "$feed/"
cp "$notes" "$feed/Verbatim-$version.md"
build-release/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast "$feed" \
  --account verbatim \
  --download-url-prefix "https://github.com/lumakes-apps/Verbatim/releases/download/v$version/" \
  --link "https://github.com/lumakes-apps/Verbatim" \
  --full-release-notes-url "https://github.com/lumakes-apps/Verbatim/releases" \
  --embed-release-notes
cp "$feed/appcast.xml" appcast.xml
rm -rf "$feed"

echo "完成：$dmg，appcast.xml 已更新。確認沒問題後執行 ./scripts/publish.sh 發布。"
