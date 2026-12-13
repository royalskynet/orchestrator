# dispatch-router

## 驗證
全量測試 `test/run_all.sh` 一律派 Devin 執行（dcq 工單，難度 hard，驗收＝run_all 輸出無 FAIL），禁止在本機互動 session 直接跑（含背景）。它序列執行全部 shell tests，watchdog、冷卻與 timeout 模擬包含真實等待，本機跑會卡很久。

改完程式跑受影響的最小測試，全綠才算完成：
```bash
bash test/<相關>_test.sh
```
沒有對應測試時，補一個最小回歸測試或明說未驗證。
