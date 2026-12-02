#!/usr/bin/env bash
# dcq barrier 級併發時序測試（全 fake 零模型費）——codex 收尾方案第二批。
# 機制：mkdir arrive/release 信號目錄＋上限輪詢（在工作樹外，不觸發 scope gate）。
# 不用「睡兩秒」判斷正確性：控制端觀察到 arrived 才放行，探針檔證明 scheduler 掃過。
# 四個 scenario：
#   1) 菱形依賴 A→{B,C}→D -j3：B、C 可同時在跑；只放 B 時 D 不啟動（sweep 探針證明掃過）；
#      C 也交付後 D 才跑，全部 done。
#   2) cancel integration：整合單進驗收 barrier、另一獨立工單也在 barrier；
#      cancel 整合單後 runner 與另一工單存活，放行後另一單交付。
#   3) mutation 反向驗證：探針檔不存在時不得假綠（測試機制自檢）。
#   4) 級聯在併發下成立：A 失敗時同跑的獨立單 E 不受影響、下游級聯。
set -u
. "$(dirname "$0")/env.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"
export DC_TEST_MODE=fake-only
export DCQ_HOME="$T/q" XDG_CONFIG_HOME="$T/cfg"
export DC_BIN="$T/bin" DC_NEGCTL=0 DC_VERIFY_K=1
export DCQ_POLL_S=1 DCQ_KILL_GRACE=1 DCQ_STALL_S=200 DCQ_FAIL_TG_EVERY=0
export DCQ_AUTOSTART=0 DCQ_WORKTREE=1 DCQ_REPAIR=0
export DCQ_MODELS='fake/a' DCQ_POOL_PAID="" DCQ_POOL_TAIL="" DCQ_ORDER=default DCQ_FREE_ROUNDS=1
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
export FAKE_BARRIER_DIR="$T/barrier"
export PATH="$ROOT/bin:$T/bin:$PATH"
mkdir -p "$T/bin" "$FAKE_BARRIER_DIR"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/deep-lint"; chmod +x "$T/bin/deep-lint"
ln -sf "$ROOT/bin/wo-verify" "$T/bin/wo-verify"
fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }
mkrepo() { rm -rf "$T/w"; mkdir -p "$T/w"; git init -q "$T/w"; echo base > "$T/w/base"; git -C "$T/w" add base; git -C "$T/w" -c user.email=t@t -c user.name=t commit -qm init; }
resetq() { rm -rf "$DCQ_HOME" "$FAKE_BARRIER_DIR"; mkdir -p "$FAKE_BARRIER_DIR"; }
# 等待條件成立，上限秒數；逾時回 1（測試 fail，不用裸 sleep 判正確性）
waitfor() { local n=0 lim="$1"; shift; until "$@" >/dev/null 2>&1; do [ "$n" -lt $((lim * 10)) ] || return 1; sleep 0.1; n=$((n+1)); done; }
arr()  { [ -d "$FAKE_BARRIER_DIR/$1.arrived" ]; }
rel()  { mkdir -p "$FAKE_BARRIER_DIR/$1.release"; }

# ============ 1. 菱形依賴 ============
resetq; mkrepo
mkjob() { # name target deps
  local deps=""; [ -n "${3:-}" ] && deps="depends: $3"
  printf '# %s\nFAKE: barrier\nTARGET: %s\n%s\nwrites!: %s\n## 驗收\n```bash\ntest -f %s\n```\n' "$1" "$2" "$deps" "$2" "$2" > "$T/j_$1.md"
  "$ROOT/bin/dcq" add "$T/j_$1.md" "$T/w" 2>/dev/null
}
ida=$(mkjob ja out_a.txt)
export DCQ_SWEEP_PROBE="$T/sweep.log"
idb=$(mkjob jb out_b.txt "$ida")
idc=$(mkjob jc out_c.txt "$ida")
# D 不用 barrier（直接 success 不行——worker 是 barrier 行為由工單 FAKE: 行決定；D 用 success）
printf '# jd\nFAKE: success\nTARGET: out_d.txt\ndepends: %s %s\nwrites!: out_d.txt\n## 驗收\n```bash\ntest -f out_d.txt\n```\n' "$idb" "$idc" > "$T/j_jd.md"
idd=$("$ROOT/bin/dcq" add "$T/j_jd.md" "$T/w" 2>/dev/null)
# A 也是 barrier——先放 A，等 B/C 到達
"$ROOT/bin/dcq" run -j 3 >"$T/run1.out" 2>&1 & runner=$!
waitfor 20 arr out_a.txt || { echo "FAIL 1 A 未到達"; fail=1; }
rel out_a.txt
# B、C 應同時到達（菱形併發證據：兩個 arrived 都存在時 B/C 都還沒完工）
waitfor 20 arr out_b.txt; b_arr=$?
waitfor 20 arr out_c.txt; c_arr=$?
chk "1 B 到達" "$b_arr" 0
chk "1 C 到達" "$c_arr" 0
# 只放 B：D 必須保持 pending，且探針證明 scheduler 掃過 D 且正確拒絕
rel out_b.txt
sleep 3  # 給 scheduler 數輪 sweep 的時間窗（不判正確性，只給機會）
chk "1 只放B D仍pending" "$([ -e "$DCQ_HOME/pending/$idd.job" ] && echo y)" y
chk "1 探針掃過D" "$([ "$(grep -c "^$idd\$" "$T/sweep.log" 2>/dev/null || echo 0)" -ge 1 ] && echo y)" y
# 放 C：D 啟動並全部完工
rel out_c.txt
waitfor 30 test -e "$DCQ_HOME/done/$idd.job"; d_done=$?
chk "1 菱形全部完工" "$d_done" 0
wait $runner 2>/dev/null
chk "1 無 failed" "$(ls "$DCQ_HOME/failed/" 2>/dev/null | wc -l | tr -d ' ')" 0

# ============ 2. cancel integration 不波及其他單 ============
resetq; mkrepo
# 子單用 success 快速交付；整合閘驗收用 barrier 腳本卡住
printf '# sa\nFAKE: success\nTARGET: r.txt\nwrites!: r.txt\n## 驗收\n```bash\ntest -f r.txt\n```\n' > "$T/jsa.md"
idsa=$("$ROOT/bin/dcq" add "$T/jsa.md" "$T/w" 2>/dev/null)
# 另一獨立 repo 的 barrier 工單
mkrepo2() { mkdir -p "$T/w2"; git init -q "$T/w2" 2>/dev/null; echo b > "$T/w2/base"; git -C "$T/w2" add base 2>/dev/null; git -C "$T/w2" -c user.email=t@t -c user.name=t commit -qm init 2>/dev/null; }
rm -rf "$T/w2"; mkrepo2
printf '# ind\nFAKE: barrier\nTARGET: ind.txt\nwrites!: ind.txt\n## 驗收\n```bash\ntest -f ind.txt\n```\n' > "$T/jind.md"
idind=$("$ROOT/bin/dcq" add "$T/jind.md" "$T/w2" 2>/dev/null)
# 整合單：驗收腳本到達 barrier 後等放行
cat > "$T/igate.sh" <<'G'
mkdir -p "$FAKE_BARRIER_DIR/gate.arrived" 2>/dev/null
n=0; until [ -d "$FAKE_BARRIER_DIR/gate.release" ]; do [ "$n" -lt 600 ] || exit 124; sleep 0.1; n=$((n+1)); done
test -f r.txt
G
printf '# integ\nkind: integration\ndepends: %s\n## 驗收\n```bash\nbash %s/igate.sh\n```\n' "$idsa" "$T" > "$T/jint.md"
idint=$("$ROOT/bin/dcq" add "$T/jint.md" "$T/w" 2>/dev/null)
"$ROOT/bin/dcq" run -j 3 >"$T/run2.out" 2>&1 & runner=$!
# 等整合驗收到達 barrier（子單已交付）＋獨立單到達
waitfor 40 arr gate; g_arr=$?
chk "2 整合驗收到達" "$g_arr" 0
waitfor 30 arr ind.txt; ind_arr=$?
chk "2 獨立單到達" "$ind_arr" 0
# cancel 整合單：runner 與獨立單必須存活
"$ROOT/bin/dcq" cancel "$idint" >"$T/cancel.out" 2>&1
sleep 2
chk "2 runner 存活" "$(kill -0 $runner 2>/dev/null && echo y)" y
chk "2 獨立單未被殺" "$([ -d "$FAKE_BARRIER_DIR/ind.txt.arrived" ] && [ ! -e "$DCQ_HOME/failed/$idind.job" ] && echo y)" y
# 放行獨立單：能交付；整合單不得 PASS
rel ind.txt
waitfor 20 test -e "$DCQ_HOME/done/$idind.job"; ind_done=$?
chk "2 獨立單交付" "$ind_done" 0
chk "2 整合單未done" "$([ -e "$DCQ_HOME/done/$idint.job" ] && echo y || echo n)" n
rel gate 2>/dev/null
wait $runner 2>/dev/null

# ============ 3. mutation 自檢：探針檔不存在時 scenario 1 的檢查會失敗 ============
# （機制性驗證：grep 不存在的檔 rc!=0 → chk 失敗，證明探針檢查不是永真）
if grep -c "^x\$" "$T/nonexistent-sweep.log" >/dev/null 2>&1; then
  echo "FAIL 3 mutation 探針自檢：不存在檔案 grep 竟然成功"; fail=1
else
  echo "PASS 3 mutation 探針自檢"
fi

# ============ 4. 併發下級聯不失控 ============
resetq; mkrepo
printf '# af2\nFAKE: fail\nwrites!: x\n## 驗收\n```bash\ntest -f x\n```\n' > "$T/jaf2.md"
idaf=$("$ROOT/bin/dcq" add "$T/jaf2.md" "$T/w" 2>/dev/null)
printf '# bf2\nFAKE: success\ndepends: %s\nwrites!: y\n## 驗收\n```bash\ntrue\n```\n' "$idaf" > "$T/jbf2.md"
idbf=$("$ROOT/bin/dcq" add "$T/jbf2.md" "$T/w" 2>/dev/null)
printf '# ef2\nFAKE: success\nTARGET: e.txt\nwrites!: e.txt\n## 驗收\n```bash\ntest -f e.txt\n```\n' > "$T/jef2.md"
idef=$("$ROOT/bin/dcq" add "$T/jef2.md" "$T/w" 2>/dev/null)
"$ROOT/bin/dcq" run -j 3 >"$T/run4.out" 2>&1
chk "4 失敗單級聯下游" "$([ -e "$DCQ_HOME/failed/$idbf.job" ] && echo y)" y
chk "4 獨立單不受影響" "$([ -e "$DCQ_HOME/done/$idef.job" ] && echo y)" y

echo; [ "$fail" = 0 ] && echo "ALL PASS" || echo "HAS FAIL"
exit $fail
