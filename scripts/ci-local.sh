#!/usr/bin/env bash
set -euo pipefail
cd "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

DEGUARD_WO_VERIFY="$PWD/bin/wo-verify" bash test/delegate_guard_hooks_test.sh

# offline 收尾測試入口（codex 最終方案 §5.4）：全 fake 零模型費，各有內部或外層硬上限
for t in dcq_deps_test dcq_barrier_test dc_regress_test; do
  timeout --kill-after=5 600 bash "test/$t.sh" >/dev/null 2>&1 || { echo "ci-local: $t FAIL" >&2; exit 1; }
  echo "ci-local: $t PASS"
done
