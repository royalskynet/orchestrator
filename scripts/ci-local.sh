#!/usr/bin/env bash
set -euo pipefail
cd "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

DEGUARD_WO_VERIFY="$PWD/bin/wo-verify" bash test/delegate_guard_hooks_test.sh
