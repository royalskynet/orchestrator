#!/usr/bin/env bash
# Offline checks for the evidence-based gstack review path.
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
reviewer="$root/skills/o/scripts/reviewer.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/cfg"
cat > "$tmp/bin/devin" <<EOF
#!/usr/bin/env bash
model=""; last=""
for a in "\$@"; do [ "\$last" != --model ] || model="\$a"; last="\$a"; done
echo "\$model" >> "$tmp/models"; echo "\$*" > "$tmp/argv"
echo x 2>/dev/null > "$tmp/r/hacked"
case "\$(cat "$tmp/mode" 2>/dev/null)" in
  slow) exec sleep 30 ;;
  badjson) if [ "\$1" = list ]; then [ -e "$tmp/called" ] && echo '[{"id":"s1"}]' || echo '[]'; exit 0; fi
    case "\$*" in *"-r s1 "*) ;; *) touch "$tmp/called"; printf '\`\`\`json\n{"commit":\n\`\`\`\n'; exit 0 ;; esac ;;
  quota) [ "\$model" = "\$(cat "$tmp/has")" ] || { echo 'Agent error: Reached free model rate limit.'; exit 1; } ;;
esac
printf '%s\n' "\$last" > "$tmp/called"
pwd -P > "$tmp/cwd"
sed "s/@C@/\$(git -C "$tmp/r" rev-parse HEAD)/g" "$tmp/reply"
EOF
chmod +x "$tmp/bin/devin"
fails=0
pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }

ok() { if [ $? = 0 ]; then pass "$1"; else fail "$1"; printf 'rc=%s\n%s\n' "$rc" "$(cat "$tmp/out")"; fi; }

gitr() { git -C "$tmp/r" -c user.name=t -c user.email=t@example.invalid "$@"; }
mkrepo() {
  rm -rf "$tmp/r" "$tmp/called"
  mkdir -p "$tmp/r/task"
  git -C "$tmp/r" init -q
  printf 'base\n' > "$tmp/r/f.txt"; printf 'g\n' > "$tmp/r/g.txt"
  gitr add f.txt g.txt; gitr commit -qm base
  git -C "$tmp/r" rev-parse HEAD > "$tmp/r/task/base"
  { seq 1 40; echo MID_ONLY; } > "$tmp/r/f.txt"; gitr commit -qam one
  { seq 1 40; echo FINAL_LINE; } > "$tmp/r/f.txt"; gitr commit -qam two
  printf '# t\n' > "$tmp/r/task/SPEC.md"
  printf 'f.txt\nnew*.txt\n' > "$tmp/r/task/scope.txt"
  printf 'exit 0\n' > "$tmp/r/task/verify.sh"
}
reply_json() { # <blockers> [recheck] [checked]
  printf 'text\n```json\n{"commit":"@C@","checked":%s,"blockers":%s,"recheck":%s,"notes":["ok"]}\n```\n' "${3:-[\"f.txt:1 ok\"]}" "$1" "${2:-[]}" > "$tmp/reply"
}
blocker() { printf '[{"path":"%s","line":%s,"harm":"HARM_X","proof":{"kind":"%s","detail":"%s"}}]' "$1" "$2" "$3" "$4"; }

# The standalone reviewer uses the same prompt and judge, and keeps its interface.
mkrepo; reply_json '[]'
rc=0; PATH="$tmp/bin:/usr/bin:/bin" bash "$reviewer" "$tmp/r" --diff 'git diff HEAD' >"$tmp/out" 2>&1 </dev/null || rc=$?
[ "$rc" = 0 ] && [ "$(head -1 "$tmp/out")" = 'VERDICT: APPROVE' ] &&
   grep -qF 'Look for real defects' "$tmp/called" && grep -qF 'Command to inspect the changes: git diff HEAD' "$tmp/called"; ok 'reviewer uses shared review'

mkrepo; reply_json '[]'; rm -f "$tmp/cwd"
rc=0; (cd "$tmp" && PATH="$tmp/bin:/usr/bin:/bin" bash "$reviewer" "$tmp/r" --diff 'git diff HEAD') >"$tmp/out" 2>&1 </dev/null || rc=$?
[ "$rc" = 0 ] && [ "$(cat "$tmp/cwd" 2>/dev/null)" = "$(cd "$tmp/r" && pwd -P)" ]; ok 'reviewer runs model inside repo'
mkrepo; printf 'VERDICT: APPROVE\n' > "$tmp/reply"
rc=0; PATH="$tmp/bin:/usr/bin:/bin" bash "$reviewer" "$tmp/r" >"$tmp/out" 2>&1 </dev/null || rc=$?
[ "$rc" = 3 ] && grep -q 'REVIEW-ERROR' "$tmp/out"; ok 'reviewer invalid reply is an error'

mkrepo; printf '\140\140\140json\n{"notes":["\344\270' > "$tmp/raw"
rc=0; python3 -B "$root/skills/o/scripts/ds-review.py" judge --repo "$tmp/r" --reply "$tmp/raw" >"$tmp/out" 2>&1 || rc=$?
[ "$rc" = 4 ] && grep -q '^INVALID: ' "$tmp/out" && ! grep -q Traceback "$tmp/out"; ok 'truncated UTF-8 reply is invalid'

# Punctuation before a trace anchor is stripped left-to-right only after the full candidate fails.
mkrepo
printf 'readme\n' > "$tmp/r/README.md"
commit="$(git -C "$tmp/r" rev-parse HEAD)"
punct_fail=""
for punct in ',' ';' '=' '['; do
  reply_json "$(blocker f.txt 3 trace "trace${punct}README.md:1")"
  sed "s/@C@/$commit/g" "$tmp/reply" > "$tmp/reply.case"
  rc=0; python3 -B "$root/skills/o/scripts/ds-review.py" judge --repo "$tmp/r" --reply "$tmp/reply.case" >"$tmp/out" 2>&1 || rc=$?
  if [ "$rc" != 5 ]; then
    punct_fail="$punct_fail $punct(rc=$rc)"
  fi
done
if [ -z "$punct_fail" ]; then
  pass 'punctuated trace prefix is proof'
else
  fail 'punctuated trace prefix is proof'; printf 'failures:%s\n' "$punct_fail"
fi

mkrepo
printf 'comma\n' > "$tmp/r/new,a.txt"
commit="$(git -C "$tmp/r" rev-parse HEAD)"
reply_json "$(blocker 'new,a.txt' 1 trace 'new,a.txt:1')"
sed "s/@C@/$commit/g" "$tmp/reply" > "$tmp/reply.case"
rc=0; python3 -B "$root/skills/o/scripts/ds-review.py" judge --repo "$tmp/r" --reply "$tmp/reply.case" >"$tmp/out" 2>&1 || rc=$?
[ "$rc" = 5 ]; ok 'comma filename trace anchor is proof'

mkrepo
commit="$(git -C "$tmp/r" rev-parse HEAD)"
reply_json "$(blocker f.txt 3 trace 'trace,missing.txt:1')"
sed "s/@C@/$commit/g" "$tmp/reply" > "$tmp/reply.case"
rc=0; python3 -B "$root/skills/o/scripts/ds-review.py" judge --repo "$tmp/r" --reply "$tmp/reply.case" >"$tmp/out" 2>&1 || rc=$?
[ "$rc" = 0 ] && grep -q '^UNPROVEN ' "$tmp/out"; ok 'missing punctuated trace anchor is unproven'

# Lone surrogates never escape into output or state, and make blocker proof unproven.
mkrepo
commit="$(git -C "$tmp/r" rev-parse HEAD)"
cat > "$tmp/reply.in" <<'EOF2'
```json
{"commit":"@C@","checked":["f.txt:1 ok"],"blockers":[{"path":"f.txt","line":3,"harm":"HARM_SUR","proof":{"kind":"trace","detail":"f.txt:3 \ud800"}}],"recheck":[],"notes":[]}
```
EOF2
sed "s/@C@/$commit/g" "$tmp/reply.in" > "$tmp/reply.case"
rc=0; python3 -B "$root/skills/o/scripts/ds-review.py" judge --repo "$tmp/r" --reply "$tmp/reply.case" >"$tmp/out" 2>&1 || rc=$?
[ "$rc" = 0 ] && grep -q '^UNPROVEN ' "$tmp/out" && ! grep -q Traceback "$tmp/out"; ok 'surrogate blocker proof is unproven'

cat > "$tmp/reply.in" <<'EOF2'
```json
{"commit":"@C@","checked":["f.txt:1 \ud800"],"blockers":[],"recheck":[{"id":"B1","verdict":"fixed","proof":"\ud800"}],"notes":["note \ud800"]}
```
EOF2
sed "s/@C@/$commit/g" "$tmp/reply.in" > "$tmp/reply.case"
rc=0; python3 -B "$root/skills/o/scripts/ds-review.py" judge --repo "$tmp/r" --reply "$tmp/reply.case" >"$tmp/out" 2>&1 || rc=$?
[ "$rc" = 0 ] && grep -q '^REASON: note ?$' "$tmp/out" && ! grep -q Traceback "$tmp/out"; ok 'surrogate reply fields are printable'

mkrepo; gitr checkout -qb o-once; reply_json '[]'; rm -f "$tmp/called"
rc=0; PATH="$tmp/bin:/usr/bin:/bin" bash "$reviewer" "$tmp/r" --diff 'git diff HEAD' >"$tmp/out" 2>&1 </dev/null || rc=$?
[ "$rc" = 3 ] && grep -qF 'REVIEW-ERROR: o-run 工單只准由 o-run 審查一次' "$tmp/out" && [ ! -e "$tmp/called" ]; ok 'o- branch direct reviewer is rejected'

mkrepo; gitr checkout -qb o-once; reply_json '[]'; rm -f "$tmp/called"
echo '{}' > "$tmp/cfg/d.json"; rc=0; O_REVIEW_CONFIG="$tmp/cfg/d.json" O_RUN_REVIEW=1 PATH="$tmp/bin:/usr/bin:/bin" bash "$reviewer" "$tmp/r" --diff 'git diff HEAD' >"$tmp/out" 2>&1 </dev/null || rc=$?
[ "$rc" = 0 ] && grep -qF 'ONLY REVIEW ROUND' "$tmp/called" && grep -qF -- "--config $tmp/cfg/d.json " "$tmp/argv"; ok 'o-run review prompt says only round，且用隔離設定'

review() { rm -f "$tmp/models"; rc=0; PATH="$tmp/bin:/usr/bin:/bin" bash "$reviewer" "$tmp/r" --diff 'git diff HEAD' >"$tmp/out" 2>&1 </dev/null || rc=$?; }
mkrepo; reply_json '[]'; echo quota > "$tmp/mode"; echo deepseek-v4-flash-high > "$tmp/has"; review
[ "$rc" = 0 ] && [ "$(xargs < "$tmp/models")" = 'swe-2-1-high deepseek-v4-flash-high' ]; ok 'quota moves to the next model'
echo none > "$tmp/has"; review; [ "$rc" = 6 ] && [ "$(wc -l < "$tmp/models" | tr -d ' ')" = 2 ] && ! grep -q luna "$tmp/models"; ok '審查全沒額度回 6，不自己用 Luna'
if [ ! -e "$tmp/r/hacked" ]; then pass 'reviewer cannot write the repo'; else fail 'reviewer cannot write the repo'; fi
echo slow > "$tmp/mode"; DS_REVIEWER_TIMEOUT=2 review
if [ "$rc" = 3 ] && [ "$(wc -l < "$tmp/models" | tr -d ' ')" = 1 ]; then pass 'timeout calls one model only'; else fail 'timeout calls one model only'; cat "$tmp/out"; fi

echo badjson > "$tmp/mode"; mkrepo; reply_json "$(blocker f.txt 1 test d)"; review
grep -qF 'VERDICT: REJECT' "$tmp/out" && grep -qF 'do not review again' "$tmp/called" && [ "$(tail -1 "$tmp/models")" = swe-2-1-low ]; ok 'JSON 壞掉就請同一個會話重印，不丟掉退件'
rm -f "$tmp/mode"
chkrev() { mkrepo; reply_json "[{\"path\":\"f.txt\",\"line\":1,\"harm\":\"H\",\"check\":\"$1\",\"proof\":{\"kind\":\"test\",\"detail\":\"d\"}}]"; O_RUN_REVIEW=1 review; grep -q '^BLOCK ' "$tmp/out"; }
chkrev "grep -q 'NOPE 中' f.txt" && grep -qF CHECK "$tmp/out" && [ "$(eval "printf %s $(sed -n 's/^CHECK //p' "$tmp/out")")" = "grep -q 'NOPE 中' f.txt" ]; ok '重現得出來的退件附檢查'
for c in true nosuchcmd_x 'if then' 'true #\ntrue'; do chkrev "$c" && ! grep -q '^CHECK ' "$tmp/out"; ok "重現不了的退件不附檢查：$c"; done
chkrev 'x=NOPE\ngrep -q $x f.txt' && [ "$(grep -c '^CHECK ' "$tmp/out")" = 1 ] && [ "$(eval "printf %s $(sed -n 's/^CHECK //p' "$tmp/out")")" = $'x=NOPE\ngrep -q $x f.txt' ]; ok '多行的檢查也會附上，且仍是一行輸出'
mkrepo; reply_json '[{"path":"f.txt","line":1,"harm":"H","proof":{"kind":"test","detail":"d","check":"false"}}]'; O_RUN_REVIEW=1 review; grep -q '^CHECK false' "$tmp/out"; ok '檢查寫進 proof 裡也收'
chkrev 'echo x > f.txt; false' && [ "$(tail -1 "$tmp/r/f.txt")" = FINAL_LINE ]; ok '重跑檢查改不到 repo'

[ "$fails" = 0 ]
