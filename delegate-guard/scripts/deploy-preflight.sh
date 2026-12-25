#!/usr/bin/env bash
# 部署前唯讀檢查：來源 delegate-guard 與實際載入目錄是否一致，並探針載入副本的 PreToolUse 行為。
# 用法：deploy-preflight.sh <載入目錄>。只寫 mktemp 暫存目錄；不寫來源、載入目錄或 ~/.claude。
set -u

usage() {
  echo "用法：deploy-preflight.sh <載入目錄>" >&2
}

if [ $# -lt 1 ] || [ ! -d "${1:-}" ]; then
  usage
  exit 2
fi

SCRIPT_PATH="$(readlink -f "$0" 2>/dev/null)"
if [ -z "$SCRIPT_PATH" ]; then
  echo "無法解析腳本路徑" >&2
  exit 2
fi
SOURCE_DIR="$(cd "$(dirname "$SCRIPT_PATH")/.." && pwd -P)" || exit 2
LOADED_DIR="$(readlink -f "$1" 2>/dev/null)"
if [ -z "$LOADED_DIR" ]; then
  usage
  exit 2
fi

TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/deguard-preflight.XXXXXX")" || exit 1
trap 'rm -rf "$TMPROOT"' EXIT

diff_found=0
probe_failed=0

compare_file() {
  rel="$1"
  src="$SOURCE_DIR/$rel"
  dst="$LOADED_DIR/$rel"
  if [ ! -f "$dst" ]; then
    echo "DIFF $rel"
    diff_found=1
    return
  fi
  src_sum="$(cksum < "$src" 2>/dev/null)"
  dst_sum="$(cksum < "$dst" 2>/dev/null)"
  if [ -z "$src_sum" ] || [ "$src_sum" != "$dst_sum" ]; then
    echo "DIFF $rel"
    diff_found=1
  fi
}

# 差集正本：glob 展開來源目前的檔案，不寫死清單；hooks/test/ 不在 hooks/*.mjs 內。
for f in "$SOURCE_DIR"/hooks/*.mjs; do
  [ -e "$f" ] || continue
  compare_file "hooks/${f##*/}"
done
compare_file "hooks/hooks.json"
compare_file ".claude-plugin/plugin.json"
for f in "$SOURCE_DIR"/scripts/*; do
  [ -e "$f" ] || continue
  compare_file "scripts/${f##*/}"
done

# 反向只抓載入副本多出来的 root hook；子目錄（例如 test）不屬於部署差集。
for f in "$LOADED_DIR"/hooks/*.mjs; do
  [ -e "$f" ] || continue
  base="${f##*/}"
  if [ ! -f "$SOURCE_DIR/hooks/$base" ]; then
    echo "EXTRA hooks/$base"
    diff_found=1
  fi
done

# 行為探針：所有狀態、log、off 與 policy 都放在暫存目錄；cwd 固定為不存在的 /work/repo。
probe() {
  name="$1"
  sid="$2"
  tool="$3"
  input_json="$4"
  order_default="$5"
  off_state="$6"
  expect="$7"

  pd="$(mktemp -d "$TMPROOT/probe.XXXXXX")" || {
    echo "not ok - $name（無法建立暫存目錄）"
    probe_failed=1
    return
  }
  printf 'order.default=%s\nagent.cc=on\n' "$order_default" > "$pd/policy.conf"
  if [ "$off_state" = "yes" ]; then
    : > "$pd/delegate-guard.off"
  fi

  payload="$(printf '{"session_id":"%s","tool_name":"%s","tool_input":%s,"cwd":"/work/repo"}' "$sid" "$tool" "$input_json")"
  out="$(printf '%s\n' "$payload" | env \
    DEGUARD_STATE="$pd/state" \
    DEGUARD_LOG="$pd/log/delegate-guard.log" \
    DEGUARD_OFF_FILE="$pd/delegate-guard.off" \
    DEGUARD_POLICY="$pd/policy.conf" \
    node "$LOADED_DIR/hooks/delegate-guard.mjs" 2>/dev/null)"

  # hook 只提醒、不擋（owner 2026-12-25）：回 deny 一律算失敗
  case "$out" in
    *'"deny"'*) got=deny ;;
    *'"additionalContext"'*) got=remind ;;
    '') got=silent ;;
    *) got=unknown ;;
  esac
  if [ "$got" = "$expect" ]; then
    echo "ok - $name"
  else
    echo "not ok - ${name}（預期 ${expect}，實際 ${got}）"
    probe_failed=1
  fi
}

probe "devin 模式提醒非規劃寫檔" "preflight-write-src" "Write" '{"file_path":"/work/repo/src/a.js"}' "devin" "no" "remind"
probe "task/SPEC.md 是規劃路徑" "preflight-write-spec" "Write" '{"file_path":"/work/repo/task/SPEC.md"}' "devin" "no" "silent"
probe "唯讀 Bash 不提醒" "preflight-bash-ls" "Bash" '{"command":"ls -la"}' "devin" "no" "silent"
probe "off 檔真的關閉 hook" "preflight-off-write" "Write" '{"file_path":"/work/repo/src/a.js"}' "devin" "yes" "silent"
probe "order.default=od 不啟用 devin 模式" "preflight-od-write" "Write" '{"file_path":"/work/repo/src/a.js"}' "od" "no" "silent"

version="$(node -e 'try{process.stdout.write(String(JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")).version||""))}catch(e){process.exit(1)}' "$LOADED_DIR/.claude-plugin/plugin.json" 2>/dev/null)"
[ -n "$version" ] || version="unknown"

if [ "$diff_found" = 0 ] && [ "$probe_failed" = 0 ]; then
  echo "PREFLIGHT PASS $LOADED_DIR version=$version"
  exit 0
fi
echo "PREFLIGHT FAIL"
exit 1
