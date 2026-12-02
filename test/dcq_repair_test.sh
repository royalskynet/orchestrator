#!/usr/bin/env bash
# dcq P3-2 repair 測試（全 fake 零模型費）：
#   1) 驗收失敗 → 同模型帶失敗萃取重修一次就 PASS，TRIED 仍 1、工單 done
#   2) 重修那次有 handoff 附件（FAKE-ATTACH handoff-attach.txt）
#   3) gaps 兩列同模型、aseq 1→2、hused 0→1
#   4) 每單限一次：重修再敗就換人（兩隻都敗 → failed，同模型最多兩列）
set -u
. "$(dirname "$0")/env.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
export DC_TEST_MODE=fake-only
export DCQ_HOME="$T/q" XDG_CONFIG_HOME="$T/cfg"
export DC_BIN="$T/bin" DC_NEGCTL=0 DC_VERIFY_K=1
export DCQ_POLL_S=1 DCQ_KILL_GRACE=1 DCQ_STALL_S=200 DCQ_FAIL_TG_EVERY=0
export DCQ_AUTOSTART=0 DCQ_WORKTREE=0
export DCQ_MODELS='fake/a' DCQ_POOL_PAID="" DCQ_POOL_TAIL="" DCQ_ORDER=default DCQ_FREE_ROUNDS=1
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
export PATH="$ROOT/bin:$T/bin:$PATH"
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/deep-lint"; chmod +x "$T/bin/deep-lint"
ln -sf "$ROOT/bin/wo-verify" "$T/bin/wo-verify"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }
mkrepo() { rm -rf "$T/w"; mkdir -p "$T/w"; git init -q "$T/w"; echo base > "$T/w/base"; git -C "$T/w" add base; git -C "$T/w" -c user.email=t@t -c user.name=t commit -qm init; }
mktask() { printf '# task\nFAKE: m3seq\nTARGET: result.txt\nwrites!: result.txt\n## 驗收\n```bash\ntest -f result.txt && grep -qx ok result.txt\n```\n' > "$T/task.md"; }

# --- 1-3. partial：第一次寫 partial 驗收敗，重修寫 ok PASS ---
mkrepo; mktask
export FAKE_STATE_FILE="$T/state1" FAKE_M3_MODE=partial
rm -f "$FAKE_STATE_FILE"
"$ROOT/bin/dcq" add "$T/task.md" "$T/w" >/dev/null 2>&1
"$ROOT/bin/dcq" run -j 1 >"$T/run.out" 2>&1
chk "1 工單 done" "$(ls "$DCQ_HOME/done/" 2>/dev/null | wc -l | tr -d ' ')" 1
chk "1 run.out 有重修訊息" "$(grep -c '帶失敗萃取重修一次' "$T/run.out" | tr -d ' ')" 1
jf="$(ls "$DCQ_HOME/done/"*.job 2>/dev/null | head -1)"
chk "1 MODEL=fake/a（同模型修好的）" "$(sed -n 's/^MODEL=//p' "$jf" 2>/dev/null)" fake/a
loga="$(ls "$DCQ_HOME/logs/"*.fake_a.out 2>/dev/null | head -1)"
if [ -n "$loga" ]; then
  chk "2 重修有 handoff 附件" "$(grep -c 'FAKE-ATTACH: handoff-attach.txt' "$loga" | tr -d ' ')" 1
else
  echo "FAIL 2 找不到 fake_a log"; fail=1
fi
chk "3 gaps 同模型兩列" "$(awk -F'\t' '$2=="fake/a"{c++} END{print c+0}' "$DCQ_HOME/logs/gaps.tsv" 2>/dev/null)" 2
chk "3 重修 hused=1" "$(awk -F'\t' '$2=="fake/a"&&$12==2{print $13; exit}' "$DCQ_HOME/logs/gaps.tsv" 2>/dev/null)" 1

# --- 4. 每單限一次：重修再敗（fake 一直寫錯）→ 工單 failed、同模型最多兩次 ---
mkrepo; mktask
# m3seq 無 always-fail 劇本，用一個 state 檔預填高計數讓 partial:N 落進未知分支？不好。
# 改用手刻：FAKE_M3_MODE 給無效值不會動 target → 驗收永敗。
export FAKE_STATE_FILE="$T/state4" FAKE_M3_MODE=neverfix
rm -f "$FAKE_STATE_FILE"
printf '#!/bin/sh\nexit 0\n' > /dev/null  # noop
rm -rf "$DCQ_HOME"
"$ROOT/bin/dcq" add "$T/task.md" "$T/w" >/dev/null 2>&1
"$ROOT/bin/dcq" run -j 1 >"$T/run4.out" 2>&1
chk "4 工單 failed" "$(ls "$DCQ_HOME/failed/" 2>/dev/null | wc -l | tr -d ' ')" 1
chk "4 重修訊息只一次" "$(grep -c '帶失敗萃取重修一次' "$T/run4.out" | tr -d ' ')" 1
chk "4 同模型最多兩列 gaps" "$(awk -F'\t' '$2=="fake/a"{c++} END{print (c+0<=2)?1:0}' "$DCQ_HOME/logs/gaps.tsv" 2>/dev/null)" 1

echo "---"
[ "$fail" = 0 ] && echo "RESULT PASS" || echo "RESULT FAIL"
exit "$fail"
