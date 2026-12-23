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
    *) shift ;;
  esac
done
printf '%s\n' "$model" >> "$FK/models"
printf '\n[call %s model %s]\n%s\n' "$n" "$model" "$prompt" >> "$FK/prompts"
case "$(cat "$FK/mode")" in
  good) echo b >> a.txt ;;
  second) if [ "$n" -ge 2 ]; then echo b >> a.txt; else echo c >> a.txt; fi ;;
  never) echo c >> a.txt ;;
  fallback)
    if [ "$model" = swe-2-1-high ]; then
      echo partial >> a.txt
      echo 'Agent error: Reached free model rate limit. Upgrade to Max for higher limits.'
      exit 1
    fi
    grep -q partial a.txt && : > "$FK/saw-partial"
    echo b >> a.txt
    exit 0
    ;;
  falsepositive)
    echo 'worker notes: copied text mentions HTTP 429 and quota exceeded'
    [ "$n" = 1 ] && exit 0
    exit 1
    ;;
  fallbackonce)
    if [ "$model" = swe-2-1-high ]; then
      echo 'Agent error: Reached free model rate limit. Upgrade to Max for higher limits.'
    else
      echo 'Error: rate limit reached'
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
  odprogress)
    i=0
    while [ "$i" -lt 5 ]; do echo "od progress $i"; sleep 1; i=$((i + 1)); done
    echo b >> a.txt
    ;;
  nolog) sleep 5; echo b >> a.txt ;;
esac
exit 7
EOS
cp "$tmp/path/devin" "$tmp/path/opencode"
cat > "$tmp/rev" <<'EOS'
#!/bin/bash
echo x >> "$FK/revs"
echo "$*" >> "$FK/revargs"
case "$(cat "$FK/verdict")" in
  R) echo "VERDICT: REJECT"; echo "BLOCK a.txt:1 because" ;;
  A) echo "VERDICT: APPROVE" ;;
esac
EOS
chmod +x "$tmp/path/devin" "$tmp/path/opencode" "$tmp/rev"
if ! sandbox-exec -p '(version 1)(allow default)' /usr/bin/true >/dev/null 2>&1; then
  cat > "$tmp/path/sandbox-exec" <<'EOS'
#!/bin/bash
[ "$1" = -p ] && shift 2
exec "$@"
EOS
  chmod +x "$tmp/path/sandbox-exec"
fi
export PATH="$tmp/path:$PATH" O_REVIEWER="$tmp/rev"
npass=0; nfail=0
chk() { if eval "$2"; then echo "PASS $1"; npass=$((npass + 1)); else echo "FAIL $1"; nfail=$((nfail + 1)); fi; }
okchk() { if eval "$2"; then echo "ok $1"; npass=$((npass + 1)); else echo "FAIL $1"; nfail=$((nfail + 1)); fi; }
fresh() {
  rp="$tmp/${3:-r}"; br="${4:-main}"
  rm -rf "$rp" "$rp".* "$tmp"/t "$tmp"/calls "$tmp"/revs "$tmp"/revargs "$tmp"/models "$tmp"/prompts "$tmp"/saw-partial
  git init -q -b "$br" "$rp"
  ( cd "$rp" && echo a > a.txt && git add . && git commit -qm init )
  mkdir "$tmp/t"
  echo MARKER-SPEC > "$tmp/t/SPEC.md"
  printf 'echo VERIFY-NO\ngrep -q b a.txt\n' > "$tmp/t/verify.sh"
  echo "$1" > "$tmp/mode"
  echo "${2:-A}" > "$tmp/verdict"
}
go() { timeout 120 "$tmp/link/o-run" "$rp" "$tmp/t" "$@" > "$tmp/out" 2>&1 < /dev/null; echo $?; }
merged() { git -C "$rp" show "$br":a.txt 2>/dev/null | grep -q b && grep -q b "$rp/a.txt"; }
fresh good A; rc="$(go)"
chk "成功合併" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 1 ] && [ "$(grep -c x "$tmp/revs" 2>/dev/null)" = 1 ]'
fresh good A; printf 'exit 0\n' > "$tmp/t/verify.sh"; rc="$(go)"
chk "動工前已過" '[ "$rc" = 4 ] && [ ! -f "$tmp/calls" ] && [ -z "$(git -C "$tmp/r" branch --list "o-*")" ]'
fresh never A; rc="$(go)"
w="$(git -C "$tmp/r" worktree list --porcelain | sed -n 's/^worktree //p' | tail -1)"
chk "兩次都沒過" '[ "$rc" = 1 ] && [ "$(cat "$tmp/calls" 2>/dev/null)" = 2 ] && ! merged && [ "$w" != "$tmp/r" ] && grep -qF "$w" "$tmp/out"'
chk "保留 worktree 重跑" '[ "$w" != "$tmp/r" ] && echo good > "$tmp/mode" && rc2="$(go)" && [ "$rc2" = 0 ] && merged'
fresh second A; rc="$(go)"
chk "第二次才過" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 2 ]'
fresh good R; rc1="$(go)"; blk="$(grep -c 'BLOCK a.txt' "$tmp/out")"; rc2="$(go)"
chk "審查退件後重跑只審一次" '[ "$rc1" = 5 ] && [ "$blk" = 1 ] && [ "$rc2" = 0 ] && merged && [ "$(grep -c x "$tmp/revs" 2>/dev/null)" = 1 ]'
fresh good A "r space"; rc="$(go)"
chk "路徑含空白" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 1 ]'
fresh good A; printf 'touch leftover\nexit 0\n' > "$tmp/t/verify.sh"; rc="$(go)"
chk "動工前已過且留下檔案" '[ "$rc" = 4 ] && [ ! -f "$tmp/calls" ] && [ -z "$(git -C "$rp" branch --list "o-*")" ] && [ "$(git -C "$rp" worktree list --porcelain | grep -c "^worktree ")" = 1 ]'
fresh good A r trunk; rc="$(go)"
chk "預設分支不是 main" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 1 ] && grep -qF "git diff trunk...HEAD" "$tmp/revargs"'
fresh heartbeat A; rc="$(O_STALL_S=2 go)"
chk "心跳不算進展" '[ "$rc" = 1 ] && [ "$(cat "$tmp/calls" 2>/dev/null)" = 2 ] && grep -qF "連續 2 秒沒有新進展，提早停止" "$tmp/t/o-run.log" && grep -qF "連續 2 秒沒有新進展，提早停止" "$tmp/out"'
fresh odprogress A; rc="$(O_STALL_S=2 go od)"
chk "有進展不誤停" '[ "$rc" = 0 ] && merged && ! grep -qF "提早停止" "$tmp/t/o-run.log"'
fresh nolog A; rc="$(O_STALL_S=1 go)"
chk "找不到日誌不判斷" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 1 ] && ! grep -qF "提早停止" "$tmp/t/o-run.log"'
fresh fallback A; rc="$(go)"
okchk "devin fallback resumes" '[ "$rc" = 0 ] && merged && [ "$(cat "$tmp/calls" 2>/dev/null)" = 2 ] && [ "$(sed -n 1p "$tmp/models")" = swe-2-1-high ] && [ "$(sed -n 2p "$tmp/models")" = deepseek-v4-flash-high ] && [ -f "$tmp/saw-partial" ] && grep -qF "o-run：swe-2-1-high 沒額度，改由 deepseek-v4-flash-high 接手" "$tmp/t/o-run.log" && grep -qF "o-run：swe-2-1-high 沒額度，改由 deepseek-v4-flash-high 接手" "$tmp/out" && grep -qF "前一位執行人因額度用完中途停止，工作區已有部分成果。先看 git status 與 git diff，接著做完，不要重做或還原。" "$tmp/prompts"'
fresh fallback A; rc="$(O_DEVIN_FALLBACK=off go)"
okchk "devin fallback off" '[ "$rc" = 1 ] && [ "$(cat "$tmp/calls" 2>/dev/null)" = 2 ] && ! grep -q deepseek-v4-flash-high "$tmp/models"'
fresh falsepositive A; rc="$(go)"
okchk "devin fallback no false positive" '[ "$rc" = 1 ] && [ "$(cat "$tmp/calls" 2>/dev/null)" = 2 ] && ! grep -q deepseek-v4-flash-high "$tmp/models"'
fresh fallbackonce A; rc="$(go)"
okchk "devin fallback once" '[ "$rc" = 1 ] && [ "$(cat "$tmp/calls" 2>/dev/null)" = 3 ] && [ "$(grep -c "^swe-2-1-high$" "$tmp/models")" = 1 ] && [ "$(grep -c "^deepseek-v4-flash-high$" "$tmp/models")" = 2 ] && [ "$(grep -cF "o-run：swe-2-1-high 沒額度" "$tmp/t/o-run.log")" = 1 ]'
echo "TOTAL PASS=$npass FAIL=$nfail"
[ "$nfail" = 0 ]
