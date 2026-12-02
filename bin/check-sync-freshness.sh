#!/bin/sh
# zero-token 同步新鮮度檢查（2026-12-01 Fable 裁決）：比對正本 HEAD sha 與 monorepo 最近 sync commit 裡的 sha。
# 超過 MAX_AGE_H 小時不一致就輸出警告（exit 1），由 launchd 或手動跑；一致或無資料 exit 0。
E="$HOME/dev/ether-projects"
R="$HOME/dev/orchestrator"
MAX_AGE_H="${FRESHNESS_MAX_H:-36}"
head_sha="$(git -C "$R" rev-parse --short HEAD 2>/dev/null)" || exit 0
[ -n "$head_sha" ] || exit 0
synced="$(git -C "$E" log --format='%s %b' -30 -- dispatch-router 2>/dev/null | grep -oE 'sync from.*' | grep -oE '[0-9a-f]{7,9}' | head -1)"
if [ "$synced" = "$head_sha" ]; then
  exit 0
fi
if [ -z "$synced" ]; then
  echo "sync-freshness: monorepo 找不到 sync 紀錄（正本 HEAD ${head_sha}）" >&2
  exit 1
fi
age_h=$(( ($(date +%s) - $(git -C "$R" log -1 --format=%ct HEAD 2>/dev/null || echo 0)) / 3600 ))
echo "sync-freshness: 正本 HEAD ${head_sha} 未進 monorepo（最近 sync 到 ${synced}，commit 齡 ${age_h}h）" >&2
[ "$age_h" -gt "$MAX_AGE_H" ] && exit 1
exit 0
