#!/usr/bin/env bash
# o-run 的 Linux／WSL 沙箱：禁區在 worker 內看不到、寫不進去；WSL 的 interop 被封。
# 用假的 devin（印出它在沙箱內看到的東西）跑真的 o-run。非 Linux 直接略過。
set -u
[ "$(uname -s)" = Linux ] || { echo "skip: 非 Linux"; exit 0; }
command -v bwrap >/dev/null && command -v wt >/dev/null || { echo "skip: 缺 bwrap 或 wt"; exit 0; }
here="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fail=0; ok() { echo "ok - $1"; }; bad() { echo "not ok - $1"; fail=1; }

export HOME="$tmp/home"
mkdir -p "$HOME/.creds" "$HOME/.ssh" "$HOME/.claude/projects" "$tmp/extra" "$tmp/bin" "$tmp/ticket"
echo SECRET > "$HOME/.creds/key"; echo SECRET > "$HOME/.ssh/id"; echo SECRET > "$tmp/extra/win"
git init -q -b main "$tmp/repo"
( cd "$tmp/repo" && git config user.email t@t && git config user.name t && echo a > a && git add a && git commit -qm init )

cat > "$tmp/bin/devin" <<'EOF'
#!/usr/bin/env bash
{
  echo "creds=$(ls -A "$HOME/.creds" | wc -l)"
  echo "ssh=$(ls -A "$HOME/.ssh" | wc -l)"
  echo "extra=$(ls -A "$PROBE_EXTRA" | wc -l)"
  echo leak > "$HOME/.creds/written" 2>/dev/null
  if [ -d /run/WSL ]; then
    echo "interop=$(/mnt/c/Windows/System32/cmd.exe /c echo LEAK 2>/dev/null | tr -d '\r' | grep -c LEAK)"
  else
    echo "interop=0"
  fi
} > probe.txt
echo done > out.txt
EOF
chmod +x "$tmp/bin/devin"
printf '# 任務\n產生 out.txt\n' > "$tmp/ticket/SPEC.md"
printf '[ -f out.txt ]\n' > "$tmp/ticket/verify.sh"
printf '#!/usr/bin/env bash\necho "VERDICT: APPROVE"\n' > "$tmp/reviewer"; chmod +x "$tmp/reviewer"

PROBE_EXTRA="$tmp/extra" O_SANDBOX_DENY="$tmp/extra" O_REVIEWER="$tmp/reviewer" PATH="$tmp/bin:$PATH" \
  bash "$here/bin/o-run" "$tmp/repo" "$tmp/ticket" devin >/dev/null 2>&1
rc=$?
[ "$rc" = 0 ] && ok "o-run 完成並合併（rc=0）" || bad "o-run rc=$rc：$(tail -n 5 "$tmp/ticket/o-run.log")"
p="$(git -C "$tmp/repo" show main:probe.txt 2>/dev/null)"
for k in creds ssh extra interop; do
  echo "$p" | grep -qx "$k=0" && ok "沙箱內 $k 看不到" || bad "沙箱內 $k 外洩：$(echo "$p" | grep "^$k=")"
done
[ ! -e "$HOME/.creds/written" ] && ok "寫進禁區的檔案沒有落到真實目錄" || bad "禁區被寫入"
[ "$(cat "$HOME/.creds/key")" = SECRET ] && ok "真實憑證檔沒被動到" || bad "真實憑證檔被改"
exit $fail
