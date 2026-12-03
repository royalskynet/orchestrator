#!/usr/bin/env bash
# dcq modes：唯讀派法報表。人造 gaps.tsv 涵蓋 od／pin／os／of／unknown 與欄位不足的舊格式列；
# 分類依 job 檔 MODELS/ORDER，不改 gaps.tsv 欄位格式。
set -u
. "$(dirname "$0")/env.sh"
R="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)" || exit 1; cd "$T" || exit 1
trap 'rm -rf "$T"' EXIT
export DCQ_HOME="$T/q" DCQ_AUTORANK=0 DCQ_POOLSYNC=0 DCQ_GO_STATE="$T/none.json"
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
unset DCQ_MODELS DCQ_OD_CHAIN
mkdir -p "$DCQ_HOME/logs" "$DCQ_HOME/pending" "$DCQ_HOME/done" "$DCQ_HOME/failed"
CHAIN="deepseek-v4.1-flash-free opencode-go/deepseek-v4.1-flash"
printf 'ORDER=sub\nMODELS=%s\n' "$CHAIN" > "$DCQ_HOME/done/odjob.job"
printf 'ORDER=free\nMODELS=x/y z/z\n' > "$DCQ_HOME/pending/pinjob.job"
printf 'ORDER=sub\n' > "$DCQ_HOME/failed/osjob.job"
printf 'ORDER=free\n' > "$DCQ_HOME/done/ofjob.job"
now="$(date +%F_%T)"
row() { printf '%s\t%s\t1\t%s\texit\t10\tmid\t1\t1\t%s\t%s\t1\t0\n' "$now" "$1" "$2" "$3" "$4" >> "$DCQ_HOME/logs/gaps.tsv"; }
row deepseek-v4.1-flash-free 0 0 odjob
row opencode-go/deepseek-v4.1-flash 1 0.5 odjob
row x/y 0 0 pinjob
row iceman-free 0 0.2 osjob
row iceman-free 1 0 osjob
row iceman-free 1 0 ofjob
row iceman-free 0 1 missingjob
printf '%s\toldmodel\t1\t0\texit\t10\n' "$now" >> "$DCQ_HOME/logs/gaps.tsv"   # 舊格式（少於 11 欄）歸 unknown，不得報錯
old="$(date -v-9d +%F_%T 2>/dev/null || date -d '-9 days' +%F_%T)"
printf '%s\ticeman-free\t1\t0\texit\t10\tmid\t1\t1\t9\tofjob\t1\t0\n' "$old" >> "$DCQ_HOME/logs/gaps.tsv"

out="$(DCQ_HOME="$DCQ_HOME" "$R/bin/dcq" modes 2>"$T/err")"; rc=$?
want="$(cat <<'EOF_WANT'
派法	嘗試	PASS	付費嘗試	cost
od	2	1	1	0.500000
pin	1	1	0	0.000000
os	2	1	1	0.200000
of	1	0	0	0.000000
unknown	2	2	1	1.000000
EOF_WANT
)"
fail=0
[ "$rc" = 0 ] || { echo "not ok - dcq modes rc: got $rc"; fail=1; }
if [ "$out" = "$want" ]; then echo "ok - 各派法列與預期數字"; else echo "not ok - 各派法列與預期數字"; echo "--- got ---"; printf '%s\n' "$out"; echo "--- want ---"; printf '%s\n' "$want"; fail=1; fi
[ ! -s "$T/err" ] || { echo "not ok - stderr 應空白：$(cat "$T/err")"; fail=1; }
[ "$(wc -l < "$DCQ_HOME/logs/gaps.tsv" | tr -d ' ')" = 9 ] || { echo "not ok - gaps.tsv 被改寫"; fail=1; }
# 自訂鏈：設了 DCQ_OD_CHAIN 時，預設鏈與自訂鏈的工單都要算 od；未設時自訂鏈工單算 pin
printf 'ORDER=sub\nMODELS=deepseek-v4.1-flash-free\n' > "$DCQ_HOME/done/customjob.job"
row deepseek-v4.1-flash-free 0 0 customjob
out2="$(DCQ_OD_CHAIN="deepseek-v4.1-flash-free" "$R/bin/dcq" modes 2>/dev/null | awk -F'\t' '$1=="od"{print $2}')"
[ "$out2" = 3 ] && echo "ok - 自訂鏈與預設鏈工單都算 od" || { echo "not ok - 自訂鏈 od 嘗試數：got $out2 want 3"; fail=1; }
out3="$("$R/bin/dcq" modes 2>/dev/null | awk -F'\t' '$1=="od"{print $2}')"
[ "$out3" = 2 ] && echo "ok - 未設自訂鏈時，自訂鏈工單不算 od" || { echo "not ok - 未設時 od 嘗試數：got $out3 want 2"; fail=1; }
[ "$fail" = 0 ] && echo PASS
exit "$fail"
