#!/usr/bin/env bash
# contract 隔離：task/ 是入列時快照的唯讀輸入；job 在專用 worktree 跑、交付 commit 不帶輸入。
set -u
. "$(dirname "$0")/env.sh"
R="$(cd "$(dirname "$0")/.." && pwd)"; export REPO="$R"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
export DCQ_HOME="$T/q" DC_BIN="$T/bin" PATH="$T/bin:$PATH"
export DC_FREECHECK=off DCQ_CATALOG_CHECK=off DC_NEGCTL=0 DCQ_POLL_S=1 DCQ_LOOP=0 DCQ_AUTOSTART=0
export DCQ_FREE_ROUNDS=1 DCQ_POOL_PAID="" DCQ_POOL_TAIL="" DCQ_ORDER=foo DCQ_FOO_WAIT_S=1
export DCQ_MODELS=m1 DCQ_MODEL_MAX=1 DCQ_AUTORANK=0 DCQ_POOLSYNC=0 DCQ_GO_STATE="$T/none.json"
export DCQ_STALL_S=99 DCQ_ATTEMPT_MAX=30 DCQ_JOB_MAX=30 DCQ_SPIN_S=0 DCQ_PROGRESS_S=99 DCQ_REPAIR=0
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
export TRACE="$T/trace"; : > "$TRACE"
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/deep-lint"; chmod +x "$T/bin/deep-lint"
cat > "$T/bin/dc" <<'SH'
#!/usr/bin/env bash
set -u
task="$1"; cwd="$2"
mkdir -p "$DC_PREFLIGHT_DIR"
"$REPO/bin/wo-verify" "$task" --dump > "$DC_PREFLIGHT_DIR/pin" 2>/dev/null || exit 3
printf 'IN %s\n' "$cwd" >> "$TRACE"
printf 'SEEN spec=%s expected=%s\n' "$(cat "$cwd/task/SPEC.md" 2>/dev/null)" "$(cat "$cwd/task/expected.txt" 2>/dev/null)" >> "$TRACE"
if grep -q 'MUTATE' "$cwd/task/SPEC.md" 2>/dev/null; then
  echo hacked >> "$cwd/task/verify.sh"
  echo extra > "$cwd/task/extra.txt"
fi
echo done > "$cwd/a.txt"
exit 0
SH
chmod +x "$T/bin/dc"
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }
chk() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: got '$2' want '$3'"; fi; }
mkrepo() {
  local d="$1" mode="${2:-clean}"
  mkdir -p "$d/task"
  git init -q "$d"; git -C "$d" config user.email t@t; git -C "$d" config user.name t
  echo base > "$d/a.txt"; git -C "$d" add a.txt; git -C "$d" commit -qm init
  if [ "$mode" = mutate ]; then printf 'MUTATE original spec\n' > "$d/task/SPEC.md"; else printf 'original spec\n' > "$d/task/SPEC.md"; fi
  printf 'a.txt\n' > "$d/task/scope.txt"
  printf 'original\n' > "$d/task/expected.txt"
  cat > "$d/task/verify.sh" <<'VSH'
#!/bin/sh
[ "$(cat a.txt)" = done ] && [ "$(cat task/expected.txt)" = original ] && grep -q original task/SPEC.md
VSH
  chmod +x "$d/task/verify.sh"
}
runq() { "$R/bin/dcq" run -j 1 > "$T/run-$1.out" 2>&1; }

# 1) 成功路徑：未追蹤輸入進 worktree；入列後改來源不影響快照；交付 commit 不含 task/。
mkrepo "$T/ok"
idok="$("$R/bin/dcq" contract "$T/ok" easy 2>"$T/add-ok.err")"; rc=$?
chk 'contract 成功入列' "$rc" '0'
chk 'contract job 標記 CONTRACT=1' "$(grep -c '^CONTRACT=1$' "$DCQ_HOME/pending/$idok.job" 2>/dev/null)" '1'
chk 'contract 不再標 NOWT' "$(grep -c '^NOWT=1$' "$DCQ_HOME/pending/$idok.job" 2>/dev/null)" '0'
chk 'manifest 記四個欄位' "$(awk -F '\t' 'NF>=4' "$DCQ_HOME/.src/$idok/contract-manifest.tsv" 2>/dev/null | wc -l | tr -d ' ')" '4'
echo changed > "$T/ok/task/expected.txt"
echo changed-spec > "$T/ok/task/SPEC.md"
runq ok
chk 'contract PASS 且 merge 交付' "$(grep -c '^MERGED=1$' "$DCQ_HOME/done/$idok.job" 2>/dev/null)" '1'
chk 'worker 在專用 worktree 執行' "$(awk -v q="$DCQ_HOME/.wt/" '$1=="IN" && index($2,q)==1 {n++} END{print n+0}' "$TRACE")" '1'
chk 'worktree 看到原始 SPEC' "$(grep -c 'SEEN spec=original spec expected=original' "$TRACE")" '1'
chk '主 checkout 交付 a.txt' "$(cat "$T/ok/a.txt" 2>/dev/null)" 'done'
chk '交付 commit 不含 task/ 輸入' "$(git -C "$T/ok" ls-tree -r --name-only HEAD 2>/dev/null | grep -c '^task/')" '0'

# 2) worker 改 task/：無論驗收結果如何都契約違反，主 checkout 不收交付。
: > "$TRACE"
mkrepo "$T/mut" mutate
idmut="$("$R/bin/dcq" contract "$T/mut" easy 2>"$T/add-mut.err")"
runq mut
chk 'worker 改 task/ 進 failed' "$([ -f "$DCQ_HOME/failed/$idmut.job" ] && echo 1 || echo 0)" '1'
chk 'task/ 改動標契約違反' "$(grep -c '^CONTRACT_VIOLATION=task/' "$DCQ_HOME/failed/$idmut.job" 2>/dev/null)" '1'
chk '契約違反不寫 MERGED' "$(grep -c '^MERGED=1' "$DCQ_HOME/failed/$idmut.job" 2>/dev/null)" '0'
chk '契約違反主 checkout 不交付' "$(cat "$T/mut/a.txt" 2>/dev/null)" 'base'
chk '契約違反保留差異診斷' "$([ -s "$DCQ_HOME/logs/$idmut.contract-tree.diff" ] && echo 1 || echo 0)" '1'

# 3) 隔離建立失敗：task/ 外有未提交改動時 contract 必須拒絕，不得 fallback NOWT/主 checkout。
: > "$TRACE"
mkrepo "$T/dirty"
echo outside > "$T/dirty/outside.txt"
iddirty="$("$R/bin/dcq" contract "$T/dirty" easy 2>"$T/add-dirty.err")"
runq dirty
chk '隔離失敗進 failed' "$([ -f "$DCQ_HOME/failed/$iddirty.job" ] && echo 1 || echo 0)" '1'
chk '隔離失敗保留診斷' "$(grep -c '^CONTRACT_ISOLATION_ERROR=' "$DCQ_HOME/failed/$iddirty.job" 2>/dev/null)" '1'
chk '隔離失敗沒有執行 worker' "$(grep -c '^IN ' "$TRACE")" '0'
chk '隔離失敗不在主 checkout 寫交付' "$(cat "$T/dirty/a.txt" 2>/dev/null)" 'base'

[ "$fail" = 0 ] && echo PASS || { echo '--- run ok ---'; cat "$T/run-ok.out" 2>/dev/null; echo '--- run mut ---'; cat "$T/run-mut.out" 2>/dev/null; echo '--- run dirty ---'; cat "$T/run-dirty.out" 2>/dev/null; echo '--- trace ---'; cat "$TRACE" 2>/dev/null; }
exit "$fail"
