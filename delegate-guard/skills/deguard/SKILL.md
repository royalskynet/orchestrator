---
name: deguard
description: delegate-guard 開關。使用者打 /deguard on|off|status 時用；on＝主 session 做量大低難度的機械活時先建議派 o，訊號強就直接改派 o-worker，off＝暫時關掉。
disable-model-invocation: true
---

# /deguard — delegate-guard 開關

狀態檔：`~/.claude/delegate-guard.off`。**存在＝off，不存在＝on**（hook 每次呼叫自己讀，切換立刻生效，不用重開 session）。

跑 `bash "${CLAUDE_PLUGIN_ROOT}/scripts/toggle.sh" <參數>`（等同 `o delegate <參數>`），把它的輸出一字不改貼給使用者。

- `on` → 刪狀態檔，回報「delegate-guard 已開」
- `off` → 建狀態檔，回報「delegate-guard 已關（這個 session 之後不再建議派或改派）」
- `status`（或沒參數）→ 只回報 on／off，不改

判準：本段工具呼叫 10 次（上下文 >100k 時 6 次）或任務打分命中 → 建議派；18 次（11 次）、同工具改 ≥10 檔、依賴升級／全套測試 → 直接改派（擋到派出為止，每段最多 3 次）。派給 o 的工單沒有 `## 驗收` 區塊會被擋；o 完工後照 hook 給的 `verify.mjs` 指令重驗。log 在 `~/.claude/logs/delegate-guard.log`。

## devin 模式（2026-12-03）

`~/.config/ds-claude/policy.conf` 的 `order.default=devin` 且 `agent.cc` 不是 off 時，主 session 只規劃與裁決：對規劃路徑以外的 Edit／Write，以及 Bash 寫檔（重導向、`sed -i`、`tee`、python／node 寫檔）一律 deny，訊息指向 `ds-dispatch.sh`。程式 `hooks/devin-mode.mjs`，測試 `node hooks/test/devin-mode.test.mjs`。`/deguard off` 同樣關掉它。

搬動／刪改類指令（cp／mv／rm／touch／ln／install／chmod…，清單同 `hooks/lib.mjs` 的 `MECH_SEG`）寫到非規劃路徑也會 deny。其餘看不出是不是寫檔的未知 Bash 先放行，只記一行 `shadow	devin-unknown`；統計指令：`grep -h 'shadow.devin-unknown' ~/.claude/logs/delegate-guard.log | cut -f4 | sort | uniq -c | sort -rn | head -30`。

- 放行：Haiku 子代理、規劃路徑（`task/`、`/tmp`、`~/.dcq`、`~/.config`、`~/.local`、`~/.claude`；`task/` 必須在 cwd 或某個 git repo 根底下）、o 禁區、`# deguard:self <理由>`、沒有寫檔動作的 Bash。非 Haiku 子代理寫非規劃路徑時，預設不擋、只記 `shadow	devin-subagent`；要改成 deny 跑 `bash /Users/you/dev/ds-claude/skills/ds-claude/scripts/ds-policy.sh set guard.subagent enforce`。看 shadow：`grep -h 'shadow.devin-subagent' ~/.claude/logs/delegate-guard.log | cut -f4-5 | sort | uniq -c`。模型先讀 `<transcript 目錄>/<session_id>/subagents/agent-<agent_id>.meta.json`（非公開格式，可能改版），讀不到退回 `~/.claude/agents/<agent_type>.md` frontmatter 的 `model:`，再查不到就當非 Haiku。
- 防鎖死：同一 session 每擋 3 次放行 1 次，放行後重新計數；子代理用 `sub-<agent_id>` 各自計數。只有真的在指令位置執行 `ds-dispatch.sh`／`dcq add|contract|ask` 且沒有寫檔才歸零。
- 不是安全邊界：Bash 用正規表示式判斷，shell 語法無法完整解析（變數展開、`eval`、`$(…)`、腳本內部寫檔看不到）。它擋的是主 session 順手自己改程式的慣性，不防刻意繞過。第三方審查連三輪各挑出一種寫法，每輪都修，仍不保證窮盡。
- 在 `mktemp` 目錄做實驗也會被擋，加 `# deguard:self 暫存實驗` 放行。
