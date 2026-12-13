#!/usr/bin/env bash
# 相容驗收入口：attempt-state 的正式實作是 dcq_attempt_ledger_test.sh。
# 直接執行正本，避免複製出弱化或漂移的替身。
set -u
exec bash "$(dirname "$0")/dcq_attempt_ledger_test.sh" "$@"
