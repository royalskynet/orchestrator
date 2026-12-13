#!/usr/bin/env bash
# preflight 完整性集中判定（slice1）：gate 是唯一判定處，dc/dcq 共用其結果。
# 假 executor／假 wo-verify，不打上游、不用網路。
set -u
. "$(dirname "$0")/env.sh"
REPO="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
mkdir -p "$T/bin" "$T/cfg/opencode"
export DC_BIN="$T/bin" PATH="$T/bin:$PATH" DCQ_HOME="$T/q" XDG_CONFIG_HOME="$T/cfg"
export DC_FREECHECK=off DC_NO_TIMEOUT_WARN=1 DC_NEGCTL=0 DC_VERIFY_K=1 DCQ_POLL_S=1
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
export DCQ_FREE_ROUNDS=1 DCQ_POOL_PAID="" DCQ_POOL_TAIL="" DCQ_ORDER=default
unset DC_LOCK_HELD
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }

# 假 wo-verify：能抽出固定驗收；動工後 done 存在才過。dc 的 lint/negctl 在測試中關掉，
# 這裡測的是憑證完整性，不是 lint 本身。
cat > "$T/bin/wo-verify" <<'EOS'
#!/usr/bin/env bash
case "$*" in
  *--dump*) printf '%s\n' 'test -f done' ;;
  *--pinned*) test -f done ;;
  *) exit 0 ;;
esac
EOS
cat > "$T/bin/opencode" <<'EOS'
#!/usr/bin/env bash
for t in ${FAKE_TARGETS:-}; do mkdir -p "$(dirname "$t")"; echo x > "$t"; done
exit 0
EOS
printf '#!/bin/sh\nexit 0\n' > "$T/bin/deep-lint"
chmod +x "$T/bin/wo-verify" "$T/bin/opencode" "$T/bin/deep-lint"

mkrepo() { git init -q "$1"; echo base > "$1/base.txt"; git -C "$1" add base.txt; git -C "$1" -c user.email=t@t -c user.name=t commit -q -m init; }
verify_block='## 驗收
```bash
test -f done
```'

# A. 合法重用：同一 HEAD 可再派 executor；重用前驗過 receipt/pin/scope/pinfiles。
mkdir -p "$T/repo-ok"; mkrepo "$T/repo-ok"
printf '# ok\nwrites: done\n%s\n' "$verify_block" > "$T/ok.md"
mkdir -p "$T/pf-ok"
FAKE_TARGETS="$T/repo-ok/done" DC_PREFLIGHT_DIR="$T/pf-ok" "$REPO/bin/dc" "$T/ok.md" "$T/repo-ok" >"$T/ok1.out" 2>&1; rc1=$?
rm -f "$T/repo-ok/marker"
FAKE_TARGETS="$T/repo-ok/marker" DC_PREFLIGHT_DIR="$T/pf-ok" "$REPO/bin/dc" "$T/ok.md" "$T/repo-ok" >"$T/ok2.out" 2>&1; rc2=$?
chk "合法 preflight 重用 rc=0" "$rc2" "0"
chk "合法重用確實再派 executor" "$([ -f "$T/repo-ok/marker" ] && echo yes || echo no)" "yes"
chk "首次 dc 跑通建立重用基線" "$rc1" "0"

# B. 同一 HEAD 的未提交污染不能視為乾淨 baseline；目前設計是列入 scope.evidence，且不覆寫首次快照。
echo pollution > "$T/repo-ok/polluted.txt"
cp "$T/pf-ok/scope.prehash" "$T/prehash-before"
DC_PREFLIGHT_DIR="$T/pf-ok" "$REPO/bin/gate" preflight "$T/ok.md" "$T/repo-ok" "$T/pf-ok" >"$T/pollute.out" 2>&1; prc=$?
chk "同 HEAD 污染重用仍可判定 rc=0" "$prc" "0"
chk "同 HEAD 污染列入 scope 證據" "$(grep -c '^polluted.txt$' "$T/pf-ok/scope.evidence" 2>/dev/null)" "1"
chk "污染證據不覆寫首次 scope 快照" "$(cmp -s "$T/pf-ok/scope.prehash" "$T/prehash-before" && echo yes || echo no)" "yes"

# C. pin 被改：direct gate 與 dc 都 rc=2；dc 不派 executor。
mkdir -p "$T/repo-alt"; mkrepo "$T/repo-alt"
printf '# alt\nwrites: done\n%s\n' "$verify_block" > "$T/alt.md"
mkdir -p "$T/pf-alt"
FAKE_TARGETS="$T/repo-alt/done" DC_PREFLIGHT_DIR="$T/pf-alt" "$REPO/bin/dc" "$T/alt.md" "$T/repo-alt" >"$T/alt1.out" 2>&1
printf 'echo tampered\n' >> "$T/pf-alt/pin"
rm -f "$T/repo-alt/alt-marker"
"$REPO/bin/gate" preflight "$T/alt.md" "$T/repo-alt" "$T/pf-alt" >"$T/alt-gate.out" 2>&1; grc=$?
FAKE_TARGETS="$T/repo-alt/alt-marker" DC_PREFLIGHT_DIR="$T/pf-alt" "$REPO/bin/dc" "$T/alt.md" "$T/repo-alt" >"$T/alt-dc.out" 2>&1; drc=$?
chk "direct gate 對 altered pin rc=2" "$grc" "2"
chk "dc 對 altered pin rc=2" "$drc" "2"
chk "altered pin 不派 executor" "$([ -f "$T/repo-alt/alt-marker" ] && echo ran || echo skipped)" "skipped"

# D. receipt 缺件：direct gate 與 dc 都 fail-closed rc=2；dc 不派 executor。
mkdir -p "$T/repo-miss"; mkrepo "$T/repo-miss"
printf '# miss\nwrites: done\n%s\n' "$verify_block" > "$T/miss.md"
mkdir -p "$T/pf-miss"
FAKE_TARGETS="$T/repo-miss/done" DC_PREFLIGHT_DIR="$T/pf-miss" "$REPO/bin/dc" "$T/miss.md" "$T/repo-miss" >"$T/miss1.out" 2>&1
rm -f "$T/pf-miss/receipt"
rm -f "$T/repo-miss/miss-marker"
"$REPO/bin/gate" preflight "$T/miss.md" "$T/repo-miss" "$T/pf-miss" >"$T/miss-gate.out" 2>&1; grc=$?
FAKE_TARGETS="$T/repo-miss/miss-marker" DC_PREFLIGHT_DIR="$T/pf-miss" "$REPO/bin/dc" "$T/miss.md" "$T/repo-miss" >"$T/miss-dc.out" 2>&1; drc=$?
chk "direct gate 對缺 receipt rc=2" "$grc" "2"
chk "dc 對缺 receipt rc=2" "$drc" "2"
chk "缺 receipt 不派 executor" "$([ -f "$T/repo-miss/miss-marker" ] && echo ran || echo skipped)" "skipped"

# E. stale pin：HEAD 前進後 direct gate 與 dc 都 rc=2。
mkdir -p "$T/repo-stale"; mkrepo "$T/repo-stale"
printf '# stale\nwrites: done\n%s\n' "$verify_block" > "$T/stale.md"
mkdir -p "$T/pf-stale"
FAKE_TARGETS="$T/repo-stale/done" DC_PREFLIGHT_DIR="$T/pf-stale" "$REPO/bin/dc" "$T/stale.md" "$T/repo-stale" >"$T/stale1.out" 2>&1
echo external > "$T/repo-stale/external.txt"; git -C "$T/repo-stale" add external.txt; git -C "$T/repo-stale" -c user.email=t@t -c user.name=t commit -q -m external
rm -f "$T/repo-stale/stale-marker"
"$REPO/bin/gate" preflight "$T/stale.md" "$T/repo-stale" "$T/pf-stale" >"$T/stale-gate.out" 2>&1; grc=$?
FAKE_TARGETS="$T/repo-stale/stale-marker" DC_PREFLIGHT_DIR="$T/pf-stale" "$REPO/bin/dc" "$T/stale.md" "$T/repo-stale" >"$T/stale-dc.out" 2>&1; drc=$?
chk "direct gate 對 stale pin rc=2" "$grc" "2"
chk "dc 對 stale pin rc=2" "$drc" "2"
chk "stale pin 不派 executor" "$([ -f "$T/repo-stale/stale-marker" ] && echo ran || echo skipped)" "skipped"

# F. dcq retry 清場：worker commit 後只准回到 preflight scope.head，不可無目標 reset。
# 第一個模型 commit 後回 rc=3；dcq 必須清回 scope.head 再派第二個模型。
cat > "$T/bin/dc" <<'EOS'
#!/usr/bin/env bash
task="$1"; cwd="$2"
mkdir -p "$DC_PREFLIGHT_DIR"
if [ ! -s "$DC_PREFLIGHT_DIR/scope.head" ]; then git -C "$cwd" rev-parse HEAD > "$DC_PREFLIGHT_DIR/scope.head"; fi
"$REPO/bin/wo-verify" "$task" --dump > "$DC_PREFLIGHT_DIR/pin" 2>/dev/null || printf 'test -f done\n' > "$DC_PREFLIGHT_DIR/pin"
echo "IN $cwd" >> "$TRACE"
cd "$cwd" || exit 2
if [ ! -f "$TRACE.committed" ]; then
  : > "$TRACE.committed"
  echo worker > worker.txt
  git add worker.txt
  git -c user.email=t@t -c user.name=t commit -q -m worker-commit
  exit 3
fi
# 第二隻看到 worker commit 已不在 HEAD、工作樹也乾淨才放行。
[ "$(git rev-parse HEAD)" = "$(cat "$DC_PREFLIGHT_DIR/scope.head")" ] || exit 9
[ -z "$(git status --porcelain)" ] || exit 8
touch done
exit 0
EOS
chmod +x "$T/bin/dc"
mkdir -p "$T/repo-dcq"; mkrepo "$T/repo-dcq"
printf '# cleanup\nwrites: done\n%s\n' "$verify_block" > "$T/cleanup.md"
export TRACE="$T/dcq-trace"; : > "$TRACE"
"$REPO/bin/dcq" add "$T/cleanup.md" "$T/repo-dcq" >"$T/add.out" 2>&1
DCQ_MODELS="m1 m2" "$REPO/bin/dcq" run -j 1 >"$T/dcq-run.out" 2>&1; qrc=$?
baseline="$(git -C "$T/repo-dcq" rev-parse HEAD)"
chk "dcq baseline 清場後完成" "$qrc" "0"
chk "dcq 有派第二個模型" "$(grep -c '^IN ' "$TRACE" 2>/dev/null)" "2"
chk "dcq 記錄回 scope.head baseline" "$(grep -c 'worktree 已重置回 scope.head baseline' "$T/dcq-run.out")" "1"
chk "dcq 未記 cleanup failed" "$(grep -R -l '^CLEANUP=failed' "$DCQ_HOME" 2>/dev/null | wc -l | tr -d ' ')" "0"
chk "worker commit 未留在主 checkout" "$(git -C "$T/repo-dcq" log --format=%s --grep=worker-commit | wc -l | tr -d ' ')" "0"

if [ "$fail" != 0 ]; then
  echo "--- ok2 ---"; cat "$T/ok2.out" 2>/dev/null
  echo "--- pollute ---"; cat "$T/pollute.out" 2>/dev/null
  echo "--- alt gate/dc ---"; cat "$T/alt-gate.out" "$T/alt-dc.out" 2>/dev/null
  echo "--- miss gate/dc ---"; cat "$T/miss-gate.out" "$T/miss-dc.out" 2>/dev/null
  echo "--- stale gate/dc ---"; cat "$T/stale-gate.out" "$T/stale-dc.out" 2>/dev/null
  echo "--- dcq run ---"; cat "$T/dcq-run.out" 2>/dev/null
  echo FAIL
else echo PASS; fi
exit "$fail"
