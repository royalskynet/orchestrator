# D2 紅燈測試逐支判定（隔離 → 判定 → 過時才刪）

基準：`task/base` = `65d0afc`。依 `task/SPEC.md` 逐支以 `timeout 120 bash test/<名> </dev/null` 序列單跑取第一個 FAIL，再用 `git log -S` 追改變行為的 commit。
註 1：`test/regress/baseline-scan.sh` 用 `xargs -P 6` 平行掃描產生 baseline-red.txt，部分測試在平行資源競爭下為假紅（序列重跑多次皆綠），故判「已轉綠」。
註 2：重工 1 已把 `dcq_foo_test.sh`、`dcq_modes_test.sh`、`dcq_usage_test.sh`、`gaps_schema_test.sh` 以 `git checkout $(cat task/base) -- test/<名>` 還原成基準版，再依規則重判；四支皆只**刪除**過時案例（不新增、不改預期值），轉綠後保留於 baseline.txt。

| 測試 | 判定 | 第一個 FAIL 原文 | 證據 commit（hash＋訊息） | 處置 |
|---|---|---|---|---|
| dc_codex_test.sh | 已轉綠 | 無（序列單跑全 PASS、rc=0；平行掃描假紅） | —（無行為被移除；序列重跑 3 次皆 rc=0） | 測試檔不改，移回 baseline.txt |
| dc_sandbox_test.sh | 已轉綠 | 無（序列單跑全 PASS、rc=0；平行掃描假紅） | —（無行為被移除；序列重跑 3 次皆 rc=0） | 測試檔不改，移回 baseline.txt |
| dc_upstream_test.sh | 真 bug／不確定 | FAIL 型錄沒有（1.18 ProviderModelNotFoundError）判上游不可用: got '1:no:fast:nokey' want '1:no:fast:key' | ada06a557551e7826893803a9ebaa7a21770d282 dcq 1797861288-54390-contract-1797861287-54390（UA_RE 改為需 small=false 或 Error: 前綴才比對，此 log 行兩者皆無） | 保留在 baseline-red.txt，不動（需確認 1.18 真實 log 是否帶 small=false） |
| dcq_busy_test.sh | 已轉綠 | 無（序列單跑全 PASS、rc=0；平行掃描假紅） | —（無行為被移除；序列重跑 3 次皆 rc=0） | 測試檔不改，移回 baseline.txt |
| dcq_foo_test.sh | 部分過時 | not ok - 推播內容：hpush [系統/dcq] 工單失敗：ofail.md（order=free，rc=1，試 1 模型，有 1 次進驗收但未過）id=1797903907-64430-ofail（另有 1 筆被限流，見 fail.tsv） | e07593413b92d52db3bf326b28fc1aef8e736649 dcq：修逐單指定模型訂閱告警誤報與 Devin 報告交付誤判（推播字串「驗收未過」改為「進驗收但未過」；git log -S'進驗收但未過' 僅此一筆） | 刪除該過時案例（2 行斷言），其餘案例不動，轉綠後移回 baseline.txt |
| dcq_killscene_test.sh | 已轉綠 | 無（序列單跑全 PASS、rc=0；平行掃描假紅） | —（無行為被移除；序列重跑 3 次皆 rc=0） | 測試檔不改，移回 baseline.txt |
| dcq_killverify_test.sh | 真 bug／不確定 | FAIL 工單進 done/: got '0' want '1' | 未確認（watchdog stall 殺後改跑 jobmax_verify 仍在 bin/dcq，此情境未觸發；需另查） | 保留在 baseline-red.txt，不動 |
| dcq_modes_test.sh | 部分過時 | not ok - 各派法列與預期數字 | 1d3bac8f2cdd86cc873f1376cfe45f5a2b3c024f dcq：新增 devin set（DCQ_MODELS=devin → devin/swe-2-high，devin-exec 價位守門／NOCHANGE／心跳／逾時）（dcq modes 新增 devin 派法分類） | 刪除整個過時的全表比對案例（9 行 want＋1 行斷言），其餘案例不動，轉綠後移回 baseline.txt |
| dcq_usage_test.sh | 部分過時 | FAIL gaps.tsv 最後一行 10 欄: got '13' want '10' | 497392a42eddfebb793c690a97eb19342263c8bc Add M3 attempt handoff, contract-failure ladder control, 13-col gaps | 刪除該過時欄數案例（1 行），第 8–10 欄語義案例不動，轉綠後移回 baseline.txt |
| gaps_schema_test.sh | 部分過時 | FAIL 未知 why=contract | cdadcfa9b7521ae96b0b0e3ebecda33aec8391d6 dcq：contract 恢復專用 worktree 並以不可變快照隔離 task/ 輸入（why=contract）；7a60497fb66fff65e09ea267516274d6e90ef872 dcq 1797857579-25905-contract-1797857578-25905（why=drift） | 刪除整個過時的 why 值域案例（4 行），其餘格式契約案例不動，轉綠後移回 baseline.txt |
| no_real_key_test.sh | 真 bug／不確定 | FAIL 所有非自含測試都 source env.sh: got ' dc_quota_anchor_test.sh dcq_attempt_state_test.sh dcq_contract_allowskip_test.sh dcq_devin_attempt_test.sh dcq_f3e_test.sh' want 'none' | 743ec9a7efe44d5756da525de677b4f88bae6b81 dcq 1797859013-86214-contract-1797859012-86214；cdadcfa9b7521ae96b0b0e3ebecda33aec8391d6 dcq：contract 恢復專用 worktree 並以不可變快照隔離 task/ 輸入；3041968d34cd5c1d785df553babf25a9096d185e dcq 1797868420-58420-contract-1797868419-58420；c32fecb84259fe9e6efee072693d63856301b855 feat(devin-exec): 串流輸出＋閒置上限；dcq 對 devin 放寬單次上限；c6750f8579357ab075a8671a2dfeac9bf98c8390 dcq 1797853456-14575-contract-1797853456-14575（5 支新測試皆未列自含白名單，需逐支審計是否真的自含） | 保留在 baseline-red.txt，不動 |
| zero_live_fake_test.sh | 真 bug／不確定 | FAIL context 附件進 fake: got '0' want '1' | 587879b31648a6f382c06a858c37568bc13793af dc 工單 context: 指令：repomix 骨架附件節省 worker token（codex 驗屍 v2 改良版）（context 附件依賴外部 repomix，本機未安裝時依設計降級省略） | 保留在 baseline-red.txt，不動（環境缺 repomix；非行為被移除） |

REMOVED_LINES=17
