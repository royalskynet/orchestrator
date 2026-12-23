#!/usr/bin/env bash
set -euo pipefail

if [ $# -lt 1 ]; then
  echo "用法: wo-preflight.sh <WO.md>" >&2
  exit 2
fi
wo="$1"

dump_rc=0
dump="$(wo-verify "$wo" --dump 2>&1)" || dump_rc=$?
if [ "$dump_rc" -ne 0 ]; then
  printf '%s\n' "$dump"
  exit "$dump_rc"
fi

tmpdir="$(mktemp -d)"
cleanup() { rm -rf "$tmpdir"; }
trap cleanup EXIT

dumpfile="$tmpdir/dump.sh"
results="$tmpdir/results.tsv"
wrapper="$tmpdir/run.sh"
printf '%s\n' "$dump" > "$dumpfile"
: > "$results"

# 掃描：echo rc=$? 或 | tail 後接 echo rc 的寫法
if grep -Eq 'echo[[:space:]]+rc=\$\?' "$dumpfile" || grep -Pqz '\|\s*tail\b.*echo\s+rc' "$dumpfile" 2>/dev/null || perl -0777 -ne 'exit 0 if /\|\s*tail\b.*?echo\s+rc/s; exit 1' "$dumpfile" 2>/dev/null; then
  echo "rc= 讀到的是 tail 的 rc"
  exit 1
fi

has_helpers=0
if grep -Eq '(^|[[:space:];&|(])check([[:space:]]|$)|(^|[[:space:];&|(])guard([[:space:]]|$)' "$dumpfile"; then
  has_helpers=1
fi

cat > "$wrapper" <<'BASH'
#!/usr/bin/env bash
set -euo pipefail
RESULTS_FILE="$1"
DUMP_FILE="$2"
MODE="$3"

check() {
  local name="$1"
  local cmd="$2"
  local rc=0
  bash -c "$cmd" || rc=$?
  printf '%s\tcheck\t%s\n' "$name" "$rc" >> "$RESULTS_FILE"
}

guard() {
  local name="$1"
  local cmd="$2"
  local rc=0
  bash -c "$cmd" || rc=$?
  printf '%s\tguard\t%s\n' "$name" "$rc" >> "$RESULTS_FILE"
}

if [ "$MODE" = "helpers" ]; then
  # shellcheck disable=SC1090
  . "$DUMP_FILE"
else
  rc=0
  bash -euo pipefail "$DUMP_FILE" || rc=$?
  printf '%s\tcheck\t%s\n' "script" "$rc" >> "$RESULTS_FILE"
fi
BASH
chmod +x "$wrapper"

if [ "$has_helpers" -eq 1 ]; then
  bash "$wrapper" "$results" "$dumpfile" helpers
else
  bash "$wrapper" "$results" "$dumpfile" whole
fi

echo "名稱	類型	rc"
if [ -f "$results" ]; then
  while IFS=$'\t' read -r name type rc; do
    [ -n "${name:-}" ] || continue
    printf '%s\t%s\t%s\n' "$name" "$type" "$rc"
  done < "$results"
fi

bad=0
if [ -f "$results" ]; then
  while IFS=$'\t' read -r name type rc; do
    [ -n "${name:-}" ] || continue
    if [ "$type" = "check" ] && [ "$rc" -eq 0 ]; then
      echo "空轉：開工前已成立"
      bad=1
    fi
    if [ "$type" = "guard" ] && [ "$rc" -ne 0 ]; then
      echo "守護類開工前就失敗"
      bad=1
    fi
  done < "$results"
fi

if [ "$bad" -ne 0 ]; then
  exit 1
fi
exit 0
