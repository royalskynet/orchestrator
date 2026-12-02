#!/usr/bin/env bash
# dcq worktree 模式：同一個乾淨 git cwd 的多張工單各自在 git worktree 裡跑，不再序列（2026-10-22 使用者定「要併發」）。
# 假 dc 照工單裡的 WRITE= 絕對路徑寫檔並 sleep；不打上游。斷言：
#   1) 三張同 cwd 工單同時在跑（IN 全部出現後才有第一個 OUT），cwd 都在 $Q/.wt/ 下
#   2) TASK 指向 .src/<id>/wt/ 同名副本，TASK0 原快照保持原樣
#   3) 不衝突的兩張 merge 回主 checkout（檔案在 main、MERGED=1）；worktree 與分支收掉
#   4) 同檔衝突的那張：MERGE=conflict、main 不受影響、分支保留
#   5) cwd 髒、或 DCQ_WORKTREE=0 → 照舊直接在 cwd 跑（序列路徑）
set -u
. "$(dirname "$0")/env.sh"
REPO="$(cd "$(dirname "$0")/.." && pwd)"; export REPO
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
T="$(cd "$T" && pwd -P)"   # macOS /var → /private/var，要和 git worktree list 印的一致
export DCQ_HOME="$T/q"; mkdir -p "$T/bin"
export DC_BIN="$T/bin" PATH="$T/bin:$PATH"
export DC_FREECHECK=off DC_NEGCTL=0 DCQ_POLL_S=1
export DC_ZEN_GATE="$T/zen-gate" JEV_ZEN_STATUS_FILE="$T/jev-zen.json"
export DCQ_FREE_ROUNDS=1 DCQ_POOL_PAID="" DCQ_POOL_TAIL="" DCQ_ORDER=default
export DCQ_PROV_MAX="zen=3"   # 裸模型名歸 zen，providers.tsv 預設上限 2 會卡第三張；這裡測的是 worktree 併發，不是 provider 上限
export EXPECTED_REPO="$T/repo"
export TRACE="$T/trace"; : > "$TRACE"
# 假 dc 原樣讀入絕對 WRITE 路徑。

# 假 dc：讀工單的 WRITE=<絕對路徑>（內容＝CONTENT=），寫檔，sleep 3 讓三張重疊
# TASK= 是改寫後的同名副本，TASK0= 保留 add 時原快照：
# 假 dc 靠工單內容 `# <name>` 認單，不靠檔名。
cat > "$T/bin/dc" <<'EOF'
#!/usr/bin/env bash
task="$1"; cwd="$2"; n="$(sed -n 's/^# //p' "$task" | head -n 1)"
# 假 dc 也要留下真實 preflight 會有的 pin：merge-after-reverify 缺 pin 必須算 unverified，不能假裝 MERGED。
if [ "${NOPIN:-0}" != 1 ]; then
  mkdir -p "$DC_PREFLIGHT_DIR"
  "$REPO/bin/wo-verify" "$task" --dump > "$DC_PREFLIGHT_DIR/pin"
fi
# 原樣讀取改寫副本的 WRITE，不替 runner 改寫路徑。
w="$(sed -n 's#^WRITE=##p' "$task")"; c="$(sed -n 's/^CONTENT=//p' "$task")"
case "$cwd" in
  "$DCQ_HOME/.wt/"*)
    id="$(basename "$cwd")"
    [ "$task" = "$DCQ_HOME/.src/$id/wt/$n.md" ] || exit 2
    t0="$(sed -n 's/^TASK0=//p' "$DCQ_HOME/running/$id.job")"
    [ "$t0" = "$DCQ_HOME/.src/$id/$n.md" ] || exit 2
    if [ -n "$w" ]; then
      grep -Fqx "ORIGINAL=$EXPECTED_REPO" "$t0" || exit 2
    file="$n"; [ "$n" != c ] || file=a
    grep -Fqx "WRITE=$EXPECTED_REPO/out-$file.txt" "$t0" || exit 2
    [ "$(sed -n 's/^ORIGINAL=//p' "$task")" = "$cwd" ] || exit 2
    fi
    echo "SNAP $n $t0" >> "$TRACE"
    ;;
esac
[ -z "$w" ] || case "$w" in "$cwd"/*) ;; *) exit 2 ;; esac
echo "PATH $n $w" >> "$TRACE"
cd "$cwd" || exit 2
echo "IN $n $cwd $w $(date +%s)" >> "$TRACE"
say="$(sed -n 's/^SAYS=//p' "$task")"; [ -n "$say" ] && echo "$say" >&2
[ -n "$w" ] && printf '%s\n' "$c" > "$w"
sleep 3
echo "OUT $n $cwd $(date +%s)" >> "$TRACE"
exit 0
EOF
chmod +x "$T/bin/dc"
for g in deep-lint; do printf '#!/bin/sh\nexit 0\n' > "$T/bin/$g"; chmod +x "$T/bin/$g"; done

mkrepo() { git init -q "$1"; git -C "$1" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init; }
verify_block='## 驗收
```bash
true
```'
mkrepo "$T/repo"
# a、b 寫不同檔；c 跟 a 寫同一個檔（add/add 衝突）
printf '# a\nWRITE=%s/out-a.txt\nORIGINAL=%s\nCONTENT=a\n%s\n' "$T/repo" "$T/repo" "$verify_block" > "$T/a.md"
printf '# b\nWRITE=%s/out-b.txt\nORIGINAL=%s\nCONTENT=b\n%s\n' "$T/repo" "$T/repo" "$verify_block" > "$T/b.md"
printf '# c\nWRITE=%s/out-a.txt\nORIGINAL=%s\nCONTENT=c\n%s\n' "$T/repo" "$T/repo" "$verify_block" > "$T/c.md"
for n in a b c; do "$REPO/bin/dcq" add "$T/$n.md" "$T/repo" >/dev/null 2>&1 || echo "add failed: $n"; done
DCQ_MODELS="m1" DCQ_MODEL_MAX=3 "$REPO/bin/dcq" run -j 3 >"$T/run.out" 2>&1

fail=0
chk() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got '$2' want '$3'"; fail=1; fi; }

# 1) 併發：第 3 個 IN 的時間 ≤ 第 1 個 OUT 的時間
in3="$(grep '^IN ' "$TRACE" | sed -n 3p | awk '{print $NF}')"; out1="$(grep '^OUT ' "$TRACE" | sed -n 1p | awk '{print $NF}')"
chk "三張同 cwd 工單重疊執行" "$([ -n "$in3" ] && [ -n "$out1" ] && [ "$in3" -le "$out1" ] && echo yes)" "yes"
chk "三張都在 .wt/ 下的 worktree 跑" "$(grep '^IN ' "$TRACE" | awk -v q="$DCQ_HOME/.wt/" 'index($3,q)==1' | wc -l | tr -d ' ')" "3"
# 2) 假 dc 原樣使用改寫後絕對 WRITE；TASK0 保留主 checkout 路徑。
chk "工單有到 worktree 裡的 dc" "$(grep '^IN ' "$TRACE" | grep -c '^IN [abc] ')" "3"
chk "TASK0 原快照保持主 checkout 路徑" "$(grep -c '^SNAP [abc] ' "$TRACE")" "3"
chk "WRITE 絕對路徑指向 worktree" "$(grep '^IN [abc] ' "$TRACE" | awk 'index($4,$3 "/out-")==1' | wc -l | tr -d ' ')" "3"
# 2b) 改寫副本放 .src/<id>/wt/，沒有 .wt/<id>.task.md 殘留
chk "worktree 不留 .wt/*.task.md" "$(ls "$DCQ_HOME"/.wt/*.task.md 2>/dev/null | wc -l | tr -d ' ')" "0"
# 3) merge 回主 checkout
chk "b 的產物 merge 進 main" "$(cat "$T/repo/out-b.txt" 2>/dev/null)" "b"
chk "out-a.txt 進 main（a 或 c 其一）" "$([ -f "$T/repo/out-a.txt" ] && echo yes)" "yes"
chk "MERGED=1 兩張" "$(grep -l '^MERGED=1' "$DCQ_HOME"/done/*.job 2>/dev/null | wc -l | tr -d ' ')" "2"
# 4) 衝突那張
chk "MERGE=conflict 一張" "$(grep -l '^MERGE=conflict' "$DCQ_HOME"/done/*.job 2>/dev/null | wc -l | tr -d ' ')" "1"
chk "main 沒留下衝突標記" "$(git -C "$T/repo" status --porcelain | wc -l | tr -d ' ')" "0"
chk "衝突分支保留供人看" "$(git -C "$T/repo" branch --list 'dcq/*' | wc -l | tr -d ' ')" "1"
chk "worktree 全部收掉" "$(git -C "$T/repo" worktree list | wc -l | tr -d ' ')" "1"
chk "run.out 有衝突提示（status 也列）" "$(grep -c 'merge 衝突（PASS 但未合回' "$T/run.out")" "1"

# 5) 髒 cwd → 直接在 cwd 跑
: > "$TRACE"; mkrepo "$T/dirty"; echo x > "$T/dirty/untracked"
printf '# d\nWRITE=%s/out-d.txt\nCONTENT=d\n%s\n' "$T/dirty" "$verify_block" > "$T/d.md"
"$REPO/bin/dcq" add "$T/d.md" "$T/dirty" >/dev/null 2>&1
DCQ_MODELS="m1" "$REPO/bin/dcq" run -j 2 >"$T/run2.out" 2>&1
chk "髒 cwd 走序列路徑（cwd 就是 repo）" "$(grep '^IN d ' "$TRACE" | awk '{print $3}')" "$T/dirty"
chk "髒 cwd 的 log 說明原因" "$(grep -q '序列' "$T/run2.out" && echo yes)" "yes"
# DCQ_WORKTREE=0 → 乾淨也直接跑
: > "$TRACE"; mkrepo "$T/off"
printf '# e\nWRITE=%s/out-e.txt\nCONTENT=e\n%s\n' "$T/off" "$verify_block" > "$T/e.md"
"$REPO/bin/dcq" add "$T/e.md" "$T/off" >/dev/null 2>&1
DCQ_WORKTREE=0 DCQ_MODELS="m1" "$REPO/bin/dcq" run -j 2 >"$T/run3.out" 2>&1
chk "DCQ_WORKTREE=0 直接在 cwd 跑" "$(grep '^IN e ' "$TRACE" | awk '{print $3}')" "$T/off"
chk "DCQ_WORKTREE=0 沒開 worktree" "$(git -C "$T/off" worktree list | wc -l | tr -d ' ')" "1"

# 6) I3：dc 在 log 印 `dc: SCOPE=over` → job 檔記 SCOPE=over（只標記，工單仍 PASS）；沒印的不記
mkrepo "$T/sc"
printf '# s1\nSAYS=dc: SCOPE=over（改動超出工單 writes：x）： stray.txt\n%s\n' "$verify_block" > "$T/s1.md"
printf '# s2\n%s\n' "$verify_block" > "$T/s2.md"
for n in s1 s2; do "$REPO/bin/dcq" add "$T/$n.md" "$T/sc" >/dev/null 2>&1; done
DCQ_MODELS="m1" DCQ_MODEL_MAX=2 "$REPO/bin/dcq" run -j 2 >"$T/run4.out" 2>&1
chk "SCOPE=over 記進該張 job 檔" "$(grep -l '^SCOPE=over' "$DCQ_HOME"/done/*s1*.job 2>/dev/null | wc -l | tr -d ' ')" "1"
chk "沒印 SCOPE 的工單不記" "$(grep -l '^SCOPE=over' "$DCQ_HOME"/done/*s2*.job 2>/dev/null | wc -l | tr -d ' ')" "0"
chk "SCOPE=over 的工單仍 PASS（不判 FAIL）" "$(ls "$DCQ_HOME"/done/*s1*.job 2>/dev/null | wc -l | tr -d ' ')" "1"

# 7) M1 反例：缺 pin 的 PASS 不得假裝 MERGED；主 checkout 不動、分支保留、wait/status 可看出不是乾淨交付
mkrepo "$T/nopin"
printf '# np\n%s\n' "$verify_block" > "$T/np.md"
"$REPO/bin/dcq" add "$T/np.md" "$T/nopin" >/dev/null 2>&1
NOPIN=1 DCQ_MODELS="m1" "$REPO/bin/dcq" run -j 1 >"$T/run5.out" 2>&1
npjob="$(ls "$DCQ_HOME"/done/*.job 2>/dev/null | while read -r f; do grep -q "CWD0=$T/nopin" "$f" && echo "$f"; done | head -1)"
chk "缺 pin 標 MERGE=unverified" "$(grep -c '^MERGE=unverified' "$npjob" 2>/dev/null)" "1"
chk "缺 pin 不寫 MERGED=1" "$(grep -c '^MERGED=1' "$npjob" 2>/dev/null)" "0"
chk "缺 pin 分支保留" "$(git -C "$T/nopin" branch --list 'dcq/*' | wc -l | tr -d ' ')" "1"
chk "缺 pin 主 checkout 無合併殘留" "$(git -C "$T/nopin" status --porcelain | wc -l | tr -d ' ')" "0"
[ "$fail" = 0 ] || { echo "--- run.out ---"; cat "$T/run.out"; echo "--- trace ---"; cat "$TRACE"; }
[ "$fail" = 0 ] && echo PASS
exit $fail
