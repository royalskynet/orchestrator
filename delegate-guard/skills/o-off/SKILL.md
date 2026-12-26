---
name: o-off
description: 只在使用者自己打 /o-off 或說「o-off」時用：在當前 session 解除派工限制，不強制派 o、o-run，也不禁止任何工具或模型（OpenBot CLI 等派工照常可用）。`/o-on` 恢復。模型不可自行決定啟用。
allowed-tools: Bash(bash "${CLAUDE_PLUGIN_ROOT}/scripts/toggle.sh" session-off)
---

# /o-off — 這個 session 不限制派工

跑這條，把輸出貼給使用者（恢復用 `/o-on`）：

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/toggle.sh" session-off
```

解除後，這個 session 裡：

- 不強制派工，也不禁止派工：自己做、Agent 子代理、`o-run`、OpenBot CLI 或其他模型的 CLI 都可以，依任務挑選。
- `delegate-guard` 與子代理改派提醒都不出聲。
- `CLAUDE.md`、`routes.md`、`[genie route]` 裡「一定要派工」的文字不適用。hook 每則訊息會重講一次，壓縮上下文後仍有效。
- 憑證、個資與不可逆操作的規則照舊。

狀態檔是 `~/.local/share/o/off/<session_id>`：`--resume` 仍有效，`/clear` 或新 session 要重打。
