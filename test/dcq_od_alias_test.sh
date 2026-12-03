#!/usr/bin/env bash
# 派od 別名（2026-11-30）：DCQ_MODELS=od 在 dcq add 時展開成「Zen 免費 deepseek-v4.1-flash-free → opencode-go/deepseek-v4.1-flash」寫進工單；
# od 清單不得含 opencode-go/*-free（使用者定）；免費過了就不碰訂閱，全敗不換層。假 dc，只記模型，不打上游。
set -u
. "$(dirname "$0")/env.sh"
R="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)" || exit 1; [ -d "$T" ] || exit 1; cd "$T" || exit 1
trap '[ -n "$T" ] && [ -d "$T" ] && [ "$T" != "$R" ] && case "$T" in "${TMPDIR:-/tmp}"*|/tmp/*|/var/folders/*) rm -rf "$T" ;; esac' EXIT
export DCQ_HOME="$T/q" DC_BIN="$T/bin" PATH="$T/bin:$PATH"
export DC_FREECHECK=off DC_NEGCTL=0 DCQ_POLL_S=1 DCQ_AUTORANK=0 DCQ_POOLSYNC=0 DCQ_GO_STATE="$T/none.json"
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json" DCQ_FREE_ROUNDS=1 DCQ_ORDER=default
export DCQ_JOB_MAX=20
# 各層都放了別的貨：od 單全敗時不得碰到它們
export DCQ_POOL_GO="" DCQ_POOL_TAIL="omniroute/t1" DCQ_POOL_PAID="opencode-go/g1" DCQ_POOL_ZEN="zz" DCQ_PAID_OK=all
unset DCQ_MODELS DCQ_PREFER DCQ_ALLOW_API DCQ_OD_CHAIN
export DCQ_CATALOG_CHECK=off   # 測試用假模型名，豁免清冊驗證
mkdir -p "$T/bin" "$T/w1" "$T/w2"
cat > "$T/bin/dc" <<'EOF'
#!/usr/bin/env bash
n="$(sed -n 's/^# //p' "$1" | head -n 1)"
echo "$n ${DC_MODEL:-$DC_FREE_MODEL}" >> "$TRACE"
[ "$n" != f ] || exit 1
exit 0
EOF
for g in deep-lint wo-verify; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$g"; done
chmod +x "$T/bin/"*
export TRACE="$T/trace"; : > "$TRACE"
printf '# m\n' > "$T/m.md"; printf '# f\n' > "$T/f.md"

fail=0
chk() { if [ "$2" = "$3" ]; then echo "ok - $1"; else echo "not ok - $1: got '$2' want '$3'"; fail=1; fi; }
CHAIN="deepseek-v4.1-flash-free opencode-go/deepseek-v4.1-flash"

idm="$(DCQ_MODELS=od "$R/bin/dcq" add "$T/m.md" "$T/w1" mid 2>/dev/null)"
chk "DCQ_MODELS=od 展開成預設鏈寫進工單" "$(sed -n 's/^MODELS=//p' "$DCQ_HOME/pending/$idm.job")" "$CHAIN"
got="$(sed -n 's/^MODELS=//p' "$DCQ_HOME/pending/$idm.job")"
chk "od 清單不含 Go 免費模型" "$(echo "$got" | tr ' ' '\n' | grep -c '^opencode-go/.*-free$')" "0"
chk "鏈尾是 Go flash" "${got##* }" "opencode-go/deepseek-v4.1-flash"

DCQ_ALLOWED_FAILS=9 "$R/bin/dcq" run -j 1 >"$T/run.out" 2>&1
chk "免費那隻過了就不碰訂閱 flash" "$(grep '^m ' "$TRACE" | cut -d' ' -f2 | tr '\n' ' ')" "deepseek-v4.1-flash-free "

: > "$TRACE"
DCQ_MODELS=od "$R/bin/dcq" add "$T/f.md" "$T/w2" mid >/dev/null 2>&1
DCQ_ALLOWED_FAILS=9 "$R/bin/dcq" run -j 1 >"$T/run2.out" 2>&1
chk "全敗照鏈序：Zen 免費、Go flash，不換層" "$(grep '^f ' "$TRACE" | cut -d' ' -f2 | tr '\n' ' ')" "$CHAIN "
chk "全敗落 failed" "$(ls "$DCQ_HOME/failed" 2>/dev/null | grep -c -- '-f\.job$')" "1"

ido="$(DCQ_MODELS=od DCQ_OD_CHAIN="opencode-go/deepseek-v4.1-flash deepseek-v4.1-flash-free" "$R/bin/dcq" add "$T/m.md" "$T/w1" mid 2>/dev/null)"
chk "DCQ_OD_CHAIN 可換鏈" "$(sed -n 's/^MODELS=//p' "$DCQ_HOME/pending/$ido.job")" "opencode-go/deepseek-v4.1-flash deepseek-v4.1-flash-free"
idx="$(DCQ_MODELS=opencode-go/deepseek-v4.1-flash "$R/bin/dcq" add "$T/m.md" "$T/w1" mid 2>/dev/null)"
chk "明寫模型名不被別名改寫" "$(sed -n 's/^MODELS=//p' "$DCQ_HOME/pending/$idx.job")" "opencode-go/deepseek-v4.1-flash"
# 2026-12-02：預設 ORDER=free 會擋 Go flash（billing 非 free），od 展開必須在沒明講順序時改用 sub；明講的順序不動
ido2="$(env -u DCQ_ORDER DCQ_MODELS=od "$R/bin/dcq" add "$T/m.md" "$T/w1" mid 2>/dev/null)"
chk "od 沒明講順序時工單 ORDER=sub（Go 墊底才派得出去）" "$(sed -n 's/^ORDER=//p' "$DCQ_HOME/pending/$ido2.job")" "sub"
ido3="$(DCQ_ORDER=free DCQ_MODELS=od "$R/bin/dcq" add "$T/m.md" "$T/w1" mid 2>/dev/null)"
chk "od 明講 DCQ_ORDER=free 不被改寫" "$(sed -n 's/^ORDER=//p' "$DCQ_HOME/pending/$ido3.job")" "free"
exit $fail
