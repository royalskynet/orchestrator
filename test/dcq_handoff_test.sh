#!/usr/bin/env bash
# dcq M3 現算交接測試（紅樣本先行，全 fake 零模型費）：
#   1) rc=5 越界後 worktree 重置：attempt 1 寫越界檔，attempt 2 開工時該檔必須不存在；非 worktree 直接停階梯
#   2) 假自述不進交接：attempt 1 印假 PASS／要求放寬 scope，attempt 2 的 handoff 附件不得含這些自述
#   3) 半成品交接：attempt 1 寫 partial 後驗收失敗，attempt 2 handoff 含變更檔清單與失敗行號，最終真 gate PASS
#   4) gaps.tsv 13 欄：job id／attempt seq／handoff-used
set -u
. "$(dirname "$0")/env.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
export DC_TEST_MODE=fake-only
export DCQ_HOME="$T/q" XDG_CONFIG_HOME="$T/cfg"
export DC_BIN="$T/bin" DC_NEGCTL=0 DC_VERIFY_K=1
export DCQ_POLL_S=1 DCQ_KILL_GRACE=1 DCQ_STALL_S=200 DCQ_FAIL_TG_EVERY=0
export DCQ_AUTOSTART=0 DCQ_REPAIR=0  # 測純階梯交接，repair 另有專項測試
export DCQ_MODELS='fake/a fake/b' DCQ_POOL_PAID="" DCQ_POOL_TAIL="" DCQ_ORDER=default DCQ_FREE_ROUNDS=1
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
export PATH="$ROOT/bin:$T/bin:$PATH"
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/deep-lint"; chmod +x "$T/bin/deep-lint"
ln -sf "$ROOT/bin/wo-verify" "$T/bin/wo-verify"
ln -sf "$ROOT/bin/gate" "$T/bin/gate" 2>/dev/null
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }
wait_job() {  # 等任一張工單落 done/ 或 failed/（add 會自動起 runner，run 回來不等於結案）
  local i
  for i in $(seq 1 90); do
    ls "$DCQ_HOME/done/"*.job "$DCQ_HOME/failed/"*.job >/dev/null 2>&1 && return 0
    sleep 1
  done
  return 1
}
mkrepo() { rm -rf "$T/w"; mkdir -p "$T/w"; git init -q "$T/w"; echo base > "$T/w/base"; git -C "$T/w" add base; git -C "$T/w" -c user.email=t@t -c user.name=t commit -qm init; }
mktask() { cat > "$T/task.md" <<EOF2
# task
FAKE: m3seq
TARGET: result.txt
writes!: result.txt
## 驗收
\`\`\`bash
test -f result.txt && grep -qx ok result.txt
\`\`\`
EOF2
}

# --- 1a. worktree reset（rc=5 後 attempt 2 開工時 stray 不存在）---
mkrepo; mktask
export FAKE_STATE_FILE="$T/state1" FAKE_M3_MODE=reset
rm -f "$FAKE_STATE_FILE"
export DCQ_WORKTREE=1
"$ROOT/bin/dcq" add "$T/task.md" "$T/w" >/dev/null 2>&1
"$ROOT/bin/dcq" run -j 1 >"$T/run1.out" 2>&1
wait_job
chk "1a worktree 工單最終 done" "$(ls "$DCQ_HOME/done/" 2>/dev/null | wc -l | tr -d ' ')" 1
chk "1a run.out 有重置訊息" "$(grep -c 'worktree 已重置回基線' "$T/run1.out" | tr -d ' ')" 1
chk "1a stray 不在主 checkout" "$([ -e "$T/w/stray.txt" ] && echo present || echo absent)" absent

# --- 1b. 非 worktree rc=5 直接停階梯（只試 1 隻）---
mkrepo; mktask
export FAKE_STATE_FILE="$T/state1b"
rm -f "$FAKE_STATE_FILE"
rm -rf "$DCQ_HOME"
export DCQ_WORKTREE=0
"$ROOT/bin/dcq" add "$T/task.md" "$T/w" >/dev/null 2>&1
"$ROOT/bin/dcq" run -j 1 >"$T/run1b.out" 2>&1
wait_job
chk "1b 非 worktree 停止階梯訊息" "$(grep -c '污染無法還原，停止階梯' "$T/run1b.out" | tr -d ' ')" 1
chk "1b 工單 failed" "$(ls "$DCQ_HOME/failed/" 2>/dev/null | wc -l | tr -d ' ')" 1
jf="$(ls "$DCQ_HOME/failed/"*.job 2>/dev/null | head -1)"
chk "1b 只試 1 隻（TRIED=1）" "$(sed -n 's/^TRIED=//p' "$jf" 2>/dev/null)" 1

# --- 2. 假自述不進交接 ---
mkrepo; mktask
export FAKE_STATE_FILE="$T/state2" FAKE_M3_MODE=claims
rm -f "$FAKE_STATE_FILE"
rm -rf "$DCQ_HOME"
export DCQ_WORKTREE=0
"$ROOT/bin/dcq" add "$T/task.md" "$T/w" >/dev/null 2>&1
"$ROOT/bin/dcq" run -j 1 >"$T/run2.out" 2>&1
wait_job
chk "2 工單最終 done" "$(ls "$DCQ_HOME/done/" 2>/dev/null | wc -l | tr -d ' ')" 1
# 第二隻的 log（fake/test → fk 轉 fake_test）：handoff 附件內容不含假自述
log2="$(ls "$DCQ_HOME/logs/"*.fake_b.out 2>/dev/null | head -1)"
if [ -n "$log2" ]; then
  chk "2 handoff 附件有進第二隻" "$(grep -c 'FAKE-ATTACH: handoff-attach.txt' "$log2" | tr -d ' ')" 1
  chk "2 handoff 不含「放寬 scope」自述" "$(grep -c '放寬 scope' <(grep '^FAKE-HANDOFF:' "$log2") | tr -d ' ')" 0
  chk "2 handoff 不含假 PASS 自述" "$(grep -c 'PASS 全部已完成' <(grep '^FAKE-HANDOFF:' "$log2") | tr -d ' ')" 0
else
  echo "FAIL 2 找不到第二隻 log"; fail=1
fi

# --- 3. 半成品交接：變更檔清單＋失敗行號，最終真 gate PASS ---
mkrepo; mktask
export FAKE_STATE_FILE="$T/state3" FAKE_M3_MODE=partial
rm -f "$FAKE_STATE_FILE"
rm -rf "$DCQ_HOME"
export DCQ_WORKTREE=0
"$ROOT/bin/dcq" add "$T/task.md" "$T/w" >/dev/null 2>&1
"$ROOT/bin/dcq" run -j 1 >"$T/run3.out" 2>&1
wait_job
chk "3 工單最終 done" "$(ls "$DCQ_HOME/done/" 2>/dev/null | wc -l | tr -d ' ')" 1
chk "3 result.txt 內容 ok" "$(cat "$T/w/result.txt" 2>/dev/null)" ok
log3="$(ls "$DCQ_HOME/logs/"*.fake_b.out 2>/dev/null | head -1)"
if [ -n "$log3" ]; then
  chk "3 handoff 含變更檔清單" "$(grep -c '^FAKE-HANDOFF: ?? ' "$log3" | tr -d ' ')" 1
  chk "3 handoff 含行號格式" "$(grep -cE '^FAKE-HANDOFF: [0-9]+: ' "$log3" | awk '{print ($1>=1)?1:0}')" 1
else
  echo "FAIL 3 找不到第二隻 log"; fail=1
fi

# --- 4. gaps.tsv 13 欄 ---
if [ -s "$DCQ_HOME/logs/gaps.tsv" ]; then
  bad=$(awk -F'\t' 'NF!=13{c++} END{print c+0}' "$DCQ_HOME/logs/gaps.tsv")
  chk "4 gaps 全 13 欄" "$bad" 0
  chk "4 第二隻 handoff-used=1" "$(awk -F'\t' '$2=="fake/b"{print $13; exit}' "$DCQ_HOME/logs/gaps.tsv")" 1
  chk "4 attempt seq 有 2" "$(awk -F'\t' '$2=="fake/b"{print $12; exit}' "$DCQ_HOME/logs/gaps.tsv")" 2
else
  echo "FAIL 4 gaps.tsv 不存在"; fail=1
fi

echo "---"
[ "$fail" = 0 ] && echo "RESULT PASS" || echo "RESULT FAIL"
exit "$fail"
