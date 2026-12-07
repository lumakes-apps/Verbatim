#!/bin/zsh
# 把 release.sh 打包好的版本發布出去：
#   1. 建立 v<版本> 標籤，上傳 DMG 到 GitHub Releases（說明用 docs/release-notes/<版本>.md）
#   2. commit 並推送 appcast.xml
#
# 順序很重要：appcast 一推上去，已安裝的 Verbatim 就會去下載 DMG，所以 DMG 要先在 Releases 上。
#
#   ./scripts/publish.sh               發布成 Pre-release（還沒公證的版本）
#   ./scripts/publish.sh --latest      發布成正式版
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(grep -E '^\s+CFBundleShortVersionString:' project.yml | sed -E 's/.*"(.*)".*/\1/')
dmg="dist/Verbatim-$version.dmg"
notes="docs/release-notes/$version.md"
[[ -f "$dmg" ]] || { echo "找不到 $dmg，先執行 ./scripts/release.sh。" >&2; exit 1; }
grep -q "Verbatim-$version.dmg" appcast.xml || { echo "appcast.xml 不是 $version 的，先執行 ./scripts/release.sh。" >&2; exit 1; }

# 除了 appcast.xml 不能有別的修改：標籤要指向打包時的那個 commit
if [[ -n "$(git status --porcelain | grep -v ' appcast.xml$')" ]]; then
  echo "除了 appcast.xml 還有其他修改，發布的檔案會對不上原始碼。" >&2
  exit 1
fi

kind=(--prerelease)
[[ "${1:-}" == "--latest" ]] && kind=(--latest)

git push -q origin HEAD
git tag -a "v$version" -m "Verbatim $version"
git push -q origin "v$version"
gh release create "v$version" "$dmg" "$dmg.sha256" --repo lumakes-apps/Verbatim \
  --title "Verbatim $version" --notes-file "$notes" "${kind[@]}"

git add appcast.xml
git commit -q -m "chore: 發布 $version 的更新資訊（appcast）"
git push -q origin HEAD
echo "已發布 Verbatim $version：https://github.com/lumakes-apps/Verbatim/releases/tag/v$version"
