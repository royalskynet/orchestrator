#!/usr/bin/env bash
# Offline checks for the evidence-based gstack review path.
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
reviewer="$root/skills/o/scripts/reviewer.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/cfg"
cat > "$tmp/bin/opencode" <<EOF
#!/usr/bin/env bash
prev=""; last=""
for a in "\$@"; do prev="\$a"; last="\$a"; done
printf '%s\n' "\$last" > "$tmp/called"
pwd -P > "$tmp/cwd"
sed "s/@C@/\$(git -C "$tmp/r" rev-parse HEAD)/g" "$tmp/reply"
EOF
chmod +x "$tmp/bin/opencode"
fails=0
pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }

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
if [ "$rc" = 0 ] && [ "$(head -1 "$tmp/out")" = 'VERDICT: APPROVE' ] &&
   grep -qF 'Look for real defects' "$tmp/called" && grep -qF 'Command to inspect the changes: git diff HEAD' "$tmp/called"; then
  pass 'reviewer uses shared review'
else
  fail 'reviewer uses shared review'; printf 'rc=%s\n%s\n' "$rc" "$(cat "$tmp/out")"
fi

mkrepo; reply_json '[]'; rm -f "$tmp/cwd"
rc=0; (cd "$tmp" && PATH="$tmp/bin:/usr/bin:/bin" bash "$reviewer" "$tmp/r" --diff 'git diff HEAD') >"$tmp/out" 2>&1 </dev/null || rc=$?
if [ "$rc" = 0 ] && [ "$(cat "$tmp/cwd" 2>/dev/null)" = "$(cd "$tmp/r" && pwd -P)" ]; then
  pass 'reviewer runs model inside repo'
else
  fail 'reviewer runs model inside repo'; printf 'rc=%s cwd=%s\n%s\n' "$rc" "$(cat "$tmp/cwd" 2>/dev/null)" "$(cat "$tmp/out")"
fi
mkrepo; printf 'VERDICT: APPROVE\n' > "$tmp/reply"
rc=0; PATH="$tmp/bin:/usr/bin:/bin" bash "$reviewer" "$tmp/r" >"$tmp/out" 2>&1 </dev/null || rc=$?
if [ "$rc" = 3 ] && grep -q 'REVIEW-ERROR' "$tmp/out"; then
  pass 'reviewer invalid reply is an error'
else
  fail 'reviewer invalid reply is an error'; printf 'rc=%s\n%s\n' "$rc" "$(cat "$tmp/out")"
fi

mkrepo; printf '\140\140\140json\n{"notes":["\344\270' > "$tmp/raw"
rc=0; python3 -B "$root/skills/o/scripts/ds-review.py" judge --repo "$tmp/r" --reply "$tmp/raw" >"$tmp/out" 2>&1 || rc=$?
if [ "$rc" = 4 ] && grep -q '^INVALID: ' "$tmp/out" && ! grep -q Traceback "$tmp/out"; then
  pass 'truncated UTF-8 reply is invalid'
else
  fail 'truncated UTF-8 reply is invalid'; printf 'rc=%s\n%s\n' "$rc" "$(cat "$tmp/out")"
fi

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
if [ "$rc" = 5 ]; then
  pass 'comma filename trace anchor is proof'
else
  fail 'comma filename trace anchor is proof'; printf 'rc=%s\n%s\n' "$rc" "$(cat "$tmp/out")"
fi

mkrepo
commit="$(git -C "$tmp/r" rev-parse HEAD)"
reply_json "$(blocker f.txt 3 trace 'trace,missing.txt:1')"
sed "s/@C@/$commit/g" "$tmp/reply" > "$tmp/reply.case"
rc=0; python3 -B "$root/skills/o/scripts/ds-review.py" judge --repo "$tmp/r" --reply "$tmp/reply.case" >"$tmp/out" 2>&1 || rc=$?
if [ "$rc" = 0 ] && grep -q '^UNPROVEN ' "$tmp/out"; then
  pass 'missing punctuated trace anchor is unproven'
else
  fail 'missing punctuated trace anchor is unproven'; printf 'rc=%s\n%s\n' "$rc" "$(cat "$tmp/out")"
fi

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
if [ "$rc" = 0 ] && grep -q '^UNPROVEN ' "$tmp/out" && ! grep -q Traceback "$tmp/out"; then
  pass 'surrogate blocker proof is unproven'
else
  fail 'surrogate blocker proof is unproven'; printf 'rc=%s\n%s\n' "$rc" "$(cat "$tmp/out")"
fi

cat > "$tmp/reply.in" <<'EOF2'
```json
{"commit":"@C@","checked":["f.txt:1 \ud800"],"blockers":[],"recheck":[{"id":"B1","verdict":"fixed","proof":"\ud800"}],"notes":["note \ud800"]}
```
EOF2
sed "s/@C@/$commit/g" "$tmp/reply.in" > "$tmp/reply.case"
rc=0; python3 -B "$root/skills/o/scripts/ds-review.py" judge --repo "$tmp/r" --reply "$tmp/reply.case" >"$tmp/out" 2>&1 || rc=$?
if [ "$rc" = 0 ] && grep -q '^REASON: note ?$' "$tmp/out" && ! grep -q Traceback "$tmp/out"; then
  pass 'surrogate reply fields are printable'
else
  fail 'surrogate reply fields are printable'; printf 'rc=%s\n%s\n' "$rc" "$(cat "$tmp/out")"
fi

[ "$fails" = 0 ]
