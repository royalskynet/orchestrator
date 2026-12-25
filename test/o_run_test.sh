#!/usr/bin/env bash
set -u
root="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"; tmp="$(cd "$tmp" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" FK="$tmp"
mkdir -p "$HOME" "$tmp/path" "$tmp/link"
git config --global user.name t
git config --global user.email t@t
git config --global init.defaultBranch main
ln -s "$root/bin/o-run" "$tmp/link/o-run"
cat > "$tmp/path/devin" <<'EOS'
#!/bin/bash
n=$(( $(cat "$FK/calls" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$FK/calls"
model=""; prompt=""
while [ $# -gt 0 ]; do
  case "$1" in
    --model|-m) model="$2"; shift 2 ;;
    -p) prompt="$2"; shift 2 ;;
    --config) cp "$2" "$FK/config"; shift 2 ;;
    *) shift ;;
  esac
done
printf '%s\n' "$model" >> "$FK/models"
printf '\n[call %s model %s]\n%s\n' "$n" "$model" "$prompt" >> "$FK/prompts"
case "$(cat "$FK/mode")" in
  good) echo b >> a.txt ;;
  second) if [ "$n" -ge 2 ]; then echo b >> a.txt; else echo c >> a.txt; fi ;;
  never) echo c >> a.txt; echo "驗收第 3 條和工單矛盾" ;;
  repair) echo b >> a.txt; if grep -q "BLOCK a.txt:1" <<< "$prompt"; then echo 修好 >> a.txt; fi ;;
  creep) echo "c$n" >> a.txt; [ "$n" -lt "$(cat "$FK/need")" ] || echo b >> a.txt ;;
  fallback)
    if [ "$model" = swe-2-1-high ]; then
      echo partial >> a.txt
      echo 'Agent error: Reached free model rate limit. Upgrade to Max for higher limits.'
      exit 1
    fi
    grep -q partial a.txt && : > "$FK/saw-partial"
    echo b >> a.txt; exit 0 ;;
  falsepositive) echo 'worker notes: copied text mentions HTTP 429 and quota exceeded'; [ "$n" = 1 ]; exit $? ;;
  hang) if grep -q "ONLY REVIEW ROUND" <<< "$prompt"; then echo $$ > "$FK/hung"; exec sleep 60; fi; echo b >> a.txt ;;
  fallbackonce)
    if [ "$model" = swe-2-1-high ]; then
      echo 'Agent error: Reached free model rate limit. Upgrade to Max for higher limits.'
    else
      echo 'Error: Agent error: Your weekly usage quota has been exhausted. Your ChatGPT plan pays for GPT models in Devin.'
    fi
    exit 1
    ;;
  heartbeat)
    d="$HOME/.local/share/devin/cli/logs"; mkdir -p "$d"
    f="$d/devin_fake_$$.log"
    echo 'Saved 1 message nodes' >> "$f"
    end=$((SECONDS + 10))
    while [ "$SECONDS" -lt "$end" ]; do echo heartbeat >> "$f"; sleep 1; done
    ;;
  progress)
    d="$HOME/.local/share/devin/cli/logs"; mkdir -p "$d"
    for i in 1 2 3 4 5; do echo "Saved $i message nodes" >> "$d/devin_fake_$$.log"; sleep 1; done
    echo b >> a.txt ;;
  nolog) sleep 5; echo b >> a.txt ;;
esac
exit 7
EOS
cat > "$tmp/rev" <<'EOS'
#!/bin/bash
echo x >> "$FK/revs"
echo "${O_RUN_REVIEW-}" >> "$FK/revenv"
echo "$* $(jq -c .read_config_from.claude "$O_REVIEW_CONFIG")" >> "$FK/revargs"
case "$(cat "$FK/verdict")" in
  R) echo "VERDICT: REJECT"; echo "BLOCK a.txt:1 because" ;;
  C) printf 'VERDICT: REJECT\nBLOCK a.txt:1 because\nCHECK %s\n' "'grep -q 修好 a.txt'" ;;
  M) printf 'VERDICT: REJECT\nBLOCK a.txt:1 because\nCHECK false\nBLOCK a.txt:2 nocheck\n' ;;
  Q) exit 6 ;;
  A) echo "VERDICT: APPROVE" ;;
esac
EOS
chmod +x "$tmp/path/devin" "$tmp/rev"
real_wt="$(command -v wt)"
mkdir -p "$tmp/winpath" "$tmp/linuxpath" "$tmp/bsdpath"
for u in path:Darwin winpath:MINGW64_NT-10.0 linuxpath:Linux bsdpath:FreeBSD; do
  printf '#!/bin/bash\necho %s\n' "${u#*:}" > "$tmp/${u%%:*}/uname"
done
printf '#!/bin/bash\nwhile [[ "$1" = --* ]]; do [ "$1" != --dev-bind ] || shift; shift 2; done\necho "cmd=$1" >> "$FK/bwrap-calls"\nexec "$@"\n' > "$tmp/linuxpath/bwrap"
printf '#!/bin/bash\n[ "$1" != -am ] || printf C:; echo "${2:-}"\n' > "$tmp/winpath/cygpath"
printf '#!/bin/bash\nPATH="$REAL_PATH" exec "$REAL_WT" "$@"\n' > "$tmp/winpath/git-wt"
cat > "$tmp/winpath/wsl.exe" <<'EOS'
#!/bin/bash
printf '%s\n' "$@" > "$FK/wslargs"
w="$8"
x="${10}"
case "$w" in /mnt/c/*) w="${w#/mnt/c}" ;; esac
case "$x" in /mnt/c/*) x="${x#/mnt/c}" ;; esac
[ -d "$w" ] || exit 2
echo 'Saved 1 message nodes' > "$x/logs/fake.log" || exit 2
case "$(cat "$FK/mode")" in
  winstall)
    end=$((SECONDS + 8))
    while [ "$SECONDS" -lt "$end" ]; do
      [ ! -e "$x/stop" ] || exit 0
      sleep 1
    done
    ;;
  *) echo b >> "$w/a.txt" ;;
esac
exit 0
EOS
cat > "$tmp/winpath/sandbox-exec" <<'EOS'
#!/bin/bash
echo x >> "$FK/sandbox-calls"
[ "$1" = -p ] && shift 2
exec "$@"
EOS
chmod +x "$tmp/path/uname" "$tmp/winpath/uname" "$tmp/winpath/cygpath" "$tmp/winpath/git-wt" "$tmp/winpath/wsl.exe" "$tmp/winpath/sandbox-exec" "$tmp/linuxpath/uname" "$tmp/linuxpath/bwrap" "$tmp/bsdpath/uname"
if ! sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1; then
  printf '#!/bin/bash\n[ "$1" = -p ] && shift 2\nexec "$@"\n' > "$tmp/path/sandbox-exec"
  chmod +x "$tmp/path/sandbox-exec"
fi
export PATH="$tmp/path:$PATH" O_REVIEWER="$tmp/rev"
npass=0; nfail=0
chk() { if eval "$2"; then echo "PASS $1"; npass=$((npass + 1)); else echo "FAIL $1"; nfail=$((nfail + 1)); fi; }
okchk() { if eval "$2"; then echo "ok $1"; npass=$((npass + 1)); else echo "FAIL $1"; nfail=$((nfail + 1)); fi; }
fresh() {
  rp="$tmp/${3:-r}"; br="${4:-main}"
  rm -rf "$rp" "$rp".* "$tmp"/t "$tmp"/calls "$tmp"/revs "$tmp"/revenv "$tmp"/revargs "$tmp"/models "$tmp"/prompts "$tmp"/saw-partial "$tmp"/wslargs "$tmp"/sandbox-calls "$tmp"/bwrap-calls
  git init -q -b "$br" "$rp"
  ( cd "$rp" && echo a > a.txt && git add . && git commit -qm init )
  mkdir "$tmp/t"
  echo MARKER-SPEC > "$tmp/t/SPEC.md"
  printf 'echo VERIFY-NO\ngrep -q b a.txt\n' > "$tmp/t/verify.sh"
  echo "$1" > "$tmp/mode"
  echo "${2:-A}" > "$tmp/verdict"
}
go() { timeout 120 "$tmp/link/o-run" "$rp" "$tmp/t" "$@" > "$tmp/out" 2>&1 < /dev/null; echo $?; }
gowin() { REAL_WT="$real_wt" REAL_PATH="$PATH" PATH="$tmp/winpath:$PATH" timeout 120 "$tmp/link/o-run" "$rp" "$tmp/t" "$@" > "$tmp/out" 2>&1 < /dev/null; echo $?; }
golinux() { PATH="$tmp/linuxpath:$PATH" timeout 120 "$tmp/link/o-run" "$rp" "$tmp/t" "$@" > "$tmp/out" 2>&1 < /dev/null; echo $?; }
gobsd() { PATH="$tmp/bsdpath:$PATH" timeout 120 "$tmp/link/o-run" "$rp" "$tmp/t" "$@" > "$tmp/out" 2>&1 < /dev/null; echo $?; }
merged() { git -C "$rp" show "$br":a.txt 2>/dev/null | grep -q b && grep -q b "$rp/a.txt"; }
fresh good A; rc="$(go)"
chk "成功合併" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 1 ] && [ "$(grep -c x "$tmp/revs" 2>/dev/null)" = 1 ]'
stopat() { # <哨兵檔>：等它出現就中斷 o-run，10 秒內要收尾，裡面的行程也要停
  rm -f "$tmp/hung"; "$tmp/link/o-run" "$rp" "$tmp/t" > "$tmp/out" 2>&1 < /dev/null & p=$!; for _ in $(seq 150); do [ -s "$tmp/hung" ] && break; sleep 0.2; done; t0=$SECONDS; kill -TERM $p; wait $p; rc=$?; sleep 1; [ "$rc" = 143 ] && [ $((SECONDS - t0)) -lt 10 ] && [ -s "$tmp/hung" ] && ! kill -0 "$(cat "$tmp/hung")" 2>/dev/null; }
fresh hang A; O_REVIEWER= stopat; src=$?; fresh good A; printf 'grep -q b a.txt || exit 1; echo $$ > "$FK/hung"; exec sleep 60\n' > "$tmp/t/verify.sh"; stopat; vrc=$?; chk "審查或驗收途中被中斷，會立刻停乾淨" '[ "$src/$vrc" = 0/0 ]'
fresh good A; printf 'exit 0\n' > "$tmp/t/verify.sh"; rc="$(go)"
chk "動工前已過" '[ "$rc" = 4 ] && [ ! -f "$tmp/calls" ] && [ -z "$(git -C "$tmp/r" branch --list "o-*")" ]'
mkdir -p "$HOME/.config/devin"; echo '{"version":1,"hooks":{"PreToolUse":[{"hooks":[{"command":"node protected-zones.js"}]},{"hooks":[{"command":"other"}]}],"Stop":[{"hooks":[{"command":"nag"}]}]}}' > "$HOME/.config/devin/config.json"
fresh good A; rc="$(go)"; rm -r "$HOME/.config/devin"
chk "worker 不帶主 session 的規則與 hook" '[ "$rc" = 0 ] && jq -e ".read_config_from.claude == false and (.hooks|keys) == [\"PreToolUse\"] and (.hooks.PreToolUse|length) == 1" "$tmp/config" >/dev/null'
chk "worker 看得到驗收" 'grep -qE "改完在工作區跑 bash /.*/verify.sh" "$tmp/prompts"'
fresh good A; printf 'set -u\necho "$nope"\n' > "$tmp/t/verify.sh"; rc="$(go)"
chk "驗收腳本寫壞就不派" '[ "$rc" = 2 ] && [ ! -f "$tmp/calls" ] && grep -q "自己寫壞" "$tmp/out" && [ -z "$(git -C "$tmp/r" branch --list "o-*")" ]'
fresh never A; rc="$(go)"
w="$(git -C "$tmp/r" worktree list --porcelain | sed -n 's/^worktree //p' | tail -1)"
chk "兩次都沒過" '[ "$rc" = 1 ] && [ "$(cat "$tmp/calls" 2>/dev/null)" = 2 ] && ! merged && [ "$w" != "$tmp/r" ] && grep -qF "$w" "$tmp/out" && grep -q "驗收第 3 條和工單矛盾" "$tmp/out" && tail -1 "$HOME/.local/share/o/runs.tsv" | grep -q "異常結束 rc=7：驗收第 3 條"'
chk "保留 worktree 重跑" '[ "$w" != "$tmp/r" ] && echo good > "$tmp/mode" && rc2="$(go)" && [ "$rc2" = 0 ] && merged'
fresh second A; rc="$(go)"
chk "第二次才過，且不重送整份工單" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 2 ] && [ "$(grep -c MARKER-SPEC "$tmp/prompts")" = 1 ]'
for need in 4 5; do
  fresh creep A; echo $need > "$tmp/need"; printf 'cat a.txt\ngrep -qx b a.txt\n' > "$tmp/t/verify.sh"; rc="$(go)"
  chk "有進展最多派四次（第 $need 次才會好）" '[ "$(cat "$tmp/calls")" = 4 ] && if [ $need = 4 ]; then [ "$rc" = 0 ] && merged; else [ "$rc" = 1 ] && ! merged; fi'
done
fresh good A; printf 'git diff --name-only main | grep -vx a.txt && exit 1\ngrep -q b a.txt\n' > "$tmp/t/verify.sh"; rc="$(go)"
chk "範圍檢查直接比 main 就不派" '[ "$rc" = 2 ] && [ ! -f "$tmp/calls" ] && grep -q "merge-base" "$tmp/out"'
fresh good R; rc1="$(go)"; blk="$(grep -c 'BLOCK a.txt' "$tmp/out")"; rc2="$(go)"
chk "審查退件後重跑只審一次" '[ "$rc1" = 5 ] && [ "$blk" = 1 ] && [ "$rc2" = 0 ] && [ "$(cat "$tmp/calls")" = 1 ] && merged && [ "$(grep -c x "$tmp/revs" 2>/dev/null)" = 1 ]'
fresh repair C; rc="$(go)"
chk "退件可重現就自動修，只審一次" '[ "$rc" = 0 ] && merged && git -C "$rp" show main:a.txt | grep -q 修好 && [ "$(cat "$tmp/calls")" = 2 ] && [ "$(grep -c x "$tmp/revs")" = 1 ]'
fresh good C; rc="$(go)"; rc2="$(go)"
chk "退件沒修好不合併，重跑也擋" '[ "$rc" = 1 ] && [ "$rc2" = 1 ] && ! merged && [ "$(grep -c x "$tmp/revs")" = 1 ]'
fresh repair M; rc="$(go)"
chk "有一項不能重現就交回" '[ "$rc" = 5 ] && ! merged && [ "$(cat "$tmp/calls")" = 1 ]'
fresh good R; rc1="$(go)"; rm -f "$tmp/t/reviewed"; rc2="$(go)"
chk "刪 reviewed 後重跑不再審" '[ "$rc1" = 5 ] && [ "$rc2" = 0 ] && merged && [ "$(grep -c x "$tmp/revs" 2>/dev/null)" = 1 ] && [ "$(cat "$tmp/revenv" 2>/dev/null)" = 1 ] && grep -qF "o-run：已審過一次，本輪只跑機械驗收" "$tmp/out" && grep -qF "o-run：已審過一次，本輪只跑機械驗收" "$tmp/t/o-run.log"'
fresh good N; rc1="$(go)"; i=0; while [ "$i" -lt 10 ] && { [ -e "$rp.o-t" ] || git -C "$rp" show-ref --verify --quiet refs/heads/o-t; }; do sleep 1; i=$((i+1)); done; printf 'a\n' > "$rp/a.txt"; git -C "$rp" commit -qam regress; rc2="$(go)"
chk "審查沒裁決後重跑不再審" '[ "$rc1" = 0 ] && [ "$rc2" = 0 ] && merged && [ "$(grep -c x "$tmp/revs" 2>/dev/null)" = 1 ] && grep -q "已合併，但審查沒有裁決" "$HOME/.local/share/o/runs.tsv"'
fresh good A "r space"; rc="$(go)"
chk "路徑含空白" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 1 ]'
fresh good A; printf 'touch leftover\nexit 0\n' > "$tmp/t/verify.sh"; rc="$(go)"
chk "動工前已過且留下檔案" '[ "$rc" = 4 ] && [ ! -f "$tmp/calls" ] && [ -z "$(git -C "$rp" branch --list "o-*")" ] && [ "$(git -C "$rp" worktree list --porcelain | grep -c "^worktree ")" = 1 ]'
fresh good A r trunk; rc="$(go)"
chk "預設分支不是 main" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 1 ] && grep -qF "git diff trunk...HEAD false" "$tmp/revargs"'
fresh heartbeat A; rc="$(O_STALL_S=2 go)"
chk "心跳不算進展" '[ "$rc" = 1 ] && [ "$(cat "$tmp/calls" 2>/dev/null)" = 2 ] && grep -qF "連續 2 秒沒有新進展，提早停止" "$tmp/t/o-run.log" && grep -qF "連續 2 秒沒有新進展，提早停止" "$tmp/out"'
fresh progress A; rc="$(O_STALL_S=3 go)"
chk "有進展不誤停" '[ "$rc" = 0 ] && merged && ! grep -qF "提早停止" "$tmp/t/o-run.log"'
fresh nolog A; rc="$(O_STALL_S=1 go)"
chk "找不到日誌不判斷" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 1 ] && ! grep -qF "提早停止" "$tmp/t/o-run.log"'
fresh fallback A; rc="$(go)"
okchk "devin fallback resumes" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 2 ] && [ "$(sed -n 1p "$tmp/models")" = swe-2-1-high ] && [ "$(sed -n 2p "$tmp/models")" = deepseek-v4-flash-high ] && [ -f "$tmp/saw-partial" ] && grep -qF "o-run：swe-2-1-high 沒額度，改由 deepseek-v4-flash-high 接手" "$tmp/t/o-run.log" && grep -qF "o-run：swe-2-1-high 沒額度，改由 deepseek-v4-flash-high 接手" "$tmp/out" && grep -qF "前一位執行人因額度用完中途停止，工作區已有部分成果。先看 git status 與 git diff，接著做完，不要重做或還原。" "$tmp/prompts"'
fresh fallback A; rc="$(O_MODELS=swe-2-1-high go)"
okchk "devin fallback off" '[ "$rc" = 6 ] && [ "$(cat "$tmp/calls" 2>/dev/null)" = 1 ] && ! grep -q deepseek-v4-flash-high "$tmp/models"'
fresh falsepositive A; rc="$(go)"; okchk "devin fallback no false positive" '[ "$rc" = 1 ] && [ "$(cat "$tmp/calls" 2>/dev/null)" = 2 ] && ! grep -q deepseek-v4-flash-high "$tmp/models"'
fresh fallbackonce A; rc="$(go)"
okchk "兩個 Devin 模型都沒額度：停下問使用者，不自己用 Luna 或 Claude" '[ "$rc" = 6 ] && grep -q "結束 rc=6 .*先問使用者" "$tmp/t/o-run.log" && [ "$(xargs < "$tmp/models")" = "swe-2-1-high deepseek-v4-flash-high" ]'
printf '#!/bin/bash\nn=$(( $(cat "$FK/calls" 2>/dev/null || echo 0) + 1 )); echo $n > "$FK/calls"; echo "$*" > "$FK/claude.$n"; echo b$n | tr -d "$([ $n = 1 ] && echo b)" >> a.txt\n' > "$tmp/path/claude"; chmod +x "$tmp/path/claude"
fresh good A; rc="$(O_MODELS=sonnet go)"
okchk "同意後由 Claude 接手，第二輪仍帶完整工單" '[ "$rc" = 0 ] && merged && [ ! -e "$tmp/models" ] && grep -q -- "--model sonnet" "$tmp/claude.2" && grep -q MARKER-SPEC "$tmp/claude.2" && grep -q VERIFY-NO "$tmp/claude.2"'
fresh good A; rc="$(CLAUDE_CODE_SESSION_ID=yes O_MODELS=haiku gowin)"
chk "Windows 也能由 Claude 接手" '[ "$rc" = 0 ] && merged && [ "$(sed -n "6,7p" "$tmp/wslargs" | xargs)" = "claude haiku" ]'
fresh fallbackonce A; rc="$(CLAUDE_CODE_SESSION_ID=yes go)"
okchk "同一個 session 同意過就直接接 Claude" '[ "$rc" = 0 ] && merged && [ "$(wc -l < "$tmp/models" | tr -d " ")" = 2 ] && grep -q -- "--model haiku" "$tmp/claude.3"'
mkdir -p "$HOME/.local/share/o/off"; touch "$HOME/.local/share/o/off/off1"; fresh good A; rc="$(CLAUDE_CODE_SESSION_ID=off1 go)"
chk "/o-off 的 session 不能派工" '[ "$rc" = 2 ] && [ ! -e "$tmp/calls" ]'
fresh fallbackonce A; rc="$(CLAUDE_CODE_SESSION_ID=no go)"; okchk "別的 session 仍要先問" '[ "$rc" = 6 ] && [ "$(cat "$tmp/calls")" = 2 ]'
fresh good Q; rc="$(go)"; rc2="$(echo A > "$tmp/verdict"; go)"
okchk "審查沒額度：不合併、先問；重跑接著審" '[ "$rc" = 6 ] && [ "$rc2" = 0 ] && merged && [ "$(grep -c x "$tmp/revs")" = 2 ] && [ "$(cat "$tmp/calls")" = 1 ]'
fresh good A; rc="$(gowin)"
chk "Windows 成功合併且不用 sandbox-exec" '[ "$rc" = 0 ] && merged && [ ! -e "$tmp/sandbox-calls" ] && [ -f "$tmp/wslargs" ]'
chk "Windows 傳入路徑使用 /mnt/c" '[ -z "$(sed -n "5p;8,11p" "$tmp/wslargs" | grep -v "^/mnt/c/")" ]'
fresh winstall A; rc="$(O_STALL_S=2 gowin)"
stops="$(find "$tmp/t" -type f -name stop | wc -l)"
chk "Windows 停滯產生停止檔並提早停止" '[ "$rc" = 1 ] && [ "$stops" -ge 1 ] && grep -qF "連續 2 秒沒有新進展，提早停止" "$tmp/t/o-run.log" && grep -qF "連續 2 秒沒有新進展，提早停止" "$tmp/out"'
fresh good A; rc="$(golinux)"
chk "Linux devin 經過 bwrap" '[ "$rc" = 0 ] && merged && grep -q "cmd=devin" "$tmp/bwrap-calls"'
fresh good A; rc="$(go od)"
chk "od 已移除" '[ "$rc" = 2 ] && [ ! -e "$tmp/calls" ]'
fresh good A; rc="$(gobsd)"
chk "FreeBSD 拒跑且不建 worktree" '[ "$rc" = 2 ] && [ ! -e "$tmp/calls" ] && [ -z "$(git -C "$rp" branch --list "o-*")" ]'
fresh progress A; CLAUDE_CODE_SESSION_ID=s O_TEND_POLL=1 "$tmp/link/o-run" "$rp" "$tmp/t" > /dev/null 2>&1 & p=$!; sleep 4; tend="$(cd "$(dirname "$0")/.." && pwd)/skills/o/scripts/o-tend.py"; wake() { echo "{\"session_id\":\"$1\"}" | O_TEND_POLL=1 O_TEND_GRACE=0 python3 "$tend" wake; }
wake s 2> "$tmp/wake" & q=$!; sleep 1; kill -9 $p; wait $q; wrc=$?; wake other; orc=$?
chk "o-run 被 kill -9 會叫醒派工的 session，不吵別人" '[ "$wrc/$orc" = 2/0 ] && grep -qF "沒有收尾就消失" "$tmp/wake"'
echo "TOTAL PASS=$npass FAIL=$nfail"
[ "$nfail" = 0 ]
