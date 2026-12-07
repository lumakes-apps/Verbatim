#!/bin/zsh
# 建置 Release 版並安裝到 /Applications，然後重新啟動 Verbatim。
#
# 組建編號用 commit 數，和 release.sh 一致：Sparkle 才不會把自己裝的版本當成比較舊、一直提示更新
set -euo pipefail
cd "$(dirname "$0")/.."

xcodegen generate --quiet
xcodebuild -project Verbatim.xcodeproj -scheme Verbatim -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build \
  CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" build -quiet

pkill -x Verbatim 2>/dev/null && sleep 1 || true
ditto build/Build/Products/Release/Verbatim.app /Applications/Verbatim.app
open /Applications/Verbatim.app
echo "已安裝並啟動 /Applications/Verbatim.app"
