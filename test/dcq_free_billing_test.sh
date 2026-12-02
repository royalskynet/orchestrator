#!/usr/bin/env bash
# M2：ORDER=free 不得派付費或 billing 不明模型；fake-only，不打上游。
set -u
. "$(dirname "$0")/env.sh"
R="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)" || exit 1; [ -d "$T" ] || exit 1; cd "$T" || exit 1
trap '[ -n "$T" ] && [ -d "$T" ] && [ "$T" != "$R" ] && case "$T" in "${TMPDIR:-/tmp}"*|/tmp/*|/var/folders/*) rm -rf "$T" ;; esac' EXIT
export DC_BIN="$T/bin" PATH="$T/bin:$PATH"
export DC_FREECHECK=off DC_NEGCTL=0 DCQ_POLL_S=1 DCQ_AUTORANK=0 DCQ_POOLSYNC=0 DCQ_GO_STATE="$T/none.json"
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json" DCQ_FREE_ROUNDS=1 DCQ_JOB_MAX=20
export DCQ_POOL_GO="" DCQ_POOL_PAID="" DCQ_POOL_CLAUDE="" DCQ_PAID_OK=all DCQ_CATALOG="$T/cat"
unset DCQ_MODELS DCQ_PREFER DCQ_ALLOW_API
mkdir -p "$T/bin" "$T/w" "$T/cat" "$T/home"
cat > "$T/cat/models.tsv" <<'EOF_CAT'
# billing	route	model	status	evidence	note	dc_id	fit
free	opencode-run	opencode/freepass	ok	x	x	freepass	any
free	opencode-run	opencode/freefail	ok	x	x	freefail	any
sub	opencode-run	opencode-go/paid	ok	x	x	opencode-go/paid	any
mystery	opencode-run	mystery/unknown	ok	x	x	mystery/unknown	any
EOF_CAT
cat > "$T/bin/dc" <<'EOF_DC'
#!/usr/bin/env bash
n="$(sed -n 's/^# //p' "$1" | head -n 1)"
echo "$n ${DC_FREE_MODEL}" >> "$TRACE"
case "$n" in *fail*) exit 1 ;; esac
exit 0
EOF_DC
chmod +x "$T/bin/dc"
for g in deep-lint wo-verify; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$g"; chmod +x "$T/bin/$g"; done
export TRACE="$T/trace"; : > "$TRACE"
printf '# zpass\n' > "$T/zpass.md"; printf '# zabsent\n' > "$T/zabsent.md"; printf '# zfail\n' > "$T/zfail.md"; printf '# jmpaid\n' > "$T/jmpaid.md"; printf '# jmunknown\n' > "$T/jmunknown.md"; printf '# defpaid\n' > "$T/defpaid.md"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "ok - $1"; else echo "not ok - $1: got '$2' want '$3'"; fail=1; fi; }
runq() { export DCQ_HOME="$T/$1"; mkdir -p "$DCQ_HOME"; shift; env HOME="$T/home" DCQ_HOME="$DCQ_HOME" "$@" >"$T/runlast.out" 2>&1; }

# 陽性對照：free 工單可派 catalog billing=free 的模型
runq q1 "$R/bin/dcq" add "$T/zpass.md" "$T/w" mid
DCQ_ORDER=free runq q1 "$R/bin/dcq" add "$T/zpass.md" "$T/w" mid >/dev/null
rm -f "$DCQ_HOME/pending/"*.job 2>/dev/null
DCQ_ORDER=free runq q1 "$R/bin/dcq" add "$T/zpass.md" "$T/w" mid >/dev/null
DCQ_POOL_ZEN=freepass runq q1 "$R/bin/dcq" run -j 1
chk "free order 可派 billing=free" "$(grep '^zpass ' "$TRACE" | cut -d' ' -f2 | sort -u | tr '\n' ' ')" "freepass "

# 相容對照：catalog 無列的測試／操作員覆寫模型不當未知風險阻斷（逐單未知在生產會被 add validation 擋）
export DCQ_HOME="$T/q0"; mkdir -p "$DCQ_HOME"
DCQ_CATALOG_CHECK=off DCQ_ORDER=free DCQ_MODELS=zz runq q0 "$R/bin/dcq" add "$T/zabsent.md" "$T/w" mid >/dev/null
runq q0 "$R/bin/dcq" run -j 1
chk "catalog 無列的測試替身保持相容" "$(grep -c '^zabsent zz$' "$TRACE" 2>/dev/null)" "1"

# ORDER=free + 逐單 MODELS=sub：不得派；現行破口會派 opencode-go/paid
export DCQ_HOME="$T/q2"; mkdir -p "$DCQ_HOME"
DCQ_ORDER=free DCQ_MODELS=opencode-go/paid runq q2 "$R/bin/dcq" add "$T/jmpaid.md" "$T/w" mid >/dev/null
runq q2 "$R/bin/dcq" run -j 1
cp "$T/runlast.out" "$T/out-q2"
chk "free order 不派逐單 sub 模型" "$(grep -c '^jmpaid opencode-go/paid$' "$TRACE" 2>/dev/null)" "0"
chk "逐單 sub 模型被擋後落 failed" "$(ls "$DCQ_HOME"/failed/*-jmpaid.job 2>/dev/null | wc -l | tr -d ' ')" "1"

# ORDER=free + 逐單 MODELS=billing unknown：不得派
export DCQ_HOME="$T/q3"; mkdir -p "$DCQ_HOME"
DCQ_ORDER=free DCQ_MODELS=mystery/unknown runq q3 "$R/bin/dcq" add "$T/jmunknown.md" "$T/w" mid >/dev/null
runq q3 "$R/bin/dcq" run -j 1
cp "$T/runlast.out" "$T/out-q3"
chk "free order 不派 billing unknown 模型" "$(grep -c '^jmunknown mystery/unknown$' "$TRACE" 2>/dev/null)" "0"
chk "billing unknown 被擋後落 failed" "$(ls "$DCQ_HOME"/failed/*-jmunknown.job 2>/dev/null | wc -l | tr -d ' ')" "1"

# free 主池失敗後，ORDER=free 不得落進被付費污染的 tail_pool
export DCQ_HOME="$T/q4"; mkdir -p "$DCQ_HOME"
DCQ_ORDER=free runq q4 "$R/bin/dcq" add "$T/zfail.md" "$T/w" mid >/dev/null
DCQ_POOL_ZEN=freefail DCQ_POOL_TAIL=opencode-go/paid runq q4 "$R/bin/dcq" run -j 1
cp "$T/runlast.out" "$T/out-q4"
chk "free order 主池失敗仍不派付費 tail" "$(grep -c '^zfail opencode-go/paid$' "$TRACE" 2>/dev/null)" "0"
chk "free order 有真跑免費主池" "$(grep -c '^zfail freefail$' "$TRACE" 2>/dev/null)" "1"

# 邊界對照：ORDER=default 逐單指定 sub 模型仍准派（M2 不得影響 od/default 語義）
export DCQ_HOME="$T/q5"; mkdir -p "$DCQ_HOME"
DCQ_ORDER=default DCQ_MODELS=opencode-go/paid runq q5 "$R/bin/dcq" add "$T/defpaid.md" "$T/w" mid >/dev/null
runq q5 "$R/bin/dcq" run -j 1
chk "default order 逐單 sub 模型不受 M2 影響" "$(grep -c '^defpaid opencode-go/paid$' "$TRACE" 2>/dev/null)" "1"

[ "$fail" = 0 ] || { echo "--- last run ---"; cat "$T/runlast.out"; echo "--- trace ---"; cat "$TRACE"; for f in "$T"/out-q*; do echo "--- $f ---"; cat "$f"; done; ls -la "$T"/q2/pending "$T"/q2/running "$T"/q2/failed 2>/dev/null; }
[ "$fail" = 0 ] && echo PASS
exit "$fail"
