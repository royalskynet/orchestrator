---
name: o-off
description: 只在使用者自己打 /o-off 或說「o-off」時用：在當前 session 完全關閉 o、o-run、delegate-guard 等派工到非 Claude 的機制，改由 Claude 自己做或派 Sonnet、Haiku。`/o-off undo` 恢復。模型不可自行決定啟用。
argument-hint: "[undo]"
allowed-tools: Bash(bash "${CLAUDE_PLUGIN_ROOT}/scripts/toggle.sh" session-off), Bash(bash "${CLAUDE_PLUGIN_ROOT}/scripts/toggle.sh" session-on)
---

# /o-off — 這個 session 不派工

參數是 `undo` 就跑第二條，否則跑第一條，把輸出貼給使用者：

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/toggle.sh" session-off
bash "${CLAUDE_PLUGIN_ROOT}/scripts/toggle.sh" session-on
```

關閉後，這個 session 裡：

- `o-run` 直接拒絕執行（rc=2）；已經在跑的工單不會被停掉。
- `delegate-guard` 與子代理改派提醒都不出聲。
- `CLAUDE.md`、`routes.md`、`[genie route]` 裡要求派工的文字不適用。hook 每則訊息會重講一次，壓縮上下文後仍有效。
- 實作由主 session 直接做，或用 Agent 工具派 `model: sonnet`（小活用 `haiku`）。

狀態檔是 `~/.local/share/o/off/<session_id>`：`--resume` 仍有效，`/clear` 或新 session 要重打。
