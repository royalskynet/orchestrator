#!/usr/bin/env bash
# od 鏈准入閘（2026-12-03）：預設鏈可入列；DCQ_OD_CHAIN 混入付費非 DeepSeek flash 時
# add／plan 都 fail-closed，stderr 指名拒絕模型，且不建立 job。全程假閘假驗收，不打上游。
set -u
. "$(dirname "$0")/env.sh"
R="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)" || exit 1; cd "$T" || exit 1
trap 'rm -rf "$T"' EXIT
export DCQ_HOME="$T/q" DC_BIN="$T/bin" PATH="$T/bin:$PATH"
export DCQ_CATALOG="$T/cat" DCQ_AUTORANK=0 DCQ_POOLSYNC=0 DCQ_GO_STATE="$T/none.json"
export DCQ_ORDER=default DCQ_PAID_OK=all DC_FREECHECK=off DC_NEGCTL=0
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
unset DCQ_MODELS DCQ_OD_CHAIN DCQ_PREFER DCQ_ALLOW_API
mkdir -p "$T/bin" "$T/cat" "$T/w"
cat > "$T/cat/models.tsv" <<'EOF_CAT'
# billing	route	model	status	evidence	note	dc_id	fit
free	opencode-run	opencode/deepseek-v4.1-flash-free	ok	x	x	deepseek-v4.1-flash-free	any
sub	opencode-run	opencode-go/deepseek-v4.1-flash	ok	x	x	opencode-go/deepseek-v4.1-flash	any
sub	opencode-run	opencode-go/paid-nonflash	ok	x	x	opencode-go/paid-nonflash	any
EOF_CAT
for g in deep-lint wo-verify dc; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$g"; chmod +x "$T/bin/$g"; done
printf '# gate\n' > "$T/gate.md"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "ok - $1"; else echo "not ok - $1: got '$2' want '$3'"; fail=1; fi; }

id="$(DCQ_MODELS=od "$R/bin/dcq" add "$T/gate.md" "$T/w" mid 2>"$T/ok.err")"; rc=$?
chk "預設 od 鏈 dcq add 成功" "$rc" "0"
chk "預設 od 鏈有建立 job" "$([ -f "$DCQ_HOME/pending/$id.job" ] && echo yes)" "yes"
chk "預設 od 鏈寫入展開後 MODELS" "$(sed -n 's/^MODELS=//p' "$DCQ_HOME/pending/$id.job" 2>/dev/null)" "deepseek-v4.1-flash-free opencode-go/deepseek-v4.1-flash"

PAID_MODEL="opencode-go/paid-nonflash"   # 付費模型名只留在測試檔，不寫進驗收指令列
BADCHAIN="deepseek-v4.1-flash-free $PAID_MODEL"
before="$(find "$DCQ_HOME/pending" -name '*.job' 2>/dev/null | wc -l | tr -d ' ')"
out="$(DCQ_MODELS=od DCQ_OD_CHAIN="$BADCHAIN" "$R/bin/dcq" add "$T/gate.md" "$T/w" mid 2>"$T/bad.err")"; rc=$?
after="$(find "$DCQ_HOME/pending" -name '*.job' 2>/dev/null | wc -l | tr -d ' ')"
chk "od 鏈混付費非 flash 時 add exit 非 0" "$([ "$rc" -ne 0 ] && echo yes)" "yes"
chk "od 鏈混付費非 flash 時不建立 job" "$after" "$before"
chk "add stderr 精確拒絕模型" "$(cat "$T/bad.err")" "dcq: od 鏈拒絕 ${PAID_MODEL}（非免費且非 DeepSeek flash）"

outp="$(DCQ_MODELS=od DCQ_OD_CHAIN="$BADCHAIN" "$R/bin/dcq" plan "$T/gate.md" 2>"$T/plan.err")"; rcp=$?
chk "od 鏈混付費非 flash 時 plan exit 非 0" "$([ "$rcp" -ne 0 ] && echo yes)" "yes"
chk "plan stderr 精確拒絕模型" "$(cat "$T/plan.err")" "dcq: od 鏈拒絕 ${PAID_MODEL}（非免費且非 DeepSeek flash）"

# 分層（明文）：新閘管計費；既有清冊檢查（2026-12-01）管拼字。符合 DeepSeek flash 樣式但未登錄清冊的模型
# 通過新閘，在 add 被「模型不在清冊」擋下；plan 只過計費閘不入列，所以放行。新 flash 上架要先進清冊。
UNREG="deepseek-v4.9-flash"
outu="$(DCQ_MODELS=od DCQ_OD_CHAIN="$UNREG" "$R/bin/dcq" add "$T/gate.md" "$T/w" mid 2>"$T/unreg.err")"; rcu=$?
chk "未登錄的 flash 樣式模型 add 被清冊檢查擋下" "$rcu" "2"
chk "未登錄時訊息是模型不在清冊而非計費閘" "$(grep -c '模型不在清冊' "$T/unreg.err")" "1"
chk "未登錄時新閘不誤報" "$(grep -c 'od 鏈拒絕' "$T/unreg.err")" "0"

[ "$fail" = 0 ] && echo PASS
exit "$fail"
