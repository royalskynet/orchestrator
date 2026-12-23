# N3 移除清單（bin/dc 收斂到 devin／od）

| 移除項 | 原位置 | 行數 | 失去的功能（白話） |
|---|---|---:|---|
| DC_FREE_UNLISTED／DC_CATALOG 清冊挑 DEFAULT_FREE | bin/dc:24-36 | 13 | 不再讀 catalog/models.tsv 動態挑 Zen 免費模型，也不再靠白名單補模型；預設固定為 `deepseek-v4.1-flash-free`。 |
| `is_free()` 的 `DC_FREE_EXTRA` 迴圈 | bin/dc:40 | 1 | 不能再靠環境變數把任意 provider 的模型宣告成免費。 |
| freepool-guard 驗價閘（`FP`、kilo/openrouter verify 段） | bin/dc:338-353 | 16 | 派工前不再查上游價格快取，不再阻擋 kilo／openrouter 等看似免費但實際會扣錢的模型。 |
| omniroute 的 `OMNIROUTE_API_KEY` 注入 | bin/dc:418-423 | 6 | 不再自動從 `~/.creds/kv` 補 OmniRoute key，omniroute 路線一併停用。 |
| `tier()` 的其他 provider 判定分支 | bin/dc:46-81 | 36 | 不再有 omniroute／openrouter／nvidia／groq／google／kilo／claude／codex 的免費或訂閱分級；除 opencode（Zen）、opencode-go、devin 外一律當 metered。 |
| 執行器分流 claude/*、codex/* | bin/dc:588 | 1 | 不再呼叫 claude-exec／codex-exec；只有 devin/* 走 devin-exec，其餘一律 `opencode run`。 |
| claude-exec | bin/claude-exec | 49 | Claude 訂閱執行外殼整支刪除，無法再派 claude/* 模型。 |
| codex-exec | bin/codex-exec | 52 | Codex 訂閱執行外殼整支刪除，無法再派 codex/* 模型。 |
| freepool-guard | bin/freepool-guard | 483 | 上游免費價目快取與驗價工具整支刪除。 |
| wo-assert.sh | bin/wo-assert.sh | 31 | 驗收斷言字彙庫整支刪除，驗收不能再 `source wo-assert.sh` 呼叫 assert_* 函式。 |
| deep-lint 的 wo-assert 引用與豁免特例 | bin/deep-lint:166,180 | 2 | deep-lint 不再把 source wo-assert.sh 當成免 sink 檢查的字彙庫白名單，警告文案也移除該工具名。 |

## 應刪測試

整檔刪除（只測已移除功能）：

- `test/freepool_guard_test.sh`：只測已刪的 bin/freepool-guard。
- `test/dc_codex_test.sh`：只測已刪的 bin/codex-exec 與 dc 的 codex/* 分流。

混合測試應刪案例（檔:行）：

- `test/dcq_claude_test.sh:19-49,68-72,75-78`：刪 claude-exec 四項（19-49 含假 claude、`CE` 準備與成功／result 錯誤／額度錯誤／非 claude 拒跑）與 Claude 層順序（sub 最後一棒、free／default 不碰、plan 列層）。保留 51-67 的清冊、假 dc、三種 `DCQ_ORDER` 執行準備段，以及第 73 行「API 層預設關」。
- `test/dcq_codex_test.sh:18,26-34,52-54`：刪或改寫 codex-exec 依賴（第 18 行只移除 `WRAPPER` 設定；26-34 假 dc 執行分流與 52-54「Codex 失敗後 Claude 完成」fallback 隨執行案例刪除）。保留 14-17,19-25 的清冊與假 CLI 準備，以及 36-51 不依賴 codex-exec 的計畫層檢查（sub 時 Codex 在 Claude 前、default 不派、不可執行 `CODEX_BIN`／PATH 無 Codex 剔除、覆寫保留）。
- `test/dc_model_test.sh:44`：舊案例要求 `opencode-go/space-bunny-free` 判免費（不吵），與「Go 一律 sub」規則衝突。
- `test/dc_model_test.sh:45`：omniroute/free-tools 不吵。
- `test/dc_model_test.sh:52-53`：DC_FREE_EXTRA 白名單案例。
- `test/dc_model_test.sh:93-94`：omniroute 沒 key 不派。
- `test/catalog_sync_test.sh:54-73`：dc 依 catalog 清冊挑 DEFAULT_FREE 的整段案例（catalog-sync 工具本身仍保留，只刪這段對 bin/dc 的測項）。

BIN_CUT=679
