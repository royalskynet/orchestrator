#!/usr/bin/env bash
# dcq P2-2 light mode 測試（不派工、零模型費）：
#   用 bash -x 數 rank_free 呼叫次數。autorank 區塊在沒設 DCQ_MODELS 時才跑，
#   所以這個測試不能走 fake-only（那邊強制設 DCQ_MODELS，重區塊本來就不跑）。
#   重區塊本身不碰網路（pool_sync 是 awk、omniroute 用 DCQ_OR_HC=0 關），安全。
#   1) 唯讀子命令（status/wait/cancel）：rank_free 0 次
#   2) 重子命令（add）：rank_free ≥1 次（autorank 有跑）
#   3) 唯讀功能沒壞：status 看得到 pending、輸出完整
set -u
. "$(dirname "$0")/env.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
unset DC_TEST_MODE
export DCQ_HOME="$T/q" XDG_CONFIG_HOME="$T/cfg"
export DC_BIN="$T/bin" DC_NEGCTL=0 DC_VERIFY_K=1
export DCQ_AUTOSTART=0 DCQ_WORKTREE=0 DCQ_OR_HC=0
export DCQ_POOL_PAID="" DCQ_POOL_TAIL="" DCQ_ORDER=default
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
export PATH="$ROOT/bin:$T/bin:$PATH"
unset DCQ_MODELS   # 重區塊只在沒手動指定模型時跑
mkdir -p "$T/bin" "$T/cfg"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/deep-lint"; chmod +x "$T/bin/deep-lint"
ln -sf "$ROOT/bin/wo-verify" "$T/bin/wo-verify"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }
nrf() { bash -x "$ROOT/bin/dcq" "$@" >/dev/null 2>"$T/trace"; grep -c '^rank_free\|+ rank_free' "$T/trace" | tr -d ' '; }

chk "1 status 不排名" "$(nrf status)" 0
chk "1 wait 不排名" "$(nrf wait --timeout 1 nobody)" 0
chk "1 cancel 不排名" "$(nrf cancel nobody)" 0

# add 是重命令：入列一張單，autorank 該跑
mkdir -p "$T/w"; git init -q "$T/w" 2>/dev/null; echo x > "$T/w/f"; git -C "$T/w" add f; git -C "$T/w" -c user.email=t@t -c user.name=t commit -qm i
printf '# t\nwrites!: f\n## 驗收\n```bash\ntest -f f\n```\n' > "$T/task.md"
n="$(nrf add "$T/task.md" "$T/w")"
if [ "${n:-0}" -ge 1 ]; then echo "PASS 2 add 有排名（$n 次）"; else echo "FAIL 2 add 有排名: got $n"; fail=1; fi

out="$("$ROOT/bin/dcq" status 2>/dev/null)"
chk "3 status 看得到 pending" "$(echo "$out" | grep -c pending | tr -d ' ')" 1

echo "---"
[ "$fail" = 0 ] && echo "RESULT PASS" || echo "RESULT FAIL"
exit "$fail"
