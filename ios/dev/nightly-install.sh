#!/bin/zsh
# 每晚把 GitHub 上 main 的最新版編譯後裝到 iPhone：免費 Apple ID 的簽章 7 天就過期，
# 每晚重裝就不會打不開，手機上也一直是最新合併的版本。
#
# 用獨立的 worktree（~/Library/Caches/com.lumakes.verbatim.nightly/src）跟著 origin/main，
# 不會裝到開發中、還沒合併的程式，也不動 repo 本身的工作區。
#
# 排程：~/Library/LaunchAgents/com.lumakes.verbatim.nightly-install.plist（見 ios/README.md）。
# 記錄：~/Library/Logs/Verbatim/nightly-install.log；失敗會跳 Mac 通知。
set -u
export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin

REPO=${0:A:h:h:h}
WORKTREE=$HOME/Library/Caches/com.lumakes.verbatim.nightly/src
DEVICE=${VERBATIM_DEVICE:-00008140-000171C936DB001C}
TEAM=${VERBATIM_TEAM:-W8R8MN2P83}
# App 和小工具（.widgets）的描述檔都要處理：比對 App ID 本身或「App ID.」開頭
APP_ID=$TEAM.com.lumakes.verbatim
LOG_DIR=$HOME/Library/Logs/Verbatim

mkdir -p $LOG_DIR
exec >>$LOG_DIR/nightly-install.log 2>&1
echo "=== $(date '+%F %T') ==="

notify() { osascript -e "display notification \"$1\" with title \"Verbatim 夜間安裝\"" >/dev/null 2>&1 || true; }
fail() { echo "FAILED: $1"; notify "失敗：$1（記錄在 ~/Library/Logs/Verbatim）"; exit 1; }

# 跑完之前不讓 Mac 睡著
caffeinate -i -w $$ &

# iPhone 要連得到（同一個 Wi-Fi 或接線），最多等一小時。
# State 欄要整個字比對：「unavailable」也含「available」。
for attempt in {1..12}; do
  xcrun devicectl list devices 2>/dev/null | grep -Eq "$DEVICE.* (available|connected)( |$)" && break
  (( attempt == 12 )) && fail "找不到 iPhone（要在同一個 Wi-Fi）"
  sleep 300
done

# 免費帳號的描述檔 7 天到期，Xcode 會一直沿用到過期，那樣裝上去的 App 很快又打不開。
# 剩不到 2 天就刪掉，讓這次編譯重新申請一份 7 天的（小工具的描述檔也一起，不然小工具會比 App 先失效）。
for dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
  for profile in "$dir"/*.mobileprovision(N); do
    plist=$(mktemp)
    security cms -D -i "$profile" >$plist 2>/dev/null
    app_id=$(plutil -extract Entitlements.application-identifier raw -o - $plist 2>/dev/null)
    if [[ $app_id == $APP_ID || $app_id == $APP_ID.* ]]; then
      expires=$(date -j -u -f "%Y-%m-%dT%H:%M:%SZ" "$(plutil -extract ExpirationDate raw -o - $plist)" +%s 2>/dev/null || echo 0)
      if (( expires - $(date +%s) < 2 * 86400 )); then
        echo "profile $profile:t expires soon, removing"
        rm -f "$profile"
      fi
    fi
    rm -f $plist
  done
done

# 更新到 origin/main（Caches 可能被系統清掉，不見了就重建 worktree）
git -C $REPO fetch -q origin main || fail "git fetch 失敗"
git -C $REPO worktree prune
if [[ -d $WORKTREE/.git || -f $WORKTREE/.git ]]; then
  git -C $WORKTREE checkout -q --force --detach origin/main || fail "切到 origin/main 失敗"
else
  mkdir -p ${WORKTREE:h}
  git -C $REPO worktree add -q --detach $WORKTREE origin/main || fail "建立 worktree 失敗"
fi
echo "main = $(git -C $WORKTREE log -1 --format='%h %s' | cut -c1-80)"

# 編譯、安裝交給 install-device.sh（共用編譯鎖、需要時產生測試音）
VERBATIM_DEVICE=$DEVICE VERBATIM_TEAM=$TEAM $WORKTREE/ios/dev/install-device.sh \
  || fail "編譯或安裝失敗（/tmp/verbatim-device-build.log）"
echo "installed"
