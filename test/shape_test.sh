#!/usr/bin/env bash
set -u
set -f
root="${1:-}"
[ -n "$root" ] || root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
orun="$root/bin/o-run"
fails=0
pass(){ printf 'PASS %s\n' "$1"; }
fail(){ printf 'FAIL %s：%s\n' "$1" "$2"; fails=1; }
missing=""
for d in bin skills test scripts delegate-guard; do [ -d "$root/$d" ] || missing="$missing $d"; done
if [ -n "$missing" ]; then fail "舊派工層不准回來" "缺少目錄:$missing"; else
  bad=$(find "$root/bin" "$root/skills" "$root/test" "$root/scripts" "$root/delegate-guard" -path "$root/test/fixtures" -prune -o \( -name dcq -o -name dc -o -name gate -o -name devin-exec -o -name claude-exec -o -name codex-exec -o -name o-watch -o -name watch-rewake -o -name ds-dispatch.sh -o -name ds-run.sh -o -name reviewer-codex.sh \) -print 2>/dev/null); rc=$?
  first=${bad%%$'\n'*}
  if [ "$rc" -ne 0 ]; then fail "舊派工層不准回來" "目錄讀取失敗"; elif [ -n "$bad" ]; then fail "舊派工層不准回來" "$first"; else pass "舊派工層不准回來"; fi
fi
if [ ! -f "$orun" ]; then fail "時限不准加長" "bin/o-run 不存在"; else
  list=$(grep -oE 'timeout[[:space:]]+-k[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+' "$orun" 2>/dev/null); rc=$?
  n=0; terr=""
  while IFS= read -r x; do
    [ -n "$x" ] || continue
    read -r a b k s extra <<< "$x"
    n=$((n+1))
    case "$k" in ''|*[!0-9]*) terr="kill 秒數不是純數字：$k";; esac
    case "$s" in ''|*[!0-9]*) terr="秒數不是純數字：$s";; *) [ "$s" -le 1200 ] || terr="秒數 $s 超過 1200";; esac
    [ -z "$terr" ] || break
  done <<EOF
$list
EOF
  if [ "$rc" -gt 1 ]; then fail "時限不准加長" "bin/o-run 讀取失敗"; elif [ -n "$terr" ]; then fail "時限不准加長" "$terr"; elif [ "$n" -lt 2 ]; then fail "時限不准加長" "只找到 $n 個 timeout，至少要 2 個"; else pass "時限不准加長"; fi
fi
if [ -f "$orun" ] && grep -qF '[ "$stall" -le 600 ]' "$orun" 2>/dev/null && grep -qF 'O_STALL_S:-600' "$orun" 2>/dev/null; then pass "沒進展門檻不准放寬"; else fail "沒進展門檻不准放寬" "缺少 600 秒上限或預設值"; fi
n=$(grep -cE '^[[:space:]]*run_exec[[:space:]]' "$orun" 2>/dev/null); rc=$?
case "$n" in ''|*[!0-9]*) n=-1;; esac
if [ "$rc" -gt 1 ]; then fail "worker 最多四次" "bin/o-run 讀取失敗"; elif [ "$n" -eq 1 ] && grep -qxF 'for round in 1 2 3 4; do' "$orun"; then pass "worker 最多四次"; else fail "worker 最多四次" "run_exec 找到 $n 處，應為 1 處且在四次迴圈內"; fi
c=$(grep -oF '"$reviewer" "$w"' "$orun" 2>/dev/null | wc -l | tr -d '[:space:]')
if [ "$c" = 1 ] && grep -qF '[ ! -f "$ticket/reviewed" ]' "$orun" 2>/dev/null; then pass "模型審查只有一次"; else fail "模型審查只有一次" "reviewer 呼叫次數或 reviewed 判斷不符"; fi
if [ ! -d "$root/bin" ] || [ ! -d "$root/skills" ]; then fail "不准呼叫 Codex" "缺少 bin 或 skills"; else
  bad=$(grep -R -l -F -e 'codex exec' -e 'codex review' "$root/bin" "$root/skills" 2>/dev/null); rc=$?
  first=${bad%%$'\n'*}
  if [ "$rc" -gt 1 ]; then fail "不准呼叫 Codex" "讀取失敗"; elif [ -n "$bad" ]; then fail "不准呼叫 Codex" "$first"; else pass "不准呼叫 Codex"; fi
fi
if [ ! -f "$orun" ] || [ ! -d "$root/bin" ] || [ ! -d "$root/test" ]; then fail "行數上限" "缺少 bin/o-run、bin 或 test"; else
  ol=$(wc -l < "$orun" 2>/dev/null | tr -d '[:space:]')
  flist=$(find "$root/bin" "$root/test" -path "$root/test/fixtures" -prune -o -type f -print 2>/dev/null); frc=$?
  total=0; lerr=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    n=$(wc -l < "$f" 2>/dev/null | tr -d '[:space:]')
    case "$n" in ''|*[!0-9]*) lerr="$f"; break;; *) total=$((total+n));; esac
  done <<EOF
$flist
EOF
  case "$ol" in ''|*[!0-9]*) lerr="$orun";; esac
  if [ "$frc" -ne 0 ]; then fail "行數上限" "目錄讀取失敗"; elif [ -n "$lerr" ]; then fail "行數上限" "讀不到行數：$lerr"; elif [ "$ol" -gt 150 ]; then fail "行數上限" "bin/o-run $ol 行，超過 150"; elif [ "$total" -gt 2500 ]; then fail "行數上限" "bin 加 test 共 $total 行，超過 2500"; else pass "行數上限"; fi
fi
[ "$fails" -eq 0 ] || printf '%s\n' '這些上限是使用者定的，要改先問使用者'
exit "$fails"
