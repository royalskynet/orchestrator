#!/usr/bin/env bash
# oc-probe exit code 語義回歸測試（2026-12-11）：
#   免費池漂移＝探測器稱職（已走 notify）→ daily 應 exit 0；
#   freepool-guard scan 失敗（rc=2）＝腳本本身沒完成 → daily 應 exit 1；
#   無漂移 → exit 0。
# 隔離：整個佈局複製到臨時目錄，freepool-guard／go-sync／dcq 全部換 stub；
# HOME 指向臨時目錄，LOGD 不在真實 ~/.dcq/logs，notify 條件不成立、絕對不會真發通知。
set -u
. "$(dirname "$0")/env.sh" 2>/dev/null || true
REPO="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

mkdir -p "$T/oc-probe/bin" "$T/bin" "$T/home"
cp "$REPO/oc-probe/bin/oc-probe" "$T/oc-probe/bin/oc-probe"
chmod +x "$T/oc-probe/bin/oc-probe"

# 其他元件全部 stub 成成功，讓 rc 只反映 freepool_scan
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/oc-probe/bin/go-sync"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/bin/dcq-stub"
chmod +x "$T/oc-probe/bin/go-sync" "$T/bin/dcq-stub"

# 測試用 catalog 不需要真內容（stub guard 不讀它）
mkdir -p "$T/catalog" && touch "$T/catalog/models.tsv"
# oc-probe 裡 freepool-guard 路徑寫死 ../../bin/freepool-guard、清冊 ../../catalog/models.tsv，
# 這兩個相對於 $HERE（oc-probe/bin）解析，臨時佈局已備齊。

mkstub() { # $1 = guard 要回的 rc
  printf '#!/usr/bin/env bash\necho "stub-output"\nexit %s\n' "$1" > "$T/bin/freepool-guard"
  chmod +x "$T/bin/freepool-guard"
}

runprobe() {
  HOME="$T/home" DCQ_BIN="$T/bin/dcq-stub" OC_PROBE_HOOK="$T/no-such-hook" \
    bash "$T/oc-probe/bin/oc-probe" daily >/dev/null 2>&1
  return $?
}

fail=0
mkstub 1; runprobe; rc=$?
if [ "$rc" = 0 ]; then echo "PASS 漂移偵測（guard rc=1）→ daily exit 0（警示走通知不算腳本失敗）"
else echo "FAIL 漂移偵測 daily rc=$rc 期望 0"; fail=1; fi

mkstub 2; runprobe; rc=$?
if [ "$rc" = 1 ]; then echo "PASS scan 失敗（guard rc=2）→ daily exit 1（腳本真失敗）"
else echo "FAIL scan 失敗 daily rc=$rc 期望 1"; fail=1; fi

mkstub 0; runprobe; rc=$?
if [ "$rc" = 0 ]; then echo "PASS 無漂移 → daily exit 0"
else echo "FAIL 無漂移 daily rc=$rc 期望 0"; fail=1; fi

exit $fail
