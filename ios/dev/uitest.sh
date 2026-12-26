#!/bin/zsh
# 跑 UI 測試（VerbatimiOSUITests）。和 shot.sh 共用 /tmp/verbatim-ios-ui.lock 與預設模擬器，不會同時搶模擬器。
#   ios/dev/uitest.sh                                   全部
#   ios/dev/uitest.sh NowPlayingUITests/testTapGrabberCollapses   只跑一個（可以給好幾個）
# 環境變數：VERBATIM_DD（DerivedData，預設 /tmp/verbatim-ios-dd）、VERBATIM_SIM（模擬器 UDID）、
#           VERBATIM_APPEARANCE（light｜dark，不給就沿用模擬器目前的外觀）。
# 結果：$VERBATIM_DD.test.log、$VERBATIM_DD.xcresult（截圖附件在裡面；測試也會寫一份到 /tmp/np2-*.png）。
set -eu
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin

IOS_DIR=${0:A:h:h}
SIM=${VERBATIM_SIM:-AFEE6052-75C6-443B-A4C6-1D8FE623AEE9}
DD=${VERBATIM_DD:-/tmp/verbatim-ios-dd}
LOG=$DD.test.log
RESULT=$DD.xcresult
LOCK=/tmp/verbatim-ios-ui.lock

for attempt in {1..120}; do
  mkdir $LOCK 2>/dev/null && break
  [[ -n $(find $LOCK -maxdepth 0 -mmin +20 2>/dev/null) ]] && rmdir $LOCK 2>/dev/null
  (( attempt == 120 )) && { echo "等不到鎖 $LOCK（20 分鐘）"; exit 1; }
  sleep 5
done
trap 'rmdir $LOCK 2>/dev/null' EXIT

typeset -a only
for t in "$@"; do only+=("-only-testing:VerbatimiOSUITests/$t"); done

cd $IOS_DIR
rm -rf $RESULT
xcrun simctl boot $SIM 2>/dev/null || true
xcrun simctl bootstatus $SIM -b >/dev/null
[[ -n ${VERBATIM_APPEARANCE:-} ]] && xcrun simctl ui $SIM appearance $VERBATIM_APPEARANCE
rc=0
xcodebuild -project VerbatimiOS.xcodeproj -scheme VerbatimiOS -destination "platform=iOS Simulator,id=$SIM" \
  -derivedDataPath $DD -resultBundlePath $RESULT $only test >$LOG 2>&1 || rc=$?
grep -E "error:|Test Case .*(passed|failed)|Executed [0-9]+ test|\*\* TEST" $LOG | sort -u
echo "完整記錄 $LOG；結果 $RESULT"
exit $rc
