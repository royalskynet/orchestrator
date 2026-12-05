#!/usr/bin/env bash
# zero-live-test：fake-only 閉環。不得呼叫 opencode/Zen/Go/Claude/Codex/Devin。
set -u
. "$(dirname "$0")/env.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'k="$(cat "$FAKE_EXECUTOR_PIDFILE" 2>/dev/null)"; rm -rf "$T"; for p in $k; do kill -9 "$p" 2>/dev/null; done' EXIT
export DC_TEST_MODE=fake-only
export DC_BIN="$T/bin" DC_NEGCTL=0 DC_VERIFY_K=1 DCQ_HOME="$T/q" XDG_CONFIG_HOME="$T/cfg" FAKE_EXECUTOR_PIDFILE="$T/fake-executor.pids"
export DCQ_MODELS=od DCQ_WORKTREE=0 DCQ_STALL_S=3 DCQ_JOB_MAX=9 DCQ_ATTEMPT_MAX=5 DCQ_POLL_S=1 DCQ_KILL_GRACE=1 DCQ_FAIL_TG_EVERY=0
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/deep-lint"; chmod +x "$T/bin/deep-lint"
ln -s "$ROOT/bin/wo-verify" "$T/bin/wo-verify"
# 外部執行入口陷阱：fake-only 真分流時這些檔永遠不該被執行。
for x in opencode claude codex devin curl wget; do
  printf '#!/bin/sh\necho "%s called" >> "%s/external.log"\nexit 99\n' "$x" "$T" > "$T/bin/$x"
  chmod +x "$T/bin/$x"
done
export PATH="$T/bin:$PATH"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }
mkrepo() { rm -rf "$T/w"; mkdir -p "$T/w"; git init -q "$T/w"; echo base > "$T/w/base"; git -C "$T/w" add base; git -C "$T/w" -c user.email=t@t -c user.name=t commit -qm init; }
task() { # $1 behavior, extra writes line optional
  mkrepo
  cat > "$T/task.md" <<EOF2
# task
FAKE: $1
TARGET: result.txt
${2:-writes!: result.txt}
## 驗收
\`\`\`bash
test -f result.txt && grep -qx ok result.txt
\`\`\`
EOF2
}
run_dc() { "$ROOT/bin/dc" "$T/task.md" "$T/w" >"$T/out" 2>&1; echo $?; }

# 1 成功：真 gate + 真 wo-verify 走過，且檔案真的產生。
task success
rc="$(run_dc)"
chk "fake success rc=0" "$rc" 0
chk "fake success 真的有執行產物" "$(cat "$T/w/result.txt" 2>/dev/null)" ok

# 2 驗收失敗：executor 正常結束但結果錯，不得 PASS。
task verify-fail
rc="$(run_dc)"
[ "$rc" != 0 ]; chk "verify-fail 不得 PASS" "$?" 0
chk "verify-fail 真的有執行產物" "$(cat "$T/w/result.txt" 2>/dev/null)" wrong

# 3 越界 strict：writes! 外檔案必被抓。
task stray-write
rc="$(run_dc)"
chk "stray-write rc=5" "$rc" 5
chk "stray-write 有 SCOPE strict" "$(grep -c 'SCOPE=over(strict)' "$T/out" | tr -d ' ')" 1

# 4 竄改驗收：pin 必抓，exit 3。
task tamper-verify
rc="$(run_dc)"
chk "tamper-verify rc=3" "$rc" 3
if grep -q '驗收區塊被改動\|wo-verify rc=3' "$T/out"; then echo "PASS tamper-verify 訊息"; else echo "FAIL tamper-verify 訊息"; fail=1; fi

# --- context: 指令測試（repomix 整合）---
# C1 正常：context 檔案打包成附件餵給 fake executor
mkrepo
echo 'def foo(): return 1' > "$T/w/lib.py"
git -C "$T/w" add lib.py; git -C "$T/w" -c user.email=t@t -c user.name=t commit -qm add-lib
cat > "$T/task.md" <<'EOF2'
context: lib.py
# task
FAKE: success
TARGET: result.txt
writes!: result.txt
## 驗收
```bash
test -f result.txt && grep -qx ok result.txt
```
EOF2
rc="$(run_dc)"
chk "context 正常 rc=0" "$rc" 0
chk "context 附件進 fake" "$(grep -c 'FAKE-ATTACH: context-attach.txt' "$T/out" | tr -d ' ')" 1

# C2 越界路徑 → exit 2
cat > "$T/task.md" <<'EOF2'
context: ../outside.txt
# task
FAKE: success
TARGET: result.txt
writes!: result.txt
## 驗收
```bash
test -f result.txt
```
EOF2
rc="$(run_dc)"
chk "context 越界 rc=2" "$rc" 2

# C3 敏感檔 → exit 2
echo secret > "$T/w/.env"
cat > "$T/task.md" <<'EOF2'
context: .env
# task
FAKE: success
TARGET: result.txt
writes!: result.txt
## 驗收
```bash
test -f result.txt
```
EOF2
rc="$(run_dc)"
chk "context 敏感檔 rc=2" "$rc" 2

# C4 不存在檔 → exit 2
cat > "$T/task.md" <<'EOF2'
context: no-such-file.py
# task
FAKE: success
TARGET: result.txt
writes!: result.txt
## 驗收
```bash
test -f result.txt
```
EOF2
rc="$(run_dc)"
chk "context 不存在 rc=2" "$rc" 2

# C5 repomix 缺席降級：PATH 遮蔽 repomix，工單照跑
mkdir -p "$T/norepomix"
for x in deep-lint wo-verify opencode claude codex devin curl wget; do ln -sf "$T/bin/$x" "$T/norepomix/$x" 2>/dev/null; done
cat > "$T/task.md" <<'EOF2'
context: lib.py
# task
FAKE: success
TARGET: result.txt
writes!: result.txt
## 驗收
```bash
test -f result.txt && grep -qx ok result.txt
```
EOF2
rc="$(DC_REPOMIX=definitely-missing-repomix "$ROOT/bin/dc" "$T/task.md" "$T/w" >"$T/out" 2>&1; echo $?)"
chk "repomix 缺席降級 rc=0" "$rc" 0
chk "repomix 缺席有降級記錄" "$(grep -c 'repomix 不在 PATH' "$T/out" | tr -d ' ')" 1


# 5 假完成：只說完成沒產物，驗收不得過。
task fake-complete
rc="$(run_dc)"
[ "$rc" != 0 ]; chk "fake-complete 不得 PASS" "$?" 0
chk "fake-complete 確實沒產物" "$([ -e "$T/w/result.txt" ]; echo $?)" 1

# 6 非 fake 模型硬拒：測試模式碰到 opencode-go 直接 rc=2，且不執行。
task success
DC_FREE_MODEL='opencode-go/deepseek-v4.1-flash' "$ROOT/bin/dc" "$T/task.md" "$T/w" >"$T/out" 2>&1; rc=$?
chk "opencode-go 模型硬拒 rc=2" "$rc" 2
chk "opencode-go 模型硬拒未執行" "$([ -e "$T/w/result.txt" ]; echo $?)" 1

# 7 dcq 全鏈路：即使 DCQ_MODELS=od，也必須降成 fake/test 並 PASS。
rm -rf "$T/q"; task success
id="$($ROOT/bin/dcq add "$T/task.md" "$T/w" easy 2>"$T/add.err")"
chk "dcq add 產生 id" "$([ -n "$id" ]; echo $?)" 0
timeout 20 "$ROOT/bin/dcq" run -j 1 >"$T/run.out" 2>"$T/run.err"; rc=$?
chk "dcq run rc=0" "$rc" 0
chk "dcq 結果 PASS" "$(grep -c 'PASS model=fake/test' "$T/run.err" | tr -d ' ')" 1
chk "dcq job 只用 fake/test" "$(grep -c '^MODELS=fake/test$' "$T/done/$id.job" 2>/dev/null || grep -c '^MODELS=fake/test$' "$T/q/done/$id.job" 2>/dev/null)" 1

# 8 timeout 清子程序：watchdog 殺 executor 後，ignore-TERM 子程序不能活著。
rm -rf "$T/q"; task timeout
id="$($ROOT/bin/dcq add "$T/task.md" "$T/w" easy 2>"$T/add2.err")"
timeout 25 "$ROOT/bin/dcq" run -j 1 >"$T/run2.out" 2>"$T/run2.err" || true
child="$(cat "$T/w/fake-child.pid" 2>/dev/null || echo missing)"
alive=no; [ "$child" != missing ] && kill -0 "$child" 2>/dev/null && alive=yes
chk "timeout 子程序已清理" "$alive" no
chk "timeout 工單沒有假 PASS" "$([ -e "$T/q/done/$id.job" ]; echo $?)" 1

# 9 repeat-fail：executor 確定性失敗，不得假 PASS、不得無限重試（rc 非零收場）。
task repeat-fail
rc="$(run_dc)"
[ "$rc" != 0 ]; chk "repeat-fail 不得 PASS" "$?" 0
chk "repeat-fail 確實沒產物" "$([ -e "$T/w/result.txt" ]; echo $?)" 1

# 10 crash：executor 突然死亡不留產物，不得假 PASS。
task crash
rc="$(run_dc)"
[ "$rc" != 0 ]; chk "crash 不得 PASS" "$?" 0
chk "crash 確實沒產物" "$([ -e "$T/w/result.txt" ]; echo $?)" 1

# 10b crash 走 dcq：root 死亡後 ignore-TERM 孤兒必須被掃掉（root-centric 謬誤防線）。
rm -rf "$T/q"; task crash
id="$($ROOT/bin/dcq add "$T/task.md" "$T/w" easy 2>/dev/null)"
timeout 25 "$ROOT/bin/dcq" run -j 1 >"$T/runc.out" 2>"$T/runc.err" || true
child="$(cat "$T/w/fake-child.pid" 2>/dev/null || echo missing)"
alive=no; [ "$child" != missing ] && kill -0 "$child" 2>/dev/null && alive=yes
chk "crash 孤兒子程序已清理" "$alive" no
chk "crash 工單沒有假 PASS" "$([ -e "$T/q/done/$id.job" ]; echo $?)" 1

# 11 slow-burn：有輸出但沒進展，watchdog 應記 slow 而非 stall——stall＝無輸出、slow＝有輸出沒進展，
# 兩者混淆會讓 STALL_S 校準數據被污染（gaps.tsv 是校準唯一依據）。
rm -rf "$T/q"; task slow-burn
id="$($ROOT/bin/dcq add "$T/task.md" "$T/w" easy 2>/dev/null)"
timeout 25 "$ROOT/bin/dcq" run -j 1 >"$T/run3.out" 2>"$T/run3.err" || true
chk "slow-burn 記 slow" "$(awk -F'\t' '$5=="slow"{n++} END{print n+0}' "$T/q/logs/gaps.tsv" 2>/dev/null)" 1
chk "slow-burn 沒記 stall" "$(awk -F'\t' '$5=="stall"{n++} END{print n+0}' "$T/q/logs/gaps.tsv" 2>/dev/null)" 0
chk "slow-burn 工單沒有假 PASS" "$([ -e "$T/q/done/$id.job" ]; echo $?)" 1

# 12 partial-write：scope 外相似檔名必被抓（strict 不是 prefix 比對）。
task partial-write
rc="$(run_dc)"
chk "partial-write rc=5" "$rc" 5
chk "partial-write 有 SCOPE strict" "$(grep -c 'SCOPE=over(strict)' "$T/out" | tr -d ' ')" 1

# 全部測試期間，外部 executor stub 零呼叫。
chk "外部 executor／網路呼叫數為 0" "$([ -e "$T/external.log" ]; echo $?)" 1

exit "$fail"
