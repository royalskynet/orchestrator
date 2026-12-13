#!/usr/bin/env bash
# slice2：逐 attempt ledger 與跨 attempt 歸因。全 fake executor、暫存 git repo、暫存 DCQ_HOME、不連網。
set -u
. "$(dirname "$0")/env.sh"
R="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
export DCQ_HOME="$T/q" DC_BIN="$T/bin" PATH="$T/bin:$PATH"
export DC_FREECHECK=off DCQ_CATALOG_CHECK=off DC_NEGCTL=0 DCQ_POLL_S=1 DCQ_LOOP=0 DCQ_AUTOSTART=0 DCQ_WORKTREE=0
export DCQ_FREE_ROUNDS=1 DCQ_POOL_PAID="" DCQ_POOL_TAIL="" DCQ_ORDER=foo DCQ_FOO_WAIT_S=1
export DCQ_MODELS="m1 m2"
export DCQ_AUTORANK=0 DCQ_POOLSYNC=0 DCQ_GO_STATE="$T/none.json" DCQ_UPSTREAM_COOL_S=2
export DCQ_STALL_S=99 DCQ_ATTEMPT_MAX=30 DCQ_JOB_MAX=30 DCQ_SPIN_S=0 DCQ_PROGRESS_S=99 DCQ_REPAIR=0
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/deep-lint"; chmod +x "$T/bin/deep-lint"
printf '#!/bin/sh\ncase "$*" in *--dry*) exit 0;; esac\nexit 1\n' > "$T/bin/wo-verify"; chmod +x "$T/bin/wo-verify"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }
mkrepo() { rm -rf "$T/w"; mkdir -p "$T/w"; git init -q "$T/w"; echo base > "$T/w/a.txt"; git -C "$T/w" add a.txt; git -C "$T/w" -c user.email=t@t -c user.name=t commit -qm init; }
mktask() { printf '# %s\nwrites!: a.txt extra.txt\n## 驗收\n```bash\nexit 0\n```\n' "$1" > "$T/$1.md"; }
resetq() { rm -rf "$DCQ_HOME"; mkdir -p "$DCQ_HOME"; }
ledger_file() { find "$DCQ_HOME/ledger" -name attempts.jsonl 2>/dev/null | head -1; }
jcount() { jq -sc "$1" "$(ledger_file)" 2>/dev/null; }
cat > "$T/bin/dc" <<'SH'
#!/usr/bin/env bash
set -u
task="$1"; cwd="$2"; n="$(basename "$task" .md)"; m="$DC_FREE_MODEL"
echo "IN $n $m" >> "$TRACE"
case "$n:$m" in
  wc:m1) echo worker >> "$cwd/a.txt"; git -C "$cwd" add a.txt; git -C "$cwd" -c user.email=t@t -c user.name=t commit -qm worker >/dev/null 2>&1; exit 1 ;;
  wd:m1) echo dirty >> "$cwd/a.txt"; echo untracked > "$cwd/extra.txt"; exit 1 ;;
  ed:m1) if [ -f "$cwd/.second" ]; then exit 0; else touch "$cwd/.second"; echo 'dc: 上游限流'; exit 1; fi ;;
  *) exit 0 ;;
esac
SH
chmod +x "$T/bin/dc"
export TRACE="$T/trace"; : > "$TRACE"
dcq() { "$R/bin/dcq" "$@"; }
runjob() { mktask "$1"; dcq add "$T/$1.md" "$T/w" >/dev/null 2>&1; dcq run -j 1 >"$T/$1.run.out" 2>&1; }

# WORKER_COMMIT：m1 自己 commit 後失敗，m2 start 應接續上一份 end 並分類 WORKER_COMMIT
resetq; mkrepo; runjob wc
lf="$(ledger_file)"
chk "WORKER_COMMIT ledger 存在" "$([ -s "$lf" ] && echo 1 || echo 0)" 1
chk "WORKER_COMMIT 每次 attempt 有 start/end" "$(jcount '[.[]|select(.phase=="end")]|length')" "$(jcount '[.[]|select(.phase=="start")]|length')"
chk "WORKER_COMMIT 分類" "$(jcount '[.[]|select(.phase=="start" and .classification=="WORKER_COMMIT")]|length')" 1
chk "WORKER_COMMIT 欄位齊" "$(jq -r 'select(.phase=="start")|[has("job_id"),has("generation_id"),has("attempt"),has("model"),has("cwd"),has("head"),has("index_tree"),has("tracked_diff_digest"),has("untracked_manifest_digest"),has("contract_digest"),has("ts")]|all' "$lf" 2>/dev/null | sort -u | tr '\n' ' ' | sed 's/ $//')" "true"

# WORKER_DIRTY：m1 未提交 tracked/untracked 改動，m2 start 分類 WORKER_DIRTY
resetq; mkrepo; runjob wd
chk "WORKER_DIRTY 分類" "$(jcount '[.[]|select(.phase=="start" and .classification=="WORKER_DIRTY")]|length')" 1

# ENV_DRIFT：m1 回上游限流進 2s 冷卻；測試在第一次 end 後、重試 start 前外部改 repo
resetq; mkrepo; mktask ed; dcq add "$T/ed.md" "$T/w" >/dev/null 2>&1
dcq run -j 1 >"$T/ed.run.out" 2>&1 & rp=$!
for i in $(seq 1 200); do lf="$(ledger_file)"; [ -n "$lf" ] && jq -e 'select(.phase=="end")' "$lf" >/dev/null 2>&1 && break; sleep 0.02; done
echo external > "$T/w/outside.txt"; echo external >> "$T/w/a.txt"
wait "$rp" 2>/dev/null
chk "ENV_DRIFT 外部注入有發生" "$(test -f "$T/w/outside.txt" && echo 1 || echo 0)" 1
chk "ENV_DRIFT 分類" "$(jcount '[.[]|select(.phase=="start" and .classification=="ENV_DRIFT")]|length')" 1
# 外部漂移不得當成下一 worker 的產出：ENV_DRIFT 後 handoff 不列 git status 檔案
chk "ENV_DRIFT handoff 不列外部檔" "$(grep -R -l 'outside.txt' "$DCQ_HOME/logs"/*.out 2>/dev/null | wc -l | tr -d ' ')" 0

[ "$fail" = 0 ] && echo PASS
exit "$fail"
