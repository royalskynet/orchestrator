#!/usr/bin/env bash
# 回歸：fake-executor 的 ignore-TERM 迴圈 pid 要記進 FAKE_EXECUTOR_PIDFILE，
# 呼叫端結束時依檔逐個 kill -9，不得留下孤兒。
set -u
. "$(dirname "$0")/env.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
export FAKE_EXECUTOR_PIDFILE="$T/fake-executor.pids"
trap 'k="$(cat "$FAKE_EXECUTOR_PIDFILE" 2>/dev/null)"; rm -rf "$T"; for p in $k; do kill -9 "$p" 2>/dev/null; done' EXIT
fail=0
ok()  { echo "ok - $1"; }
nok() { echo "not ok - $1"; fail=1; }
pat='trap "" TERM; while :; do sleep 1'
n0="$(pgrep -f "$pat" | wc -l | tr -d ' ')"

mkdir -p "$T/w"
cat > "$T/task.md" <<'EOF'
# task
FAKE: crash
TARGET: result.txt
## 驗收
```bash
true
```
EOF
( cd "$T/w" && "$ROOT/bin/fake-executor" "$T/task.md" -f "$T/task.md" >/dev/null 2>&1 ) || true

if [ -s "$FAKE_EXECUTOR_PIDFILE" ]; then ok "pid 檔已建立且非空"; else nok "pid 檔未建立或為空"; fi

pids="$(cat "$FAKE_EXECUTOR_PIDFILE" 2>/dev/null)"
alive=0
for p in $pids; do kill -0 "$p" 2>/dev/null && alive=$((alive + 1)); done
if [ "$alive" -ge 1 ]; then ok "記到的迴圈 pid 存活（$alive 個）"; else nok "沒有記到存活的迴圈 pid"; fi

for p in $pids; do kill -9 "$p" 2>/dev/null; done
sleep 0.3
n1="$(pgrep -f "$pat" | wc -l | tr -d ' ')"
new=$((n1 - n0))
if [ "$new" -le 0 ]; then ok "結束後新增 ignore-TERM 迴圈數為 0"; else nok "殘留 $new 個 ignore-TERM 迴圈"; fi

exit "$fail"
