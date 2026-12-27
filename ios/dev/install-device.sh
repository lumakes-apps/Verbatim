#!/bin/zsh
# 編譯 Debug 版並裝到 iPhone（免費 Apple ID 簽章，7 天後要重裝）。
#   ios/dev/install-device.sh            裝好就結束
#   ios/dev/install-device.sh --console  裝好後開在診斷頁，每 3 秒印出路由、取樣率切換經過、訊號路徑，
#                                        並加上時間記下播放事件（測速、斷音、路由改變、被打斷、預載）（Ctrl-C 結束）
# 換手機或開發者帳號：VERBATIM_DEVICE=<UDID> VERBATIM_TEAM=<Team ID> ios/dev/install-device.sh
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin

IOS_DIR=${0:A:h:h}
DEVICE=${VERBATIM_DEVICE:-00008140-000171C936DB001C}
TEAM=${VERBATIM_TEAM:-W8R8MN2P83}
BUNDLE_ID=com.lumakes.verbatim
DERIVED=/tmp/verbatim-dd-device
BUILD_LOG=/tmp/verbatim-device-build.log
# 和香譜的開發工具共用同一把鎖：16 GB 的 Mac 一次只編一個專案
LOCK=/tmp/scentlog-xcode.lock

# State 欄要是 available 或 connected（注意 unavailable 也含 available，前面要有空白）
if ! xcrun devicectl list devices 2>/dev/null | grep -Eq "$DEVICE.* (available|connected)( |$)"; then
  echo "找不到 iPhone：接上傳輸線（或在同一個 Wi-Fi）並解鎖手機。目前的裝置："
  xcrun devicectl list devices 2>/dev/null | grep -v simulated
  exit 1
fi

for attempt in {1..90}; do
  mkdir $LOCK 2>/dev/null && break
  [[ -n $(find $LOCK -maxdepth 0 -mmin +45 2>/dev/null) ]] && rmdir $LOCK 2>/dev/null
  (( attempt == 1 )) && echo "等其他編譯結束…"
  (( attempt == 90 )) && { echo "等不到編譯鎖（$LOCK）"; exit 1; }
  sleep 10
done
trap 'rmdir $LOCK 2>/dev/null' EXIT

cd $IOS_DIR
[[ -d TestTones ]] || ./dev/make-test-tones.sh
xcodegen generate --quiet
echo "編譯中（記錄在 $BUILD_LOG）…"
if ! xcodebuild -project VerbatimiOS.xcodeproj -scheme VerbatimiOS -configuration Debug \
  -destination "id=$DEVICE" -derivedDataPath $DERIVED -allowProvisioningUpdates \
  DEVELOPMENT_TEAM=$TEAM build >$BUILD_LOG 2>&1; then
  grep -E "error:|BUILD FAILED" $BUILD_LOG | head -20
  exit 1
fi
rmdir $LOCK 2>/dev/null; trap - EXIT

xcrun devicectl device install app --device $DEVICE $DERIVED/Build/Products/Debug-iphoneos/Verbatim.app
echo "已安裝。第一次要到「設定 > 一般 > VPN 與裝置管理」信任開發者。"

if [[ ${1:-} == --console ]]; then
  xcrun devicectl device process launch --device $DEVICE --terminate-existing --console \
    -e '{"VERBATIM_DEBUG_TAB":"diagnostics","VERBATIM_DEBUG_DUMP":"1","VERBATIM_DEBUG_PLAYBACK_LOG":"1"}' $BUNDLE_ID
fi
