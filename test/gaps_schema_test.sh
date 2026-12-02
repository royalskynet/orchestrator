#!/usr/bin/env bash
# gaps.tsv schema 守護（P2-7）：欄位數與第 5 欄 why 語義的 smoke。
# 加欄位或改語義會靜默打破所有依賴 awk $5 的測試；這裡用一筆合成行驗格式契約。
set -u
. "$(dirname "$0")/env.sh"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }
# 契約：13 欄；1=時間 2=模型 3=maxgap 4=rc 5=why 6=秒數 7=難度 8=out_tok 9=in_tok 10=cost 11=job id 12=attempt seq 13=handoff-used（M3 加）
line="$(printf '2026-01-01_00:00:00\tm\t1\t0\tstall\t5\teasy\t\t\t\tj1\t1\t0')"
chk "契約行 13 欄" "$(printf '%s' "$line" | awk -F'\t' '{print NF}')" 13
chk "第 5 欄是 why" "$(printf '%s' "$line" | awk -F'\t' '{print $5}')" stall
# 每個寫入點都用 13 欄格式（main＋兩處救援補記；逐行檢查，不許任何一處掉欄）
bad=0
while IFS= read -r wl; do
  n="$(printf '%s' "$wl" | grep -o '%s' | wc -l | tr -d ' ')"
  [ "$n" = 13 ] || { echo "FAIL 寫入點非 13 欄（$n）：$wl" | cut -c1-100; bad=1; }
done <<EOF2
$(grep 'logs/gaps.tsv' bin/dcq | grep '%s')
EOF2
[ "$bad" = 0 ] && echo "PASS dcq 寫入點皆 10 欄" || fail=1
# why 合法值集合沒被擴寫（stall/slow/spin/jobmax/budget/loop/upstream/quota/exit）
whys="$(grep -o 'why=[a-z]*' bin/dcq | sort -u | sed 's/why=//' | tr '\n' ' ' | sed 's/ $//')"
for w in $whys; do case "$w" in stall|slow|spin|jobmax|budget|loop|upstream|quota|exit) ;; *) echo "FAIL 未知 why=$w"; fail=1 ;; esac; done
[ "$fail" = 0 ] && echo "PASS why 值域合法"
exit "$fail"
