# oc-probe（dr 選配）

偵測 opencode 模型清單的變化，寫 `~/.dcq/logs/go-models.json` 與 `x-pool.tsv`，並跑同步 hook。不碰 OmniRoute；清冊與排名移除後，不再把上下架回寫 `catalog/models.tsv`。

## 指令

- `oc-probe daily`（launchd `local.opencode-probe`，每天 06:00）
  1. `go-sync`：距上次滿 1 天才抓 `https://opencode.ai/zen/go/v1/models`，寫 `~/.dcq/logs/go-models.json`。零 token，不實打。
  2. `freepool-guard daily`：掃 kilo／openrouter 價格目錄，並實打清冊沒有、沒探過的新零價 kilo 模型（每天最多 5 個）。
  3. 選配 hook：`OC_PROBE_HOOK`（預設 `~/.config/oc-probe/hook`），存在且可執行才跑。M4 指到 `hooks/probe-sync`（`ln -sfn "$PWD/hooks/probe-sync" ~/.config/oc-probe/hook`），把免費層順序、懲罰層、訂閱層與 Go 免費層寫進 Ether-secrets 給 M2 用。
- `oc-probe x`（launchd `local.opencode-probe.x`，每 4 小時）：讀 @opencode 新推文。第一行讀得出改名／上下架就記 `x-pool.tsv`（上架只信 3 天內）。需要 PATH 上有 `twitter`（twitter-cli），沒有就略過。
- `oc-probe probe`：強制探測一次。`oc-probe sync`：強制 go-sync 掃一次。

每日排程不實打 Zen 模型；模型能不能用由 dcq 真實派工的冷卻、下架與恢復機制判斷。

## 規則

- 只用 `opencode run`／`opencode serve` 探測。Zen 免費層 API 直打不回應，不代表模型壞了。不要重試探測，會被判濫用鎖 IP。
- 先單打 1 隻當探針，回濫用 403 就 trip `zen-gate` 停手，不打其餘模型。
- 通知走 PATH 上的 `hpush`，沒有就只寫 log。狀態不在正式路徑（`--tsv`／`--x-only` 不在 `~/.dcq/logs`、`DC_ZEN_GATE`／`JEV_ZEN_STATUS_FILE`／`DCQ_GO_STATE` 指到別處）就不推，`DC_PUSH=1` 強制推（2026-10-21）。

## 為什麼不用 models.dev

models.dev 有 `opencode`、`opencode-go` 兩個 provider 的清單和價格，但會落後上游。2026-10-21 實測：Go `/models` 已移除 `cat-jam-free`，models.dev 仍列著。所以清單直接讀上游 `/models`，可用性用實打確認。

## 安裝與測試

```bash
../install.sh && ./install.sh     # dr 本體（dcq、zen-gate）＋ 兩個 launchd job
for t in test/*.sh; do bash "$t"; done; python3 test/x_pool_test.py; bin/go-sync --selftest
```
