# Orchestrator

Orchestrator 讓主 session 只做規劃與裁決，把實作交給 worker。worker 在獨立 git worktree 修改；機械驗收通過後做一次模型審查，未被退件才合併回預設分支。成果不由模型自述判定。

這個 repo 是私有正本的脫敏鏡像，每週自動同步覆蓋。直接 push 到這裡的修補會在下次同步被倒回（issue #14）；請開 issue 或 PR，由維護者移植進正本。

## Quick install／快速安裝

```bash
git clone https://github.com/royalskynet/orchestrator && cd orchestrator && ./install.sh
```

需求：

- git、bash、[worktrunk](https://github.com/max-sixty/worktrunk)（指令 `wt`）。
- `timeout`；macOS 由 coreutils 提供，例如 `brew install coreutils`。
- `devin` CLI 或 `opencode` CLI。`devin` 執行人使用 `sandbox-exec`，只能在 macOS 跑。

`install.sh` 只做使用者層級安裝：把 `o`、`o-run`、`zen-gate`、`wo-verify` 連到 `~/.local/bin`，並把 `skills/o` 連到各 agent client 的 skill 目錄。

## English

Orchestrator keeps the main session as planner and sends implementation to a worker.
The worker edits in a separate git worktree; changes merge after machine verification unless one model review rejects them.
This repository is a sanitized mirror of a private source. Weekly sync overwrites it, so open an issue or PR for patches.
Install with `git clone https://github.com/royalskynet/orchestrator && cd orchestrator && ./install.sh`.
Requires git, bash, worktrunk (`wt`), `timeout` (coreutils on macOS), and either the `devin` or `opencode` CLI.
The `devin` executor uses `sandbox-exec` and is macOS-only.
Run `o-run <repo> <ticket-dir> [devin|od]`; the ticket directory contains `SPEC.md` and `verify.sh`.
A fresh worktree is verified before work starts; a verification that already passes exits 4.
The worker gets at most two 20-minute attempts. Passing work is reviewed once, then merged with verification as a pre-merge check.
Exit codes: 0 merged, 1 failed, 2 usage/environment error, 4 pre-work verification already passed, 5 review rejected.
The `devin` sandbox denies access to `$HOME/.claude/projects`, `$HOME/.creds`, and `$HOME/.ssh`; `zen-gate` is a shared Zen free-tier cooldown controller.
`o delegate on|off|status` toggles delegate-guard. `oc-probe`, `wo-verify`, and `deep-lint` are auxiliary tools.

## 用法

```bash
o-run <repo> <工單目錄> [devin|od]
```

- `<repo>` 必須是 git repo，`<工單目錄>` 必須已存在。
- 工單目錄固定有兩個檔：
  - `SPEC.md`：給 worker 的任務說明。
  - `verify.sh`：可重跑、失敗會非零退出的機械驗收。
- 第三參數省略時使用 `devin`；`od` 使用 opencode 執行人。
- 工單目錄名稱會成為分支名 `o-<名稱>`；每張工單使用自己的 worktree，日誌寫在 `<工單目錄>/o-run.log`。

結束碼：

| 結束碼 | 意義 |
|---|---|
| 0 | 已合併 |
| 1 | 兩次實作都沒過，或合併前驗收沒過；worktree 保留 |
| 2 | 用法或環境錯 |
| 4 | 動工前驗收就通過，代表 `verify.sh` 沒有鑑別力 |
| 5 | 模型審查退件 |

## 流程

1. 新建 worktree 後，先把 `verify.sh` 複製到暫存目錄並執行；還沒動工就通過時以 4 結束。
2. 把執行人規則與 `SPEC.md` 交給 worker。最多實作兩次，每次最多 20 分鐘。
3. 每次實作後，都在 worktree 裡執行那份暫存複本；驗收最多跑 10 分鐘。第一次失敗時，第二輪會附上最後 60 行驗收輸出。
4. 驗收第一次通過後，先把 worktree 內的改動整理成一筆本機 commit，再叫審查模型看規格與 diff。審查只跑一次；退件以 5 結束。
5. 預設審查器使用 `opencode`。審查沒有產生有效裁決時只印警告，不當成退件，流程仍繼續。
6. 合併前再用同一份驗收複本當 pre-merge 檢查；通過才合併進 repo 的預設分支。

worker 連續 10 分鐘沒有新進展會提早停止；每次 worker 呼叫的總上限仍是 20 分鐘。

## 安全

- 驗收腳本在派工前複製到工單外的暫存目錄，之後一律執行複本；worker 修改工單裡的原檔，不會改到用來判定的版本。
- `devin` worker 在 macOS `sandbox-exec` 下執行，profile 拒絕讀寫 `$HOME/.claude/projects`、`$HOME/.creds`、`$HOME/.ssh`。
- `od` worker 透過 opencode sandbox plugin 執行。無論用哪種執行人，都不要派含憑證、個資或公司機密的任務。
- `zen-gate` 是本機共用的 Zen 免費層封鎖閘：上游因濫用判定回 403 時記下冷卻時間，供各消費端在同一出口 IP 下停止再送請求；冷卻後只放半開探測，成功才清除連敗計數。

## 其他元件

- `o delegate on|off|status`：開關 delegate-guard；它用 hook 偵測長時間、大量、低難度的機械操作，提示或要求改派 worker。
- `oc-probe`：選配元件，偵測 opencode 模型清單變化；每日同步 Go `/models`、觀察 X 推文，寫入 state 並執行選配 hook。
- `wo-verify`：從任務檔的「驗收／Verify」章節抽出 shell 區塊執行；支援 pin 比對，驗收被改動時判篡改。
- `deep-lint`：派工前檢查任務檔契約，包含可跑驗收、fence 外「預期：」行、篇幅與常見假綠寫法。
