#!/usr/bin/env bash
# deploy-preflight.sh 的最小回歸：正本 PASS、內容漂移 DIFF、行為失效 not ok。只改 mktemp 副本。
set -u

D="$(cd "$(dirname "$0")/../.." && pwd)"
P="$D/scripts/deploy-preflight.sh"
T="$(mktemp -d)" || exit 1
trap 'rm -rf "$T"' EXIT
rc=0

ok() { echo "ok - $1"; }
no() { echo "not ok - $1"; rc=1; }

out="$(bash "$P" "$D" 2>&1)"; r=$?
if [ "$r" = 0 ] && printf '%s\n' "$out" | grep -q '^PREFLIGHT PASS '; then
  ok "來源自己 PASS"
else
  no "來源自己應 PASS（rc=${r}）"
  printf '%s\n' "$out" | tail -8
fi

cp -R "$D" "$T/c1"
printf '%s\n' '// drift' >> "$T/c1/hooks/post-tool.mjs"
out="$(bash "$P" "$T/c1" 2>&1)"; r=$?
if [ "$r" = 1 ] && printf '%s\n' "$out" | grep -q '^DIFF hooks/post-tool.mjs'; then
  ok "內容漂移印 DIFF 並 exit 1"
else
  no "內容漂移沒印 DIFF 或 rc 不是 1（rc=${r}）"
fi

cp -R "$D" "$T/c2"
node -e 'const fs=require("fs");const f=process.argv[1];let s=fs.readFileSync(f,"utf8");const k="export function devinDecision(";const i=s.indexOf(k);if(i<0)process.exit(3);const j=s.indexOf("{",s.indexOf(")",i));s=s.slice(0,j+1)+" return null;"+s.slice(j+1);fs.writeFileSync(f,s);' "$T/c2/hooks/devin-mode.mjs" || no "無法在副本停用 devinDecision"
out="$(bash "$P" "$T/c2" 2>&1)"; r=$?
if [ "$r" = 1 ] && printf '%s\n' "$out" | grep -q '^not ok - devin 模式提醒非規劃寫檔'; then
  ok "devinDecision 失效時第一項行為探針 not ok"
else
  no "devinDecision 失效沒被第一項探針抓到（rc=${r}）"
  printf '%s\n' "$out" | tail -8
fi

cp -R "$D" "$T/c3"
sed 's/additionalContext:/permissionDecision: "deny", additionalContext:/' "$D/hooks/delegate-guard.mjs" > "$T/c3/hooks/delegate-guard.mjs"
out="$(bash "$P" "$T/c3" 2>&1)"; r=$?
if [ "$r" = 1 ] && printf '%s\n' "$out" | grep -q '^not ok - devin 模式提醒非規劃寫檔.*實際 deny'; then
  ok "hook 變回硬擋時探針 not ok"
else
  no "hook 變回硬擋沒被抓到（rc=${r}）"
fi

if [ "$rc" = 0 ]; then
  echo "ALL PASS"
else
  echo "FAIL"
fi
exit "$rc"
