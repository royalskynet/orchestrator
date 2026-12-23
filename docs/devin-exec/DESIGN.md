# devin-exec 設計理由

## 為什麼需要這支殼

2026-12-03 實測，`devin -p` 預設會把工單當計畫。它可能回「確認後我就執行」就以 rc=0 結束，實際沒有改任何檔案。

因此腳本前置「非互動模式、無人可確認」的說明，並用前後指紋判斷 NOCHANGE 與 ASKED，不只相信 devin 的結束碼或自述。

未信任目錄需要 `--respect-workspace-trust false`。權限預設用 `dangerous`；`bypass` 是隱藏別名，不作為公開介面。

`devin -p` 到完成才有輸出。腳本用背景心跳行避免 dcq watchdog（`STALL_S`）誤判停滯；起始指紋前開始、結束指紋後停止。

## 模型與驗價

swe-2-high 在 Devin Pro／Max 方案內含「Free use of SWE-2」（devin.ai/pricing，2026-12-03 查）。`devin models` 顯示的 $0.5／$2.5 是牌價，不等於方案內實際扣費。

Free mode 同時 session 上限是 Pro 2、Max 4，dcq 並發要壓在這之下。

驗價規則是 2026-12-07 使用者定案：swe-2-1-high 標 Free 才用；非 Free 或查不到價就轉 swe-2-high 執行。swe-2-high 本身不再驗價、永不拒絕。

2026-12-06 起預設改用 swe-2-1-high，沒有日期寬限或自動降級；swe-2-high 只保留給明確點名的舊工單。

Free 判定用「行首模型 id＋行內 Free」雙條件。lightning 變體因 id 後接 `-`，不會誤配；行前空白可有可無。

## help 與工單規則

help 是 2026-12-16 加入的工單規則單一正本。規則全部來自實際退件，包括 ~/.dcq/logs 的 DC_TASK_DEFECT，以及各 repo task/dispatch-log.tsv 的審查紀錄。

新增規則要附退件實例，不寫沒發生過的事。help 本文是對外行為的一部分，瘦身時一個字都不能改。

## 敏感目錄、權限與接續

敏感目錄守衛在 2026-12-15 併自已刪除的 coco-devin skill 的 devin-run。Devin 會讀整個工作目錄並把內容送外部 LLM，所以 cwd 是 `/`、家目錄、`~/Library` 或憑證／設定點目錄時要警告。

2026-12-15 使用者定為只建議不強制，所以警告後照常執行。不列全部 `~/.*`，因為 dcq 與其他工具的工作區常在點目錄下。`DEVIN_ALLOW_SENSITIVE_CWD=1` 可關掉警告。

`DEVIN_PERMISSION_MODE=smart` 讓 Devin 自行拒絕高風險動作，預設仍是 dangerous。`DEVIN_CONTINUE=1` 用 `devin -c` 接續同一工作目錄最近一輪對話，供追問與驗收失敗後補修。

## 前置檢查

前置檢查來自 2026-12-09 的 wo-7 rc=124 查因。dcq 在隔離 worktree 跑，驗收寫死的 `cd /絕對路徑` 會跑到別處。

隔離 worktree 可能沒有 node_modules，Devin 連測試都跑不起來。若主工作區有 node_modules 且 repo 本來就忽略它，腳本會自動建立符號連結。

大工單只有心跳，常跑到逾時才發現。工單超過預設 60 行，或引用的測試檔超過預設 800 行，就警告並在提示詞要求一次只處理一個項目。相關實例記為 fix 12590。

## 執行人規則檔

預設規則檔是腳本實體位置上兩層的 executor-rules.md。路徑用 `readlink -f "$0"`，避免符號連結造成相對位置錯誤。

`DEVIN_EXEC_RULES` 指向可讀檔案時取代預設規則檔。環境變數沒設、或指向讀不到的檔案時退回預設規則檔，避免派工因覆寫設定錯誤而失敗。

## 改檔指紋

改檔偵測比對整個工作區的「檔名＋內容」cksum 指紋，排除 `.git` 與 node_modules。它要涵蓋 gitignore 排除的檔、刪檔、新增檔與非 git 目錄。

HEAD 另算，因為 devin 可能自己 commit。工單所在目錄第一層也納入，因為報告類工單會把報告寫在工單旁，不在工作區內，否則會誤判 NOCHANGE。

dcq 會把工單快照進 `.src`；原始工單 `DC_ORIG_TASK` 旁的交付物才是報告類工單的正式位置，所以 `DC_ORIG_TASK` 所在目錄第一層也納入。

指紋另含「有執行位元的檔名清單」，只改 chmod 也算改檔（審計 F4）。log 暫存檔可能在工作區內的 TMPDIR 下，所以排除（審計 F7）。

大工作區逐檔 cksum 前後各一輪要數分鐘，可能超過 dcq `STALL_S` 而被當停滯殺掉。2026-12-08 實測，假 devin 什麼都不做，家目錄約 120 萬檔，光算指紋就超過 280 秒。

檔數達 `DEVIN_FP_MAX_FILES`（預設 20000）改用輕量指紋：工單旁檔案內容、`DC_ORIG_TASK` 旁檔案內容、HEAD，加上比標記檔新的檔案清單。

## 結果判定

改了檔就不靠措辭猜 ASKED；成敗由 dcq 的機械驗收 wo-verify 判。措辭黑名單會同時誤殺與漏放。

devin rc=0 且指紋不變時，輸出符合問句樣式判 ASKED，否則判 NOCHANGE。兩者都是 exit 1。

逾時（124／137）改判 exit 1，並回報逾時前已改檔「有」或「無」。其他非零 rc 原樣回傳，輸出 `devin rc=<n>`。

smart 模式下 Devin 可能拒絕某個動作。腳本只提醒，不自行放寬成 dangerous，成敗仍由機械驗收判。

Devin CLI 不回 token 用量，所以 cost 固定記 `dc-usage: 0 0 0`；實際計費看 Devin 帳戶。
