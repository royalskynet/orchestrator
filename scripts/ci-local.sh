#!/usr/bin/env bash
set -euo pipefail
cd "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

DEGUARD_WO_VERIFY="$PWD/bin/wo-verify" bash test/delegate_guard_hooks_test.sh

for t in shape_test o_delegate_test wo_verify_stdin_test deep_lint_bang_test; do
  timeout --kill-after=5 600 bash "test/$t.sh" >/dev/null 2>&1 || { echo "ci-local: $t FAIL" >&2; exit 1; }
  echo "ci-local: $t PASS"
done
