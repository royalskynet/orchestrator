#!/bin/bash
# delegate-guard 開關：on（刪狀態檔）／off（建狀態檔）／status（只讀）。
# 狀態檔存在＝off，不存在＝on。hook 每次呼叫重讀，切換立刻生效。
set -u
FILE="${DEGUARD_OFF_FILE:-$HOME/.claude/delegate-guard.off}"
sid="${CLAUDE_CODE_SESSION_ID:-}"; SOFF="$HOME/.local/share/o/off/$sid"
case "${1:-status}" in
  session-off|session-on) [ -n "$sid" ] || { echo "讀不到 CLAUDE_CODE_SESSION_ID，沒有變更" >&2; exit 1; } ;;
esac
case "${1:-status}" in
  session-off) mkdir -p "${SOFF%/*}" && touch "$SOFF" || exit 1; echo "o-off：這個 session 已解除派工限制，不強制也不禁止派工，用哪個工具都可以。其他 session 不受影響"; exit 0 ;;
  session-on)  rm -f "$SOFF" || exit 1; echo "o-on：這個 session 恢復原本的派工規則"; exit 0 ;;
  on)   rm -f "$FILE"; echo "delegate-guard: on（狀態檔 $FILE 已移除，下一次工具呼叫即生效）" ;;
  off)  touch "$FILE"; echo "delegate-guard: off（已建 ${FILE}；再打 o delegate on 恢復）" ;;
  *)    if [ -e "$FILE" ]; then echo "delegate-guard: off"; else echo "delegate-guard: on"; fi ;;
esac
echo "log: ~/.claude/logs/delegate-guard.log"
