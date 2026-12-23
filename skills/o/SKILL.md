---
name: o
triggers: [user]
description: Orchestrator 派工入口：主 session 規劃與裁決，worker 實作；說「派o」「派 o」「派工」「派devin」「派od」時用。
---

# o：唯一派工入口

## 分工
主 session 是 planner，只做四件事：讀懂需求、寫 `SPEC.md`、寫 `verify.sh`、看結果裁決。實作一律交給 worker。

## 用法
```bash
/Users/you/dev/orchestrator/bin/o-run <repo> <工單目錄> [devin|od]
```

- 工單目錄固定放在 `~/.local/share/o/tickets/<名稱>/`。
- 目錄內只有 `SPEC.md` 與 `verify.sh`。
- `<名稱>` 會變成分支名，不可重複。
- 用 Claude Code 的背景執行跑，結束會自動通知；worker 連續 10 分鐘沒有新進展會提早停止，總上限仍是 20 分鐘。
- 要並行就同時開多個背景指令；每張工單有自己的 worktree。

## 執行人
- `devin`：預設，使用 swe-2-1-high；SWE 免費額度用完時自動由 Devin 的 DeepSeek 接手，會用 Devin 方案額度。
- `od`：第一次用 Zen 免費 DeepSeek flash，第二次用 Go 訂閱 DeepSeek flash。

## 結束碼
| 結束碼 | 意義 |
|---|---|
| 0 | 已合併 |
| 1 | 兩次都沒過，或合併前驗收沒過；worktree 保留 |
| 2 | 用法或環境錯 |
| 4 | 動工前驗收就過，代表 `verify.sh` 沒有鑑別力 |
| 5 | 審查退件 |

## 審查
審查只有一次。退件後，planner 先對照程式核實；把成立的項目寫成 `verify.sh` 的檢查，再用同一條指令重跑。第二輪只跑機械驗收，不再叫模型。

## 停損
同一張工單最多重跑兩次。還不過就停下來回報；不另開工單繞過，也不加長時限。

## 寫工單
- 一張工單只做一件事，worker 20 分鐘內做得完；做不完就先拆。
- `verify.sh` 要先在現版跑過，確認失敗在對的地方。
- `verify.sh` 的範圍檢查要比分岔點（`git diff --name-only "$(git merge-base main HEAD)"`），不可直接比 `main`；並行的單先合併時，直接比會誤判。

## 安全
- opencode 免費層只准經 `opencode` CLI 呼叫，禁止直接打 API。
- 開按量計費的 API 前先問使用者。
- 含憑證、個資或公司機密的內容不派。
- 工單涉及 `~/.claude`、`.git/config`、launchd 時，由主 session 自己做。
