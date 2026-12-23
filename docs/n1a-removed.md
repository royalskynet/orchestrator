# N1a 移除項（自動排名／模型清冊／modes 報表）

| 移除項 | 原位置 | 行數 | 失去的功能（白話） |
|---|---|---|---|
| `dcq modes` 報表、子指令分派、usage 行 | bin/dcq:29-73, 3867, 3964 | 47 | 不能再印近 N 天 od／pin／os／of 的嘗試、PASS、付費與 cost 報表 |
| `rank_free()` 自動重排 | bin/dcq:180-355 | 176 | 不再依 `gaps.tsv` 的每 PASS 秒數、停滯率、探測結果與假釋窗重排或降級模型；池子照宣告順序 |
| `RANK_*` 參數與 `DCQ_ATTEMPT_AUTO` | bin/dcq:193-206, 686-697, 3912-3932 | 52 | 不再有排名調參，也不再依模型歷史 PASS 秒數建議或套用逐模型嘗試上限 |
| autorank 呼叫點、`rank_layer`、light 切換 | bin/dcq:380-388, 542-561, 585-594 | 38 | 啟動不再掃 gaps 自動排名；唯讀子命令不再有跳過組池的 light 分支 |
| `pool_sync_zen()` 與名單同步 | bin/dcq:356-388 | 33 | 不再依 `probe.tsv`／`x-pool.tsv` 自動增刪免費模型名單 |
| `go_resync()`／`zen_resync()`／`zen_pool_feed()`／回灌 | bin/dcq:833-907 | 75 | 不再自動抓 Go／Zen 上游 `/models`，也不再回寫清冊或回灌名單 |
| `cat_pool()`、add 清冊檢查、`EASY_ONLY`／`EASY_STRICT`、`JOB_FIT`、`providers.tsv` 預設 | bin/dcq:129-138, 166-179, 614, 986-989, 1977-1979 | 30 | 不能再依清冊組預設池、用 fit=easy／easy-only 過濾難度，或在 add 擋未登錄模型；預設池改寫死 `deepseek-v4.1-flash-free opencode-go/deepseek-v4.1-flash` |
| `rank` 子指令（含 `--of-report`） | bin/dcq:3865-3866, 3964 | 3 | 不能再呼叫排名統計或 `bin/of-report` 報表 |
| `rescan`／`sync-catalog` 子指令 | bin/dcq:3864, 3965-3967 | 5 | 不能再從命令列重掃上游清單或回寫清冊 |
| `bin/of-report` | bin/of-report:1-45 | 45 | 派法報表腳本刪除 |
| `bin/catalog-sync` | bin/catalog-sync:1-124 | 124 | 清冊回寫腳本刪除 |
| oc-probe 的 rescan／sync-catalog 呼叫與 probe-sync 的 rank 表 | oc-probe/bin/oc-probe:19-30,37,69；oc-probe/bin/go-sync:90-96；oc-probe/hooks/probe-sync:13-17,41-43 | 30 | 失去「每日把上下架寫回清冊、同步檔附模型通過率表」；同步檔只保留 dcq plan 的免費順序、空懲罰層與固定訂閱層 |

## 應刪測試
test/dcq_rank_test.sh
test/dcq_modes_test.sh
test/catalog_sync_test.sh
test/dcq_light_test.sh
test/dcq_attempt_test.sh
test/free_layer_test.sh
test/dcq_models_job_test.sh:52-57 案例：指定模型不套 fit=easy 過濾
test/dcq_models_job_test.sh:69-81 案例：hard 對照 best-of-N 候選依清冊 fit=easy
test/dcq_gone_test.sh:57 案例：go-sync 節流呼叫且帶 --scan
test/dcq_gone_test.sh:69 案例：Zen /models 寫進 zen-models.json
test/dcq_gone_test.sh:84-85 案例：x-pool 記 GONE 且不重記
test/dcq_gone_test.sh:89 案例：上游新 -free 記 NEW
test/dcq_gone_test.sh:90 案例：NEW 回寫進清冊
test/dcq_od_gate_test.sh:32-38 案例：未登錄 flash 被清冊檢查擋下
test/dcq_tier_test.sh:31-41 案例：rank 輸出清冊組池／EASY_ONLY／provider 上限／API 層
test/dcq_tier_test.sh:42-48 案例：hard 工單跳過 fit=easy
test/dcq_tier_test.sh:52-58 案例：rank 冷宮與懲罰層依難度分開
test/dcq_tier_test.sh:86-97 案例：rank 的直連兜底 key、宣告與 enabled_providers 剔除
test/dcq_quota_test.sh:62-68 案例：rank 冷宮不看 quota
test/dcq_budget_test.sh:122-128 案例：rank 的 DCQ_TOK_MAX 近邊警告
test/dcq_claude_test.sh:54-55 案例：sub 順序（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_claude_test.sh:60 案例：plan sub 列 Claude 層（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_codex_test.sh:31-32 案例：sub 順序（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_codex_test.sh:35-36 案例：不可執行 CODEX_BIN 剔除（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_codex_test.sh:43-44 案例：PATH 無 Codex 剔除（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_codex_test.sh:47-49 案例：Codex 失敗後 Claude 完成（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_foo_test.sh:61 案例：plan foo 列免費層（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_foo_test.sh:94 案例：foo 堅持重試 za 兩次（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_foo_test.sh:103 案例：zafail 只試一次 za 就放棄（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_foo_test.sh:105 案例：zafail 結案失敗（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_foo_test.sh:115 案例：zastuck 結案失敗（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_foo_test.sh:124 案例：ofail 結案失敗（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_foo_test.sh:125 案例：fail.tsv 落帳 ofail（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
test/dcq_foo_test.sh:126 案例：fail.tsv 也落帳 zafail（foo）（後續單可改用 DCQ_POOL_ZEN／DCQ_POOL_GO／DCQ_POOL_CLAUDE 供應假模型而保留）
BIN_CUT=619
