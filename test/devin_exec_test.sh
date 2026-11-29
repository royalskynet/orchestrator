#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export DEVIN_BIN="$tmp/devin" CALL_LOG="$tmp/launched"
cat >"$DEVIN_BIN" <<'MOCK'
#!/usr/bin/env bash
if [ "$1" = models ]; then
  printf '  swe-2-1-high SWE-2.1 High  [262K context, %s]\n' "$PRICE"
  printf '  swe-2-1-high-lightning SWE-2.1 Ultrafast High  [262K context, Free]\n'
  exit "${LIST_RC:-0}"
fi
[ "$1 $2 $3 $4 $5 $6 $7" = '--process-model in-process --permission-mode accept-edits --model swe-2-1-high --print' ] || exit 99
printf '%s\n' "$8" >"$CALL_LOG"
MOCK
chmod +x "$DEVIN_BIN"
touch "$tmp/task.md"
run() { "$root/bin/devin-exec" 'test prompt' -f "$tmp/task.md" -m devin/swe-2-1-high; }
if PRICE=Paid run || PRICE=Free LIST_RC=1 run; then
  echo 'A paid or unverifiable model launched' >&2
  exit 1
fi
test ! -e "$CALL_LOG"
PRICE=Free run
grep -q 'test prompt' "$CALL_LOG"
grep -q 'task.md' "$CALL_LOG"
echo 'PASS Devin free-only launch'
