---
name: o-on
description: 只在使用者自己打 /o-on 或說「o-on」時用：取消 /o-off，讓當前 session 恢復原本的派工規則。模型不可自行決定啟用。
allowed-tools: Bash(bash "${CLAUDE_PLUGIN_ROOT}/scripts/toggle.sh" session-on)
---

# /o-on — 恢復這個 session 的派工規則

跑這條，把輸出貼給使用者：

```bash
bash "${CLAUDE_PLUGIN_ROOT}/scripts/toggle.sh" session-on
```

只影響當前 session。要再解除限制，用 `/o-off`。
