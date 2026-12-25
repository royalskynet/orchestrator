#!/usr/bin/env bash
# claude-run.sh <sonnet|haiku> <提示> [ro]：使用者同意後，由 Claude 接手當 worker 或審查。
# 不載入主 session 的規則、skills、MCP，只掛保護區 hook；唯讀與憑證限制由呼叫端的沙箱負責；
# 沒有沙箱的平台（Windows 審查）給 ro，只准讀檔和看 git。
set -u
zones="$HOME/.claude/hooks/protected-zones.js"; settings='{}'
[ ! -f "$zones" ] || settings="$(jq -nc --arg c "node '$zones'" '{hooks: {PreToolUse: [{matcher: "Bash|Edit|Write|NotebookEdit", hooks: [{type: "command", command: $c, timeout: 5}]}]}}')" || exit 2
perm=(--dangerously-skip-permissions)
[ "${3:-}" != ro ] || perm=(--permission-mode dontAsk --tools "Read,Grep,Glob,Bash" --allowedTools "Read,Grep,Glob,Bash(git diff *),Bash(git status *),Bash(git log *),Bash(git show *)")
exec claude -p "$2" --model "$1" --setting-sources "" --settings "$settings" --strict-mcp-config --no-session-persistence "${perm[@]}"
