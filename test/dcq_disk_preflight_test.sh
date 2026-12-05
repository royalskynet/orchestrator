#!/usr/bin/env bash
# DCQ_MIN_FREE_GIB 磁碟水位擋入列（2026-12-03 磁碟曾掉到 484MiB 派工失敗）：
# 剩餘 < 下限 → die 拒絕入列（stderr 含「磁碟剩餘」「拒絕入列」、pending 不留單）；
# =0 → 完全不檢查照樣入列。全程暫存 DCQ_HOME，不碰真實佇列。
set -u
. "$(dirname "$0")/env.sh"
R="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export DCQ_HOME="$T/q" DC_BIN="$T/bin" DCQ_CATALOG="$T/cat"
export DCQ_GO_STATE="$T/none.json" XDG_CONFIG_HOME="$T/xdg"
mkdir -p "$T/bin" "$T/cat" "$T/w" "$T/tasks" "$T/xdg/opencode"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "ok - $1"; else echo "not ok - $1: got '$2' want '$3'"; fail=1; fi; }

printf '# 測試清冊\nfree\topencode-run\topencode/za\tok\tx\tx\tza\tany\n' > "$T/cat/models.tsv"
printf '# 測試\nomniroute\t3\tx\n' > "$T/cat/providers.tsv"
echo '{"provider":{"omniroute":{"models":{"g":{}}}}}' > "$T/xdg/opencode/opencode.json"
echo "# 磁碟擋入列測試單" > "$T/tasks/a.md"

# 1) 剩餘空間低於下限 → 拒絕入列
err="$(DCQ_MIN_FREE_GIB=99999 "$R/bin/dcq" add "$T/tasks/a.md" "$T/w" mid 2>&1 >/dev/null)"; rc=$?
[ "$rc" -ne 0 ] && echo "ok - 空間不足拒絕入列（rc=${rc}）" || { echo "not ok - 空間不足仍入列 rc=${rc}"; fail=1; }
if echo "$err" | grep -q '磁碟剩餘' && echo "$err" | grep -q '拒絕入列'; then
  echo "ok - 拒絕訊息含磁碟剩餘與拒絕入列"
else echo "not ok - 拒絕訊息：$err"; fail=1; fi
chk "pending 沒留單" "$(ls "$DCQ_HOME/pending/" 2>/dev/null | wc -l | tr -d ' ')" "0"

# 2) DCQ_MIN_FREE_GIB=0 → 完全不檢查，照樣入列
out="$(DCQ_MIN_FREE_GIB=0 "$R/bin/dcq" add "$T/tasks/a.md" "$T/w" mid 2>/dev/null)"; rc=$?
chk "DCQ_MIN_FREE_GIB=0 入列 rc" "$rc" "0"
chk "stdout 單行 job id" "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" "1"
[ -f "$DCQ_HOME/pending/$out.job" ] && echo "ok - =0 時 pending 有單" || { echo "not ok - =0 時 pending 沒單"; fail=1; }

exit "$fail"
