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
o-run <repo> <工單目錄> [devin]
```

- 工單目錄固定放在 `~/.local/share/o/tickets/<名稱>/`。
- 目錄內只有 `SPEC.md` 與 `verify.sh`。
- `<名稱>` 會變成分支名，不可重複。
- 用 Claude Code 的背景執行跑，指令只寫 `o-run …`，後面不接 `; echo`、`| tail`：接了就會把失敗顯示成 `exit code 0`。
- `o-run` 會自己放出監控 `o-tend.py`：結束、被強制殺掉、30 分鐘沒輸出，都會留話給派工的 session，下一則訊息就看得到真正的 rc；失敗、消失、卡住另外推播到手機，並主動叫醒閒置的 session（delegate-guard 的 `asyncRewake` hook）。被叫醒就讀 log 找原因並處理。派工指令後面不要接 `; echo` 或 `| tail`，會蓋掉真正的 rc。重開機後，要到下一次派工才會補報。
- 看到完成通知，先認 `o-run：結束 rc=` 那一行，再說成功或失敗。派工後還沒收尾的工單在 `~/.local/share/o/active/`。
- worker 連續 10 分鐘沒有新進展會提早停止，每次上限 20 分鐘。
- 沒過驗收會在同一個會話接續，worker 最多四次；驗收結果和上次一字不差就提早停。
- worker 拿得到 `verify.sh` 的副本和動工前的結果；它用專用設定，不吃主 session 的 `CLAUDE.md`、skills、hooks，所以必要規則要寫進 `SPEC.md`。
- 要並行就同時開多個背景指令；每張工單有自己的 worktree。

## Windows
流程、驗收、合併在 Git Bash 跑。worker 在 WSL2 的 bubblewrap 沙箱內跑，看不到家目錄也叫不動 Windows 程式。只能在 Windows 執行的測試要寫進 `verify.sh`，並在 `SPEC.md` 說明 worker 自己跑不了。

## 執行人
派工、驗收、審查都不碰 Codex 和 opencode。`o-run` 只會自動用 Devin 的這兩個模型，前一個沒額度才換下一個：
1. `swe-2-1-high`（SWE 2.1，免費額度）
2. `deepseek-v4-flash-high`（用 Devin 方案額度）

兩個都沒額度就停在 rc=6，成果保留。這時先問使用者「要不要改由 Claude 接手」：
- 同意，或問不到人得自己決定：`O_MODELS=sonnet` 重跑同一條指令，小活用 `O_MODELS=haiku`。
- 使用者明說不要 Claude：才用 `O_MODELS=gpt-6-luna-high` 重跑。不要自己選 Luna。

同意的範圍是當次 session：用 Claude 跑過一次就記住，同一個 session 之後的工單 Devin 沒額度會直接接 Claude，不用再問；別的 session 要重新問。Devin 後面幾次會接續同一個會話；Claude 每次都是新會話，會重送完整工單。審查用同一組模型，而且對 repo 唯讀。Windows 的 Claude worker 在 WSL2 內跑，WSL 裡要裝 Claude Code。

## 結束碼
| 結束碼 | 意義 |
|---|---|
| 0 | 已合併（或工單沒有差異，已收尾） |
| 1 | 四次都沒過或空轉，或合併前驗收沒過；worktree 保留 |
| 2 | 用法或環境錯，或 `verify.sh` 本身寫壞（訊息會指出哪一行） |
| 4 | 動工前驗收就過，代表 `verify.sh` 沒有鑑別力 |
| 5 | 審查退件，而且有項目無法由機器重現，要 planner 核實 |
| 6 | 模型沒額度，先問使用者由誰接手（見「執行人」） |

輸出最後一行有結束碼與原因，歷次結果記在 `~/.local/share/o/runs.tsv`。被中斷（143）就用同一條指令重跑，會接著做。

## 審查
審查只有一次。退件的每一項都要附一條可重跑的檢查，`o-run` 在唯讀沙箱裡重現過，就併進驗收（存成工單目錄的 `review-checks.sh`），自動派回 worker 修；次數算在最多四次裡。
有任何一項重現不了就停在 rc=5：planner 先對照程式核實，把成立的項目寫成 `verify.sh` 的檢查，再用同一條指令重跑。`review-checks.sh` 裡某條檢查本身寫錯時，核實後刪掉那一條再重跑。第二輪只跑機械驗收；保留的工作區已經過驗收，就直接合併，不再派 worker。
審查權在開始審時就用掉；審查中斷、逾時或沒有裁決，都不會再有第二次模型審查。
不得在 o-run 之外自己跑審查、刪標記或另開工單重審。

## 看成功率
```bash
awk -F'\t' '$6!~/\/o\/bench\// {n++; if($3==0)k++; else r[$3" "$7]++} END{printf "%d/%d = %.1f%%\n",k,n,100*k/n; for(x in r)print r[x],x}' ~/.local/share/o/runs.tsv
```

## 失敗時先看哪裡
| 訊息 | 先做什麼 |
|---|---|
| `verify.sh 自己寫壞`、`範圍檢查要比 merge-base` | 改 `verify.sh`，還沒派 worker |
| `驗收跑超過 600 秒被中止` | 縮短驗收，不加長時限 |
| `worker 最後的說明` 提到工單矛盾或範圍不符 | 核實後改工單，不直接重跑 |
| `派了 N 次都沒過驗收` | 看最後一次驗收差哪一條；工單太大就拆 |
| `審查項目沒過` | 修復沒成功；先確認那條檢查是對的 |

## 停損
同一張工單最多重跑兩次。還不過就停下來回報；不另開工單繞過，也不加長時限。

## 寫工單
先抄下使用者原話，再寫 `SPEC.md`。82 張歷史工單裡，SPEC 最長的三分之一重派率 68%，最短的 26%（相關，不是因果證明）。

`SPEC.md` 只寫四段，目標 800 字以內：
1. **目標**：一句話，做完後使用者看得到什麼不同。
2. **範圍**：可以改哪些檔。
3. **做法**：只寫 worker 查不到、猜錯會重做的決定。
4. **驗收**：3 到 5 條，每條測得到行為。

- 每條要求與檢查都要指得出來源：使用者說過，或不做就會壞掉既有功能。指不出來就刪掉。邊界情況、相容、效能門檻、額外文件都算加料。
- 驗收測結果，不測寫法：不比對措辭、行號、固定檔名或逐字內容。唯一例外是使用者給的定稿文字，由 planner 先放好檔案，不叫 worker 重打。
- 「不可／不准」只留會造成損害的，不超過 3 條；`executor-rules.md` 已有的不重寫。
- 寫超過 800 字或 5 條驗收，就是該拆單。
- 一張工單只做一件事，worker 20 分鐘內做得完；做不完就先拆。
- `verify.sh` 要先在現版跑過，確認失敗在對的地方。
- `verify.sh` 每條檢查都印 `PASS`／`FAIL` 加實際值；只檢查這張單改得動的東西。現版就紅、又不在範圍內的舊測試要排除。
- 不用緊貼上限的秒數當門檻，機器忙時會誤判。
- `verify.sh` 的範圍檢查要比分岔點（`git diff --name-only "$(git merge-base main HEAD)"`），不可直接比 `main`；並行的單先合併時，直接比會誤判。

## 安全
- 開按量計費的 API 前先問使用者。
- 含憑證、個資或公司機密的內容不派。
- 工單涉及 `~/.claude`、`.git/config`、launchd 時，由主 session 自己做。
