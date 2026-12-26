# Orchestrator

[English](#english)｜[繁體中文](#繁體中文)

## Quick install／快速安裝

```bash
git clone https://github.com/royalskynet/orchestrator && cd orchestrator && ./install.sh
```

## English

Orchestrator keeps the main session as planner and sends implementation to a worker. The worker edits in a separate git worktree. Changes merge into the default branch only after machine verification passes, and only if the single model review does not reject them. The worker's own claim of success is never trusted.

This repository is a sanitized mirror of a private source. A weekly sync overwrites it, so a direct push here gets reverted (issue #14). Open an issue or PR and the maintainer will port it.

### Requirements

- git, bash, Python 3, `jq`, and [worktrunk](https://github.com/max-sixty/worktrunk) (`wt`).
- `timeout`; on macOS it comes from coreutils (`brew install coreutils`).
- The `devin` CLI. It is the only executor.
- A sandbox: `sandbox-exec` on macOS (built in), bubblewrap on Linux, WSL2 with bubblewrap for the worker on Windows.

`install.sh` is user-level only. It links `o`, `o-run`, `zen-gate` and `wo-verify` into `~/.local/bin`, and `skills/o` into each agent client's skill directory.

### Usage

```bash
o-run <repo> <ticket-dir> [devin]
```

- The ticket directory holds `SPEC.md` (the task) and `verify.sh` (a repeatable check that exits non-zero on failure).
- Its name becomes the branch `o-<name>`. Each ticket gets its own worktree and logs to `<ticket-dir>/o-run.log`.
- Devin runs `swe-2-1-high`, then `deepseek-v4-flash-high` when the first is out of quota. When both are out, the run stops with exit code 6 and asks whether Claude should take over. Claude is the default answer: rerun with `O_MODELS=sonnet` (or `haiku`). That choice is remembered for the current Claude Code session, so later tickets in it switch to Claude without asking again. `O_MODELS=gpt-6-luna-high` (GPT through Devin) is only for when you explicitly decline Claude.
- On Windows the Claude worker also runs inside WSL2 and needs Claude Code installed there (`curl -fsSL https://claude.ai/install.sh | bash`). It uses the Windows login with the refresh token removed. This path has not been run on a real Windows machine yet.
- Do not append `; echo` or `| tail` to the command. That hides the real exit code.

| Exit code | Meaning |
|---|---|
| 0 | Merged, or there was nothing to change |
| 1 | Not merged: attempts used up, no change between attempts, or the merge failed. The worktree is kept |
| 2 | Usage or environment error, or `verify.sh` itself is broken |
| 4 | Verification already passed before work started, so `verify.sh` proves nothing |
| 5 | Review rejected, and at least one finding could not be reproduced by machine |
| 6 | Both models are out of quota; you choose who takes over. The worktree is kept |
| 143 | Interrupted; run the same command again to continue |

The last output line always gives the exit code and the reason. Every result is appended to `~/.local/share/o/runs.tsv`.

### How it works

1. `verify.sh` is copied out of the ticket and run in a fresh worktree. If it passes already, or the script itself is broken, no worker is sent.
2. The worker gets the executor rules, `SPEC.md`, the verification script and its current output. It runs with a dedicated config that does not import the main session's rules, skills or hooks.
3. Up to four attempts of at most 20 minutes each. On macOS and Linux later attempts continue the same session. It stops early after 10 minutes without progress, or when an attempt that was not cut off by the time limit produces exactly the same verification output as the one before.
4. Work that passes is committed locally and reviewed once by a model.
5. A rejection must include a command that proves each finding. When all of them reproduce in a sandbox where the repository is read-only, they are added to the verification and the worker is sent back to fix them, within the same four attempts. Otherwise the run stops with exit code 5.
6. Verification runs again as a pre-merge check, then the branch is merged.
7. If a kept worktree already passes on a rerun, it goes straight to the finish without another worker.

A separate monitor process outlives the session that started the run. It leaves a message when a run ends, vanishes, or stays silent for 30 minutes. With the delegate-guard plugin, a failed or stuck run also wakes an idle Claude Code session that is still open. Phone push works only if you provide your own `~/.local/bin/hpush` command.

### Limits

- If the review times out or gives no valid verdict, the run prints a warning and still merges. `runs.tsv` records that there was no verdict.
- On Windows the review has no sandbox, so rejections are not fixed automatically.
- Fault-injection tests use a fake worker. They show that runs end correctly, not how often real tickets succeed.

### Safety

- The verdict uses the copied `verify.sh`; editing the original or the worker's copy does not affect it.
- On macOS and Linux the worker and reviewer cannot access `$HOME/.claude/projects`, `$HOME/.creds` or `$HOME/.ssh`. On Linux, `O_SANDBOX_DENY` adds more paths for the worker (colon-separated). On Windows the worker runs inside WSL2 and sees nothing of the home directory except its own Devin or Claude login.
- Do not send tickets that contain credentials, personal data or company secrets.

### Lifting and restoring the dispatch rules (`/o-off`, `/o-on`)

These two commands come with the delegate-guard plugin and are for Claude Code. They apply to the current session only.

| Command | Effect |
|---|---|
| `/o-off` | Lifts the dispatch rules. Dispatching is neither required nor forbidden. |
| `/o-on` | Restores the normal rules. |

After `/o-off`:

- Claude may do the work itself, use subagents, run `o-run`, or dispatch through any other agent CLI, such as OpenBot. `/o-off` does not block any tool or model.
- delegate-guard stops suggesting dispatch. Instructions such as "always dispatch through `o`" no longer apply.
- Every prompt carries a short note saying so, so it still holds after the context is compacted.
- Rules about credentials, personal data and irreversible actions still apply.

The setting survives `--resume`. `/clear` or a new session starts with the normal rules. Only the user turns it on or off; the model must not decide to. To silence delegate-guard in every session, use `o delegate off`.

### Other components

- `o delegate on|off|status` toggles delegate-guard, a set of hooks that suggest handing work to a worker. It only reminds; it does not block.
- `zen-gate` is a shared cooldown gate for the Zen free tier. After an abuse-related 403 it stops requests from this machine, then lets a single probe through once the cooldown ends.
- `oc-probe` (optional) watches for changes in the opencode model list.
- `wo-verify` runs the shell blocks in a task file's verification section and detects tampering with pinned checks.
- `deep-lint` checks a task file before dispatch, including common checks that can never fail.

## 繁體中文

Orchestrator 讓主 session 只做規劃與裁決，把實作交給 worker。worker 在獨立的 git worktree 修改。機械驗收通過，而且唯一一次模型審查沒有退件，才合併回預設分支。worker 自己說做完了不算數。

這個 repo 是私有正本的脫敏鏡像，每週自動同步覆蓋。直接 push 到這裡的修補會被倒回（issue #14）。請開 issue 或 PR，由維護者移植進正本。

### 需求

- git、bash、Python 3、`jq`、[worktrunk](https://github.com/max-sixty/worktrunk)（指令 `wt`）。
- `timeout`；macOS 由 coreutils 提供（`brew install coreutils`）。
- `devin` CLI，這是唯一的執行人。
- 沙箱：macOS 用內建的 `sandbox-exec`，Linux 用 bubblewrap，Windows 的 worker 在 WSL2 內用 bubblewrap。

`install.sh` 只做使用者層級安裝：把 `o`、`o-run`、`zen-gate`、`wo-verify` 連到 `~/.local/bin`，並把 `skills/o` 連到各 agent client 的 skill 目錄。

### 用法

```bash
o-run <repo> <工單目錄> [devin]
```

- 工單目錄放兩個檔：`SPEC.md`（任務說明）和 `verify.sh`（可重跑、失敗會非零退出的驗收）。
- 目錄名稱會成為分支 `o-<名稱>`。每張工單有自己的 worktree，日誌寫在 `<工單目錄>/o-run.log`。
- 先用 Devin 的 `swe-2-1-high`，沒額度就換 `deepseek-v4-flash-high`。兩個都沒額度就停在結束碼 6，問你要不要由 Claude 接手。預設答案就是 Claude：用 `O_MODELS=sonnet`（或 `haiku`）重跑。這個選擇在當次 Claude Code session 內有效，之後的工單會直接換到 Claude，不再問。只有你明說不要 Claude，才用 `O_MODELS=gpt-6-luna-high`（經 Devin 的 GPT）。
- Windows 的 Claude worker 同樣在 WSL2 內跑，WSL 裡要先裝 Claude Code（`curl -fsSL https://claude.ai/install.sh | bash`）。它用 Windows 端的登入，但拿掉 refresh token。這條路還沒在真的 Windows 機器上跑過。
- 指令後面不要接 `; echo` 或 `| tail`，會蓋掉真正的結束碼。

| 結束碼 | 意義 |
|---|---|
| 0 | 已合併，或工單沒有差異 |
| 1 | 沒合併：次數用完、結果沒變，或合併失敗。worktree 保留 |
| 2 | 用法或環境錯，或 `verify.sh` 本身寫壞 |
| 4 | 動工前驗收就通過，代表 `verify.sh` 沒有鑑別力 |
| 5 | 審查退件，而且至少有一項無法由機器重現 |
| 6 | 兩個模型都沒額度，由你決定誰接手。worktree 保留 |
| 143 | 被中斷；用同一條指令重跑就會接著做 |

輸出最後一行一定有結束碼與原因。每次結果都記在 `~/.local/share/o/runs.tsv`。

### 流程

1. 先把 `verify.sh` 複製到工單外，在新的 worktree 跑一次。已經會過，或腳本本身寫壞，就不派 worker。
2. worker 拿到執行人規則、`SPEC.md`、驗收腳本和目前的驗收結果。它用專用設定，不會匯入主 session 的規則、skills 和 hooks。
3. 最多做四次，每次最多 20 分鐘。macOS 和 Linux 上，後面幾次會接續同一個會話。連續 10 分鐘沒進展就提早停；驗收輸出和上一次一字不差也會停，但被時限切斷的那次不算。
4. 通過驗收的成果先在本機 commit，再由模型審查一次。
5. 退件的每一項都要附一條能證明缺陷的指令。全部在 repo 唯讀的沙箱裡重現後，就併進驗收，派回 worker 修，次數算在同樣的四次裡。有任何一項不能重現，就以 5 結束。
6. 合併前再跑一次驗收，通過才合併。
7. 重跑時，保留的 worktree 若已通過驗收，就直接收尾，不再派 worker。

監控是獨立行程，派工的 session 關掉後仍會繼續。工單結束、消失，或 30 分鐘沒有輸出，它都會留話。裝了 delegate-guard 外掛時，失敗或卡住還會叫醒仍開著但閒置的 Claude Code session。手機推播要自己提供 `~/.local/bin/hpush` 指令才會啟用。

### 限制

- 審查逾時或沒有有效裁決時，只印警告，仍然合併。`runs.tsv` 會寫明沒有裁決。
- Windows 的審查沒有沙箱，所以退件不會自動修。
- 故障注入測試用的是假 worker，只能證明流程會正確收尾，不代表真工單的成功率。

### 安全

- 判定用的是複製出去的 `verify.sh`；改原檔或 worker 手上的副本都不影響結果。
- 在 macOS 和 Linux 上，worker 和審查者都不能存取 `$HOME/.claude/projects`、`$HOME/.creds`、`$HOME/.ssh`。Linux 可用 `O_SANDBOX_DENY` 為 worker 加更多路徑（冒號分隔）。Windows 的 worker 在 WSL2 內跑，家目錄只看得到它自己的 Devin 或 Claude 登入檔。
- 不要派含憑證、個資或公司機密的工單。

### 解除與恢復派工規則（`/o-off`、`/o-on`）

這兩個指令由 delegate-guard 外掛提供，用在 Claude Code，只影響當前 session。

| 指令 | 作用 |
|---|---|
| `/o-off` | 解除派工限制：不強制派工，也不禁止派工。 |
| `/o-on` | 恢復原本的派工規則。 |

打了 `/o-off` 之後：

- Claude 可以自己做、派子代理、跑 `o-run`，或用 OpenBot 等其他代理 CLI 派工。`/o-off` 不擋任何工具或模型。
- delegate-guard 不再建議派工，「一定要派 `o`」這類指示不適用。
- 每則訊息會附一行說明，壓縮上下文後仍有效。
- 憑證、個資與不可逆操作的規則照舊。

`--resume` 後仍有效；`/clear` 或新 session 會回到原本規則。只有使用者能切換，模型不可自行決定。要讓所有 session 的 delegate-guard 都安靜，用 `o delegate off`。

### 其他元件

- `o delegate on|off|status`：開關 delegate-guard。它用 hook 建議把工作交給 worker，只提醒，不擋。
- `zen-gate`：本機共用的 Zen 免費層冷卻閘。因濫用判定收到 403 後，這台機器會停止送請求；冷卻結束後先放一個探測。
- `oc-probe`（選配）：偵測 opencode 模型清單的變化。
- `wo-verify`：執行任務檔驗收章節裡的 shell 區塊，並偵測釘選的驗收有沒有被改。
- `deep-lint`：派工前檢查任務檔，包含永遠不會失敗的假驗收。
