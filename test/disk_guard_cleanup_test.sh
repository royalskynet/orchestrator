#!/usr/bin/env bash
# disk-guard critical 洩漏源清理：DISK_GUARD_TMP_ROOT 第一層 wt-/dsd-/mut- 開頭、
# mtime>30min、無行程開著才清；DISK_GUARD_CLONE_ROOT 下子項無行程開著才清；
# claude-501／名稱含 backup/bundle 不清；--dry-run 只列不刪。critical 時 log 送一則 notify。
# 全程暫存目錄＋假 HOME（log 寫進假 HOME），不碰真實 /private/tmp。
set -u
. "$(dirname "$0")/env.sh"
T="$(realpath "$(mktemp -d)")"; holder=""
trap '[ -n "$holder" ] && kill "$holder" 2>/dev/null; rm -rf "$T"' EXIT
mkdir -p "$T/home" "$T/tmp" "$T/clone"
fail=0
ok()  { echo "ok - $1"; }
bad() { echo "not ok - $1"; fail=1; }

DG=/Users/you/.local/bin/disk-guard.py
LOGF="$T/home/Library/Logs/disk-guard.log"
run_guard() { # $1... 傳給 disk-guard 的 argv；假 HOME＋強制 critical，不看真實磁碟
  HOME="$T/home" DISK_GUARD_TMP_ROOT="$T/tmp" DISK_GUARD_CLONE_ROOT="$T/clone" \
  python3 - "$@" <<'PY'
import importlib.util,sys
spec=importlib.util.spec_from_file_location('disk_guard','/Users/you/.local/bin/disk-guard.py')
dg=importlib.util.module_from_spec(spec); spec.loader.exec_module(dg)
dg.CRITICAL_GIB=99999
sys.argv=['disk-guard.py']+sys.argv[1:]
sys.exit(dg.main())
PY
}

# 場景 1：舊 wt-/dsd- 與 clone 子項被清；新 wt-、非前綴、含 bundle、claude-501 保留
mkdir -p "$T/tmp/wt-old/sub" "$T/tmp/dsd-old" "$T/tmp/wt-new" "$T/tmp/keepme" \
         "$T/tmp/wt-bundle-x" "$T/tmp/claude-501" "$T/clone/item1" "$T/clone/backup-old"
echo x > "$T/tmp/wt-old/sub/f"; echo x > "$T/tmp/dsd-old/f"; echo x > "$T/clone/item1/f"
touch -t 202001010000 "$T/tmp/wt-old" "$T/tmp/dsd-old" "$T/tmp/wt-bundle-x" "$T/tmp/keepme" \
                      "$T/clone/item1" "$T/clone/backup-old"
run_guard || bad "guard 執行 rc"
[ ! -e "$T/tmp/wt-old" ]      && ok "舊 wt- 目錄被清"        || bad "舊 wt- 目錄被清"
[ ! -e "$T/tmp/dsd-old" ]     && ok "舊 dsd- 目錄被清"       || bad "舊 dsd- 目錄被清"
[ -d "$T/tmp/wt-new" ]        && ok "新 wt- 目錄保留"        || bad "新 wt- 目錄保留"
[ -d "$T/tmp/keepme" ]        && ok "非 wt/dsd/mut 前綴保留" || bad "非 wt/dsd/mut 前綴保留"
[ -d "$T/tmp/wt-bundle-x" ]   && ok "名稱含 bundle 保留"     || bad "名稱含 bundle 保留"
[ -d "$T/tmp/claude-501" ]    && ok "claude-501 保留"        || bad "claude-501 保留"
[ ! -e "$T/clone/item1" ]     && ok "clone 子項被清"         || bad "clone 子項被清"
[ -d "$T/clone/backup-old" ]  && ok "clone 內 backup 保留"   || bad "clone 內 backup 保留"
grep -q 'notify: critical' "$LOGF" && ok "critical 有送 notify" || bad "critical 有送 notify"

# 場景 2：wt- 目錄被行程開著時保留；放開後才被清（證明保留原因是「被開著」）
mkdir -p "$T/tmp/wt-held"; echo x > "$T/tmp/wt-held/f"
touch -t 202001010000 "$T/tmp/wt-held"
sleep 60 < "$T/tmp/wt-held/f" &
holder=$!; sleep 1
run_guard || bad "guard 執行 rc（held 場景）"
[ -d "$T/tmp/wt-held" ] && ok "使用中的 wt- 目錄不被清" || bad "使用中的 wt- 目錄不被清"
kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null; holder=""
run_guard || bad "guard 執行 rc（放開後）"
[ ! -e "$T/tmp/wt-held" ] && ok "放開後的 wt- 目錄被清" || bad "放開後的 wt- 目錄被清"

# 場景 3：--dry-run 只列不刪
mkdir -p "$T/tmp/mut-dry"; touch -t 202001010000 "$T/tmp/mut-dry"
run_guard --dry-run || bad "guard --dry-run rc"
[ -d "$T/tmp/mut-dry" ] && ok "--dry-run 不刪項目" || bad "--dry-run 不刪項目"
grep -q 'DRY remove.*mut-dry' "$LOGF" && ok "--dry-run 列出會清的項目" || bad "--dry-run 列出會清的項目"

exit "$fail"
