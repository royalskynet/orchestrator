#!/usr/bin/env bash
# dcq 子任務依賴與整合閘測試（全 fake 零模型費）：
#   1) 入列驗證：depends 前置不存在→拒絕（rc!=0，不留 pending）
#   2) DEPS 凍結：入列後改原工單不影響 job
#   3) 線性鏈 A→B：A PASS 後 B 才跑，兩單 done
#   4) 級聯失敗：A 最終失敗→B failed、DEP_FAILED=A、VERIFY_RUNS=0（未派模型）
#   5) kind: integration 零模型：子單 PASS 後整合單 done、integration.log 存在、gaps.tsv 無整合單模型列
#   6) 聯合契約失敗：整合驗收條件不成立→整合單 failed
set -u
. "$(dirname "$0")/env.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
export DC_TEST_MODE=fake-only
export DCQ_HOME="$T/q" XDG_CONFIG_HOME="$T/cfg"
export DC_BIN="$T/bin" DC_NEGCTL=0 DC_VERIFY_K=1
export DCQ_POLL_S=1 DCQ_KILL_GRACE=1 DCQ_STALL_S=200 DCQ_FAIL_TG_EVERY=0
export DCQ_AUTOSTART=0 DCQ_WORKTREE=0 DCQ_REPAIR=0
export DCQ_MODELS='fake/a' DCQ_POOL_PAID="" DCQ_POOL_TAIL="" DCQ_ORDER=default DCQ_FREE_ROUNDS=1
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
export PATH="$ROOT/bin:$T/bin:$PATH"
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/deep-lint"; chmod +x "$T/bin/deep-lint"
ln -sf "$ROOT/bin/wo-verify" "$T/bin/wo-verify"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }
mkrepo() { rm -rf "$T/w"; mkdir -p "$T/w"; git init -q "$T/w"; echo base > "$T/w/base"; git -C "$T/w" add base; git -C "$T/w" -c user.email=t@t -c user.name=t commit -qm init; }
resetq() { rm -rf "$DCQ_HOME"; }

# --- 1. 前置不存在拒絕入列 ---
mkrepo
printf '# t\nFAKE: success\nwrites!: x\ndepends: no-such-id\n## 驗收\n```bash\ntrue\n```\n' > "$T/bad.md"
"$ROOT/bin/dcq" add "$T/bad.md" "$T/w" >/dev/null 2>&1
rc=$?
chk "1 不存在前置拒絕" "$([ "$rc" -ne 0 ] && echo y)" y
chk "1 不留 pending" "$(ls "$DCQ_HOME/pending/" 2>/dev/null | wc -l | tr -d ' ')" 0

# --- 2/3. 線性鏈＋凍結 ---
resetq; mkrepo
printf '# a\nFAKE: success\nTARGET: result.txt\nwrites!: result.txt\n## 驗收\n```bash\ntest -f result.txt\n```\n' > "$T/ta.md"
ida=$("$ROOT/bin/dcq" add "$T/ta.md" "$T/w" 2>/dev/null)
printf '# b\nFAKE: success\nTARGET: result.txt\ndepends: %s\nwrites!: result.txt\n## 驗收\n```bash\ntest -f result.txt\n```\n' "$ida" > "$T/tb.md"
idb=$("$ROOT/bin/dcq" add "$T/tb.md" "$T/w" 2>/dev/null)
chk "2 DEPS 凍結進 job" "$(sed -n 's/^DEPS=//p' "$DCQ_HOME/pending/$idb.job" 2>/dev/null)" "$ida"
sed -i '' 's/^depends:.*$/depends: tampered/' "$T/tb.md" 2>/dev/null
chk "2 改原工單不影響" "$(sed -n 's/^DEPS=//p' "$DCQ_HOME/pending/$idb.job" 2>/dev/null)" "$ida"
"$ROOT/bin/dcq" run -j 1 >"$T/run.out" 2>&1
chk "3 線性鏈兩單 done" "$(ls "$DCQ_HOME/done/" 2>/dev/null | wc -l | tr -d ' ')" 2
chk "3 無 failed" "$(ls "$DCQ_HOME/failed/" 2>/dev/null | wc -l | tr -d ' ')" 0

# --- 4. 級聯失敗 ---
resetq; mkrepo
printf '# af\nFAKE: fail\nwrites!: result.txt\n## 驗收\n```bash\ntest -f result.txt\n```\n' > "$T/taf.md"
idaf=$("$ROOT/bin/dcq" add "$T/taf.md" "$T/w" 2>/dev/null)
printf '# bf\nFAKE: success\ndepends: %s\nwrites!: y\n## 驗收\n```bash\ntrue\n```\n' "$idaf" > "$T/tbf.md"
idbf=$("$ROOT/bin/dcq" add "$T/tbf.md" "$T/w" 2>/dev/null)
"$ROOT/bin/dcq" run -j 1 >"$T/run2.out" 2>&1
jf="$DCQ_HOME/failed/$idbf.job"
chk "4 B 級聯失敗" "$([ -e "$jf" ] && echo y)" y
chk "4 DEP_FAILED=A" "$(sed -n 's/^DEP_FAILED=//p' "$jf" 2>/dev/null)" "$idaf"
chk "4 未派模型" "$(sed -n 's/^VERIFY_RUNS=//p' "$jf" 2>/dev/null)" 0

# --- 5. 整合單零模型 PASS ---
resetq; mkrepo; rm -f "$T/w/result.txt"
ida2=$("$ROOT/bin/dcq" add "$T/ta.md" "$T/w" 2>/dev/null)
printf '# int\nkind: integration\ndepends: %s\n## 驗收\n```bash\ntest -f result.txt\n```\n' "$ida2" > "$T/ti.md"
idi=$("$ROOT/bin/dcq" add "$T/ti.md" "$T/w" 2>/dev/null)
chk "5 KIND/NOWT 寫入" "$(grep -c '^KIND=integration' "$DCQ_HOME/pending/$idi.job" 2>/dev/null | tr -d ' ')" 1
"$ROOT/bin/dcq" run -j 1 >"$T/run3.out" 2>&1
chk "5 整合單 done" "$([ -e "$DCQ_HOME/done/$idi.job" ] && echo y)" y
chk "5 integration.log 存在" "$(ls "$DCQ_HOME/logs/"*.integration.log 2>/dev/null | wc -l | tr -d ' ')" 1
chk "5 整合單無模型排名樣本" "$(grep -c "$idi" "$DCQ_HOME/logs/gaps.tsv" 2>/dev/null | tr -d ' ')" 0

# --- 6. 聯合契約失敗 → 整合單 failed ---
resetq; mkrepo; rm -f "$T/w/result.txt"
ida3=$("$ROOT/bin/dcq" add "$T/ta.md" "$T/w" 2>/dev/null)
printf '# int2\nkind: integration\ndepends: %s\n## 驗收\n```bash\ntest -f never-exists.txt\n```\n' "$ida3" > "$T/ti2.md"
idi2=$("$ROOT/bin/dcq" add "$T/ti2.md" "$T/w" 2>/dev/null)
"$ROOT/bin/dcq" run -j 1 >"$T/run4.out" 2>&1
chk "6 聯合契約失敗" "$([ -e "$DCQ_HOME/failed/$idi2.job" ] && echo y)" y

# --- 7. kind: integration 無 depends 拒絕 ---
printf '# int3\nkind: integration\n## 驗收\n```bash\ntrue\n```\n' > "$T/ti3.md"
"$ROOT/bin/dcq" add "$T/ti3.md" "$T/w" >/dev/null 2>&1
chk "7 integration 無依賴拒絕" "$([ $? -ne 0 ] && echo y)" y

[ "$fail" = 0 ] && echo "ALL PASS" || echo "HAS FAIL"
exit "$fail"
