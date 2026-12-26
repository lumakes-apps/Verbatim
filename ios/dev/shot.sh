#!/bin/zsh
# 編譯 → 裝到模擬器 → 帶 Debug 參數啟動 → 等幾秒 → 截圖。好幾個人（agent）同時開發時共用這支。
#   ios/dev/shot.sh <輸出.png> [light|dark] [等待秒數] [KEY=VALUE ...]
#   ios/dev/shot.sh build                      只編譯（檢查有沒有錯）
# 例：ios/dev/shot.sh /tmp/home.png dark 8 VERBATIM_DEBUG_TAB=albums VERBATIM_DEBUG_PUSH=album
# KEY=VALUE 是 DebugLaunch 的環境變數（見 ios/README.md），不用加 SIMCTL_CHILD_。
# 預設自動登入 Navidrome 的公開 demo（VERBATIM_DEBUG_SERVER），可以自己覆蓋。
# 整個過程拿 /tmp/verbatim-ios-ui.lock：一次只有一個在編譯、用模擬器（16 GB 的 Mac 同時編好幾份會很慢）。
# 環境變數：VERBATIM_DD（DerivedData，預設 /tmp/verbatim-ios-dd）、VERBATIM_SIM（模擬器 UDID）。
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin

OUT=${1:?用法：shot.sh <輸出.png>|build [light|dark] [秒數] [KEY=VALUE ...]}
APPEARANCE=${2:-light}
WAIT=${3:-8}
(( $# > 3 )) && shift 3 || shift $#
IOS_DIR=${0:A:h:h}
SIM=${VERBATIM_SIM:-AFEE6052-75C6-443B-A4C6-1D8FE623AEE9}
DD=${VERBATIM_DD:-/tmp/verbatim-ios-dd}
LOG=$DD.build.log
LOCK=/tmp/verbatim-ios-ui.lock

for attempt in {1..120}; do
  mkdir $LOCK 2>/dev/null && break
  [[ -n $(find $LOCK -maxdepth 0 -mmin +20 2>/dev/null) ]] && rmdir $LOCK 2>/dev/null
  (( attempt == 120 )) && { echo "等不到鎖 $LOCK（20 分鐘）"; exit 1; }
  sleep 5
done
trap 'rmdir $LOCK 2>/dev/null' EXIT

cd $IOS_DIR
if ! xcodebuild -project VerbatimiOS.xcodeproj -scheme VerbatimiOS -destination "id=$SIM" \
  -derivedDataPath $DD build >$LOG 2>&1; then
  echo "BUILD FAILED（完整記錄 $LOG）"
  grep -E "error:" $LOG | sort -u | head -40
  exit 1
fi
echo "BUILD SUCCEEDED"
[[ $OUT == build ]] && exit 0

xcrun simctl boot $SIM 2>/dev/null || true
xcrun simctl bootstatus $SIM -b >/dev/null
xcrun simctl ui $SIM appearance $APPEARANCE
xcrun simctl terminate $SIM com.lumakes.verbatim 2>/dev/null || true
xcrun simctl install $SIM $DD/Build/Products/Debug-iphonesimulator/Verbatim.app

typeset -a envs
envs=("SIMCTL_CHILD_VERBATIM_DEBUG_SERVER=https://demo.navidrome.org|demo|demo")
for kv in "$@"; do envs+=("SIMCTL_CHILD_$kv"); done
env $envs xcrun simctl launch $SIM com.lumakes.verbatim >/dev/null
sleep $WAIT
xcrun simctl io $SIM screenshot $OUT >/dev/null 2>&1
echo "截圖：$OUT"
