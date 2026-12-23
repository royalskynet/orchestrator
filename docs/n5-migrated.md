| 檔案 | 刪改內容 | 行數變化 |
|---|---|---|
| skills/ds-claude/scripts/ds-policy.sh | order 只留 devin/devin21/od/off、預設改 devin，舊值一律當 devin；刪 of/os/oo 的 DCQ_ORDER 分支，未知值印 DCQ_MODELS=devin21；同步用法註解 | 0 |
| skills/ds-claude/scripts/ds-run.sh | 移除 freepool 審查池分支與相關資格考、快取、freepool-guard 呼叫 | -270 |
| skills/ds-claude/scripts/ds-dispatch-test.sh | 假 dcq 輸出與斷言移除 DCQ_ORDER | 0 |
| skills/ds-claude/tests/test.sh | 整段刪除只測 freepool 審查池的案例（含資格考、快取、逾時、freepool-guard 供模型） | -257 |
| skills/ds-claude/SKILL.md | order 派法改為 devin/devin21/od，刪 of/os | 0 |
| skills/ds-claude/references/policy.md | order 允許值刪 of/os，set 範例改 od | 0 |
| skills/ds-claude/references/routing.md | 刪只用免費的 of 派法與 DCQ_ORDER 說明、階梯字樣 | 0 |
| skills/ds-claude/references/dispatch.md | 刪階梯字樣 | 0 |
| skills/ds-claude/references/misc.md | Genie 版本改 0.7.3 並附 router/test_wheel_gate.py 說明 | 0 |
| skills/o/SKILL.md | 改寫成 devin、od 兩條路線；補 devin 兩層退路（gpt-6-luna-high、DEVIN_FALLBACK_MODEL、DCQ_DEVIN_FALLBACK）；刪 of/os/oo、DCQ_ORDER、rank、DCQ_PREFER、多層與清冊描述 | -5 |
| skills/o/references/dc.md | 刪 kilo/openrouter/freepool-guard/DC_FREEPOOL 與清冊描述 | -1 |
| skills/o/references/dispatch.md | 刪 of/oo/DCQ_ORDER/DCQ_PREFER、派 Codex 段、rank/rescan/freepool-guard 索引 | -11 |
| skills/o/references/ops.md | 刪 freepool/rank/模型排名/清冊與派os 訂閱層說明 | -2 |
| skills/o/references/routing.md | 刪派of/派os 與階梯字樣 | 0 |
| docs/ds-claude/README.md | 刪 of/os 與審查池（freepool）環境變數說明，執行人改 devin/od 兩路線，補 devin 兩層退路 | -6 |
| docs/ds-claude/README.zh-TW.md | 同步刪 of/os 與審查池（freepool）環境變數說明，執行人改 devin/od 兩路線，補 devin 兩層退路與環境變數說明對齊 | +2 |
CUT=550
