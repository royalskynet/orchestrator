#!/usr/bin/env bash
set -u
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
for f in test/*_test.sh; do
  timeout 280 bash "$f" >"$tmp/out" 2>&1
  rc=$?
  base="${f##*/}"
  if [ "$rc" -eq 0 ]; then
    echo "PASS $base"; pass=$((pass + 1))
  else
    echo "FAIL $base rc=$rc"; fail=$((fail + 1))
  fi
done
echo "TOTAL PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
